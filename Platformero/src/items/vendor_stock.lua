-- =============================================================================
-- BUDGET-STOCKED HUB VENDOR (Adapted from Epic Adventure)
-- Each Hub persists its own shop stock in gameState.vendorStocks[hubKey],
-- generated from a sticker budget using weighted category draws & per-category
-- caps. Opening the shop never rerolls stock; items sell at 100% sticker.
-- =============================================================================

local Constants = require("src.config.constants")
local Random = require("src.core.random")
local ItemFactory = require("src.items.item_factory")
local Inventory = require("src.items.inventory")

local VendorStock = {}

local CATEGORIES = {
    { id = "weapon",  weight = 4, cap = 3 },
    { id = "armor",   weight = 3, cap = 3 },
    { id = "grapple", weight = 2, cap = 2 },
    { id = "tech",    weight = 1, cap = 1 },
}

local function hashKey(str)
    local h = 2166136261
    for i = 1, #str do
        h = (h * 16777619 + string.byte(str, i)) % 2147483647
    end
    return h
end

local function rollItemForCategory(catId, seed, threat)
    if catId == "weapon" then
        return ItemFactory.makeWeapon(seed, threat, nil, false)
    elseif catId == "armor" then
        return ItemFactory.makeArmor(seed, threat, nil)
    elseif catId == "grapple" then
        return ItemFactory.makeGrappleHook(seed, threat, nil, false)
    else
        return ItemFactory.makeTech(seed, threat, nil)
    end
end

-- Generates a shop inventory bounded strictly by `budget` (sticker pixels).
function VendorStock.generateStock(seed, threatLevel, budgetOverride)
    local threat = math.max(1, math.min(5, threatLevel or 1))
    local budget = budgetOverride or math.floor(Constants.VENDOR_BASE_BUDGET * math.pow(threat, Constants.PROGRESSION_EXPONENT) + 0.5)
    local remaining = budget
    local rng = Random.new(seed or 404)
    local counts = { weapon = 0, armor = 0, grapple = 0, tech = 0 }
    local items = {}

    for _ = 1, 24 do
        -- Build eligible categories under cap
        local totalWeight = 0
        local eligible = {}
        for _, cat in ipairs(CATEGORIES) do
            if counts[cat.id] < cat.cap then
                eligible[#eligible + 1] = cat
                totalWeight = totalWeight + cat.weight
            end
        end
        if totalWeight <= 0 or remaining < 55 then
            break
        end

        -- Weighted draw
        local pickRoll = rng:next() * totalWeight
        local chosen = eligible[#eligible]
        local acc = 0
        for _, cat in ipairs(eligible) do
            acc = acc + cat.weight
            if pickRoll <= acc then
                chosen = cat
                break
            end
        end

        local itemSeed = rng:int(1, 9999999)
        local candidate = rollItemForCategory(chosen.id, itemSeed, threat)
        local sticker = math.max(1, candidate.value or 60)

        if sticker <= remaining then
            items[#items + 1] = candidate
            counts[chosen.id] = counts[chosen.id] + 1
            remaining = remaining - sticker
        else
            -- One retry at rarity 1 so tight remainders can still stock an affordable piece
            local fallback = chosen.id == "weapon" and ItemFactory.makeWeapon(itemSeed + 1, 1, 1, false)
                or (chosen.id == "armor" and ItemFactory.makeArmor(itemSeed + 1, 1, 1)
                or (chosen.id == "grapple" and ItemFactory.makeGrappleHook(itemSeed + 1, 1, 1, false)
                or ItemFactory.makeTech(itemSeed + 1, 1, 1)))
            local fbSticker = math.max(1, fallback.value or 60)
            if fbSticker <= remaining then
                items[#items + 1] = fallback
                counts[chosen.id] = counts[chosen.id] + 1
                remaining = remaining - fbSticker
            else
                counts[chosen.id] = chosen.cap -- Mark category unpayable for this remainder
            end
        end
    end

    return {
        budget = budget,
        remainder = remaining,
        threat = threat,
        restockCount = 0,
        items = items,
    }
end

function VendorStock.getOrCreateStock(gameState, hubKey, threatLevel)
    gameState.vendorStocks = gameState.vendorStocks or {}
    local key = hubKey or "0,0"
    if not gameState.vendorStocks[key] then
        local seed = (gameState.seed or 1234) + hashKey(key)
        gameState.vendorStocks[key] = VendorStock.generateStock(seed, threatLevel or 1)
    end
    return gameState.vendorStocks[key]
end

function VendorStock.restock(gameState, hubKey, threatLevel)
    gameState.vendorStocks = gameState.vendorStocks or {}
    local key = hubKey or "0,0"
    local prev = gameState.vendorStocks[key]
    local nextCount = (prev and prev.restockCount or 0) + 1
    local seed = (gameState.seed or 1234) + hashKey(key) + nextCount * 7919
    local fresh = VendorStock.generateStock(seed, threatLevel or 1)
    fresh.restockCount = nextCount
    gameState.vendorStocks[key] = fresh
    return fresh
end

function VendorStock.buyItem(gameState, hubKey, itemIndex)
    local stock = gameState.vendorStocks and gameState.vendorStocks[hubKey or "0,0"]
    if not stock or not stock.items or not stock.items[itemIndex] then
        return false, "Item no longer in stock."
    end
    local item = stock.items[itemIndex]
    local price = math.max(1, item.value or 50)
    if gameState.pixels < price then
        return false, "Not enough Pixels!"
    end
    local ok, err = Inventory.tryAddToBackpack(gameState, { kind = "item", item = item })
    if not ok then
        return false, err
    end
    gameState.pixels = gameState.pixels - price
    table.remove(stock.items, itemIndex)
    return true, item
end

return VendorStock
