-- =============================================================================
-- FULL-LOOT PHYSICAL DEATH (src/player/player_death.lua — v0.29.0)
-- Reclamation/Impound has been removed completely:
--   - On death (outside Tutorial Playground), ALL physical items (equipped
--     weapons/armor/grapple/pack, backpack items, and stims) drop physically
--     at the death site inside ctx.loot (lootable by anyone).
--   - Virtual currency (Pixels / Debt) charges the flat Corporate Hospital bill.
--   - Player wakes up at the nearest Hospital Hub equipped with zero-value
--     physical starter gear (GameState.grantStarterGear(..., true)).
-- =============================================================================

local Constants = require("src.config.constants")
local GameState = require("src.core.game_state")
local GalaxyMap = require("src.galaxy.galaxy_map")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")

local PlayerDeath = {}

function PlayerDeath.handleDeath(gameState, player, onDeathCallback, assets, ctx)
    if gameState and gameState.isTestArena then
        GrapplingHook.reset(player)
        player.hp = player.maxHP
        player.energy = player.maxEnergy
        player.vx = 0
        player.vy = 0
        AssetLoader.playSound(assets, "portal")
        local report = { isTestArena = true, droppedCount = 0 }
        if onDeathCallback then onDeathCallback(report) end
        return report
    end

    local currentNode = GalaxyMap.getNodeByKey(gameState.seed, gameState.currentNodeKey)
    local nearestHub, distanceLY = GalaxyMap.nearestHub(gameState.seed, currentNode.x, currentNode.y)
    local medicalBill = Constants.MEDICAL_BILL_FLAT
    local droppedCount = 0
    local dropIndex = 0
    local deathX = (player and player.x) or 0
    local deathY = (player and player.y) or 0
    local droppedAt = (ctx and ctx.zoneTime) or gameState.gameTime or 0

    -- Charge flat virtual healing bill; any shortfall becomes virtual Corporate Debt.
    if gameState.pixels >= medicalBill then
        gameState.pixels = gameState.pixels - medicalBill
    else
        local shortfall = medicalBill - gameState.pixels
        gameState.pixels = 0
        gameState.debt = gameState.debt + shortfall
    end

    local function dropPhysicalPayload(payload)
        if not payload then return end
        dropIndex = dropIndex + 1
        droppedCount = droppedCount + 1
        if ctx and ctx.loot then
            local offsetX = ((dropIndex % 5) - 2) * 18
            Effects.spawnLootDrop(ctx, deathX + offsetX, deathY, payload, droppedAt)
        end
    end

    for slotIndex = 1, 3 do
        local item = gameState.weaponSlots[slotIndex]
        if item then
            dropPhysicalPayload({ kind = "item", item = item })
            gameState.weaponSlots[slotIndex] = nil
        end
    end

    for _, slotName in ipairs({ "armor", "grapple", "pack" }) do
        local item = gameState.equipped[slotName]
        if item then
            dropPhysicalPayload({ kind = "item", item = item })
            gameState.equipped[slotName] = nil
        end
    end

    for i = #gameState.backpack, 1, -1 do
        local entry = gameState.backpack[i]
        if entry and entry.kind == "item" and entry.item then
            dropPhysicalPayload({ kind = "item", item = entry.item })
        end
        table.remove(gameState.backpack, i)
    end

    if (gameState.stims or 0) > 0 then
        dropPhysicalPayload({ kind = "stim", amount = gameState.stims })
        gameState.stims = 0
    end

    -- Auto-equip zero-value physical starter gear & wake at nearest Hospital Hub.
    GameState.grantStarterGear(gameState, (gameState.seed or 1) + math.floor(gameState.gameTime or 0) + 17, true)
    gameState.currentNodeKey = nearestHub.key
    gameState.location = "hub"
    gameState.gameTime = gameState.gameTime + 30

    GrapplingHook.reset(player)
    PlayerStats.recalculate(gameState, player)
    player.hp = player.maxHP
    player.energy = player.maxEnergy
    player.vx = 0
    player.vy = 0
    player.activeSlot = 1
    player.swapTimer = 0
    player.pendingSlot = nil

    local report = {
        hubName = nearestHub.name,
        originName = currentNode.name,
        distLY = distanceLY,
        medFee = medicalBill,
        droppedCount = droppedCount,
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
