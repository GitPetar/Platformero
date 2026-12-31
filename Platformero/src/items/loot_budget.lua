-- =============================================================================
-- LOOT BUDGET (v0.21.0 — Unified 5-Step Pareto Reward Pipeline)
-- Exact 1:1 normalized anchor: EnemyPower = RewardBudget.
-- Both Enemies and Planet-Power Chests run through settleReward():
--   Step 1: Split RewardBudget into LootBudget (lootPct) and XP (1 - lootPct).
--           Chests always use lootPct = 1.00 (0 XP).
--   Step 2: Multiply LootBudget by Uniform(0, 2 / AVG_PARETO) * Pareto(alpha).
--           With alpha = 2.0 (AVG = 2.0), E[mult] = 0.5 * 2.0 = 1.00!
--   Step 3: Spawn guaranteed rewards and deduct 50% sticker value.
--   Step 4: Draw weighted loot table entries; Gear forges at the HIGHEST
--           possible 2^(1/10) Level affordable, and Fuel drops as +X LY!
--   Step 5: Award leftover remainingBudget as Pixels.
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local LootTables = require("src.config.loot_tables")
local ItemFactory = require("src.items.item_factory")

local LootBudget = {}

function LootBudget.computeRewardUnits(power)
    return math.max(0, power or 0) * Constants.REWARD_UNITS_PER_RATING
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

-- Calculates Base XP from an enemy's normalized Power and lootPct / kind.
function LootBudget.baseXpForEnemy(power, lootPctOrKind)
    local lootPct
    if type(lootPctOrKind) == "string" then
        lootPct = LootTables.forEnemy({ kind = lootPctOrKind }).lootPct
    elseif type(lootPctOrKind) == "number" then
        lootPct = math.max(0, math.min(0.95, lootPctOrKind))
    else
        lootPct = 0.50
    end
    local units = LootBudget.computeRewardUnits(power)
    return math.max(1, math.floor(units * (1.0 - lootPct) + 0.5))
end

-- Mean-preserving jackpot roll:
--   U ~ Uniform(0, 2 / AVERAGE_PARETO_DISTRIBUTION_BONUS)
--   P ~ Pareto(1, LOOT_PARETO_ALPHA) -> E[P] = AVERAGE_PARETO_DISTRIBUTION_BONUS
--   E[U * P] = (1 / AVG) * AVG = 1.00
function LootBudget.rollParetoMultiplier(rngFn)
    local rand = rngFn or math.random
    local uUniform = rand() * Constants.LOOT_UNIFORM_ROLL_MAX
    local uPareto = math.max(1e-6, rand())
    local paretoBonus = math.pow(uPareto, -1.0 / Constants.LOOT_PARETO_ALPHA)
    return uUniform * paretoBonus
end

local function pickWeightedCategory(options)
    local total = 0
    for _, opt in ipairs(options) do
        total = total + opt.weight
    end
    if total <= 0 then
        return nil
    end
    local roll = math.random() * total
    local acc = 0
    for _, opt in ipairs(options) do
        acc = acc + opt.weight
        if roll <= acc then
            return opt.id
        end
    end
    return options[#options].id
end

local function resolveFuelDrop(spec, threat)
    local amountLY = spec.amount or math.floor(4 + math.max(1, threat or 1) * 3)
    amountLY = math.max(1, math.floor(amountLY + 0.5))
    local stickerValue = amountLY * Fuels.COST_PER_LY
    return { payload = { kind = "fuel", amount = amountLY }, value = stickerValue }
end

-- Unified 5-Step Pareto Reward Pipeline (shared by Enemies & Chests).
function LootBudget.settleReward(sourcePower, profile, threatLevel, forcedMultiplier, forcedDrops)
    local threat = math.max(1, threatLevel or 1)
    local prof = profile or LootTables.CREATURE_PROFILES.humanoid

    -- Step 1: Split Reward Budget into Loot Budget & XP (Chests use 100% Loot Budget).
    local rewardBudget = LootBudget.computeRewardUnits(sourcePower)
    local lootPct = math.max(0, math.min(1.0, prof.lootPct or 0.50))
    local lootBudget = rewardBudget * lootPct
    local xp = (lootPct >= 1.0) and 0 or math.max(1, math.floor(rewardBudget - lootBudget + 0.5))

    -- Step 2: Uniform(0, 2 / AVG_PARETO) * Pareto(alpha) jackpot roll.
    local rollMultiplier = forcedMultiplier ~= nil and math.max(0, forcedMultiplier) or LootBudget.rollParetoMultiplier()
    local rolledBudget = lootBudget * rollMultiplier
    local remainingBudget = rolledBudget

    local drops = {}
    local droppedStickerValue = 0
    local guaranteedCharge = 0

    if forcedDrops then
        for _, entry in ipairs(forcedDrops) do
            drops[#drops + 1] = entry
            local val = math.max(0, entry.value or 0)
            droppedStickerValue = droppedStickerValue + val
            guaranteedCharge = guaranteedCharge + val * Constants.LOOT_CHARGE_RATIO
        end
        remainingBudget = math.max(0, remainingBudget - guaranteedCharge)
    else
        -- Step 3: Spawn guaranteed rewards and subtract their 50% sticker charge.
        for _, spec in ipairs(prof.guaranteed or {}) do
            local entry
            if spec.kind == "fuel" or spec.kind == "tier_fuel" then
                entry = resolveFuelDrop(spec, threat)
            elseif spec.kind == "stim" then
                local amt = spec.amount or 1
                entry = { payload = { kind = "stim", amount = amt }, value = Constants.STIM_COST * amt }
            end
            if entry then
                drops[#drops + 1] = entry
                droppedStickerValue = droppedStickerValue + entry.value
                guaranteedCharge = guaranteedCharge + entry.value * Constants.LOOT_CHARGE_RATIO
            end
        end
        remainingBudget = math.max(0, remainingBudget - guaranteedCharge)

        -- Step 4: Weighted loot table draws; Gear forges at highest affordable 2^(1/10) Level,
        -- Fuel drops directly as +X LY scaled from remaining loot budget!
        local weights = prof.weights or {}
        local gearCount = 0
        local maxGear = prof.maxGearDrops or 1
        local maxDraws = prof.maxItemDraws or 2
        local minFuelCost = Fuels.COST_PER_LY
        local chargeRatio = Constants.LOOT_CHARGE_RATIO

        for _ = 1, maxDraws do
            local maxStickerAffordable = remainingBudget / chargeRatio
            local eligible = {}
            if gearCount < maxGear and maxStickerAffordable >= Constants.GEAR_BASE_VALUE and (weights.gear or 0) > 0 then
                eligible[#eligible + 1] = { id = "gear", weight = weights.gear }
            end
            if maxStickerAffordable >= minFuelCost and (weights.fuel or 0) > 0 then
                eligible[#eligible + 1] = { id = "fuel", weight = weights.fuel }
            end
            if maxStickerAffordable >= Constants.STIM_COST and (weights.stim or 0) > 0 then
                eligible[#eligible + 1] = { id = "stim", weight = weights.stim }
            end
            if #eligible == 0 then
                break
            end
            if (weights.pixels or 0) > 0 then
                eligible[#eligible + 1] = { id = "pixels", weight = weights.pixels }
            end

            local choice = pickWeightedCategory(eligible)
            if choice == "pixels" or not choice then
                break
            elseif choice == "gear" then
                local gearCat = pickWeightedCategory(LootTables.GEAR_CATEGORY_WEIGHTS) or "weapon"
                local item = ItemFactory.makeGearAtMaxBudget(math.random(1, 9999999), gearCat, maxStickerAffordable)
                if item then
                    local charge = (item.value or 0) * chargeRatio
                    drops[#drops + 1] = { payload = { kind = "item", item = item }, value = item.value or 0 }
                    droppedStickerValue = droppedStickerValue + (item.value or 0)
                    remainingBudget = math.max(0, remainingBudget - charge)
                    gearCount = gearCount + 1
                end
            elseif choice == "fuel" then
                local maxLY = math.floor(maxStickerAffordable / Fuels.COST_PER_LY)
                if maxLY >= 1 then
                    local capLY = math.min(maxLY, 4 + threat * 4)
                    local frac = 0.25 + math.random() * 0.40
                    local amountLY = math.max(1, math.min(capLY, math.floor(maxLY * frac + 0.5)))
                    local stickerVal = amountLY * Fuels.COST_PER_LY
                    drops[#drops + 1] = { payload = { kind = "fuel", amount = amountLY }, value = stickerVal }
                    droppedStickerValue = droppedStickerValue + stickerVal
                    remainingBudget = math.max(0, remainingBudget - stickerVal * chargeRatio)
                end
            elseif choice == "stim" then
                drops[#drops + 1] = { payload = { kind = "stim", amount = 1 }, value = Constants.STIM_COST }
                droppedStickerValue = droppedStickerValue + Constants.STIM_COST
                remainingBudget = math.max(0, remainingBudget - Constants.STIM_COST * chargeRatio)
            end
        end
    end

    -- Step 5: Remainder of Loot Budget is paid out as Pixels (zero loot debt).
    local totalCharge = droppedStickerValue * Constants.LOOT_CHARGE_RATIO
    local pixelsNow = math.max(0, math.floor(remainingBudget + 0.5))
    local overage = math.max(0, totalCharge - rolledBudget)

    return {
        xp = xp,
        pixelsNow = pixelsNow,
        drops = drops,
        rewardBudget = rewardBudget,
        lootBudget = lootBudget,
        rollMultiplier = rollMultiplier,
        rolledBudget = rolledBudget,
        droppedStickerValue = droppedStickerValue,
        lootCharge = totalCharge,
        overage = overage,
    }
end

function LootBudget.settleKill(enemy, threatLevel, forcedRoll, forcedDrops)
    local profile = LootTables.forEnemy(enemy)
    if enemy and enemy.goldPct ~= nil then
        -- Respect explicit test overrides for goldPct/lootPct
        profile = {
            lootPct = enemy.goldPct,
            maxGearDrops = profile.maxGearDrops,
            maxItemDraws = profile.maxItemDraws,
            guaranteed = profile.guaranteed,
            weights = profile.weights,
        }
    end
    return LootBudget.settleReward(enemy and enemy.power or Constants.LEVEL1_COMBAT_RATING_ANCHOR, profile, threatLevel, forcedRoll, forcedDrops)
end

function LootBudget.settleChest(chest, planetRewardPower, threatLevel, forcedRoll)
    local profile = LootTables.forChest(chest and chest.kind)
    local chestPower = math.max(1, planetRewardPower or Constants.LEVEL1_COMBAT_RATING_ANCHOR) * (profile.powerMult or 1.0)
    return LootBudget.settleReward(chestPower, profile, threatLevel, forcedRoll)
end

return LootBudget
