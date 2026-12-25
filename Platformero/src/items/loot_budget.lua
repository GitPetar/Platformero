-- =============================================================================
-- POWER-DRIVEN LOOT BUDGET (Adapted from Epic Adventure)
-- Every enemy's total Reward Units scale linearly with Power = DPS * EHP,
-- split into Base XP (1 - goldPct) and Extra Pixels (goldPct).
-- On kill:
--   1. Roll 0%..200% on Extra Pixels (averages 100%).
--   2. Roll eligible item drops (gear, fuel, stims).
--   3. Deduct 50% of dropped items' listed sticker value from Extra Pixels.
--      pixelsNow = max(0, rolledBudget - 0.5 * droppedStickerValue) (no debt!)
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local ItemFactory = require("src.items.item_factory")

local LootBudget = {}

function LootBudget.computeRewardUnits(power)
    return math.max(0, power or 0) * Constants.REWARD_UNITS_PER_POWER
end

-- Simultaneous encounter power: (sqrt(P1) + sqrt(P2) + ...)^2.
function LootBudget.computeEncounterPower(powers)
    local rootSum = 0
    for _, p in ipairs(powers or {}) do
        if p and p > 0 then
            rootSum = rootSum + math.sqrt(p)
        end
    end
    return rootSum * rootSum
end

-- Calculates Base XP from an enemy's Power and goldPct.
function LootBudget.baseXpForEnemy(power, goldPct)
    local pct = math.max(0, math.min(0.95, goldPct or 0.35))
    local units = LootBudget.computeRewardUnits(power)
    return math.max(5, math.floor(units * (1.0 - pct) + 0.5))
end

-- Settles an enemy kill against its Power-driven loot budget.
-- Optional `forcedRoll` (0..2) and `forcedDrops` allow deterministic unit testing.
function LootBudget.settleKill(enemy, threatLevel, forcedRoll, forcedDrops)
    local threat = math.max(1, threatLevel or 1)
    local goldPct = math.max(0, math.min(0.95, enemy.goldPct or 0.35))
    local rewardUnits = LootBudget.computeRewardUnits(enemy.power or 100)
    local baseXP = math.max(5, math.floor(rewardUnits * (1.0 - goldPct) + 0.5))
    local rawPixelBudget = rewardUnits * goldPct

    local roll = forcedRoll ~= nil and forcedRoll or (math.random() * 2.0)
    local rolledBudget = rawPixelBudget * math.max(0, roll)

    local drops = forcedDrops
    if not drops then
        drops = {}
        if enemy.isOmega then
            local omegaWeapon = ItemFactory.makeWeapon(math.random(1, 999999), 5, 5)
            drops[#drops + 1] = { payload = { kind = "item", item = omegaWeapon }, value = omegaWeapon.value or 0 }
            drops[#drops + 1] = { payload = { kind = "fuel", fuelId = "antimatter" }, value = Fuels.BY_ID.antimatter.cost }
        elseif enemy.isBoss then
            local rarity = math.min(5, math.max(3, threat))
            local bossWeapon = ItemFactory.makeWeapon(math.random(1, 999999), threat, rarity)
            local fuelId = threat >= 3 and "antimatter" or "refined"
            drops[#drops + 1] = { payload = { kind = "item", item = bossWeapon }, value = bossWeapon.value or 0 }
            drops[#drops + 1] = { payload = { kind = "fuel", fuelId = fuelId }, value = Fuels.BY_ID[fuelId].cost }
        else
            local itemRoll = math.random()
            if itemRoll < 0.20 then
                local gear = ItemFactory.rollRandomGear(math.random(1, 999999), threat)
                drops[#drops + 1] = { payload = { kind = "item", item = gear }, value = gear.value or 0 }
            elseif itemRoll < 0.38 then
                local fuelId = (threat >= 4 and math.random() < 0.35) and "antimatter"
                    or ((threat >= 2 and math.random() < 0.55) and "refined" or "crude")
                drops[#drops + 1] = { payload = { kind = "fuel", fuelId = fuelId }, value = Fuels.BY_ID[fuelId].cost }
            elseif itemRoll < 0.52 then
                drops[#drops + 1] = { payload = { kind = "stim", amount = 1 }, value = Constants.STIM_COST }
            end
        end
    end

    local droppedStickerValue = 0
    for _, entry in ipairs(drops) do
        droppedStickerValue = droppedStickerValue + math.max(0, entry.value or 0)
    end

    local lootCharge = droppedStickerValue * Constants.LOOT_CHARGE_RATIO
    local pixelsNow = math.max(0, math.floor(rolledBudget - lootCharge + 0.5))
    local overage = math.max(0, lootCharge - rolledBudget)

    return {
        xp = baseXP,
        pixelsNow = pixelsNow,
        drops = drops,
        rolledBudget = rolledBudget,
        droppedStickerValue = droppedStickerValue,
        lootCharge = lootCharge,
        overage = overage,
    }
end

return LootBudget
