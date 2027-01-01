-- =============================================================================
-- PLAYER MOVEMENT (v0.23.0 — NEWTONIAN MOTOR, ICE FRICTION, WALL-KICK, JETPACK & GLIDER)
-- Translates player input into mass-scaled horizontal acceleration, surface-
-- friction braking, energy-derived jump & wall-kick, fuel-burning jetpack
-- thrust, and real 2D aerodynamic glider lift/drag.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local PlayerStats = require("src.player.player_stats")

local PlayerMovement = {}

local function updateMotionTrail(player, dt)
    player.trail = player.trail or {}
    for i = #player.trail, 1, -1 do
        player.trail[i].life = player.trail[i].life - dt
        if player.trail[i].life <= 0 then
            table.remove(player.trail, i)
        end
    end

    local vx, vy = player.vx or 0, player.vy or 0
    if (vx * vx + vy * vy) > Constants.MOTION_TRAIL_MIN_SPEED_SQ then -- avoids sqrt every frame
        local last = player.trail[#player.trail]
        if not last or last.life < Constants.MOTION_TRAIL_LIFETIME * 0.78 then
            player.trail[#player.trail + 1] = {
                x = player.x,
                y = player.y,
                facing = player.facing,
                life = Constants.MOTION_TRAIL_LIFETIME,
                maxLife = Constants.MOTION_TRAIL_LIFETIME,
                isKnockback = false,
            }
            if #player.trail > 8 then
                table.remove(player.trail, 1)
            end
        end
    end
end

function PlayerMovement.tickTimers(gameState, player, dt)
    player:tickTimers(dt) -- unified Creature timers (hitFlash, attackCd, hazardCooldown, recoilLockTimer, slow, energy)
    player.muzzleFlash = math.max(0, (player.muzzleFlash or 0) - dt)
    player.idleTime = (player.idleTime or 0) + dt
    player.dropTimer = math.max(0, player.dropTimer - dt)
    player.recoveryTimer = math.max(0, (player.recoveryTimer or 0) - dt)
    player.wallCoyote = math.max(0, (player.wallCoyote or 0) - dt)

    updateMotionTrail(player, dt)

    if player.swapTimer > 0 then
        player.swapTimer = player.swapTimer - dt
        if player.swapTimer <= 0 then
            player.swapTimer = 0
            if player.pendingSlot then
                player.activeSlot = player.pendingSlot
                player.pendingSlot = nil
                -- Immediately recalculate physics mass & penetration for the newly drawn weapon!
                if gameState then
                    PlayerStats.recalculate(gameState, player)
                end
            end
        end
    end

end

function PlayerMovement.updateCrouch(world, player, input)
    local wantsCrouch = input.down and player.onGround and (player.tether == nil)
    if wantsCrouch then
        player.crouching = true
        player.h = Constants.HUMANOID_CROUCH_HEIGHT
    elseif player.crouching then
        if Physics.hasCeilingClearance(world, player.x, player.y, player.w, Constants.HUMANOID_STANDING_HEIGHT) then
            player.crouching = false
            player.h = Constants.HUMANOID_STANDING_HEIGHT
        end
    end
end

local function applyHorizontalMotor(player, moveX, dt)
    local isCrouching = player.crouching and player.onGround
    local maxMoveSpeed = isCrouching and (player.speed * Constants.HUMANOID_CROUCH_SPEED_RATIO) or player.speed
    Physics.applyCreatureHorizontalMotor(player, moveX, maxMoveSpeed, dt)
end

-- Real-physics Jetpack (burns Ship Jump Fuel LY for clutch upward thrust F / m)
-- and Glider (real 2D aerodynamic lift perpendicular to airflow + induced drag).
function PlayerMovement.updateTraversalPack(ctx, gameState, player, dt, input, assets)
    player.jetpacking = false
    player.gliding = false

    local pack = gameState and gameState.equipped and gameState.equipped.pack
    if not pack or player.onGround or player.tether ~= nil then
        return
    end

    if pack.sub == "jetpack" then
        local ship = gameState.ship
        if input.dash and ship and (ship.fuel or 0) > 0 then
            local fuelPerSec = pack.fuelPerSec or Constants.JETPACK_FUEL_LY_PER_SEC
            local burn = math.min(ship.fuel, fuelPerSec * dt)
            if burn > 0 then
                ship.fuel = math.max(0, ship.fuel - burn)
                local thrust = pack.thrustForce or Constants.JETPACK_THRUST_FORCE
                Physics.addForce(player, 0, -thrust)
                player.jetpacking = true
                if ctx and math.random() < 0.75 then
                    Effects.spawnParticles(ctx, player.x - (player.facing or 1) * 6, player.y - 10, { 1.0, 0.62, 0.22 }, 1, 95)
                end
            end
        end
    elseif pack.sub == "glider" then
        local wantsGlide = input.dash or (input.jumpHeld and player.vy > Constants.GLIDER_AUTO_DEPLOY_VY)
        if wantsGlide then
            player.gliding = true
            Physics.applyGliderAerodynamics(player, pack.liftCoeff, pack.dragCoeff)
        end
    end
end

function PlayerMovement.updateVelocity(ctx, gameState, player, dt, input, assets)
    local moveX = (input.right and 1 or 0) - (input.left and 1 or 0)
    applyHorizontalMotor(player, moveX, dt)

    if player.onGround then
        player.coyote = Constants.COYOTE_TIME_SECONDS
        player.jumpsUsed = 0
        player.wallCoyote = 0
    else
        player.coyote = math.max(0, player.coyote - dt)
    end

    if input.down and input.jumpPressed then
        player.dropTimer = Constants.CATWALK_DROP_DURATION
    elseif input.jumpPressed and player.coyote > 0 and not player.crouching then
        -- Newton's 3rd Law: if standing on a dynamic floating platform, push it down!
        if player._standingPlatform then
            local plat = player._standingPlatform
            local pMass = Physics.getMass(player)
            local platMass = math.max(1, plat.mass or Constants.FLOAT_PLAT_DEFAULT_MASS)
            plat.vy = (plat.vy or 0) + (pMass * player.jumpVel) / platMass
            player._standingPlatform = nil
        end
        player.vy = -player.jumpVel
        player.coyote = 0
        player.jumpsUsed = 1
        Effects.spawnParticles(ctx, player.x, player.y, { 0.85, 0.82, 0.72 }, 5, 75)
        AssetLoader.playSound(assets, "jump")
    elseif input.jumpPressed and (player.wallCoyote or 0) > 0 and (player.wallTouchDir or 0) ~= 0 and not player.crouching then
        -- Energy-conserving Wall-Kick: splits exact Jump Work between normal kick and upward lift!
        local hShare = Constants.WALL_KICK_HORIZONTAL_SHARE
        local kickVx = -player.wallTouchDir * player.jumpVel * math.sqrt(hShare)
        local kickVy = -player.jumpVel * math.sqrt(1 - hShare)
        player.vx = kickVx
        player.vy = math.min(player.vy, kickVy)
        player.wallCoyote = 0
        player.wallTouchDir = 0
        Effects.spawnParticles(ctx, player.x, player.y - 24, { 0.80, 0.92, 1.0 }, 7, 110)
        AssetLoader.playSound(assets, "jump")
    end

    PlayerMovement.updateTraversalPack(ctx, gameState, player, dt, input, assets)
end

return PlayerMovement
