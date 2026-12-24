-- =============================================================================
-- UNIFIED 2D NEWTONIAN PHYSICS ENGINE (src/world/physics.lua)
-- Single source of truth for ALL physical simulation in Starstrider:
--   - Sanitizes dt, mass, and velocity (immune to NaN, Inf, and lag spikes)
--   - Forces (F = m * a) and Momentum Impulses (deltaV = J / m)
--   - Gravity + implicit linear & quadratic aerodynamic drag
--   - Velocity-consistent Tether / Pendulum / Winch constraint solver
--     (NO silent position teleportation -> canceling grapple mid-pull preserves
--      100% of upward and tangential momentum!)
--   - Auto-substepped AABB tile collision, restitution bouncing, catwalks,
--     diagonal stair ramps, Hub elevator, and hazards
--   - Unified point-body step for bouncy grenades and particles
-- =============================================================================

local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")

local Physics = {}

local TILE_ID = Tiles.ID
local MAX_STEP_DT = 0.05          -- Clamp lag spikes so nothing ever tunnels
local MAX_SUBSTEP_MOVE = 14       -- Substep whenever displacement exceeds 14px (< half tile)
local MAX_SUBSTEPS = 6
local MIN_BOUNCE_SPEED = 45       -- Below this impact speed, objects settle cleanly
local MIN_MASS = 0.1

-- -----------------------------------------------------------------------------
-- 1. Safety & Sanitization Helpers
-- -----------------------------------------------------------------------------

local function isFinite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function safeNum(v, fallback)
    return isFinite(v) and v or fallback
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function Physics.getMass(body)
    local m = body and body.mass or 50
    if not isFinite(m) or m < MIN_MASS then
        return MIN_MASS
    end
    return m
end

function Physics.ensureBody(body)
    body.x = safeNum(body.x, 0)
    body.y = safeNum(body.y, 0)
    body.vx = safeNum(body.vx, 0)
    body.vy = safeNum(body.vy, 0)
    body.fx = safeNum(body.fx, 0)
    body.fy = safeNum(body.fy, 0)
    body.w = safeNum(body.w, 16)
    body.h = safeNum(body.h, 16)
    body.mass = Physics.getMass(body)
    if body.gravityScale == nil then body.gravityScale = 1.0 end
    if body.drag == nil then body.drag = 0 end
    if body.linearDrag == nil then body.linearDrag = 0 end
    if body.restitution == nil then body.restitution = 0 end
    return body
end

-- -----------------------------------------------------------------------------
-- 2. Forces, Impulses & Ground Motors
-- -----------------------------------------------------------------------------

-- Accumulates a continuous force (Newtons) to be integrated on the next Physics.step.
function Physics.addForce(body, forceX, forceY)
    if not body then return end
    body.fx = safeNum(body.fx, 0) + safeNum(forceX, 0)
    body.fy = safeNum(body.fy, 0) + safeNum(forceY, 0)
end

-- Applies an immediate force over dt seconds (convenience for direct tests/scripts).
function Physics.applyForce(body, forceX, forceY, dt)
    if not body then return end
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    local invMass = 1 / Physics.getMass(body)
    body.vx = safeNum(body.vx, 0) + safeNum(forceX, 0) * invMass * safeDt
    body.vy = safeNum(body.vy, 0) + safeNum(forceY, 0) * invMass * safeDt
end

-- Applies an instant momentum impulse (kg * px/s): deltaV = J / m.
function Physics.applyImpulse(body, impulseX, impulseY)
    if not body then return end
    local invMass = 1 / Physics.getMass(body)
    body.vx = safeNum(body.vx, 0) + safeNum(impulseX, 0) * invMass
    body.vy = safeNum(body.vy, 0) + safeNum(impulseY, 0) * invMass
end

-- Smoothly accelerates horizontal speed toward targetVx without snapping.
function Physics.accelerateTowardsX(body, targetVx, accelRate, dt)
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    local currentVx = safeNum(body.vx, 0)
    local target = safeNum(targetVx, 0)
    local maxStep = math.max(0, safeNum(accelRate, 0)) * safeDt
    if currentVx < target then
        body.vx = math.min(target, currentVx + maxStep)
    elseif currentVx > target then
        body.vx = math.max(target, currentVx - maxStep)
    end
end

-- Smoothly damps horizontal sliding to zero using ground friction deceleration.
function Physics.applyGroundFriction(body, frictionDecel, dt)
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    local vx = safeNum(body.vx, 0)
    local stopStep = math.max(0, safeNum(frictionDecel, 0)) * safeDt
    if math.abs(vx) <= stopStep then
        body.vx = 0
    elseif vx > 0 then
        body.vx = vx - stopStep
    else
        body.vx = vx + stopStep
    end
end

-- -----------------------------------------------------------------------------
-- 3. Force Integration (Gravity + Implicit Linear & Quadratic Air Drag)
-- -----------------------------------------------------------------------------

function Physics.integrateForces(body, dt, gravityOverride)
    Physics.ensureBody(body)
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    if safeDt <= 0 then return end

    local invMass = 1 / body.mass
    local gravity = gravityOverride ~= nil and safeNum(gravityOverride, 0) or Constants.GRAVITY_PER_SECOND

    -- 1. Accumulated forces + gravity (Semi-Implicit Euler)
    body.vx = body.vx + (body.fx * invMass) * safeDt
    body.vy = body.vy + (body.fy * invMass + gravity * body.gravityScale) * safeDt
    body.fx = 0
    body.fy = 0

    -- 2. Aerodynamic drag: implicit denominator guarantees stability at any speed
    local dragCoeff = body.drag
    local linearDrag = body.linearDrag
    if dragCoeff > 0 or linearDrag > 0 then
        local speed = math.sqrt(body.vx * body.vx + body.vy * body.vy)
        local damping = 1 / (1 + (linearDrag + dragCoeff * speed) * safeDt)
        body.vx = body.vx * damping
        body.vy = body.vy * damping
    end

    -- 3. Terminal velocity safety clamp
    body.vx = clamp(body.vx, -Constants.MAX_HORIZONTAL_SPEED, Constants.MAX_HORIZONTAL_SPEED)
    body.vy = clamp(body.vy, -Constants.MAX_FALL_SPEED, Constants.MAX_FALL_SPEED)
end

-- -----------------------------------------------------------------------------
-- 4. Unified Velocity-Consistent Tether / Pendulum / Winch Solver
-- -----------------------------------------------------------------------------
-- All rope tension and winch reeling operate strictly in VELOCITY SPACE.
-- That means body.vx / body.vy always match real motion through the world,
-- so releasing or canceling the tether at ANY instant preserves 100% of
-- upward winch momentum and tangential swing momentum!

local function solveTetherConstraint(body, dt)
    local tether = body.tether
    if not tether then return end

    local offsetY = tether.offsetY or 0
    local attachX = body.x
    local attachY = body.y + offsetY

    local outX = WorldGrid.shortestHorizontalDistance(attachX, tether.anchorX)
    local outY = attachY - tether.anchorY
    local dist = math.sqrt(outX * outX + outY * outY)

    local reelSpeed = safeNum(tether.reelSpeed, 0)
    local minLen = tether.minLength or Constants.GRAPPLE_MIN_ROPE_LENGTH
    local maxLen = tether.maxLength or 350

    -- Adjust rope length from winch input (W reels in, S lets out).
    if reelSpeed > 0 then
        -- Tighten any slack immediately when reeling in so pull feels crisp.
        local baseLen = math.min(tether.length, dist)
        tether.length = math.max(minLen, baseLen - reelSpeed * dt)
    elseif reelSpeed < 0 then
        tether.length = math.min(maxLen, tether.length - reelSpeed * dt)
    end

    if dist < 0.001 then
        tether.isTaut = false
        return
    end

    local nx = outX / dist
    local ny = outY / dist

    -- Apply optional tangential swing pump force along perpendicular to rope.
    local pumpForce = safeNum(tether.tangentialForce, 0)
    if pumpForce ~= 0 then
        local tx, ty = ny, -nx
        if tx < 0 then tx, ty = -tx, -ty end
        local invMass = 1 / body.mass
        body.vx = body.vx + (tx * pumpForce * invMass) * dt
        body.vy = body.vy + (ty * pumpForce * invMass) * dt
        tether.tangentialForce = 0
    end

    -- Solve taut rope / winch constraint purely via velocity projection.
    local isReelingIn = reelSpeed > 0 and dist > minLen
    if dist >= tether.length - 1.0 or isReelingIn then
        tether.isTaut = true

        local radialVel = body.vx * nx + body.vy * ny -- >0 moving away, <0 moving toward anchor
        local stretch = math.max(0, dist - tether.length)

        -- Desired radial velocity: negative when winch is reeling in, plus Baumgarte stretch recovery.
        local targetRadial = isReelingIn and (-reelSpeed) or 0
        local correctionVel = math.min(260, stretch * 10)
        local desiredRadial = targetRadial - correctionVel

        if radialVel > desiredRadial then
            local deltaRadial = desiredRadial - radialVel
            -- Winch motor accelerates smoothly into pull; passive taut rope snaps outward velocity cleanly.
            if isReelingIn and radialVel <= 0 then
                local motorBlend = math.min(1, dt * 22)
                deltaRadial = deltaRadial * motorBlend
            end
            body.vx = body.vx + nx * deltaRadial
            body.vy = body.vy + ny * deltaRadial
        end

        -- Gentle rope swing damping so heavy swings carry natural momentum.
        local ropeDamp = tether.damping or Constants.GRAPPLE_SWING_DAMPING
        if ropeDamp > 0 then
            local factor = 1 / (1 + ropeDamp * dt)
            body.vx = body.vx * factor
            body.vy = body.vy * factor
        end
    else
        tether.isTaut = false
    end

    -- Final clamp so winch + swing never exceeds safe terminal speed.
    body.vx = clamp(body.vx, -Constants.MAX_HORIZONTAL_SPEED, Constants.MAX_HORIZONTAL_SPEED)
    body.vy = clamp(body.vy, -Constants.MAX_FALL_SPEED, Constants.MAX_FALL_SPEED)
end

-- -----------------------------------------------------------------------------
-- 5. Axis-Separated AABB Tile Collision, Restitution, Stairs & Elevator
-- -----------------------------------------------------------------------------

local function resolveHorizontalSubstep(world, entity, dt, contact)
    local tilePx = Constants.TILE_SIZE
    local halfWidth = entity.w * 0.5
    local bounce = entity.restitution or 0

    entity.x = WorldGrid.wrapPixelX(entity.x + entity.vx * dt)

    local leftTile = math.floor((entity.x - halfWidth) / tilePx)
    local rightTile = math.floor((entity.x + halfWidth - 0.01) / tilePx)
    local topTile = math.floor((entity.y - entity.h + 2) / tilePx)
    local bottomTile = math.floor((entity.y - 2) / tilePx)

    if entity.vx > 0 then
        for tileY = topTile, bottomTile do
            if WorldGrid.isSolid(world, rightTile, tileY) then
                if math.abs(entity.vx) > math.abs(contact.impactVx) then
                    contact.impactVx = entity.vx
                end
                entity.x = WorldGrid.wrapPixelX(rightTile * tilePx - halfWidth - 0.01)
                if bounce > 0 and math.abs(entity.vx) > MIN_BOUNCE_SPEED then
                    entity.vx = -entity.vx * bounce
                else
                    entity.vx = 0
                end
                contact.hitWall = true
                break
            end
        end
    elseif entity.vx < 0 then
        for tileY = topTile, bottomTile do
            if WorldGrid.isSolid(world, leftTile, tileY) then
                if math.abs(entity.vx) > math.abs(contact.impactVx) then
                    contact.impactVx = entity.vx
                end
                entity.x = WorldGrid.wrapPixelX((leftTile + 1) * tilePx + halfWidth + 0.01)
                if bounce > 0 and math.abs(entity.vx) > MIN_BOUNCE_SPEED then
                    entity.vx = -entity.vx * bounce
                else
                    entity.vx = 0
                end
                contact.hitWall = true
                break
            end
        end
    end
end

local function resolveVerticalSubstep(world, entity, dt, dropThroughPlatforms, contact)
    local tilePx = Constants.TILE_SIZE
    local halfWidth = entity.w * 0.5
    local bounce = entity.restitution or 0
    local previousBottom = entity.y

    entity.y = entity.y + entity.vy * dt

    local leftTile = math.floor((entity.x - halfWidth + 2) / tilePx)
    local rightTile = math.floor((entity.x + halfWidth - 2.01) / tilePx)

    if entity.vy >= 0 then
        local bottomTile = math.floor(entity.y / tilePx)
        local prevBottomTile = math.floor((previousBottom - 1) / tilePx)
        for tileX = leftTile, rightTile do
            local tileId = WorldGrid.getTile(world, tileX, bottomTile)
            if Tiles.IS_SOLID[tileId] then
                if entity.vy > contact.impactVy then contact.impactVy = entity.vy end
                entity.y = bottomTile * tilePx
                if bounce > 0 and entity.vy > MIN_BOUNCE_SPEED then
                    entity.vy = -entity.vy * bounce
                    entity.vx = entity.vx * 0.82
                else
                    entity.vy = 0
                    entity.onGround = true
                end
                break
            elseif tileId == TILE_ID.CATWALK and not dropThroughPlatforms and prevBottomTile < bottomTile then
                if entity.vy > contact.impactVy then contact.impactVy = entity.vy end
                entity.y = bottomTile * tilePx
                if bounce > 0 and entity.vy > MIN_BOUNCE_SPEED then
                    entity.vy = -entity.vy * bounce
                    entity.vx = entity.vx * 0.82
                else
                    entity.vy = 0
                    entity.onGround = true
                end
                break
            elseif tileId == TILE_ID.HAZARD then
                contact.touchedHazard = true
            end
        end
    else
        local topTile = math.floor((entity.y - entity.h) / tilePx)
        for tileX = leftTile, rightTile do
            if WorldGrid.isSolid(world, tileX, topTile) then
                entity.y = (topTile + 1) * tilePx + entity.h
                if bounce > 0 and math.abs(entity.vy) > MIN_BOUNCE_SPEED then
                    entity.vy = -entity.vy * bounce
                else
                    entity.vy = 0
                end
                contact.hitCeiling = true
                break
            end
        end
    end

    return previousBottom
end

local function resolveStairsAndElevator(world, entity, previousBottom, dropThroughPlatforms)
    local tilePx = Constants.TILE_SIZE

    if not dropThroughPlatforms and entity.vy >= -40 then
        local centerTileX = math.floor(entity.x / tilePx)
        local footTileY = math.floor((entity.y - 2) / tilePx)
        local checkRows = { footTileY - 1, footTileY, math.floor(entity.y / tilePx) }

        for _, stairYTile in ipairs(checkRows) do
            local stairTile = WorldGrid.getTile(world, centerTileX, stairYTile)
            if stairTile == TILE_ID.STAIR_R or stairTile == TILE_ID.STAIR_L then
                local fractionX = clamp((entity.x - centerTileX * tilePx) / tilePx, 0, 1)
                local stairSurfaceY = stairTile == TILE_ID.STAIR_R
                    and ((stairYTile + 1 - fractionX) * tilePx)
                    or ((stairYTile + fractionX) * tilePx)

                if entity.y >= stairSurfaceY - Constants.STAIR_SNAP_BELOW and previousBottom <= stairSurfaceY + Constants.STAIR_SNAP_ABOVE then
                    entity.y = stairSurfaceY
                    entity.vy = 0
                    entity.onGround = true
                    break
                end
            end
        end
    end

    if world.elevator and entity.vy >= 0 then
        local elevator = world.elevator
        local withinX = math.abs(WorldGrid.shortestHorizontalDistance(entity.x, elevator.x)) <= (elevator.w + entity.w) * 0.5 - 2
        if withinX and previousBottom <= elevator.y + 6 and entity.y >= elevator.y then
            entity.y = elevator.y
            entity.vy = 0
            entity.onGround = true
        end
    end
end

-- Moves an AABB body through the tile grid with automatic anti-tunneling substeps.
function Physics.moveAndCollide(world, entity, dt, dropThroughPlatforms)
    Physics.ensureBody(entity)
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    local wasOnGround = entity.onGround and true or false
    local contact = {
        onGround = false,
        landed = false,
        hitWall = false,
        hitCeiling = false,
        touchedHazard = false,
        impactVx = 0,
        impactVy = 0,
    }

    if safeDt <= 0 or not world then
        contact.onGround = wasOnGround
        return contact
    end

    local maxDisp = math.max(math.abs(entity.vx * safeDt), math.abs(entity.vy * safeDt))
    local substeps = math.min(MAX_SUBSTEPS, math.max(1, math.ceil(maxDisp / MAX_SUBSTEP_MOVE)))
    local subDt = safeDt / substeps

    for _ = 1, substeps do
        entity.onGround = false
        resolveHorizontalSubstep(world, entity, subDt, contact)
        local prevBottom = resolveVerticalSubstep(world, entity, subDt, dropThroughPlatforms, contact)
        resolveStairsAndElevator(world, entity, prevBottom, dropThroughPlatforms)
        if entity.onGround then
            contact.onGround = true
        end
    end

    entity.onGround = contact.onGround
    contact.landed = (not wasOnGround) and contact.onGround
    return contact
end

-- -----------------------------------------------------------------------------
-- 6. Unified Full-Frame Simulation Entry Points
-- -----------------------------------------------------------------------------

-- Runs ONE complete Newtonian physics tick for any AABB body (player, enemy, loot):
--   1. Integrate accumulated forces + gravity + aerodynamic drag
--   2. Solve active tether / pendulum / winch velocity constraint (if attached)
--   3. Substepped tile collision, restitution, stairs, elevator & hazards
function Physics.step(world, body, dt, options)
    Physics.ensureBody(body)
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    local opts = options or {}

    if not opts.skipForces then
        Physics.integrateForces(body, safeDt, opts.gravityOverride)
    end

    if body.tether then
        solveTetherConstraint(body, safeDt)
    end

    return Physics.moveAndCollide(world, body, safeDt, opts.dropThroughPlatforms and true or false)
end

-- Unified point-body step for bouncy projectiles (grenades) and particles.
function Physics.stepPoint(world, point, dt, options)
    local opts = options or {}
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    if safeDt <= 0 then
        return { hitWall = false, hitFloor = false }
    end

    point.x = safeNum(point.x, 0)
    point.y = safeNum(point.y, 0)
    point.vx = safeNum(point.vx, 0)
    point.vy = safeNum(point.vy, 0)

    local gravity = opts.gravityOverride ~= nil and opts.gravityOverride or Constants.GRAVITY_PER_SECOND
    local gravScale = point.gravityScale ~= nil and point.gravityScale or 1.0
    point.vy = point.vy + gravity * gravScale * safeDt

    local dragCoeff = point.drag or 0
    local linearDrag = point.linearDrag or 0
    if dragCoeff > 0 or linearDrag > 0 then
        local speed = math.sqrt(point.vx * point.vx + point.vy * point.vy)
        local damping = 1 / (1 + (linearDrag + dragCoeff * speed) * safeDt)
        point.vx = point.vx * damping
        point.vy = point.vy * damping
    end

    local bounce = point.restitution or 0
    local hitWall, hitFloor = false, false

    local nextX = WorldGrid.wrapPixelX(point.x + point.vx * safeDt)
    if world and WorldGrid.isSolid(world, math.floor(nextX / Constants.TILE_SIZE), math.floor(point.y / Constants.TILE_SIZE)) then
        hitWall = true
        if bounce > 0 then
            point.vx = -point.vx * bounce
        else
            point.vx = 0
        end
    else
        point.x = nextX
    end

    local nextY = point.y + point.vy * safeDt
    local txY = math.floor(point.x / Constants.TILE_SIZE)
    local tyY = math.floor(nextY / Constants.TILE_SIZE)
    local solidY = world and (WorldGrid.isSolid(world, txY, tyY) or (opts.collidePlatforms and point.vy > 0 and WorldGrid.isPlatform(world, txY, tyY)))
    if solidY then
        hitFloor = true
        if bounce > 0 and math.abs(point.vy) >= MIN_BOUNCE_SPEED then
            point.vy = -point.vy * bounce
        else
            point.vy = 0
        end
        point.vx = point.vx * (opts.floorFriction or 0.82)
    else
        point.y = nextY
    end

    return { hitWall = hitWall, hitFloor = hitFloor }
end

return Physics
