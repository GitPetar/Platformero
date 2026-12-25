-- =============================================================================
-- ENEMY SPAWNER (v0.10.0 — HUB-DISTANCE & RANDOMIZED POWER, 3-HIT / 1s PACING)
-- Zero magic numbers: baseline equal-tier enemy EHP & DPS derive directly from
-- Constants.PLAYER_BASE_HP, TARGET_HITS_TO_KILL (3), and TARGET_HIT_INTERVAL (1s).
-- Planets further from Central Hub (0, 0) spawn stronger enemies, and every
-- individual enemy rolls randomized Power variance [0.75x .. 1.30x].
-- =============================================================================

local Constants = require("src.config.constants")
local Random = require("src.core.random")
local LootBudget = require("src.items.loot_budget")
local PlayerStats = require("src.player.player_stats")

local EnemySpawner = {}

-- Computes Power multiplier from Euclidean distance to Central Hub (0, 0).
function EnemySpawner.hubDistanceScale(node)
    local nx = (node and node.x) or 0
    local ny = (node and node.y) or 0
    local distFromHub = math.sqrt(nx * nx + ny * ny)
    return 1.0 + distFromHub * Constants.HUB_DISTANCE_POWER_SCALE
end

-- Computes exact EHP, DPS, Power = DPS * EHP, and linear Reward Units / XP.
-- Uses decoupled mitigation: DamageShare = (Pen / (Pen + Quality)) * (BaseMass / TotalMass).
local function finalizeCombatPower(enemy, attackInterval)
    enemy.maxHP = enemy.hp
    enemy.attackInterval = math.max(0.25, attackInterval or Constants.TARGET_HIT_INTERVAL)
    enemy.baseMass = enemy.baseMass or enemy.mass
    enemy.armorQuality = enemy.armorQuality or Constants.BASE_ARMOR_QUALITY
    enemy.armorRating = enemy.armorQuality * (enemy.mass / enemy.baseMass)
    enemy.penetration = enemy.penetration or Constants.BASE_PENETRATION

    local refShare = PlayerStats.damageShare(Constants.BASE_PENETRATION, enemy.armorQuality, enemy.mass, enemy.baseMass)
    enemy.ehp = enemy.maxHP / refShare
    enemy.dps = enemy.dmg / enemy.attackInterval
    enemy.power = enemy.dps * enemy.ehp
    enemy.goldPct = enemy.goldPct or 0.35
    enemy.rewardUnits = LootBudget.computeRewardUnits(enemy.power)
    enemy.xp = LootBudget.baseXpForEnemy(enemy.power, enemy.goldPct)
    return enemy
end

-- Equal-tier baseline: with equal attributes, Pen=Quality=20, TotalMass=BaseMass,
-- a fight lasts TARGET_HITS_TO_KILL (3) hits at TARGET_HIT_INTERVAL (1.0s) = 3.0s.
local function applyBalancedStats(enemy, targetPowerScale, attackInterval, hpWeight, dmgWeight)
    local statScale = math.sqrt(math.max(0.1, targetPowerScale))
    local baseShare = PlayerStats.damageShare(
        Constants.BASE_PENETRATION,
        Constants.BASE_ARMOR_QUALITY,
        Constants.PLAYER_MASS,
        Constants.PLAYER_MASS
    )
    local baseTargetEHP = Constants.PLAYER_BASE_HP / baseShare

    enemy.baseMass = enemy.baseMass or enemy.mass
    local enemyShare = PlayerStats.damageShare(Constants.BASE_PENETRATION, enemy.armorQuality, enemy.mass, enemy.baseMass)
    local mitigationFactor = 1.0 / enemyShare
    local targetEHP = baseTargetEHP * statScale * (hpWeight or 1.0)
    local targetDPS = Constants.BATTERY_BASE_POWER * statScale * (dmgWeight or 1.0)

    enemy.hp = math.max(12, math.floor((targetEHP / mitigationFactor) + 0.5))
    enemy.dmg = math.max(4, math.floor((targetDPS * attackInterval) + 0.5))
    return finalizeCombatPower(enemy, attackInterval)
end

local function makeStandardEnemy(marker, distanceScale, rng)
    local powerVariance = Constants.ENEMY_POWER_VARIANCE_MIN
        + rng:next() * (Constants.ENEMY_POWER_VARIANCE_MAX - Constants.ENEMY_POWER_VARIANCE_MIN)
    local targetPowerScale = distanceScale * powerVariance
    local qualityScale = math.pow(math.max(1, distanceScale), Constants.PROGRESSION_EXPONENT * 0.5)

    local enemy = {
        x = marker.x,
        y = marker.y,
        vx = 0,
        vy = 0,
        kind = marker.kind,
        facing = rng:next() < 0.5 and 1 or -1,
        aiTimer = rng:next() * 1.5,
        shootCd = 0.5 + rng:next() * 0.8,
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

    local attackInterval = Constants.TARGET_HIT_INTERVAL
    if marker.kind == "raider" then
        enemy.w, enemy.h = 24, 52
        enemy.speed = 118
        enemy.baseMass = 75
        enemy.mass = 75
        enemy.armorQuality = Constants.BASE_ARMOR_QUALITY * qualityScale
        enemy.penetration = math.floor(Constants.BASE_PENETRATION * qualityScale + 0.5)
        enemy.drag = 0.0005
        enemy.linearDrag = 0.35
        enemy.gravityScale = 1.0
        enemy.restitution = 0.16
        enemy.goldPct = 0.45
        attackInterval = Constants.TARGET_HIT_INTERVAL * 1.05
        return applyBalancedStats(enemy, targetPowerScale, attackInterval, 1.00, 1.00)
    elseif marker.kind == "stalker" then
        enemy.w, enemy.h = 34, 28
        enemy.speed = 158
        enemy.baseMass = 50
        enemy.mass = 50
        enemy.armorQuality = Constants.BASE_ARMOR_QUALITY * qualityScale
        enemy.penetration = math.floor((Constants.BASE_PENETRATION * 1.1) * qualityScale + 0.5)
        enemy.drag = 0.0006
        enemy.linearDrag = 0.30
        enemy.gravityScale = 1.0
        enemy.restitution = 0.22
        enemy.goldPct = 0.25
        attackInterval = Constants.TARGET_HIT_INTERVAL * 0.85
        return applyBalancedStats(enemy, targetPowerScale, attackInterval, 0.90, 1.10)
    else
        -- Lightweight flying drone (low mass -> flies far on knockback & wall slams)
        enemy.w, enemy.h = 30, 24
        enemy.speed = 105
        enemy.flying = true
        enemy.baseY = marker.y - 44
        enemy.baseMass = 25
        enemy.mass = 25
        enemy.armorQuality = Constants.BASE_ARMOR_QUALITY * qualityScale
        enemy.penetration = math.floor(Constants.BASE_PENETRATION * qualityScale + 0.5)
        enemy.drag = 0.0012
        enemy.linearDrag = 1.40
        enemy.gravityScale = 0.0
        enemy.restitution = 0.38
        enemy.goldPct = 0.35
        attackInterval = Constants.TARGET_HIT_INTERVAL * 1.15
        return applyBalancedStats(enemy, targetPowerScale, attackInterval, 0.85, 1.00)
    end
end

local function makeBossEnemy(bossSpawn, threatLevel, distanceScale, rng)
    local powerVariance = 0.90 + rng:next() * 0.25
    local qualityScale = math.pow(math.max(1, distanceScale), Constants.PROGRESSION_EXPONENT * 0.5)

    if bossSpawn.isOmega then
        local boss = {
            x = bossSpawn.x,
            y = bossSpawn.y,
            vx = 0,
            vy = 0,
            w = 68,
            h = 112,
            kind = "boss",
            name = "THE SOVEREIGN ARCHITECT",
            isBoss = true,
            isOmega = true,
            speed = 135,
            baseMass = 150,
            mass = 360,
            armorQuality = Constants.BASE_ARMOR_QUALITY * 1.2 * qualityScale,
            penetration = math.floor(Constants.BASE_PENETRATION * 1.4 * qualityScale + 0.5),
            drag = 0.0003,
            linearDrag = 0.50,
            gravityScale = 1.0,
            restitution = 0.05,
            goldPct = 0.60,
            knockbackTimer = 0,
            phase = 1,
            facing = -1,
            aiTimer = 0,
            shootCd = 1.2,
            slamCd = 4.2,
            burnTimer = 0,
            burnDps = 0,
            slowTimer = 0,
            hitFlash = 0,
            animTime = 0,
        }
        return applyBalancedStats(boss, distanceScale * Constants.OMEGA_POWER_MULTIPLIER * powerVariance, Constants.TARGET_HIT_INTERVAL * 1.1, 1.8, 0.9)
    end

    local guardian = {
        x = bossSpawn.x,
        y = bossSpawn.y,
        vx = 0,
        vy = 0,
        w = 34,
        h = 58,
        kind = "guardian",
        name = "Vault Guardian Mk." .. threatLevel,
        isBoss = true,
        isOmega = false,
        speed = 112,
        baseMass = 100,
        mass = 160,
        armorQuality = Constants.BASE_ARMOR_QUALITY * 1.1 * qualityScale,
        penetration = math.floor(Constants.BASE_PENETRATION * 1.2 * qualityScale + 0.5),
        drag = 0.0004,
        linearDrag = 0.45,
        gravityScale = 1.0,
        restitution = 0.08,
        goldPct = 0.55,
        knockbackTimer = 0,
        facing = -1,
        aiTimer = 0,
        shootCd = 1.0,
        patrolDir = -1,
        burnTimer = 0,
        burnDps = 0,
        slowTimer = 0,
        hitFlash = 0,
        animTime = 0,
    }
    return applyBalancedStats(guardian, distanceScale * Constants.GUARDIAN_POWER_MULTIPLIER * powerVariance, Constants.TARGET_HIT_INTERVAL * 1.0, 1.4, 0.95)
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
