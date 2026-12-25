-- =============================================================================
-- PLAYER MOVEMENT (v0.18.0 — PURE NEWTONIAN MOTOR, INERTIA, CROUCH & JUMP)
-- Translates player input into mass-scaled horizontal acceleration, ground
-- bracing friction, and energy-derived jump velocity. Delegates energy regen
-- and motorMassRatio to Creature (src/entities/creature.lua).
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")

local PlayerMovement = {}

local function updateMotionTrail(player, dt)
    player.trail = player.trail or {}
    for i = #player.trail, 1, -1 do
        player.trail[i].life = player.trail[i].life - dt
        if player.trail[i].life <= 0 then
            table.remove(player.trail, i)
        end
    end

    local speed = math.sqrt((player.vx or 0) ^ 2 + (player.vy or 0) ^ 2)
    if speed > 260 then
        local last = player.trail[#player.trail]
        if not last or last.life < 0.14 then
            player.trail[#player.trail + 1] = {
                x = player.x,
                y = player.y,
                facing = player.facing,
                life = 0.18,
                maxLife = 0.18,
                isKnockback = (player.knockbackTimer or 0) > 0,
            }
            if #player.trail > 8 then
                table.remove(player.trail, 1)
            end
        end
    end
end

function PlayerMovement.tickTimers(gameState, player, dt)
    player.invuln = math.max(0, player.invuln - dt)
    player.attackCd = math.max(0, player.attackCd - dt)
    player.muzzleFlash = math.max(0, (player.muzzleFlash or 0) - dt)
    player.idleTime = (player.idleTime or 0) + dt
    player.dropTimer = math.max(0, player.dropTimer - dt)
    player.knockbackTimer = math.max(0, (player.knockbackTimer or 0) - dt)
    player.recoilLockTimer = math.max(0, (player.recoilLockTimer or 0) - dt)
    player.recoveryTimer = math.max(0, (player.recoveryTimer or 0) - dt)

    updateMotionTrail(player, dt)

    -- 1.5s weapon swap animation
    if player.swapTimer > 0 then
        player.swapTimer = player.swapTimer - dt
        if player.swapTimer <= 0 then
            player.swapTimer = 0
            if player.pendingSlot then
                player.activeSlot = player.pendingSlot
                player.pendingSlot = nil
            end
        end
    end

    -- Unified Creature energy regeneration (scales with Battery multiplier 2^(bat / 10))
    player:tickEnergy(dt)
end

function PlayerMovement.updateCrouch(world, player, input)
    local wantsCrouch = input.down and player.onGround and (player.tether == nil)
    if wantsCrouch then
        player.crouching = true
        player.h = Constants.PLAYER_CROUCH_HEIGHT
    elseif player.crouching then
        if Physics.hasCeilingClearance(world, player.x, player.y, player.w, Constants.PLAYER_STANDING_HEIGHT) then
            player.crouching = false
            player.h = Constants.PLAYER_STANDING_HEIGHT
        end
    end
end

local function applyHorizontalMotor(player, moveX, dt)
    if (player.knockbackTimer or 0) > 0 then
        return
    end

    -- Uncapped Newtonian servo/muscle ratio computed by Creature:recalculateStats()
    local massRatio = player.motorMassRatio or ((player.baseMass * math.sqrt(player.strengthMult or 1.0)) / Physics.getMass(player))
    local isCrouching = player.crouching and player.onGround
    local crouchBraceMult = isCrouching and Constants.PLAYER_CROUCH_BRACING_MULT or 1.0
    local maxMoveSpeed = isCrouching and (player.speed * Constants.PLAYER_CROUCH_SPEED_RATIO) or player.speed

    if player.onGround then
        if (player.recoilLockTimer or 0) > 0 then
            Physics.applyGroundFriction(player, Constants.PLAYER_GROUND_FRICTION * massRatio * crouchBraceMult, dt)
        elseif moveX ~= 0 then
            local targetVx = moveX * maxMoveSpeed
            local accel = (math.abs(player.vx) > maxMoveSpeed)
                and (Constants.PLAYER_GROUND_FRICTION * massRatio * crouchBraceMult)
                or (Constants.PLAYER_GROUND_ACCEL * massRatio)
            Physics.accelerateTowardsX(player, targetVx, accel, dt)
        else
            Physics.applyGroundFriction(player, Constants.PLAYER_GROUND_FRICTION * massRatio * crouchBraceMult, dt)
        end
    else
        -- Mid-air: preserve slingshot/winch/recoil momentum above walk speed!
        if moveX ~= 0 then
            local pushingSameDir = (player.vx * moveX) > 0
            if pushingSameDir and math.abs(player.vx) >= player.speed then
                -- Conserve higher air momentum!
            else
                local baseAccel = pushingSameDir and Constants.PLAYER_AIR_ACCEL or Constants.PLAYER_AIR_BRAKE
                local targetVx = moveX * player.speed
                Physics.accelerateTowardsX(player, targetVx, baseAccel * massRatio, dt)
            end
        end
    end
end

function PlayerMovement.updateVelocity(ctx, gameState, player, dt, input, assets)
    local moveX = (input.right and 1 or 0) - (input.left and 1 or 0)
    applyHorizontalMotor(player, moveX, dt)

    if player.onGround then
        player.coyote = Constants.COYOTE_TIME_SECONDS
        player.jumpsUsed = 0
    else
        player.coyote = math.max(0, player.coyote - dt)
    end

    if input.down and input.jumpPressed then
        player.dropTimer = Constants.CATWALK_DROP_DURATION
    elseif input.jumpPressed and player.coyote > 0 then
        player.vy = -player.jumpVel
        player.coyote = 0
        player.jumpsUsed = 1
        Effects.spawnParticles(ctx, player.x, player.y, { 0.85, 0.82, 0.72 }, 5, 75)
        AssetLoader.playSound(assets, "jump")
    end
end

return PlayerMovement
