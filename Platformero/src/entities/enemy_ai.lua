-- =============================================================================
-- ENEMY AI & COMBAT (v0.18.0 — UNIFIED OOP CREATURE COMBAT)
-- Delegates energy regeneration, energy spending, mitigation, crits, inelastic
-- damage/knockback, and collision damage directly to Creature methods.
-- Multi-pellet enemy volleys divide total shotEnergy across pellets so spread
-- patterns never silently multiply enemy DPS.
-- =============================================================================

local Constants = require("src.config.constants")
local Formulas = require("src.config.formulas")
local AssetLoader = require("src.assets.asset_loader")
local LootBudget = require("src.items.loot_budget")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local CreatureMod = require("src.entities.creature")
local PlayerStats = require("src.player.player_stats")
local PlayerCombat = require("src.player.player_combat")

local Creature = CreatureMod.Creature

local EnemyAI = {}

local function elementalPopupColor(element)
    if element == "plasma" then
        return { 1.0, 0.55, 0.25 }
    elseif element == "cryo" then
        return { 0.35, 0.88, 1.0 }
    elseif element == "volt" then
        return { 0.98, 0.95, 0.28 }
    end
    return { 1, 0.95, 0.8 }
end

local function handleEnemyDeath(ctx, gameState, player, enemy, assets)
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

    PlayerStats.grantExperience(gameState, player, payout.xp or enemy.xp or 20, ctx, assets)
    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.55, 0.22 }, enemy.isBoss and 30 or 14, enemy.isBoss and 280 or 190)
    Effects.spawnSpriteFx(ctx, "fxExplode", enemy.x, enemy.y - enemy.h * 0.5, enemy.isBoss and 0.52 or 0.36, enemy.isBoss and 2.6 or 1.55)
    if ctx.onShake then ctx.onShake(enemy.isBoss and 8.5 or 3.5, enemy.isBoss and 0.24 or 0.10) end
    AssetLoader.playSound(assets, "explosion")
end

-- Routes enemy damage + inelastic knockback through Creature:takeDamage().
function EnemyAI.damageEnemy(ctx, gameState, player, enemy, damage, knockX, knockY, element, assets, penetration, projMass, isCrit)
    local finalDamage = enemy:takeDamage(damage, penetration, knockX, knockY, projMass)
    if finalDamage <= 0 then return end

    local textColor = elementalPopupColor(element)
    local shown = math.floor(finalDamage + 0.5)
    local label = isCrit and (tostring(shown) .. " CRIT!") or tostring(shown)
    local labelColor = isCrit and { 1.0, 0.90, 0.22 } or textColor
    Effects.spawnText(ctx, enemy.x + (math.random() - 0.5) * 14, enemy.y - enemy.h - 4, label, labelColor)
    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, labelColor, isCrit and 10 or 6, isCrit and 190 or 150)
    AssetLoader.playSound(assets, "hit")

    if enemy.hp <= 0 then
        handleEnemyDeath(ctx, gameState, player, enemy, assets)
    end
end

-- Routes enemy kinetic collision damage through Creature:takeCollisionDamage().
local function applyEnemyCollisionDamage(ctx, gameState, player, enemy, rawDamage, label, assets, incomingPenetration)
    local finalDamage = enemy:takeCollisionDamage(rawDamage, incomingPenetration)
    if finalDamage <= 0 then
        return 0
    end
    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.82, 0.32 }, 10, 180)
    Effects.spawnText(ctx, enemy.x, enemy.y - enemy.h - 18, label .. " -" .. math.floor(finalDamage + 0.5), { 1.0, 0.78, 0.25 })
    if ctx.onShake then ctx.onShake(4.2, 0.11) end
    AssetLoader.playSound(assets, "hit")

    if enemy.hp <= 0 then
        handleEnemyDeath(ctx, gameState, player, enemy, assets)
    end
    return finalDamage
end

-- Unified tile collision damage (Wall Slam, Fall/Ground Slam, Ceiling Slam).
local function handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)
    if enemy.hp <= 0 then return end
    local enemyMass = Physics.getMass(enemy)
    if contact.hitWall and math.abs(contact.impactVx) > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.impactVx, 0, contact.wallRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "WALL SLAM!", assets)
    end
    if enemy.hp > 0 and contact.landed and contact.impactVy > 0 then
        local safeLand = (enemy.jumpVel or Constants.JUMP_SPEED_BASE) * Constants.SAFE_LANDING_JUMP_MULT
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.impactVy, safeLand, contact.floorRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "FALL!", assets)
    end
    if enemy.hp > 0 and contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "CEILING SLAM!", assets)
    end
end

-- Unified ranged attack firing for ALL enemies (Geared & Gearless).
-- Spends from enemy:spendEnergy(), divides total shotEnergy evenly across pellets
-- so multi-shot patterns never multiply DPS, and derives bullet physics from the
-- enemy's equipped weapon (or energy defaults for Gearless Drones).
local function fireEnemyVolley(ctx, enemy, muzzleX, muzzleY, aimAngle, pellets, spreadStep, colorOverride, isRing)
    local count = math.max(1, pellets or 1)
    local energyCost = enemy.attackEnergyCost or 8
    if not enemy:spendEnergy(energyCost, 0) then
        return false
    end

    local weapon = enemy.weapon
    local isEnergy = weapon and (weapon.projectileType == "energy" or weapon.sub == "laser") or (not enemy.hasGear)
    local baseProjMass = isEnergy and Constants.LASER_MASS or Constants.BALLISTIC_MASS
    local projMass = (weapon and weapon.projMass) or (baseProjMass * (enemy.batteryMult or 1.0))
    local gravScale = (weapon and weapon.gravityScale ~= nil) and weapon.gravityScale or (isEnergy and 0.0 or 1.0)
    local projGrav = Constants.GRAVITY * gravScale
    local projDrag = (weapon and weapon.drag) or (isEnergy and Constants.LASER_DRAG_COEFF or Constants.BALLISTIC_DRAG_COEFF)
    local projLinearDrag = 0

    local totalShotEnergy = enemy.shotEnergy or enemy.dmg or 16
    local projEnergy = totalShotEnergy / count
    local launchSpeed, recoilJx, recoilJy
    if isRing then
        -- Symmetric 360-degree ring volley cancels net recoil momentum to zero
        launchSpeed = Physics.projectileSpeedFromEnergy(projEnergy, projMass)
        recoilJx, recoilJy = 0, 0
    else
        local totalShotKE = totalShotEnergy / Constants.DAMAGE_PER_JOULE
        local enemyMass = Physics.getMass(enemy)
        local braceImpulse = enemy.onGround and (enemyMass * (enemy.speed or Constants.WALK_SPEED_BASE) * Constants.GROUND_RECOIL_BRACE_MULT) or 0
        launchSpeed, recoilJx, recoilJy = Formulas.solveShotRecoilAndSpeed(
            totalShotKE, count * projMass, enemyMass, aimAngle, enemy.onGround and not enemy.flying, braceImpulse
        )
    end
    local inherit = Constants.PROJECTILE_INHERIT_VELOCITY
    local baseColor = colorOverride or (weapon and weapon.elemColor) or { 1.0, 0.35, 0.25 }

    for k = 1, count do
        local shotAngle
        if isRing then
            shotAngle = ((k - 1) / count) * math.pi * 2
        else
            shotAngle = aimAngle + (k - (count + 1) * 0.5) * (spreadStep or 0.16)
        end
        local shotDmg, isCrit, critMult = Creature.rollCrit(projEnergy, enemy.critRating)
        local vx = math.cos(shotAngle) * launchSpeed + (enemy.vx or 0) * inherit
        local vy = math.sin(shotAngle) * launchSpeed + (enemy.vy or 0) * inherit
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = muzzleX,
            y = muzzleY,
            vx = vx,
            vy = vy,
            launchSpeed = math.sqrt(vx * vx + vy * vy),
            fromPlayer = false,
            projectileType = isEnergy and "energy" or "ballistic",
            dmg = shotDmg,
            isCrit = isCrit,
            critMult = critMult,
            kineticSpeedDamage = true,
            pen = enemy.penetration or Constants.PENETRATION_BASE,
            projMass = projMass,
            grav = projGrav,
            drag = projDrag,
            linearDrag = projLinearDrag,
            minSpeed = Constants.PROJECTILE_MIN_SPEED,
            color = isCrit and { 1.0, 0.94, 0.30 } or baseColor,
            life = Constants.PROJECTILE_MAX_LIFE,
            r = isCrit and 6 or (enemy.isOmega and 7 or 4.5),
        }
    end
    if (recoilJx ~= 0 or recoilJy ~= 0) and not enemy.isOmega then
        Physics.applyImpulse(enemy, recoilJx, recoilJy)
    end
    return true
end

local function updateFlyingEnemy(ctx, gameState, enemy, player, dx, dy, dist, slowMult, dt, assets)
    do
        local motorRatio = enemy.motorMassRatio or ((enemy.baseMass or Constants.MASS_BASE) / Physics.getMass(enemy))
        local targetDirX = dist > 180 and (dx > 0 and 1 or -1) or (dist < 110 and (dx > 0 and -1 or 1) or 0)
        local targetVx = targetDirX * enemy.speed * slowMult
        Physics.accelerateTowardsX(enemy, targetVx, Constants.ENEMY_FLY_ACCEL_X * motorRatio, dt)

        local desiredY = player.y - 105 + math.sin(enemy.animTime) * 22
        local maxVy = Constants.ENEMY_FLY_MAX_VY * math.sqrt(motorRatio)
        local targetVy = math.max(-maxVy, math.min(maxVy, (desiredY - enemy.y) * Constants.ENEMY_FLY_Y_GAIN))
        local vyDiff = targetVy - enemy.vy
        local maxVyStep = Constants.ENEMY_FLY_ACCEL_Y * motorRatio * dt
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
        local pellets = enemy.pellets or 1
        if fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 12, enemy.aimAngle, pellets, 0.16, { 1.0, 0.35, 0.25 }, false) then
            enemy.shootCd = (enemy.baseShootCd and enemy.baseShootCd > 0) and enemy.baseShootCd or Constants.TARGET_HIT_INTERVAL
            enemy.shootAnimTimer = 0.24
        else
            enemy.shootCd = 0.25
        end
    end
end

local function updateOmegaBoss(ctx, enemy, dx, dy, dist, slowMult, dt, assets)
    enemy.phase = enemy.hp < enemy.maxHP * 0.35 and 3 or (enemy.hp < enemy.maxHP * 0.70 and 2 or 1)
    enemy.facing = dx >= 0 and 1 or -1
    local motorRatio = enemy.motorMassRatio or ((enemy.baseMass or Constants.MASS_BASE) / Physics.getMass(enemy))
    local targetVx = (math.abs(dx) > 130 and enemy.facing or 0) * enemy.speed * (0.9 + enemy.phase * 0.12) * slowMult
    Physics.accelerateTowardsX(enemy, targetVx, Constants.ENEMY_BOSS_ACCEL * motorRatio, dt)
    Physics.step(ctx.world, enemy, dt)

    enemy.shootCd = enemy.shootCd - dt
    enemy.slamCd = (enemy.slamCd or 4) - dt
    enemy.aimAngle = math.atan2(dy, dx)

    if enemy.shootCd <= 0 and dist < 700 then
        local shotCount = enemy.phase == 1 and 3 or 5
        if fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 56, enemy.aimAngle, shotCount, 0.16, { 1.0, 0.25, 0.92 }, false) then
            enemy.shootCd = enemy.phase == 3 and 0.95 or (enemy.phase == 2 and 1.3 or 1.65)
            enemy.shootAnimTimer = 0.28
        else
            enemy.shootCd = 0.25
        end
    end

    if enemy.slamCd <= 0 and dist < 520 then
        if fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 52, 0, 12, 0, { 1.0, 0.65, 0.15 }, true) then
            enemy.slamCd = enemy.phase == 3 and 2.8 or 4.2
            if ctx.onShake then ctx.onShake(6.5, 0.18) end
            AssetLoader.playSound(assets, "explosion")
        else
            enemy.slamCd = 0.35
        end
    end
end

local function updateGroundEnemy(ctx, gameState, player, enemy, dx, dy, dist, slowMult, dt, assets)
    local isChasing = dist < 440
    local targetVx = 0

    do
        if isChasing then
            enemy.facing = dx >= 0 and 1 or -1
            local behavior = enemy.aiBehavior or (enemy.kind == "stalker" and "melee_leap" or "ranged_kite")
            if (behavior == "ranged_kite" or behavior == "boss_guardian") and dist < 240 then
                targetVx = (dist < 120 and -enemy.facing or 0) * enemy.speed * 0.4 * slowMult
            else
                targetVx = enemy.facing * enemy.speed * slowMult
            end
            if enemy.onGround and (behavior == "melee_leap" and dist < 170 or (dy < -48 and math.abs(dx) < 160)) then
                enemy.vy = -(enemy.jumpVel or Constants.JUMP_SPEED_BASE)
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

        local motorRatio = enemy.motorMassRatio or ((enemy.baseMass or Constants.MASS_BASE) / Physics.getMass(enemy))
        local accel = (enemy.onGround and Constants.ENEMY_GROUND_ACCEL or Constants.ENEMY_AIR_ACCEL) * motorRatio
        Physics.accelerateTowardsX(enemy, targetVx, accel, dt)
    end

    local contact = Physics.step(ctx.world, enemy, dt)
    handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)

    local canShoot = (enemy.aiBehavior == "ranged_kite" or enemy.aiBehavior == "boss_guardian") or ((enemy.baseShootCd or 0) > 0 and not enemy.flying)
    if canShoot and isChasing and dist < 480 then
        enemy.aimAngle = math.atan2(dy, dx)
        enemy.shootCd = enemy.shootCd - dt
        if enemy.shootCd <= 0 then
            local pellets = enemy.pellets or (enemy.isBoss and 3 or 1)
            local color = enemy.isBoss and { 1.0, 0.72, 0.2 } or { 1.0, 0.3, 0.25 }
            if fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 32, enemy.aimAngle, pellets, 0.18, color, false) then
                enemy.shootCd = (enemy.baseShootCd and enemy.baseShootCd > 0) and enemy.baseShootCd or 1.35
                enemy.shootAnimTimer = 0.26
            else
                enemy.shootCd = 0.25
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
            enemy.shootAnimTimer = math.max(0, (enemy.shootAnimTimer or 0) - dt)
            enemy:tickEnergy(dt)

            enemy.burnTimer = 0
            enemy.burnDps = 0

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
                elseif enemy.isOmega or enemy.aiBehavior == "boss_omega" then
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
                        local pairE = Physics.combineRestitution(player.restitution, enemy.restitution)
                        local nx, ny = -dx, -dy
                        if nx == 0 and ny == 0 then nx = (relVx >= 0 and 1 or -1) end
                        local impulseMag, closingSpeed = Physics.resolvePairCollision(player, enemy, nx, ny, pairE)
                        if closingSpeed > 0 then
                            if impulseMag > 0 and not enemy.isOmega and closingSpeed > 180 then
                                enemyRammed = true
                            end
                            local enemyRaw = Physics.computeImpactDamage(eMass, pMass, closingSpeed, 0, pairE)
                            local dealtToEnemy = applyEnemyCollisionDamage(ctx, gameState, player, enemy, enemyRaw, "RAM!", assets, Physics.collisionPenetrationFromMass(pMass))
                            if dealtToEnemy > 0 then enemyRammed = true end
                            local playerRaw = Physics.computeImpactDamage(pMass, eMass, closingSpeed, 0, pairE)
                            PlayerCombat.applyCollisionDamage(ctx, gameState, player, playerRaw, "IMPACT", assets, Physics.collisionPenetrationFromMass(eMass))
                        end
                    end
                    if enemy.hp > 0 and not enemyRammed then
                        local hitDmg = Creature.rollCrit(enemy.shotEnergy or enemy.dmg, enemy.critRating)
                        local knockX = dx >= 0 and 1 or -1
                        PlayerCombat.damagePlayer(ctx, gameState, player, hitDmg, assets, knockX, 0, enemy.penetration, Physics.getMass(enemy))
                    end
                end
            end
        end
    end
end

return EnemyAI
