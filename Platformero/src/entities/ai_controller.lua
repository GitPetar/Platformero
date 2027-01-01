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
local WeaponComponents = require("src.config.weapon_components")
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
            local dx = WorldGrid.shortestHorizontalDistance(actor.x or 0, proj.x or 0, ctx.world)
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

-- Smoothly unhooks and retracts an AI creature's weighted grapple hook back to shoulder (never vanishes).
local function beginAIGrappleRetract(actor)
    local tether = actor and actor.tether
    if not tether or not tether.hookBody then
        actor.tether = nil
        return
    end
    local hook = tether.hookBody
    hook.snagged = false
    hook.snagKind = nil
    tether.targetBody = nil
    tether.targetOffsetX = nil
    tether.targetOffsetY = nil
    tether.isTaut = false
    tether.reelSpeed = 0
    tether.tangentialForce = 0
    tether.clawOpen = false
    tether.slackMode = true
    tether.forceRetract = true
    tether.reelingHook = true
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
        beginAIGrappleRetract(actor)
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

-- Executes a virtual flying movement command (Probes / aerial creatures) using 100%
-- Newtonian thruster forces under full planetary gravity with an independent fixed fuel tank.
-- Zero velocity snapping, zero 0G cheating, zero jump collision cushioning.
function AIController.executeFlying(world, actor, cmd, dt, slowMult)
    actor.maxFuel = actor.maxFuel or Constants.FLY_FUEL_MAX
    if actor.fuel == nil then actor.fuel = actor.maxFuel end
    actor.gravityScale = 1.0
    actor.thrustX = 0
    actor.thrustY = 0

    local safeDt = math.max(0, dt or 0)
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    local mass = Physics.getMass(actor)

    -- Grounded fuel regeneration (independent of all creature stats & level)
    if actor.onGround then
        actor.fuel = math.min(actor.maxFuel, actor.fuel + Constants.FLY_FUEL_REGEN_GROUND * safeDt)
    end
    if actor.fuel <= 0 then
        actor.refueling = true
    end
    local resumeRatio = (cmd and cmd.refuelResumeRatio) or Constants.FLY_FUEL_RESUME_RATIO
    if actor.refueling and actor.fuel >= actor.maxFuel * resumeRatio then
        actor.refueling = false
    end

    local groundedRefuel = actor.onGround and (actor.refueling or actor.fuel <= 0)
    if groundedRefuel then
        Physics.applyGroundFriction(actor, Constants.CREATURE_GROUND_FRICTION * 0.4 * (actor.groundFriction or 1.0), safeDt)
    elseif actor.fuel > 0 then
        local maxSpeed = (actor.speed or Constants.WALK_SPEED_BASE) * (slowMult or 1.0)
        local maxVy = Constants.CREATURE_FLY_MAX_VY
        local desiredVx, desiredVy
        if actor.refueling then
            desiredVx = 0
            desiredVy = Constants.FLY_SAFE_LAND_VY
        else
            local moveX = ((cmd and cmd.moveDir) or 0) * ((cmd and cmd.speedScale) or 1.0)
            local moveY = (cmd and cmd.moveY) or 0
            desiredVx = moveX * maxSpeed + ((cmd and cmd.sepVx) or 0)
            desiredVy = (cmd and cmd.targetVy ~= nil) and cmd.targetVy or (moveY * maxVy)
        end

        local ax = (desiredVx - (actor.vx or 0)) * Constants.CREATURE_FLY_VEL_GAIN_X
        if ax > Constants.CREATURE_FLY_ACCEL_X then ax = Constants.CREATURE_FLY_ACCEL_X
        elseif ax < -Constants.CREATURE_FLY_ACCEL_X then ax = -Constants.CREATURE_FLY_ACCEL_X end

        local maxT = Constants.CREATURE_FLY_MAX_THRUST_ACCEL
        local maxClimbNet = math.max(0, maxT - worldGrav)
        local climbCap = (actor.refueling or (actor.vy or 0) > desiredVy + 40)
            and maxClimbNet
            or math.min(Constants.CREATURE_FLY_ACCEL_Y, maxClimbNet)
        local ayNet = (desiredVy - (actor.vy or 0)) * Constants.CREATURE_FLY_VEL_GAIN_Y
        if ayNet > worldGrav then ayNet = worldGrav
        elseif ayNet < -climbCap then ayNet = -climbCap end
        local ayThrust = math.min(0, ayNet - worldGrav)

        local aMag = math.sqrt(ax * ax + ayThrust * ayThrust)
        if aMag > maxT then
            local s = maxT / aMag
            ax = ax * s
            ayThrust = ayThrust * s
            aMag = maxT
        end

        local burn = (aMag / Constants.GRAVITY) * Constants.FLY_FUEL_BURN_PER_G_SEC * safeDt
        if burn > actor.fuel and burn > 0 then
            local s = actor.fuel / burn
            ax = ax * s
            ayThrust = ayThrust * s
            actor.fuel = 0
            actor.refueling = true
        else
            actor.fuel = math.max(0, actor.fuel - burn)
        end

        Physics.addForce(actor, mass * ax, mass * ayThrust)
        actor.thrustX = ax / maxT
        actor.thrustY = ayThrust / maxT
    end

    local contact = Physics.step(world, actor, dt)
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
    local fallingHard = (actor.vy or 0) > safeLand * 0.75
    local wantClimb = cmd and cmd.wantClimb and true or false

    if pack.sub == "jetpack" then
        local maxClimbVy = -(actor.jumpVel or Constants.JUMP_SPEED_BASE) * 0.95
        local reserveFuel = Constants.AI_PACK_MAX_FUEL * 0.35
        local aboveTarget = (cmd and cmd.climbTargetY ~= nil) and ((actor.y or 0) <= cmd.climbTargetY)
        local shouldClimb = wantClimb and (not aboveTarget) and ((actor.vy or 0) > maxClimbVy) and (actor.aiPackFuel > reserveFuel)
        if (fallingHard or shouldClimb) and actor.aiPackFuel > 0 then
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

-- Solves a wall-clearing ballistic grapple launch angle for AI humanoids.
-- Returns (aimAngle, startClawOpen, wallClearTopY):
--   - If a solid wall blocks the horizontal path toward `targetX`, computes an upward lob
--     aimed cleanly OVER the wall's top corner with clawOpen = false (flips open to bite once past).
--   - If aiming at a retract-mode anchor (CATWALK/GRAPPLE_BG/TREE_TRUNK), launches clawOpen = false.
--   - Otherwise (open ceiling / overhead ledge), launches clawOpen = true so the hook bites on impact!
local function solveBallisticGrappleAngle(world, startX, startY, targetX, targetY, launchSpeed, gravity)
    local tilePx = Constants.TILE_SIZE
    local dx = WorldGrid.shortestHorizontalDistance(targetX, startX, world)
    local dy = targetY - startY
    local g = math.max(100, gravity or Constants.GRAVITY)
    local v = math.max(200, launchSpeed or 950)
    local dirSign = dx >= 0 and 1 or -1

    -- 1. Check if a solid wall blocks the path ahead (within 1..5 tiles)
    local startTx = math.floor(startX / tilePx)
    local startTy = math.floor(startY / tilePx)
    local wallTx, wallTopTy = nil, nil
    if world and math.abs(dx) > tilePx * 0.8 then
        local maxScan = math.min(6, math.max(1, math.ceil(math.abs(dx) / tilePx)))
        for s = 1, maxScan do
            local tx = startTx + dirSign * s
            if WorldGrid.isSolid(world, tx, startTy) then
                -- Climb upward to find the top edge of this solid wall
                local ty = startTy
                while ty > 1 and WorldGrid.isSolid(world, tx, ty - 1) do
                    ty = ty - 1
                end
                wallTx = tx
                wallTopTy = ty
                break
            end
        end
    end

    if wallTx and wallTopTy then
        local topY = wallTopTy * tilePx - 36 -- clear lip with generous arc margin
        local edgeX = (dirSign > 0) and (wallTx * tilePx - 6) or ((wallTx + 1) * tilePx + 6)
        local wdx = WorldGrid.shortestHorizontalDistance(edgeX, startX, world)
        local wdy = topY - startY
        local aimX = dirSign * math.max(math.abs(wdx) + 18, 56)
        local tEst = math.min(0.45, math.sqrt(aimX * aimX + wdy * wdy) / v)
        local aimDy = wdy - 0.5 * g * tEst * tEst
        return math.atan2(aimDy, aimX), false, wallTopTy * tilePx
    end

    -- 2. Open path: check if target tile is a retract anchor
    local targetMode = world and WorldGrid.getGrappleMode(world, math.floor(targetX / tilePx), math.floor(targetY / tilePx))
    local startOpen = (targetMode ~= "retract")
    local tEst = math.min(0.65, math.sqrt(dx * dx + dy * dy) / v)
    local aimDy = dy - 0.5 * g * tEst * tEst
    return math.atan2(aimDy, dx), startOpen, nil
end

-- Gear-Using AI: Weighted Physical Grappling Hook + Corner-Wrapping Rope (exact Player parity!).
-- Uses the same hold-bounce (`clawOpen=false`) / release-bite (`clawOpen=true`) mechanics:
--   - Overhead ledges / ceilings: throws with clawOpen=true to bite on impact.
--   - Blocking walls: lobs over the wall lip with clawOpen=false, then opens to bite roof/far side!
function AIController.updateGrapple(world, actor, cmd, dt)
    local hook = actor and actor.grapple
    if not hook or type(hook) ~= "table" or not hook.range then
        return
    end
    actor.aiGrappleCd = math.max(0, (actor.aiGrappleCd or 0) - dt)

    if actor.tether then
        local tether = actor.tether
        if tether.stowed then
            actor.tether = nil
            actor.aiGrappleTimer = 0
            actor.aiGrappleFlyTimer = 0
            actor._aiWallTopY = nil
            actor.aiGrappleCd = math.min(Constants.AI_GRAPPLE_COOLDOWN * 0.4, hook.cooldown or 0.55)
            return
        end
        if cmd and cmd.grappleRelease then
            actor.tether = nil
            actor.aiGrappleTimer = 0
            actor.aiGrappleFlyTimer = 0
            actor._aiWallTopY = nil
            actor.aiGrappleCd = math.min(Constants.AI_GRAPPLE_COOLDOWN, hook.cooldown or 0.55)
            return
        end

        local shoulderY = actor.y + AIController.shoulderOffsetY(actor)
        local maxLen = hook.range or 300
        local reelCmd = (cmd and cmd.tetherReel)

        -- In-flight / hauling-back physical hook management (exact mirror of Player 3-button mechanics!)
        if tether.hookBody and not tether.hookBody.snagged and not tether.targetBody then
            if tether.forceRetract then
                tether.reelingHook = true
                tether.clawOpen = false
                return
            end
            local hb = tether.hookBody
            actor.aiGrappleFlyTimer = (actor.aiGrappleFlyTimer or 0) + dt
            if not tether.clawOpen then
                local clearedWall = actor._aiWallTopY and (hb.y < actor._aiWallTopY - 6) and (#tether.pivots >= 1 or hb.vy >= -40)
                local passedAnchor = hb.passedRetractAnchor == true
                local hitEdge = (#tether.pivots >= 1 and hb.vy >= 0) or hb.onGround or tether.isTaut or actor.aiGrappleFlyTimer >= 0.45
                if clearedWall or passedAnchor or hitEdge then
                    tether.clawOpen = true
                    tether.slackMode = false
                    if (passedAnchor and not (tether.pivots and #tether.pivots >= 1)) or tether.isTaut then
                        tether.reelingHook = true
                    elseif hb.onBiteableGround or (tether.pivots and #tether.pivots >= 1 and (not tether.pivots[1].bouncy) and hb.hitBiteableWall) then
                        hb.snagged = true
                        hb.snagKind = (tether.pivots and #tether.pivots >= 1) and "corner" or "bite"
                        hb.vx, hb.vy = 0, 0
                        tether.reelingHook = false
                        local totalLen = Physics.computeRopeLength(actor, tether, world)
                        tether.length = math.max(tether.minLength, math.min(tether.maxLength, totalLen))
                        tether.isTaut = true
                    end
                end
            elseif tether.isTaut then
                -- Open claw missed into empty air & hit maxLength: actively reel back (*UP) so AI doesn't stall
                tether.reelingHook = true
            elseif actor.aiGrappleFlyTimer >= 1.2 then
                actor.tether = nil
                actor.aiGrappleTimer = 0
                actor.aiGrappleFlyTimer = 0
                actor._aiWallTopY = nil
                actor.aiGrappleCd = Constants.AI_GRAPPLE_COOLDOWN * 0.5
            end
            return
        end

        tether.reelingHook = false

        actor.aiGrappleTimer = (actor.aiGrappleTimer or 0) + dt
        local totalDist, _, activeX, activeY = Physics.computeRopeLength(actor, tether, world)
        local dx = WorldGrid.shortestHorizontalDistance(activeX, actor.x, world)
        local dy = activeY - shoulderY
        local activeDist = math.sqrt(dx * dx + dy * dy)

        -- Dynamic reel & tangential pendulum swing pumping from virtual controller (player parity!)
        if reelCmd ~= nil then
            if reelCmd > 0 then
                tether.reelSpeed = (hook.pullSpeed or 420) * reelCmd
            elseif reelCmd < 0 then
                tether.reelSpeed = (hook.pullSpeed or 420) * Constants.GRAPPLE_REEL_OUT_RATIO * reelCmd
            else
                tether.reelSpeed = 0
            end
        else
            tether.reelSpeed = hook.pullSpeed or 420
        end
        if cmd and cmd.tetherPump and cmd.tetherPump ~= 0 and not actor.onGround and tether.isTaut then
            tether.tangentialForce = cmd.tetherPump * (hook.swingForce or Constants.GRAPPLE_SWING_FORCE)
        else
            tether.tangentialForce = 0
        end

        -- Rule-based / NavGraph AI wall-top vault: crest the ledge & hop cleanly OVER the wall!
        if reelCmd == nil and actor.aiGrappleTimer > 0.15 and shoulderY <= activeY + 28 and activeDist <= Constants.GRAPPLE_MIN_ROPE_LENGTH + 28 then
            local jv = actor.jumpVel or Constants.JUMP_SPEED_BASE
            local vaultDir = (cmd and cmd.climbTargetX) and ((WorldGrid.shortestHorizontalDistance(cmd.climbTargetX, actor.x, world) >= 0) and 1 or -1) or (actor.facing or 1)
            beginAIGrappleRetract(actor)
            actor.aiGrappleTimer = 0
            actor.aiGrappleFlyTimer = 0
            actor._aiWallTopY = nil
            actor.aiGrappleCd = Constants.AI_GRAPPLE_COOLDOWN * 0.65
            actor.vy = math.min(actor.vy or 0, 0) - jv * Constants.GRAPPLE_RELEASE_JUMP_FACTOR
            actor.vx = vaultDir * math.max(math.abs(actor.vx or 0), (actor.speed or Constants.WALK_SPEED_BASE) * 0.85)
            actor.onGround = false
            return
        end

        if totalDist > maxLen * Constants.GRAPPLE_SNAP_RANGE_MULT
            or (reelCmd == nil and totalDist <= Constants.GRAPPLE_MIN_ROPE_LENGTH + 14)
            or (reelCmd == nil and actor.aiGrappleTimer >= Constants.AI_GRAPPLE_MAX_DURATION) then
            actor.tether = nil
            actor.aiGrappleTimer = 0
            actor.aiGrappleFlyTimer = 0
            actor._aiWallTopY = nil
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
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    local aimAngle, startClawOpen, wallTopY = solveBallisticGrappleAngle(world, startX, startY, targetX, targetY, hook.launchSpeed or 950, worldGrav)
    if not wallTopY and not (cmd and cmd.allowHorizontalGrapple) and math.sin(aimAngle) > -0.25 then
        local dirSign = (WorldGrid.shortestHorizontalDistance(targetX, startX, world) >= 0) and 1 or -1
        aimAngle = math.atan2(-0.82, dirSign * 0.57)
    end

    actor.tether = Physics.createGrappleTether(actor, hook, aimAngle, world, { slackMode = true, clawOpen = startClawOpen })
    actor.tether.reelSpeed = (cmd and cmd.tetherReel ~= nil) and ((hook.pullSpeed or 420) * cmd.tetherReel) or (hook.pullSpeed or 420)
    actor._aiWallTopY = wallTopY
    actor.aiGrappleTimer = 0
    actor.aiGrappleFlyTimer = 0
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
            local dx = WorldGrid.shortestHorizontalDistance(actor.x or 0, proj.x or 0, ctx.world)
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
    local wpn = actor and actor.weapon
    local windupScale = (wpn and wpn.windupFraction) or Constants.AI_WINDUP_SCALE
    local recoveryScale = (wpn and wpn.recoveryFraction) or (1.0 - windupScale)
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
                local recovery = math.max(0.14, rate * recoveryScale)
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
        local windup = math.max(Constants.AI_MIN_WINDUP, rate * windupScale)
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
        local effGrav = math.max(100, (world and world.gravity) or Constants.GRAVITY)
        local maxJumpUp = math.min(Constants.NAV_MAX_JUMP_UP_PX, (jv * jv) / (2 * effGrav) + 18)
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
        local dxLand = WorldGrid.shortestHorizontalDistance(e.landX, actor.x or 0, world)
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
    local dxTakeoff = WorldGrid.shortestHorizontalDistance(edge.takeoffX, actor.x or 0, world)
    local dxLand = WorldGrid.shortestHorizontalDistance(edge.landX, actor.x or 0, world)
    local atTakeoff = math.abs(dxTakeoff) <= Constants.NAV_TAKEOFF_TOLERANCE_PX
    if not atTakeoff and edge.kind == "drop_through" and destNode then
        local spanW = WorldGrid.shortestHorizontalDistance(destNode.x2, destNode.x1, world)
        local rel = WorldGrid.shortestHorizontalDistance(actor.x or 0, destNode.x1, world)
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
function AIController.updateStuckRecovery(actor, brain, cmd, dt, world)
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

    local movedX = math.abs(WorldGrid.shortestHorizontalDistance(actor.x or 0, brain.lastProgressX, world))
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

-- Shared AI minimum safe blast distance & muzzle wall-clearance check (prevents point-blank & wall-clip suicides).
function AIController.isWeaponUnsafeClose(actor, dist, world, muzzleX, muzzleY, aimAngle)
    if not actor or not actor.weapon or not actor.weapon.explosive or not dist then
        return false
    end
    local sub = actor.weapon.sub
    if sub == "mine" then
        return dist < (actor.weapon.triggerRadius or Constants.MINE_BASE_TRIGGER_RADIUS) * 0.9
    end
    local r = actor.weapon.blastRadius or actor.weapon.blast or Constants.BLAST_BASE_RADIUS
    if dist < r * Constants.AI_EXPLOSIVE_SAFE_DIST_MULT then
        return true
    end
    if world and muzzleX and muzzleY and aimAngle and (sub == "rocket" or sub == "homing") then
        local tilePx = (world and world.TILE) or Constants.TILE_SIZE
        local dx, dy = math.cos(aimAngle), math.sin(aimAngle)
        local checkLen = r * 0.95
        for s = 1, 4 do
            local d = checkLen * (s / 4)
            local px = WorldGrid.wrapPixelX(muzzleX + dx * d, world)
            local py = muzzleY + dy * d
            if WorldGrid.isSolid(world, math.floor(px / tilePx), math.floor(py / tilePx)) then
                return true
            end
        end
    end
    return false
end

-- Unified aim solver supporting continuous beams, rockets/homing, plasma, and ballistic arcs.
function AIController.solveWeaponAim(actor, target, muzzleX, muzzleY, fallbackDx, fallbackDy, world)
    if not target then
        return math.atan2(fallbackDy or 0, fallbackDx or 1)
    end
    local AIPerception = require("src.entities.ai_perception")
    local wpn = actor and actor.weapon
    if wpn and wpn.continuous then
        local tx = WorldGrid.shortestHorizontalDistance(target.x or 0, muzzleX, world)
        local ty = ((target.y or 0) - (target.h or 32) * 0.5) - muzzleY
        return math.atan2(ty, tx)
    end
    local sub = wpn and wpn.sub or nil
    local isEnergy = (wpn and (wpn.projectileType == "energy" or sub == "plasma" or sub == "laser")) or (actor and not actor.hasGear and actor.flying)
    local baseProjMass = isEnergy and Constants.LASER_MASS or Constants.BALLISTIC_MASS
    local projMass = (wpn and wpn.projMass) or (baseProjMass * ((actor and actor.batteryMult) or 1.0))
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    local gravScale = (wpn and wpn.gravityScale ~= nil) and wpn.gravityScale or (isEnergy and 0.0 or 1.0)
    local shotDmg = (wpn and (wpn.energyPerShot or ((wpn.energy or Constants.WEAPON_CHARGE_PER_SEC) * Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)))
        or (actor and (actor.shotEnergy or actor.dmg)) or 16
    local pellets = math.max(1, (wpn and wpn.pellets) or (actor and actor.pellets) or 1)
    local launchSpeed, effGrav
    if wpn and (WeaponComponents.hasComponent(wpn, "thruster") or sub == "rocket" or sub == "homing") then
        local isHm = WeaponComponents.hasComponent(wpn, "homing") or sub == "homing"
        if wpn.accelRocket or (not isHm and sub == "rocket") then
            local a = wpn.rocketAccel or Constants.ROCKET_BASE_THRUST_ACCEL
            local ls = wpn.launchEnergyShare or Constants.ROCKET_LAUNCH_ENERGY_SHARE
            local v0 = Physics.projectileSpeedFromEnergy((shotDmg * ls) / pellets, projMass)
            local dx = WorldGrid.shortestHorizontalDistance(target.x or 0, muzzleX, world)
            local dy = ((target.y or 0) - (target.h or 32) * 0.5) - muzzleY
            local d = math.max(1, math.sqrt(dx * dx + dy * dy))
            local tFlight = (-v0 + math.sqrt(v0 * v0 + 2 * a * d)) / math.max(1, a)
            launchSpeed = d / math.max(0.05, tFlight)
            effGrav = 0
        else
            local ls = wpn.launchEnergyShare or Constants.HOMING_LAUNCH_ENERGY_SHARE
            local launchE = (shotDmg * ls) / pellets
            launchSpeed = Physics.projectileSpeedFromEnergy(launchE, projMass)
                + 0.5 * (wpn.rocketAccel or Constants.HOMING_BASE_THRUST_ACCEL) * 0.35
            effGrav = worldGrav * 0.35
        end
    else
        launchSpeed = Physics.projectileSpeedFromEnergy(shotDmg / pellets, projMass)
        effGrav = worldGrav * gravScale
    end
    return AIPerception.solveAimAngle(muzzleX, muzzleY, target, launchSpeed, effGrav, world)
end

-- Shared helper: scans visible same-faction allies and finds the most endangered ally
-- (closest hostile threatening them or lowest HP ratio) so Guards can prioritize Allies > Self > Kills.
function AIController.findEndangeredAlly(actor, ctx, world)
    if not actor or not ctx then return nil, 1.0, math.huge, nil, math.huge end
    local ax = actor.x or 0
    local ay = (actor.y or 0) - (actor.h or 48) * 0.5
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local allies, hostiles = {}, {}
    local seen = {}
    local function collect(e)
        if not e or e == actor or seen[e] or (e.hp or 0) <= 0 then return end
        seen[e] = true
        local dx = WorldGrid.shortestHorizontalDistance(e.x or 0, ax, world)
        local dy = ((e.y or 0) - (e.h or 48) * 0.5) - ay
        if math.abs(dx) > halfW or math.abs(dy) > halfH then return end
        if Factions.isSameFaction(actor, e) then
            allies[#allies + 1] = e
        elseif Factions.isHostile(actor, e) then
            hostiles[#hostiles + 1] = e
        end
    end
    if ctx.players then
        for i = 1, #ctx.players do
            local entry = ctx.players[i]
            collect(entry and (entry.player or entry))
        end
    end
    if ctx.localPlayer then collect(ctx.localPlayer) end
    if ctx.player then collect(ctx.player) end
    if ctx.guards then for i = 1, #ctx.guards do collect(ctx.guards[i]) end end
    if ctx.enemies then for i = 1, #ctx.enemies do collect(ctx.enemies[i]) end end

    local bestAlly, bestHpR, bestAllyDist = nil, 1.0, math.huge
    local bestThreat, bestThreatDist = nil, math.huge
    local bestUrgency = -math.huge
    local protectR = Constants.GUARD_ALLY_PROTECT_RANGE

    for i = 1, #allies do
        local al = allies[i]
        local alX, alY = al.x or 0, (al.y or 0) - (al.h or 48) * 0.5
        local adx = WorldGrid.shortestHorizontalDistance(alX, ax, world)
        local ady = alY - ay
        local alDist = math.sqrt(adx * adx + ady * ady)
        local hpR = (al.hp or 0) / math.max(1.0, al.maxHP or 1.0)
        local nearH, nearHD = nil, math.huge
        for j = 1, #hostiles do
            local h = hostiles[j]
            local hdx = WorldGrid.shortestHorizontalDistance(h.x or 0, alX, world)
            local hdy = ((h.y or 0) - (h.h or 48) * 0.5) - alY
            local hd = math.sqrt(hdx * hdx + hdy * hdy)
            if hd < nearHD then nearHD = hd; nearH = h end
        end
        local threatUrgency = (nearH and nearHD < protectR) and (2.0 * (1.0 - nearHD / protectR)) or 0.0
        local urgency = (1.0 - hpR) * 2.5 + threatUrgency - (alDist / math.max(1, halfW)) * 0.1
        if urgency > bestUrgency then
            bestUrgency = urgency
            bestAlly, bestHpR, bestAllyDist = al, hpR, alDist
            bestThreat, bestThreatDist = nearH, nearHD
        end
    end
    return bestAlly, bestHpR, bestAllyDist, bestThreat, bestThreatDist
end

-- Shared helper: computes optimal Kamikaze Probe dive point (multi-enemy cluster centroid
-- with lateral ally-avoidance flanking) plus proximity checks for voluntary fuse holding.
function AIController.computeBomberDiveGoal(world, bomber, ctx, target)
    local bx = (bomber and bomber.x) or 0
    local by = (bomber and bomber.y or 0) - ((bomber and bomber.h) or 24) * 0.5
    local blastR = Constants.BOMBER_PROBE_BLAST_RADIUS
    local linkR = blastR * Constants.BOMBER_CLUSTER_LINK_MULT
    local avoidR = blastR * Constants.BOMBER_ALLY_AVOID_MULT
    local holdR = blastR * Constants.BOMBER_ALLY_HOLD_FUSE_MULT
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H

    local hostiles, allies = {}, {}
    local seen = {}
    local function collect(e)
        if not e or e == bomber or seen[e] or (e.hp or 0) <= 0 then return end
        seen[e] = true
        local dx = WorldGrid.shortestHorizontalDistance(e.x or 0, bx, world)
        local dy = ((e.y or 0) - (e.h or 48) * 0.5) - by
        if math.abs(dx) > halfW or math.abs(dy) > halfH then return end
        if Factions.isSameFaction(bomber, e) then
            allies[#allies + 1] = e
        elseif Factions.isHostile(bomber, e) then
            hostiles[#hostiles + 1] = e
        end
    end
    if ctx then
        if ctx.players then
            for i = 1, #ctx.players do
                local entry = ctx.players[i]
                collect(entry and (entry.player or entry))
            end
        end
        if ctx.localPlayer then collect(ctx.localPlayer) end
        if ctx.player then collect(ctx.player) end
        if ctx.enemies then for i = 1, #ctx.enemies do collect(ctx.enemies[i]) end end
        if ctx.guards then for i = 1, #ctx.guards do collect(ctx.guards[i]) end end
    end

    local enemiesInBlast = 0
    for i = 1, #hostiles do
        local h = hostiles[i]
        local hdx = WorldGrid.shortestHorizontalDistance(h.x or 0, bx, world)
        local hdy = ((h.y or 0) - (h.h or 48) * 0.5) - by
        if hdx * hdx + hdy * hdy <= blastR * blastR then
            enemiesInBlast = enemiesInBlast + 1
        end
    end
    local allyTooClose = false
    for i = 1, #allies do
        local al = allies[i]
        local adx = WorldGrid.shortestHorizontalDistance(al.x or 0, bx, world)
        local ady = ((al.y or 0) - (al.h or 48) * 0.5) - by
        if adx * adx + ady * ady <= holdR * holdR then
            allyTooClose = true
            break
        end
    end

    local tx = (target and target.x) or bx
    local ty = (target and ((target.y or 0) - (target.h or 48) * 0.5)) or by
    if #hostiles > 0 then
        -- Cluster centroid anchored around primary target (or closest hostile)
        local sumX, sumY, count = 0, 0, 0
        for i = 1, #hostiles do
            local h = hostiles[i]
            local hx, hy = h.x or 0, (h.y or 0) - (h.h or 48) * 0.5
            local ldx = WorldGrid.shortestHorizontalDistance(hx, tx, world)
            local ldy = hy - ty
            if ldx * ldx + ldy * ldy <= linkR * linkR then
                sumX = sumX + ldx
                sumY = sumY + ldy
                count = count + 1
            end
        end
        if count > 0 then
            tx = WorldGrid.wrapPixelX(tx + sumX / count, world)
            ty = ty + sumY / count
        end
    end

    -- Bias dive point away from any same-faction ally inside the blast avoidance margin
    local pushX, pushY = 0, 0
    for i = 1, #allies do
        local al = allies[i]
        local adx = WorldGrid.shortestHorizontalDistance(tx, al.x or 0, world)
        local ady = ty - ((al.y or 0) - (al.h or 48) * 0.5)
        local aDist = math.sqrt(adx * adx + ady * ady)
        if aDist < avoidR then
            local w = (1.0 - aDist / avoidR) * (blastR * 0.60)
            if aDist < 1 then
                pushX = pushX + 1 * w
            else
                pushX = pushX + (adx / aDist) * w
                pushY = pushY + (ady / aDist) * w
            end
        end
    end
    local goalX = WorldGrid.wrapPixelX(tx + pushX, world)
    local goalY = ty + pushY
    return goalX, goalY, allyTooClose, enemiesInBlast
end

return AIController
