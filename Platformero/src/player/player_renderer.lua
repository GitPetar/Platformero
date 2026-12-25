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

local function drawMotionTrail(player, screenX, screenY)
    if not player.trail or #player.trail == 0 then return end
    for _, ghost in ipairs(player.trail) do
        local alpha = (ghost.life / ghost.maxLife) * 0.34
        local dx = WorldGrid.shortestHorizontalDistance(ghost.x, player.x)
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

function PlayerRenderer.draw(player, gameState, assets, screenX, screenY, aimAngle)
    drawMotionTrail(player, screenX, screenY)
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
    if (player.meleeAnimTimer or 0) > 0 then
        meleeFrac = 1 - math.max(0, math.min(1, player.meleeAnimTimer / 0.32))
    end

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

    local flashing = player.invuln > 0 and (math.floor(player.invuln * 18) % 2 == 0)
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

    local sOffY = player.crouching and Constants.PLAYER_CROUCH_SHOULDER_Y or Constants.PLAYER_STANDING_SHOULDER_Y
    if player.parryTimer > 0 then
        love.graphics.setColor(0.30, 0.92, 1.0, 0.25)
        love.graphics.arc("fill", screenX, screenY + sOffY + 4, 40, aimAngle - 1.0, aimAngle + 1.0)
        love.graphics.setLineWidth(3)
        love.graphics.setColor(0.45, 0.98, 1.0, 0.88)
        love.graphics.arc("line", screenX, screenY + sOffY + 4, 40, aimAngle - 1.0, aimAngle + 1.0)
        love.graphics.setLineWidth(1)
    end

    if player.slashTimer > 0 then
        love.graphics.setColor(player.slashCol[1], player.slashCol[2], player.slashCol[3], player.slashTimer * 4.2)
        love.graphics.arc("fill", screenX, screenY + sOffY + 4, player.slashReach, player.slashAngle - player.slashArc * 0.5, player.slashAngle + player.slashArc * 0.5)
    end
    love.graphics.setColor(1, 1, 1, 1)
end

return PlayerRenderer
