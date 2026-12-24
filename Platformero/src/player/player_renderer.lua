-- Renders the player character sprite, articulated weapon arm, swap timer bar, parry shield, and melee slash.
local Constants = require("src.config.constants")
local PlayerStats = require("src.player.player_stats")

local PlayerRenderer = {}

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
        love.graphics.push()
        love.graphics.translate(shoulderX, shoulderY)
        love.graphics.rotate(aimAngle)
        love.graphics.setColor(weapon.elemColor or { 0.85, 0.9, 1 })
        if weapon.kind == "ranged" then
            local barrelLen = weapon.sub == "railgun" and 28 or (weapon.sub == "pistol" and 16 or 22)
            love.graphics.rectangle("fill", 2, -4, barrelLen, 7)
            love.graphics.setColor(0.25, 0.28, 0.34, 1)
            love.graphics.rectangle("fill", 0, -2, 8, 6)
        else
            love.graphics.rectangle("fill", 4, -2, 26, 4)
            love.graphics.setColor(0.9, 0.85, 0.4, 1)
            love.graphics.rectangle("fill", 2, -5, 4, 10)
        end
        love.graphics.pop()
    end
end

function PlayerRenderer.draw(player, gameState, assets, screenX, screenY, aimAngle)
    drawCharacterSprite(player, assets, screenX, screenY)
    drawWeaponOrSwapBar(player, gameState, screenX, screenY, aimAngle)

    if player.parryTimer > 0 then
        love.graphics.setColor(0.30, 0.92, 1.0, 0.65)
        love.graphics.arc("line", screenX, screenY - 30, 38, aimAngle - 1.0, aimAngle + 1.0)
    end

    if player.slashTimer > 0 then
        love.graphics.setColor(player.slashCol[1], player.slashCol[2], player.slashCol[3], player.slashTimer * 4.2)
        love.graphics.arc("fill", screenX, screenY - 30, player.slashReach, player.slashAngle - player.slashArc * 0.5, player.slashAngle + player.slashArc * 0.5)
    end
end

return PlayerRenderer
