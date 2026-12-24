-- Player backpack bulk math, adding items, equipping gear, and storing gear.
local Fuels = require("src.config.fuels")
local Constants = require("src.config.constants")

local Inventory = {}

function Inventory.entryBulk(entry)
    if entry.kind == "item" then
        return entry.item.bulk or 1
    elseif entry.kind == "fuel" then
        local fuelDef = Fuels.BY_ID[entry.fuelId]
        return fuelDef and fuelDef.bulk or 1
    end
    return 1
end

function Inventory.backpackUsedBulk(gameState)
    local totalBulk = 0
    for _, entry in ipairs(gameState.backpack) do
        totalBulk = totalBulk + Inventory.entryBulk(entry)
    end
    return totalBulk
end

function Inventory.tryAddToBackpack(gameState, entry)
    local itemBulk = Inventory.entryBulk(entry)
    local usedBulk = Inventory.backpackUsedBulk(gameState)
    if usedBulk + itemBulk > gameState.maxBackpackBulk then
        return false, "Backpack full (" .. usedBulk .. "/" .. gameState.maxBackpackBulk .. " Bulk)"
    end
    gameState.backpack[#gameState.backpack + 1] = entry
    return true
end

-- Equips an item at backpackIndex into its matching slot (weapon, armor, tech, or grapple).
function Inventory.equipFromBackpack(gameState, player, backpackIndex, recalcStatsFn)
    local entry = gameState.backpack[backpackIndex]
    if not entry or entry.kind ~= "item" then
        return false
    end

    local item = entry.item
    table.remove(gameState.backpack, backpackIndex)

    if item.slotType == "weapon" then
        local targetSlot = gameState.maxWeaponSlots == 1 and 1 or player.activeSlot
        local previousWeapon = gameState.weaponSlots[targetSlot]
        gameState.weaponSlots[targetSlot] = item
        if previousWeapon and not previousWeapon.isLoaner then
            gameState.backpack[#gameState.backpack + 1] = { kind = "item", item = previousWeapon }
        end
        if gameState.location == "planet" then
            player.swapTimer = Constants.WEAPON_SWAP_DURATION
            player.pendingSlot = targetSlot
        end
    else
        local slotName = item.slotType -- "armor", "tech", or "grapple"
        local previousItem = gameState.equipped[slotName]
        gameState.equipped[slotName] = item
        if previousItem and not previousItem.isLoaner then
            gameState.backpack[#gameState.backpack + 1] = { kind = "item", item = previousItem }
        end
        if recalcStatsFn then
            recalcStatsFn(gameState, player)
        end
    end

    return true
end

-- Moves an equipped armor/tech/grapple item back into the backpack.
function Inventory.unequipSlotToBackpack(gameState, player, slotName, recalcStatsFn)
    local item = gameState.equipped[slotName]
    if not item then
        return false, "Slot is already empty."
    end
    if item.isLoaner then
        gameState.equipped[slotName] = nil
        if recalcStatsFn then recalcStatsFn(gameState, player) end
        return true
    end
    local ok, err = Inventory.tryAddToBackpack(gameState, { kind = "item", item = item })
    if not ok then
        return false, err
    end
    gameState.equipped[slotName] = nil
    if recalcStatsFn then
        recalcStatsFn(gameState, player)
    end
    return true
end

return Inventory
