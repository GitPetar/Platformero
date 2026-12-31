-- =============================================================================
-- UI SCREENS
-- High-level screen shells: Title Screen, Pause Menu (with Controls / Keybinds),
-- Death Modal, Toast Banner, Ship Bridge Shell, and Hub Terminal Overlay Shell.
-- =============================================================================

local Constants = require("src.config.constants")
local BuildFlags = require("src.config.build_flags")
local Random = require("src.core.random")
local SaveGame = require("src.core.save_game")
local GameState = require("src.core.game_state")
local Keybinds = require("src.core.keybinds")
local Music = require("src.core.music")
local GalaxyMap = require("src.galaxy.galaxy_map")
local ShipFuel = require("src.galaxy.ship_fuel")
local UIButtons = require("src.ui.ui_buttons")
local UIStarMap = require("src.ui.ui_star_map")
local UICargoPanel = require("src.ui.ui_cargo_panel")
local UIHospitalPanel = require("src.ui.ui_hospital_panel")
local UIDepotPanel = require("src.ui.ui_depot_panel")
local UIQolPanel = require("src.ui.ui_qol_panel")
local UIKeybindsPanel = require("src.ui.ui_keybinds_panel")
local UIStyle = require("src.ui.ui_style")
local Tutorial = require("src.game.tutorial")

local UIScreens = {}

local function drawStarfieldBackdrop(screenWidth, screenHeight)
    love.graphics.setColor(0.03, 0.04, 0.08, 1)
    love.graphics.rectangle("fill", 0, 0, screenWidth, screenHeight)
    for index = 1, Constants.STAR_BG_COUNT do
        local sx = Random.makeHash(7, index, 1) % screenWidth
        local sy = Random.makeHash(7, index, 2) % screenHeight
        love.graphics.setColor(0.85, 0.90, 1.0, 0.35 + (index % 4) * 0.15)
        love.graphics.rectangle("fill", sx, sy, 2, 2)
    end
end

function UIScreens.drawToast(session, screenWidth)
    if session.toastTimer <= 0 then return end
    love.graphics.setColor(0.06, 0.10, 0.18, math.min(0.95, session.toastTimer * 1.4))
    love.graphics.rectangle("fill", screenWidth * 0.5 - 230, 62, 460, 30, 5, 5)
    love.graphics.setColor(1.0, 0.92, 0.45, math.min(1, session.toastTimer * 1.5))
    love.graphics.printf(session.toastMsg, screenWidth * 0.5 - 222, 70, 444, "center")
end

function UIScreens.drawTitleScreen(session, screenWidth, screenHeight)
    drawStarfieldBackdrop(screenWidth, screenHeight)

    local panelW = Constants.TITLE_PANEL_WIDTH
    local extraRows = (session.state and 1 or 0) + (BuildFlags.ENABLE_TEST_ARENA and 2 or 1)
    local panelH = Constants.TITLE_PANEL_HEIGHT + extraRows * Constants.TITLE_BUTTON_GAP
    local px = math.floor((screenWidth - panelW) * 0.5)
    local py = math.floor((screenHeight - panelH) * 0.5)

    UIStyle.drawGlassPanel(px, py, panelW, panelH, { 0.42, 0.72, 0.95 }, 0.96)

    UIStyle.setFont("title")
    love.graphics.setColor(0.45, 0.90, 1.0, 1)
    love.graphics.printf("STARSTRIDER", px, py + 18, panelW, "center")
    UIStyle.setFont("tiny")
    love.graphics.setColor(0.76, 0.86, 0.96, 0.90)
    love.graphics.printf("CORPORATE FRONTIER  •  NEWTONIAN ACTION-PLATFORMER", px, py + 48, panelW, "center")
    UIStyle.resetFont()

    love.graphics.setColor(0.11, 0.15, 0.24, 0.92)
    love.graphics.rectangle("fill", px + 36, py + 78, panelW - 72, 54, 5, 5)
    if session.savedPreview then
        local savedNode = GalaxyMap.getNodeByKey(session.savedPreview.seed, session.savedPreview.currentNodeKey)
        love.graphics.setColor(0.92, 0.96, 1.0, 0.95)
        love.graphics.printf(
            string.format("Saved Game: LVL %d  |  %d px  |  Debt: %d px\nLocation: %s",
                session.savedPreview.level or 1, session.savedPreview.pixels or 0, session.savedPreview.debt or 0, savedNode.name),
            px + 44, py + 88, panelW - 88, "center"
        )
    else
        love.graphics.setColor(0.65, 0.70, 0.80, 0.9)
        love.graphics.printf("No saved game found.", px + 44, py + 97, panelW - 88, "center")
    end

    local bx = math.floor((screenWidth - Constants.TITLE_BUTTON_WIDTH) * 0.5)
    local by = py + 150
    local isFreshStranger = (session.savedPreview == nil and session.state == nil)

    if session.state ~= nil then
        UIButtons.draw("t_resume", bx, by, Constants.TITLE_BUTTON_WIDTH, Constants.TITLE_BUTTON_HEIGHT, "Resume Current Session", function()
            session.titleOpen = false
        end)
        by = by + Constants.TITLE_BUTTON_GAP
    end

    if isFreshStranger then
        UIButtons.draw("t_tut", bx, by, Constants.TITLE_BUTTON_WIDTH, Constants.TITLE_BUTTON_HEIGHT, "Play Tutorial: Proving Grounds (Recommended)", function()
            session:enterTutorialMission()
        end, { 0.14, 0.58, 0.48 })
        by = by + Constants.TITLE_BUTTON_GAP
    end

    UIButtons.draw("t_new", bx, by, Constants.TITLE_BUTTON_WIDTH, Constants.TITLE_BUTTON_HEIGHT, "Start New Campaign", function()
        session:activateState(GameState.new(), true)
        session.savedPreview = session.state
        session:toast("New campaign started at Aegis Central Hub!")
    end, { 0.22, 0.42, 0.64 })
    by = by + Constants.TITLE_BUTTON_GAP

    UIButtons.draw("t_load", bx, by, Constants.TITLE_BUTTON_WIDTH, Constants.TITLE_BUTTON_HEIGHT,
        session.savedPreview and "Continue Saved Game" or "Load Saved Game", function()
        local loaded = SaveGame.read() or session.savedPreview
        if loaded then
            session:activateState(loaded, false)
            session:toast("Saved game loaded.")
        else
            session:toast("No valid save found.")
        end
    end, { 0.18, 0.48, 0.34 }, session.savedPreview ~= nil)
    by = by + Constants.TITLE_BUTTON_GAP

    if not isFreshStranger then
        UIButtons.draw("t_tut", bx, by, Constants.TITLE_BUTTON_WIDTH, Constants.TITLE_BUTTON_HEIGHT, "Play Tutorial: Proving Grounds", function()
            session:enterTutorialMission()
        end, { 0.14, 0.54, 0.46 })
        by = by + Constants.TITLE_BUTTON_GAP
    end

    if BuildFlags.ENABLE_TEST_ARENA then
        UIButtons.draw("t_arena", bx, by, Constants.TITLE_BUTTON_WIDTH, Constants.TITLE_BUTTON_HEIGHT, "Physics Sandbox & Shooting Range", function()
            session:enterTestArena()
        end, { 0.20, 0.34, 0.44 })
        by = by + Constants.TITLE_BUTTON_GAP
    end

    UIButtons.draw("t_quit", bx, by, Constants.TITLE_BUTTON_WIDTH, Constants.TITLE_BUTTON_HEIGHT, "Quit", function()
        love.event.quit(0)
    end, { 0.38, 0.18, 0.20 })
end

function UIScreens.drawDeathModal(session, screenWidth, screenHeight, inHub)
    if not session.deathModal or not session.state.lastDeathReport then return end
    local report = session.state.lastDeathReport

    love.graphics.setColor(0, 0, 0, 0.72)
    love.graphics.rectangle("fill", 0, 0, screenWidth, screenHeight)

    local mw, mh = 540, 260
    local mx, my = (screenWidth - mw) * 0.5, (screenHeight - mh) * 0.5
    love.graphics.setColor(0.10, 0.12, 0.18, 0.98)
    love.graphics.rectangle("fill", mx, my, mw, mh, 10, 10)
    love.graphics.setColor(1.0, 0.36, 0.36, 1)
    love.graphics.rectangle("line", mx, my, mw, mh, 10, 10)
    love.graphics.printf("RESUSCITATED AT " .. string.upper(report.hubName), mx, my + 24, mw, "center")

    local tipLine = inHub
        and "Tip: Visit the Hub Bank to store spare gear safely before beaming down."
        or "Tip: Use the Hub Bank to store spare gear or buy replacements at the Depot."

    love.graphics.setColor(0.92, 0.94, 0.98, 1)
    love.graphics.printf(string.format(
        "Origin: %s (%.1f LY away)\n\nFlat Healing Bill: %d px\nPhysical Items Dropped: %d (at death site)\nStarter gear issued. Current Debt: %d px (5%% / 60s)\n\n%s",
        report.originName, report.distLY, report.medFee, report.droppedCount or 0, report.debtNow, tipLine
    ), mx + 26, my + 60, mw - 52, "left")

    local btnLabel = inHub and "Wake Up in Med-Bay" or "Go to Hospital Counter"
    UIButtons.draw("dm_ok", mx + mw * 0.5 - 100, my + mh - 54, 200, 36, btnLabel, function()
        session.deathModal = false
        if not inHub then session.uiTab = "hub" end
    end, { 0.22, 0.52, 0.74 })
end

function UIScreens.drawPauseMenu(session, screenWidth, screenHeight)
    if not session.pauseOpen then return end

    love.graphics.setColor(0, 0, 0, 0.72)
    love.graphics.rectangle("fill", 0, 0, screenWidth, screenHeight)

    if session.controlsOpen then
        UIKeybindsPanel.draw(session, screenWidth, screenHeight)
        return
    end

    local panelW, panelH = Constants.PAUSE_PANEL_WIDTH, Constants.PAUSE_PANEL_HEIGHT
    local mx = math.floor((screenWidth - panelW) * 0.5)
    local my = math.floor((screenHeight - panelH) * 0.5)
    local bx = mx + math.floor((panelW - Constants.PAUSE_BUTTON_WIDTH) * 0.5)
    local hasSave = SaveGame.hasSaveFile()

    love.graphics.setColor(0.08, 0.11, 0.18, 0.98)
    love.graphics.rectangle("fill", mx, my, panelW, panelH, 8, 8)
    love.graphics.setColor(0.42, 0.72, 0.95, 1)
    love.graphics.rectangle("line", mx, my, panelW, panelH, 8, 8)
    love.graphics.printf("PAUSED", mx, my + 20, panelW, "center")

    local gap = Constants.PAUSE_BUTTON_GAP
    local bw, bh = Constants.PAUSE_BUTTON_WIDTH, Constants.PAUSE_BUTTON_HEIGHT
    local muteKey = Keybinds.label(session.state, "mute")

    UIButtons.draw("p_res", bx, my + 56, bw, bh, "Resume", function()
        session.pauseOpen = false
    end)
    local isNonSaving = session.isTestArena or session.isTutorialMission
    UIButtons.draw("p_sav", bx, my + 56 + gap, bw, bh,
        session.isTutorialMission and "Save Game (Tutorial)" or (session.isTestArena and "Save Game (Sandbox)" or "Save Game"), function()
        if isNonSaving then
            session:toast("Saving is disabled during Tutorial / Sandbox.")
            return
        end
        session:save()
        session.savedPreview = session.state
        session:toast("Saved!")
        session.pauseOpen = false
    end, nil, not isNonSaving)
    UIButtons.draw("p_load", bx, my + 56 + gap * 2, bw, bh,
        session.isTutorialMission and "Respawn at Checkpoint" or "Load Saved Game", function()
        if session.isTutorialMission then
            session:restartTutorialCheckpoint()
            session.pauseOpen = false
            session:toast("Returned to last checkpoint.")
            return
        end
        local loaded = SaveGame.read()
        if loaded then
            session:activateState(loaded, false)
            session:toast("Saved game loaded.")
        else
            session:toast("No valid save found.")
        end
    end, { 0.18, 0.48, 0.34 }, session.isTutorialMission or hasSave)
    UIButtons.draw("p_ctrl", bx, my + 56 + gap * 3, bw, bh, "Controls / Keybinds", function()
        session.controlsOpen = true
        session.rebindingAction = nil
    end, { 0.22, 0.42, 0.64 })
    UIButtons.draw("p_new", bx, my + 56 + gap * 4, bw, bh,
        isNonSaving and "Skip to Campaign" or "Start New Game", function()
        if isNonSaving then
            session:completeTutorialMission()
        else
            session:activateState(GameState.new(), true)
            session.savedPreview = session.state
            session:toast("New game started at Aegis Central Hub!")
        end
    end, isNonSaving and { 0.16, 0.54, 0.40 } or { 0.52, 0.22, 0.22 })
    UIButtons.draw("p_menu", bx, my + 56 + gap * 5, bw, bh, "Main Menu", function()
        session.pauseOpen = false
        session.controlsOpen = false
        session.savedPreview = SaveGame.read()
        session.titleOpen = true
    end)
    UIButtons.draw("p_mus", bx, my + 56 + gap * 6, bw, bh, "Music: " .. (Music.muted and ("OFF [" .. muteKey .. "]") or ("ON [" .. muteKey .. "]")), function()
        Music.toggleMute(session.assets, session.state, session.titleOpen)
    end)
end

function UIScreens.drawBridgeUI(session, screenWidth, screenHeight)
    local state = session.state
    local curNode = GalaxyMap.getNodeByKey(state.seed, state.currentNodeKey)

    drawStarfieldBackdrop(screenWidth, screenHeight)

    -- Top Status Bar
    love.graphics.setColor(0.08, 0.11, 0.18, 0.95)
    love.graphics.rectangle("fill", 0, 0, screenWidth, 56)
    love.graphics.setColor(0.45, 0.88, 1.0, 1)
    love.graphics.print("STARSTRIDER // " .. curNode.name .. (curNode.kind == "hub" and " [MED-HUB]" or (" [THREAT " .. curNode.threat .. "]")), 20, 10)
    love.graphics.setColor(0.95, 0.88, 0.45, 1)
    love.graphics.print(string.format("Pixels: %d px   |   LVL %d   |   Fuel: %.1f / %.0f LY",
        state.pixels, state.level, ShipFuel.totalPower(state.ship), ShipFuel.maxPower(state.ship)), 20, 31)

    local interestIn = math.max(0, math.ceil(state.nextInterestTime - state.gameTime))
    love.graphics.setColor(state.debt > 0 and { 1.0, 0.36, 0.34 } or { 0.5, 0.9, 0.6 })
    love.graphics.printf(
        state.debt > 0 and string.format("DEBT: %d px (5%% in %ds)", state.debt, interestIn) or "DEBT: 0 px (Clear)",
        screenWidth - 310, 19, 290, "right"
    )

    -- Bridge Navigation Tabs
    local activeCol = { 0.22, 0.48, 0.72 }
    UIButtons.draw("tab_map",   20,  68, 170, 36, "Star Map (Superpos.)", function() session.uiTab = "map" end, session.uiTab == "map" and activeCol or nil)
    UIButtons.draw("tab_cargo", 200, 68, 170, 36, "Cargo / Gear / Stats", function() session.uiTab = "cargo" end, session.uiTab == "cargo" and activeCol or nil)
    UIButtons.draw("tab_hub",   380, 68, 190, 36, "Hospital & Bank", function() session.uiTab = "hub" end, session.uiTab == "hub" and activeCol or nil, curNode.kind == "hub")
    UIButtons.draw("tab_qol",   580, 68, 170, 36, "QoL Upgrades", function() session.uiTab = "qol" end, session.uiTab == "qol" and activeCol or nil, curNode.kind == "hub")

    if curNode.kind == "planet" then
        UIButtons.draw("beam_down", screenWidth - 220, 68, 200, 36, "BEAM DOWN TO PLANET", function()
            session:beamDown("surf_1")
        end, { 0.18, 0.62, 0.40 })
    elseif curNode.kind == "hub" then
        UIButtons.draw("enter_hub", screenWidth - 220, 68, 200, 36, "ENTER HUB STATION", function()
            session:enterHub("dock")
        end, { 0.18, 0.62, 0.40 })
    end

    -- Active Tab Body
    local px, py, pw, ph = 24, 118, screenWidth - 48, screenHeight - 144
    if session.uiTab == "map" then
        UIStarMap.draw(session, screenWidth, screenHeight, 118, false)
        Tutorial.drawMapBanner(session, screenWidth, screenHeight)
    elseif session.uiTab == "cargo" then
        UICargoPanel.draw(session, px, py, pw, ph)
    elseif session.uiTab == "hub" then
        love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
        love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
        love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
        love.graphics.rectangle("line", px, py, pw, ph, 8, 8)

        UIHospitalPanel.drawDebtControls(session, px + 18, py + 16, false)
        UIHospitalPanel.drawHubBank(session, px + 18, py + 92, 580)

        local rightX = px + 630
        local rightW = pw - 648
        local afterLoanersY = UIDepotPanel.drawLoanerList(session, rightX, py + 16, rightW)
        local afterFuelY = UIDepotPanel.drawFuelShop(session, rightX, afterLoanersY + 10, rightW)
        UIDepotPanel.drawCrateAndStimButtons(session, rightX, afterFuelY + 10, rightW, curNode.threat, true)
    elseif session.uiTab == "qol" then
        love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
        love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
        love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
        love.graphics.rectangle("line", px, py, pw, ph, 8, 8)
        UIQolPanel.draw(session, px, py, pw)
    end

    UIScreens.drawDeathModal(session, screenWidth, screenHeight, false)
end

function UIScreens.drawHubOverlay(session, screenWidth, screenHeight)
    local state = session.state
    local curNode = GalaxyMap.getNodeByKey(state.seed, state.currentNodeKey)

    love.graphics.setColor(0, 0, 0, 0.68)
    love.graphics.rectangle("fill", 0, 0, screenWidth, screenHeight)

    -- Top Status Bar + Return button
    love.graphics.setColor(0.08, 0.11, 0.18, 0.96)
    love.graphics.rectangle("fill", 0, 0, screenWidth, 56)
    love.graphics.setColor(0.45, 0.88, 1.0, 1)
    love.graphics.print("STARSTRIDER // " .. curNode.name .. " [MED-HUB]", 20, 10)
    love.graphics.setColor(0.95, 0.88, 0.45, 1)
    love.graphics.print(string.format("Pixels: %d px   |   Debt: %d px   |   Fuel: %.1f / %.0f LY",
        state.pixels, state.debt, ShipFuel.totalPower(state.ship), ShipFuel.maxPower(state.ship)), 20, 31)
    UIButtons.draw("hub_ret", screenWidth - 250, 10, 230, 36, "RETURN TO STATION [Esc]", function()
        session.hubOverlay = nil
    end, { 0.18, 0.58, 0.38 })

    if session.hubOverlay == "map" then
        UIStarMap.draw(session, screenWidth, screenHeight, 72, true)
        Tutorial.drawMapBanner(session, screenWidth, screenHeight)
        return
    end

    local px, py, pw, ph = 24, 72, screenWidth - 48, screenHeight - 96
    love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
    love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
    love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
    love.graphics.rectangle("line", px, py, pw, ph, 8, 8)

    if session.hubOverlay == "med" then
        UIHospitalPanel.drawFullOverlay(session, px, py, pw)
    elseif session.hubOverlay == "depot" then
        UIDepotPanel.drawFullOverlay(session, px, py, pw, curNode.threat)
    elseif session.hubOverlay == "qol" then
        UIQolPanel.draw(session, px, py, pw)
    end
end

return UIScreens
