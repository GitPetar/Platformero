-- =============================================================================
-- ENEMY AI & DAMAGE (v0.8.0)
-- Applies inelastic mass-ratio Damage/Knockback split, Penetration vs Enemy AR
-- pure % mitigation, Accuracy Crit popups, bonus WALL SLAM impact damage,
-- elemental status effects, and unified Physics.step() movement.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local LootBudget = require("src.items.loot_budget")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local PlayerStats = require("src.player.player_stats")
local PlayerCombat = require("src.player.player_combat")

local EnemyAI = {}

local function applyElementalEffect(ctx, gameState, player, enemy, damage, element, assets, penetration)
    if element == "plasma" then
        enemy.burnTimer = 3.0
        enemy.burnDps = math.max(enemy.burnDps or 0, damage * 0.22)
        return { 1.0, 0.50, 0.20 }
    elseif element == "cryo" then
        enemy.slowTimer = 3.0
        return { 0.35, 0.88, 1.0 }
    elseif element == "volt" then
        local voltColor = { 0.98, 0.95, 0.28 }
        for _, other in ipairs(ctx.enemies) do
            if other ~= enemy and other.hp > 0 then
                local dx = WorldGrid.shortestHorizontalDistance(other.x, enemy.x)
                local dy = other.y - enemy.y
                if dx * dx + dy * dy < 150 * 150 then
                    -- Route through normal mitigation + 50%..150% roll (element = nil prevents infinite chaining)
                    EnemyAI.damageEnemy(ctx, gameState, player, other, damage * 0.45, 0, 0, nil, assets, penetration, 0, false)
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
    local payout = LootBudget.settleKill(enemy, threat)

    if payout.pixelsNow > 0 then
        Effects.spawnLootDrop(ctx, enemy.x, enemy.y, { kind = "pixels", amount = payout.pixelsNow })
    end

    for idx, entry in ipairs(payout.drops) do
        local offsetX = (#payout.drops > 1) and ((idx - 1.5) * 28) or 0
        Effects.spawnLootDrop(ctx, enemy.x + offsetX, enemy.y, entry.payload)
    end

    if enemy.isOmega then
        gameState.victory = true
        gameState.bossDefeated = true
        if ctx.onToast then ctx.onToast("VICTORY! THE SOVEREIGN ARCHITECT DEFEATED!") end
        if ctx.onAutoSave then ctx.onAutoSave() end
    elseif enemy.isBoss then
        if ctx.onToast then ctx.onToast("Vault Guardian defeated! Boss Cache unlocked.") end
    end
    return payout.xp
end

function EnemyAI.damageEnemy(ctx, gameState, player, enemy, damage, knockX, knockY, element, assets, penetration, projMass, isCrit)
    if enemy.hp <= 0 then return end

    -- 1. Inelastic mass-ratio energy split (x + y = 1):
    --    x = M_t / (M_p + M_t) -> direct Damage; y = M_p / (M_p + M_t) -> Knockback energy E_kb.
    local targetMass = Physics.getMass(enemy)
    local impactMass = math.max(0, projMass or 0)
    local damageFraction = impactMass > 0 and (targetMass / (impactMass + targetMass)) or 1.0
    local knockbackFraction = 1.0 - damageFraction
    local knockbackEnergy = math.max(0, damage or 0) * knockbackFraction

    -- 2. Decoupled Pure % Mitigation + Post-Mitigation 50%..150% Damage Roll
    local enemyQuality = enemy.armorQuality or Constants.BASE_ARMOR_QUALITY
    local effPen = penetration or Constants.BASE_PENETRATION
    local penShare = PlayerStats.damageShare(effPen, enemyQuality, targetMass, enemy.baseMass or targetMass)
    local finalDamage = PlayerCombat.rollPostMitigation(damage * damageFraction * penShare)

    enemy.hp = enemy.hp - finalDamage
    enemy.hitFlash = 0.12

    -- 3. Energy-conserving knockback velocity derived directly from E_kb = y * E:
    --    Wall slam converts ~ (1 - e^2) * E_kb back into raw collision damage!
    if ((knockX and knockX ~= 0) or (knockY and knockY ~= 0)) and knockbackEnergy > 0 then
        local kx, ky = knockX or 0, knockY or 0
        local kLen = math.sqrt(kx * kx + ky * ky)
        if kLen > 0 then
            local kbSpeed = Physics.knockbackSpeedFromEnergy(knockbackEnergy, targetMass)
            Physics.applyImpulse(enemy, (kx / kLen) * kbSpeed * targetMass, (ky / kLen) * kbSpeed * targetMass)
            if not enemy.isOmega then
                enemy.knockbackTimer = math.max(enemy.knockbackTimer or 0, Constants.ENEMY_KNOCKBACK_STUN)
            end
        end
    end

    local textColor = applyElementalEffect(ctx, gameState, player, enemy, finalDamage, element, assets, effPen)
    local label = isCrit and (tostring(finalDamage) .. " CRIT!") or tostring(finalDamage)
    local labelColor = isCrit and { 1.0, 0.90, 0.22 } or textColor
    Effects.spawnText(ctx, enemy.x + (math.random() - 0.5) * 14, enemy.y - enemy.h - 4, label, labelColor)
    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, labelColor, isCrit and 10 or 6, isCrit and 190 or 150)
    AssetLoader.playSound(assets, "hit")

    if enemy.hp <= 0 then
        local earnedXp = dropEnemyLoot(ctx, gameState, enemy)
        PlayerStats.grantExperience(gameState, player, earnedXp or enemy.xp or 20, ctx, assets)
        Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.55, 0.22 }, enemy.isBoss and 30 or 14, enemy.isBoss and 280 or 190)
        Effects.spawnSpriteFx(ctx, "fxExplode", enemy.x, enemy.y - enemy.h * 0.5, enemy.isBoss and 0.52 or 0.36, enemy.isBoss and 2.6 or 1.55)
        if ctx.onShake then ctx.onShake(enemy.isBoss and 8.5 or 3.5, enemy.isBoss and 0.24 or 0.10) end
        AssetLoader.playSound(assets, "explosion")
    end
end

-- Applies unified kinetic collision damage to an enemy, ignoring < 1% maxHP.
-- Wall/surface Penetration scales with enemy mass; creature rams use opposing creature mass.
local function applyEnemyCollisionDamage(ctx, gameState, player, enemy, rawDamage, label, assets, incomingPenetration)
    if enemy.hp <= 0 or (rawDamage or 0) <= 0 then
        return 0
    end
    local targetMass = Physics.getMass(enemy)
    local enemyQuality = enemy.armorQuality or Constants.BASE_ARMOR_QUALITY
    local effectivePen = incomingPenetration or Physics.collisionPenetrationFromMass(targetMass)
    local mitigated = rawDamage * PlayerStats.damageShare(effectivePen, enemyQuality, targetMass, enemy.baseMass or targetMass)
    if not Physics.shouldApplyCollisionDamage(mitigated, enemy.maxHP) then
        return 0
    end

    local finalDamage = math.max(1, math.floor(mitigated + 0.5))
    enemy.hp = enemy.hp - finalDamage
    enemy.hitFlash = 0.12
    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.82, 0.32 }, 10, 180)
    Effects.spawnText(ctx, enemy.x, enemy.y - enemy.h - 18, label .. " -" .. finalDamage, { 1.0, 0.78, 0.25 })
    if ctx.onShake then ctx.onShake(4.2, 0.11) end
    AssetLoader.playSound(assets, "hit")

    if enemy.hp <= 0 then
        local earnedXp = dropEnemyLoot(ctx, gameState, enemy)
        PlayerStats.grantExperience(gameState, player, earnedXp or enemy.xp or 20, ctx, assets)
        Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.55, 0.22 }, enemy.isBoss and 30 or 14, enemy.isBoss and 280 or 190)
        Effects.spawnSpriteFx(ctx, "fxExplode", enemy.x, enemy.y - enemy.h * 0.5, enemy.isBoss and 0.52 or 0.36, enemy.isBoss and 2.6 or 1.55)
        if ctx.onShake then ctx.onShake(enemy.isBoss and 8.5 or 3.5, enemy.isBoss and 0.24 or 0.10) end
        AssetLoader.playSound(assets, "explosion")
    end
    return finalDamage
end

-- Unified tile collision damage (Wall Slam, Fall/Ground Slam, Ceiling Slam) using TILE_WALL_MASS.
-- Zero safe speed: all impacts compute kinetic damage; sub-%maxHP scuffs are ignored.
local function handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)
    if enemy.hp <= 0 then return end
    local enemyMass = Physics.getMass(enemy)
    if contact.hitWall and math.abs(contact.impactVx) > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.impactVx, 0, contact.wallRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "WALL SLAM!", assets)
    end
    if enemy.hp > 0 and contact.landed and contact.impactVy > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.impactVy, 0, contact.floorRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "FALL!", assets)
    end
    if enemy.hp > 0 and contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "CEILING SLAM!", assets)
    end
end

local function updateFlyingEnemy(ctx, gameState, enemy, player, dx, dy, dist, slowMult, dt, assets)
    if (enemy.knockbackTimer or 0) <= 0 then
        local targetDirX = dist > 180 and (dx > 0 and 1 or -1) or (dist < 110 and (dx > 0 and -1 or 1) or 0)
        local targetVx = targetDirX * enemy.speed * slowMult
        Physics.accelerateTowardsX(enemy, targetVx, 520, dt)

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

    local contact = Physics.step(ctx.world, enemy, dt, { gravityOverride = 0 })
    handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)

    enemy.shootCd = enemy.shootCd - dt
    enemy.aimAngle = math.atan2(dy, dx)
    if enemy.shootCd <= 0 and dist < 520 then
        enemy.shootCd = 2.0
        enemy.shootAnimTimer = 0.24
        local angle = enemy.aimAngle
        local shotDmg, isCrit = PlayerCombat.rollCrit(enemy.dmg, enemy.critRating)
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = enemy.x,
            y = enemy.y - 12,
            vx = math.cos(angle) * 340,
            vy = math.sin(angle) * 340,
            fromPlayer = false,
            dmg = shotDmg,
            isCrit = isCrit,
            pen = enemy.penetration or Constants.BASE_PENETRATION,
            color = isCrit and { 1.0, 0.92, 0.28 } or { 1, 0.35, 0.25 },
            life = 2.2,
            r = isCrit and 6 or 5,
        }
    end
end

local function updateOmegaBoss(ctx, enemy, dx, dy, dist, slowMult, dt, assets)
    enemy.phase = enemy.hp < enemy.maxHP * 0.35 and 3 or (enemy.hp < enemy.maxHP * 0.70 and 2 or 1)
    enemy.facing = dx >= 0 and 1 or -1
    local targetVx = (math.abs(dx) > 130 and enemy.facing or 0) * enemy.speed * (0.9 + enemy.phase * 0.12) * slowMult
    Physics.accelerateTowardsX(enemy, targetVx, 650, dt)
    Physics.step(ctx.world, enemy, dt)

    enemy.shootCd = enemy.shootCd - dt
    enemy.slamCd = (enemy.slamCd or 4) - dt
    enemy.aimAngle = math.atan2(dy, dx)

    if enemy.shootCd <= 0 and dist < 700 then
        enemy.shootCd = enemy.phase == 3 and 0.95 or (enemy.phase == 2 and 1.3 or 1.7)
        enemy.shootAnimTimer = 0.28
        local angle = enemy.aimAngle
        local shotCount = enemy.phase == 1 and 3 or 5
        local shotSpeed = 360 + enemy.phase * 40
        for k = 1, shotCount do
            local spreadAngle = angle + (k - (shotCount + 1) * 0.5) * 0.16
            local shotDmg, isCrit = PlayerCombat.rollCrit(enemy.dmg, enemy.critRating)
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = enemy.x,
                y = enemy.y - 56,
                vx = math.cos(spreadAngle) * shotSpeed,
                vy = math.sin(spreadAngle) * shotSpeed,
                fromPlayer = false,
                dmg = shotDmg,
                isCrit = isCrit,
                pen = enemy.penetration or Constants.BASE_PENETRATION,
                color = isCrit and { 1.0, 0.92, 0.30 } or { 1.0, 0.25, 0.92 },
                life = 2.6,
                r = isCrit and 8 or 7,
            }
        end
    end

    if enemy.slamCd <= 0 and dist < 520 then
        enemy.slamCd = enemy.phase == 3 and 2.8 or 4.2
        for k = 0, 11 do
            local ringAngle = (k / 12) * math.pi * 2
            local ringDmg, isCrit = PlayerCombat.rollCrit(enemy.dmg * 0.8, enemy.critRating)
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = enemy.x,
                y = enemy.y - 52,
                vx = math.cos(ringAngle) * 260,
                vy = math.sin(ringAngle) * 260,
                fromPlayer = false,
                dmg = ringDmg,
                isCrit = isCrit,
                pen = enemy.penetration or Constants.BASE_PENETRATION,
                color = isCrit and { 1.0, 0.95, 0.35 } or { 1.0, 0.65, 0.15 },
                life = 2.2,
                r = 6,
            }
        end
        if ctx.onShake then ctx.onShake(6.5, 0.18) end
        AssetLoader.playSound(assets, "explosion")
    end
end

local function updateGroundEnemy(ctx, gameState, player, enemy, dx, dy, dist, slowMult, dt, assets)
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

        local accel = enemy.onGround and 900 or 360
        Physics.accelerateTowardsX(enemy, targetVx, accel, dt)
    elseif enemy.onGround then
        Physics.applyGroundFriction(enemy, 460, dt)
    end

    local contact = Physics.step(ctx.world, enemy, dt)
    handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)

    if (enemy.kind == "raider" or enemy.kind == "guardian") and isChasing and dist < 480 then
        enemy.aimAngle = math.atan2(dy, dx)
        enemy.shootCd = enemy.shootCd - dt
        if enemy.shootCd <= 0 then
            enemy.shootCd = enemy.kind == "guardian" and 1.25 or 1.85
            enemy.shootAnimTimer = 0.26
            local angle = enemy.aimAngle
            local pellets = enemy.kind == "guardian" and 3 or 1
            for k = 1, pellets do
                local spreadAngle = angle + (k - (pellets + 1) * 0.5) * 0.18
                local shotDmg, isCrit = PlayerCombat.rollCrit(enemy.dmg, enemy.critRating)
                ctx.projectiles[#ctx.projectiles + 1] = {
                    x = enemy.x,
                    y = enemy.y - 32,
                    vx = math.cos(spreadAngle) * 350,
                    vy = math.sin(spreadAngle) * 350,
                    fromPlayer = false,
                    dmg = shotDmg,
                    isCrit = isCrit,
                    pen = enemy.penetration or Constants.BASE_PENETRATION,
                    color = isCrit and { 1.0, 0.94, 0.30 } or (enemy.kind == "guardian" and { 1, 0.72, 0.2 } or { 1, 0.3, 0.25 }),
                    life = 2.0,
                    r = isCrit and 6 or 5,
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
            enemy.shootAnimTimer = math.max(0, (enemy.shootAnimTimer or 0) - dt)

            if enemy.burnTimer > 0 then
                enemy.burnTimer = enemy.burnTimer - dt
                if math.floor((enemy.burnTimer + dt) * 2) ~= math.floor(enemy.burnTimer * 2) then
                    EnemyAI.damageEnemy(ctx, gameState, player, enemy, math.max(2, math.floor(enemy.burnDps)), 0, 0, nil, assets, Constants.BASE_PENETRATION * 2, 0, false)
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

            if dist < 860 then
                enemy.animTime = enemy.animTime + dt * 6
                if enemy.flying then
                    updateFlyingEnemy(ctx, gameState, enemy, player, dx, dy, dist, slowMult, dt, assets)
                elseif enemy.kind == "boss" then
                    updateOmegaBoss(ctx, enemy, dx, dy, dist, slowMult, dt, assets)
                else
                    updateGroundEnemy(ctx, gameState, player, enemy, dx, dy, dist, slowMult, dt, assets)
                end

                -- Creature-to-creature kinetic collision (exact 1:1 momentum transfer + impact damage).
                if enemy.hp > 0 and math.abs(dx) < (enemy.w + player.w) * 0.45 and math.abs(dy) < (enemy.h + player.h) * 0.45 then
                    local relVx = (player.vx or 0) - (enemy.vx or 0)
                    local relVy = (player.vy or 0) - (enemy.vy or 0)
                    local relSpeed = math.sqrt(relVx * relVx + relVy * relVy)
                    local enemyRammed = false
                    if relSpeed > 0 then
                        local pMass = Physics.getMass(player)
                        local eMass = Physics.getMass(enemy)
                        local pairE = Physics.combineRestitution(player.restitution or 0.2, enemy.restitution or 0.3)
                        local nx, ny = -dx, -dy
                        if nx == 0 and ny == 0 then nx = (relVx >= 0 and 1 or -1) end
                        -- 1:1 momentum conservation launches light enemies away on high-speed ram!
                        local impulseMag, closingSpeed = Physics.resolvePairCollision(player, enemy, nx, ny, pairE)
                        if impulseMag > 0 and not enemy.isOmega then
                            enemy.knockbackTimer = math.max(enemy.knockbackTimer or 0, Constants.ENEMY_KNOCKBACK_STUN)
                            if closingSpeed > 180 then
                                enemyRammed = true
                            end
                        end
                        local enemyRaw = Physics.computeImpactDamage(eMass, pMass, relSpeed, 0, pairE)
                        local dealtToEnemy = applyEnemyCollisionDamage(ctx, gameState, player, enemy, enemyRaw, "RAM!", assets, Physics.collisionPenetrationFromMass(pMass))
                        if dealtToEnemy > 0 then enemyRammed = true end
                        local playerRaw = Physics.computeImpactDamage(pMass, eMass, relSpeed, 0, pairE)
                        PlayerCombat.applyCollisionDamage(ctx, gameState, player, playerRaw, "IMPACT", assets, Physics.collisionPenetrationFromMass(eMass))
                    end
                    if enemy.hp > 0 and not enemyRammed then
                        local knockDirX = dx >= 0 and 1 or -1
                        local contactImpulse = enemy.isOmega and 32000 or (enemy.isBoss and 25000 or 20500)
                        local hitDmg = PlayerCombat.rollCrit(enemy.dmg, enemy.critRating)
                        PlayerCombat.damagePlayer(ctx, gameState, player, hitDmg, assets, knockDirX, contactImpulse, enemy.penetration)
                    end
                end
            end
        end
    end
end

return EnemyAI
