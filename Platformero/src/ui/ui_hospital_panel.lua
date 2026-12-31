-- =============================================================================
-- UI HOSPITAL & HUB BANK PANEL (v0.29.0)
-- Handles virtual Corporate Debt, Health Stims, and Hub-localized physical
-- Bank vaults (deposit, withdraw, and paid LY x bulk transfer between Hubs).
-- Reclamation / Impound has been removed completely.
-- =============================================================================

local Constants = require("src.config.constants")
local ItemsData = require("src.config.items_data")
local ItemFactory = require("src.items.item_factory")
local AssetLoader = require("src.assets.asset_loader")
local GalaxyMap = require("src.galaxy.galaxy_map")
local HubBank = require("src.items.hub_bank")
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
                PlayerStats.recalculate(state, session.player)
                AssetLoader.playSound(session.assets, "cash")
                session:save()
            else
                session:toast("Not enough Pixels!")
            end
        end)
    end
end

function UIHospitalPanel.drawHubBank(session, x, y, width)
    local state = session.state
    local curHubKey = state.currentNodeKey or "0,0"
    local curNode = GalaxyMap.getNodeByKey(state.seed, curHubKey)
    local vault = HubBank.getVault(state, curHubKey)

    love.graphics.setColor(0.95, 0.80, 0.35, 1)
    love.graphics.print(string.format("%s BANK VAULT (%d stored)", string.upper(curNode.name), #vault), x, y)

    local rowY = y + 26
    local maxLocalRows = 5
    for idx = 1, math.min(#vault, maxLocalRows) do
        local entry = vault[idx]
        local item = entry.item
        love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
        love.graphics.rectangle("fill", x, rowY, width, 36, 4, 4)
        love.graphics.setColor(ItemsData.itemColor(item))
        love.graphics.print(ItemFactory.formatName(item), x + 10, rowY + 10)
        UIButtons.draw("bw_" .. idx, x + width - 106, rowY + 4, 98, 28, "Withdraw", function()
            local ok, res = HubBank.withdrawToBackpack(state, session.player, curHubKey, idx, PlayerStats.recalculate)
            if ok then
                AssetLoader.playSound(session.assets, "cash")
                session:save()
            else
                session:toast(res)
            end
        end, { 0.18, 0.48, 0.38 })
        rowY = rowY + 42
    end
    if #vault == 0 then
        love.graphics.setColor(0.58, 0.65, 0.75, 1)
        love.graphics.print("(No items stored at this Hub yet)", x + 4, rowY + 4)
        rowY = rowY + 26
    end

    -- Backpack deposit section
    rowY = rowY + 10
    love.graphics.setColor(0.45, 0.92, 0.72, 1)
    love.graphics.print(string.format("DEPOSIT FROM BACKPACK (%d items)", #(state.backpack or {})), x, rowY)
    rowY = rowY + 24
    local depShown = 0
    for idx, entry in ipairs(state.backpack or {}) do
        if entry and entry.kind == "item" and entry.item and depShown < 4 then
            depShown = depShown + 1
            love.graphics.setColor(0.10, 0.14, 0.22, 0.95)
            love.graphics.rectangle("fill", x, rowY, width, 32, 4, 4)
            love.graphics.setColor(ItemsData.itemColor(entry.item))
            love.graphics.print(ItemFactory.formatName(entry.item), x + 10, rowY + 8)
            UIButtons.draw("bd_" .. idx, x + width - 106, rowY + 2, 98, 28, "Deposit", function()
                local ok, res = HubBank.depositFromBackpack(state, session.player, curHubKey, idx, PlayerStats.recalculate)
                if ok then
                    AssetLoader.playSound(session.assets, "cash")
                    session:save()
                else
                    session:toast(res)
                end
            end, { 0.22, 0.44, 0.66 })
            rowY = rowY + 36
        end
    end

    -- Remote Hub vaults with paid transfer to current Hub
    local remotes = HubBank.listOtherHubsWithItems(state, curHubKey)
    if #remotes > 0 then
        rowY = rowY + 10
        love.graphics.setColor(0.68, 0.80, 1.0, 1)
        love.graphics.print("REMOTE HUB VAULTS (Paid Transfer Here)", x, rowY)
        rowY = rowY + 24
        local remShown = 0
        for _, remote in ipairs(remotes) do
            local rNode = GalaxyMap.getNodeByKey(state.seed, remote.hubKey)
            for idx, entry in ipairs(remote.entries) do
                if entry and entry.item and remShown < 3 then
                    remShown = remShown + 1
                    local fee = HubBank.computeTransferFee(state.seed, remote.hubKey, curHubKey, entry.item)
                    love.graphics.setColor(0.13, 0.15, 0.24, 0.95)
                    love.graphics.rectangle("fill", x, rowY, width, 34, 4, 4)
                    love.graphics.setColor(ItemsData.itemColor(entry.item))
                    love.graphics.print(ItemFactory.formatName(entry.item) .. "  [" .. rNode.name .. "]", x + 10, rowY + 9)
                    UIButtons.draw("bt_" .. remote.hubKey .. "_" .. idx, x + width - 144, rowY + 3, 136, 28, "Transfer (" .. fee .. " px)", function()
                        local ok, res = HubBank.transferItem(state, remote.hubKey, curHubKey, idx)
                        if ok then
                            AssetLoader.playSound(session.assets, "cash")
                            session:toast("Transferred item to " .. curNode.name .. " (-" .. res .. " px)")
                            session:save()
                        else
                            session:toast(res)
                        end
                    end, { 0.42, 0.34, 0.62 }, state.pixels >= fee)
                    rowY = rowY + 38
                end
            end
        end
    end
end

function UIHospitalPanel.drawFullOverlay(session, px, py, pw)
    local leftW = math.min(340, math.floor(pw * 0.36))
    love.graphics.setColor(0.35, 0.95, 1.0, 1)
    love.graphics.print("HOSPITAL & HUB BANK", px + 20, py + 18)
    love.graphics.setColor(0.42, 0.95, 0.65, 1)
    love.graphics.print("Vitals restored to 100%.", px + 20, py + 44)

    UIHospitalPanel.drawDebtControls(session, px + 20, py + 76, true)
    UIHospitalPanel.drawHubBank(session, px + leftW + 30, py + 18, pw - leftW - 50)
end

return UIHospitalPanel
