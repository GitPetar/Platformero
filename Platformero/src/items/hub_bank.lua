-- =============================================================================
-- HUB-LOCALIZED PHYSICAL BANK (src/items/hub_bank.lua — v0.29.0)
-- Every Hub Station stores its own physical vault of deposited items inside
-- `state.banks[hubKey]`. Currency (Pixels / Debt) is virtual and global.
-- Players may pay a virtual fee (distance LY x item bulk) to transfer a stored
-- item from one Hub's vault to another Hub's vault.
-- =============================================================================

local Constants = require("src.config.constants")
local GalaxyMap = require("src.galaxy.galaxy_map")
local Inventory = require("src.items.inventory")

local HubBank = {}

function HubBank.getVault(state, hubKey)
    state.banks = state.banks or {}
    local key = hubKey or "0,0"
    if not state.banks[key] then
        state.banks[key] = {}
    end
    return state.banks[key]
end

function HubBank.depositFromBackpack(state, player, hubKey, backpackIdx, recalcFn)
    local entry = state and state.backpack and state.backpack[backpackIdx]
    if not entry then
        return false, "Item not found in backpack."
    end
    table.remove(state.backpack, backpackIdx)
    local vault = HubBank.getVault(state, hubKey)
    vault[#vault + 1] = entry
    if recalcFn and player then
        recalcFn(state, player)
    end
    return true, entry.item
end

function HubBank.withdrawToBackpack(state, player, hubKey, vaultIdx, recalcFn)
    local vault = HubBank.getVault(state, hubKey)
    local entry = vault[vaultIdx]
    if not entry then
        return false, "Item not found in Hub Bank."
    end
    local ok, err = Inventory.tryAddToBackpack(state, entry, player, recalcFn)
    if not ok then
        return false, err
    end
    table.remove(vault, vaultIdx)
    return true, entry.item
end

function HubBank.computeTransferFee(seed, fromHubKey, toHubKey, item)
    if not fromHubKey or not toHubKey or fromHubKey == toHubKey then
        return 0, 0
    end
    local fromNode = GalaxyMap.getNodeByKey(seed, fromHubKey)
    local toNode = GalaxyMap.getNodeByKey(seed, toHubKey)
    local distLY = GalaxyMap.distanceBetween(fromNode.x, fromNode.y, toNode.x, toNode.y)
    local bulk = math.max(1, (item and item.bulk) or 1)
    local fee = math.max(Constants.BANK_TRANSFER_MIN_FEE, math.ceil(distLY * Constants.BANK_TRANSFER_PER_LY_BULK * bulk))
    return fee, distLY
end

function HubBank.transferItem(state, fromHubKey, toHubKey, vaultIdx)
    if fromHubKey == toHubKey then
        return false, "Item is already stored at this Hub."
    end
    local srcVault = HubBank.getVault(state, fromHubKey)
    local entry = srcVault[vaultIdx]
    if not entry then
        return false, "Item not found in source Hub Bank."
    end
    local fee, distLY = HubBank.computeTransferFee(state.seed, fromHubKey, toHubKey, entry.item)
    if (state.pixels or 0) < fee then
        return false, string.format("Need %d px to transfer!", fee)
    end
    state.pixels = state.pixels - fee
    table.remove(srcVault, vaultIdx)
    local dstVault = HubBank.getVault(state, toHubKey)
    dstVault[#dstVault + 1] = entry
    return true, fee, distLY, entry.item
end

function HubBank.listOtherHubsWithItems(state, currentHubKey)
    local out = {}
    local banks = state and state.banks or {}
    for hubKey, entries in pairs(banks) do
        if hubKey ~= currentHubKey and entries and #entries > 0 then
            out[#out + 1] = { hubKey = hubKey, entries = entries }
        end
    end
    table.sort(out, function(a, b) return a.hubKey < b.hubKey end)
    return out
end

return HubBank
