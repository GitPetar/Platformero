-- =============================================================================
-- UI KEYBINDS PANEL
-- Clean modal opened from Pause Menu -> Controls / Keybinds.
-- Click any action's key button, then press any key to rebind (Esc cancels).
-- =============================================================================

local Keybinds = require("src.core.keybinds")
local UIButtons = require("src.ui.ui_buttons")

local UIKeybindsPanel = {}

function UIKeybindsPanel.handleKeyPress(session, key)
    if not session.controlsOpen then return false end

    if session.rebindingAction then
        if key == "escape" then
            session.rebindingAction = nil
            session:toast("Rebind canceled.")
            return true
        end
        Keybinds.setKey(session.state, session.rebindingAction, key)
        session:toast("Bound " .. string.upper(session.rebindingAction) .. " -> [" .. Keybinds.label(session.state, session.rebindingAction) .. "]")
        session.rebindingAction = nil
        session:save()
        return true
    end

    if key == "escape" then
        session.controlsOpen = false
        return true
    end

    return false
end

function UIKeybindsPanel.draw(session, screenWidth, screenHeight)
    if not session.controlsOpen or not session.state then return end

    local panelW, panelH = 540, 468
    local px = math.floor((screenWidth - panelW) * 0.5)
    local py = math.floor((screenHeight - panelH) * 0.5)

    love.graphics.setColor(0.07, 0.10, 0.17, 0.98)
    love.graphics.rectangle("fill", px, py, panelW, panelH, 8, 8)
    love.graphics.setColor(0.42, 0.78, 0.98, 1)
    love.graphics.rectangle("line", px, py, panelW, panelH, 8, 8)

    love.graphics.setColor(0.45, 0.88, 1.0, 1)
    love.graphics.printf("CONTROLS & KEYBINDS", px, py + 16, panelW, "center")
    love.graphics.setColor(0.74, 0.82, 0.92, 0.9)
    local subtitle = session.rebindingAction
        and ("Press any key for [" .. string.upper(session.rebindingAction) .. "]  (Esc to cancel)")
        or "Click any key button to rebind. Arrow keys & Middle-Click Grapple stay active."
    love.graphics.printf(subtitle, px + 18, py + 38, panelW - 36, "center")

    -- 2-column grid of remappable actions
    local colW = 244
    local rowH = 44
    local startY = py + 72

    for index, action in ipairs(Keybinds.ACTIONS) do
        local col = (index - 1) % 2
        local row = math.floor((index - 1) / 2)
        local rx = px + 20 + col * (colW + 12)
        local ry = startY + row * rowH

        love.graphics.setColor(0.11, 0.15, 0.23, 0.9)
        love.graphics.rectangle("fill", rx, ry, colW, 36, 4, 4)

        love.graphics.setColor(0.88, 0.93, 0.98, 1)
        love.graphics.print(action.label, rx + 10, ry + 11)

        local isWaiting = (session.rebindingAction == action.id)
        local btnLabel = isWaiting and "..." or Keybinds.label(session.state, action.id)
        local btnColor = isWaiting and { 0.72, 0.48, 0.14 } or { 0.18, 0.34, 0.52 }

        UIButtons.draw("kb_" .. action.id, rx + colW - 86, ry + 4, 80, 28, btnLabel, function()
            session.rebindingAction = action.id
        end, btnColor)
    end

    -- Footer buttons: Reset Defaults & Back
    local footerY = py + panelH - 52
    UIButtons.draw("kb_reset", px + 24, footerY, 180, 34, "Reset Defaults", function()
        Keybinds.resetToDefaults(session.state)
        session.rebindingAction = nil
        session:save()
        session:toast("Controls reset to defaults.")
    end, { 0.46, 0.24, 0.22 })

    UIButtons.draw("kb_back", px + panelW - 204, footerY, 180, 34, "Back to Pause", function()
        session.rebindingAction = nil
        session.controlsOpen = false
    end, { 0.18, 0.48, 0.36 })
end

return UIKeybindsPanel
