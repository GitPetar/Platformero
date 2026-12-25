-- =============================================================================
-- ENEMY SPAWNER (v0.18.0 — UNIFIED OOP CREATURE SPAWNER)
-- Every enemy is instantiated from the SAME OOP hierarchy as the Player:
--   - GearedCreature (Raider, Vault Guardian, Sovereign Architect):
--       Equips real level-matched ItemFactory weapons (Gun / Laser Gun) & armor.
--       Battery scales maxEnergy & energyRegen (never inflates gun damage).
--   - GearlessCreature (Stalker, Drone):
--       No gun/armor; naked mass, naked ArmorQuality, and natural Penetration
--       scale cleanly with level, while natural attack/shooting power scales
--       directly with Battery (2^(bat / 10)).
-- Zero double-dipping, zero parallel formulas, exact 1:1 Player parity at Lv.1.
-- =============================================================================

local Constants = require("src.config.constants")
local Random = require("src.core.random")
local LootTables = require("src.config.loot_tables")
local LootBudget = require("src.items.loot_budget")
local ItemFactory = require("src.items.item_factory")
local CreatureMod = require("src.entities.creature")

local GearedCreature = CreatureMod.GearedCreature
local GearlessCreature = CreatureMod.GearlessCreature

local EnemySpawner = {}

local LOG2 = math.log(2)
local STAT_KEYS = { "vit", "str", "bat", "acc" }

-- Computes relative Power multiplier from Euclidean distance to Central Hub (0, 0).
function EnemySpawner.hubDistanceScale(node)
    local nx = (node and node.x) or 0
    local ny = (node and node.y) or 0
    local distFromHub = math.sqrt(nx * nx + ny * ny)
    return 1.0 + distFromHub * Constants.HUB_DISTANCE_POWER_SCALE
end

-- Planet baseline Reward Power used by Chests (exact same curve as planet enemies).
function EnemySpawner.planetRewardPower(node)
    return Constants.LEVEL1_POWER_ANCHOR * EnemySpawner.hubDistanceScale(node)
end

local function levelFromTargetPower(targetPowerMult)
    local pMult = math.max(1.0, targetPowerMult or 1.0)
    return math.max(1, math.floor(1 + 5 * (math.log(pMult) / LOG2) + 0.5))
end

local function distributeTokens(level, rng)
    local stats = { vit = 0, str = 0, bat = 0, acc = 0 }
    local tokens = math.max(0, (level or 1) - 1)
    for _ = 1, tokens do
        local key = STAT_KEYS[rng:int(1, #STAT_KEYS)]
        stats[key] = stats[key] + 1
    end
    return stats
end

local function finalizeCreature(enemy, weapon, armor)
    enemy:recalculateStats(weapon, armor)
    enemy.hp = enemy.maxHP
    enemy.energy = enemy.maxEnergy
    local profile = LootTables.forEnemy(enemy)
    enemy.goldPct = profile.lootPct
    enemy.rewardUnits = LootBudget.computeRewardUnits(enemy.power)
    enemy.xp = LootBudget.baseXpForEnemy(enemy.power, profile.lootPct)
    return enemy
end

local function makeStandardEnemy(marker, distanceScale, rng)
    local powerVariance = Constants.ENEMY_POWER_VARIANCE_MIN
        + rng:next() * (Constants.ENEMY_POWER_VARIANCE_MAX - Constants.ENEMY_POWER_VARIANCE_MIN)
    local targetPowerMult = distanceScale * powerVariance
    local level = levelFromTargetPower(targetPowerMult)
    local stats = distributeTokens(level, rng)
    local itemSeed = rng:int(1, 9999999)

    if marker.kind == "raider" then
        local weaponSub = rng:next() < 0.65 and "gun" or "laser"
        local weapon = ItemFactory.makeWeapon(itemSeed, 1, 1.0, false, "ranged", weaponSub, level, 2.5)
        local armor = ItemFactory.makeArmor(itemSeed + 17, 1, 1.0, nil, level, 1.8)
        local enemy = GearedCreature.new({
            x = marker.x, y = marker.y, w = 24, h = 52,
            facing = rng:next() < 0.5 and 1 or -1,
            level = level, stats = stats,
            weapon = weapon, armor = armor,
            baseMass = Constants.PLAYER_MASS,
            baseHP = Constants.PLAYER_BASE_HP,
            baseEnergy = Constants.PLAYER_BASE_ENERGY,
            baseEnergyRegen = Constants.PLAYER_BASE_ENERGY_REGEN,
            baseWalkSpeed = 148,
            baseJumpSpeed = 460,
            drag = 0.0005, linearDrag = 0.35, gravityScale = 1.0, restitution = 0.16,
        })
        enemy.kind = "raider"
        enemy.aiTimer = rng:next() * 1.5
        enemy.shootCd = 0.6 + rng:next() * 0.7
        enemy.shootAnimTimer = 0
        enemy.aimAngle = 0
        enemy.patrolDir = rng:next() < 0.5 and 1 or -1
        enemy.animTime = rng:next() * 10
        enemy.variant = rng:int(0, 1)
        enemy.powerRoll = powerVariance
        return finalizeCreature(enemy, weapon, armor)

    elseif marker.kind == "stalker" then
        -- Lighter (65 kg), nimble predator calibrated to exact Lv.1 Power = 25.0
        local enemy = GearlessCreature.new({
            x = marker.x, y = marker.y, w = 34, h = 28,
            facing = rng:next() < 0.5 and 1 or -1,
            level = level, stats = stats,
            baseMass = 65,
            baseHP = 130,
            baseEnergy = Constants.BASE_BATTERY,
            baseWalkSpeed = 172,
            baseJumpSpeed = 490,
            baseAttackEnergy = 39.44,
            baseAttackInterval = 1.0,
            drag = 0.0006, linearDrag = 0.30, gravityScale = 1.0, restitution = 0.22,
        })
        enemy.kind = "stalker"
        enemy.aiTimer = rng:next() * 1.5
        enemy.shootCd = 0.6
        enemy.shootAnimTimer = 0
        enemy.aimAngle = 0
        enemy.patrolDir = rng:next() < 0.5 and 1 or -1
        enemy.animTime = rng:next() * 10
        enemy.variant = rng:int(0, 1)
        enemy.powerRoll = powerVariance
        return finalizeCreature(enemy)

    else
        -- Light flyer (40 kg) calibrated to exact Lv.1 Power = 25.0
        local enemy = GearlessCreature.new({
            x = marker.x, y = marker.y, w = 30, h = 24,
            facing = rng:next() < 0.5 and 1 or -1,
            level = level, stats = stats,
            baseMass = 40,
            baseHP = 180,
            baseEnergy = Constants.BASE_BATTERY,
            baseWalkSpeed = 122,
            baseJumpSpeed = 400,
            baseAttackEnergy = 46.29,
            baseAttackInterval = 1.0,
            drag = 0.0012, linearDrag = 1.40, gravityScale = 0.0, restitution = 0.38,
        })
        enemy.kind = "drone"
        enemy.flying = true
        enemy.baseY = marker.y - 44
        enemy.aiTimer = rng:next() * 1.5
        enemy.shootCd = 0.7 + rng:next() * 0.7
        enemy.shootAnimTimer = 0
        enemy.aimAngle = 0
        enemy.patrolDir = rng:next() < 0.5 and 1 or -1
        enemy.animTime = rng:next() * 10
        enemy.variant = rng:int(0, 1)
        enemy.powerRoll = powerVariance
        return finalizeCreature(enemy)
    end
end

local function makeBossEnemy(bossSpawn, distanceScale, rng)
    local powerVariance = 0.92 + rng:next() * 0.16
    local itemSeed = rng:int(1, 9999999)

    if bossSpawn.isOmega then
        local level = levelFromTargetPower(distanceScale * Constants.OMEGA_POWER_MULTIPLIER * powerVariance)
        local stats = distributeTokens(level, rng)
        local weapon = ItemFactory.makeWeapon(itemSeed, 1, 1.0, false, "ranged", "laser", level, 3.6)
        local armor = ItemFactory.makeArmor(itemSeed + 31, 1, 1.0, "heavy", level, 4.4)
        local boss = GearedCreature.new({
            x = bossSpawn.x, y = bossSpawn.y, w = 68, h = 112,
            facing = -1, level = level, stats = stats,
            weapon = weapon, armor = armor,
            baseMass = 140,
            baseHP = 180,
            baseEnergy = 160,
            baseEnergyRegen = 42,
            baseWalkSpeed = 148,
            baseJumpSpeed = 450,
            drag = 0.0003, linearDrag = 0.50, gravityScale = 1.0, restitution = 0.05,
        })
        boss.kind = "boss"
        boss.name = "THE SOVEREIGN ARCHITECT"
        boss.isBoss = true
        boss.isOmega = true
        boss.phase = 1
        boss.aiTimer = 0
        boss.shootCd = 1.2
        boss.slamCd = 4.2
        boss.shootAnimTimer = 0
        boss.aimAngle = math.pi
        boss.animTime = 0
        return finalizeCreature(boss, weapon, armor)
    end

    local level = levelFromTargetPower(distanceScale * Constants.GUARDIAN_POWER_MULTIPLIER * powerVariance)
    local stats = distributeTokens(level, rng)
    local weapon = ItemFactory.makeWeapon(itemSeed, 1, 1.0, false, "ranged", "gun", level, 3.0)
    local armor = ItemFactory.makeArmor(itemSeed + 23, 1, 1.0, "heavy", level, 3.8)
    local guardian = GearedCreature.new({
        x = bossSpawn.x, y = bossSpawn.y, w = 34, h = 58,
        facing = -1, level = level, stats = stats,
        weapon = weapon, armor = armor,
        baseMass = 95,
        baseHP = 125,
        baseEnergy = 115,
        baseEnergyRegen = 32,
        baseWalkSpeed = 132,
        baseJumpSpeed = 435,
        drag = 0.0004, linearDrag = 0.45, gravityScale = 1.0, restitution = 0.08,
    })
    guardian.kind = "guardian"
    guardian.name = "Vault Guardian"
    guardian.isBoss = true
    guardian.isOmega = false
    guardian.aiTimer = 0
    guardian.shootCd = 1.0
    guardian.shootAnimTimer = 0
    guardian.aimAngle = math.pi
    guardian.patrolDir = -1
    guardian.animTime = 0
    return finalizeCreature(guardian, weapon, armor)
end

function EnemySpawner.populatePlanet(world, node)
    local enemies = {}
    local rng = Random.new((node.planetSeed or 101) + 999)
    local distanceScale = EnemySpawner.hubDistanceScale(node)

    for _, marker in ipairs(world.spawnMarkers or {}) do
        enemies[#enemies + 1] = makeStandardEnemy(marker, distanceScale, rng)
    end

    if world.bossSpawn then
        enemies[#enemies + 1] = makeBossEnemy(world.bossSpawn, distanceScale, rng)
    end

    return enemies
end

return EnemySpawner
