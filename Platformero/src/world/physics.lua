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
local Factions = require("src.config.factions")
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
    if a >= 1.0 or b >= 1.0 then
        return 1.0
    end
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
    if not Factions.canCollide(bodyA, bodyB) then return 0, 0 end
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

-- Universal horizontal locomotion motor shared identically by Player, Raiders, Stalkers,
-- Guards, and Neural Lab fighters (Player == Creature policy):
--   - Grounded + recoilLockTimer > 0: yields motor to crouch-braced ground friction so heavy recoil visibly slides.
--   - Grounded: accelerates via CREATURE_GROUND_ACCEL * groundAccelMult * motorMassRatio * surfaceFriction,
--     and brakes via CREATURE_GROUND_FRICTION * crouchBraceMult when above maxMoveSpeed or stopping.
--   - Airborne: steers via CREATURE_AIR_ACCEL / CREATURE_AIR_BRAKE, and ALWAYS conserves high-speed
--     slingshot velocity (|vx| >= maxMoveSpeed) when pushing in the same direction!
function Physics.applyCreatureHorizontalMotor(body, moveDir, maxMoveSpeed, dt, sepVx)
    local massRatio = body.motorMassRatio or (((body.baseMass or Constants.MASS_BASE) * math.sqrt(body.strengthMult or 1.0)) / Physics.getMass(body))
    local isCrouching = body.crouching and body.onGround
    local crouchBraceMult = isCrouching and Constants.HUMANOID_CROUCH_BRACING_MULT or 1.0
    local surfFriction = body.groundFriction or 1.0
    local dir = moveDir or 0
    local speedCap = math.max(0, maxMoveSpeed or body.speed or Constants.WALK_SPEED_BASE)
    local sep = sepVx or 0

    if body.onGround then
        if (body.recoilLockTimer or 0) > 0 then
            Physics.applyGroundFriction(body, Constants.CREATURE_GROUND_FRICTION * massRatio * crouchBraceMult * surfFriction, dt)
        elseif dir ~= 0 or math.abs(sep) > 2 then
            local targetVx = dir * speedCap + sep
            local accel = (math.abs(body.vx or 0) > math.abs(targetVx) and (body.vx * targetVx) > 0)
                and (Constants.CREATURE_GROUND_FRICTION * massRatio * crouchBraceMult * surfFriction)
                or (Constants.CREATURE_GROUND_ACCEL * (body.groundAccelMult or 1.0) * massRatio * math.max(Constants.MIN_SURFACE_ACCEL_MULT, surfFriction))
            Physics.accelerateTowardsX(body, targetVx, accel, dt)
        else
            Physics.applyGroundFriction(body, Constants.CREATURE_GROUND_FRICTION * massRatio * crouchBraceMult * surfFriction, dt)
        end
    else
        if dir ~= 0 then
            local vx = body.vx or 0
            local pushingSameDir = (vx * dir) > 0
            if pushingSameDir and math.abs(vx) >= speedCap then
                -- Conserve higher mid-air momentum (grapple slingshots, explosions, knockback)!
            else
                local baseAccel = pushingSameDir and Constants.CREATURE_AIR_ACCEL or Constants.CREATURE_AIR_BRAKE
                Physics.accelerateTowardsX(body, dir * speedCap + sep, baseAccel * massRatio, dt)
            end
        elseif math.abs(sep) > 2 then
            Physics.accelerateTowardsX(body, sep, Constants.CREATURE_AIR_ACCEL * massRatio, dt)
        end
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
    --    At MASS_BASE (75 kg) dragMassScale == 1.0; heavier bodies carry greater inertia.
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
-- 4. Unified Velocity-Consistent Tether / Physical Hook / Corner-Wrapping Rope
-- -----------------------------------------------------------------------------
-- All rope tension, winch reeling, weighted hook projectile motion, and convex
-- corner wrapping operate strictly inside Physics.lua in VELOCITY SPACE so:
--   - Canceling the tether at ANY instant preserves 100% of momentum.
--   - The grappling hook is a persistent physical body with mass (bounces,
--     slides, arcs under gravity, never glues to flat walls, never vanishes).
--   - The rope dynamically wraps & unwraps around exposed solid tile corners
--     so humanoids can lob hooks over walls, snag ledges, and climb right over!

local function segmentHitsSolid(world, x1, y1, x2, y2)
    if not world then return false, nil, nil end
    local dx = WorldGrid.shortestHorizontalDistance(x2, x1, world)
    local dy = y2 - y1
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist <= 6 then
        return false, nil, nil
    end
    local steps = math.max(1, math.floor(dist / 6))
    local tilePx = Constants.TILE_SIZE
    local margin = 3.0
    for i = 1, steps - 1 do
        local t = i / steps
        local along = t * dist
        if along > margin and (dist - along) > margin then
            local px = WorldGrid.wrapPixelX(x1 + dx * t, world)
            local py = y1 + dy * t
            local tx = math.floor(px / tilePx)
            local ty = math.floor(py / tilePx)
            if WorldGrid.isSolid(world, tx, ty) then
                return true, tx, ty
            end
        end
    end
    return false, nil, nil
end

function Physics.isTileBiteableSolid(world, tx, ty)
    if not world then return false end
    local tid = WorldGrid.getTile(world, tx, ty)
    return Tiles.IS_SOLID[tid] == true and tid ~= TILE_ID.BOUNCY_WALL
end

function Physics.isPointNearBiteableSolid(world, x, y, radius)
    if not world then return false end
    local r = radius or 6
    local tilePx = Constants.TILE_SIZE
    local offsets = { { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }
    for i = 1, #offsets do
        local px = WorldGrid.wrapPixelX(x + offsets[i][1], world)
        local py = y + offsets[i][2]
        if Physics.isTileBiteableSolid(world, math.floor(px / tilePx), math.floor(py / tilePx)) then
            return true
        end
    end
    return false
end

local function emitExposedCorners(world, tx, ty, out)
    if not WorldGrid.isSolid(world, tx, ty) then return end
    local isBouncy = (WorldGrid.getTile(world, tx, ty) == TILE_ID.BOUNCY_WALL)
    local tilePx = Constants.TILE_SIZE
    local eps = Constants.GRAPPLE_CORNER_EPS
    local x0 = tx * tilePx
    local x1 = x0 + tilePx
    local y0 = ty * tilePx
    local y1 = y0 + tilePx

    local sL = WorldGrid.isSolid(world, tx - 1, ty)
    local sR = WorldGrid.isSolid(world, tx + 1, ty)
    local sU = WorldGrid.isSolid(world, tx, ty - 1)
    local sD = WorldGrid.isSolid(world, tx, ty + 1)

    if not sL and not sU and not WorldGrid.isSolid(world, tx - 1, ty - 1) then
        out[#out + 1] = { x = WorldGrid.wrapPixelX(x0 - eps, world), y = y0 - eps, bouncy = isBouncy }
    end
    if not sR and not sU and not WorldGrid.isSolid(world, tx + 1, ty - 1) then
        out[#out + 1] = { x = WorldGrid.wrapPixelX(x1 + eps, world), y = y0 - eps, bouncy = isBouncy }
    end
    if not sL and not sD and not WorldGrid.isSolid(world, tx - 1, ty + 1) then
        out[#out + 1] = { x = WorldGrid.wrapPixelX(x0 - eps, world), y = y1 + eps, bouncy = isBouncy }
    end
    if not sR and not sD and not WorldGrid.isSolid(world, tx + 1, ty + 1) then
        out[#out + 1] = { x = WorldGrid.wrapPixelX(x1 + eps, world), y = y1 + eps, bouncy = isBouncy }
    end
end

local function pointInSweptTriangle(px, py, ax, ay, bx, by)
    -- Tests if corner P sits inside triangle (O=(0,0), A=prevRel, B=currRel) with small margin.
    local c1 = ax * py - ay * px
    local c2 = (bx - ax) * (py - ay) - (by - ay) * (px - ax)
    local c3 = -bx * (py - by) + by * (px - bx)
    local area = ax * by - ay * bx
    if math.abs(area) < 1e-4 then return false end
    local tol = 2.5 * math.sqrt(math.max(1, math.abs(area)))
    if area > 0 then
        return c1 >= -tol and c2 >= -tol and c3 >= -tol
    end
    return c1 <= tol and c2 <= tol and c3 <= tol
end

local function pivotMatchesExisting(pivots, px, py, world)
    for i = 1, #pivots do
        local p = pivots[i]
        local dx = WorldGrid.shortestHorizontalDistance(px, p.x, world)
        local dy = py - p.y
        if dx * dx + dy * dy < 25 then
            return true
        end
    end
    return false
end

local function wrapSegment(world, tether, fixedX, fixedY, prevX, prevY, currX, currY, isBodySide)
    if not world or not tether or not tether.pivots then return end
    local tilePx = Constants.TILE_SIZE
    local maxPivots = Constants.GRAPPLE_MAX_PIVOTS
    local pivots = tether.pivots

    for _ = 1, 3 do
        if #pivots >= maxPivots then break end
        local hit, hitTx, hitTy = segmentHitsSolid(world, fixedX, fixedY, currX, currY)
        if not hit then break end

        local ax = WorldGrid.shortestHorizontalDistance(prevX, fixedX, world)
        local ay = prevY - fixedY
        local bx = WorldGrid.shortestHorizontalDistance(currX, fixedX, world)
        local by = currY - fixedY

        local minRx = math.min(0, ax, bx) - tilePx * 1.5
        local maxRx = math.max(0, ax, bx) + tilePx * 1.5
        local minRy = math.min(0, ay, by) - tilePx * 1.5
        local maxRy = math.max(0, ay, by) + tilePx * 1.5

        local baseTx = math.floor(fixedX / tilePx)
        local baseTy = math.floor(fixedY / tilePx)
        local tx0 = math.max(baseTx - 14, math.floor((fixedX + minRx) / tilePx))
        local tx1 = math.min(baseTx + 14, math.floor((fixedX + maxRx) / tilePx))
        local ty0 = math.max(math.max(0, baseTy - 14), math.floor((fixedY + minRy) / tilePx))
        local ty1 = math.min(math.min(world.H - 1, baseTy + 14), math.floor((fixedY + maxRy) / tilePx))
        if hitTx then
            -- Ensure hit tile neighborhood is included
            local hRx = WorldGrid.shortestHorizontalDistance((hitTx + 0.5) * tilePx, fixedX, world)
            local hOffX = math.floor((fixedX + hRx) / tilePx)
            if hOffX - 1 < tx0 then tx0 = math.max(baseTx - 14, hOffX - 1) end
            if hOffX + 1 > tx1 then tx1 = math.min(baseTx + 14, hOffX + 1) end
            if hitTy - 1 < ty0 then ty0 = math.max(0, hitTy - 1) end
            if hitTy + 1 > ty1 then ty1 = math.min(world.H - 1, hitTy + 1) end
        end

        local corners = {}
        for ty = ty0, ty1 do
            for tx = tx0, tx1 do
                emitExposedCorners(world, tx, ty, corners)
            end
        end

        local aLen = math.sqrt(ax * ax + ay * ay)
        local bestCorner = nil
        local bestAngle = math.huge
        local bestDist = math.huge
        local bestFallback = nil
        local bestFallbackLen = math.huge

        for ci = 1, #corners do
            local c = corners[ci]
            if not pivotMatchesExisting(pivots, c.x, c.y, world) then
                local cx = WorldGrid.shortestHorizontalDistance(c.x, fixedX, world)
                local cy = c.y - fixedY
                local cDistSq = cx * cx + cy * cy
                local toCurX = bx - cx
                local toCurY = by - cy
                local curDistSq = toCurX * toCurX + toCurY * toCurY
                if cDistSq > 25 and curDistSq > 25 then
                    local cDist = math.sqrt(cDistSq)
                    local curDist = math.sqrt(curDistSq)
                    if not segmentHitsSolid(world, fixedX, fixedY, c.x, c.y) then
                        if aLen > 1 and pointInSweptTriangle(cx, cy, ax, ay, bx, by) then
                            local cosA = clamp((ax * cx + ay * cy) / (aLen * cDist), -1, 1)
                            local ang = math.acos(cosA)
                            if ang < bestAngle - 1e-4 or (math.abs(ang - bestAngle) <= 1e-4 and cDist < bestDist) then
                                bestAngle = ang
                                bestDist = cDist
                                bestCorner = { x = c.x, y = c.y, cx = cx, cy = cy, bouncy = c.bouncy }
                            end
                        end
                        local pathLen = cDist + curDist
                        if pathLen < bestFallbackLen then
                            bestFallbackLen = pathLen
                            bestFallback = { x = c.x, y = c.y, cx = cx, cy = cy, bouncy = c.bouncy }
                        end
                    end
                end
            end
        end

        local chosen = bestCorner or bestFallback
        if not chosen then break end

        -- Canonical winding sign in ordered polyline: hook -> pivots[1..k] -> body
        local crossVal
        local pivBouncy = chosen.bouncy and true or false
        if isBodySide then
            crossVal = chosen.cx * (by - chosen.cy) - chosen.cy * (bx - chosen.cx)
            pivots[#pivots + 1] = { x = chosen.x, y = chosen.y, sign = (crossVal >= 0) and 1 or -1, bouncy = pivBouncy }
        else
            local v1x = chosen.cx - bx
            local v1y = chosen.cy - by
            crossVal = v1x * (-chosen.cy) - v1y * (-chosen.cx)
            table.insert(pivots, 1, { x = chosen.x, y = chosen.y, sign = (crossVal >= 0) and 1 or -1, bouncy = pivBouncy })
        end

        fixedX = chosen.x
        fixedY = chosen.y
        prevX = chosen.x
        prevY = chosen.y
    end
end

local function unwrapPivots(world, tether, hookX, hookY, attachX, attachY)
    local pivots = tether and tether.pivots
    if not world or not pivots or #pivots == 0 then return end

    -- Body-side unwrap
    while #pivots > 0 do
        local piv = pivots[#pivots]
        local prevX, prevY
        if #pivots > 1 then
            prevX, prevY = pivots[#pivots - 1].x, pivots[#pivots - 1].y
        else
            prevX, prevY = hookX, hookY
        end
        local v1x = WorldGrid.shortestHorizontalDistance(piv.x, prevX, world)
        local v1y = piv.y - prevY
        local v2x = WorldGrid.shortestHorizontalDistance(attachX, piv.x, world)
        local v2y = attachY - piv.y
        local crossNow = v1x * v2y - v1y * v2x
        if (crossNow * piv.sign) <= 0 and not segmentHitsSolid(world, prevX, prevY, attachX, attachY) then
            pivots[#pivots] = nil
        else
            break
        end
    end

    -- Hook-side unwrap (safe even if hook is moving/sliding behind a ledge)
    while #pivots > 0 do
        local piv = pivots[1]
        local nextX, nextY
        if #pivots > 1 then
            nextX, nextY = pivots[2].x, pivots[2].y
        else
            nextX, nextY = attachX, attachY
        end
        local v1x = WorldGrid.shortestHorizontalDistance(piv.x, hookX, world)
        local v1y = piv.y - hookY
        local v2x = WorldGrid.shortestHorizontalDistance(nextX, piv.x, world)
        local v2y = nextY - piv.y
        local crossNow = v1x * v2y - v1y * v2x
        if (crossNow * piv.sign) <= 0 and not segmentHitsSolid(world, hookX, hookY, nextX, nextY) then
            table.remove(pivots, 1)
        else
            break
        end
    end
end

-- Returns the exact world attachment point on a tethered targetBody (floating platform
-- impact offset when set, or center of mass / torso for enemies).
function Physics.getTargetAttachPoint(tether, world)
    local target = tether and tether.targetBody
    if not target then
        local hook = tether and tether.hookBody
        return (hook and hook.x) or (tether and tether.anchorX) or 0,
               (hook and hook.y) or (tether and tether.anchorY) or 0
    end
    local ox = tether.targetOffsetX or 0
    local oy = (tether.targetOffsetY ~= nil) and tether.targetOffsetY or (-(target.h or 32) * 0.5)
    return WorldGrid.wrapPixelX((target.x or 0) + ox, world), (target.y or 0) + oy
end

-- Computes total polyline rope length (hook -> wrapped corner pivots -> body shoulder).
-- Also returns wrappedLen (hook -> pivots[#pivots]) and activeAnchor (x, y).
function Physics.computeRopeLength(body, tether, world)
    if not tether then return 0, 0, 0, 0 end
    local attachX = body.x
    local attachY = body.y + (tether.offsetY or 0)
    local pivots = tether.pivots
    local hook = tether.hookBody
    local endX = hook and hook.x or tether.anchorX
    local endY = hook and hook.y or tether.anchorY
    if tether.targetBody then
        endX, endY = Physics.getTargetAttachPoint(tether, world)
    end

    local wrappedLen = 0
    local ax, ay = endX, endY
    if pivots and #pivots > 0 then
        for i = 1, #pivots do
            local p = pivots[i]
            local sdx = WorldGrid.shortestHorizontalDistance(p.x, ax, world)
            local sdy = p.y - ay
            wrappedLen = wrappedLen + math.sqrt(sdx * sdx + sdy * sdy)
            ax, ay = p.x, p.y
        end
    end
    local dx = WorldGrid.shortestHorizontalDistance(attachX, ax, world)
    local dy = attachY - ay
    local activeDist = math.sqrt(dx * dx + dy * dy)
    return wrappedLen + activeDist, wrappedLen, ax, ay
end

-- Spawns a unified physical grappling hook tether with a weighted persistent claw projectile
-- and applies Newton's 3rd Law launch recoil to the shooter (Player or AI humanoid).
function Physics.createGrappleTether(body, hookItem, aimAngle, world, opts)
    local offsetY = (body and body.crouching) and Constants.HUMANOID_CROUCH_SHOULDER_Y or Constants.HUMANOID_STANDING_SHOULDER_Y
    local shoulderX = body.x or 0
    local shoulderY = (body.y or 0) + offsetY
    local itemMass = (hookItem and hookItem.mass) or 4.0
    local hookMass = (hookItem and hookItem.hookMass) or math.max(Constants.GRAPPLE_HOOK_MIN_MASS, itemMass * Constants.GRAPPLE_HOOK_MASS_RATIO)
    local launchSpeed = (hookItem and hookItem.launchSpeed) or 950
    local maxRange = (hookItem and hookItem.range) or 280
    local cosA, sinA = math.cos(aimAngle or 0), math.sin(aimAngle or 0)

    -- Newton's 3rd Law recoil momentum on launch (respecting grounded leg bracing)
    local jx = -cosA * hookMass * launchSpeed * Constants.RECOIL_MOMENTUM_SCALE
    local jy = -sinA * hookMass * launchSpeed * Constants.RECOIL_MOMENTUM_SCALE
    if body.onGround then
        local jBrace = (body.computeGroundBraceImpulse and body:computeGroundBraceImpulse()) or 0
        if math.abs(jx) <= jBrace then
            jx = 0
        else
            jx = (jx > 0) and (jx - jBrace) or (jx + jBrace)
        end
        if jy > 0 then jy = 0 end
    end
    if body.applyRecoilImpulse then
        body:applyRecoilImpulse(jx, jy)
    elseif jx ~= 0 or jy ~= 0 then
        Physics.applyImpulse(body, jx, jy)
    end

    local inherit = Constants.PROJECTILE_INHERIT_VELOCITY
    local hookBody = {
        x = shoulderX,
        y = shoulderY,
        prevX = shoulderX,
        prevY = shoulderY,
        vx = (body.vx or 0) * inherit + cosA * launchSpeed,
        vy = (body.vy or 0) * inherit + sinA * launchSpeed,
        mass = math.max(MIN_MASS, hookMass),
        restitution = Constants.GRAPPLE_HOOK_RESTITUTION,
        gravityScale = 1.0,
        drag = Constants.GRAPPLE_HOOK_DRAG_COEFF,
        snagged = false,
        snagKind = nil,
        passedRetractAnchor = false,
        onGround = false,
        onBiteableGround = false,
        hitWall = false,
        hitBiteableWall = false,
        wallDir = 0,
    }

    return {
        hookBody = hookBody,
        pivots = {},
        targetBody = nil,
        targetOffsetX = nil,
        targetOffsetY = nil,
        anchorX = shoulderX,
        anchorY = shoulderY,
        offsetY = offsetY,
        length = maxRange,
        minLength = Constants.GRAPPLE_MIN_ROPE_LENGTH,
        maxLength = maxRange,
        clawOpen = (opts and opts.clawOpen == true) or false,
        slackMode = (not opts or opts.slackMode ~= false),
        reelingHook = false,
        forceRetract = false,
        reelSpeed = 0,
        pullForce = (hookItem and hookItem.pullForce) or Constants.GRAPPLE_BASE_PULL_FORCE,
        tangentialForce = 0,
        damping = Constants.GRAPPLE_SWING_DAMPING,
        isTaut = false,
        prevAttachX = shoulderX,
        prevAttachY = shoulderY,
        stowed = false,
        justSnagged = false,
    }
end

-- Checks if a point-like hook head resting/sliding behind a corner or wall top has physically snagged.
local function checkHookSnag(world, hook, tether, tx, ty, pdx, pdy, hitBiteableWall, hitBiteableFloor, hitBiteableCeiling, attachX, attachY)
    local pivots = tether.pivots
    -- 1. Retract-mode anchors (CATWALK, GRAPPLE_BG, TREE_TRUNK, PILLAR)
    if WorldGrid.getGrappleMode(world, tx, ty) == "retract" then
        hook.snagged = true
        hook.snagKind = "retract"
        hook.vx, hook.vy = 0, 0
        tether.reelingHook = false
        tether.justSnagged = true
        return true
    end

    local tilePx = Constants.TILE_SIZE
    -- 2. Ledge lip / rooftop edge catch when sliding across top of a biteable solid wall/floor toward pull direction
    if Physics.isTileBiteableSolid(world, tx, ty + 1) and math.abs(pdx) > 0.12 then
        local stepX = pdx > 0 and 1 or -1
        local edgeAhead = not WorldGrid.isSolid(world, tx + stepX, ty + 1)
        local stepAhead = Physics.isTileBiteableSolid(world, tx + stepX, ty)
        if edgeAhead or stepAhead then
            hook.x = WorldGrid.wrapPixelX(stepX > 0 and ((tx + 1) * tilePx - 2) or (tx * tilePx + 2), world)
            hook.y = (ty + 1) * tilePx - 2
            hook.vx, hook.vy = 0, 0
            hook.snagged = true
            hook.snagKind = "ledge"
            tether.reelingHook = false
            tether.justSnagged = true
            return true
        end
    end

    -- 3. Wrapped wall corner catch: hook pulled against a biteable solid corner or pinned behind a non-bouncy wrap pivot
    if pivots and #pivots >= 1 then
        local p1 = pivots[1]
        if not p1.bouncy then
            local d1x = WorldGrid.shortestHorizontalDistance(p1.x, hook.x, world)
            local d1y = p1.y - hook.y
            local nearPivot = (d1x * d1x + d1y * d1y) <= 225 -- 15 px
            local behindCorner = hitBiteableWall or hitBiteableFloor or hitBiteableCeiling
                or (hook.onBiteableGround == true)
                or (nearPivot and Physics.isPointNearBiteableSolid(world, p1.x, p1.y, 8))
            if behindCorner then
                hook.vx, hook.vy = 0, 0
                hook.snagged = true
                hook.snagKind = "corner"
                tether.reelingHook = false
                tether.justSnagged = true
                return true
            end
        end
    end

    -- 4. Clean return stow when no pivots remain and hook reaches shoulder
    if not pivots or #pivots == 0 then
        local sdx = WorldGrid.shortestHorizontalDistance(attachX, hook.x, world)
        local sdy = attachY - hook.y
        if sdx * sdx + sdy * sdy <= Constants.GRAPPLE_STOW_DIST * Constants.GRAPPLE_STOW_DIST then
            tether.stowed = true
            tether.reelingHook = false
            return true
        end
    end

    return false
end

-- Steps the persistent weighted grappling hook projectile inside Physics.lua (exported for tests/helpers).
function Physics.stepGrappleHook(world, body, tether, dt)
    local hook = tether and tether.hookBody
    if not hook then return end
    tether.justSnagged = false

    local attachX = body.x
    local attachY = body.y + (tether.offsetY or 0)
    local target = tether.targetBody
    if target then
        hook.x, hook.y = Physics.getTargetAttachPoint(tether, world)
        hook.vx = target.vx or 0
        hook.vy = target.vy or 0
        hook.snagged = true
        tether.prevAttachX = attachX
        tether.prevAttachY = attachY
        return
    end

    if hook.snagged then
        -- Still allow body-side rope wrapping/unwrapping while swinging around walls!
        local pivots = tether.pivots
        local fixedX, fixedY
        if pivots and #pivots > 0 then
            fixedX, fixedY = pivots[#pivots].x, pivots[#pivots].y
        else
            fixedX, fixedY = hook.x, hook.y
        end
        wrapSegment(world, tether, fixedX, fixedY, tether.prevAttachX or attachX, tether.prevAttachY or attachY, attachX, attachY, true)
        unwrapPivots(world, tether, hook.x, hook.y, attachX, attachY)
        tether.prevAttachX = attachX
        tether.prevAttachY = attachY
        return
    end

    hook.prevX = hook.x
    hook.prevY = hook.y
    hook.hitWall = false
    hook.hitBiteableWall = false
    hook.wallDir = 0

    local tilePx = Constants.TILE_SIZE
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    local hookMass = math.max(MIN_MASS, hook.mass or Constants.GRAPPLE_HOOK_MIN_MASS)
    local dragMassScale = Constants.GRAPPLE_HOOK_BASE_MASS / hookMass
    local pivots = tether.pivots

    local pullTargetX, pullTargetY = attachX, attachY
    if pivots and #pivots > 0 then
        pullTargetX, pullTargetY = pivots[1].x, pivots[1].y
    end
    local rdx = WorldGrid.shortestHorizontalDistance(pullTargetX, hook.x, world)
    local rdy = pullTargetY - hook.y
    local pullDist = math.sqrt(rdx * rdx + rdy * rdy)
    local pdx = pullDist > 0.001 and (rdx / pullDist) or 0
    local pdy = pullDist > 0.001 and (rdy / pullDist) or 0

    if tether.forceRetract then
        hook.onGround = false
        hook.onBiteableGround = false
        local retSpd = Constants.GRAPPLE_RETRACT_SPEED
        local stowDist = math.max(retSpd * dt, Constants.GRAPPLE_STOW_DIST)
        if not pivots or #pivots == 0 then
            if pullDist <= stowDist then
                hook.x = attachX
                hook.y = attachY
                tether.stowed = true
                tether.reelingHook = false
                tether.forceRetract = false
                return
            end
        elseif pullDist <= retSpd * dt then
            hook.x = pullTargetX
            hook.y = pullTargetY
            table.remove(pivots, 1)
            if #pivots > 0 then
                pullTargetX, pullTargetY = pivots[1].x, pivots[1].y
            else
                pullTargetX, pullTargetY = attachX, attachY
            end
            rdx = WorldGrid.shortestHorizontalDistance(pullTargetX, hook.x, world)
            rdy = pullTargetY - hook.y
            pullDist = math.sqrt(rdx * rdx + rdy * rdy)
            if #pivots == 0 and pullDist <= stowDist then
                hook.x = attachX
                hook.y = attachY
                tether.stowed = true
                tether.reelingHook = false
                tether.forceRetract = false
                return
            end
            pdx = pullDist > 0.001 and (rdx / pullDist) or 0
            pdy = pullDist > 0.001 and (rdy / pullDist) or 0
        end
        hook.vx = pdx * retSpd
        hook.vy = pdy * retSpd
        hook.x = WorldGrid.wrapPixelX(hook.x + hook.vx * dt, world)
        hook.y = hook.y + hook.vy * dt
        unwrapPivots(world, tether, hook.x, hook.y, attachX, attachY)
        tether.prevAttachX = attachX
        tether.prevAttachY = attachY
        return
    end

    if tether.reelingHook then
        hook.onGround = false
        hook.onBiteableGround = false
        local retSpd = Constants.GRAPPLE_RETRACT_SPEED
        while pivots and #pivots > 0 and pivots[1].bouncy and pullDist <= math.max(retSpd * dt, 8) do
            hook.x = pullTargetX
            hook.y = pullTargetY
            table.remove(pivots, 1)
            if #pivots > 0 then
                pullTargetX, pullTargetY = pivots[1].x, pivots[1].y
            else
                pullTargetX, pullTargetY = attachX, attachY
            end
            rdx = WorldGrid.shortestHorizontalDistance(pullTargetX, hook.x, world)
            rdy = pullTargetY - hook.y
            pullDist = math.sqrt(rdx * rdx + rdy * rdy)
            pdx = pullDist > 0.001 and (rdx / pullDist) or 0
            pdy = pullDist > 0.001 and (rdy / pullDist) or 0
        end
        if pullDist <= retSpd * dt and (not pivots or #pivots == 0) then
            hook.x = pullTargetX
            hook.y = pullTargetY
            tether.stowed = true
            tether.reelingHook = false
            return
        end
        hook.vx = pdx * retSpd
        hook.vy = pdy * retSpd
    else
        -- Free ballistic flight: world gravity + tile gravity fields + updraft/tar + quadratic drag
        hook.vy = hook.vy + worldGrav * (hook.gravityScale or 1.0) * dt
        if world then
            local gax, gay = Physics.sampleGravityFieldAccel(world, hook.x, hook.y)
            hook.vx = hook.vx + gax * dt
            hook.vy = hook.vy + gay * dt
            local tid = WorldGrid.getTile(world, math.floor(hook.x / tilePx), math.floor(hook.y / tilePx))
            if Tiles.IS_FIELD[tid] then
                local def = Tiles.getDef(tid)
                local worldScale = Physics.getWorldLevelScale(world)
                if def.updraftSpeed > 0 then
                    local relVy = (-def.updraftSpeed) - hook.vy
                    hook.vy = hook.vy + relVy * Constants.UPDRAFT_DRAG_COEFF * worldScale * dragMassScale * dt
                end
                if def.viscousDrag > 0 then
                    local tf = 1 / (1 + def.viscousDrag * worldScale * dragMassScale * dt)
                    hook.vx = hook.vx * tf
                    hook.vy = hook.vy * tf
                end
            end
        end
        local spd = math.sqrt(hook.vx * hook.vx + hook.vy * hook.vy)
        local damp = 1 / (1 + (hook.drag or Constants.GRAPPLE_HOOK_DRAG_COEFF) * spd * dragMassScale * dt)
        hook.vx = hook.vx * damp
        hook.vy = hook.vy * damp
    end

    local maxDisp = math.max(math.abs(hook.vx * dt), math.abs(hook.vy * dt))
    local steps = math.min(64, math.max(1, math.ceil(maxDisp / Constants.GRAPPLE_HOOK_SUBSTEP_PX)))
    local subDt = dt / steps
    local restThreshold = math.abs(worldGrav * subDt) * 2.5 + 18
    local pad = 2.0

    for _ = 1, steps do
        local prevSubX, prevSubY = hook.x, hook.y
        local hitBiteableWallSub, hitBiteableFloorSub, hitBiteableCeilSub = false, false, false

        -- Horizontal move: bounce while claw closed (hold MMB), bite ON IMPACT when claw open (release MMB)
        local nextX = WorldGrid.wrapPixelX(hook.x + hook.vx * subDt, world)
        local txX = math.floor(nextX / tilePx)
        local tyX = math.floor(hook.y / tilePx)
        if world and WorldGrid.isSolid(world, txX, tyX) then
            local tid = WorldGrid.getTile(world, txX, tyX)
            if hook.vx > 0 then
                hook.x = WorldGrid.wrapPixelX(txX * tilePx - pad, world)
                hook.wallDir = 1
            else
                hook.x = WorldGrid.wrapPixelX((txX + 1) * tilePx + pad, world)
                hook.wallDir = -1
            end
            hook.hitWall = true
            if tid ~= TILE_ID.BOUNCY_WALL then
                hook.hitBiteableWall = true
                hitBiteableWallSub = true
            end
            if tether.clawOpen and tid ~= TILE_ID.BOUNCY_WALL then
                hook.vx, hook.vy = 0, 0
                hook.snagged = true
                hook.snagKind = "bite"
                tether.reelingHook = false
                tether.justSnagged = true
                local hFixX, hFixY = (pivots and #pivots > 0) and pivots[1].x or attachX, (pivots and #pivots > 0) and pivots[1].y or attachY
                wrapSegment(world, tether, hFixX, hFixY, prevSubX, prevSubY, hook.x, hook.y, false)
                unwrapPivots(world, tether, hook.x, hook.y, attachX, attachY)
                tether.prevAttachX, tether.prevAttachY = attachX, attachY
                return
            end
            local effE = Physics.combineRestitution(hook.restitution, Tiles.getRestitution(tid))
            hook.vx = effE > 0 and (-hook.vx * effE) or 0
        else
            hook.x = nextX
        end

        -- Vertical move: bounce/slide while claw closed, bite ON IMPACT when claw open (except BOUNCY_WALL)
        local nextY = hook.y + hook.vy * subDt
        local txY = math.floor(hook.x / tilePx)
        local tyY = math.floor(nextY / tilePx)
        if world and WorldGrid.isSolid(world, txY, tyY) then
            local tid = WorldGrid.getTile(world, txY, tyY)
            local isBouncyTile = (tid == TILE_ID.BOUNCY_WALL)
            local effE = Physics.combineRestitution(hook.restitution, Tiles.getRestitution(tid))
            if hook.vy >= 0 then
                hook.y = tyY * tilePx - pad
                if not isBouncyTile then
                    hitBiteableFloorSub = true
                end
                if tether.clawOpen and not isBouncyTile then
                    hook.vx, hook.vy = 0, 0
                    hook.onGround = true
                    hook.onBiteableGround = true
                    hook.snagged = true
                    hook.snagKind = "bite"
                    tether.reelingHook = false
                    tether.justSnagged = true
                    local hFixX, hFixY = (pivots and #pivots > 0) and pivots[1].x or attachX, (pivots and #pivots > 0) and pivots[1].y or attachY
                    wrapSegment(world, tether, hFixX, hFixY, prevSubX, prevSubY, hook.x, hook.y, false)
                    unwrapPivots(world, tether, hook.x, hook.y, attachX, attachY)
                    tether.prevAttachX, tether.prevAttachY = attachX, attachY
                    return
                end
                if hook.vy > restThreshold and effE > 0 and (isBouncyTile or not tether.reelingHook) then
                    hook.vy = -hook.vy * effE
                    hook.onGround = false
                    hook.onBiteableGround = false
                else
                    hook.vy = 0
                    hook.onGround = true
                    hook.onBiteableGround = not isBouncyTile
                    if not tether.reelingHook then
                        local fDecel = Constants.GRAPPLE_HOOK_FLOOR_FRICTION * Tiles.getFriction(tid) * subDt
                        if math.abs(hook.vx) <= fDecel then
                            hook.vx = 0
                        else
                            hook.vx = hook.vx > 0 and (hook.vx - fDecel) or (hook.vx + fDecel)
                        end
                    end
                end
            else
                hook.y = (tyY + 1) * tilePx + pad
                if not isBouncyTile then
                    hitBiteableCeilSub = true
                end
                if tether.clawOpen and not isBouncyTile then
                    hook.vx, hook.vy = 0, 0
                    hook.snagged = true
                    hook.snagKind = "bite"
                    tether.reelingHook = false
                    tether.justSnagged = true
                    local hFixX, hFixY = (pivots and #pivots > 0) and pivots[1].x or attachX, (pivots and #pivots > 0) and pivots[1].y or attachY
                    wrapSegment(world, tether, hFixX, hFixY, prevSubX, prevSubY, hook.x, hook.y, false)
                    unwrapPivots(world, tether, hook.x, hook.y, attachX, attachY)
                    tether.prevAttachX, tether.prevAttachY = attachX, attachY
                    return
                end
                hook.vy = effE > 0 and (-hook.vy * effE) or 0
            end
        else
            hook.y = nextY
            if not WorldGrid.isSolid(world, math.floor(hook.x / tilePx), math.floor((hook.y + pad + 1) / tilePx)) then
                hook.onGround = false
                hook.onBiteableGround = false
            end
        end

        -- Floating platform physical interaction (Newton's 3rd Law momentum transfer + exact-point bite/bounce)
        if world and world.floatingPlatforms then
            for pi = 1, #world.floatingPlatforms do
                local plat = world.floatingPlatforms[pi]
                local hdx = WorldGrid.shortestHorizontalDistance(hook.x, plat.x, world)
                local canBite = tether.clawOpen or not tether.slackMode
                local hitAABB = canBite
                    and math.abs(hdx) <= plat.w * 0.5 + pad
                    and hook.y >= plat.y - pad
                    and hook.y <= plat.y + plat.h + pad
                local hitTop = (not canBite)
                    and math.abs(hdx) <= plat.w * 0.5
                    and prevSubY <= plat.y + 4
                    and hook.y >= plat.y - pad
                    and hook.y <= plat.y + plat.h
                if hitAABB or hitTop then
                    local relVy = hook.vy - (plat.vy or 0)
                    if relVy > 0 then
                        plat.vy = (plat.vy or 0) + (hookMass * relVy) / math.max(1, plat.mass or Constants.FLOAT_PLAT_DEFAULT_MASS)
                    end
                    if canBite then
                        tether.targetBody = plat
                        tether.targetOffsetX = clamp(hdx, -plat.w * 0.5, plat.w * 0.5)
                        tether.targetOffsetY = clamp(hook.y - plat.y, 0, plat.h)
                        hook.x, hook.y = Physics.getTargetAttachPoint(tether, world)
                        hook.snagged = true
                        hook.snagKind = "platform"
                        hook.vx, hook.vy = plat.vx or 0, plat.vy or 0
                        tether.reelingHook = false
                        tether.justSnagged = true
                        return
                    else
                        hook.y = plat.y - pad
                        hook.vy = (relVy > restThreshold) and (-relVy * Physics.combineRestitution(hook.restitution, plat.restitution)) or (plat.vy or 0)
                        hook.onGround = (relVy <= restThreshold)
                        hook.onBiteableGround = hook.onGround
                    end
                    break
                end
            end
        end

        -- Hook-side corner wrapping & unwrapping
        local hFixX, hFixY = attachX, attachY
        if pivots and #pivots > 0 then
            hFixX, hFixY = pivots[1].x, pivots[1].y
        end
        wrapSegment(world, tether, hFixX, hFixY, prevSubX, prevSubY, hook.x, hook.y, false)
        unwrapPivots(world, tether, hook.x, hook.y, attachX, attachY)

        -- Track retract-anchor pass-through while claw is closed (so release hauls straight back to snag it)
        local curTx = math.floor(hook.x / tilePx)
        local curTy = math.floor(hook.y / tilePx)
        if world and WorldGrid.getGrappleMode(world, curTx, curTy) == "retract" then
            if tether.clawOpen then
                hook.snagged = true
                hook.snagKind = "retract"
                hook.vx, hook.vy = 0, 0
                tether.reelingHook = false
                tether.justSnagged = true
                return
            else
                hook.passedRetractAnchor = true
            end
        end

        if tether.reelingHook then
            if tether.clawOpen then
                -- Refresh pull direction if hook-side wrap changed pivots[1]
                if pivots and #pivots > 0 then
                    pullTargetX, pullTargetY = pivots[1].x, pivots[1].y
                else
                    pullTargetX, pullTargetY = attachX, attachY
                end
                rdx = WorldGrid.shortestHorizontalDistance(pullTargetX, hook.x, world)
                rdy = pullTargetY - hook.y
                pullDist = math.sqrt(rdx * rdx + rdy * rdy)
                pdx = pullDist > 0.001 and (rdx / pullDist) or 0
                pdy = pullDist > 0.001 and (rdy / pullDist) or 0

                if checkHookSnag(world, hook, tether, curTx, curTy, pdx, pdy, hitBiteableWallSub, hitBiteableFloorSub, hitBiteableCeilSub, attachX, attachY) then
                    return
                end
            elseif not pivots or #pivots == 0 then
                -- Closed claw hauling back: never bite ledges/anchors, only stow cleanly near shoulder
                local sdx = WorldGrid.shortestHorizontalDistance(attachX, hook.x, world)
                local sdy = attachY - hook.y
                if sdx * sdx + sdy * sdy <= Constants.GRAPPLE_STOW_DIST * Constants.GRAPPLE_STOW_DIST then
                    tether.stowed = true
                    tether.reelingHook = false
                    return
                end
            end
        end
    end

    -- Body-side rope wrapping & unwrapping after hook step
    local bFixX, bFixY = hook.x, hook.y
    if pivots and #pivots > 0 then
        bFixX, bFixY = pivots[#pivots].x, pivots[#pivots].y
    end
    wrapSegment(world, tether, bFixX, bFixY, tether.prevAttachX or attachX, tether.prevAttachY or attachY, attachX, attachY, true)
    unwrapPivots(world, tether, hook.x, hook.y, attachX, attachY)
    tether.prevAttachX = attachX
    tether.prevAttachY = attachY
end

local function solveTetherConstraint(body, dt, world)
    local tether = body.tether
    if not tether then return end

    local hook = tether.hookBody
    local target = tether.targetBody
    if hook then
        Physics.stepGrappleHook(world, body, tether, dt)
        if tether.stowed then
            tether.isTaut = false
            return
        end
    elseif target then
        tether.anchorX, tether.anchorY = Physics.getTargetAttachPoint(tether, world)
    end

    local offsetY = tether.offsetY or 0
    local attachX = body.x
    local attachY = body.y + offsetY
    local pivots = tether.pivots
    local wrappedLen = 0
    local anchorX, anchorY

    if hook then
        local totalLen, wLen, ax, ay = Physics.computeRopeLength(body, tether, world)
        wrappedLen = wLen
        anchorX, anchorY = ax, ay
        tether.anchorX = anchorX
        tether.anchorY = anchorY

        local maxLen = tether.maxLength or 350
        local minLen = tether.minLength or Constants.GRAPPLE_MIN_ROPE_LENGTH
        local invMass = 1 / body.mass

        -- Unsnagged weighted hook in flight, hanging taut at maxLength, or manually reeling (*UP)
        if not hook.snagged and not target then
            tether.length = math.min(maxLen, math.max(minLen, totalLen))
            if tether.reelingHook then
                tether.isTaut = false
                return
            end
            if totalLen >= maxLen - 1.0 then
                -- Never auto-reel at maxLength: enforce two-body radial cable constraint + stretch correction
                tether.isTaut = true
                local hNextX = (pivots and #pivots > 0) and pivots[1].x or attachX
                local hNextY = (pivots and #pivots > 0) and pivots[1].y or attachY
                local hOutX = WorldGrid.shortestHorizontalDistance(hook.x, hNextX, world)
                local hOutY = hook.y - hNextY
                local hDist = math.sqrt(hOutX * hOutX + hOutY * hOutY)
                local bOutX = WorldGrid.shortestHorizontalDistance(attachX, anchorX, world)
                local bOutY = attachY - anchorY
                local bDist = math.sqrt(bOutX * bOutX + bOutY * bOutY)
                if hDist > 0.001 then
                    local hnx, hny = hOutX / hDist, hOutY / hDist
                    local useBody = (bDist > 0.001)
                    local bnx, bny = 0, 0
                    if useBody then
                        bnx, bny = bOutX / bDist, bOutY / bDist
                    end
                    local hRad = hook.vx * hnx + hook.vy * hny
                    local bRad = useBody and (body.vx * bnx + body.vy * bny) or 0
                    local sepVel = hRad + bRad
                    local stretch = math.max(0, totalLen - maxLen)
                    local desiredSep = -math.min(Constants.GRAPPLE_MAX_CORRECTION_SPEED, stretch * Constants.GRAPPLE_STRETCH_CORRECTION_RATE)
                    if sepVel > desiredSep then
                        local hookInvM = 1 / math.max(MIN_MASS, hook.mass or Constants.GRAPPLE_HOOK_MIN_MASS)
                        local totalInvM = hookInvM + (useBody and invMass or 0)
                        local j = (desiredSep - sepVel) / totalInvM
                        hook.vx = hook.vx + hnx * (j * hookInvM)
                        hook.vy = hook.vy + hny * (j * hookInvM)
                        if useBody then
                            body.vx = body.vx + bnx * (j * invMass)
                            body.vy = body.vy + bny * (j * invMass)
                        end
                    end
                end
            else
                tether.isTaut = false
            end
            return
        end

        if tether.justSnagged then
            tether.length = math.max(minLen, math.min(maxLen, totalLen))
            tether.isTaut = true
        end
    else
        anchorX, anchorY = tether.anchorX, tether.anchorY
    end

    local outX = WorldGrid.shortestHorizontalDistance(attachX, anchorX, world)
    local outY = attachY - anchorY
    local dist = math.sqrt(outX * outX + outY * outY)

    local reelSpeed = safeNum(tether.reelSpeed, 0)
    local pullForce = math.max(0, safeNum(tether.pullForce, Constants.GRAPPLE_BASE_PULL_FORCE))
    local minLen = tether.minLength or Constants.GRAPPLE_MIN_ROPE_LENGTH
    local maxLen = tether.maxLength or 350
    local invMass = 1 / body.mass
    local hasPivots = (pivots ~= nil and #pivots > 0)
    local effectiveMinTotal = hasPivots and (wrappedLen + 4.0) or minLen
    local totalDist = wrappedLen + dist

    -- Letting out slack (S) extends rope length; reeling in (W) takes up slack cleanly
    if reelSpeed < 0 then
        tether.length = math.min(maxLen, tether.length - reelSpeed * dt)
    elseif reelSpeed > 0 and totalDist < tether.length then
        tether.length = math.max(effectiveMinTotal, totalDist)
    end

    if dist < 0.001 then
        tether.isTaut = false
        return
    end

    local nx = outX / dist
    local ny = outY / dist
    local activeLen = math.max(hasPivots and 4.0 or minLen, tether.length - wrappedLen)

    -- Apply tangential pendulum swing pump ONLY when airborne, taut, and hanging below the active pulley/anchor.
    local pumpForce = safeNum(tether.tangentialForce, 0)
    tether.tangentialForce = 0
    local isTautNow = dist >= activeLen - Constants.GRAPPLE_TAUT_SLACK_MARGIN
    if pumpForce ~= 0 and not body.onGround and isTautNow and ny > Constants.GRAPPLE_PENDULUM_MIN_NY then
        local tx, ty = ny, -nx
        body.vx = body.vx + (tx * pumpForce * invMass) * dt
        body.vy = body.vy + (ty * pumpForce * invMass) * dt
    end

    -- Force-limited Newtonian winch motor: a_winch = pullForce / body.mass, capped at -reelSpeed.
    local isReelingIn = reelSpeed > 0 and totalDist > effectiveMinTotal and pullForce > 0
    if isReelingIn then
        local targetInvMass = target and (1 / Physics.getMass(target)) or 0
        local relVx = body.vx - (target and (target.vx or 0) or 0)
        local relVy = body.vy - (target and (target.vy or 0) or 0)
        local radialVel = relVx * nx + relVy * ny
        if radialVel > -reelSpeed then
            local totalInvMass = invMass + targetInvMass
            local maxRelDelta = (pullForce * totalInvMass) * dt
            local needed = (-reelSpeed) - radialVel
            local relDelta = math.max(needed, -maxRelDelta)
            local impulse = relDelta / totalInvMass
            body.vx = body.vx + nx * (impulse * invMass)
            body.vy = body.vy + ny * (impulse * invMass)
            if target then
                target.vx = (target.vx or 0) - nx * (impulse * targetInvMass)
                target.vy = (target.vy or 0) - ny * (impulse * targetInvMass)
            end
        end
    end

    -- Passive non-stretching steel cable constraint (two-body momentum-conserving when targetBody is set).
    if dist >= activeLen - 1.0 then
        tether.isTaut = true

        local targetInvMass = target and (1 / Physics.getMass(target)) or 0
        local totalInvMass = invMass + targetInvMass
        local relVx = body.vx - (target and (target.vx or 0) or 0)
        local relVy = body.vy - (target and (target.vy or 0) or 0)
        local radialVel = relVx * nx + relVy * ny
        local stretch = math.max(0, dist - activeLen)
        local correctionVel = math.min(Constants.GRAPPLE_MAX_CORRECTION_SPEED, stretch * Constants.GRAPPLE_STRETCH_CORRECTION_RATE)
        local desiredRadial = -correctionVel

        if radialVel > desiredRadial and totalInvMass > 0 then
            local deltaRadial = desiredRadial - radialVel
            local impulse = deltaRadial / totalInvMass
            body.vx = body.vx + nx * (impulse * invMass)
            body.vy = body.vy + ny * (impulse * invMass)
            if target then
                target.vx = (target.vx or 0) - nx * (impulse * targetInvMass)
                target.vy = (target.vy or 0) - ny * (impulse * targetInvMass)
            end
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


-- Computes the planet's integer level from its distance to the Central Hub (0, 0).
-- Plain English: farther planets have higher levels; Hub or test worlds default to level 1.
local LOG2 = math.log(2)
function Physics.getWorldLevel(world)
    if not world then return 1 end
    if world.planetLevel and world.planetLevel >= 1 then
        return world.planetLevel
    end
    local node = world.node
    if not node or world.isHub then
        return 1
    end
    local dx = node.x or 0
    local dy = node.y or 0
    local distLY = math.sqrt(dx * dx + dy * dy)
    local distScale = math.max(1.0, 1.0 + distLY * Constants.HUB_DISTANCE_RATING_SCALE)
    return math.max(1, math.floor(1 + 5 * (math.log(distScale) / LOG2) + 0.5))
end

-- Exponential planet scaling factor: 2^((planetLevel - 1) / 10).
-- Plain English: Lv.1 planet = 1.0x, Lv.11 = 2.0x, Lv.21 = 4.0x.
-- Matches equipment mass growth so physics tiles, hazards, and floating platforms
-- stay just as strong against heavy high-level armor as they are at Lv.1.
function Physics.getWorldLevelScale(world)
    if not world then return 1.0 end
    if world.planetLevelScale and world.planetLevelScale > 0 then
        return world.planetLevelScale
    end
    local lvl = Physics.getWorldLevel(world)
    -- Fast O(1) cache: avoids running math.pow hundreds of times per frame on tiles/projectiles.
    if world._cachedWorldLevel == lvl and world._cachedWorldLevelScale then
        return world._cachedWorldLevelScale
    end
    local scale = math.pow(2, math.max(0, lvl - 1) / 10)
    world._cachedWorldLevel = lvl
    world._cachedWorldLevelScale = scale
    return scale
end

-- Shared 2D aerodynamic Glider lift + induced drag solver (used by BOTH Player and AI).
-- Plain English: air pushes the wing UP (perpendicular to flight path) and BACK (drag).
-- Force scales with MASS_BASE * coeff * speed^2; Physics.integrateForces divides by body.mass.
function Physics.applyGliderAerodynamics(body, liftCoeff, dragCoeff)
    if not body then return false end
    local windY = body._localWindY or 0
    local relVx = body.vx or 0
    local relVy = (body.vy or 0) - windY
    local speedSq = relVx * relVx + relVy * relVy
    if speedSq <= Constants.GLIDER_MIN_AIRSPEED_SQ then
        return false
    end
    local speed = math.sqrt(speedSq)
    local ux, uy = relVx / speed, relVy / speed
    -- Perpendicular wing-lift normal pointing upward (ly <= 0)
    local lx, ly = -uy, ux
    if ly > 0 then lx, ly = -lx, -ly end
    -- Pitch slightly forward when dropping nearly straight down so the glider glides forward
    if math.abs(lx) < Constants.GLIDER_MIN_HORIZ_LIFT and relVy > 0 then
        local dir = (relVx > 15 and 1) or (relVx < -15 and -1) or (body.facing or 1)
        lx = lx + dir * Constants.GLIDER_FORWARD_PITCH_BIAS
        local ln = math.sqrt(lx * lx + ly * ly)
        lx, ly = lx / ln, ly / ln
    end
    local refMass = Constants.MASS_BASE
    local liftMag = refMass * (liftCoeff or Constants.GLIDER_LIFT_COEFF) * speedSq
    local dragMag = refMass * (dragCoeff or Constants.GLIDER_INDUCED_DRAG_COEFF) * speedSq
    Physics.addForce(body, lx * liftMag - ux * dragMag, ly * liftMag - uy * dragMag)
    return true
end

-- Shatters a breakable tile (e.g. BRITTLE_ROCK) if absorbed kinetic energy >= level-scaled breakEnergy.
function Physics.tryShatterTile(world, tileX, tileY, absorbedJoules, contact)
    if not world then return false end
    local tileId = WorldGrid.getTile(world, tileX, tileY)
    local def = Tiles.getDef(tileId)
    if not def or def.breakEnergy <= 0 then return false end
    local requiredEnergy = def.breakEnergy * Physics.getWorldLevelScale(world)
    if (absorbedJoules or 0) >= requiredEnergy then
        WorldGrid.setTile(world, tileX, tileY, TILE_ID.EMPTY)
        if contact then
            contact.shatteredTiles = contact.shatteredTiles or {}
            contact.shatteredTiles[#contact.shatteredTiles + 1] = {
                tx = tileX, ty = tileY,
                x = (tileX + 0.5) * Constants.TILE_SIZE,
                y = (tileY + 0.5) * Constants.TILE_SIZE,
            }
        end
        return true
    end
    return false
end

-- Applies tile-based physical fields (gravity push/pull wells & walls, updraft wind, tar drag, mag-rail boost).

-- Groups orthogonally adjacent GRAV_PULL_WALL / GRAV_PUSH_WALL tiles (never merging opposite signs)
-- so each contiguous wall emits a single centroid-originated field with sqrt(count) strength scaling.
-- Cached on world._gravWallGroups and invalidated in WorldGrid.setTile whenever a gravity wall changes.
function Physics.getGravityWallGroups(world)
    if not world or not world.tiles or not world.W or not world.H then return {} end
    if world._gravWallGroups then return world._gravWallGroups end

    local W, H = world.W, world.H
    local halfW = W * 0.5
    local tilePx = Constants.TILE_SIZE
    local noWrap = world.noWrap == true
    local visited = {}
    local groups = {}
    local dirs = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

    for ty0 = 0, H - 1 do
        for tx0 = 0, W - 1 do
            local idx0 = ty0 * W + tx0
            if not visited[idx0] then
                local tid = world.tiles[idx0]
                if tid == TILE_ID.GRAV_PULL_WALL or tid == TILE_ID.GRAV_PUSH_WALL then
                    local def = Tiles.getDef(tid)
                    local queueX = { tx0 }
                    local queueY = { ty0 }
                    local head = 1
                    visited[idx0] = true
                    local membersX = {}
                    local membersY = {}
                    local sumX, sumY = 0, 0

                    while head <= #queueX do
                        local qx = queueX[head]
                        local qy = queueY[head]
                        head = head + 1

                        local rx = qx - tx0
                        if not noWrap then
                            if rx > halfW then rx = rx - W
                            elseif rx < -halfW then rx = rx + W end
                        end
                        local mx = (tx0 + rx + 0.5) * tilePx
                        local my = (qy + 0.5) * tilePx
                        local countNow = #membersX + 1
                        membersX[countNow] = mx
                        membersY[countNow] = my
                        sumX = sumX + mx
                        sumY = sumY + my

                        for di = 1, 4 do
                            local nx = qx + dirs[di][1]
                            local ny = qy + dirs[di][2]
                            if ny >= 0 and ny < H then
                                local valid = true
                                if noWrap then
                                    if nx < 0 or nx >= W then valid = false end
                                else
                                    nx = nx % W
                                end
                                if valid then
                                    local nidx = ny * W + nx
                                    if not visited[nidx] and world.tiles[nidx] == tid then
                                        visited[nidx] = true
                                        queueX[#queueX + 1] = nx
                                        queueY[#queueY + 1] = ny
                                    end
                                end
                            end
                        end
                    end

                    local count = #membersX
                    local cx = WorldGrid.wrapPixelX(sumX / count, world)
                    local cy = sumY / count
                    local maxTileDist = 0
                    for mi = 1, count do
                        local dx = WorldGrid.shortestHorizontalDistance(membersX[mi], cx, world)
                        local dy = membersY[mi] - cy
                        local d = math.sqrt(dx * dx + dy * dy)
                        if d > maxTileDist then maxTileDist = d end
                    end
                    groups[#groups + 1] = {
                        tid = tid,
                        gravSign = def.gravSign,
                        gravAccel = def.gravAccel * math.sqrt(count),
                        count = count,
                        cx = cx,
                        cy = cy,
                        reachPx = maxTileDist + (Constants.GRAV_FIELD_RADIUS_TILES + 0.5) * tilePx,
                    }
                end
            end
        end
    end

    world._gravWallGroups = groups
    return groups
end

-- Samples net gravitational push/pull field acceleration (ax, ay) at any world point (used by bodies & projectiles).
-- Gravity wall tiles (GRAV_PULL_WALL, GRAV_PUSH_WALL) emit zero per-tile gravity and instead contribute once per
-- orthogonally connected group from its centroid. Scales with planet level (worldLevelScale).
function Physics.sampleGravityFieldAccel(world, cx, cy)
    if not world then return 0, 0 end
    local tilePx = Constants.TILE_SIZE
    local centerTx = math.floor(cx / tilePx)
    local centerTy = math.floor(cy / tilePx)
    local rad = Constants.GRAV_FIELD_RADIUS_TILES
    local soft = Constants.GRAV_FIELD_SOFTENING
    local maxDistPx = (rad + 0.5) * tilePx
    local worldScale = Physics.getWorldLevelScale(world)
    local ax, ay = 0, 0

    for ty = centerTy - rad, centerTy + rad do
        if ty >= 0 and ty < world.H then
            for tx = centerTx - rad, centerTx + rad do
                local tid = WorldGrid.getTile(world, tx, ty)
                if Tiles.IS_FIELD[tid] and tid ~= TILE_ID.GRAV_PULL_WALL and tid ~= TILE_ID.GRAV_PUSH_WALL then
                    local def = Tiles.getDef(tid)
                    if def.gravSign ~= 0 and def.gravAccel > 0 then
                        local tileCx = (tx + 0.5) * tilePx
                        local tileCy = (ty + 0.5) * tilePx
                        local dx = WorldGrid.shortestHorizontalDistance(tileCx, cx, world)
                        local dy = tileCy - cy
                        local dist = math.sqrt(dx * dx + dy * dy)
                        if dist > 1 and dist <= maxDistPx then
                            local falloff = soft / (dist + soft)
                            local accel = def.gravAccel * worldScale * falloff * def.gravSign
                            ax = ax + accel * (dx / dist)
                            ay = ay + accel * (dy / dist)
                        end
                    end
                end
            end
        end
    end

    local groups = Physics.getGravityWallGroups(world)
    for i = 1, #groups do
        local g = groups[i]
        local dx = WorldGrid.shortestHorizontalDistance(g.cx, cx, world)
        local dy = g.cy - cy
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist > 1 and dist <= g.reachPx then
            local falloff = soft / (dist + soft)
            local accel = g.gravAccel * worldScale * falloff * g.gravSign
            ax = ax + accel * (dx / dist)
            ay = ay + accel * (dy / dist)
        end
    end
    return ax, ay
end

-- Applies ALL special tile forces (Gravity Wells/Walls, Updraft Wind, Viscous Tar, Mag-Rails).
-- Every force scales by worldLevelScale (2^((planetLevel - 1)/10)) and divides by body.mass
-- so tiles keep consistent physical feel against heavy level-matched armor.
function Physics.applyTileFieldForces(world, body, dt)
    if not world or dt <= 0 then return end
    local tilePx = Constants.TILE_SIZE
    local mass = Physics.getMass(body)
    local invMass = 1 / mass
    local worldScale = Physics.getWorldLevelScale(world)
    local massDragScale = Constants.MASS_BASE * invMass
    local cx = body.x
    local cy = body.y - (body.h or 32) * 0.5

    -- 1. Gravity Push / Pull background & wall fields (reuses canonical sampler)
    local gax, gay = Physics.sampleGravityFieldAccel(world, cx, cy)
    if gax ~= 0 or gay ~= 0 then
        Physics.addForce(body, mass * gax, mass * gay)
    end

    -- 2. Direct-overlap fields (Updraft thermal wind, Viscous Tar)
    local halfW = (body.w or 24) * 0.5
    local leftTx = math.floor((cx - halfW + 2) / tilePx)
    local rightTx = math.floor((cx + halfW - 2) / tilePx)
    local topTy = math.floor((body.y - (body.h or 32) + 2) / tilePx)
    local botTy = math.floor((body.y - 2) / tilePx)
    local inUpdraft = 0
    local tarDrag = 0
    for ty = topTy, botTy do
        for tx = leftTx, rightTx do
            local tid = WorldGrid.getTile(world, tx, ty)
            if Tiles.IS_FIELD[tid] then
                local def = Tiles.getDef(tid)
                if def.updraftSpeed > inUpdraft then inUpdraft = def.updraftSpeed end
                if def.viscousDrag > tarDrag then tarDrag = def.viscousDrag end
            end
        end
    end

    body._localWindY = -inUpdraft
    if inUpdraft > 0 then
        local wingMult = body.gliding and Constants.GLIDER_UPDRAFT_AREA_MULT or 1.0
        local relVy = (-inUpdraft) - body.vy
        local accelY = relVy * Constants.UPDRAFT_DRAG_COEFF * wingMult * worldScale * massDragScale
        Physics.addForce(body, 0, mass * accelY)
    end
    if tarDrag > 0 then
        local factor = 1 / (1 + tarDrag * worldScale * massDragScale * dt)
        body.vx = body.vx * factor
        body.vy = body.vy * factor
    end

    -- 3. Surface tile under feet: friction & Mag-Rail tangential accelerator
    if body.onGround then
        local footTile = WorldGrid.getTile(world, math.floor(cx / tilePx), math.floor((body.y + 1) / tilePx))
        local def = Tiles.getDef(footTile)
        body.groundFriction = def and def.friction or 1.0
        if def and def.boostAccel > 0 then
            local thresh = Constants.MAG_RAIL_DIR_THRESHOLD
            local dir = (body.vx > thresh and 1) or (body.vx < -thresh and -1) or (body.facing or 1)
            local accel = def.boostAccel * worldScale * massDragScale
            Physics.addForce(body, mass * accel * dir, 0)
        end
    else
        body.groundFriction = 1.0
    end
end

local function resolveHorizontalSubstep(world, entity, dt, contact)
    local tilePx = Constants.TILE_SIZE
    local halfWidth = entity.w * 0.5
    local bounce = entity.restitution or 0

    entity.x = WorldGrid.wrapPixelX(entity.x + entity.vx * dt, world)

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
                local impactSpeed = math.abs(entity.vx)
                local absKE = 0.5 * Physics.getMass(entity) * impactSpeed * impactSpeed * (1 - effE * effE)
                if Physics.tryShatterTile(world, rightTile, tileY, absKE, contact) then
                    break
                end
                entity.x = WorldGrid.wrapPixelX(rightTile * tilePx - halfWidth - 0.01, world)
                if effE > 0 then
                    entity.vx = -entity.vx * effE
                else
                    entity.vx = 0
                end
                contact.hitWall = true
                contact.wallDir = 1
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
                local impactSpeed = math.abs(entity.vx)
                local absKE = 0.5 * Physics.getMass(entity) * impactSpeed * impactSpeed * (1 - effE * effE)
                if Physics.tryShatterTile(world, leftTile, tileY, absKE, contact) then
                    break
                end
                entity.x = WorldGrid.wrapPixelX((leftTile + 1) * tilePx + halfWidth + 0.01, world)
                if effE > 0 then
                    entity.vx = -entity.vx * effE
                else
                    entity.vx = 0
                end
                contact.hitWall = true
                contact.wallDir = -1
                break
            end
        end
    end
end

-- Subtracts exact Jump Work (0.5*m*jv^2) from horizontal kinetic energy (0.5*m*vx^2).
-- Since mass cancels out: v_new = sqrt(max(0, vx^2 - jv^2)).
local function dampHorizontalByJumpWork(entity)
    local jv = entity.jumpVel or 0
    if jv <= 0 or entity.vx == 0 then
        return
    end
    local newSpeed = math.sqrt(math.max(0, entity.vx * entity.vx - jv * jv))
    entity.vx = (entity.vx > 0 and newSpeed or -newSpeed)
end

local function resolveVerticalSubstep(world, entity, dt, dropThroughPlatforms, jumpHeld, contact, effGravity)
    local tilePx = Constants.TILE_SIZE
    local halfWidth = entity.w * 0.5
    local bounce = entity.restitution or 0
    local previousBottom = entity.y
    local legAbsorbSpeed = (entity.jumpVel and entity.jumpVel > 0) and (entity.jumpVel * Constants.SAFE_LANDING_JUMP_MULT) or 0
    local restThreshold = (effGravity ~= nil and effGravity or Constants.GRAVITY) * (entity.gravityScale or 1.0) * dt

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
                local impactVy = entity.vy
                local absKE = 0.5 * Physics.getMass(entity) * impactVy * impactVy * (1 - effE * effE)
                if Physics.tryShatterTile(world, tileX, bottomTile, absKE, contact) then
                    break
                end
                entity.y = bottomTile * tilePx
                entity.groundFriction = Tiles.getFriction(tileId)
                local jv = entity.jumpVel or 0
                if jumpHeld and jv > 0 and impactVy > restThreshold then
                    local reboundVy = impactVy * effE
                    entity.vy = -math.sqrt(reboundVy * reboundVy + jv * jv)
                    contact.activeBounced = true
                elseif effE > 0 and impactVy > legAbsorbSpeed and impactVy > restThreshold then
                    entity.vy = -impactVy * effE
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
                local impactVy = entity.vy
                entity.y = bottomTile * tilePx
                entity.groundFriction = Tiles.getFriction(tileId)
                local jv = entity.jumpVel or 0
                if jumpHeld and jv > 0 and impactVy > restThreshold then
                    local reboundVy = impactVy * effE
                    entity.vy = -math.sqrt(reboundVy * reboundVy + jv * jv)
                    contact.activeBounced = true
                elseif effE > 0 and impactVy > legAbsorbSpeed and impactVy > restThreshold then
                    entity.vy = -impactVy * effE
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
                local absKE = 0.5 * Physics.getMass(entity) * upSpeed * upSpeed * (1 - effE * effE)
                if Physics.tryShatterTile(world, tileX, topTile, absKE, contact) then
                    break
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
        local withinX = math.abs(WorldGrid.shortestHorizontalDistance(entity.x, elevator.x, world)) <= (elevator.w + entity.w) * 0.5 - 2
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
function Physics.moveAndCollide(world, entity, dt, dropThroughPlatforms, jumpHeld, effGravity)
    Physics.ensureBody(entity)
    local safeDt = clamp(safeNum(dt, 0), 0, MAX_STEP_DT)
    local wasOnGround = entity.onGround and true or false
    local contact = {
        onGround = false,
        landed = false,
        hitWall = false,
        wallDir = 0,
        hitCeiling = false,
        touchedHazard = false,
        activeBounced = false,
        impactVx = 0,
        impactVy = 0,
        ceilingImpactVy = 0,
        wallRestitution = 0,
        floorRestitution = 0,
        ceilingRestitution = 0,
        shatteredTiles = nil,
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
        local prevBottom = resolveVerticalSubstep(world, entity, subDt, dropThroughPlatforms, jumpHeld, contact, effGravity)
        resolveStairsAndElevator(world, entity, prevBottom, dropThroughPlatforms)
        if entity.onGround then
            contact.onGround = true
        end
    end

    entity.onGround = contact.onGround
    contact.landed = (not wasOnGround) and contact.onGround

    -- Universal hazard overlap scan: ANY creature (walking, jumping, or flying)
    -- whose body touches a hazard tile gets contact.touchedHazard = true.
    -- This guarantees no creature can bypass spikes/lava by moving sideways or upward.
    if not contact.touchedHazard then
        local tilePx = Constants.TILE_SIZE
        local halfWidth = entity.w * 0.5
        local leftTile = math.floor((entity.x - halfWidth + 2) / tilePx)
        local rightTile = math.floor((entity.x + halfWidth - 2.01) / tilePx)
        local topTile = math.floor((entity.y - entity.h + 2) / tilePx)
        local bottomTile = math.floor((entity.y + 2) / tilePx)
        for ty = topTile, bottomTile do
            for tx = leftTile, rightTile do
                if WorldGrid.getTile(world, tx, ty) == TILE_ID.HAZARD then
                    contact.touchedHazard = true
                    break
                end
            end
            if contact.touchedHazard then break end
        end
    end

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

    local gravOverride = opts.gravityOverride ~= nil and opts.gravityOverride or (world and world.gravity)
    if not opts.skipForces then
        if world and not opts.skipTileFields then
            Physics.applyTileFieldForces(world, body, safeDt)
        end
        Physics.integrateForces(body, safeDt, gravOverride)
    end

    if body.tether then
        solveTetherConstraint(body, safeDt, world)
    end

    return Physics.moveAndCollide(world, body, safeDt, opts.dropThroughPlatforms and true or false, opts.jumpHeld and true or false, gravOverride)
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

    local gravity = opts.gravityOverride ~= nil and opts.gravityOverride or ((world and world.gravity) or Constants.GRAVITY)
    local gravScale = point.gravityScale ~= nil and point.gravityScale or 1.0
    point.vy = point.vy + gravity * gravScale * safeDt

    local dragCoeff = point.drag or 0
    local linearDrag = point.linearDrag or 0
    if dragCoeff > 0 or linearDrag > 0 then
        local speed = math.sqrt(point.vx * point.vx + point.vy * point.vy)
        -- Newton's 2nd Law: heavier point bodies (like heavy dropped gear) resist air drag more.
        local dragMassScale = (point.mass and point.mass > 0) and (Constants.MASS_BASE / point.mass) or 1.0
        local damping = 1 / (1 + (linearDrag + dragCoeff * speed) * dragMassScale * safeDt)
        point.vx = point.vx * damping
        point.vy = point.vy * damping
    end

    local bounce = point.restitution or 0
    local hitWall, hitFloor = false, false

    local nextX = WorldGrid.wrapPixelX(point.x + point.vx * safeDt, world)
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
