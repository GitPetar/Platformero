-- =============================================================================
-- ENEMY SPAWNER (v0.27.2 — PURE-LUA DATA-DRIVEN EQUAL-POWER CREATURE SPAWNER)
-- Equal-Power Creature Rule:
--   - All creatures of the same level draw from the EXACT same base constants
--     (HP_BASE, MASS_BASE, CHARGE_BASE, CHARGE_REGEN_BASE, WEAPON_CHARGE_PER_SEC,
--     TARGET_HIT_INTERVAL, WALK_SPEED_BASE, JUMP_SPEED_BASE).
--   - Zero hardcoded species stats or magic numbers in code.
--   - Every creature is defined in `src/config/creatures.lua` (pure Lua, zero
--     build step) with explicit, justified multipliers. Adding an entry to
--     `Creatures.LIST` makes it spawn, fight, render, and drop loot automatically.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local WorldGrid = require("src.world.world_grid")
local Creatures = require("src.config.creatures")
local Random = require("src.core.random")
local LootTables = require("src.config.loot_tables")
local LootBudget = require("src.items.loot_budget")
local ItemFactory = require("src.items.item_factory")
local ItemsData = require("src.config.items_data")
local CreatureMod = require("src.entities.creature")
local AIBrain = require("src.entities.ai_brain")

local GearedCreature = CreatureMod.GearedCreature
local GearlessCreature = CreatureMod.GearlessCreature

local EnemySpawner = {}

local LOG2 = math.log(2)
local STAT_KEYS = { "vit", "str", "bat", "acc" }
local NEG_STAT_KEYS = { "vit", "str", "bat" }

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
    local pMult = math.max(1e-4, targetPowerMult or 1.0)
    return math.floor(1 + 5 * (math.log(pMult) / LOG2) + 0.5)
end

local function distributeTokens(level, rng)
    local stats = { vit = 0, str = 0, bat = 0, acc = 0 }
    local tokens = (level or 1) - 1
    if tokens > 0 then
        for _ = 1, tokens do
            local key = STAT_KEYS[rng:int(1, #STAT_KEYS)]
            stats[key] = stats[key] + 1
        end
    elseif tokens < 0 then
        for _ = 1, -tokens do
            local key = NEG_STAT_KEYS[rng:int(1, #NEG_STAT_KEYS)]
            stats[key] = stats[key] - 1
        end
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
    if weaponPref == "laser" then
        return "plasma"
    end
    if weaponPref and weaponPref ~= "mixed" and weaponPref ~= "none" then
        for i = 1, #ItemsData.RANGED_TYPES do
            if ItemsData.RANGED_TYPES[i].sub == weaponPref then
                return weaponPref
            end
        end
    end
    local idx = rng:int(1, #ItemsData.RANGED_TYPES)
    return ItemsData.RANGED_TYPES[idx].sub
end

-- Ensures geared creatures never spawn with a weapon whose per-shot Charge exceeds 90% of their suit Charge pool.
local function ensureAffordableWeapon(actor, weapon, armor, itemSeed, fallbackSub, level)
    local cap = (actor.maxEnergy or Constants.CHARGE_BASE) * 0.90
    if not weapon or weapon.continuous or (weapon.energy or 0) <= cap then
        return weapon
    end
    local wSub = weapon.sub or fallbackSub or "gun"
    for attempt = 1, 16 do
        local cand = ItemFactory.makeWeapon(itemSeed + attempt * 37, 1, 1.0, false, "ranged", wSub, level)
        if (cand.energy or 0) <= cap then
            return cand
        end
    end
    local baseLvl = level or 1
    local startLvl = baseLvl - 1
    for tryLvl = startLvl, baseLvl - 8, -1 do
        local cand = ItemFactory.makeWeapon(itemSeed + 777 + tryLvl, 1, 1.0, false, "ranged", wSub, tryLvl, Constants.GEAR_RANDOM_ROLL_MEAN)
        if (cand.energy or 0) <= cap then
            return cand
        end
    end
    return ItemFactory.makeWeapon(itemSeed + 777, 1, 1.0, false, "ranged", wSub, math.min(1, baseLvl), Constants.GEAR_RANDOM_ROLL_MEAN)
end

-- Spawns any creature purely from its data definition (`def` in src/config/creatures.lua).
local function spawnFromDefinition(def, x, y, level, stats, rng, opts)
    opts = opts or {}
    local itemSeed = rng:int(1, 9999999)
    local isFlying = (def.aiBehavior == "flying_ranged" or def.aiBehavior == "flying_bomber")
    local isBoss = (def.role == "guardian" or def.role == "omega")
    local isOmega = (def.role == "omega")

    local baseMass = Constants.MASS_BASE * (def.massMult or 1.0)
    local baseHP = Constants.HP_BASE * (def.hpMult or 1.0)
    local baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0)
    local baseEnergyRegen = Constants.CHARGE_REGEN_BASE * (def.chargeMult or 1.0)
    local baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0)
    local baseJumpSpeed = Constants.JUMP_SPEED_BASE * ((def.jumpSpeedMult ~= nil) and def.jumpSpeedMult or 1.0)
    local baseAttackEnergy = Constants.WEAPON_CHARGE_PER_SEC * (def.attackMult or 1.0)
    local baseAttackInterval = Constants.TARGET_HIT_INTERVAL

    local weapon, armor = nil, nil
    local tags = def.tags or {
        humanoid = (def.creatureClass == "geared"),
        canWalk = not isFlying,
        canJump = not isFlying,
        canFly = isFlying,
        canCrouch = (def.creatureClass == "geared" and not isBoss),
        isBoss = isBoss,
    }
    local aiProfile = opts.aiProfile or def.aiProfile or (def.id == "humanoid" and "raider" or def.id)
    local brain = AIBrain.new(aiProfile)
    local enemy
    if def.creatureClass == "geared" then
        local weaponSub = resolveWeaponSub(def.weaponPref, rng)
        weapon = ItemFactory.makeWeapon(itemSeed, 1, 1.0, false, "ranged", weaponSub, level)
        armor = (level >= 1) and ItemFactory.makeArmor(itemSeed + 17, 1, 1.0, isBoss and "heavy" or nil, level) or nil
        enemy = GearedCreature.new({
            x = x, y = y, w = def.w or 24, h = def.h or 52,
            faction = def.faction or Factions.ID.HOSTILE,
            tags = tags,
            components = def.components,
            brain = brain,
            facing = isBoss and -1 or (rng:next() < 0.5 and 1 or -1),
            level = level, stats = stats,
            weapon = weapon, armor = armor,
            baseMass = baseMass,
            baseHP = baseHP,
            baseEnergy = baseEnergy,
            baseEnergyRegen = baseEnergyRegen,
            baseWalkSpeed = baseWalkSpeed,
            baseJumpSpeed = baseJumpSpeed,
            groundAccelMult = def.groundAccelMult or 1.0,
            drag = Constants.BODY_QUADRATIC_DRAG,
            linearDrag = Constants.BODY_STOKES_DRAG,
            gravityScale = 1.0,
            restitution = Constants.BODY_RESTITUTION,
        })
    else
        enemy = GearlessCreature.new({
            x = x, y = y, w = def.w or 30, h = def.h or 28,
            faction = def.faction or Factions.ID.HOSTILE,
            tags = tags,
            components = def.components,
            brain = brain,
            facing = isBoss and -1 or (rng:next() < 0.5 and 1 or -1),
            level = level, stats = stats,
            baseMass = baseMass,
            baseHP = baseHP,
            baseEnergy = baseEnergy,
            baseEnergyRegen = baseEnergyRegen,
            baseWalkSpeed = baseWalkSpeed,
            baseJumpSpeed = baseJumpSpeed,
            groundAccelMult = def.groundAccelMult or 1.0,
            baseAttackEnergy = baseAttackEnergy,
            baseAttackInterval = baseAttackInterval,
            drag = Constants.BODY_QUADRATIC_DRAG,
            linearDrag = Constants.BODY_STOKES_DRAG,
            gravityScale = 1.0,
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
    if isFlying then
        local fuelMax = Constants.FLY_FUEL_MAX * (def.fuelMult or 1.0)
        enemy.maxFuel = fuelMax
        enemy.fuel = fuelMax
        enemy.refueling = false
        enemy.thrustX = 0
        enemy.thrustY = 0
    end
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
    enemy = finalizeCreature(enemy, weapon, armor)
    -- Ensure geared enemies never spawn with a weapon whose per-shot Charge exceeds their suit Charge pool
    if weapon and (weapon.energy or 0) > enemy.maxEnergy * 0.90 then
        weapon = ensureAffordableWeapon(enemy, weapon, armor, itemSeed, weapon.sub or "gun", level)
        enemy = finalizeCreature(enemy, weapon, armor)
    end
    return enemy
end

local function makeStandardEnemy(marker, distanceScale, rng)
    local powerVariance = Constants.CREATURE_RATING_VARIANCE_MIN
        + rng:next() * (Constants.CREATURE_RATING_VARIANCE_MAX - Constants.CREATURE_RATING_VARIANCE_MIN)
    local targetPowerMult = distanceScale * powerVariance
    local level = (marker.levelOverride ~= nil) and marker.levelOverride or (levelFromTargetPower(targetPowerMult) + Constants.CREATURE_LEVEL_OFFSET)
    local stats = distributeTokens(level, rng)
    local def = Creatures.get(marker.kind)
    local enemy = spawnFromDefinition(def, marker.x, marker.y, level, stats, rng, { powerVariance = powerVariance })
    enemy._spawnMarker = marker
    return enemy
end

local function makeBossEnemy(bossSpawn, distanceScale, rng)
    local powerVariance = 0.92 + rng:next() * 0.16
    local def = Creatures.getBoss(bossSpawn.isOmega)
    local ratingMult = bossSpawn.isOmega and Constants.OMEGA_RATING_MULT or Constants.GUARDIAN_RATING_MULT
    local level = (bossSpawn.levelOverride ~= nil) and bossSpawn.levelOverride or (levelFromTargetPower(distanceScale * ratingMult * powerVariance) + Constants.CREATURE_LEVEL_OFFSET)
    local stats = distributeTokens(level, rng)
    local boss = spawnFromDefinition(def, bossSpawn.x, bossSpawn.y, level, stats, rng, { powerVariance = powerVariance })
    boss._bossSpawn = bossSpawn
    return boss
end

-- Spawns a stationary (spring-post) or moving-rail shooting target dummy with live DPS telemetry.
function EnemySpawner.spawnTargetDummy(spec)
    if not spec then return nil end
    local level = spec.level or 3
    local armor = nil
    if spec.armorLevel then
        armor = ItemFactory.makeArmor((spec.seed or 9950) + 17, 1, 1.0, "heavy", spec.armorLevel, 3.0)
    end
    local isPatrol = (spec.mode == "patrol")
    local dummy = GearedCreature.new({
        x = spec.x,
        y = spec.y,
        w = spec.w or 28,
        h = spec.h or 48,
        faction = Factions.ID.HOSTILE,
        tags = { canWalk = isPatrol, canJump = false },
        brain = nil,
        facing = -1,
        level = level,
        stats = { vit = 0, str = 0, bat = 0, acc = 0 },
        weapon = nil,
        armor = armor,
        baseMass = Constants.MASS_BASE,
        baseHP = spec.hp or 300,
        baseEnergy = Constants.CHARGE_BASE,
        baseEnergyRegen = Constants.CHARGE_REGEN_BASE,
        baseWalkSpeed = spec.patrolSpeed or 130,
        baseJumpSpeed = 0,
        drag = Constants.BODY_QUADRATIC_DRAG,
        linearDrag = Constants.BODY_STOKES_DRAG,
        gravityScale = 1.0,
        restitution = Constants.BODY_RESTITUTION,
    })
    dummy:recalculateStats(nil, armor)
    dummy.hp = dummy.maxHP
    dummy.energy = dummy.maxEnergy
    dummy.isTargetDummy = true
    dummy.kind = "target_dummy"
    dummy.name = spec.label or "TARGET"
    dummy.dummyMode = spec.mode or "post"
    dummy.dummyLabel = spec.label or "TARGET"
    dummy.anchorX = spec.x
    dummy.anchorY = spec.y
    dummy.minX = spec.minX
    dummy.maxX = spec.maxX
    dummy.patrolSpeed = spec.patrolSpeed or 130
    dummy.patrolDir = 1
    dummy._targetSpec = spec
    dummy._dpsHits = {}
    dummy._dpsClock = 0
    dummy._lastHitDmg = 0
    dummy._liveDps = 0
    dummy._idleRepairTimer = 0
    dummy._hitWobble = 0
    dummy.animTime = 0
    return dummy
end

-- Spawns a single friendly Corporate Security Guard (inherits Humanoid bucket + post_regeneration + Guard AI).
function EnemySpawner.spawnSingleGuard(world, x, y, guardLevel, seed, side)
    local rng = Random.new(seed or 7711)
    side = side or 1
    local def = Creatures.get("guard")
    local itemSeed = rng:int(1, 9999999)
    local stats = distributeTokens(guardLevel, rng)
    local weaponSub = ItemsData.RANGED_TYPES[rng:int(1, #ItemsData.RANGED_TYPES)].sub
    local weapon = ItemFactory.makeWeapon(itemSeed, 1, 1.0, false, "ranged", weaponSub, guardLevel)
    local armor = ItemFactory.makeArmor(itemSeed + 17, 1, 1.0, nil, guardLevel)
    local grapple = ItemFactory.makeGrappleHook(itemSeed + 31, 1, 1.0, false, nil, guardLevel)
    local pack = ItemFactory.makePack(itemSeed + 47, 1, 1.0, false, nil, guardLevel)

    local guard = GearedCreature.new({
        x = x, y = y, w = def.w or 24, h = def.h or 52,
        faction = def.faction or Factions.ID.CORPORATE,
        tags = def.tags or { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
        components = def.components,
        brain = AIBrain.new(def.aiProfile or "guard"),
        facing = side,
        level = guardLevel,
        stats = stats,
        weapon = weapon,
        armor = armor,
        grapple = grapple,
        pack = pack,
        baseMass = Constants.MASS_BASE * (def.massMult or 1.0),
        baseHP = Constants.HP_BASE * (def.hpMult or 1.0),
        baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0),
        baseEnergyRegen = Constants.CHARGE_REGEN_BASE * (def.chargeMult or 1.0),
        baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0),
        baseJumpSpeed = Constants.JUMP_SPEED_BASE * (def.jumpSpeedMult or 1.0),
        groundAccelMult = def.groundAccelMult or 1.0,
        drag = Constants.BODY_QUADRATIC_DRAG,
        linearDrag = Constants.BODY_STOKES_DRAG,
        gravityScale = 1.0,
        restitution = Constants.BODY_RESTITUTION,
    })
    guard:recalculateStats(weapon, armor)
    -- Ensure landing guards never spawn with a weapon whose per-shot Charge exceeds their suit Charge pool
    if weapon and not weapon.continuous and (weapon.energy or 0) > guard.maxEnergy * 0.90 then
        weapon = ensureAffordableWeapon(guard, weapon, armor, itemSeed, weapon.sub or weaponSub, guardLevel)
        guard.weapon = weapon
        guard:recalculateStats(weapon, armor)
    end
    guard.hp = guard.maxHP
    guard.energy = guard.maxEnergy
    guard.kind = def.id
    guard.def = def
    guard.visualRig = def.visualRig
    guard.isGuard = true
    guard.name = "Security Guard"
    guard.grapple = grapple
    guard.pack = pack
    guard.postX = x
    guard.postY = y
    guard.leashPost = { x = x, y = y, range = Constants.GUARD_LEASH_RANGE * (def.leashRangeMult or 1.0) }
    guard.postFacing = side
    guard.aimAngle = side == 1 and 0 or math.pi
    guard.shootCd = 0.25 + rng:next() * 0.25
    guard.shootAnimTimer = 0
    guard.hitFlash = 0
    guard.slowTimer = 0
    guard.animTime = rng:next() * 6
    guard.tint = { 0.38, 0.88, 1.0 }
    return guard
end

-- Respawns a single persistent-zone creature, target dummy, or boss from its original spawn marker.
function EnemySpawner.respawnFromMarker(world, node, entry)
    if not entry then return nil end
    if entry.targetSpec then
        return EnemySpawner.spawnTargetDummy(entry.targetSpec)
    end
    local seed = ((node and node.planetSeed) or 101) + (entry.respawnCount or 1) * 7919
    local rng = Random.new(seed)
    local distanceScale = EnemySpawner.hubDistanceScale(node)
    if entry.bossSpawn then
        return makeBossEnemy(entry.bossSpawn, distanceScale, rng)
    elseif entry.marker then
        return makeStandardEnemy(entry.marker, distanceScale, rng)
    end
    return nil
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

    for _, spec in ipairs(world.targetDummies or {}) do
        enemies[#enemies + 1] = EnemySpawner.spawnTargetDummy(spec)
    end

    return enemies
end


function EnemySpawner.spawnLandingGuards(world, node)
    local guards = {}
    if not world or not world.portals or #world.portals == 0 then
        return guards
    end
    local startPortal = world.portals[1]
    local distanceScale = EnemySpawner.hubDistanceScale(node)
    local planetLevel = math.max(1, levelFromTargetPower(distanceScale))
    local guardLevel = planetLevel + Constants.GUARD_LEVEL_BONUS
    local baseSeed = (node and node.planetSeed or 1234) + 7711

    for idx = 1, Constants.GUARD_COUNT do
        local side = (idx % 2 == 1) and -1 or 1
        local gx = WorldGrid.wrapPixelX(startPortal.x + side * Constants.GUARD_POST_OFFSET_X, world)
        local gy = startPortal.y
        guards[#guards + 1] = EnemySpawner.spawnSingleGuard(world, gx, gy, guardLevel, baseSeed + idx * 1009, side)
    end

    return guards
end

return EnemySpawner
