-- =============================================================================
-- PROJECTILES (SWEPT RAY/SEGMENT ANTI-TUNNELING + BALLISTIC & ENERGY DRAG)
-- Regular bullets: affected by gravity + PROJECTILE_AIR_DRAG.
-- Energy/Laser bullets: zero gravity + higher ENERGY_BULLET_AIR_DRAG + linear
-- atmospheric dissipation. Both despawn ONLY on hit (wall/creature) or when
-- their speed drops to negligible PROJECTILE_MIN_SPEED (50 px/s).
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local PlayerCombat = require("src.player.player_combat")
local EnemyAI = require("src.entities.enemy_ai")

local Projectiles = {}

local SWEEP_STEP_PX = 10
local MAX_SWEEP_STEPS = 512

local function hitSolidWall(ctx, proj)
    Effects.spawnParticles(ctx, proj.x, proj.y, proj.color or { 1, 1, 1 }, 4, 90)
end

local function checkHitEnemies(ctx, gameState, player, proj, assets)
    for _, enemy in ipairs(ctx.enemies) do
        if enemy.hp > 0 and not (proj.hitIds and proj.hitIds[enemy]) then
            local dx = WorldGrid.shortestHorizontalDistance(proj.x, enemy.x)
            local dy = proj.y - (enemy.y - enemy.h * 0.5)
            if math.abs(dx) < enemy.w * 0.5 + proj.r and math.abs(dy) < enemy.h * 0.5 + proj.r then
                if proj.pierce then
                    proj.hitIds = proj.hitIds or {}
                    proj.hitIds[enemy] = true
                end
                local relVx = (proj.vx or 0) - (enemy.vx or 0)
                local relVy = (proj.vy or 0) - (enemy.vy or 0)
                local impactSpeed = math.sqrt(relVx * relVx + relVy * relVy)
                local impactDmg = proj.dmg
                if proj.kineticSpeedDamage and (proj.projMass or 0) > 0 then
                    impactDmg = Physics.projectileEnergyFromSpeed(impactSpeed, proj.projMass) * (proj.critMult or 1.0)
                end
                local knockX = relVx
                local knockY = relVy
                if knockX == 0 and knockY == 0 then
                    knockX = proj.vx or 0
                    knockY = proj.vy or 0
                end
                if knockX == 0 and knockY == 0 then knockX = 1 end
                EnemyAI.damageEnemy(ctx, gameState, player, enemy, impactDmg, knockX, knockY, proj.elem, assets, proj.pen, proj.projMass, proj.isCrit)
                if not proj.pierce then
                    return true
                end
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

    local relVx = (proj.vx or 0) - (player.vx or 0)
    local relVy = (proj.vy or 0) - (player.vy or 0)
    local impactSpeed = math.sqrt(relVx * relVx + relVy * relVy)
    local impactDmg = proj.dmg
    if proj.kineticSpeedDamage and (proj.projMass or 0) > 0 then
        impactDmg = Physics.projectileEnergyFromSpeed(impactSpeed, proj.projMass) * (proj.critMult or 1.0)
    end
    local knockX = relVx
    local knockY = relVy
    if knockX == 0 and knockY == 0 then
        knockX = proj.vx or 0
        knockY = proj.vy or 0
    end
    if knockX == 0 and knockY == 0 then knockX = 1 end
    PlayerCombat.damagePlayer(ctx, gameState, player, impactDmg, assets, knockX, knockY, proj.pen, proj.projMass or Constants.ENEMY_PROJ_MASS)
    return true
end

function Projectiles.updateAll(ctx, gameState, player, dt, assets)
    for index = #ctx.projectiles, 1, -1 do
        local proj = ctx.projectiles[index]
        proj.life = (proj.life or Constants.PROJECTILE_MAX_LIFE) - dt

        local isDead = false

        -- Gravity + pure Newtonian quadratic air drag (zero linear drag)
        proj.vy = proj.vy + (proj.grav or 0) * dt
        local speed = math.sqrt(proj.vx * proj.vx + proj.vy * proj.vy)
        local quadDrag = proj.drag ~= nil and proj.drag or Constants.BALLISTIC_DRAG_COEFF
        local damping = 1 / (1 + (quadDrag * speed) * dt)
        proj.vx = proj.vx * damping
        proj.vy = proj.vy * damping

        local newSpeed = math.sqrt(proj.vx * proj.vx + proj.vy * proj.vy)
        local minSpeed = proj.minSpeed ~= nil and proj.minSpeed or Constants.PROJECTILE_MIN_SPEED

        if proj.life <= 0 or newSpeed ~= newSpeed or newSpeed == math.huge or newSpeed <= minSpeed then
            isDead = true
        else
            -- Continuous swept ray/segment stepping so uncapped fast rounds never tunnel
            local dispX = proj.vx * dt
            local dispY = proj.vy * dt
            local dist = math.sqrt(dispX * dispX + dispY * dispY)
            local steps = math.min(MAX_SWEEP_STEPS, math.max(1, math.ceil(dist / SWEEP_STEP_PX)))
            local subDx = dispX / steps
            local subDy = dispY / steps

            for _ = 1, steps do
                proj.x = WorldGrid.wrapPixelX(proj.x + subDx)
                proj.y = proj.y + subDy

                if proj.fromPlayer then
                    if checkHitEnemies(ctx, gameState, player, proj, assets) then
                        isDead = true
                        break
                    end
                else
                    if checkHitPlayer(ctx, gameState, player, proj, assets) then
                        isDead = true
                        break
                    end
                end

                local tileX = math.floor(proj.x / Constants.TILE_SIZE)
                local tileY = math.floor(proj.y / Constants.TILE_SIZE)
                if WorldGrid.isSolid(ctx.world, tileX, tileY) then
                    hitSolidWall(ctx, proj)
                    isDead = true
                    break
                end
            end
        end

        if isDead then
            table.remove(ctx.projectiles, index)
        end
    end
end

return Projectiles
