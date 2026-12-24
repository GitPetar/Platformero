-- =============================================================================
-- ENEMY AI & DAMAGE
-- Handles mass-scaled knockback impulses, status effects (burn/slow/volt),
-- loot drops on death, and Newtonian acceleration/drag movement for all enemies.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local WorldGrid = require("src.world.world_grid")
local PhysicsBody = require("src.world.physics_body")
local PhysicsCollision = require("src.world.physics_collision")
local Effects = require("src.entities.effects")
local PlayerStats = require("src.player.player_stats")
local PlayerCombat = require("src.player.player_combat")

local EnemyAI = {}

local function applyElementalEffect(ctx, enemy, damage, element)
    if element == "plasma" then
        enemy.burnTimer = 3.0
        enemy.burnDps = math.max(enemy.burnDps or 0, damage * 0.22)
        return { 1.0, 0.50, 0.20 }
    elseif element == "cryo" then
        enemy.slowTimer = 3.0
        return { 0.35, 0.88, 1.0 }
    elseif element == "volt" then
        local voltColor = { 0.98, 0.95, 0.28 }
        -- Chain spark jumps to 1 nearby enemy.
        for _, other in ipairs(ctx.enemies) do
            if other ~= enemy and other.hp > 0 then
                local dx = WorldGrid.shortestHorizontalDistance(other.x, enemy.x)
                local dy = other.y - enemy.y
                if dx * dx + dy * dy < 150 * 150 then
                    local chainDamage = math.max(2, math.floor(damage * 0.45))
                    other.hp = other.hp - chainDamage
                    other.hitFlash = 0.1
                    Effects.spawnText(ctx, other.x, other.y - other.h, tostring(chainDamage), voltColor)
                    break
                end
            end
        end
        return voltColor
    end
    return { 1, 0.95, 0.8 }
end

local function dropEnemyLoot(ctx, gameState, enemy)
    local threat = ctx.world.node.threat
    local basePixels = enemy.isOmega and 1200 or (enemy.isBoss and 180 or 18)
    local pixelAmount = math.floor(basePixels * (1 + (threat - 1) * 0.45))
    Effects.spawnLootDrop(ctx, enemy.x, enemy.y, { kind = "pixels", amount = pixelAmount })

    local roll = math.random()
    if enemy.isOmega then
        gameState.victory = true
        gameState.bossDefeated = true
        Effects.spawnLootDrop(ctx, enemy.x - 20, enemy.y, { kind = "item", item = ItemFactory.makeWeapon(math.random(1, 999999), 5, 5) })
        Effects.spawnLootDrop(ctx, enemy.x + 20, enemy.y, { kind = "fuel", fuelId = "antimatter" })
        if ctx.onToast then ctx.onToast("VICTORY! THE SOVEREIGN ARCHITECT DEFEATED!") end
        if ctx.onAutoSave then ctx.onAutoSave() end
    elseif enemy.isBoss then
        local rarity = math.min(5, math.max(3, threat))
        Effects.spawnLootDrop(ctx, enemy.x - 16, enemy.y, { kind = "item", item = ItemFactory.makeWeapon(math.random(1, 999999), threat, rarity) })
        Effects.spawnLootDrop(ctx, enemy.x + 16, enemy.y, { kind = "fuel", fuelId = threat >= 3 and "antimatter" or "refined" })
        if ctx.onToast then ctx.onToast("Vault Guardian defeated! Boss Cache unlocked.") end
    elseif roll < 0.20 then
        local gear = ItemFactory.rollRandomGear(math.random(1, 999999), threat)
        Effects.spawnLootDrop(ctx, enemy.x, enemy.y, { kind = "item", item = gear })
    elseif roll < 0.38 then
        local fuelId = (threat >= 4 and math.random() < 0.35) and "antimatter"
            or ((threat >= 2 and math.random() < 0.55) and "refined" or "crude")
        Effects.spawnLootDrop(ctx, enemy.x, enemy.y, { kind = "fuel", fuelId = fuelId })
    elseif roll < 0.52 then
        Effects.spawnLootDrop(ctx, enemy.x, enemy.y, { kind = "stim", amount = 1 })
    end
end

function EnemyAI.damageEnemy(ctx, gameState, player, enemy, damage, knockX, knockY, element, assets)
    if enemy.hp <= 0 then return end

    enemy.hp = enemy.hp - damage
    enemy.hitFlash = 0.12

    -- Real momentum impulse: deltaV = J / enemy.mass (light drones fly, bosses barely budge).
    if (knockX and knockX ~= 0) or (knockY and knockY ~= 0) then
        PhysicsBody.applyImpulse(enemy, (knockX or 0) * 70, (knockY or 0) * 70)
        if not enemy.isOmega then
            enemy.knockbackTimer = math.max(enemy.knockbackTimer or 0, Constants.ENEMY_KNOCKBACK_STUN)
        end
    end

    local textColor = applyElementalEffect(ctx, enemy, damage, element)
    Effects.spawnText(ctx, enemy.x + (math.random() - 0.5) * 14, enemy.y - enemy.h - 4, tostring(damage), textColor)
    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, textColor, 5, 130)
    AssetLoader.playSound(assets, "hit")

    if enemy.hp <= 0 then
        dropEnemyLoot(ctx, gameState, enemy)
        PlayerStats.grantExperience(gameState, player, enemy.xp or 20, ctx, assets)
        Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.55, 0.22 }, enemy.isBoss and 28 or 12, enemy.isBoss and 260 or 180)
        Effects.spawnSpriteFx(ctx, "fxExplode", enemy.x, enemy.y - enemy.h * 0.5, enemy.isBoss and 0.52 or 0.36, enemy.isBoss and 2.6 or 1.55)
        AssetLoader.playSound(assets, "explosion")
    end
end

local function updateFlyingEnemy(ctx, enemy, player, dx, dy, dist, slowMult, dt)
    if (enemy.knockbackTimer or 0) <= 0 then
        local targetDirX = dist > 180 and (dx > 0 and 1 or -1) or (dist < 110 and (dx > 0 and -1 or 1) or 0)
        local targetVx = targetDirX * enemy.speed * slowMult
        PhysicsBody.accelerateTowardsX(enemy, targetVx, 520, dt)

        local desiredY = player.y - 105 + math.sin(enemy.animTime) * 22
        local targetVy = math.max(-140, math.min(140, (desiredY - enemy.y) * 2.5))
        local vyDiff = targetVy - enemy.vy
        local maxVyStep = 460 * dt
        if math.abs(vyDiff) <= maxVyStep then
            enemy.vy = targetVy
        else
            enemy.vy = enemy.vy + (vyDiff > 0 and maxVyStep or -maxVyStep)
        end
    end

    -- Air drag damps knockback; wall collision bounces drones via enemy.restitution.
    PhysicsBody.integrateForces(enemy, dt, 0)
    PhysicsCollision.moveAndCollide(ctx.world, enemy, dt, false)

    enemy.shootCd = enemy.shootCd - dt
    if enemy.shootCd <= 0 and dist < 520 then
        enemy.shootCd = 2.0
        local angle = math.atan2(dy, dx)
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = enemy.x,
            y = enemy.y - 12,
            vx = math.cos(angle) * 340,
            vy = math.sin(angle) * 340,
            fromPlayer = false,
            dmg = enemy.dmg,
            color = { 1, 0.35, 0.25 },
            life = 2.2,
            r = 5,
        }
    end
end

local function updateOmegaBoss(ctx, enemy, dx, dy, dist, slowMult, dt, assets)
    enemy.phase = enemy.hp < enemy.maxHP * 0.35 and 3 or (enemy.hp < enemy.maxHP * 0.70 and 2 or 1)
    enemy.facing = dx >= 0 and 1 or -1
    local targetVx = (math.abs(dx) > 130 and enemy.facing or 0) * enemy.speed * (0.9 + enemy.phase * 0.12) * slowMult
    PhysicsBody.accelerateTowardsX(enemy, targetVx, 650, dt)
    PhysicsBody.integrateForces(enemy, dt)
    PhysicsCollision.moveAndCollide(ctx.world, enemy, dt, false)

    enemy.shootCd = enemy.shootCd - dt
    enemy.slamCd = (enemy.slamCd or 4) - dt

    if enemy.shootCd <= 0 and dist < 700 then
        enemy.shootCd = enemy.phase == 3 and 0.95 or (enemy.phase == 2 and 1.3 or 1.7)
        local angle = math.atan2(dy, dx)
        local shotCount = enemy.phase == 1 and 3 or 5
        local shotSpeed = 360 + enemy.phase * 40
        for k = 1, shotCount do
            local spreadAngle = angle + (k - (shotCount + 1) * 0.5) * 0.16
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = enemy.x,
                y = enemy.y - 56,
                vx = math.cos(spreadAngle) * shotSpeed,
                vy = math.sin(spreadAngle) * shotSpeed,
                fromPlayer = false,
                dmg = enemy.dmg,
                color = { 1.0, 0.25, 0.92 },
                life = 2.6,
                r = 7,
            }
        end
    end

    if enemy.slamCd <= 0 and dist < 520 then
        enemy.slamCd = enemy.phase == 3 and 2.8 or 4.2
        for k = 0, 11 do
            local ringAngle = (k / 12) * math.pi * 2
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = enemy.x,
                y = enemy.y - 52,
                vx = math.cos(ringAngle) * 260,
                vy = math.sin(ringAngle) * 260,
                fromPlayer = false,
                dmg = math.floor(enemy.dmg * 0.8),
                color = { 1.0, 0.65, 0.15 },
                life = 2.2,
                r = 6,
            }
        end
        AssetLoader.playSound(assets, "explosion")
    end
end

local function updateGroundEnemy(ctx, enemy, dx, dy, dist, slowMult, dt)
    local isChasing = dist < 440
    local targetVx = 0

    if (enemy.knockbackTimer or 0) <= 0 then
        if isChasing then
            enemy.facing = dx >= 0 and 1 or -1
            if enemy.kind == "raider" and dist < 240 then
                targetVx = (dist < 120 and -enemy.facing or 0) * enemy.speed * 0.4 * slowMult
            else
                targetVx = enemy.facing * enemy.speed * slowMult
            end
            if enemy.onGround and (enemy.kind == "stalker" and dist < 170 or (dy < -48 and math.abs(dx) < 160)) then
                enemy.vy = -370
                enemy.onGround = false
            end
        else
            enemy.aiTimer = enemy.aiTimer - dt
            enemy.patrolDir = enemy.patrolDir or 1
            if enemy.aiTimer <= 0 then
                enemy.aiTimer = 2.2
                enemy.patrolDir = -enemy.patrolDir
            end
            enemy.facing = enemy.patrolDir
            targetVx = enemy.patrolDir * enemy.speed * 0.45 * slowMult
        end

        local accel = enemy.onGround and 950 or 380
        PhysicsBody.accelerateTowardsX(enemy, targetVx, accel, dt)
    elseif enemy.onGround then
        PhysicsBody.applyGroundFriction(enemy, 520, dt)
    end

    PhysicsBody.integrateForces(enemy, dt)
    PhysicsCollision.moveAndCollide(ctx.world, enemy, dt, false)

    if (enemy.kind == "raider" or enemy.kind == "guardian") and isChasing and dist < 480 then
        enemy.shootCd = enemy.shootCd - dt
        if enemy.shootCd <= 0 then
            enemy.shootCd = enemy.kind == "guardian" and 1.25 or 1.85
            local angle = math.atan2(dy, dx)
            local pellets = enemy.kind == "guardian" and 3 or 1
            for k = 1, pellets do
                local spreadAngle = angle + (k - (pellets + 1) * 0.5) * 0.18
                ctx.projectiles[#ctx.projectiles + 1] = {
                    x = enemy.x,
                    y = enemy.y - 32,
                    vx = math.cos(spreadAngle) * 350,
                    vy = math.sin(spreadAngle) * 350,
                    fromPlayer = false,
                    dmg = enemy.dmg,
                    color = enemy.kind == "guardian" and { 1, 0.72, 0.2 } or { 1, 0.3, 0.25 },
                    life = 2.0,
                    r = 5,
                }
            end
        end
    end
end

function EnemyAI.updateAll(ctx, gameState, player, dt, assets)
    for index = #ctx.enemies, 1, -1 do
        local enemy = ctx.enemies[index]
        if enemy.hp <= 0 then
            table.remove(ctx.enemies, index)
        else
            enemy.hitFlash = math.max(0, enemy.hitFlash - dt)
            enemy.knockbackTimer = math.max(0, (enemy.knockbackTimer or 0) - dt)

            if enemy.burnTimer > 0 then
                enemy.burnTimer = enemy.burnTimer - dt
                if math.floor((enemy.burnTimer + dt) * 2) ~= math.floor(enemy.burnTimer * 2) then
                    EnemyAI.damageEnemy(ctx, gameState, player, enemy, math.max(2, math.floor(enemy.burnDps)), 0, 0, nil, assets)
                end
            end

            local slowMult = 1
            if enemy.slowTimer > 0 then
                enemy.slowTimer = enemy.slowTimer - dt
                slowMult = 0.55
            end

            local dx = WorldGrid.shortestHorizontalDistance(player.x, enemy.x)
            local dy = (player.y - 26) - (enemy.y - enemy.h * 0.5)
            local dist = math.sqrt(dx * dx + dy * dy)

            -- Only simulate enemies within 860 px for smooth performance.
            if dist < 860 then
                enemy.animTime = enemy.animTime + dt * 6
                if enemy.flying then
                    updateFlyingEnemy(ctx, enemy, player, dx, dy, dist, slowMult, dt)
                elseif enemy.kind == "boss" then
                    updateOmegaBoss(ctx, enemy, dx, dy, dist, slowMult, dt, assets)
                else
                    updateGroundEnemy(ctx, enemy, dx, dy, dist, slowMult, dt)
                end

                -- Contact damage + directional knockback against the player.
                if math.abs(dx) < (enemy.w + player.w) * 0.45 and math.abs(dy) < (enemy.h + player.h) * 0.45 then
                    local knockDirX = dx >= 0 and 1 or -1
                    local contactImpulse = enemy.isOmega and 28000 or (enemy.isBoss and 22000 or 17500)
                    PlayerCombat.damagePlayer(ctx, gameState, player, enemy.dmg, assets, knockDirX, contactImpulse)
                end
            end
        end
    end
end

return EnemyAI
