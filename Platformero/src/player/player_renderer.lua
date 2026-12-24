-- =============================================================================
-- PLAYER RENDERER
-- Draws ground contact shadow, high-speed motion afterimages & velocity streaks,
-- character sprite, detailed metallic weapons with glowing elemental coils and
-- muzzle flash, swap timer bar, parry shield, and melee slash arcs.
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local PlayerStats = require("src.player.player_stats")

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

local function drawCharacterSprite(player, assets, screenX, screenY)
    if player.invuln > 0 and math.floor(player.invuln * 18) % 2 == 0 then
        love.graphics.setColor(1, 0.55, 0.55, 0.78)
    else
        love.graphics.setColor(1, 1, 1, 1)
    end

    local anims = assets.anims
    if anims and anims.playerIdle then
        local strip, frameIndex
        if (player.meleeAnimTimer or 0) > 0 and anims.playerAttack then
            strip = anims.playerAttack
            local progress = 1 - math.max(0, math.min(1, player.meleeAnimTimer / 0.34))
            frameIndex = math.min(strip.n, math.max(1, math.floor(progress * strip.n) + 1))
        elseif player.invuln > 0.35 and anims.playerHurt then
            strip, frameIndex = anims.playerHurt, 1
        elseif not player.onGround and player.vy < 0 and anims.playerJump then
            strip = anims.playerJump
            frameIndex = (math.floor((player.idleTime or 0) * 10) % strip.n) + 1
        elseif not player.onGround and anims.playerFall then
            strip = anims.playerFall
            frameIndex = (math.floor((player.idleTime or 0) * 8) % strip.n) + 1
        elseif math.abs(player.vx) > 15 and anims.playerRun then
            strip = anims.playerRun
            frameIndex = (math.floor(player.animTime * 1.35) % strip.n) + 1
        else
            strip = anims.playerIdle
            frameIndex = (math.floor((player.idleTime or 0) * 6) % strip.n) + 1
        end
        love.graphics.draw(strip.img, strip.quads[frameIndex], screenX, screenY, 0, player.facing * 1.42, 1.42, 62, 95)
    else
        local frameIndex = 0
        if not player.onGround then
            frameIndex = 3
        elseif math.abs(player.vx) > 15 then
            frameIndex = (math.floor(player.animTime) % 2) + 1
        end
        love.graphics.draw(assets.humanoid.player[frameIndex], screenX, screenY - 60, 0, player.facing, 1, 32, 0)
    end
end

local function drawWeaponOrSwapBar(player, gameState, screenX, screenY, aimAngle)
    local weapon = PlayerStats.activeWeapon(gameState, player)
    local shoulderX, shoulderY = screenX, screenY - 34

    if player.swapTimer > 0 then
        local progress = 1 - (player.swapTimer / Constants.WEAPON_SWAP_DURATION)
        love.graphics.setColor(0.95, 0.80, 0.25, 1)
        love.graphics.rectangle("fill", screenX - 28, screenY - 74, 56, 7)
        love.graphics.setColor(0.12, 0.14, 0.18, 1)
        love.graphics.rectangle("fill", screenX - 27, screenY - 73, 54, 5)
        love.graphics.setColor(1.0, 0.82, 0.22, 1)
        love.graphics.rectangle("fill", screenX - 27, screenY - 73, 54 * progress, 5)
        love.graphics.printf(string.format("SWAP %.1fs", player.swapTimer), screenX - 44, screenY - 90, 88, "center")
    elseif weapon then
        local elemCol = weapon.elemColor or { 0.85, 0.9, 1 }
        love.graphics.push()
        love.graphics.translate(shoulderX, shoulderY)
        love.graphics.rotate(aimAngle)
        if weapon.kind == "ranged" then
            local barrelLen = weapon.sub == "railgun" and 30 or (weapon.sub == "pistol" and 17 or 24)
            -- Dark metallic chassis
            love.graphics.setColor(0.16, 0.20, 0.26, 1)
            love.graphics.rectangle("fill", -1, -5, barrelLen + 2, 9, 2, 2)
            -- Upper steel receiver
            love.graphics.setColor(0.42, 0.48, 0.58, 1)
            love.graphics.rectangle("fill", 1, -4, barrelLen - 2, 4, 1, 1)
            -- Glowing elemental energy core strip
            love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 0.95)
            love.graphics.rectangle("fill", 6, -1.5, barrelLen - 9, 3, 1, 1)
            -- Grip
            love.graphics.setColor(0.24, 0.28, 0.34, 1)
            love.graphics.rectangle("fill", 0, 2, 7, 6, 1, 1)

            -- Crisp star muzzle flash on shot
            if (player.muzzleFlash or 0) > 0 then
                local flashScale = (player.muzzleFlash / 0.08)
                local tipX = barrelLen + 4
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 0.55 * flashScale)
                love.graphics.circle("fill", tipX, 0, 11 * flashScale)
                love.graphics.setColor(1, 0.98, 0.85, 0.95 * flashScale)
                love.graphics.polygon("fill",
                    tipX + 12 * flashScale, 0,
                    tipX + 2, -4 * flashScale,
                    tipX - 2, 0,
                    tipX + 2, 4 * flashScale
                )
            end
        else
            -- Layered energy blade with metallic hilt
            love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 0.35)
            love.graphics.rectangle("fill", 5, -4, 28, 8, 2, 2)
            love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 1)
            love.graphics.polygon("fill", 5, -2.5, 29, -1.5, 34, 0, 29, 1.5, 5, 2.5)
            love.graphics.setColor(1, 1, 1, 0.85)
            love.graphics.rectangle("fill", 6, -0.8, 22, 1.6)
            love.graphics.setColor(0.92, 0.80, 0.32, 1)
            love.graphics.rectangle("fill", 2, -5.5, 4, 11, 1, 1)
        end
        love.graphics.pop()
    end
end

function PlayerRenderer.draw(player, gameState, assets, screenX, screenY, aimAngle)
    drawMotionTrail(player, screenX, screenY)
    drawGroundShadow(player, screenX, screenY)
    drawCharacterSprite(player, assets, screenX, screenY)
    drawWeaponOrSwapBar(player, gameState, screenX, screenY, aimAngle)

    if player.parryTimer > 0 then
        love.graphics.setColor(0.30, 0.92, 1.0, 0.25)
        love.graphics.arc("fill", screenX, screenY - 30, 40, aimAngle - 1.0, aimAngle + 1.0)
        love.graphics.setLineWidth(3)
        love.graphics.setColor(0.45, 0.98, 1.0, 0.88)
        love.graphics.arc("line", screenX, screenY - 30, 40, aimAngle - 1.0, aimAngle + 1.0)
        love.graphics.setLineWidth(1)
    end

    if player.slashTimer > 0 then
        love.graphics.setColor(player.slashCol[1], player.slashCol[2], player.slashCol[3], player.slashTimer * 4.2)
        love.graphics.arc("fill", screenX, screenY - 30, player.slashReach, player.slashAngle - player.slashArc * 0.5, player.slashAngle + player.slashArc * 0.5)
    end
    love.graphics.setColor(1, 1, 1, 1)
end

return PlayerRenderer
