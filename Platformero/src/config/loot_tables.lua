-- =============================================================================
-- LOOT TABLES & REWARD PROFILES (5-Step Pareto Pipeline)
-- Declarative split (% Loot vs % XP), guaranteed drops, weighted table draws,
-- and max gear drop caps for every enemy archetype and chest kind.
-- =============================================================================

local Constants = require("src.config.constants")

local LootTables = {}

LootTables.CREATURE_PROFILES = {
    stalker = {
        lootPct = 0.25,
        maxGearDrops = 1,
        maxItemDraws = 2,
        guaranteed = {},
        weights = { stim = 65, fuel = 15, gear = 20, pixels = 40 },
    },
    drone = {
        lootPct = 0.40,
        maxGearDrops = 1,
        maxItemDraws = 2,
        guaranteed = {},
        weights = { fuel = 55, gear = 25, stim = 20, pixels = 40 },
    },
    bomber_probe = {
        lootPct = 0.40,
        maxGearDrops = 1,
        maxItemDraws = 2,
        guaranteed = {},
        weights = { fuel = 55, gear = 25, stim = 20, pixels = 40 },
    },
    humanoid = {
        lootPct = 0.50,
        maxGearDrops = 1,
        maxItemDraws = 2,
        guaranteed = {},
        weights = { gear = 60, fuel = 20, stim = 20, pixels = 35 },
    },
    guardian = {
        lootPct = 0.60,
        maxGearDrops = 2,
        maxItemDraws = 3,
        guaranteed = { { kind = "tier_fuel" } },
        weights = { gear = 80, fuel = 10, stim = 10, pixels = 25 },
    },
    boss = {
        lootPct = 0.75,
        maxGearDrops = 3,
        maxItemDraws = 4,
        guaranteed = { { kind = "fuel", amount = 25 } },
        weights = { gear = 90, fuel = 5, stim = 5, pixels = 15 },
    },
}

LootTables.CHEST_PROFILES = {
    supply = {
        lootPct = 1.00,
        powerMult = Constants.CHEST_SUPPLY_RATING_MULT,
        maxGearDrops = 1,
        maxItemDraws = 2,
        guaranteed = {},
        weights = { gear = 55, fuel = 25, stim = 20, pixels = 30 },
    },
    vault = {
        lootPct = 1.00,
        powerMult = Constants.CHEST_VAULT_RATING_MULT,
        maxGearDrops = 2,
        maxItemDraws = 3,
        guaranteed = { { kind = "stim", amount = 1 } },
        weights = { gear = 75, fuel = 15, stim = 10, pixels = 20 },
    },
    boss = {
        lootPct = 1.00,
        powerMult = Constants.CHEST_BOSS_RATING_MULT,
        maxGearDrops = 2,
        maxItemDraws = 3,
        guaranteed = { { kind = "tier_fuel" }, { kind = "stim", amount = 1 } },
        weights = { gear = 85, fuel = 10, stim = 5, pixels = 15 },
    },
}

LootTables.GEAR_CATEGORY_WEIGHTS = {
    { id = "weapon",  weight = 56 },
    { id = "armor",   weight = 28 },
    { id = "grapple", weight = 16 },
}

function LootTables.forEnemy(enemy)
    if enemy and enemy.isOmega then
        return LootTables.CREATURE_PROFILES.boss
    elseif enemy and enemy.isBoss then
        return LootTables.CREATURE_PROFILES.guardian
    end
    local kind = enemy and enemy.kind or "humanoid"
    if kind == "raider" then kind = "humanoid" end
    return LootTables.CREATURE_PROFILES[kind] or LootTables.CREATURE_PROFILES.humanoid
end

function LootTables.forChest(chestKind)
    return LootTables.CHEST_PROFILES[chestKind or "supply"] or LootTables.CHEST_PROFILES.supply
end

return LootTables
