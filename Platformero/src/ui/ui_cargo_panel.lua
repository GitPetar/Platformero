-- =============================================================================
-- UI CARGO, GEAR & STATS PANEL
-- Displays symmetric 2x2 RPG attributes (each point x2^(1/10)), live Mass /
-- Backpack Encumbrance / Armor Rating / Speed % / Crit telemetry, Weapon Slots
-- 1..3, Armor, Grapple slot, unified Ship Jump Fuel tank, and unlimited Backpack.
-- =============================================================================

local Constants = require("src.config.constants")
local Keybinds = require("src.core.keybinds")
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
    { key = "str", label = "Strength  (Move/Jump Work)" },
    { key = "bat", label = "Battery   (Max Charge & Regen)" },
    { key = "acc", label = "Accuracy  (Crit Rating)" },
}

local EQUIP_SLOTS = {
    { key = "armor",   label = "ARMOR" },
    { key = "grapple", action = "grapple", label = "GRAPPLE" },
    { key = "pack",    action = "dash",    label = "PACK" },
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
        UIButtons.draw("st_" .. row.key, colX + 244, ry, 34, 20, "+", function()
            if state.statPoints > 0 then
                state.statPoints = state.statPoints - 1
                state.stats[row.key] = (state.stats[row.key] or 0) + 1
                PlayerStats.recalculate(state, player)
                session:save()
            end
        end, nil, state.statPoints > 0)
    end

    -- Live Newtonian Mass / Encumbrance / Armor Rating / Speed % / Crit telemetry
    local summaryY = startY + 130
    love.graphics.setColor(0.45, 0.95, 0.78, 1)
    love.graphics.print(
        string.format("MASS %.0fkg (+%.0fkg Pack) | AR %.2f | SPD %d%% | CRIT %d%%",
            player.mass or Constants.MASS_BASE,
            player.backpackMass or 0,
            player.armorRating or 1.0,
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
            love.graphics.setColor(ItemsData.itemColor(weapon))
            love.graphics.print(string.format("[%d] %s", slot, ItemFactory.formatName(weapon)), colX + 10, sy + 3)
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(ItemFactory.describeItem(weapon), colX + 10, sy + 18)
            if state.location ~= "planet" then
                UIButtons.draw("unw_" .. slot, colX + 292, sy + 5, 62, 24, "Store", function()
                    state.weaponSlots[slot] = nil
                    Inventory.tryAddToBackpack(state, { kind = "item", item = weapon }, player, PlayerStats.recalculate)
                    session:save()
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

        local titleColor = ItemsData.itemColor(item)
        local slotLabel = slotDef.action
            and (slotDef.label .. " [" .. Keybinds.label(state, slotDef.action) .. "]")
            or slotDef.label
        love.graphics.setColor(titleColor)
        love.graphics.print(slotLabel .. ": " .. (item and ItemFactory.formatName(item) or "NONE"), colX + 10, sy + 3)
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

local function drawShipFuelTank(session, colX, startY)
    local state = session.state
    local fuelLY = ShipFuel.totalPower(state.ship)
    local maxLY = ShipFuel.maxPower(state.ship)
    local fillRatio = math.max(0, math.min(1, maxLY > 0 and (fuelLY / maxLY) or 0))

    love.graphics.setColor(Fuels.COLOR)
    love.graphics.print(string.format("SHIP JUMP FUEL: %.1f / %.0f LY", fuelLY, maxLY), colX, startY)

    local barY = startY + 20
    love.graphics.setColor(0.10, 0.14, 0.22, 0.95)
    love.graphics.rectangle("fill", colX, barY, 360, 18, 4, 4)
    love.graphics.setColor(Fuels.COLOR[1], Fuels.COLOR[2], Fuels.COLOR[3], 0.85)
    love.graphics.rectangle("fill", colX + 2, barY + 2, math.floor(356 * fillRatio), 14, 3, 3)
    love.graphics.setColor(0.45, 0.65, 0.82, 0.9)
    love.graphics.rectangle("line", colX, barY, 360, 18, 4, 4)

    love.graphics.setColor(0.72, 0.80, 0.88, 1)
    love.graphics.print("Fuel drops auto-transfer to Ship Tank on pickup.", colX, barY + 24)
end

local function drawBackpackColumn(session, x, y, width, colX)
    local state = session.state
    local player = session.player
    local packMass = Inventory.backpackMass(state)

    love.graphics.setColor(0.42, 0.95, 0.62, 1)
    love.graphics.print(string.format("BACKPACK: %.1f kg (%d items)  |  Stims: %d (%.1f kg)", packMass, #state.backpack, state.stims, Inventory.stimMass(state)), colX, y + 12)

    local visibleRows = Constants.BACKPACK_VISIBLE_ROWS
    local totalItems = #state.backpack
    local maxScroll = math.max(0, totalItems - visibleRows)
    session.backpackScroll = math.max(0, math.min(maxScroll, session.backpackScroll or 0))
    local scroll = session.backpackScroll

    if maxScroll > 0 then
        UIButtons.draw("bp_up", x + width - 140, y + 8, 54, 22, "Prev", function()
            session.backpackScroll = math.max(0, (session.backpackScroll or 0) - Constants.BACKPACK_SCROLL_STEP)
        end)
        UIButtons.draw("bp_dn", x + width - 80, y + 8, 54, 22, "Next", function()
            session.backpackScroll = math.min(maxScroll, (session.backpackScroll or 0) + Constants.BACKPACK_SCROLL_STEP)
        end)
    end

    local rowWidth = width - (colX - x) - 20
    local drawn = 0
    for index = scroll + 1, math.min(totalItems, scroll + visibleRows) do
        local entry = state.backpack[index]
        if entry and entry.kind == "item" then
            drawn = drawn + 1
            local ry = y + 38 + (drawn - 1) * 40
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", colX, ry, rowWidth, 35, 4, 4)

            local item = entry.item
            love.graphics.setColor(ItemsData.itemColor(item))
            love.graphics.print(ItemFactory.formatName(item), colX + 10, ry + 3)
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
                    PlayerStats.recalculate(state, player)
                    AssetLoader.playSound(session.assets, "cash")
                    session:save()
                end, { 0.42, 0.24, 0.16 })
            else
                UIButtons.draw("drp_" .. index, x + width - 104, ry + 5, 78, 24, "Drop", function()
                    table.remove(state.backpack, index)
                    PlayerStats.recalculate(state, player)
                    session:save()
                end, { 0.38, 0.16, 0.18 })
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
    drawShipFuelTank(session, leftColX, afterGearY)
    drawBackpackColumn(session, x, y, width, rightColX)
end

return UICargoPanel
