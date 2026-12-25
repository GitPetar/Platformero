-- =============================================================================
-- PENDULUM GRAPPLING HOOK (UNIFIED PHYSICS TETHER CONTROLLER)
-- Manages hook firing, raycast aim indicator, latching, and release.
-- All pendulum swing, winch reeling, and momentum conservation are simulated
-- by the unified Physics engine (src/world/physics.lua) via player.tether —
-- zero position teleportation, so canceling mid-pull preserves 100% momentum!
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")

local GrapplingHook = {}

local SHOULDER_OFFSET_Y = -34

local function playerShoulderPosition(player)
    local offsetY = (player and player.crouching) and Constants.PLAYER_CROUCH_SHOULDER_Y or Constants.PLAYER_STANDING_SHOULDER_Y
    return player.x, player.y + offsetY
end

function GrapplingHook.reset(player)
    if not player then return end
    player.tether = nil
    if not player.grapple then return end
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
    player.tether = nil -- Velocity is untouched: 100% of winch & swing momentum carries through!

    -- Slingshot release on Jump: keep ALL horizontal & upward momentum, plus a jump kick.
    if wasLatched and giveJumpBoost then
        -- Mass-scaled jump-off derived strictly from player.jumpVel (zero flat magic impulse).
        player.vy = math.min(player.vy, -player.jumpVel * Constants.GRAPPLE_RELEASE_JUMP_FACTOR)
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
    player.tether = nil

    AssetLoader.playSound(assets, "grapple_fire")
    return true
end

-- Raycasts along aimAngle up to hookItem.range to find a valid solid/catwalk latch point.
function GrapplingHook.findAimAnchor(world, player, hookItem, aimAngle)
    if not world or not hookItem then return nil, nil, false end
    local startX, startY = playerShoulderPosition(player)
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    local step = 10
    local maxRange = hookItem.range or 300

    for dist = 16, maxRange, step do
        local px = WorldGrid.wrapPixelX(startX + dirX * dist)
        local py = startY + dirY * dist
        local tx = math.floor(px / Constants.TILE_SIZE)
        local ty = math.floor(py / Constants.TILE_SIZE)
        if WorldGrid.isSolid(world, tx, ty) or WorldGrid.isPlatform(world, tx, ty) then
            return px, py, true
        end
    end
    return WorldGrid.wrapPixelX(startX + dirX * maxRange), startY + dirY * maxRange, false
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
            local ropeLen = math.max(Constants.GRAPPLE_MIN_ROPE_LENGTH, math.min(hookItem.range, latchDist))

            grapple.state = "latched"
            grapple.ropeLength = ropeLen
            grapple.isTaut = true
            player.onGround = false
            player.jumpsUsed = 0

            -- Attach unified physics tether constraint (solved inside Physics.step)
            player.tether = {
                anchorX = grapple.tipX,
                anchorY = grapple.tipY,
                offsetY = player.crouching and Constants.PLAYER_CROUCH_SHOULDER_Y or Constants.PLAYER_STANDING_SHOULDER_Y,
                length = ropeLen,
                minLength = Constants.GRAPPLE_MIN_ROPE_LENGTH,
                maxLength = hookItem.range,
                reelSpeed = 0,
                pullForce = hookItem.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE,
                tangentialForce = 0,
                damping = Constants.GRAPPLE_SWING_DAMPING,
                isTaut = true,
            }

            Effects.spawnParticles(ctx, grapple.tipX, grapple.tipY, hookItem.color or { 0.4, 0.9, 1.0 }, 10, 140)
            if ctx.onShake then ctx.onShake(3.0, 0.08) end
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

local function updateLatchedControls(player, hookItem, input, assets)
    local grapple = player.grapple
    local tether = player.tether
    if not tether then
        GrapplingHook.release(player, false, assets)
        return false
    end

    -- 1. Pressing Jump (not Up!) slingshot-releases the rope with full swing velocity!
    if input.jumpPressed and not input.up then
        GrapplingHook.release(player, true, assets)
        return true
    end

    -- 2. Safety snap if player somehow gets far beyond max cable range
    local shoulderX, shoulderY = playerShoulderPosition(player)
    local dx = WorldGrid.shortestHorizontalDistance(shoulderX, tether.anchorX)
    local dy = shoulderY - tether.anchorY
    if math.sqrt(dx * dx + dy * dy) > hookItem.range * 1.65 then
        GrapplingHook.release(player, false, assets)
        return false
    end

    -- 3. Feed winch & swing pump controls into the unified Physics tether constraint
    tether.pullForce = hookItem.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE
    if input.up then
        tether.reelSpeed = hookItem.pullSpeed
    elseif input.down then
        tether.reelSpeed = -hookItem.pullSpeed * Constants.GRAPPLE_REEL_OUT_RATIO
    else
        tether.reelSpeed = 0
    end

    local steerX = (input.right and 1 or 0) - (input.left and 1 or 0)
    tether.tangentialForce = steerX * Constants.GRAPPLE_SWING_FORCE

    -- Mirror live solver state back onto player.grapple for HUD & rope renderer
    grapple.ropeLength = tether.length
    grapple.isTaut = tether.isTaut
    return true
end

function GrapplingHook.update(ctx, gameState, player, dt, input, assets)
    local grapple = player.grapple
    if not grapple then return false end

    grapple.cooldown = math.max(0, grapple.cooldown - dt)

    local hookItem = gameState.equipped and gameState.equipped.grapple
    if not hookItem then
        if grapple.state ~= "idle" or player.tether then GrapplingHook.reset(player) end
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
        return updateLatchedControls(player, hookItem, input, assets)
    end

    return false
end

-- Draws the subtle grapple range ring and live anchor lock-on reticle when ready.
function GrapplingHook.drawAimIndicator(world, player, gameState, cameraX, cameraY, screenWidth, aimAngle, time)
    local grapple = player.grapple
    local hookItem = gameState.equipped and gameState.equipped.grapple
    if not hookItem or not grapple or grapple.state ~= "idle" then
        return
    end

    local shoulderX, shoulderY = playerShoulderPosition(player)
    local centerWorldX = cameraX + screenWidth * 0.5
    local startSX = WorldGrid.shortestHorizontalDistance(shoulderX, centerWorldX) + screenWidth * 0.5
    local startSY = shoulderY - cameraY
    local range = hookItem.range or 300

    local anchorX, anchorY, hasAnchor = GrapplingHook.findAimAnchor(world, player, hookItem, aimAngle)
    local isReady = (grapple.cooldown or 0) <= 0

    -- Subtle dashed range ring around player shoulder
    local segments = 36
    local ringAlpha = hasAnchor and 0.22 or 0.10
    love.graphics.setColor(0.40, 0.90, 1.0, isReady and ringAlpha or 0.06)
    for i = 0, segments - 1, 2 do
        local a1 = (i / segments) * math.pi * 2
        local a2 = ((i + 1) / segments) * math.pi * 2
        love.graphics.line(
            startSX + math.cos(a1) * range, startSY + math.sin(a1) * range,
            startSX + math.cos(a2) * range, startSY + math.sin(a2) * range
        )
    end

    if hasAnchor and isReady then
        local dx = WorldGrid.shortestHorizontalDistance(anchorX, shoulderX)
        local dy = anchorY - shoulderY
        local hitSX = startSX + dx
        local hitSY = startSY + dy
        local pulse = 1 + 0.15 * math.sin((time or 0) * 8)

        love.graphics.setColor(0.32, 0.96, 0.82, 0.24)
        love.graphics.line(startSX, startSY, hitSX, hitSY)

        local r = 8 * pulse
        love.graphics.setColor(0.25, 1.0, 0.78, 0.28)
        love.graphics.circle("fill", hitSX, hitSY, r + 3)
        love.graphics.setLineWidth(2)
        love.graphics.setColor(0.35, 1.0, 0.85, 0.95)
        love.graphics.polygon("line", hitSX, hitSY - r, hitSX + r, hitSY, hitSX, hitSY + r, hitSX - r, hitSY)
        love.graphics.circle("fill", hitSX, hitSY, 2.5)
        love.graphics.setLineWidth(1)
    end
    love.graphics.setColor(1, 1, 1, 1)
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
    local isTaut = (player.tether and player.tether.isTaut) or grapple.isTaut
    local ropeLen = (player.tether and player.tether.length) or grapple.ropeLength or currentDist
    local slack = (grapple.state == "latched" and not isTaut) and math.max(0, ropeLen - currentDist) or 0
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
    love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], isTaut and 1.0 or 0.82)
    love.graphics.line(points)
    love.graphics.setLineWidth(1)

    if isTaut then
        love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], 0.30)
        love.graphics.circle("fill", tipScreenX, tipScreenY, 10)
    end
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
