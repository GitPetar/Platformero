-- =============================================================================
-- UI QoL & SHIP UPGRADES PANEL
-- Single shared upgrade list for both the Ship Bridge tab and the Hub Terminal.
-- =============================================================================

local AssetLoader = require("src.assets.asset_loader")
local UIButtons = require("src.ui.ui_buttons")

local UIQolPanel = {}

local function buildUpgradeList(state)
    return {
        {
            id = "holster2",
            name = "Weapon Holster Mk.II (Unlocks Slot 2)",
            desc = "Carry 2 weapons simultaneously. 1.5s swap animation [1/2/Q].",
            cost = 400,
            done = state.maxWeaponSlots >= 2,
            apply = function() state.maxWeaponSlots = 2 end,
        },
        {
            id = "holster3",
            name = "Weapon Holster Mk.III (Unlocks Slot 3)",
            desc = "Carry 3 weapons simultaneously. 1.5s swap animation [1/2/3/Q].",
            cost = 1100,
            done = state.maxWeaponSlots >= 3,
            req = state.maxWeaponSlots >= 2,
            apply = function() state.maxWeaponSlots = 3 end,
        },
        {
            id = "bp_up",
            name = "Backpack Exo-Frame (+8 Bulk)",
            desc = "Current: " .. state.maxBackpackBulk .. " Bulk (Tier " .. state.backpackTier .. "/3).",
            cost = 220 + state.backpackTier * 200,
            done = state.backpackTier >= 3,
            apply = function()
                state.backpackTier = state.backpackTier + 1
                state.maxBackpackBulk = state.maxBackpackBulk + 8
            end,
        },
        {
            id = "fuel_up",
            name = "Ship Fuel Bay Expansion (+8 Fuel Bulk)",
            desc = "Current: " .. state.ship.maxFuelBulk .. " Bulk (Tier " .. state.fuelBayTier .. "/3).",
            cost = 260 + state.fuelBayTier * 220,
            done = state.fuelBayTier >= 3,
            apply = function()
                state.fuelBayTier = state.fuelBayTier + 1
                state.ship.maxFuelBulk = state.ship.maxFuelBulk + 8
            end,
        },
        {
            id = "scanner",
            name = "Portal & Vault Boss Telemetry Scanner",
            desc = "Displays on-planet HUD compass arrows pointing to nearest Portal & Vault Boss.",
            cost = 300,
            done = state.hasScanner,
            apply = function() state.hasScanner = true end,
        },
    }
end

function UIQolPanel.draw(session, px, py, pw)
    local state = session.state

    love.graphics.setColor(0.45, 0.92, 1.0, 1)
    love.graphics.print("QUALITY-OF-LIFE & SHIP UPGRADES", px + 22, py + 18)

    local upgrades = buildUpgradeList(state)
    for index, upg in ipairs(upgrades) do
        local ry = py + 58 + (index - 1) * 76
        love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
        love.graphics.rectangle("fill", px + 22, ry, pw - 44, 66, 6, 6)

        love.graphics.setColor(upg.done and { 0.42, 0.95, 0.56 } or { 0.95, 0.96, 1 })
        love.graphics.print(upg.name, px + 38, ry + 11)
        love.graphics.setColor(0.75, 0.82, 0.9, 1)
        love.graphics.print(upg.desc, px + 38, ry + 33)

        local canBuy = (not upg.done) and (upg.req == nil or upg.req) and state.pixels >= upg.cost
        local btnLabel = upg.done and "OWNED" or ("BUY  " .. upg.cost .. " px")
        UIButtons.draw("up_" .. upg.id, px + pw - 210, ry + 16, 170, 34, btnLabel, function()
            if state.pixels >= upg.cost then
                state.pixels = state.pixels - upg.cost
                upg.apply()
                AssetLoader.playSound(session.assets, "levelup")
                session:save()
            end
        end, upg.done and { 0.18, 0.42, 0.26 } or nil, canBuy)
    end
end

return UIQolPanel
