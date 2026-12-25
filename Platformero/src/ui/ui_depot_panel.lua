-- =============================================================================
-- UI DEPOT, BUDGET-STOCKED VENDOR & LOANER ARMORY PANEL
-- Displays persisted Hub Vendor stock (100% sticker, budget-capped, restockable),
-- Loaner Armory, 3-tier Ship Fuel Shop, and Ship Fuel Bay sell/drop rows.
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local ItemsData = require("src.config.items_data")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local Inventory = require("src.items.inventory")
local VendorStock = require("src.items.vendor_stock")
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
        local ry = y + 22 + (index - 1) * 32
        local label = string.format("Rent %s (%d px | returns on death)", loaner.name, loaner.rent)
        UIButtons.draw("loan_" .. index, x, ry, width, 28, label, function()
            rentLoanerItem(session, loaner)
        end)
    end
    return y + 22 + #ItemsData.LOANER_CATALOG * 32
end

function UIDepotPanel.drawVendorStock(session, x, y, width, currentThreat)
    local state = session.state
    local hubKey = state.currentNodeKey or "0,0"
    local stock = VendorStock.getOrCreateStock(state, hubKey, math.max(1, currentThreat or 1))

    love.graphics.setColor(0.45, 0.95, 0.72, 1)
    love.graphics.print(string.format("HUB QUARTERMASTER (Budget %d px | 100%% Sticker)", stock.budget), x, y)

    UIButtons.draw("vendor_restock", x + width - 134, y - 3, 134, 22,
        string.format("Restock (%d px)", Constants.VENDOR_RESTOCK_COST), function()
            if state.pixels >= Constants.VENDOR_RESTOCK_COST then
                state.pixels = state.pixels - Constants.VENDOR_RESTOCK_COST
                VendorStock.restock(state, hubKey, math.max(1, currentThreat or 1))
                session:toast("Fresh shipment arrived at Hub Quartermaster!")
                AssetLoader.playSound(session.assets, "cash")
                session:save()
            else
                session:toast("Not enough Pixels to restock!")
            end
        end, { 0.24, 0.34, 0.48 })

    if #stock.items == 0 then
        love.graphics.setColor(0.65, 0.72, 0.80, 1)
        love.graphics.print("Sold out! Restock shipment or visit another Hub.", x + 8, y + 32)
        return y + 60
    end

    local maxShown = math.min(6, #stock.items)
    for idx = 1, maxShown do
        local item = stock.items[idx]
        local ry = y + 24 + (idx - 1) * 40
        love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
        love.graphics.rectangle("fill", x, ry, width, 36, 4, 4)

        love.graphics.setColor(ItemsData.itemColor(item))
        love.graphics.print(ItemFactory.formatName(item), x + 8, ry + 3)
        love.graphics.setColor(0.76, 0.84, 0.92, 1)
        love.graphics.print(ItemFactory.describeItem(item), x + 8, ry + 19)

        local price = math.max(1, item.value or 50)
        UIButtons.draw("vbuy_" .. idx, x + width - 98, ry + 6, 90, 24, "Buy " .. price .. "px", function()
            local ok, res = VendorStock.buyItem(state, hubKey, idx)
            if ok then
                session:toast("Purchased " .. res.name .. "!")
                AssetLoader.playSound(session.assets, "cash")
                session:save()
            else
                session:toast(res)
            end
        end, { 0.22, 0.42, 0.30 })
    end

    return y + 24 + maxShown * 40
end

function UIDepotPanel.drawFuelShop(session, x, y, width)
    local state = session.state
    love.graphics.setColor(0.95, 0.72, 0.28, 1)
    love.graphics.print(string.format("FUEL DEPOT (Ship Bay %d/%d Bulk)", ShipFuel.usedBulk(state.ship), state.ship.maxFuelBulk), x, y)

    for index, fuelDef in ipairs(Fuels.LIST) do
        local ry = y + 24 + (index - 1) * 52
        love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
        love.graphics.rectangle("fill", x, ry, width, 46, 4, 4)

        love.graphics.setColor(fuelDef.color)
        love.graphics.print(string.format("%s — %d px", fuelDef.name, fuelDef.cost), x + 12, ry + 5)
        love.graphics.setColor(0.76, 0.84, 0.92, 1)
        love.graphics.print(string.format("%d Bulk | +%.0f LY | Sell: %d px", fuelDef.bulk, fuelDef.power, fuelDef.sellValue), x + 12, ry + 23)

        UIButtons.draw("buyf_" .. fuelDef.id, x + width - 128, ry + 9, 118, 28, "Buy -> Ship", function()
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
    return y + 24 + #Fuels.LIST * 52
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
            local ry = y + 22 + row * 30
            row = row + 1
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", x, ry, width, 26, 4, 4)
            love.graphics.setColor(fuelDef.color)
            love.graphics.print(string.format("%s x%d (%.1f LY | %dB)", fuelDef.short, qty, remSum, fuelDef.bulk * qty), x + 10, ry + 6)

            local cell = state.ship.fuelBay[lastIdx]
            local baseSell = fuelDef.sellValue or math.floor(fuelDef.cost * Constants.FUEL_SELL_RATIO)
            local sellValue = math.floor(baseSell * ((cell.rem or fuelDef.power) / fuelDef.power) + 0.5)
            local removeIdx = lastIdx

            UIButtons.draw("hd_sellb_" .. fuelDef.id, x + width - 148, ry + 3, 76, 20, "Sell +" .. sellValue, function()
                if state.ship.fuelBay[removeIdx] and state.ship.fuelBay[removeIdx].id == fuelDef.id then
                    table.remove(state.ship.fuelBay, removeIdx)
                    state.pixels = state.pixels + sellValue
                    session:toast("Sold " .. fuelDef.short .. " for " .. sellValue .. " px")
                    AssetLoader.playSound(session.assets, "cash")
                    session:save()
                end
            end, { 0.42, 0.24, 0.16 })

            UIButtons.draw("hd_dropb_" .. fuelDef.id, x + width - 66, ry + 3, 58, 20, "Drop", function()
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
    if includeStim then
        UIButtons.draw("buy_stim", x, y, width, 34, string.format("Buy Health Stim (%d px)", Constants.STIM_COST), function()
            if state.pixels >= Constants.STIM_COST then
                state.pixels = state.pixels - Constants.STIM_COST
                state.stims = state.stims + 1
                AssetLoader.playSound(session.assets, "cash")
                session:save()
            else
                session:toast("Not enough Pixels!")
            end
        end)
    end
end

function UIDepotPanel.drawFullOverlay(session, px, py, pw, currentThreat)
    local leftW = math.floor(pw * 0.48)
    local rightX = px + leftW + 24
    local rightW = pw - leftW - 44

    local afterVendorY = UIDepotPanel.drawVendorStock(session, px + 20, py + 16, leftW - 20, currentThreat)
    UIDepotPanel.drawLoanerList(session, px + 20, afterVendorY + 10, leftW - 20)

    local afterFuelY = UIDepotPanel.drawFuelShop(session, rightX, py + 16, rightW)
    UIDepotPanel.drawShipBaySellRows(session, rightX, afterFuelY + 12, rightW)
end

return UIDepotPanel
