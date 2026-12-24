-- =============================================================================
-- PLAYER COMBAT
-- Primary weapon attacks, Newton's Third Law weapon recoil impulses, alt
-- abilities (including bouncy grenades), radial blast shockwaves, camera shake,
-- pure percentage damage mitigation (no flat soak), and heavy mass-scaled knockback.
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local PlayerStats = require("src.player.player_stats")
local PlayerDeath = require("src.player.player_death")

local PlayerCombat = {}

-- Recoil impulse (mass * px/s) applied to the shooter per ranged weapon type.
local WEAPON_RECOIL_IMPULSE = {
    pistol   = 2200,
    rifle    = 2600,
    scatter  = 12500,
    railgun  = 15500,
    launcher = 17500,
}

-- Pure percentage damage mitigation (hyperbolic ratio, zero flat soak).
function PlayerCombat.calculateDamageTaken(rawDamage, effectiveDefense)
    local share = PlayerStats.damageShare(effectiveDefense)
    return math.max(1, math.floor(rawDamage * share + 0.5))
end

function PlayerCombat.explode(ctx, gameState, player, x, y, radius, damage, element, color, assets, damageEnemyFn)
    Effects.spawnParticles(ctx, x, y, color or { 1, 0.5, 0.15 }, 22, radius * 2.4)
    Effects.spawnSpriteFx(ctx, "fxExplode", x, y, 0.40, math.max(1.5, radius / 42))
    if ctx.onShake then ctx.onShake(math.min(9, radius * 0.06), 0.20) end
    AssetLoader.playSound(assets, "explosion")

    for _, enemy in ipairs(ctx.enemies) do
        if enemy.hp > 0 then
            local dx = WorldGrid.shortestHorizontalDistance(enemy.x, x)
            local dy = (enemy.y - enemy.h * 0.5) - y
            local dist = math.sqrt(dx * dx + dy * dy)
            if dist <= radius + enemy.w * 0.5 then
                local invDist = dist > 1 and (1 / dist) or 1
                local falloff = math.max(0.35, 1 - dist / (radius * 1.35))
                local knockX = dx * invDist * 400 * falloff
                local knockY = (dy * invDist * 160 - 240) * falloff
                damageEnemyFn(ctx, gameState, player, enemy, damage, knockX, knockY, element, assets)
            end
        end
    end

    -- Apply a weighty shockwave push to the player if standing right next to a blast (no self-damage).
    if player then
        local pdx = WorldGrid.shortestHorizontalDistance(player.x, x)
        local pdy = (player.y - player.h * 0.5) - y
        local pDist = math.sqrt(pdx * pdx + pdy * pdy)
        if pDist > 4 and pDist < radius * 1.15 then
            local pFalloff = 1 - (pDist / (radius * 1.15))
            local pInv = 1 / pDist
            Physics.applyImpulse(player, pdx * pInv * 17000 * pFalloff, -12000 * pFalloff)
        end
    end
end

function PlayerCombat.firePrimary(ctx, gameState, player, weapon, aimAngle, assets, damageEnemyFn)
    local damage = math.max(1, math.floor(weapon.damage * player.dmgMult))
    local muzzleX = player.x + math.cos(aimAngle) * 24
    local muzzleY = player.y - 34 + math.sin(aimAngle) * 24

    if weapon.kind == "ranged" then
        if player.energy < weapon.energy then
            if ctx.onToast then ctx.onToast("Low Energy!") end
            player.attackCd = 0.2
            return
        end
        player.energy = player.energy - weapon.energy
        player.energyDelay = 0.65
        player.attackCd = weapon.rate
        player.muzzleFlash = 0.08

        for _ = 1, weapon.pellets do
            local shotAngle = aimAngle + (math.random() - 0.5) * weapon.spread
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = muzzleX,
                y = muzzleY,
                vx = math.cos(shotAngle) * weapon.speed,
                vy = math.sin(shotAngle) * weapon.speed,
                fromPlayer = true,
                dmg = damage,
                elem = weapon.element,
                color = weapon.elemColor,
                pierce = weapon.pierce,
                blast = weapon.blast or 0,
                grav = weapon.sub == "launcher" and 360 or 0,
                life = 1.4,
                r = weapon.sub == "launcher" and 7 or 4,
            }
        end

        -- Real Newton's Third Law recoil impulse (heavier armor absorbs more kick).
        local recoil = WEAPON_RECOIL_IMPULSE[weapon.sub] or 2400
        Physics.applyImpulse(player, -math.cos(aimAngle) * recoil, -math.sin(aimAngle) * recoil * 0.45)
        if ctx.onShake and recoil >= 9000 then
            ctx.onShake(3.2, 0.09)
        end

        AssetLoader.playSound(assets, "shoot")
    else
        player.attackCd = weapon.rate
        player.slashTimer = 0.16
        player.meleeAnimTimer = 0.32
        player.slashAngle = aimAngle
        player.slashReach = weapon.reach
        player.slashArc = weapon.arc
        player.slashCol = weapon.elemColor
        AssetLoader.playSound(assets, "melee")

        for _, enemy in ipairs(ctx.enemies) do
            if enemy.hp > 0 then
                local dx = WorldGrid.shortestHorizontalDistance(enemy.x, player.x)
                local dy = (enemy.y - enemy.h * 0.5) - (player.y - 30)
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist <= weapon.reach + enemy.w * 0.5 then
                    local enemyAngle = math.atan2(dy, dx)
                    local angleDiff = math.abs(((enemyAngle - aimAngle + math.pi) % (math.pi * 2)) - math.pi)
                    if angleDiff <= weapon.arc * 0.55 then
                        damageEnemyFn(ctx, gameState, player, enemy, damage, math.cos(aimAngle) * (weapon.knock * 1.25), -145, weapon.element, assets)
                        if ctx.onShake then ctx.onShake(3.0, 0.08) end
                    end
                end
            end
        end
    end
end

function PlayerCombat.fireAltAbility(ctx, gameState, player, weapon, aimAngle, assets, damageEnemyFn)
    if player.altCd > 0 or player.energy < weapon.altEnergy then
        return
    end
    player.energy = player.energy - weapon.altEnergy
    player.energyDelay = 0.75
    player.altCd = weapon.altCd
    local damage = math.max(4, math.floor(weapon.damage * player.dmgMult))
    AssetLoader.playSound(assets, "alt")

    local altId = weapon.altId
    if altId == "grenade" then
        -- Bouncy physics grenade with mass, drag, gravity, and wall/floor restitution.
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = player.x + math.cos(aimAngle) * 22,
            y = player.y - 34,
            vx = math.cos(aimAngle) * 440 + player.vx * 0.35,
            vy = math.sin(aimAngle) * 440 - 150,
            fromPlayer = true,
            bouncy = true,
            mass = 8,
            drag = 0.0008,
            linearDrag = 0.25,
            gravityScale = 0.78,
            restitution = 0.62,
            dmg = math.floor(damage * 2.2),
            elem = "plasma",
            color = { 1, 0.55, 0.15 },
            blast = 105,
            life = 1.6,
            r = 7,
        }
    elseif altId == "burst" then
        player.muzzleFlash = 0.10
        for i = 0, 3 do
            local shotAngle = aimAngle + (i - 1.5) * 0.06
            local shotSpeed = (weapon.speed or 800) * 1.15
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = player.x + math.cos(shotAngle) * 24,
                y = player.y - 34 + math.sin(shotAngle) * 24,
                vx = math.cos(shotAngle) * shotSpeed,
                vy = math.sin(shotAngle) * shotSpeed,
                fromPlayer = true,
                dmg = math.floor(damage * 0.9),
                elem = weapon.element,
                color = weapon.elemColor,
                life = 1.3,
                r = 4,
            }
        end
        Physics.applyImpulse(player, -math.cos(aimAngle) * 7500, -math.sin(aimAngle) * 3200)
        if ctx.onShake then ctx.onShake(3.0, 0.09) end
    elseif altId == "emp" then
        PlayerCombat.explode(ctx, gameState, player, player.x, player.y - 26, 155, math.floor(damage * 1.6), "cryo", { 0.35, 0.92, 1.0 }, assets, damageEnemyFn)
    elseif altId == "recoil" then
        player.muzzleFlash = 0.12
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = player.x + math.cos(aimAngle) * 24,
            y = player.y - 34,
            vx = math.cos(aimAngle) * 1050,
            vy = math.sin(aimAngle) * 1050,
            fromPlayer = true,
            dmg = math.floor(damage * 2.6),
            elem = weapon.element,
            color = { 1, 0.95, 0.3 },
            pierce = true,
            life = 1.1,
            r = 6,
        }
        Physics.applyImpulse(player, -math.cos(aimAngle) * 38000, -math.sin(aimAngle) * 20000 - 15000)
        if ctx.onShake then ctx.onShake(6.5, 0.16) end
        player.onGround = false
    elseif altId == "parry" then
        player.parryTimer = 0.65
        Effects.spawnText(ctx, player.x, player.y - 68, "AEGIS PARRY", { 0.35, 0.92, 1.0 })
    elseif altId == "blink" then
        player.invuln = 0.30
        local startX = player.x
        player.x = WorldGrid.wrapPixelX(player.x + math.cos(aimAngle) * 150)
        player.y = player.y + math.sin(aimAngle) * 35
        for _, enemy in ipairs(ctx.enemies) do
            if enemy.hp > 0 then
                local dx = WorldGrid.shortestHorizontalDistance(enemy.x, startX)
                if math.abs(dx) < 170 and math.abs(enemy.y - player.y) < 68 then
                    damageEnemyFn(ctx, gameState, player, enemy, math.floor(damage * 1.8), math.cos(aimAngle) * 280, -120, weapon.element, assets)
                end
            end
        end
        Effects.spawnParticles(ctx, player.x, player.y - 26, weapon.elemColor, 14, 180)
    elseif altId == "slam" then
        PlayerCombat.explode(ctx, gameState, player, player.x, player.y - 12, 145, math.floor(damage * 1.9), weapon.element, weapon.elemColor, assets, damageEnemyFn)
    elseif altId == "whirlwind" then
        local reach = (weapon.reach or 72) + 22
        player.slashTimer = 0.28
        player.meleeAnimTimer = 0.38
        player.slashAngle = aimAngle
        player.slashReach = reach
        player.slashArc = math.pi * 2
        player.slashCol = weapon.elemColor
        PlayerCombat.explode(ctx, gameState, player, player.x, player.y - 26, reach, math.floor(damage * 1.7), weapon.element, weapon.elemColor, assets, damageEnemyFn)
    end
end

function PlayerCombat.damagePlayer(ctx, gameState, player, rawDamage, assets, knockDirX, knockStrength)
    if player.invuln > 0 then
        return
    end
    if player.parryTimer > 0 then
        player.parryTimer = 0
        Effects.spawnText(ctx, player.x, player.y - 66, "PARRIED!", { 0.35, 0.95, 1.0 })
        AssetLoader.playSound(assets, "alt")
        return
    end

    local finalDamage = PlayerCombat.calculateDamageTaken(rawDamage, player.defense)
    player.hp = player.hp - finalDamage
    player.invuln = 0.65

    -- Heavy mass-scaled knockback impulse + stun + screen shake.
    if knockDirX and knockDirX ~= 0 then
        local impulse = knockStrength or 21000
        Physics.applyImpulse(player, knockDirX * impulse, -impulse * 0.68)
        player.knockbackTimer = Constants.PLAYER_KNOCKBACK_STUN
        player.onGround = false
    end
    if ctx and ctx.onShake then
        ctx.onShake(6.0, 0.16)
    end

    Effects.spawnText(ctx, player.x, player.y - 60, "-" .. finalDamage, { 1.0, 0.30, 0.28 })
    Effects.spawnParticles(ctx, player.x, player.y - 28, { 1.0, 0.25, 0.25 }, 10, 170)
    AssetLoader.playSound(assets, "hit")

    if player.hp <= 0 then
        PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets)
    end
end

return PlayerCombat
