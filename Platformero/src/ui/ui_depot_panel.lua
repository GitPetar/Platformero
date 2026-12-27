-- =============================================================================
-- UI DEPOT, BUDGET-STOCKED VENDOR & LOANER ARMORY PANEL
-- Displays persisted Hub Vendor stock (100% sticker, budget-capped, restockable),
-- Loaner Armory, and unified Ship Jump Fuel refueling.
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local ItemsData = require("src.config.items_data")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local Inventory = require("src.items.inventory")
local VendorStock = require("src.items.vendor_stock")
local ShipFuel = require("src.galaxy.ship_fuel")
local PlayerStats = require("src.player.player_stats")
local UIButtons = require("src.ui.ui_buttons")

local UIDepotPanel = {}

local function rentLoanerItem(session, loaner)
    local state = session.state
    local item
    if loaner.slotType == "grapple" then
        item = ItemFactory.makeGrappleHook(math.random(1, 999999), 1, 1, true, loaner.grappleId or loaner.sub)
    elseif loaner.slotType == "pack" then
        item = ItemFactory.makePack(math.random(1, 999999), 1, 1, true, loaner.sub)
    else
        item = ItemFactory.makeWeapon(math.random(1, 999999), 1, 1, true, loaner.kind, loaner.sub)
    end

    Inventory.tryAddToBackpack(state, { kind = "item", item = item }, session.player, PlayerStats.recalculate)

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
                if session.player then PlayerStats.recalculate(state, session.player) end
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
    local curFuel = ShipFuel.totalPower(state.ship)
    local maxFuel = ShipFuel.maxPower(state.ship)
    local freeLY = ShipFuel.freeSpace(state.ship)

    love.graphics.setColor(Fuels.COLOR)
    love.graphics.print(string.format("FUEL DEPOT (%.1f / %.0f LY  |  %d px / LY)", curFuel, maxFuel, Fuels.COST_PER_LY), x, y)

    local ry1 = y + 26
    local stepLY = math.min(10, freeLY)
    local stepCost = ShipFuel.costForAmount(stepLY)
    local canBuyStep = freeLY > 0.05 and state.pixels >= stepCost
    local stepLabel = freeLY > 0.05
        and string.format("Refuel +%.1f LY  (%d px)", stepLY, stepCost)
        or "Ship Fuel Tank Full"

    UIButtons.draw("buy_fuel_10", x, ry1, width, 34, stepLabel, function()
        if freeLY > 0.05 and state.pixels >= stepCost then
            local added = ShipFuel.addFuel(state.ship, stepLY)
            state.pixels = state.pixels - stepCost
            session:toast(string.format("Refueled +%.1f LY!", added))
            AssetLoader.playSound(session.assets, "cash")
            session:save()
        end
    end, nil, canBuyStep)

    local ry2 = ry1 + 42
    local fillCost = ShipFuel.costForAmount(freeLY)
    local canFill = freeLY > 0.05 and state.pixels >= fillCost
    local fillLabel = freeLY > 0.05
        and string.format("Fill Tank (+%.1f LY  |  %d px)", freeLY, fillCost)
        or "Tank at 100% Capacity"

    UIButtons.draw("buy_fuel_fill", x, ry2, width, 34, fillLabel, function()
        if freeLY > 0.05 and state.pixels >= fillCost then
            local added = ShipFuel.addFuel(state.ship, freeLY)
            state.pixels = state.pixels - fillCost
            session:toast(string.format("Tank filled (+%.1f LY)!", added))
            AssetLoader.playSound(session.assets, "cash")
            session:save()
        end
    end, { 0.18, 0.42, 0.56 }, canFill)

    return ry2 + 44
end

function UIDepotPanel.drawCrateAndStimButtons(session, x, y, width, currentThreat, includeStim)
    local state = session.state
    if includeStim then
        UIButtons.draw("buy_stim", x, y, width, 34, string.format("Buy Health Stim (%d px)", Constants.STIM_COST), function()
            if state.pixels >= Constants.STIM_COST then
                state.pixels = state.pixels - Constants.STIM_COST
                state.stims = state.stims + 1
                PlayerStats.recalculate(state, session.player) -- bought stims immediately add carry weight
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
    UIDepotPanel.drawCrateAndStimButtons(session, rightX, afterFuelY + 12, rightW, currentThreat, true)
end

return UIDepotPanel
