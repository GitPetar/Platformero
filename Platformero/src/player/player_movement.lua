-- =============================================================================
-- PLAYER MOVEMENT (REAL ACCELERATION, FRICTION, AIR MOMENTUM & DRAG)
-- Handles ground running with real acceleration/friction, momentum-preserving
-- air steering (so grapple slingshots soar!), jumping, double-jump, dash,
-- hover jets, and catwalk drop-through.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local PhysicsBody = require("src.world.physics_body")
local Effects = require("src.entities.effects")

local PlayerMovement = {}

function PlayerMovement.tickTimers(gameState, player, dt)
    player.invuln = math.max(0, player.invuln - dt)
    player.parryTimer = math.max(0, player.parryTimer - dt)
    player.attackCd = math.max(0, player.attackCd - dt)
    player.altCd = math.max(0, player.altCd - dt)
    player.dashCd = math.max(0, player.dashCd - dt)
    player.slashTimer = math.max(0, player.slashTimer - dt)
    player.meleeAnimTimer = math.max(0, (player.meleeAnimTimer or 0) - dt)
    player.idleTime = (player.idleTime or 0) + dt
    player.dropTimer = math.max(0, player.dropTimer - dt)
    player.knockbackTimer = math.max(0, (player.knockbackTimer or 0) - dt)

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

    -- Energy regeneration
    if player.energyDelay > 0 then
        player.energyDelay = player.energyDelay - dt
    else
        local regenPerSecond = 28 + gameState.stats.cap * 3.5
        player.energy = math.min(player.maxEnergy, player.energy + regenPerSecond * dt)
    end
end

local function applyHorizontalPhysics(player, moveX, dt)
    if (player.knockbackTimer or 0) > 0 then
        -- Let damage knockback carry the player briefly with air drag
        return
    end

    if player.onGround then
        if moveX ~= 0 then
            local targetVx = moveX * player.speed
            -- If moving faster than walk speed (e.g., landing from a slingshot), bleed smoothly
            local accel = (math.abs(player.vx) > player.speed and (player.vx * moveX > 0))
                and (Constants.PLAYER_GROUND_FRICTION * 0.55)
                or Constants.PLAYER_GROUND_ACCEL
            PhysicsBody.accelerateTowardsX(player, targetVx, accel, dt)
        else
            PhysicsBody.applyGroundFriction(player, Constants.PLAYER_GROUND_FRICTION, dt)
        end
    else
        -- Mid-air: preserve slingshot momentum! Only accelerate up to walk speed in input direction.
        if moveX ~= 0 then
            local pushingSameDir = (player.vx * moveX) > 0
            if pushingSameDir and math.abs(player.vx) >= player.speed then
                -- Already flying faster than walk speed from grapple/dash/knockback: conserve it!
            else
                local accel = pushingSameDir and Constants.PLAYER_AIR_ACCEL or Constants.PLAYER_AIR_BRAKE
                local targetVx = moveX * player.speed
                PhysicsBody.accelerateTowardsX(player, targetVx, accel, dt)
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
        player.vx = player.dashDir * Constants.PLAYER_DASH_SPEED
        player.vy = 0
    else
        applyHorizontalPhysics(player, moveX, dt)
        PhysicsBody.integrateForces(player, dt)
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
