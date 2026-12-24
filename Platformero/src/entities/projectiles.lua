-- =============================================================================
-- PROJECTILES
-- Moves all active bullets, bouncy grenades (via unified Physics.stepPoint),
-- and enemy bolts, handling wall bounces/impacts, enemy hits, knockback & parry.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local PlayerCombat = require("src.player.player_combat")
local EnemyAI = require("src.entities.enemy_ai")

local Projectiles = {}

local function hitSolidWall(ctx, gameState, player, proj, assets)
    if proj.blast and proj.blast > 0 then
        PlayerCombat.explode(ctx, gameState, player, proj.x, proj.y, proj.blast, proj.dmg, proj.elem, proj.color, assets, EnemyAI.damageEnemy)
    else
        Effects.spawnParticles(ctx, proj.x, proj.y, proj.color or { 1, 1, 1 }, 4, 90)
    end
end

local function checkHitEnemies(ctx, gameState, player, proj, assets)
    for _, enemy in ipairs(ctx.enemies) do
        if enemy.hp > 0 then
            local dx = WorldGrid.shortestHorizontalDistance(proj.x, enemy.x)
            local dy = proj.y - (enemy.y - enemy.h * 0.5)
            if math.abs(dx) < enemy.w * 0.5 + proj.r and math.abs(dy) < enemy.h * 0.5 + proj.r then
                if proj.blast and proj.blast > 0 then
                    PlayerCombat.explode(ctx, gameState, player, proj.x, proj.y, proj.blast, proj.dmg, proj.elem, proj.color, assets, EnemyAI.damageEnemy)
                    return true
                end
                local knockX = proj.vx > 0 and 110 or -110
                EnemyAI.damageEnemy(ctx, gameState, player, enemy, proj.dmg, knockX, -45, proj.elem, assets)
                return not proj.pierce
            end
        end
    end
    return false
end

local function checkHitPlayer(ctx, gameState, player, proj, assets)
    local dx = WorldGrid.shortestHorizontalDistance(proj.x, player.x)
    local dy = proj.y - (player.y - player.h * 0.5)
    if math.abs(dx) >= player.w * 0.5 + proj.r or math.abs(dy) >= player.h * 0.5 + proj.r then
        return false
    end

    if player.parryTimer > 0 then
        -- Reflect the projectile back at enemies with double damage!
        proj.fromPlayer = true
        proj.vx = -proj.vx * 1.4
        proj.vy = -proj.vy * 1.4
        proj.dmg = proj.dmg * 2
        proj.color = { 0.35, 0.95, 1.0 }
        Effects.spawnText(ctx, player.x, player.y - 68, "REFLECT!", { 0.35, 0.95, 1.0 })
        AssetLoader.playSound(assets, "alt")
        return false
    end

    local knockDirX = proj.vx >= 0 and 1 or -1
    PlayerCombat.damagePlayer(ctx, gameState, player, proj.dmg, assets, knockDirX, 13500)
    return true
end

function Projectiles.updateAll(ctx, gameState, player, dt, assets)
    for index = #ctx.projectiles, 1, -1 do
        local proj = ctx.projectiles[index]
        proj.life = proj.life - dt

        local isDead = false

        if proj.bouncy then
            Physics.stepPoint(ctx.world, proj, dt, { collidePlatforms = true, floorFriction = 0.82 })
            if proj.life <= 0 then
                if proj.blast and proj.blast > 0 then
                    PlayerCombat.explode(ctx, gameState, player, proj.x, proj.y, proj.blast, proj.dmg, proj.elem, proj.color, assets, EnemyAI.damageEnemy)
                end
                isDead = true
            end
        else
            proj.vy = proj.vy + (proj.grav or 0) * dt
            proj.x = WorldGrid.wrapPixelX(proj.x + proj.vx * dt)
            proj.y = proj.y + proj.vy * dt

            if proj.life <= 0 then
                isDead = true
            else
                local tileX = math.floor(proj.x / Constants.TILE_SIZE)
                local tileY = math.floor(proj.y / Constants.TILE_SIZE)
                if WorldGrid.isSolid(ctx.world, tileX, tileY) then
                    hitSolidWall(ctx, gameState, player, proj, assets)
                    isDead = true
                end
            end
        end

        if not isDead then
            if proj.fromPlayer then
                isDead = checkHitEnemies(ctx, gameState, player, proj, assets)
            else
                isDead = checkHitPlayer(ctx, gameState, player, proj, assets)
            end
        end

        if isDead then
            table.remove(ctx.projectiles, index)
        end
    end
end

return Projectiles
