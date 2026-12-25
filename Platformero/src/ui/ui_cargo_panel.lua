-- =============================================================================
-- UI CARGO, GEAR & STATS PANEL
-- Displays symmetric 2x2 RPG attributes (each point x2^(1/10)), live Mass /
-- Armor Rating / Speed % / Crit telemetry, Weapon Slots 1..3, Armor, Tech,
-- Grappling Hook slot, Ship Fuel Bay, and Backpack items.
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local ItemsData = require("src.config.items_data")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local Inventory = require("src.items.inventory")
local ShipFuel = require("src.galaxy.ship_fuel")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local UIButtons = require("src.ui.ui_buttons")

local UICargoPanel = {}

local STAT_ROWS = {
    { key = "vit", label = "Vitality  (HP x2^0.1)" },
    { key = "str", label = "Strength  (Move/Jump E)" },
    { key = "bat", label = "Battery   (Shot E / EN)" },
    { key = "acc", label = "Accuracy  (Crit Rating)" },
}

local EQUIP_SLOTS = {
    { key = "armor",   label = "ARMOR" },
    { key = "tech",    label = "TECH" },
    { key = "grapple", label = "GRAPPLE [F]" },
}

local function drawStatsAndWeapons(session, colX, startY)
    local state = session.state
    local player = session.player

    love.graphics.setColor(0.95, 0.85, 0.35, 1)
    love.graphics.print(string.format("LVL %d  |  XP %d/%d  |  STAT PTS: %d", state.level, state.xp, state.xpNext, state.statPoints), colX, startY + 10)

    for index, row in ipairs(STAT_ROWS) do
        local ry = startY + 32 + (index - 1) * 24
        love.graphics.setColor(0.86, 0.92, 0.98, 1)
        love.graphics.print(string.format("%s: %d", row.label, state.stats[row.key] or 0), colX, ry + 2)
        UIButtons.draw("st_" .. row.key, colX + 224, ry, 34, 20, "+", function()
            if state.statPoints > 0 then
                state.statPoints = state.statPoints - 1
                state.stats[row.key] = (state.stats[row.key] or 0) + 1
                PlayerStats.recalculate(state, player)
                session:save()
            end
        end, nil, state.statPoints > 0)
    end

    -- Live Newtonian Mass / Armor Rating / Speed % / Crit telemetry
    local summaryY = startY + 130
    love.graphics.setColor(0.45, 0.95, 0.78, 1)
    love.graphics.print(
        string.format("MASS %dkg | Q %.1f | MIT %d%% | SPD %d%% | CRIT %d%%",
            math.floor((player.mass or Constants.PLAYER_MASS) + 0.5),
            player.armorQuality or Constants.BASE_ARMOR_QUALITY,
            math.floor((player.mitigationPct or 50) + 0.5),
            math.floor((player.speedRatio or 1.0) * 100 + 0.5),
            math.floor((player.critChance or 0) * 100 + 0.5)),
        colX, summaryY
    )

    -- Active Weapon Slots (1..3)
    local weaponY = startY + 150
    love.graphics.setColor(0.42, 0.88, 1.0, 1)
    love.graphics.print(string.format("EQUIPPED WEAPON SLOTS (%d/%d unlocked, 1.5s swap)", state.maxWeaponSlots, 3), colX, weaponY)

    for slot = 1, 3 do
        local sy = weaponY + 20 + (slot - 1) * 40
        local isLocked = slot > state.maxWeaponSlots
        local weapon = state.weaponSlots[slot]
        love.graphics.setColor(isLocked and { 0.14, 0.14, 0.18, 0.8 } or { 0.12, 0.16, 0.24, 0.95 })
        love.graphics.rectangle("fill", colX, sy, 360, 35, 4, 4)

        if isLocked then
            love.graphics.setColor(0.55, 0.55, 0.62, 1)
            love.graphics.print("Slot " .. slot .. " [LOCKED - Buy Holster Upgrade at Hub]", colX + 10, sy + 10)
        elseif weapon then
            love.graphics.setColor(ItemsData.RARITIES[weapon.rarity].color)
            love.graphics.print(string.format("[%d] %s", slot, weapon.name), colX + 10, sy + 3)
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(ItemFactory.describeItem(weapon), colX + 10, sy + 18)
            if state.location ~= "planet" then
                UIButtons.draw("unw_" .. slot, colX + 292, sy + 5, 62, 24, "Store", function()
                    if Inventory.tryAddToBackpack(state, { kind = "item", item = weapon }) then
                        state.weaponSlots[slot] = nil
                        session:save()
                    else
                        session:toast("Backpack full!")
                    end
                end)
            end
        else
            love.graphics.setColor(0.55, 0.62, 0.70, 1)
            love.graphics.print("Slot " .. slot .. " [EMPTY]", colX + 10, sy + 10)
        end
    end

    return weaponY + 146
end

local function drawGearSlots(session, colX, startY)
    local state = session.state
    local player = session.player

    for index, slotDef in ipairs(EQUIP_SLOTS) do
        local item = state.equipped[slotDef.key]
        local sy = startY + (index - 1) * 40
        love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
        love.graphics.rectangle("fill", colX, sy, 360, 35, 4, 4)

        local titleColor = item and ItemsData.RARITIES[item.rarity].color or { 0.55, 0.60, 0.68 }
        love.graphics.setColor(titleColor)
        love.graphics.print(slotDef.label .. ": " .. (item and item.name or "NONE"), colX + 10, sy + 3)
        if item then
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(ItemFactory.describeItem(item), colX + 10, sy + 18)
            if state.location ~= "planet" then
                UIButtons.draw("uneq_" .. slotDef.key, colX + 292, sy + 5, 62, 24, "Store", function()
                    local ok, err = Inventory.unequipSlotToBackpack(state, player, slotDef.key, PlayerStats.recalculate)
                    if ok then
                        if slotDef.key == "grapple" then GrapplingHook.reset(player) end
                        session:save()
                    else
                        session:toast(err)
                    end
                end)
            end
        end
    end

    return startY + #EQUIP_SLOTS * 40 + 8
end

local function drawShipFuelBay(session, colX, startY)
    local state = session.state
    local usedBulk = ShipFuel.usedBulk(state.ship)
    local totalPower = ShipFuel.totalPower(state.ship)
    local atHub = state.location == "hub"

    love.graphics.setColor(0.95, 0.68, 0.28, 1)
    love.graphics.print(string.format("SHIP FUEL BAY: %d/%d Bulk  |  %.1f LY Power", usedBulk, state.ship.maxFuelBulk, totalPower), colX, startY)

    local row = 0
    for _, fuelDef in ipairs(Fuels.LIST) do
        local qty, remSum, lastIdx = 0, 0, nil
        for idx, cell in ipairs(state.ship.fuelBay) do
            if cell.id == fuelDef.id then
                qty = qty + 1
                remSum = remSum + (cell.rem or fuelDef.power)
                lastIdx = idx
            end
        end
        if qty > 0 and lastIdx then
            local ry = startY + 20 + row * 28
            row = row + 1
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", colX, ry, 360, 24, 4, 4)
            love.graphics.setColor(fuelDef.color)
            love.graphics.print(string.format("%s x%d (%.1f LY | %dB)", fuelDef.short, qty, remSum, fuelDef.bulk * qty), colX + 8, ry + 5)

            local removeIdx = lastIdx
            if atHub then
                local cell = state.ship.fuelBay[lastIdx]
                local baseSell = fuelDef.sellValue or math.floor(fuelDef.cost * Constants.FUEL_SELL_RATIO)
                local sellValue = math.floor(baseSell * ((cell.rem or fuelDef.power) / fuelDef.power) + 0.5)
                UIButtons.draw("sellbay_" .. fuelDef.id, colX + 216, ry + 2, 76, 20, "Sell +" .. sellValue, function()
                    if state.ship.fuelBay[removeIdx] and state.ship.fuelBay[removeIdx].id == fuelDef.id then
                        table.remove(state.ship.fuelBay, removeIdx)
                        state.pixels = state.pixels + sellValue
                        session:toast("Sold " .. fuelDef.short .. " for " .. sellValue .. " px")
                        AssetLoader.playSound(session.assets, "cash")
                        session:save()
                    end
                end, { 0.42, 0.24, 0.16 })
            end

            UIButtons.draw("dropbay_" .. fuelDef.id, colX + 298, ry + 2, 56, 20, "Drop", function()
                if state.ship.fuelBay[removeIdx] and state.ship.fuelBay[removeIdx].id == fuelDef.id then
                    table.remove(state.ship.fuelBay, removeIdx)
                    session:toast("Discarded " .. fuelDef.short .. " from Ship Bay")
                    session:save()
                end
            end, { 0.38, 0.16, 0.18 })
        end
    end
end

local function drawBackpackColumn(session, x, y, width, colX)
    local state = session.state
    local player = session.player
    local usedBulk = Inventory.backpackUsedBulk(state)
    local atHub = state.location == "hub"

    love.graphics.setColor(0.42, 0.95, 0.62, 1)
    love.graphics.print(string.format("BACKPACK: %d / %d Bulk  |  Stims: %d", usedBulk, state.maxBackpackBulk, state.stims), colX, y + 12)

    local rowWidth = width - (colX - x) - 20
    for index, entry in ipairs(state.backpack) do
        if index <= 11 then
            local ry = y + 38 + (index - 1) * 40
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", colX, ry, rowWidth, 35, 4, 4)

            if entry.kind == "fuel" then
                local fuelDef = Fuels.BY_ID[entry.fuelId]
                love.graphics.setColor(fuelDef.color)
                love.graphics.print(string.format("%s [%d Bulk | +%.0f LY]", fuelDef.name, fuelDef.bulk, fuelDef.power), colX + 10, ry + 9)

                UIButtons.draw("loadf_" .. index, x + width - 268, ry + 5, 86, 24, "Load Ship", function()
                    local ok, err = ShipFuel.addToBay(state.ship, entry.fuelId)
                    if ok then
                        table.remove(state.backpack, index)
                        session:toast("Loaded " .. fuelDef.short .. " into Ship!")
                        session:save()
                    else
                        session:toast(err)
                    end
                end)

                if atHub then
                    local sellValue = fuelDef.sellValue or math.floor(fuelDef.cost * Constants.FUEL_SELL_RATIO)
                    UIButtons.draw("sellf_" .. index, x + width - 176, ry + 5, 86, 24, "Sell +" .. sellValue, function()
                        state.pixels = state.pixels + sellValue
                        table.remove(state.backpack, index)
                        session:toast("Sold " .. fuelDef.short .. " for " .. sellValue .. " px")
                        AssetLoader.playSound(session.assets, "cash")
                        session:save()
                    end, { 0.42, 0.24, 0.16 })
                end

                UIButtons.draw("dropf_" .. index, x + width - 84, ry + 5, 58, 24, "Drop", function()
                    table.remove(state.backpack, index)
                    session:toast("Discarded " .. fuelDef.short)
                    session:save()
                end, { 0.38, 0.16, 0.18 })

            elseif entry.kind == "item" then
                local item = entry.item
                love.graphics.setColor(ItemsData.RARITIES[item.rarity].color)
                love.graphics.print(item.name, colX + 10, ry + 3)
                love.graphics.setColor(0.75, 0.82, 0.9, 1)
                love.graphics.print(ItemFactory.describeItem(item), colX + 10, ry + 18)

                UIButtons.draw("eq_" .. index, x + width - 180, ry + 5, 70, 24, "Equip", function()
                    local ok = Inventory.equipFromBackpack(state, player, index, PlayerStats.recalculate)
                    if ok then
                        if item.slotType == "grapple" then GrapplingHook.reset(player) end
                        session:save()
                    end
                end)

                if not item.isLoaner then
                    local salvageValue = math.max(1, math.floor((item.value or 20) * Constants.ITEM_SALVAGE_RATIO + 0.5))
                    UIButtons.draw("sv_" .. index, x + width - 104, ry + 5, 78, 24, "Salv +" .. salvageValue, function()
                        state.pixels = state.pixels + salvageValue
                        table.remove(state.backpack, index)
                        AssetLoader.playSound(session.assets, "cash")
                        session:save()
                    end, { 0.42, 0.24, 0.16 })
                end
            end
        end
    end
end

function UICargoPanel.draw(session, x, y, width, height)
    love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
    love.graphics.rectangle("fill", x, y, width, height, 8, 8)
    love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
    love.graphics.rectangle("line", x, y, width, height, 8, 8)

    local leftColX = x + 18
    local rightColX = x + math.floor(width * 0.44)

    local afterWeaponsY = drawStatsAndWeapons(session, leftColX, y)
    local afterGearY = drawGearSlots(session, leftColX, afterWeaponsY)
    drawShipFuelBay(session, leftColX, afterGearY)
    drawBackpackColumn(session, x, y, width, rightColX)
end

return UICargoPanel
