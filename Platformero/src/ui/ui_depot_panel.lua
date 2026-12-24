-- =============================================================================
-- UI DEPOT & LOANER ARMORY PANEL
-- Shared panel for renting Loaner Weapons/Grapples, unboxing Weapon Crates,
-- buying 3-tier Ship Fuel, and selling/discarding fuel from the Ship Bay.
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local ItemsData = require("src.config.items_data")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local Inventory = require("src.items.inventory")
local ShipFuel = require("src.galaxy.ship_fuel")
local UIButtons = require("src.ui.ui_buttons")

local UIDepotPanel = {}

local function rentLoanerItem(session, loaner)
    local state = session.state
    local item
    if loaner.slotType == "grapple" then
        item = ItemFactory.makeGrappleHook(math.random(1, 999999), 1, 1, true, loaner.grappleId)
    else
        item = ItemFactory.makeWeapon(math.random(1, 999999), 1, 1, true, loaner.kind, loaner.sub)
    end

    local ok, err = Inventory.tryAddToBackpack(state, { kind = "item", item = item })
    if not ok then
        session:toast(err)
        return
    end

    if state.pixels >= loaner.rent then
        state.pixels = state.pixels - loaner.rent
    else
        state.debt = state.debt + (loaner.rent - state.pixels)
        state.pixels = 0
    end
    session:toast("Rented " .. loaner.name .. "!")
    AssetLoader.playSound(session.assets, "cash")
    session:save()
end

function UIDepotPanel.drawLoanerList(session, x, y, width)
    love.graphics.setColor(0.38, 0.92, 1.0, 1)
    love.graphics.print("LOANER ARMORY (charged to Pixels or Debt)", x, y)

    for index, loaner in ipairs(ItemsData.LOANER_CATALOG) do
        local ry = y + 26 + (index - 1) * 38
        local label = string.format("Rent %s (%d px | returns on death)", loaner.name, loaner.rent)
        UIButtons.draw("loan_" .. index, x, ry, width, 32, label, function()
            rentLoanerItem(session, loaner)
        end)
    end
    return y + 26 + #ItemsData.LOANER_CATALOG * 38
end

function UIDepotPanel.drawFuelShop(session, x, y, width)
    local state = session.state
    love.graphics.setColor(0.95, 0.72, 0.28, 1)
    love.graphics.print(string.format("FUEL DEPOT (Ship Bay %d/%d Bulk)", ShipFuel.usedBulk(state.ship), state.ship.maxFuelBulk), x, y)

    for index, fuelDef in ipairs(Fuels.LIST) do
        local ry = y + 26 + (index - 1) * 56
        love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
        love.graphics.rectangle("fill", x, ry, width, 48, 4, 4)

        love.graphics.setColor(fuelDef.color)
        love.graphics.print(string.format("%s — %d px", fuelDef.name, fuelDef.cost), x + 12, ry + 6)
        love.graphics.setColor(0.76, 0.84, 0.92, 1)
        love.graphics.print(string.format("%d Bulk | +%.0f LY | Sell: %d px", fuelDef.bulk, fuelDef.power, fuelDef.sellValue), x + 12, ry + 24)

        UIButtons.draw("buyf_" .. fuelDef.id, x + width - 128, ry + 10, 118, 28, "Buy -> Ship", function()
            if state.pixels >= fuelDef.cost then
                local ok, err = ShipFuel.addToBay(state.ship, fuelDef.id)
                if ok then
                    state.pixels = state.pixels - fuelDef.cost
                    AssetLoader.playSound(session.assets, "cash")
                    session:save()
                else
                    session:toast(err)
                end
            else
                session:toast("Not enough Pixels!")
            end
        end)
    end
    return y + 26 + #Fuels.LIST * 56
end

function UIDepotPanel.drawShipBaySellRows(session, x, y, width)
    local state = session.state
    love.graphics.setColor(0.95, 0.68, 0.28, 1)
    love.graphics.print("SHIP FUEL BAY (Sell 25% / Drop)", x, y)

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
            local ry = y + 24 + row * 32
            row = row + 1
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", x, ry, width, 28, 4, 4)
            love.graphics.setColor(fuelDef.color)
            love.graphics.print(string.format("%s x%d (%.1f LY | %dB)", fuelDef.short, qty, remSum, fuelDef.bulk * qty), x + 10, ry + 7)

            local cell = state.ship.fuelBay[lastIdx]
            local baseSell = fuelDef.sellValue or math.floor(fuelDef.cost * Constants.FUEL_SELL_RATIO)
            local sellValue = math.floor(baseSell * ((cell.rem or fuelDef.power) / fuelDef.power) + 0.5)
            local removeIdx = lastIdx

            UIButtons.draw("hd_sellb_" .. fuelDef.id, x + width - 148, ry + 4, 76, 20, "Sell +" .. sellValue, function()
                if state.ship.fuelBay[removeIdx] and state.ship.fuelBay[removeIdx].id == fuelDef.id then
                    table.remove(state.ship.fuelBay, removeIdx)
                    state.pixels = state.pixels + sellValue
                    session:toast("Sold " .. fuelDef.short .. " for " .. sellValue .. " px")
                    AssetLoader.playSound(session.assets, "cash")
                    session:save()
                end
            end, { 0.42, 0.24, 0.16 })

            UIButtons.draw("hd_dropb_" .. fuelDef.id, x + width - 66, ry + 4, 58, 20, "Drop", function()
                if state.ship.fuelBay[removeIdx] and state.ship.fuelBay[removeIdx].id == fuelDef.id then
                    table.remove(state.ship.fuelBay, removeIdx)
                    session:toast("Discarded " .. fuelDef.short)
                    session:save()
                end
            end, { 0.38, 0.16, 0.18 })
        end
    end
end

function UIDepotPanel.drawCrateAndStimButtons(session, x, y, width, currentThreat, includeStim)
    local state = session.state
    local crateX = x
    local crateW = width

    if includeStim then
        local halfW = math.floor((width - 14) * 0.5)
        UIButtons.draw("buy_stim", x, y, halfW, 38, string.format("Buy Health Stim (%d px)", Constants.STIM_COST), function()
            if state.pixels >= Constants.STIM_COST then
                state.pixels = state.pixels - Constants.STIM_COST
                state.stims = state.stims + 1
                AssetLoader.playSound(session.assets, "cash")
                session:save()
            else
                session:toast("Not enough Pixels!")
            end
        end)
        crateX = x + halfW + 14
        crateW = width - halfW - 14
    end

    UIButtons.draw("buy_crate", crateX, y, crateW, 38, string.format("Roll Rare+ Weapon Crate (%d px)", Constants.WEAPON_CRATE_COST), function()
        if state.pixels >= Constants.WEAPON_CRATE_COST then
            local weapon = ItemFactory.makeWeapon(math.random(1, 999999), math.max(1, currentThreat + 1), math.random(3, 5))
            local ok, err = Inventory.tryAddToBackpack(state, { kind = "item", item = weapon })
            if ok then
                state.pixels = state.pixels - Constants.WEAPON_CRATE_COST
                session:toast("Unboxed: " .. weapon.name)
                AssetLoader.playSound(session.assets, "levelup")
                session:save()
            else
                session:toast(err)
            end
        else
            session:toast("Not enough Pixels!")
        end
    end, { 0.32, 0.24, 0.56 })
end

function UIDepotPanel.drawFullOverlay(session, px, py, pw, currentThreat)
    local leftW = math.floor(pw * 0.44)
    local rightX = px + leftW + 30
    local rightW = pw - leftW - 50

    local afterLoanersY = UIDepotPanel.drawLoanerList(session, px + 20, py + 18, leftW - 20)
    UIDepotPanel.drawCrateAndStimButtons(session, px + 20, afterLoanersY + 12, leftW - 20, currentThreat, false)

    local afterFuelY = UIDepotPanel.drawFuelShop(session, rightX, py + 18, rightW)
    UIDepotPanel.drawShipBaySellRows(session, rightX, afterFuelY + 14, rightW)
end

return UIDepotPanel
