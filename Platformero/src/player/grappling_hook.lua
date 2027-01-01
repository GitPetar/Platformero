-- =============================================================================
-- PHYSICAL BALLISTIC GRAPPLING HOOK & CORNER-WRAPPING ROPE (v0.28.1)
-- Persistent weighted hook projectile simulated inside src/world/physics.lua:
--   3-Button Controls (*HOOK = MMB/[F], *UP = W, *DOWN = S; Space = Jump/Vault):
--   - On *HOOK press: shoots the weighted hook projectile with claw closed
--     (arcs under gravity, bounces/slides on solids, passes freely through
--     CATWALK/GRAPPLE_BG/TREE_TRUNK/PILLAR, drapes around convex corners).
--     Does NOT auto-reel at maxLength — cable goes taut and hangs/swings.
--   - On *HOOK release: opens claw to bite (bites on impact into solid walls,
--     ceilings, floors except BOUNCY_WALL, retract anchors, platforms, enemies;
--     immediate bite if already touching/overlapping). Does NOT auto-reel!
--   - Hold *UP: reels the hook in (winches if hooked; hauls free hook back
--     toward shoulder/pivot if unhooked, snagging anchors/ledges if claw open).
--   - Hold *DOWN: ONLY when hooked, extends rope up to maxLength.
--   - Press *HOOK again while active: detaches/stows keeping 100% velocity.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")

local GrapplingHook = {}

local function playerShoulderPosition(player)
    local offsetY = (player and player.crouching) and Constants.HUMANOID_CROUCH_SHOULDER_Y or Constants.HUMANOID_STANDING_SHOULDER_Y
    return player.x, player.y + offsetY
end

local function emitLatchFX(ctx, x, y, hookItem, assets)
    Effects.spawnParticles(ctx, x, y, (hookItem and hookItem.color) or { 0.4, 0.9, 1.0 }, 10, 140)
    if ctx and ctx.onShake then ctx.onShake(3.0, 0.08) end
    AssetLoader.playSound(assets, "grapple_latch")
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

function GrapplingHook.beginRetract(player, assets, giveJumpBoost)
    local grapple = player.grapple
    local tether = player.tether
    if not grapple then return end
    local wasLatched = (grapple.state == "latched")
    local wasTaut = (tether and tether.isTaut) or grapple.isTaut
    local wasOnGround = player.onGround
    if not tether or not tether.hookBody then
        GrapplingHook.release(player, giveJumpBoost, assets)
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
    grapple.state = "retracting"
    grapple.targetBody = nil
    grapple.isTaut = false

    if wasLatched and giveJumpBoost and (wasTaut or wasOnGround) then
        player.vy = math.min(player.vy, 0) - player.jumpVel * Constants.GRAPPLE_RELEASE_JUMP_FACTOR
        player.onGround = false
        player.jumpsUsed = 1
        AssetLoader.playSound(assets, "jump")
    end
end

function GrapplingHook.fireOrRelease(ctx, gameState, player, aimAngle, assets)
    local grapple = player.grapple
    local hookItem = gameState.equipped and gameState.equipped.grapple

    if grapple.state == "latched" or grapple.state == "shooting" or grapple.state == "retracting" then
        GrapplingHook.beginRetract(player, assets)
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

    local world = ctx and ctx.world
    local tether = Physics.createGrappleTether(player, hookItem, aimAngle, world, { slackMode = true, clawOpen = false })
    player.tether = tether
    grapple.state = "shooting"
    grapple.tipX = tether.hookBody.x
    grapple.tipY = tether.hookBody.y
    grapple.dirX = math.cos(aimAngle)
    grapple.dirY = math.sin(aimAngle)
    grapple.traveled = 0
    grapple.ropeLength = tether.length
    grapple.isTaut = false
    grapple.targetBody = nil
    grapple.cooldown = hookItem.cooldown or 0.55

    AssetLoader.playSound(assets, "grapple_fire")
    return true
end

-- Traces the weighted hook's real ballistic trajectory under world gravity & drag.
-- Returns (hitX, hitY, hasTarget, mode, arcPoints):
--   mode == "retract" : passes through a retract-anchor (CATWALK, GRAPPLE_BG, TREE_TRUNK, PILLAR)
--   mode == "ledge"   : lands descending onto the top surface of a solid tile / wall
--   mode == "bounce"  : strikes a vertical wall or underside of a ceiling (will bounce, not glue)
function GrapplingHook.findAimAnchor(world, player, hookItem, aimAngle)
    if not world or not hookItem then return nil, nil, false, nil, {} end
    local startX, startY = playerShoulderPosition(player)
    local launchSpeed = hookItem.launchSpeed or 950
    local vx = (player.vx or 0) * Constants.PROJECTILE_INHERIT_VELOCITY + math.cos(aimAngle) * launchSpeed
    local vy = (player.vy or 0) * Constants.PROJECTILE_INHERIT_VELOCITY + math.sin(aimAngle) * launchSpeed
    local itemMass = hookItem.mass or 4.0
    local hookMass = hookItem.hookMass or math.max(Constants.GRAPPLE_HOOK_MIN_MASS, itemMass * Constants.GRAPPLE_HOOK_MASS_RATIO)
    local dragMassScale = Constants.GRAPPLE_HOOK_BASE_MASS / math.max(0.1, hookMass)
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    local maxRange = hookItem.range or 300
    local tilePx = Constants.TILE_SIZE
    local simDt = 0.015

    local px, py = startX, startY
    local traveled = 0
    local arcPoints = { { x = px, y = py } }
    local retractX, retractY = nil, nil

    for _ = 1, 60 do
        local prevX, prevY = px, py
        vy = vy + worldGrav * simDt
        local spd = math.sqrt(vx * vx + vy * vy)
        local damp = 1 / (1 + Constants.GRAPPLE_HOOK_DRAG_COEFF * spd * dragMassScale * simDt)
        vx = vx * damp
        vy = vy * damp
        px = WorldGrid.wrapPixelX(px + vx * simDt, world)
        py = py + vy * simDt
        local segDx = WorldGrid.shortestHorizontalDistance(px, prevX, world)
        local segDy = py - prevY
        traveled = traveled + math.sqrt(segDx * segDx + segDy * segDy)
        arcPoints[#arcPoints + 1] = { x = px, y = py }

        local tx = math.floor(px / tilePx)
        local ty = math.floor(py / tilePx)
        local mode = WorldGrid.getGrappleMode(world, tx, ty)
        if mode == "retract" and not retractX then
            retractX, retractY = px, py
        elseif WorldGrid.isSolid(world, tx, ty) then
            local tid = WorldGrid.getTile(world, tx, ty)
            if retractX then
                return retractX, retractY, true, "retract", arcPoints
            end
            if tid == Tiles.ID.BOUNCY_WALL then
                return px, py, false, "bounce", arcPoints
            end
            local prevTy = math.floor(prevY / tilePx)
            if vy > 0 and prevTy < ty then
                return px, ty * tilePx - 2, true, "ledge", arcPoints
            end
            return px, py, true, "bite", arcPoints
        end

        if traveled >= maxRange then
            break
        end
    end

    if retractX then
        return retractX, retractY, true, "retract", arcPoints
    end
    return px, py, false, nil, arcPoints
end

local function findHitEnemy(ctx, player, tipX, tipY)
    if not ctx then return nil end
    if ctx.enemies then
        for _, enemy in ipairs(ctx.enemies) do
            if enemy.hp and enemy.hp > 0 and Factions.canGrappleTarget(player, enemy) then
                local dx = WorldGrid.shortestHorizontalDistance(tipX, enemy.x, ctx.world)
                local dy = tipY - (enemy.y - (enemy.h or 32) * 0.5)
                if math.abs(dx) <= (enemy.w or 24) * 0.65 and math.abs(dy) <= (enemy.h or 32) * 0.65 then
                    return enemy
                end
            end
        end
    end
    if ctx.players then
        for _, entry in ipairs(ctx.players) do
            local other = entry and (entry.player or entry) or nil
            if other and other ~= player and other.hp and other.hp > 0 and Factions.canGrappleTarget(player, other) then
                local dx = WorldGrid.shortestHorizontalDistance(tipX, other.x, ctx.world)
                local dy = tipY - (other.y - (other.h or 52) * 0.5)
                if math.abs(dx) <= (other.w or 24) * 0.65 and math.abs(dy) <= (other.h or 52) * 0.65 then
                    return other
                end
            end
        end
    end
    return nil
end

local function attachEnemyTether(ctx, player, hookItem, hitEnemy, assets)
    local tether = player.tether
    local hook = tether and tether.hookBody
    if not tether or not hook then return end
    -- Real momentum transfer from weighted iron hook into target enemy
    local hm = hook.mass or Constants.GRAPPLE_HOOK_MIN_MASS
    local em = Physics.getMass(hitEnemy)
    local invSum = 1 / (hm + em)
    local jx = (hook.vx - (hitEnemy.vx or 0)) * (hm * em) * invSum
    local jy = (hook.vy - (hitEnemy.vy or 0)) * (hm * em) * invSum
    Physics.applyImpulse(hitEnemy, jx, jy)

    tether.targetBody = hitEnemy
    tether.targetOffsetX = 0
    tether.targetOffsetY = -(hitEnemy.h or 32) * 0.5
    tether.slackMode = false
    tether.reelingHook = false
    hook.snagged = true
    hook.snagKind = "enemy"
    hook.x = hitEnemy.x
    hook.y = hitEnemy.y - (hitEnemy.h or 32) * 0.5
    hook.vx = hitEnemy.vx or 0
    hook.vy = hitEnemy.vy or 0

    local totalLen = Physics.computeRopeLength(player, tether, ctx and ctx.world)
    tether.length = math.max(tether.minLength, math.min(tether.maxLength, totalLen))
    tether.isTaut = true

    player.grapple.state = "latched"
    player.grapple.tipX = hook.x
    player.grapple.tipY = hook.y
    player.grapple.ropeLength = tether.length
    player.grapple.isTaut = true
    player.grapple.targetBody = hitEnemy
    player.jumpsUsed = 0
    emitLatchFX(ctx, hook.x, hook.y, hookItem, assets)
end

local function promoteToLatched(ctx, player, hookItem, assets)
    local tether = player.tether
    local hook = tether and tether.hookBody
    if not tether or not hook then return end
    local totalLen = Physics.computeRopeLength(player, tether, ctx and ctx.world)
    tether.length = math.max(tether.minLength, math.min(tether.maxLength, totalLen))
    tether.isTaut = true
    tether.slackMode = false
    tether.reelingHook = false
    player.grapple.state = "latched"
    player.grapple.tipX = hook.x
    player.grapple.tipY = hook.y
    player.grapple.ropeLength = tether.length
    player.grapple.isTaut = true
    player.grapple.targetBody = tether.targetBody
    player.jumpsUsed = 0
    emitLatchFX(ctx, hook.x, hook.y, hookItem, assets)
end

local function engageBite(ctx, player, hookItem, assets)
    local tether = player.tether
    local hook = tether and tether.hookBody
    local world = ctx and ctx.world
    if not tether or not hook then return end

    tether.clawOpen = true
    tether.slackMode = false
    tether.reelingHook = false
    local tx = math.floor(hook.x / Constants.TILE_SIZE)
    local ty = math.floor(hook.y / Constants.TILE_SIZE)
    local inRetractTile = world and (WorldGrid.getGrappleMode(world, tx, ty) == "retract")
    local wrappedBehindBiteable = (tether.pivots and #tether.pivots >= 1) and (not tether.pivots[1].bouncy) and (hook.onBiteableGround or hook.hitBiteableWall)
    local touchingSolid = Physics.isPointNearBiteableSolid(world, hook.x, hook.y, 6)

    if inRetractTile then
        hook.snagged = true
        hook.snagKind = "retract"
        hook.vx, hook.vy = 0, 0
        promoteToLatched(ctx, player, hookItem, assets)
    elseif touchingSolid or wrappedBehindBiteable or hook.onBiteableGround or hook.hitBiteableWall then
        hook.snagged = true
        hook.snagKind = wrappedBehindBiteable and "corner" or "bite"
        hook.vx, hook.vy = 0, 0
        promoteToLatched(ctx, player, hookItem, assets)
    else
        -- Keep ballistic momentum / taut hang with open claw; NEVER auto-reel!
        player.grapple.state = "shooting"
    end
end

local function updateUnhooked(ctx, player, hookItem, input, assets)
    local grapple = player.grapple
    local tether = player.tether
    if not tether or tether.stowed then
        GrapplingHook.reset(player)
        return false
    end
    local hook = tether.hookBody
    if not hook then
        grapple.state = "latched"
        return false
    end

    if hook.snagged then
        promoteToLatched(ctx, player, hookItem, assets)
        return false
    end

    if tether.forceRetract then
        tether.reelingHook = true
        tether.clawOpen = false
        grapple.state = "retracting"
        grapple.tipX = hook.x
        grapple.tipY = hook.y
        grapple.ropeLength = tether.length
        grapple.isTaut = false
        return false
    end

    local hitEnemy = findHitEnemy(ctx, player, hook.x, hook.y)
    if hitEnemy then
        attachEnemyTether(ctx, player, hookItem, hitEnemy, assets)
        return false
    end

    -- On *HOOK release -> open claw to BITE (never auto-reels; hauling requires holding *UP)
    if input and input.grappleDown == false and not tether.clawOpen then
        engageBite(ctx, player, hookItem, assets)
        if grapple.state == "latched" then
            return false
        end
    end

    -- Pure manual hauling: *UP reels the unhooked hook in; releasing *UP stops immediately.
    -- *DOWN does nothing while unhooked.
    tether.reelingHook = (input and input.up == true) or false
    grapple.state = tether.reelingHook and "retracting" or "shooting"
    grapple.tipX = hook.x
    grapple.tipY = hook.y
    grapple.ropeLength = tether.length
    grapple.isTaut = (not tether.reelingHook) and tether.isTaut
    return false
end

local function updateLatchedControls(world, player, hookItem, input, assets)
    local grapple = player.grapple
    local tether = player.tether
    if not tether or tether.stowed then
        GrapplingHook.release(player, false, assets)
        return false
    end

    -- Release if latched enemy died
    if tether.targetBody and tether.targetBody.hp ~= nil and tether.targetBody.hp <= 0 then
        GrapplingHook.beginRetract(player, assets, false)
        return false
    end

    if tether.targetBody then
        grapple.tipX, grapple.tipY = Physics.getTargetAttachPoint(tether, world)
    elseif tether.hookBody then
        grapple.tipX = tether.hookBody.x
        grapple.tipY = tether.hookBody.y
    else
        grapple.tipX = tether.anchorX
        grapple.tipY = tether.anchorY
    end

    -- Space is reserved strictly for jumping/vaulting (W/Up strictly reels in!)
    -- Hook visibly unhooks & retracts smoothly back to shoulder instead of vanishing.
    if input.jumpPressed then
        GrapplingHook.beginRetract(player, assets, true)
        return true
    end

    local totalDist = Physics.computeRopeLength(player, tether, world)
    if totalDist > hookItem.range * Constants.GRAPPLE_SNAP_RANGE_MULT then
        GrapplingHook.beginRetract(player, assets, false)
        return false
    end

    tether.reelingHook = false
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

    if grapple.state == "shooting" or grapple.state == "retracting" then
        updateUnhooked(ctx, player, hookItem, input, assets)
        if grapple.state == "latched" then
            return updateLatchedControls(ctx and ctx.world, player, hookItem, input, assets)
        end
        return false
    elseif grapple.state == "latched" then
        return updateLatchedControls(ctx and ctx.world, player, hookItem, input, assets)
    end

    return false
end

-- Shared renderer for ANY creature's corner-wrapped tether polyline + weighted claw head.
function GrapplingHook.drawTetherPolyline(tether, shoulderX, shoulderY, cameraX, cameraY, screenWidth, world, ropeColor)
    if not tether then return end
    ropeColor = ropeColor or { 0.85, 0.92, 1.0 }
    local centerWorldX = cameraX + screenWidth * 0.5
    local startSX = WorldGrid.shortestHorizontalDistance(shoulderX, centerWorldX, world) + screenWidth * 0.5
    local startSY = shoulderY - cameraY

    local hook = tether.hookBody
    local endX = hook and hook.x or tether.anchorX
    local endY = hook and hook.y or tether.anchorY
    if tether.targetBody then
        endX, endY = Physics.getTargetAttachPoint(tether, world)
    end

    -- Build screen-space polyline: shoulder -> pivots[#pivots] -> ... -> pivots[1] -> hook
    local nodes = { { x = shoulderX, y = shoulderY, sx = startSX, sy = startSY } }
    local pivots = tether.pivots
    if pivots and #pivots > 0 then
        for i = #pivots, 1, -1 do
            local p = pivots[i]
            nodes[#nodes + 1] = {
                x = p.x, y = p.y,
                sx = WorldGrid.shortestHorizontalDistance(p.x, centerWorldX, world) + screenWidth * 0.5,
                sy = p.y - cameraY,
            }
        end
    end
    nodes[#nodes + 1] = {
        x = endX, y = endY,
        sx = WorldGrid.shortestHorizontalDistance(endX, centerWorldX, world) + screenWidth * 0.5,
        sy = endY - cameraY,
    }

    local isTaut = tether.isTaut == true
    local points = {}
    for i = 1, #nodes - 1 do
        local a = nodes[i]
        local b = nodes[i + 1]
        local dx = b.sx - a.sx
        local dy = b.sy - a.sy
        local segLen = math.sqrt(dx * dx + dy * dy)
        local isSlackSeg = (not isTaut) and (i == 1)
        local sag = isSlackSeg and math.min(26, segLen * 0.14) or 0
        local subdivs = sag > 1.5 and 8 or 1
        local sStart = (i == 1) and 0 or 1
        for s = sStart, subdivs do
            local t = s / subdivs
            points[#points + 1] = a.sx + dx * t
            points[#points + 1] = a.sy + dy * t + 4 * sag * t * (1 - t)
        end
    end

    if #points >= 4 then
        love.graphics.setLineWidth(4)
        love.graphics.setColor(0.08, 0.12, 0.18, 0.85)
        love.graphics.line(points)
        love.graphics.setLineWidth(2)
        love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], isTaut and 1.0 or 0.82)
        love.graphics.line(points)
        love.graphics.setLineWidth(1)
    end

    -- Draw small metallic bend nodes where rope wraps around solid wall corners
    if pivots and #pivots > 0 then
        for i = 1, #pivots do
            local p = pivots[i]
            local psx = WorldGrid.shortestHorizontalDistance(p.x, centerWorldX, world) + screenWidth * 0.5
            local psy = p.y - cameraY
            love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], 0.9)
            love.graphics.circle("fill", psx, psy, 3)
        end
    end

    -- Draw weighted 3-prong claw head oriented along flight velocity or final rope segment
    local tipNode = nodes[#nodes]
    local prevNode = nodes[#nodes - 1]
    local tipAngle
    if hook and not hook.snagged and ((hook.vx or 0) ^ 2 + (hook.vy or 0) ^ 2) > 400 then
        tipAngle = math.atan2(hook.vy, hook.vx)
    else
        tipAngle = math.atan2(tipNode.sy - prevNode.sy, tipNode.sx - prevNode.sx)
    end
    if isTaut then
        love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], 0.30)
        love.graphics.circle("fill", tipNode.sx, tipNode.sy, 10)
    end
    love.graphics.push()
    love.graphics.translate(tipNode.sx, tipNode.sy)
    love.graphics.rotate(tipAngle)
    love.graphics.setColor(ropeColor[1], ropeColor[2], ropeColor[3], 1)
    love.graphics.polygon("fill", 8, 0, -4, -6, -2, 0, -4, 6)
    love.graphics.setColor(1, 1, 1, 0.95)
    love.graphics.circle("fill", 2, 0, 2.5)
    love.graphics.pop()
    love.graphics.setColor(1, 1, 1, 1)
end

function GrapplingHook.drawAimIndicator(world, player, gameState, cameraX, cameraY, screenWidth, aimAngle, time)
    local grapple = player.grapple
    local hookItem = gameState.equipped and gameState.equipped.grapple
    if not hookItem or not grapple or grapple.state ~= "idle" then
        return
    end

    local shoulderX, shoulderY = playerShoulderPosition(player)
    local centerWorldX = cameraX + screenWidth * 0.5
    local startSX = WorldGrid.shortestHorizontalDistance(shoulderX, centerWorldX, world) + screenWidth * 0.5
    local startSY = shoulderY - cameraY
    local range = hookItem.range or 300

    local anchorX, anchorY, hasAnchor, anchorMode, arcPoints = GrapplingHook.findAimAnchor(world, player, hookItem, aimAngle)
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

    local rCol, gCol, bCol
    if anchorMode == "retract" then
        rCol, gCol, bCol = 1.0, 0.82, 0.28
    elseif anchorMode == "ledge" or anchorMode == "bite" then
        rCol, gCol, bCol = 0.32, 0.96, 0.82
    elseif anchorMode == "bounce" then
        rCol, gCol, bCol = 0.96, 0.56, 0.28
    else
        rCol, gCol, bCol = 0.45, 0.85, 1.0
    end

    -- Draw ballistic arc preview
    if arcPoints and #arcPoints >= 2 and isReady then
        local pts = {}
        for i = 1, #arcPoints do
            local p = arcPoints[i]
            pts[#pts + 1] = WorldGrid.shortestHorizontalDistance(p.x, centerWorldX, world) + screenWidth * 0.5
            pts[#pts + 1] = p.y - cameraY
        end
        love.graphics.setColor(rCol, gCol, bCol, hasAnchor and 0.36 or 0.20)
        love.graphics.line(pts)
    end

    if isReady and (hasAnchor or anchorMode == "bounce") and anchorX and anchorY then
        local hitSX = WorldGrid.shortestHorizontalDistance(anchorX, centerWorldX, world) + screenWidth * 0.5
        local hitSY = anchorY - cameraY
        local pulse = 1 + 0.15 * math.sin((time or 0) * 8)
        if hasAnchor then
            local r = 8 * pulse
            love.graphics.setColor(rCol, gCol, bCol, 0.28)
            love.graphics.circle("fill", hitSX, hitSY, r + 3)
            love.graphics.setLineWidth(2)
            love.graphics.setColor(rCol, gCol, bCol, 0.95)
            love.graphics.polygon("line", hitSX, hitSY - r, hitSX + r, hitSY, hitSX, hitSY + r, hitSX - r, hitSY)
            love.graphics.circle("fill", hitSX, hitSY, 2.5)
            love.graphics.setLineWidth(1)
        else
            love.graphics.setColor(rCol, gCol, bCol, 0.72)
            love.graphics.circle("line", hitSX, hitSY, 5 * pulse)
        end
    end
    love.graphics.setColor(1, 1, 1, 1)
end

function GrapplingHook.draw(player, gameState, cameraX, cameraY, screenWidth, world)
    local grapple = player.grapple
    if not grapple or grapple.state == "idle" or not player.tether then return end
    local hookItem = gameState.equipped and gameState.equipped.grapple
    local ropeColor = (hookItem and hookItem.color) or { 0.85, 0.92, 1.0 }
    local shoulderX, shoulderY = playerShoulderPosition(player)
    GrapplingHook.drawTetherPolyline(player.tether, shoulderX, shoulderY, cameraX, cameraY, screenWidth, world, ropeColor)
end

return GrapplingHook
