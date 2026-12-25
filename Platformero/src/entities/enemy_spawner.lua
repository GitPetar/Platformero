-- =============================================================================
-- ENEMY SPAWNER (v0.16.0 — TOKEN-LEVELED ENEMIES & NORMALIZED POWER)
-- Every enemy has an explicit `level` from its target relative Power P = 2^((L-1)/5)
-- and receives `level - 1` randomly distributed +1 Stat Tokens across
-- { vit, str, bat, acc } (identical 2^(1/10) multiplier as the player!):
--   vit -> HP
--   acc -> Crit Rating (CritChance = CR/(CR+1), CritMult = CR+2)
--   str -> Geared: carry heavy armor at speed | Gearless: naked TotalMass!
--   bat -> Geared: power higher-level weapon  | Gearless: projectile/contact DMG!
-- Naked ArmorQuality & Penetration scale by P^0.5.
-- Normalized EnemyPower = LEVEL1_POWER_ANCHOR * (DPS * EHP) / RAW_LEVEL1_POWER
--                       = RewardBudget (exact 1:1).
-- =============================================================================

local Constants = require("src.config.constants")
local Random = require("src.core.random")
local LootTables = require("src.config.loot_tables")
local LootBudget = require("src.items.loot_budget")
local ItemFactory = require("src.items.item_factory")
local PlayerStats = require("src.player.player_stats")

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

local function distributeTokens(level, rng)
    local stats = { vit = 0, str = 0, bat = 0, acc = 0 }
    local tokens = math.max(0, (level or 1) - 1)
    for _ = 1, tokens do
        local key = STAT_KEYS[rng:int(1, #STAT_KEYS)]
        stats[key] = stats[key] + 1
    end
    return stats
end

local function applyTokenScaling(enemy, targetPowerMult, attackInterval, cfg, rng)
    local pMult = math.max(0.5, targetPowerMult or 1.0)
    local level = math.max(1, math.floor(1 + 5 * (math.log(math.max(1.0, pMult)) / LOG2) + 0.5))
    local stats = distributeTokens(level, rng)

    local vitMult = PlayerStats.attributeMultiplier(stats.vit)
    local strMult = PlayerStats.attributeMultiplier(stats.str)
    local batMult = PlayerStats.attributeMultiplier(stats.bat)
    local accMult = PlayerStats.attributeMultiplier(stats.acc)
    local innateScale = math.pow(math.max(1.0, pMult), 0.5)

    enemy.level = level
    enemy.stats = stats
    enemy.critRating = math.max(0, accMult - 1.0)
    enemy.critChance = PlayerStats.critChance(enemy.critRating)
    enemy.critMult = PlayerStats.critDamageMultiplier(enemy.critRating)
    enemy.attackInterval = math.max(0.25, attackInterval or Constants.TARGET_HIT_INTERVAL)
    enemy.baseMass = cfg.baseMass
    enemy.hasGear = cfg.hasGear and true or false

    if enemy.hasGear then
        -- Geared humanoids / bosses: wear scaled virtual armor & wield scaled weapons
        local pItem = ItemFactory.powerFromLevel(level)
        local pQuarter = ItemFactory.statScaleFromPower(pItem)
        local armorMass = (cfg.armorMass or 0) * pQuarter
        enemy.mass = cfg.baseMass + armorMass
        enemy.speed = cfg.speed * math.sqrt((cfg.baseMass * strMult) / enemy.mass)
        enemy.armorQuality = Constants.BASE_ARMOR_QUALITY * (cfg.qMult or 1.0) * innateScale
        enemy.penetration = math.max(1, math.floor(Constants.BASE_PENETRATION * (cfg.penMult or 1.0) * innateScale + 0.5))
        enemy.hp = math.max(12, math.floor((Constants.PLAYER_BASE_HP + (cfg.armorHP or 0) * pQuarter) * (cfg.hpWeight or 1.0) * vitMult + 0.5))
        enemy.dmg = math.max(4, math.floor(Constants.BATTERY_BASE_POWER * enemy.attackInterval * (cfg.dmgWeight or 1.0) * pQuarter * batMult + 0.5))
    else
        -- Gearless creatures: Strength grows naked mass; Battery grows direct projectile/contact damage
        enemy.mass = cfg.baseMass * strMult
        enemy.speed = cfg.speed
        enemy.armorQuality = Constants.BASE_ARMOR_QUALITY * (cfg.qMult or 1.0) * innateScale
        enemy.penetration = math.max(1, math.floor(Constants.BASE_PENETRATION * (cfg.penMult or 1.0) * innateScale + 0.5))
        enemy.hp = math.max(12, math.floor(Constants.PLAYER_BASE_HP * (cfg.hpWeight or 1.0) * vitMult + 0.5))
        enemy.dmg = math.max(4, math.floor(Constants.BATTERY_BASE_POWER * enemy.attackInterval * (cfg.dmgWeight or 1.0) * batMult + 0.5))
    end

    enemy.maxHP = enemy.hp
    enemy.armorRating = enemy.armorQuality * (enemy.mass / enemy.baseMass)

    local refShare = PlayerStats.damageShare(Constants.BASE_PENETRATION, enemy.armorQuality, enemy.mass, enemy.baseMass)
    enemy.ehp = enemy.maxHP / refShare
    local expectedCritMult = 1.0 + enemy.critRating
    enemy.dps = (enemy.dmg * expectedCritMult) / enemy.attackInterval
    enemy.rawPower = enemy.dps * enemy.ehp
    enemy.power = Constants.LEVEL1_POWER_ANCHOR * (enemy.rawPower / Constants.RAW_LEVEL1_POWER)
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

    local enemy = {
        x = marker.x,
        y = marker.y,
        vx = 0,
        vy = 0,
        kind = marker.kind,
        facing = rng:next() < 0.5 and 1 or -1,
        aiTimer = rng:next() * 1.5,
        shootCd = 0.5 + rng:next() * 0.8,
        shootAnimTimer = 0,
        aimAngle = 0,
        patrolDir = rng:next() < 0.5 and 1 or -1,
        burnTimer = 0,
        burnDps = 0,
        slowTimer = 0,
        hitFlash = 0,
        knockbackTimer = 0,
        animTime = rng:next() * 10,
        variant = rng:int(0, 1),
        onGround = false,
        powerRoll = powerVariance,
    }

    if marker.kind == "raider" then
        enemy.w, enemy.h = 24, 52
        enemy.drag, enemy.linearDrag, enemy.gravityScale, enemy.restitution = 0.0005, 0.35, 1.0, 0.16
        return applyTokenScaling(enemy, targetPowerMult, Constants.TARGET_HIT_INTERVAL * 1.05, {
            hasGear = true, baseMass = 75, armorMass = 18, armorHP = 12, speed = 118,
            hpWeight = 1.00, dmgWeight = 1.00, qMult = 1.00, penMult = 1.00,
        }, rng)
    elseif marker.kind == "stalker" then
        enemy.w, enemy.h = 34, 28
        enemy.drag, enemy.linearDrag, enemy.gravityScale, enemy.restitution = 0.0006, 0.30, 1.0, 0.22
        return applyTokenScaling(enemy, targetPowerMult, Constants.TARGET_HIT_INTERVAL * 0.85, {
            hasGear = false, baseMass = 50, speed = 158,
            hpWeight = 0.90, dmgWeight = 1.05, qMult = 1.00, penMult = 1.10,
        }, rng)
    else
        enemy.w, enemy.h = 30, 24
        enemy.flying = true
        enemy.baseY = marker.y - 44
        enemy.drag, enemy.linearDrag, enemy.gravityScale, enemy.restitution = 0.0012, 1.40, 0.0, 0.38
        return applyTokenScaling(enemy, targetPowerMult, Constants.TARGET_HIT_INTERVAL * 1.15, {
            hasGear = false, baseMass = 25, speed = 105,
            hpWeight = 0.85, dmgWeight = 0.95, qMult = 1.00, penMult = 1.00,
        }, rng)
    end
end

local function makeBossEnemy(bossSpawn, threatLevel, distanceScale, rng)
    local powerVariance = 0.90 + rng:next() * 0.25

    if bossSpawn.isOmega then
        local boss = {
            x = bossSpawn.x, y = bossSpawn.y, vx = 0, vy = 0,
            w = 68, h = 112,
            kind = "boss", name = "THE SOVEREIGN ARCHITECT",
            isBoss = true, isOmega = true,
            drag = 0.0003, linearDrag = 0.50, gravityScale = 1.0, restitution = 0.05,
            knockbackTimer = 0, phase = 1, facing = -1,
            aiTimer = 0, shootCd = 1.2, slamCd = 4.2, shootAnimTimer = 0, aimAngle = math.pi,
            burnTimer = 0, burnDps = 0, slowTimer = 0, hitFlash = 0, animTime = 0,
        }
        return applyTokenScaling(boss, distanceScale * Constants.OMEGA_POWER_MULTIPLIER * powerVariance, Constants.TARGET_HIT_INTERVAL * 1.1, {
            hasGear = true, baseMass = 150, armorMass = 160, armorHP = 60, speed = 135,
            hpWeight = 1.60, dmgWeight = 0.90, qMult = 1.20, penMult = 1.35,
        }, rng)
    end

    local guardian = {
        x = bossSpawn.x, y = bossSpawn.y, vx = 0, vy = 0,
        w = 34, h = 58,
        kind = "guardian", name = "Vault Guardian",
        isBoss = true, isOmega = false,
        drag = 0.0004, linearDrag = 0.45, gravityScale = 1.0, restitution = 0.08,
        knockbackTimer = 0, facing = -1,
        aiTimer = 0, shootCd = 1.0, shootAnimTimer = 0, aimAngle = math.pi, patrolDir = -1,
        burnTimer = 0, burnDps = 0, slowTimer = 0, hitFlash = 0, animTime = 0,
    }
    return applyTokenScaling(guardian, distanceScale * Constants.GUARDIAN_POWER_MULTIPLIER * powerVariance, Constants.TARGET_HIT_INTERVAL * 1.0, {
        hasGear = true, baseMass = 100, armorMass = 50, armorHP = 25, speed = 112,
        hpWeight = 1.35, dmgWeight = 0.95, qMult = 1.10, penMult = 1.20,
    }, rng)
end

function EnemySpawner.populatePlanet(world, node)
    local enemies = {}
    local rng = Random.new((node.planetSeed or 101) + 999)
    local threat = math.max(1, node.threat or 1)
    local distanceScale = EnemySpawner.hubDistanceScale(node)

    for _, marker in ipairs(world.spawnMarkers or {}) do
        enemies[#enemies + 1] = makeStandardEnemy(marker, distanceScale, rng)
    end

    if world.bossSpawn then
        enemies[#enemies + 1] = makeBossEnemy(world.bossSpawn, threat, distanceScale, rng)
    end

    return enemies
end

return EnemySpawner
