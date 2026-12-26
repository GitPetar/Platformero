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
local Formulas = require("src.config.formulas")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")

local Physics = {}

local TILE_ID = Tiles.ID
local MAX_STEP_DT = 0.05          -- Clamp lag spikes so nothing ever tunnels
local MAX_SUBSTEP_MOVE = 14       -- Substep whenever displacement exceeds 14px (< half tile)
local MAX_SUBSTEPS = 256          -- High loop-safety bound (~71,680 px/s @ 0.05s); never caps gameplay speed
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

-- Combines two coefficients of restitution (body + tile or creature + creature)
-- via geometric mean: e = sqrt(e1 * e2). If either is 0, effective bounce is 0.
function Physics.combineRestitution(e1, e2)
    local a = clamp(safeNum(e1, 0), 0, 1)
    local b = clamp(safeNum(e2, 0), 0, 1)
    if a <= 0 or b <= 0 then
        return 0
    end
    return math.sqrt(a * b)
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

-- Exact 1:1 two-body Newtonian collision impulse solver (conservation of linear momentum):
--   Normal (nx, ny) points from bodyA toward bodyB.
--   J = -(1 + e) * ((vB - vA) . n) / (1/mA + 1/mB)
--   Returns (impulseMag, closingSpeed) if bodies were approaching, else (0, 0).
function Physics.resolvePairCollision(bodyA, bodyB, nx, ny, restitution)
    if not bodyA or not bodyB then return 0, 0 end
    local nLen = math.sqrt(safeNum(nx, 0) ^ 2 + safeNum(ny, 0) ^ 2)
    if nLen < 1e-6 then
        nx, ny = 1, 0
    else
        nx, ny = nx / nLen, ny / nLen
    end

    local rvx = safeNum(bodyB.vx, 0) - safeNum(bodyA.vx, 0)
    local rvy = safeNum(bodyB.vy, 0) - safeNum(bodyA.vy, 0)
    local velAlongNormal = rvx * nx + rvy * ny
    if velAlongNormal >= 0 then
        return 0, 0
    end

    local invMassA = 1 / Physics.getMass(bodyA)
    local invMassB = 1 / Physics.getMass(bodyB)
    local e = clamp(safeNum(restitution, 0), 0, 1)
    local j = -(1 + e) * velAlongNormal / (invMassA + invMassB)

    bodyA.vx = safeNum(bodyA.vx, 0) - j * invMassA * nx
    bodyA.vy = safeNum(bodyA.vy, 0) - j * invMassA * ny
    bodyB.vx = safeNum(bodyB.vx, 0) + j * invMassB * nx
    bodyB.vy = safeNum(bodyB.vy, 0) + j * invMassB * ny
    return j, -velAlongNormal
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
    local gravity = gravityOverride ~= nil and safeNum(gravityOverride, 0) or Constants.GRAVITY

    -- 1. Accumulated forces + gravity (Semi-Implicit Euler)
    body.vx = body.vx + (body.fx * invMass) * safeDt
    body.vy = body.vy + (body.fy * invMass + gravity * body.gravityScale) * safeDt
    body.fx = 0
    body.fy = 0

    -- 2. Mass-scaled aerodynamic drag: F_drag = k1*v + k2*v^2 => a_drag = F_drag / m.
    --    At PLAYER_MASS (75 kg) dragMassScale == 1.0; heavier bodies carry greater inertia.
    local dragCoeff = body.drag
    local linearDrag = body.linearDrag
    if dragCoeff > 0 or linearDrag > 0 then
        local speed = math.sqrt(body.vx * body.vx + body.vy * body.vy)
        local dragMassScale = Constants.MASS_BASE * invMass
        local damping = 1 / (1 + (linearDrag + dragCoeff * speed) * dragMassScale * safeDt)
        body.vx = body.vx * damping
        body.vy = body.vy * damping
    end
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
    local pullForce = math.max(0, safeNum(tether.pullForce, Constants.GRAPPLE_BASE_PULL_FORCE))
    local minLen = tether.minLength or Constants.GRAPPLE_MIN_ROPE_LENGTH
    local maxLen = tether.maxLength or 350
    local invMass = 1 / body.mass

    -- Letting out slack (S) extends rope length; reeling in (W) takes up slack cleanly
    -- without shortening tether.length ahead of actual physical pull distance.
    if reelSpeed < 0 then
        tether.length = math.min(maxLen, tether.length - reelSpeed * dt)
    elseif reelSpeed > 0 and dist < tether.length then
        tether.length = math.max(minLen, dist)
    end

    if dist < 0.001 then
        tether.isTaut = false
        return
    end

    local nx = outX / dist
    local ny = outY / dist

    -- Apply optional tangential swing pump force along perpendicular to rope (F = m * a).
    local pumpForce = safeNum(tether.tangentialForce, 0)
    if pumpForce ~= 0 then
        local tx, ty = ny, -nx
        if tx < 0 then tx, ty = -tx, -ty end
        body.vx = body.vx + (tx * pumpForce * invMass) * dt
        body.vy = body.vy + (ty * pumpForce * invMass) * dt
        tether.tangentialForce = 0
    end

    -- Force-limited Newtonian winch motor: a_winch = pullForce / body.mass, capped at -reelSpeed.
    -- Heavier bodies accelerate slower and cannot vertically hoist if body.mass * g > pullForce.
    local isReelingIn = reelSpeed > 0 and dist > minLen and pullForce > 0
    if isReelingIn then
        local radialVel = body.vx * nx + body.vy * ny
        if radialVel > -reelSpeed then
            local maxDelta = (pullForce * invMass) * dt
            local needed = (-reelSpeed) - radialVel -- negative (inward)
            local delta = math.max(needed, -maxDelta)
            body.vx = body.vx + nx * delta
            body.vy = body.vy + ny * delta
        end
    end

    -- Passive non-stretching steel cable constraint (purely geometric; never pulls inward by itself).
    if dist >= tether.length - 1.0 then
        tether.isTaut = true

        local radialVel = body.vx * nx + body.vy * ny -- >0 moving away, <0 moving toward anchor
        local stretch = math.max(0, dist - tether.length)
        local correctionVel = math.min(Constants.GRAPPLE_MAX_CORRECTION_SPEED, stretch * Constants.GRAPPLE_STRETCH_CORRECTION_RATE)
        local desiredRadial = -correctionVel

        if radialVel > desiredRadial then
            local deltaRadial = desiredRadial - radialVel
            body.vx = body.vx + nx * deltaRadial
            body.vy = body.vy + ny * deltaRadial
        end

        -- Mass-scaled rope air damping (heavier swings conserve more momentum).
        local ropeDamp = tether.damping or Constants.GRAPPLE_SWING_DAMPING
        if ropeDamp > 0 then
            local effDamp = ropeDamp * (Constants.MASS_BASE * invMass)
            local factor = 1 / (1 + effDamp * dt)
            body.vx = body.vx * factor
            body.vy = body.vy * factor
        end
    else
        tether.isTaut = isReelingIn
    end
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
            local tileId = WorldGrid.getTile(world, rightTile, tileY)
            if Tiles.IS_SOLID[tileId] then
                local effE = Physics.combineRestitution(bounce, Tiles.getRestitution(tileId))
                if math.abs(entity.vx) > math.abs(contact.impactVx) then
                    contact.impactVx = entity.vx
                    contact.wallRestitution = effE
                end
                entity.x = WorldGrid.wrapPixelX(rightTile * tilePx - halfWidth - 0.01)
                if effE > 0 then
                    entity.vx = -entity.vx * effE
                else
                    entity.vx = 0
                end
                contact.hitWall = true
                break
            end
        end
    elseif entity.vx < 0 then
        for tileY = topTile, bottomTile do
            local tileId = WorldGrid.getTile(world, leftTile, tileY)
            if Tiles.IS_SOLID[tileId] then
                local effE = Physics.combineRestitution(bounce, Tiles.getRestitution(tileId))
                if math.abs(entity.vx) > math.abs(contact.impactVx) then
                    contact.impactVx = entity.vx
                    contact.wallRestitution = effE
                end
                entity.x = WorldGrid.wrapPixelX((leftTile + 1) * tilePx + halfWidth + 0.01)
                if effE > 0 then
                    entity.vx = -entity.vx * effE
                else
                    entity.vx = 0
                end
                contact.hitWall = true
                break
            end
        end
    end
end

local function dampHorizontalByJumpWork(entity)
    local jv = entity.jumpVel or 0
    if jv <= 0 or entity.vx == 0 then
        return
    end
    local m = Physics.getMass(entity)
    local horizKE = 0.5 * m * entity.vx * entity.vx
    local jumpWork = 0.5 * m * jv * jv
    local remKE = math.max(0, horizKE - jumpWork)
    local newSpeed = math.sqrt((2 * remKE) / m)
    entity.vx = (entity.vx > 0 and newSpeed or -newSpeed)
end

local function resolveVerticalSubstep(world, entity, dt, dropThroughPlatforms, contact)
    local tilePx = Constants.TILE_SIZE
    local halfWidth = entity.w * 0.5
    local bounce = entity.restitution or 0
    local previousBottom = entity.y
    local legAbsorbSpeed = (entity.jumpVel and entity.jumpVel > 0) and (entity.jumpVel * Constants.SAFE_LANDING_JUMP_MULT) or 0
    local restThreshold = Constants.GRAVITY * (entity.gravityScale or 1.0) * dt

    entity.y = entity.y + entity.vy * dt

    local leftTile = math.floor((entity.x - halfWidth + 2) / tilePx)
    local rightTile = math.floor((entity.x + halfWidth - 2.01) / tilePx)

    if entity.vy >= 0 then
        local bottomTile = math.floor(entity.y / tilePx)
        local prevBottomTile = math.floor((previousBottom - 1) / tilePx)
        for tileX = leftTile, rightTile do
            local tileId = WorldGrid.getTile(world, tileX, bottomTile)
            if Tiles.IS_SOLID[tileId] then
                local effE = Physics.combineRestitution(bounce, Tiles.getRestitution(tileId))
                if entity.vy > contact.impactVy then
                    contact.impactVy = entity.vy
                    contact.floorRestitution = effE
                end
                entity.y = bottomTile * tilePx
                if effE > 0 and entity.vy > legAbsorbSpeed and entity.vy > restThreshold then
                    entity.vy = -entity.vy * effE
                    dampHorizontalByJumpWork(entity)
                else
                    entity.vy = 0
                    entity.onGround = true
                end
                break
            elseif tileId == TILE_ID.CATWALK and not dropThroughPlatforms and prevBottomTile < bottomTile then
                local effE = Physics.combineRestitution(bounce, Tiles.getRestitution(tileId))
                if entity.vy > contact.impactVy then
                    contact.impactVy = entity.vy
                    contact.floorRestitution = effE
                end
                entity.y = bottomTile * tilePx
                if effE > 0 and entity.vy > legAbsorbSpeed and entity.vy > restThreshold then
                    entity.vy = -entity.vy * effE
                    dampHorizontalByJumpWork(entity)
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
            local tileId = WorldGrid.getTile(world, tileX, topTile)
            if Tiles.IS_SOLID[tileId] then
                local effE = Physics.combineRestitution(bounce, Tiles.getRestitution(tileId))
                local upSpeed = math.abs(entity.vy)
                if upSpeed > (contact.ceilingImpactVy or 0) then
                    contact.ceilingImpactVy = upSpeed
                    contact.ceilingRestitution = effE
                end
                entity.y = (topTile + 1) * tilePx + entity.h
                if effE > 0 then
                    entity.vy = -entity.vy * effE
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

-- Checks whether a body standing at (x, bottomY) has solid ceiling clearance
-- for targetHeight (used before uncrouching so players never clip into roofs).
function Physics.hasCeilingClearance(world, x, bottomY, width, targetHeight)
    if not world then return true end
    local tilePx = Constants.TILE_SIZE
    local halfWidth = (width or 24) * 0.5
    local leftTile = math.floor((x - halfWidth + 2) / tilePx)
    local rightTile = math.floor((x + halfWidth - 2.01) / tilePx)
    local topTile = math.floor((bottomY - targetHeight + 2) / tilePx)
    local bottomTile = math.floor((bottomY - 2) / tilePx)
    for tileY = topTile, bottomTile do
        for tileX = leftTile, rightTile do
            local tileId = WorldGrid.getTile(world, tileX, tileY)
            if Tiles.IS_SOLID[tileId] then
                return false
            end
        end
    end
    return true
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
        ceilingImpactVy = 0,
        wallRestitution = 0,
        floorRestitution = 0,
        ceilingRestitution = 0,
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

    local gravity = opts.gravityOverride ~= nil and opts.gravityOverride or Constants.GRAVITY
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
    local txX = math.floor(nextX / Constants.TILE_SIZE)
    local tyX = math.floor(point.y / Constants.TILE_SIZE)
    local tileXId = world and WorldGrid.getTile(world, txX, tyX) or 0
    if world and Tiles.IS_SOLID[tileXId] then
        hitWall = true
        local effE = Physics.combineRestitution(bounce, Tiles.getRestitution(tileXId))
        if effE > 0 then
            point.vx = -point.vx * effE
        else
            point.vx = 0
        end
    else
        point.x = nextX
    end

    local nextY = point.y + point.vy * safeDt
    local txY = math.floor(point.x / Constants.TILE_SIZE)
    local tyY = math.floor(nextY / Constants.TILE_SIZE)
    local tileYId = world and WorldGrid.getTile(world, txY, tyY) or 0
    local solidY = world and (Tiles.IS_SOLID[tileYId] or (opts.collidePlatforms and point.vy > 0 and tileYId == TILE_ID.CATWALK))
    if solidY then
        hitFloor = true
        local effE = Physics.combineRestitution(bounce, Tiles.getRestitution(tileYId))
        local pointRest = math.abs(gravity * gravScale * safeDt)
        if effE > 0 and (point.vy < 0 or point.vy > pointRest) then
            point.vy = -point.vy * effE
        else
            point.vy = 0
        end
        if opts.floorFriction then point.vx = point.vx * opts.floorFriction end
    else
        point.y = nextY
    end

    return { hitWall = hitWall, hitFloor = hitFloor }
end

-- -----------------------------------------------------------------------------
-- 7. Unified Kinetic Collision Damage (Tile Mass & Creature-to-Creature)
-- -----------------------------------------------------------------------------
-- Computes raw kinetic collision damage absorbed by a body of `selfMass`
-- colliding with an object of `otherMass` (e.g. Constants.TILE_WALL_MASS for
-- walls/ground/ceiling, or another creature's mass) at relative `impactSpeed`:
--   massShare = otherMass / (selfMass + otherMass)
--   rawDamage = 0.5 * selfMass * excessSpeed^2 * COLLISION_ENERGY_TO_DAMAGE * massShare
-- Energy conserved across rebound (e^2) + deformation/damage (1 - e^2):
--   rawDamage = (1 - e^2) * 0.5 * selfMass * excessSpeed^2 * K * (otherMass / (selfMass + otherMass))
function Physics.computeImpactDamage(selfMass, otherMass, impactSpeed, safeSpeed, restitution)
    local speed = math.abs(safeNum(impactSpeed, 0))
    local safe = math.max(0, safeNum(safeSpeed, 0))
    local excess = speed - safe
    if excess <= 0 then
        return 0
    end
    local m1 = math.max(MIN_MASS, safeNum(selfMass, 50))
    local m2 = math.max(MIN_MASS, safeNum(otherMass, Constants.TILE_WALL_MASS))
    local e = clamp(safeNum(restitution, 0), 0, 1)
    local massShare = m2 / (m1 + m2)
    local damageEnergyShare = 1.0 - (e * e)
    return Formulas.collisionRawDamage(m1, m2, excess, e)
end

-- Converts knockback kinetic energy E_kb = (M_p / (M_p + M_t)) * E into
-- exact physical knockback speed using COLLISION_ENERGY_TO_DAMAGE (uncapped) so an
-- immediate wall slam recovers ~ (1 - e^2) * E_kb raw damage (energy-conserving).
function Physics.knockbackSpeedFromEnergy(kbEnergy, targetMass)
    local e = math.max(0, safeNum(kbEnergy, 0))
    local m = math.max(MIN_MASS, safeNum(targetMass, 50))
    if e <= 0 or Constants.DAMAGE_PER_JOULE <= 0 then
        return 0
    end
    return Formulas.knockbackSpeed(e / Constants.DAMAGE_PER_JOULE, m)
end

-- Mass-scaled collision Penetration (Square-Cube Law):
--   Wall/floor/ceiling hit uses self mass; creature-to-creature ram uses opposing creature mass.
function Physics.collisionPenetrationFromMass(mass)
    local m = math.max(MIN_MASS, safeNum(mass, Constants.MASS_BASE))
    return m * Constants.COLLISION_PEN_PER_KG
end

-- Returns true only when post-mitigation collision damage is >= COLLISION_MIN_HP_RATIO of maxHP.
-- Minor scuffs below the % maxHP cushion are silently ignored (no safe speed threshold).
function Physics.shouldApplyCollisionDamage(mitigatedDamage, maxHP)
    local threshold = math.max(0, safeNum(maxHP, 100)) * Constants.COLLISION_MIN_HP_RATIO
    return safeNum(mitigatedDamage, 0) >= threshold
end

-- -----------------------------------------------------------------------------
-- 8. Projectile Kinetic Energy <-> Impact Velocity Conversion
-- -----------------------------------------------------------------------------
-- Launch velocity from projectile kinetic energy & mass (uncapped; swept collision prevents tunneling):
--   v0 = sqrt(2 * E * PROJECTILE_KE_SPEED_SCALE / projMass)
function Physics.projectileSpeedFromEnergy(energy, projMass)
    local e = math.max(0, safeNum(energy, 0))
    local m = math.max(MIN_MASS, safeNum(projMass, 1.0))
    return Formulas.muzzleSpeed(e / Constants.DAMAGE_PER_JOULE, m)
end

-- Actual kinetic energy delivered on impact at relative speed `impactSpeed`:
--   E_impact = 0.5 * projMass * impactSpeed^2 / PROJECTILE_KE_SPEED_SCALE
function Physics.projectileEnergyFromSpeed(impactSpeed, projMass)
    local v = math.abs(safeNum(impactSpeed, 0))
    local m = math.max(MIN_MASS, safeNum(projMass, 1.0))
    return Formulas.rawKineticDamage(Formulas.impactKE(m, v))
end

return Physics
