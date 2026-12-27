-- Handles player death: warp to nearest Hospital Hub, charge flat medical bill (or Debt), and impound gear.
local Constants = require("src.config.constants")
local GalaxyMap = require("src.galaxy.galaxy_map")
local AssetLoader = require("src.assets.asset_loader")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")

local PlayerDeath = {}

function PlayerDeath.handleDeath(gameState, player, onDeathCallback, assets)
    if gameState and gameState.isTestArena then
        GrapplingHook.reset(player)
        player.hp = player.maxHP
        player.energy = player.maxEnergy
        player.vx = 0
        player.vy = 0
        AssetLoader.playSound(assets, "portal")
        local report = { isTestArena = true }
        if onDeathCallback then onDeathCallback(report) end
        return report
    end
    local currentNode = GalaxyMap.getNodeByKey(gameState.seed, gameState.currentNodeKey)
    local nearestHub, distanceLY = GalaxyMap.nearestHub(gameState.seed, currentNode.x, currentNode.y)
    local medicalBill = Constants.MEDICAL_BILL_FLAT
    local impoundedCount = 0

    -- Charge flat healing bill; any shortfall becomes Corporate Debt
    if gameState.pixels >= medicalBill then
        gameState.pixels = gameState.pixels - medicalBill
    else
        local shortfall = medicalBill - gameState.pixels
        gameState.pixels = 0
        gameState.debt = gameState.debt + shortfall
    end

    local function impoundItem(item)
        if not item or item.isLoaner then
            return -- Loaner gear automatically returns to the Hub Armory
        end
        local halfValue = math.floor((item.value or 40) * Constants.IMPOUND_VALUE_RATIO)
        local deliveryFee = math.ceil(distanceLY * Constants.IMPOUND_DELIVERY_PER_LY_BULK * (item.bulk or 1))
        gameState.impound[#gameState.impound + 1] = {
            item = item,
            originName = currentNode.name,
            distLY = distanceLY,
            baseHalf = halfValue,
            deliveryFee = deliveryFee,
            reclaimCost = halfValue + deliveryFee,
        }
        impoundedCount = impoundedCount + 1
    end

    for slotIndex = 1, 3 do
        impoundItem(gameState.weaponSlots[slotIndex])
        gameState.weaponSlots[slotIndex] = nil
    end

    for _, slotName in ipairs({ "armor", "grapple", "pack" }) do
        impoundItem(gameState.equipped[slotName])
        gameState.equipped[slotName] = nil
    end

    for i = #gameState.backpack, 1, -1 do
        local entry = gameState.backpack[i]
        if entry.kind == "item" then
            impoundItem(entry.item)
            table.remove(gameState.backpack, i)
        end
    end

    -- Reset player & ship at nearest Hospital Hub
    gameState.currentNodeKey = nearestHub.key
    gameState.location = "hub"
    gameState.gameTime = gameState.gameTime + 30

    GrapplingHook.reset(player)
    PlayerStats.recalculate(gameState, player)
    player.hp = player.maxHP
    player.energy = player.maxEnergy
    player.activeSlot = 1
    player.swapTimer = 0
    player.pendingSlot = nil

    local report = {
        hubName = nearestHub.name,
        originName = currentNode.name,
        distLY = distanceLY,
        medFee = medicalBill,
        impoundedCount = impoundedCount,
        debtNow = gameState.debt,
    }
    gameState.lastDeathReport = report

    AssetLoader.playSound(assets, "portal")
    if onDeathCallback then
        onDeathCallback(report)
    end
    return report
end

return PlayerDeath
