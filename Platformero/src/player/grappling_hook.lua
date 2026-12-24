-- =============================================================================
-- PENDULUM GRAPPLING HOOK
-- Real 2D rope/pendulum physics:
--   - Fires toward the mouse cursor (F or Middle Mouse), latching onto solid
--     tiles and catwalks across wrapping planet seams.
--   - Locks a real ropeLength and applies full gravity + aerodynamic drag.
--   - Projects out radial stretch and removes outward radial velocity so 100%
--     of tangential swing momentum is conserved!
--   - [A/D] pumps the swing tangentially; [W] reels winch in; [S] lets cable out.
--   - [Space] slingshot-releases, preserving swing momentum + upward launch!
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local PhysicsBody = require("src.world.physics_body")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")

local GrapplingHook = {}

local function playerShoulderPosition(player)
    return player.x, player.y - 34
end

function GrapplingHook.reset(player)
    if not player or not player.grapple then return end
    player.grapple.state = "idle"
    player.grapple.traveled = 0
    player.grapple.ropeLength = 0
    player.grapple.isTaut = false
end

function GrapplingHook.isLatched(player)
    return player.grapple ~= nil and player.grapple.state == "latched"
end

function GrapplingHook.release(player, giveJumpBoost, assets)
    local grapple = player.grapple
    if not grapple then return end

    local wasLatched = grapple.state == "latched"
    grapple.state = "idle"
    grapple.traveled = 0
    grapple.isTaut = false

    -- Slingshot release: keep ALL horizontal & upward swing momentum, plus a jump kick!
    if wasLatched and giveJumpBoost then
        player.vy = math.min(player.vy - 90, -player.jumpVel * Constants.GRAPPLE_RELEASE_JUMP_FACTOR)
        player.jumpsUsed = 1
        AssetLoader.playSound(assets, "jump")
    end
end

function GrapplingHook.fireOrRelease(ctx, gameState, player, aimAngle, assets)
    local grapple = player.grapple
    local hookItem = gameState.equipped and gameState.equipped.grapple

    if grapple.state == "latched" or grapple.state == "shooting" then
        GrapplingHook.release(player, false, assets)
        return true
    end

    if not hookItem then
        if ctx and ctx.onToast then
            ctx.onToast("No Grappling Hook equipped! Equip one in Cargo [Tab].")
        end
        return false
    end

    if grapple.cooldown > 0 then
        return false
    end

    local startX, startY = playerShoulderPosition(player)
    grapple.state = "shooting"
    grapple.tipX = startX
    grapple.tipY = startY
    grapple.dirX = math.cos(aimAngle)
    grapple.dirY = math.sin(aimAngle)
    grapple.traveled = 0
    grapple.isTaut = false
    grapple.cooldown = hookItem.cooldown or 0.55

    AssetLoader.playSound(assets, "grapple_fire")
    return true
end

local function updateShooting(ctx, player, hookItem, dt, assets)
    local grapple = player.grapple
    local world = ctx.world
    local subSteps = Constants.GRAPPLE_SUBSTEPS
    local stepDistance = (hookItem.launchSpeed * dt) / subSteps

    for _ = 1, subSteps do
        grapple.tipX = WorldGrid.wrapPixelX(grapple.tipX + grapple.dirX * stepDistance)
        grapple.tipY = grapple.tipY + grapple.dirY * stepDistance
        grapple.traveled = grapple.traveled + stepDistance

        local tileX = math.floor(grapple.tipX / Constants.TILE_SIZE)
        local tileY = math.floor(grapple.tipY / Constants.TILE_SIZE)

        if WorldGrid.isSolid(world, tileX, tileY) or WorldGrid.isPlatform(world, tileX, tileY) then
            local shoulderX, shoulderY = playerShoulderPosition(player)
            local dx = WorldGrid.shortestHorizontalDistance(grapple.tipX, shoulderX)
            local dy = grapple.tipY - shoulderY
            local latchDist = math.sqrt(dx * dx + dy * dy)

            grapple.state = "latched"
            grapple.ropeLength = math.max(Constants.GRAPPLE_MIN_ROPE_LENGTH, math.min(hookItem.range, latchDist))
            grapple.isTaut = true
            player.onGround = false
            player.jumpsUsed = 0

            Effects.spawnParticles(ctx, grapple.tipX, grapple.tipY, hookItem.color or { 0.4, 0.9, 1.0 }, 8, 120)
            AssetLoader.playSound(assets, "grapple_latch")
            return
        end

        if grapple.traveled >= hookItem.range then
            grapple.state = "retracting"
            return
        end
    end
end

local function updateRetracting(player, dt)
    local grapple = player.grapple
    local shoulderX, shoulderY = playerShoulderPosition(player)
    local deltaX = WorldGrid.shortestHorizontalDistance(shoulderX, grapple.tipX)
    local deltaY = shoulderY - grapple.tipY
    local distance = math.sqrt(deltaX * deltaX + deltaY * deltaY)
    local step = Constants.GRAPPLE_RETRACT_SPEED * dt

    if distance <= step or distance < 12 then
        grapple.state = "idle"
        return
    end

    grapple.tipX = WorldGrid.wrapPixelX(grapple.tipX + (deltaX / distance) * step)
    grapple.tipY = grapple.tipY + (deltaY / distance) * step
end

local function updatePendulumPhysics(ctx, player, hookItem, dt, input, assets)
    local grapple = player.grapple

    -- 1. Pressing Space (not W!) slingshot-releases the rope with full swing velocity!
    if input.jumpPressed and not input.up then
        GrapplingHook.release(player, true, assets)
        return true
    end

    -- 2. Apply real gravity & air drag first
    PhysicsBody.integrateForces(player, dt)

    local shoulderX, shoulderY = playerShoulderPosition(player)
    -- Vector from anchor -> player shoulder (outward radial direction)
    local outX = WorldGrid.shortestHorizontalDistance(shoulderX, grapple.tipX)
    local outY = shoulderY - grapple.tipY
    local distance = math.sqrt(outX * outX + outY * outY)

    -- Break rope if player got teleported / knocked way past max range
    if distance > hookItem.range * 1.6 then
        GrapplingHook.release(player, false, assets)
        return false
    end

    -- 3. Winch reeling: [W/Up] reels rope in, [S/Down] lets cable out
    if input.up then
        grapple.ropeLength = math.max(Constants.GRAPPLE_MIN_ROPE_LENGTH, grapple.ropeLength - hookItem.pullSpeed * dt)
    elseif input.down then
        grapple.ropeLength = math.min(hookItem.range, grapple.ropeLength + hookItem.pullSpeed * Constants.GRAPPLE_REEL_OUT_RATIO * dt)
    end

    if distance < 0.001 then
        return true
    end

    local nx = outX / distance -- Radial outward unit vector
    local ny = outY / distance

    -- 4. Swing pumping: [A/D] applies a tangential force perpendicular to the rope
    local steerX = (input.right and 1 or 0) - (input.left and 1 or 0)
    if steerX ~= 0 then
        -- Tangent vector pointing roughly right when hanging below anchor: (ny, -nx)
        local tx, ty = ny, -nx
        if tx < 0 then tx, ty = -tx, -ty end
        local pumpForce = steerX * Constants.GRAPPLE_SWING_FORCE
        PhysicsBody.applyForce(player, tx * pumpForce, ty * pumpForce, dt)
    end

    -- 5. Winch pull impulse when actively reeling in and rope is taut
    if input.up and distance > grapple.ropeLength then
        local reelPull = hookItem.pullSpeed * 0.85
        local currentInward = -(player.vx * nx + player.vy * ny)
        if currentInward < reelPull then
            local boost = (reelPull - currentInward) * math.min(1, dt * 14)
            player.vx = player.vx - nx * boost
            player.vy = player.vy - ny * boost
        end
    end

    -- 6. Rigid-taut pendulum constraint: if distance >= ropeLength, kill outward radial speed
    --    and gently pull position onto the rope arc (conserving 100% of tangential swing!).
    if distance >= grapple.ropeLength then
        grapple.isTaut = true

        local radialSpeed = player.vx * nx + player.vy * ny
        if radialSpeed > 0 then
            player.vx = player.vx - nx * radialSpeed
            player.vy = player.vy - ny * radialSpeed
        end

        -- Position projection onto the rope circle (skip if target tile is solid)
        local stretch = distance - grapple.ropeLength
        if stretch > 0.5 then
            local targetX = WorldGrid.wrapPixelX(grapple.tipX + nx * grapple.ropeLength)
            local targetY = (grapple.tipY + ny * grapple.ropeLength) + 34
            local checkTileX = math.floor(targetX / Constants.TILE_SIZE)
            local checkTileY = math.floor((targetY - 26) / Constants.TILE_SIZE)
            if not WorldGrid.isSolid(ctx.world, checkTileX, checkTileY) then
                player.x = targetX
                player.y = targetY
            end
        end

        -- Gentle rope damping so swings feel smooth and controllable
        local damp = 1 / (1 + Constants.GRAPPLE_SWING_DAMPING * dt)
        player.vx = player.vx * damp
        player.vy = player.vy * damp
    else
        grapple.isTaut = false
    end

    return true
end

-- Single per-frame entry point for grappling hook input & physics.
-- Returns true when the pendulum owns player movement this frame.
function GrapplingHook.update(ctx, gameState, player, dt, input, assets)
    local grapple = player.grapple
    if not grapple then return false end

    grapple.cooldown = math.max(0, grapple.cooldown - dt)

    local hookItem = gameState.equipped and gameState.equipped.grapple
    if not hookItem then
        if grapple.state ~= "idle" then GrapplingHook.reset(player) end
        return false
    end

    if input.grapplePressed then
        GrapplingHook.fireOrRelease(ctx, gameState, player, input.aimAngle, assets)
    end

    if grapple.state == "shooting" then
        updateShooting(ctx, player, hookItem, dt, assets)
        return false
    elseif grapple.state == "retracting" then
        updateRetracting(player, dt)
        return false
    elseif grapple.state == "latched" then
        return updatePendulumPhysics(ctx, player, hookItem, dt, input, assets)
    end

    return false
end

function GrapplingHook.draw(player, gameState, cameraX, cameraY, screenWidth)
    local grapple = player.grapple
    if not grapple or grapple.state == "idle" then return end

    local hookItem = gameState.equipped and gameState.equipped.grapple
    local ropeColor = (hookItem and hookItem.color) or { 0.85, 0.92, 1.0 }

    local shoulderX, shoulderY = playerShoulderPosition(player)
    local centerWorldX = cameraX + screenWidth * 0.5
    local startScreenX = WorldGrid.shortestHorizontalDistance(shoulderX, centerWorldX) + screenWidth * 0.5
    local startScreenY = shoulderY - cameraY

    local deltaX = WorldGrid.shortestHorizontalDistance(grapple.tipX, shoulderX)
    local deltaY = grapple.tipY - shoulderY
    local tipScreenX = startScreenX + deltaX
    local tipScreenY = startScreenY + deltaY
    local ropeAngle = math.atan2(deltaY, deltaX)
    local currentDist = math.sqrt(deltaX * deltaX + deltaY * deltaY)

    -- Compute slight catenary sag when the rope is slack
    local slack = (grapple.state == "latched" and not grapple.isTaut)
        and math.max(0, (grapple.ropeLength or currentDist) - currentDist) or 0
    local sag = math.min(28, slack * 0.45)

    local points = {}
    local segments = sag > 1 and 8 or 1
    for i = 0, segments do
        local t = i / segments
        local px = startScreenX + deltaX * t
        local py = startScreenY + deltaY * t + 4 * sag * t * (1 - t)
        points[#points + 1] = px
        points[#points + 1] = py
    end

    love.graphics.setLineWidth(4)
    love.graphics.setColor(0.08, 0.12, 0.18, 0.85)
    love.graphics.line(points)

    love.graphics.setLineWidth(2)
    love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], grapple.isTaut and 1.0 or 0.82)
    love.graphics.line(points)
    love.graphics.setLineWidth(1)

    -- Hook claw tip
    love.graphics.push()
    love.graphics.translate(tipScreenX, tipScreenY)
    love.graphics.rotate(ropeAngle)
    love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], 1)
    love.graphics.polygon("fill", 8, 0, -4, -6, -2, 0, -4, 6)
    love.graphics.setColor(1, 1, 1, 0.95)
    love.graphics.circle("fill", 2, 0, 2.5)
    love.graphics.pop()
    love.graphics.setColor(1, 1, 1, 1)
end

return GrapplingHook
