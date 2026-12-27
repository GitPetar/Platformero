-- =============================================================================
-- UI HOSPITAL & RECLAMATION PANEL
-- Shared panel for paying off Corporate Debt, buying Health Stims, and
-- reclaiming impounded gear (with Pixels or financed on Debt).
-- =============================================================================

local Constants = require("src.config.constants")
local ItemsData = require("src.config.items_data")
local ItemFactory = require("src.items.item_factory")
local AssetLoader = require("src.assets.asset_loader")
local Inventory = require("src.items.inventory")
local PlayerStats = require("src.player.player_stats")
local UIButtons = require("src.ui.ui_buttons")

local UIHospitalPanel = {}

function UIHospitalPanel.drawDebtControls(session, x, y, includeStimButton)
    local state = session.state

    love.graphics.setColor(state.debt > 0 and { 1.0, 0.45, 0.42 } or { 0.5, 0.9, 0.6 })
    love.graphics.print(string.format("Corporate Debt: %d px (5%% interest / 60s)", state.debt), x, y)

    UIButtons.draw("pay_100", x, y + 28, 150, 32, "Pay 100 px Debt", function()
        local amount = math.min(100, math.min(state.pixels, state.debt))
        state.pixels = state.pixels - amount
        state.debt = state.debt - amount
        session:save()
    end, nil, state.pixels > 0 and state.debt > 0)

    UIButtons.draw("pay_all", x + 160, y + 28, 150, 32, "Pay Off Max Debt", function()
        local amount = math.min(state.pixels, state.debt)
        state.pixels = state.pixels - amount
        state.debt = state.debt - amount
        session:save()
    end, nil, state.pixels > 0 and state.debt > 0)

    if includeStimButton then
        UIButtons.draw("hm_stim", x, y + 76, 240, 36, string.format("Buy Health Stim (%d px)", Constants.STIM_COST), function()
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

function UIHospitalPanel.drawImpoundList(session, x, y, width)
    local state = session.state

    love.graphics.setColor(0.95, 0.80, 0.35, 1)
    love.graphics.print(string.format("IMPOUNDED GEAR (%d items - 50%% value + delivery fee)", #state.impound), x, y)

    for index, entry in ipairs(state.impound) do
        if index <= 7 then
            local ry = y + 28 + (index - 1) * 48
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", x, ry, width, 42, 4, 4)

            love.graphics.setColor(ItemsData.itemColor(entry.item))
            love.graphics.print(ItemFactory.formatName(entry.item), x + 10, ry + 5)
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(
                string.format("50%%:%d + Ship(%.1f LY):%d = %d px", entry.baseHalf, entry.distLY, entry.deliveryFee, entry.reclaimCost),
                x + 10, ry + 22
            )

            UIButtons.draw("rec_" .. index, x + width - 204, ry + 7, 94, 28, "Buy Back", function()
                if state.pixels >= entry.reclaimCost then
                    local ok, err = Inventory.tryAddToBackpack(state, { kind = "item", item = entry.item }, session.player, PlayerStats.recalculate)
                    if ok then
                        state.pixels = state.pixels - entry.reclaimCost
                        table.remove(state.impound, index)
                        AssetLoader.playSound(session.assets, "cash")
                        session:save()
                    else
                        session:toast(err)
                    end
                else
                    session:toast("Need more Pixels (or Finance on Debt)")
                end
            end)

            UIButtons.draw("recd_" .. index, x + width - 102, ry + 7, 94, 28, "On Debt", function()
                local ok, err = Inventory.tryAddToBackpack(state, { kind = "item", item = entry.item }, session.player, PlayerStats.recalculate)
                if ok then
                    state.debt = state.debt + entry.reclaimCost
                    table.remove(state.impound, index)
                    session:toast("Financed on Debt! +" .. entry.reclaimCost .. " px")
                    AssetLoader.playSound(session.assets, "cash")
                    session:save()
                else
                    session:toast(err)
                end
            end, { 0.52, 0.24, 0.24 })
        end
    end
end

function UIHospitalPanel.drawFullOverlay(session, px, py, pw)
    local leftW = math.min(340, math.floor(pw * 0.36))
    love.graphics.setColor(0.35, 0.95, 1.0, 1)
    love.graphics.print("HOSPITAL & RECLAMATION MED-BAY", px + 20, py + 18)
    love.graphics.setColor(0.42, 0.95, 0.65, 1)
    love.graphics.print("Vitals restored to 100%.", px + 20, py + 44)

    UIHospitalPanel.drawDebtControls(session, px + 20, py + 76, true)
    UIHospitalPanel.drawImpoundList(session, px + leftW + 30, py + 18, pw - leftW - 50)
end

return UIHospitalPanel
