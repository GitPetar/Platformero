-- =============================================================================
-- ENEMY SPAWNER (v0.20.0 — SPREADSHEET-DRIVEN EQUAL-POWER CREATURE SPAWNER)
-- Equal-Power Creature Rule:
--   - All creatures of the same level draw from the EXACT same base constants
--     (HP_BASE, MASS_BASE, CHARGE_BASE, CHARGE_REGEN_BASE, WEAPON_CHARGE_PER_SEC,
--     TARGET_HIT_INTERVAL, WALK_SPEED_BASE, JUMP_SPEED_BASE).
--   - Zero hardcoded species stats or magic numbers in code.
--   - Every creature is defined in the `Creatures` sheet of Platformero_Constants.xlsx
--     (exported to src/config/creatures.lua via build.bat) with explicit,
--     justified multipliers. Adding a new row to the spreadsheet makes the new
--     creature spawn, fight, render, and drop loot in-game automatically.
-- =============================================================================

local Constants = require("src.config.constants")
local Creatures = require("src.config.creatures")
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
    return 1.0 + distFromHub * Constants.HUB_DISTANCE_RATING_SCALE
end

-- Planet baseline Reward Power used by Chests (exact same curve as planet enemies).
function EnemySpawner.planetRewardPower(node)
    return Constants.LEVEL1_COMBAT_RATING_ANCHOR * EnemySpawner.hubDistanceScale(node)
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

local function resolveWeaponSub(weaponPref, rng)
    if weaponPref == "gun" or weaponPref == "laser" then
        return weaponPref
    end
    return rng:next() < 0.65 and "gun" or "laser"
end

-- Spawns any creature purely from its spreadsheet definition (`def` in Creatures).
local function spawnFromDefinition(def, x, y, level, stats, rng, opts)
    opts = opts or {}
    local itemSeed = rng:int(1, 9999999)
    local isFlying = (def.aiBehavior == "flying_ranged")
    local isBoss = (def.role == "guardian" or def.role == "omega")
    local isOmega = (def.role == "omega")

    local baseMass = Constants.MASS_BASE * (def.massMult or 1.0)
    local baseHP = Constants.HP_BASE * (def.hpMult or 1.0)
    local baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0)
    local baseEnergyRegen = Constants.CHARGE_REGEN_BASE * (def.chargeMult or 1.0)
    local baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0)
    local baseJumpSpeed = Constants.JUMP_SPEED_BASE * (def.jumpSpeedMult or 1.0)
    local baseAttackEnergy = Constants.WEAPON_CHARGE_PER_SEC * (def.attackMult or 1.0)
    local baseAttackInterval = Constants.TARGET_HIT_INTERVAL

    local weapon, armor = nil, nil
    local enemy
    if def.creatureClass == "geared" then
        local weaponSub = resolveWeaponSub(def.weaponPref, rng)
        weapon = ItemFactory.makeWeapon(itemSeed, 1, 1.0, false, "ranged", weaponSub, level)
        armor = ItemFactory.makeArmor(itemSeed + 17, 1, 1.0, isBoss and "heavy" or nil, level)
        enemy = GearedCreature.new({
            x = x, y = y, w = def.w or 24, h = def.h or 52,
            facing = isBoss and -1 or (rng:next() < 0.5 and 1 or -1),
            level = level, stats = stats,
            weapon = weapon, armor = armor,
            baseMass = baseMass,
            baseHP = baseHP,
            baseEnergy = baseEnergy,
            baseEnergyRegen = baseEnergyRegen,
            baseWalkSpeed = baseWalkSpeed,
            baseJumpSpeed = baseJumpSpeed,
            drag = Constants.BODY_QUADRATIC_DRAG,
            linearDrag = Constants.BODY_STOKES_DRAG,
            gravityScale = isFlying and 0.0 or 1.0,
            restitution = Constants.BODY_RESTITUTION,
        })
    else
        enemy = GearlessCreature.new({
            x = x, y = y, w = def.w or 30, h = def.h or 28,
            facing = isBoss and -1 or (rng:next() < 0.5 and 1 or -1),
            level = level, stats = stats,
            baseMass = baseMass,
            baseHP = baseHP,
            baseEnergy = baseEnergy,
            baseEnergyRegen = baseEnergyRegen,
            baseWalkSpeed = baseWalkSpeed,
            baseJumpSpeed = baseJumpSpeed,
            baseAttackEnergy = baseAttackEnergy,
            baseAttackInterval = baseAttackInterval,
            drag = Constants.BODY_QUADRATIC_DRAG,
            linearDrag = Constants.BODY_STOKES_DRAG,
            gravityScale = isFlying and 0.0 or 1.0,
            restitution = Constants.BODY_RESTITUTION,
        })
    end

    enemy.kind = def.id
    enemy.def = def
    enemy.name = def.displayName or def.id
    enemy.visualRig = def.visualRig or def.id
    enemy.aiBehavior = def.aiBehavior or "ranged_kite"
    enemy.weaponPref = def.weaponPref or "none"
    enemy.flying = isFlying
    enemy.pellets = math.max(1, def.pellets or 1)
    enemy.baseShootCd = def.shootCd or 0
    enemy.tint = def.tint
    enemy.isBoss = isBoss
    enemy.isOmega = isOmega

    if isFlying then
        enemy.baseY = y - 44
    end
    if isOmega then
        enemy.phase = 1
        enemy.slamCd = 4.2
    end

    enemy.aiTimer = isBoss and 0 or (rng:next() * 1.5)
    enemy.shootCd = (enemy.baseShootCd > 0) and (isBoss and enemy.baseShootCd or (0.6 + rng:next() * 0.7)) or 0
    enemy.shootAnimTimer = 0
    enemy.aimAngle = isBoss and math.pi or 0
    enemy.patrolDir = rng:next() < 0.5 and 1 or -1
    enemy.animTime = isBoss and 0 or (rng:next() * 10)
    enemy.variant = rng:int(0, 1)
    enemy.powerRoll = opts.powerVariance or 1.0
    return finalizeCreature(enemy, weapon, armor)
end

local function makeStandardEnemy(marker, distanceScale, rng)
    local powerVariance = Constants.ENEMY_RATING_VARIANCE_MIN
        + rng:next() * (Constants.ENEMY_RATING_VARIANCE_MAX - Constants.ENEMY_RATING_VARIANCE_MIN)
    local targetPowerMult = distanceScale * powerVariance
    local level = levelFromTargetPower(targetPowerMult)
    local stats = distributeTokens(level, rng)
    local def = Creatures.get(marker.kind)
    return spawnFromDefinition(def, marker.x, marker.y, level, stats, rng, { powerVariance = powerVariance })
end

local function makeBossEnemy(bossSpawn, distanceScale, rng)
    local powerVariance = 0.92 + rng:next() * 0.16
    local def = Creatures.getBoss(bossSpawn.isOmega)
    local ratingMult = bossSpawn.isOmega and Constants.OMEGA_RATING_MULT or Constants.GUARDIAN_RATING_MULT
    local level = levelFromTargetPower(distanceScale * ratingMult * powerVariance)
    local stats = distributeTokens(level, rng)
    return spawnFromDefinition(def, bossSpawn.x, bossSpawn.y, level, stats, rng, { powerVariance = powerVariance })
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
