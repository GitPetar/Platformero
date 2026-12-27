-- =============================================================================
-- UNIFIED AI VIRTUAL CONTROLLER / ACTUATORS (src/entities/ai_controller.lua — v0.24.2 Chunk 3)
-- Stage 4 of the 1-Brain pipeline: translates Brain intents into player-equivalent
-- virtual inputs (moveDir, jump, crouch, dropThrough, aimAngle, fire) so every
-- AI creature obeys 100% of Platformero's Newtonian physics:
--   - Tactical crouching (ducks incoming head-level shots & braces heavy recoil)
--   - Exact ceiling-clearance uncrouch check (Physics.hasCeilingClearance)
--   - Unified ground motor & jump/catwalk execution
--   - Readable pre-shot weapon windup telegraph (matching player windup/recovery)
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local FloatingPlatforms = require("src.world.floating_platforms")
local NavGraph = require("src.world.nav_graph")

local AIController = {}

function AIController.newCommand()
    return {
        moveDir = 0,
        moveY = 0,
        speedScale = 1.0,
        sepVx = 0,
        jump = false,
        jumpHeld = false,
        jumpPressed = false,
        crouch = false,
        dropThrough = false,
        wantClimb = false,
        grappleHold = false,
        grappleRelease = false,
        tetherReel = nil,
        tetherPump = 0,
        gliderActive = nil,
        allowHorizontalGrapple = false,
        climbTargetX = nil,
        climbTargetY = nil,
        aimAngle = 0,
        fire = false,
        utility = false,
    }
end

-- Detects whether a hostile projectile is approaching `actor` at standing chest/head height
-- (between crouch height and standing height), where crouching will cleanly duck underneath it.
function AIController.hasIncomingHeadShot(actor, ctx)
    if not actor or not ctx or not ctx.projectiles or #ctx.projectiles == 0 then
        return false
    end
    local range = Constants.AI_DODGE_DETECT_RANGE
    local standH = actor.standingHeight or Constants.HUMANOID_STANDING_HEIGHT
    local crouchH = Constants.HUMANOID_CROUCH_HEIGHT
    local headTop = (actor.y or 0) - standH - 4
    local crouchTop = (actor.y or 0) - crouchH + 2

    for _, proj in ipairs(ctx.projectiles) do
        if Factions.canDamage(proj, actor) then
            local dx = WorldGrid.shortestHorizontalDistance(actor.x or 0, proj.x or 0)
            local absDx = math.abs(dx)
            local overlapMargin = (actor.w or 24) * 0.5 + (proj.r or 4) + 12
            if absDx <= range then
                local pvx = proj.vx or 0
                local overhead = absDx <= overlapMargin
                local approaching = (dx > 0 and pvx > 40) or (dx < 0 and pvx < -40)
                if overhead or approaching then
                    local tImpact = overhead and 0 or (absDx / math.max(1, math.abs(pvx)))
                    local predY = (proj.y or 0) + (proj.vy or 0) * tImpact + 0.5 * (proj.grav or 0) * tImpact * tImpact
                    if predY >= headTop and predY <= crouchTop then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- Decides whether a crouch-capable humanoid should crouch this tick:
--   1. Ducking an incoming hostile head-level projectile
--   2. Bracing recoil while standing still and winding up a ballistic shot
function AIController.shouldCrouch(actor, ctx, cmd, isWindingUp)
    if not actor or not actor.onGround then
        return false
    end
    if not (actor.tags and actor.tags.canCrouch) then
        return false
    end
    if AIController.hasIncomingHeadShot(actor, ctx) then
        return true
    end
    local isStationary = math.abs(cmd.moveDir or 0) < 0.05
    local isBallistic = actor.weapon and (actor.weapon.sub == "gun" or actor.weapon.projectileType == "ballistic")
    local firingSoon = (actor.windupTimer or 0) > 0 or (isWindingUp and (actor.shootCd or 0) <= 0.15)
    if isStationary and isBallistic and firingSoon then
        return true
    end
    return false
end

-- Applies physical crouch hitbox resizing with ceiling-clearance check (same rules as PlayerMovement).
function AIController.applyCrouch(world, actor, wantCrouch)
    if not actor or not (actor.tags and actor.tags.canCrouch) then
        return false
    end
    local standH = actor.standingHeight or Constants.HUMANOID_STANDING_HEIGHT
    actor.standingHeight = standH
    if wantCrouch and actor.onGround then
        actor.crouching = true
        actor.h = Constants.HUMANOID_CROUCH_HEIGHT
    elseif actor.crouching then
        if Physics.hasCeilingClearance(world, actor.x, actor.y, actor.w, standH) then
            actor.crouching = false
            actor.h = standH
        else
            actor.h = Constants.HUMANOID_CROUCH_HEIGHT
        end
    end
    return actor.crouching and true or false
end

-- Returns physical shoulder Y offset (drops cleanly when crouched, matching player).
function AIController.shoulderOffsetY(actor)
    if actor and actor.crouching then
        return Constants.HUMANOID_CROUCH_SHOULDER_Y
    end
    return Constants.HUMANOID_STANDING_SHOULDER_Y
end

-- Executes a virtual ground movement command through Platformero's unified Physics engine.
function AIController.executeGround(world, actor, cmd, dt, slowMult, groundAccelBase)
    local isCrouching = AIController.applyCrouch(world, actor, cmd.crouch)
    local speed = (actor.speed or Constants.WALK_SPEED_BASE) * (cmd.speedScale or 1.0) * (slowMult or 1.0)
    if isCrouching then
        speed = speed * Constants.HUMANOID_CROUCH_SPEED_RATIO
    end

    -- Tick wall-kick coyote window identically to PlayerMovement
    actor.wallCoyote = math.max(0, (actor.wallCoyote or 0) - dt)
    if actor.onGround then
        actor.wallCoyote = 0
    end

    -- Handle jump-release off taut grapple tether (exact Player parity!)
    local jumpHeld = (cmd.jumpHeld or cmd.jump) and true or false
    local jumpEdge = (cmd.jumpPressed ~= nil) and cmd.jumpPressed or (cmd.jump and not actor._prevJumpHeld)
    actor._prevJumpHeld = jumpHeld
    actor._jumpHeld = jumpHeld

    local didTetherJump = false
    if actor.tether and jumpEdge and (cmd.tetherReel or 0) <= 0 and (actor.tether.isTaut or actor.onGround) then
        local jv = actor.jumpVel or Constants.JUMP_SPEED_BASE
        actor.tether = nil
        actor.aiGrappleTimer = 0
        actor.aiGrappleCd = Constants.AI_GRAPPLE_COOLDOWN * 0.5
        actor.vy = math.min(actor.vy or 0, 0) - jv * Constants.GRAPPLE_RELEASE_JUMP_FACTOR
        actor.onGround = false
        didTetherJump = true
    end

    -- Exact same horizontal locomotion, crouch-bracing, recoil-slide & air-slingshot conservation as Player!
    local canSwingPump = actor.tether ~= nil and (not actor.onGround) and (actor.tether.isTaut == true)
    if not canSwingPump then
        Physics.applyCreatureHorizontalMotor(actor, cmd.moveDir or 0, speed, dt, cmd.sepVx)
    end

    if not didTetherJump and not isCrouching then
        if cmd.jump and actor.onGround then
            -- Newton's 3rd Law: push dynamic floating platform downward on jump-off
            if actor._standingPlatform then
                local plat = actor._standingPlatform
                local pMass = Physics.getMass(actor)
                local platMass = math.max(1, plat.mass or Constants.FLOAT_PLAT_DEFAULT_MASS)
                plat.vy = (plat.vy or 0) + (pMass * (actor.jumpVel or Constants.JUMP_SPEED_BASE)) / platMass
                actor._standingPlatform = nil
            end
            actor.vy = -(actor.jumpVel or Constants.JUMP_SPEED_BASE)
            actor.onGround = false
        elseif jumpEdge and (actor.wallCoyote or 0) > 0 and (actor.wallTouchDir or 0) ~= 0 then
            -- Energy-conserving Wall-Kick identical to PlayerMovement
            local jv = actor.jumpVel or Constants.JUMP_SPEED_BASE
            local hShare = Constants.WALL_KICK_HORIZONTAL_SHARE
            actor.vx = -actor.wallTouchDir * jv * math.sqrt(hShare)
            actor.vy = math.min(actor.vy or 0, -jv * math.sqrt(1 - hShare))
            actor.wallCoyote = 0
            actor.wallTouchDir = 0
        end
    end

    AIController.updateTraversalPack(world, actor, cmd, dt)
    AIController.updateGrapple(world, actor, cmd, dt)

    local dropThrough = cmd.dropThrough and true or false
    local contact = Physics.step(world, actor, dt, { dropThroughPlatforms = dropThrough, jumpHeld = jumpHeld })
    FloatingPlatforms.resolveBody(world, actor, dt, dropThrough, jumpHeld)

    -- Track mid-air wall touch for Wall-Kick & store proprioceptive contact feedback for neural sensors
    if contact.hitWall and not actor.onGround and (contact.wallDir or 0) ~= 0 then
        actor.wallTouchDir = contact.wallDir
        actor.wallCoyote = Constants.WALL_KICK_COYOTE_SECONDS
    end
    actor._lastContact = contact
    return contact
end

-- Executes a virtual flying movement command (Probes / aerial creatures) through unified Physics (0G).
function AIController.executeFlying(world, actor, cmd, dt, slowMult)
    local motorRatio = actor.motorMassRatio or ((actor.baseMass or Constants.MASS_BASE) / Physics.getMass(actor))
    local maxSpeed = (actor.speed or Constants.WALK_SPEED_BASE) * (slowMult or 1.0)
    local moveX = (cmd.moveDir or 0) * (cmd.speedScale or 1.0)
    local moveY = (cmd.moveY or 0)
    local targetVx = moveX * maxSpeed + (cmd.sepVx or 0)
    Physics.accelerateTowardsX(actor, targetVx, Constants.CREATURE_FLY_ACCEL_X * motorRatio, dt)

    local maxVy = Constants.CREATURE_FLY_MAX_VY * math.sqrt(motorRatio)
    local targetVy = moveY * maxVy
    local vyDiff = targetVy - (actor.vy or 0)
    local maxVyStep = Constants.CREATURE_FLY_ACCEL_Y * motorRatio * dt
    if math.abs(vyDiff) <= maxVyStep then
        actor.vy = targetVy
    else
        actor.vy = (actor.vy or 0) + (vyDiff > 0 and maxVyStep or -maxVyStep)
    end

    local contact = Physics.step(world, actor, dt, { gravityOverride = 0 })
    actor._lastContact = contact
    return contact
end

-- Gear-Using AI: Clutch Jetpack (fall recovery + vertical pursuit) & Aero Glider (safe descent).
-- Uses the exact same Newtonian thrust & 2D aerodynamic lift equations as PlayerMovement.
function AIController.updateTraversalPack(world, actor, cmd, dt)
    actor.jetpacking = false
    actor.gliding = false
    local pack = actor and actor.pack
    if not pack then
        return
    end
    if actor.aiPackFuel == nil then
        actor.aiPackFuel = Constants.AI_PACK_MAX_FUEL
    end
    if actor.onGround then
        actor.aiPackFuel = math.min(Constants.AI_PACK_MAX_FUEL, actor.aiPackFuel + Constants.AI_PACK_REGEN_RATE * dt)
        return
    end

    local safeLand = (actor.jumpVel or Constants.JUMP_SPEED_BASE) * Constants.SAFE_LANDING_JUMP_MULT
    local fallingHard = (actor.vy or 0) > safeLand * 0.85
    local wantClimb = cmd and cmd.wantClimb and true or false

    if pack.sub == "jetpack" then
        if (fallingHard or wantClimb) and actor.aiPackFuel > 0 then
            local thrust = pack.thrustForce or Constants.JETPACK_THRUST_FORCE
            Physics.addForce(actor, 0, -thrust)
            actor.aiPackFuel = math.max(0, actor.aiPackFuel - dt)
            actor.jetpacking = true
        end
    elseif pack.sub == "glider" then
        local explicit = (cmd and cmd.gliderActive ~= nil)
        local shouldGlide
        if explicit then
            shouldGlide = cmd.gliderActive
        else
            shouldGlide = (actor.vy or 0) > (actor.jumpVel or Constants.JUMP_SPEED_BASE) * 0.65
        end
        if shouldGlide then
            if Physics.applyGliderAerodynamics(actor, pack.liftCoeff, pack.dragCoeff) then
                actor.gliding = true
            end
        end
    end
end

-- Gear-Using AI: Grapple Hook winch climb when pursuing a higher target or recovering from a pit.
-- Uses the exact same `actor.tether` velocity-space solver inside Physics.step!
function AIController.updateGrapple(world, actor, cmd, dt)
    local hook = actor and actor.grapple
    if not hook or type(hook) ~= "table" or not hook.range then
        return
    end
    actor.aiGrappleCd = math.max(0, (actor.aiGrappleCd or 0) - dt)

    if actor.tether then
        actor.aiGrappleTimer = (actor.aiGrappleTimer or 0) + dt
        if cmd and cmd.grappleRelease then
            actor.tether = nil
            actor.aiGrappleTimer = 0
            actor.aiGrappleCd = math.min(Constants.AI_GRAPPLE_COOLDOWN, hook.cooldown or 0.55)
            return
        end
        local shoulderY = actor.y + AIController.shoulderOffsetY(actor)
        local dx = WorldGrid.shortestHorizontalDistance(actor.tether.anchorX, actor.x, world)
        local dy = actor.tether.anchorY - shoulderY
        local dist = math.sqrt(dx * dx + dy * dy)
        local maxLen = hook.range or 300
        -- Dynamic reel & tangential pendulum swing pumping from virtual controller (player parity!)
        local reelCmd = (cmd and cmd.tetherReel)
        if reelCmd ~= nil then
            if reelCmd > 0 then
                actor.tether.reelSpeed = (hook.pullSpeed or 420) * reelCmd
            elseif reelCmd < 0 then
                actor.tether.reelSpeed = (hook.pullSpeed or 420) * Constants.GRAPPLE_REEL_OUT_RATIO * reelCmd
            else
                actor.tether.reelSpeed = 0
            end
        end
        if cmd and cmd.tetherPump and cmd.tetherPump ~= 0 and not actor.onGround and actor.tether.isTaut then
            actor.tether.tangentialForce = cmd.tetherPump * (hook.swingForce or Constants.GRAPPLE_SWING_FORCE)
        else
            actor.tether.tangentialForce = 0
        end
        if dist > maxLen * Constants.GRAPPLE_SNAP_RANGE_MULT
            or (reelCmd == nil and dist <= Constants.GRAPPLE_MIN_ROPE_LENGTH + 18)
            or (reelCmd == nil and actor.aiGrappleTimer >= Constants.AI_GRAPPLE_MAX_DURATION) then
            actor.tether = nil
            actor.aiGrappleTimer = 0
            actor.aiGrappleCd = Constants.AI_GRAPPLE_COOLDOWN
        end
        return
    end

    if not world or actor.aiGrappleCd > 0 or not (cmd and cmd.wantClimb) then
        return
    end

    local startX = actor.x or 0
    local startY = (actor.y or 0) + AIController.shoulderOffsetY(actor)
    local targetX = cmd.climbTargetX or (startX + (actor.facing or 1) * 96)
    local targetY = cmd.climbTargetY or (startY - 140)
    local aimAngle = math.atan2(targetY - startY, WorldGrid.shortestHorizontalDistance(targetX, startX, world))
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    if not (cmd and cmd.allowHorizontalGrapple) and dirY > -0.20 then
        dirY = -0.65
        local len = math.sqrt(dirX * dirX + dirY * dirY)
        dirX, dirY = dirX / len, dirY / len
    end

    local maxRange = hook.range or 300
    local retractX, retractY, retractDist = nil, nil, nil
    for dist = 28, maxRange, 14 do
        local px = WorldGrid.wrapPixelX(startX + dirX * dist, world)
        local py = startY + dirY * dist
        local tx = math.floor(px / Constants.TILE_SIZE)
        local ty = math.floor(py / Constants.TILE_SIZE)
        local mode = WorldGrid.getGrappleMode(world, tx, ty)
        if mode == "impact" then
            actor.tether = {
                anchorX = px,
                anchorY = py,
                offsetY = AIController.shoulderOffsetY(actor),
                length = dist,
                minLength = Constants.GRAPPLE_MIN_ROPE_LENGTH,
                maxLength = maxRange,
                reelSpeed = (cmd and cmd.tetherReel ~= nil) and ((hook.pullSpeed or 420) * cmd.tetherReel) or (hook.pullSpeed or 420),
                pullForce = hook.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE,
                tangentialForce = 0,
                damping = Constants.GRAPPLE_SWING_DAMPING,
                isTaut = true,
            }
            actor.aiGrappleTimer = 0
            actor.onGround = false
            return
        elseif mode == "retract" and not retractX then
            retractX, retractY, retractDist = px, py, dist
        end
    end
    if retractX then
        actor.tether = {
            anchorX = retractX,
            anchorY = retractY,
            offsetY = AIController.shoulderOffsetY(actor),
            length = retractDist,
            minLength = Constants.GRAPPLE_MIN_ROPE_LENGTH,
            maxLength = maxRange,
            reelSpeed = (cmd and cmd.tetherReel ~= nil) and ((hook.pullSpeed or 420) * cmd.tetherReel) or (hook.pullSpeed or 420),
            pullForce = hook.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE,
            tangentialForce = 0,
            damping = Constants.GRAPPLE_SWING_DAMPING,
            isTaut = true,
        }
        actor.aiGrappleTimer = 0
        actor.onGround = false
    end
end

-- Detects approaching hostile projectiles aimed at a flying creature's altitude
-- and returns a vertical dodge direction (-1 up, +1 down, or 0 if clear).
function AIController.senseFlyingThreatDodge(actor, ctx)
    if not actor or not ctx or not ctx.projectiles or #ctx.projectiles == 0 then
        return 0
    end
    local range = Constants.AI_DODGE_DETECT_RANGE
    local cy = (actor.y or 0) - (actor.h or 24) * 0.5
    local halfH = (actor.h or 24) * 0.9
    for _, proj in ipairs(ctx.projectiles) do
        if Factions.canDamage(proj, actor) then
            local dx = WorldGrid.shortestHorizontalDistance(actor.x or 0, proj.x or 0)
            local absDx = math.abs(dx)
            if absDx > 4 and absDx <= range then
                local pvx = proj.vx or 0
                local approaching = (dx > 0 and pvx > 40) or (dx < 0 and pvx < -40)
                if approaching then
                    local tImpact = absDx / math.max(1, math.abs(pvx))
                    local predY = (proj.y or 0) + (proj.vy or 0) * tImpact + 0.5 * (proj.grav or 0) * tImpact * tImpact
                    if math.abs(predY - cy) <= halfH then
                        return (predY >= cy) and -1 or 1
                    end
                end
            end
        end
    end
    return 0
end

-- Readable pre-shot weapon windup state machine:
--   - Pulling `wantFire` starts `actor.windupTimer` (visible telegraph before firing)
--   - Completing windup calls `fireFn()` and sets post-shot recovery `actor.shootCd`
--   - Losing LOS/fire intent mid-windup cleanly cancels the windup
function AIController.updateWeaponWindup(actor, wantFire, dt, fireRate, fireFn)
    local rate = math.max(0.25, fireRate or Constants.TARGET_HIT_INTERVAL)
    if (actor.windupTimer or 0) > 0 then
        if not wantFire then
            actor.windupTimer = 0
            actor.windupTotal = 0
            return false
        end
        actor.windupTimer = actor.windupTimer - dt
        if actor.windupTimer <= 0 then
            actor.windupTimer = 0
            actor.windupTotal = 0
            local fired = fireFn()
            if fired ~= false then
                local recovery = math.max(0.14, rate * (1.0 - Constants.AI_WINDUP_SCALE))
                actor.shootCd = math.max(0.20, recovery)
                actor.shootAnimTimer = recovery
                actor.shootAnimTotal = recovery
                return true
            else
                actor.shootCd = 0.25
                return false
            end
        end
        return false
    end

    actor.shootCd = math.max(0, (actor.shootCd or 0) - dt)
    if wantFire and actor.shootCd <= 0 then
        local windup = math.max(Constants.AI_MIN_WINDUP, rate * Constants.AI_WINDUP_SCALE)
        actor.windupTimer = windup
        actor.windupTotal = windup
    end
    return false
end

-- Stage 4 Vertical Navigation: follows a pre-baked NavGraph path (walk, jump,
-- drop, drop_through, grapple/jetpack) to reach targets across Giant Trees,
-- Floating Platforms, and multi-tier caverns.
-- Returns `active (boolean), edgeKind (string|nil)`.
function AIController.followNavPath(world, actor, brain, goalX, goalY, dt, cmd)
    if not world or not actor or not brain or goalX == nil or goalY == nil then
        return false, nil
    end
    local graph = world.navGraph
    if not graph or not graph.nodes or #graph.nodes == 0 then
        return false, nil
    end

    brain.navTimer = math.max(0, (brain.navTimer or 0) - (dt or 0))
    local dyGoal = math.abs(goalY - (actor.y or 0))
    local needNav = (dyGoal > Constants.NAV_ENGAGE_DY_PX) or (not brain.hasLOS) or (brain.navPath ~= nil)
    if not needNav then
        return false, nil
    end

    -- Always refresh path periodically on navTimer so creatures knocked off a ledge
    -- or missing a jump immediately replan from their actual current platform.
    if brain.navTimer <= 0 or brain.navPath == nil then
        local jv = actor.jumpVel or Constants.JUMP_SPEED_BASE
        local maxJumpUp = math.min(Constants.NAV_MAX_JUMP_UP_PX, (jv * jv) / (2 * Constants.GRAVITY) + 18)
        local caps = {
            canJump = not (actor.tags and actor.tags.canJump == false),
            canDrop = true,
            canGrapple = (actor.grapple ~= nil) or (actor.pack ~= nil and actor.pack.sub == "jetpack"),
            maxJumpUp = maxJumpUp,
        }
        local path = NavGraph.findPath(graph, actor.x, actor.y, goalX, goalY, caps)
        brain.navPath = (path and path.edges and #path.edges > 0) and path.edges or nil
        brain.navIndex = 1
        brain.navTimer = Constants.NAV_REPATH_INTERVAL
        brain.navGoalX = goalX
        brain.navGoalY = goalY
    end

    local edges = brain.navPath
    if not edges or #edges == 0 then
        return false, nil
    end

    -- Advance past edges whose destination platform the actor has already reached
    while brain.navIndex <= #edges do
        local e = edges[brain.navIndex]
        local destNode = graph.nodes[e.to]
        if not destNode then
            brain.navPath = nil
            return false, nil
        end
        local destY = (destNode.isFloating and destNode.plat) and destNode.plat.y or destNode.y
        local dxLand = WorldGrid.shortestHorizontalDistance(e.landX, actor.x or 0)
        local onDestHeight = math.abs((actor.y or 0) - destY) <= Constants.NAV_ARRIVE_TOLERANCE_PX
        local onDestSpan = math.abs(dxLand) <= Constants.NAV_TAKEOFF_TOLERANCE_PX * 1.5
        if onDestHeight and onDestSpan and actor.onGround then
            brain.navIndex = brain.navIndex + 1
        else
            break
        end
    end

    if brain.navIndex > #edges then
        brain.navPath = nil
        return false, nil
    end

    local edge = edges[brain.navIndex]
    local destNode = graph.nodes[edge.to]
    local destY = (destNode and destNode.isFloating and destNode.plat) and destNode.plat.y or (destNode and destNode.y or goalY)
    local dxTakeoff = WorldGrid.shortestHorizontalDistance(edge.takeoffX, actor.x or 0)
    local dxLand = WorldGrid.shortestHorizontalDistance(edge.landX, actor.x or 0)
    local atTakeoff = math.abs(dxTakeoff) <= Constants.NAV_TAKEOFF_TOLERANCE_PX
    if not atTakeoff and edge.kind == "drop_through" and destNode then
        local spanW = WorldGrid.shortestHorizontalDistance(destNode.x2, destNode.x1)
        local rel = WorldGrid.shortestHorizontalDistance(actor.x or 0, destNode.x1)
        if rel >= -8 and rel <= spanW + 8 then
            atTakeoff = true
        end
    end

    if not atTakeoff and actor.onGround then
        cmd.moveDir = dxTakeoff >= 0 and 1 or -1
    else
        cmd.moveDir = math.abs(dxLand) > 6 and (dxLand >= 0 and 1 or -1) or 0
        if edge.kind == "walk" then
            if edge.dy < -8 and actor.onGround then
                cmd.jump = true
            end
        elseif edge.kind == "drop_through" then
            cmd.dropThrough = true
        elseif edge.kind == "jump" then
            if actor.onGround then
                cmd.jump = true
            end
        elseif edge.kind == "grapple" then
            if actor.onGround then
                cmd.jump = true
            end
            cmd.wantClimb = true
            cmd.climbTargetX = edge.anchorX or edge.landX
            cmd.climbTargetY = edge.anchorY or (destY - 24)
        end
    end

    if cmd.moveDir ~= 0 then
        actor.facing = cmd.moveDir
    end
    return true, edge.kind
end

-- Detects when a ground creature is making no horizontal progress while trying to move,
-- invalidates stale NavGraph paths, and triggers a brief jump/back-step/climb unstick reflex.
function AIController.updateStuckRecovery(actor, brain, cmd, dt)
    if not actor or not brain or not cmd then
        return false
    end
    if (brain.unstickTimer or 0) > 0 then
        brain.unstickTimer = math.max(0, brain.unstickTimer - dt)
        cmd.moveDir = brain.unstickDir ~= 0 and brain.unstickDir or -(actor.facing or 1)
        if actor.onGround then
            cmd.jump = true
        end
        if actor.grapple or (actor.pack and actor.pack.sub == "jetpack") then
            cmd.wantClimb = true
        end
        return true
    end

    local wantsMove = math.abs(cmd.moveDir or 0) > 0.1 and (actor.windupTimer or 0) <= 0 and (actor.pounceWindup or 0) <= 0
    if not wantsMove then
        brain.stuckTimer = 0
        brain.lastProgressX = actor.x
        brain.lastProgressY = actor.y
        return false
    end

    if brain.lastProgressX == nil then
        brain.lastProgressX = actor.x
        brain.lastProgressY = actor.y
        brain.stuckTimer = 0
        return false
    end

    local movedX = math.abs(WorldGrid.shortestHorizontalDistance(actor.x or 0, brain.lastProgressX))
    local movedY = math.abs((actor.y or 0) - (brain.lastProgressY or actor.y or 0))
    if movedX >= Constants.AI_STUCK_MIN_MOVE_PX or movedY >= Constants.AI_STUCK_MIN_MOVE_PX then
        brain.lastProgressX = actor.x
        brain.lastProgressY = actor.y
        brain.stuckTimer = 0
        return false
    end

    brain.stuckTimer = (brain.stuckTimer or 0) + dt
    if brain.stuckTimer >= Constants.AI_STUCK_TIME then
        brain.stuckTimer = 0
        brain.lastProgressX = actor.x
        brain.lastProgressY = actor.y
        brain.navPath = nil
        brain.navTimer = 0
        brain.unstickTimer = Constants.AI_UNSTICK_DURATION
        brain.unstickDir = (cmd.moveDir >= 0) and 1 or -1
        if actor.onGround then
            cmd.jump = true
        end
        if actor.grapple or (actor.pack and actor.pack.sub == "jetpack") then
            cmd.wantClimb = true
        end
        return true
    end
    return false
end

return AIController
