-- =============================================================================
-- PLAYER RENDERER (v0.16.0 — Uncoupled Procedural Bone & Weapon Rig)
-- Draws ground contact shadow, motion afterimage trail, articulated 2-bone IK
-- humanoid skeleton (walk, jump, fall, crouch, aim, windup, recoil, cleave),
-- articulated weapon bones, swap timer bar, parry shield, and melee slash arcs.
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local PlayerStats = require("src.player.player_stats")
local SkeletonRig = require("src.assets.skeleton_rig")
local SkeletonRenderer = require("src.entities.skeleton_renderer")

local PlayerRenderer = {}

local function drawMotionTrail(player, screenX, screenY, world)
    if not player.trail or #player.trail == 0 then return end
    for _, ghost in ipairs(player.trail) do
        local alpha = (ghost.life / ghost.maxLife) * 0.34
        local dx = WorldGrid.shortestHorizontalDistance(ghost.x, player.x, world)
        local dy = ghost.y - player.y
        local gx = screenX + dx
        local gy = screenY + dy
        if ghost.isKnockback then
            love.graphics.setColor(1.0, 0.35, 0.32, alpha)
        else
            love.graphics.setColor(0.32, 0.90, 1.0, alpha)
        end
        love.graphics.ellipse("fill", gx, gy - 26, 12, 22)
    end
end

local function drawGroundShadow(player, screenX, screenY)
    if player.onGround then
        love.graphics.setColor(0, 0, 0, 0.32)
        love.graphics.ellipse("fill", screenX, screenY + 1, 16, 4.5)
    end
end

function PlayerRenderer.draw(player, gameState, assets, screenX, screenY, aimAngle, world)
    drawMotionTrail(player, screenX, screenY, world)
    drawGroundShadow(player, screenX, screenY)

    local weapon = (player.swapTimer <= 0) and PlayerStats.activeWeapon(gameState, player) or nil
    local armor = gameState.equipped and gameState.equipped.armor

    local windupFrac = 0
    if (player.windupTimer or 0) > 0 and (player.windupTotal or 0) > 0 then
        windupFrac = 1 - math.max(0, math.min(1, player.windupTimer / player.windupTotal))
    end
    local recoveryFrac = 0
    if (player.recoveryTimer or 0) > 0 and (player.recoveryTotal or 0) > 0 then
        recoveryFrac = math.max(0, math.min(1, player.recoveryTimer / player.recoveryTotal))
    end
    local meleeFrac = 0

    local pose = SkeletonRig.solveHumanoid({
        x = screenX,
        y = screenY,
        scale = 1.0,
        facing = player.facing,
        vx = player.vx,
        vy = player.vy,
        onGround = player.onGround,
        crouching = player.crouching,
        aimAngle = aimAngle,
        animTime = player.animTime,
        idleTime = player.idleTime,
        windupFrac = windupFrac,
        recoveryFrac = recoveryFrac,
        meleeFrac = meleeFrac,
        hasWeapon = weapon ~= nil,
        weapon = weapon,
    })

    local flashing = (player.hitFlash or 0) > 0
    if player.gliding then
        love.graphics.setColor(0.28, 0.88, 1.0, 0.85)
        love.graphics.polygon("fill", screenX - 30, screenY - 58, screenX, screenY - 72, screenX + 30, screenY - 58, screenX, screenY - 62)
        love.graphics.setColor(0.85, 0.98, 1.0, 0.95)
        love.graphics.line(screenX - 18, screenY - 60, screenX - 4, screenY - 38)
        love.graphics.line(screenX + 18, screenY - 60, screenX + 4, screenY - 38)
    elseif player.jetpacking then
        love.graphics.setColor(1.0, 0.60, 0.18, 0.88)
        love.graphics.polygon("fill", screenX - player.facing * 8 - 5, screenY - 14, screenX - player.facing * 8 + 5, screenY - 14, screenX - player.facing * 8, screenY + 8)
    end
    SkeletonRenderer.drawHumanoid(pose, "player", {
        alpha = flashing and 0.72 or 1.0,
        tint = flashing and { 1.0, 0.48, 0.48 } or nil,
        armorWeightRoll = armor and armor.weightRoll or 1.0,
        weapon = weapon,
        windupFrac = windupFrac,
        muzzleFlash = player.muzzleFlash or 0,
    })

    if player.swapTimer > 0 then
        local progress = 1 - (player.swapTimer / Constants.WEAPON_SWAP_DURATION)
        love.graphics.setColor(0.95, 0.80, 0.25, 1)
        love.graphics.rectangle("fill", screenX - 28, screenY - 74, 56, 7)
        love.graphics.setColor(0.12, 0.14, 0.18, 1)
        love.graphics.rectangle("fill", screenX - 27, screenY - 73, 54, 5)
        love.graphics.setColor(1.0, 0.82, 0.22, 1)
        love.graphics.rectangle("fill", screenX - 27, screenY - 73, 54 * progress, 5)
        love.graphics.printf(string.format("SWAP %.1fs", player.swapTimer), screenX - 44, screenY - 90, 88, "center")
    end


    love.graphics.setColor(1, 1, 1, 1)
end

return PlayerRenderer
