-- =============================================================================
-- PENDULUM GRAPPLING HOOK (v0.23.0 — IMPACT SOLID / RETRACT PLATFORM+BG / ENEMY)
-- Hold Grapple [F] / Middle Mouse to extend; release to retract.
--   - Solid walls latch ON IMPACT during extension.
--   - Platforms (CATWALK) & Grapple-Anchor BG / Tree Trunks latch ON RETRACTION.
--   - Living enemies can be grappled into a two-body Newtonian tether!
-- All rope tension, winch reeling, and momentum conservation are simulated
-- inside src/world/physics.lua (zero position teleportation).
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local WorldGrid = require("src.world.world_grid")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")

local GrapplingHook = {}

local function playerShoulderPosition(player)
    local offsetY = (player and player.crouching) and Constants.HUMANOID_CROUCH_SHOULDER_Y or Constants.HUMANOID_STANDING_SHOULDER_Y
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
    player.grapple.targetBody = nil
end

function GrapplingHook.isLatched(player)
    return player.grapple ~= nil and player.grapple.state == "latched"
end

function GrapplingHook.release(player, giveJumpBoost, assets)
    local grapple = player.grapple
    if not grapple then return end

    local wasLatched = grapple.state == "latched"
    local wasTaut = (player.tether and player.tether.isTaut) or grapple.isTaut
    grapple.state = "idle"
    grapple.traveled = 0
    grapple.isTaut = false
    grapple.targetBody = nil
    player.tether = nil -- Velocity is untouched: 100% of winch & swing momentum carries through!

    if wasLatched and giveJumpBoost and (wasTaut or player.onGround) then
        player.vy = math.min(player.vy, 0) - player.jumpVel * Constants.GRAPPLE_RELEASE_JUMP_FACTOR
        player.onGround = false
        player.jumpsUsed = 1
        AssetLoader.playSound(assets, "jump")
    end
end

local function attachTether(ctx, player, hookItem, anchorX, anchorY, assets, targetBody)
    local grapple = player.grapple
    local shoulderX, shoulderY = playerShoulderPosition(player)
    local dx = WorldGrid.shortestHorizontalDistance(anchorX, shoulderX)
    local dy = anchorY - shoulderY
    local latchDist = math.sqrt(dx * dx + dy * dy)
    local ropeLen = math.max(Constants.GRAPPLE_MIN_ROPE_LENGTH, math.min(hookItem.range, latchDist))

    grapple.state = "latched"
    grapple.tipX = anchorX
    grapple.tipY = anchorY
    grapple.ropeLength = ropeLen
    grapple.isTaut = true
    grapple.targetBody = targetBody
    player.jumpsUsed = 0

    player.tether = {
        anchorX = anchorX,
        anchorY = anchorY,
        targetBody = targetBody,
        offsetY = player.crouching and Constants.HUMANOID_CROUCH_SHOULDER_Y or Constants.HUMANOID_STANDING_SHOULDER_Y,
        length = ropeLen,
        minLength = Constants.GRAPPLE_MIN_ROPE_LENGTH,
        maxLength = hookItem.range,
        reelSpeed = 0,
        pullForce = hookItem.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE,
        tangentialForce = 0,
        damping = Constants.GRAPPLE_SWING_DAMPING,
        isTaut = true,
    }

    Effects.spawnParticles(ctx, anchorX, anchorY, hookItem.color or { 0.4, 0.9, 1.0 }, 10, 140)
    if ctx and ctx.onShake then ctx.onShake(3.0, 0.08) end
    AssetLoader.playSound(assets, "grapple_latch")
end

function GrapplingHook.fireOrRelease(ctx, gameState, player, aimAngle, assets)
    local grapple = player.grapple
    local hookItem = gameState.equipped and gameState.equipped.grapple

    if grapple.state == "latched" or grapple.state == "shooting" or grapple.state == "retracting" then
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
    grapple.targetBody = nil
    grapple.cooldown = hookItem.cooldown or 0.55
    player.tether = nil

    AssetLoader.playSound(assets, "grapple_fire")
    return true
end

-- Raycasts along aimAngle up to hookItem.range to find a valid impact or retract latch point.
function GrapplingHook.findAimAnchor(world, player, hookItem, aimAngle)
    if not world or not hookItem then return nil, nil, false, nil end
    local startX, startY = playerShoulderPosition(player)
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    local step = 10
    local maxRange = hookItem.range or 300
    local retractX, retractY = nil, nil

    for dist = 16, maxRange, step do
        local px = WorldGrid.wrapPixelX(startX + dirX * dist)
        local py = startY + dirY * dist
        local tx = math.floor(px / Constants.TILE_SIZE)
        local ty = math.floor(py / Constants.TILE_SIZE)
        local mode = WorldGrid.getGrappleMode(world, tx, ty)
        if mode == "impact" then
            return px, py, true, "impact"
        elseif mode == "retract" and not retractX then
            retractX, retractY = px, py
        end
    end
    if retractX then
        return retractX, retractY, true, "retract"
    end
    return WorldGrid.wrapPixelX(startX + dirX * maxRange), startY + dirY * maxRange, false, nil
end

local function findHitEnemy(ctx, player, tipX, tipY)
    if not ctx or not ctx.enemies then return nil end
    for _, enemy in ipairs(ctx.enemies) do
        if enemy.hp and enemy.hp > 0 and Factions.canCollide(player, enemy) then
            local dx = WorldGrid.shortestHorizontalDistance(tipX, enemy.x)
            local dy = tipY - (enemy.y - (enemy.h or 32) * 0.5)
            if math.abs(dx) <= (enemy.w or 24) * 0.65 and math.abs(dy) <= (enemy.h or 32) * 0.65 then
                return enemy
            end
        end
    end
    return nil
end

local function updateShooting(ctx, player, hookItem, dt, input, assets)
    local grapple = player.grapple
    local world = ctx.world

    -- Release grapple button while extending -> immediately start retraction!
    if input and input.grappleDown == false then
        grapple.state = "retracting"
        return
    end

    local subSteps = Constants.GRAPPLE_SUBSTEPS
    local stepDistance = (hookItem.launchSpeed * dt) / subSteps

    for _ = 1, subSteps do
        grapple.tipX = WorldGrid.wrapPixelX(grapple.tipX + grapple.dirX * stepDistance)
        grapple.tipY = grapple.tipY + grapple.dirY * stepDistance
        grapple.traveled = grapple.traveled + stepDistance

        -- Check enemy latch (two-body tether)
        local hitEnemy = findHitEnemy(ctx, player, grapple.tipX, grapple.tipY)
        if hitEnemy then
            attachTether(ctx, player, hookItem, hitEnemy.x, hitEnemy.y - (hitEnemy.h or 32) * 0.5, assets, hitEnemy)
            return
        end

        -- Solid walls latch ON IMPACT during extension; platforms & grapple-BG pass through until retraction
        local tileX = math.floor(grapple.tipX / Constants.TILE_SIZE)
        local tileY = math.floor(grapple.tipY / Constants.TILE_SIZE)
        if WorldGrid.getGrappleMode(world, tileX, tileY) == "impact" then
            attachTether(ctx, player, hookItem, grapple.tipX, grapple.tipY, assets, nil)
            return
        end

        if grapple.traveled >= hookItem.range then
            grapple.state = "retracting"
            return
        end
    end
end

local function updateRetracting(ctx, player, hookItem, dt, assets)
    local grapple = player.grapple
    local world = ctx.world
    local shoulderX, shoulderY = playerShoulderPosition(player)
    local deltaX = WorldGrid.shortestHorizontalDistance(shoulderX, grapple.tipX)
    local deltaY = shoulderY - grapple.tipY
    local distance = math.sqrt(deltaX * deltaX + deltaY * deltaY)
    local totalStep = Constants.GRAPPLE_RETRACT_SPEED * dt

    if distance <= totalStep or distance < 12 then
        grapple.state = "idle"
        return
    end

    local subSteps = math.max(1, math.ceil(totalStep / Constants.GRAPPLE_RETRACT_SUBSTEP_PX))
    local step = totalStep / subSteps
    local dirX = deltaX / distance
    local dirY = deltaY / distance

    for _ = 1, subSteps do
        grapple.tipX = WorldGrid.wrapPixelX(grapple.tipX + dirX * step)
        grapple.tipY = grapple.tipY + dirY * step

        -- On retraction: snag platforms (CATWALK), Grapple-Anchor BG, Pillars, Giant Tree Trunks!
        local tileX = math.floor(grapple.tipX / Constants.TILE_SIZE)
        local tileY = math.floor(grapple.tipY / Constants.TILE_SIZE)
        local mode = WorldGrid.getGrappleMode(world, tileX, tileY)
        if mode == "retract" then
            attachTether(ctx, player, hookItem, grapple.tipX, grapple.tipY, assets, nil)
            return
        end

        -- Also snag enemies on the way back
        local hitEnemy = findHitEnemy(ctx, player, grapple.tipX, grapple.tipY)
        if hitEnemy then
            attachTether(ctx, player, hookItem, hitEnemy.x, hitEnemy.y - (hitEnemy.h or 32) * 0.5, assets, hitEnemy)
            return
        end
    end
end

local function updateLatchedControls(player, hookItem, input, assets)
    local grapple = player.grapple
    local tether = player.tether
    if not tether then
        GrapplingHook.release(player, false, assets)
        return false
    end

    -- Release if latched enemy died
    if tether.targetBody and (tether.targetBody.hp or 0) <= 0 then
        GrapplingHook.release(player, false, assets)
        return false
    end

    if tether.targetBody then
        grapple.tipX = tether.targetBody.x
        grapple.tipY = tether.targetBody.y - (tether.targetBody.h or 32) * 0.5
    end

    if input.jumpPressed and not input.up then
        GrapplingHook.release(player, true, assets)
        return true
    end

    local shoulderX, shoulderY = playerShoulderPosition(player)
    local dx = WorldGrid.shortestHorizontalDistance(shoulderX, tether.anchorX)
    local dy = shoulderY - tether.anchorY
    if math.sqrt(dx * dx + dy * dy) > hookItem.range * Constants.GRAPPLE_SNAP_RANGE_MULT then
        GrapplingHook.release(player, false, assets)
        return false
    end

    tether.pullForce = hookItem.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE
    if input.up then
        tether.reelSpeed = hookItem.pullSpeed
    elseif input.down then
        tether.reelSpeed = -hookItem.pullSpeed * Constants.GRAPPLE_REEL_OUT_RATIO
    else
        tether.reelSpeed = 0
    end

    local steerX = (input.right and 1 or 0) - (input.left and 1 or 0)
    local canSwingPump = (not player.onGround) and (tether.isTaut == true)
    tether.tangentialForce = canSwingPump and (steerX * (hookItem.swingForce or Constants.GRAPPLE_SWING_FORCE)) or 0

    grapple.ropeLength = tether.length
    grapple.isTaut = tether.isTaut
    -- Yield horizontal control back to normal ground/air PlayerMovement whenever grounded or slack!
    return canSwingPump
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
        updateShooting(ctx, player, hookItem, dt, input, assets)
        return false
    elseif grapple.state == "retracting" then
        updateRetracting(ctx, player, hookItem, dt, assets)
        return false
    elseif grapple.state == "latched" then
        return updateLatchedControls(player, hookItem, input, assets)
    end

    return false
end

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

    local anchorX, anchorY, hasAnchor, anchorMode = GrapplingHook.findAimAnchor(world, player, hookItem, aimAngle)
    local isReady = (grapple.cooldown or 0) <= 0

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
        local isRetract = anchorMode == "retract"
        local rCol, gCol, bCol = isRetract and 1.0 or 0.32, isRetract and 0.82 or 0.96, isRetract and 0.28 or 0.82

        love.graphics.setColor(rCol, gCol, bCol, 0.24)
        love.graphics.line(startSX, startSY, hitSX, hitSY)

        local r = 8 * pulse
        love.graphics.setColor(rCol, gCol, bCol, 0.28)
        love.graphics.circle("fill", hitSX, hitSY, r + 3)
        love.graphics.setLineWidth(2)
        love.graphics.setColor(rCol, gCol, bCol, 0.95)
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
