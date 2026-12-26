-- Player backpack encumbrance (mass), adding items (unlimited slots), equipping, and storing gear.
local Constants = require("src.config.constants")

local Inventory = {}

-- Physical mass (kg) of any backpack entry. Every item carries mass.
function Inventory.entryMass(entry)
    if not entry or entry.kind ~= "item" or not entry.item then
        return 0
    end
    local item = entry.item
    if item.mass and item.mass > 0 then
        return item.mass
    end
    return math.max(0.5, (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK)
end

-- Total carried backpack mass (kg). Adds to player physics mass (slowing movement/jumps),
-- but NEVER increases Armor Rating (AR).
function Inventory.backpackMass(gameState)
    local totalMass = 0
    for _, entry in ipairs((gameState and gameState.backpack) or {}) do
        totalMass = totalMass + Inventory.entryMass(entry)
    end
    return totalMass
end

-- Unlimited backpack slots: encumbrance mass is the natural physical limit.
function Inventory.tryAddToBackpack(gameState, entry, player, recalcStatsFn)
    gameState.backpack[#gameState.backpack + 1] = entry
    if recalcStatsFn and player then
        recalcStatsFn(gameState, player)
    end
    return true
end

-- Equips an item at backpackIndex into its matching slot (weapon, armor, or grapple).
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
        local slotName = item.slotType -- "armor" or "grapple"
        local previousItem = gameState.equipped[slotName]
        gameState.equipped[slotName] = item
        if previousItem and not previousItem.isLoaner then
            gameState.backpack[#gameState.backpack + 1] = { kind = "item", item = previousItem }
        end
    end

    if recalcStatsFn then
        recalcStatsFn(gameState, player)
    end
    return true
end

-- Moves an equipped armor/grapple item back into the backpack (recalculates encumbrance & AR).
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
    Inventory.tryAddToBackpack(gameState, { kind = "item", item = item })
    gameState.equipped[slotName] = nil
    if recalcStatsFn then
        recalcStatsFn(gameState, player)
    end
    return true
end

return Inventory
