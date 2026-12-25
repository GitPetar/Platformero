-- =============================================================================
-- PLAYER MOVEMENT (MOTOR, INERTIA, JUMP, DASH & HOVER)
-- Translates player input into horizontal acceleration, ground friction, jump,
-- dash, and hover impulses. All force integration, drag, tether solving, and
-- tile collisions happen in ONE unified pass inside Physics.step().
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
    if speed > 260 or player.dashTimer > 0 then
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
    player.parryTimer = math.max(0, player.parryTimer - dt)
    player.attackCd = math.max(0, player.attackCd - dt)
    player.altCd = math.max(0, player.altCd - dt)
    player.dashCd = math.max(0, player.dashCd - dt)
    player.muzzleFlash = math.max(0, (player.muzzleFlash or 0) - dt)
    player.slashTimer = math.max(0, player.slashTimer - dt)
    player.meleeAnimTimer = math.max(0, (player.meleeAnimTimer or 0) - dt)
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

    -- Suit energy regeneration (scales with Battery multiplier 2^(bat / 10))
    if player.energyDelay > 0 then
        player.energyDelay = player.energyDelay - dt
    else
        local regenPerSecond = player.energyRegen or (Constants.PLAYER_BASE_ENERGY_REGEN * (player.batteryMult or 1.0))
        player.energy = math.min(player.maxEnergy, player.energy + regenPerSecond * dt)
    end
end

function PlayerMovement.updateCrouch(world, player, input)
    local wantsCrouch = input.down and player.onGround and (player.dashTimer or 0) <= 0 and (player.tether == nil)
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

    -- Uncapped Newtonian servo/muscle ratio: Strength scales ground bracing & acceleration.
    local strMult = player.strengthMult or 1.0
    local massRatio = (Constants.PLAYER_MASS * math.sqrt(strMult)) / Physics.getMass(player)
    local isCrouching = player.crouching and player.onGround
    local crouchBraceMult = isCrouching and Constants.PLAYER_CROUCH_BRACING_MULT or 1.0
    local maxMoveSpeed = isCrouching and (player.speed * Constants.PLAYER_CROUCH_SPEED_RATIO) or player.speed

    if player.onGround then
        -- During brief recoil slide window, let Coulomb ground bracing friction arrest the kick
        -- instead of letting the walk motor snap vx back and erase light-weapon recoil!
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

    local canDash = player.techId == "dash" or player.techId == "magboots"
    if input.dash and player.dashCd <= 0 and canDash then
        player.dashTimer = Constants.PLAYER_DASH_DURATION
        player.dashDir = moveX ~= 0 and moveX or player.facing
        player.dashCd = Constants.PLAYER_DASH_COOLDOWN
        player.invuln = math.max(player.invuln, 0.22)
        Effects.spawnParticles(ctx, player.x, player.y - 28, { 0.35, 0.90, 1.0 }, 10, 160)
        AssetLoader.playSound(assets, "jump")
    end

    if player.dashTimer > 0 then
        player.dashTimer = player.dashTimer - dt
        player.vx = player.dashDir * (player.dashSpeed or Constants.PLAYER_DASH_SPEED)
        player.vy = 0
    else
        applyHorizontalMotor(player, moveX, dt)
    end

    if player.onGround then
        player.coyote = Constants.COYOTE_TIME_SECONDS
        player.jumpsUsed = 0
    else
        player.coyote = math.max(0, player.coyote - dt)
    end

    if input.down and input.jumpPressed then
        player.dropTimer = Constants.CATWALK_DROP_DURATION
    elseif input.jumpPressed then
        if player.coyote > 0 then
            player.vy = -player.jumpVel
            player.coyote = 0
            player.jumpsUsed = 1
            Effects.spawnParticles(ctx, player.x, player.y, { 0.85, 0.82, 0.72 }, 5, 75)
            AssetLoader.playSound(assets, "jump")
        elseif player.techId == "doublejump" and player.jumpsUsed < 2 then
            player.vy = -player.jumpVel * 0.92
            player.jumpsUsed = 2
            Effects.spawnParticles(ctx, player.x, player.y, { 0.8, 0.95, 1.0 }, 8, 90)
            AssetLoader.playSound(assets, "jump")
        end
    end

    if player.techId == "hover" and input.jumpHeld and player.vy > 40 and player.energy > 5 then
        player.vy = math.max(40, player.vy - 950 * dt)
        player.energy = player.energy - 18 * dt
        player.energyDelay = 0.25
    end
end

return PlayerMovement
