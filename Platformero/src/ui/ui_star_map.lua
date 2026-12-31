-- =============================================================================
-- UI STAR MAP
-- Shared Superposition Star Map + right-hand Warp / Portal sidebar used by
-- both the Ship Bridge and the Hub Station Navigation Console.
-- =============================================================================

local Biomes = require("src.config.biomes")
local GalaxyMap = require("src.galaxy.galaxy_map")
local ShipFuel = require("src.galaxy.ship_fuel")
local UIButtons = require("src.ui.ui_buttons")

local UIStarMap = {}

local PORTAL_LABELS = {
    surf_1 = "Surface Landing",
    surf_2 = "Far Side Relay",
    mid_1  = "Cavern Relay A",
    mid_2  = "Cavern Relay B",
    deep_1 = "Vault Gate Alpha",
    deep_2 = "Vault Gate Omega",
}

local function drawDeclutteredLabels(labels, mapZoom)
    table.sort(labels, function(a, b) return a.priority < b.priority end)
    local font = love.graphics.getFont()
    local placedBoxes = {}
    for _, item in ipairs(labels) do
        placedBoxes[#placedBoxes + 1] = { item.x - 24, item.y - 2, 16, 16, true }
    end

    love.graphics.setColor(0.88, 0.92, 0.98, 0.85)
    local maxPriority = mapZoom >= 10 and 3 or (mapZoom >= 7 and 2 or 1)
    for _, item in ipairs(labels) do
        local textW, textH = font:getWidth(item.text), font:getHeight()
        local canPlace = item.priority <= maxPriority
        if canPlace then
            for _, box in ipairs(placedBoxes) do
                local ignoreIconOverlap = box[5] and item.priority <= 1
                if not ignoreIconOverlap
                    and item.x < box[1] + box[3] + 4 and box[1] < item.x + textW + 4
                    and item.y < box[2] + box[4] and box[2] < item.y + textH then
                    canPlace = false
                    break
                end
            end
        end
        if canPlace then
            placedBoxes[#placedBoxes + 1] = { item.x, item.y, textW, textH, false }
            love.graphics.print(item.text, item.x, item.y)
        end
    end
end

function UIStarMap.getMapRect(screenWidth, screenHeight, topY)
    return 24, topY, screenWidth - 390, screenHeight - topY - 24
end

function UIStarMap.handleMouseClick(session, mouseX, mouseY, screenWidth, screenHeight, topY)
    local rx, ry, rw, rh = UIStarMap.getMapRect(screenWidth, screenHeight, topY)
    if mouseX < rx or mouseX > rx + rw or mouseY < ry or mouseY > ry + rh then
        return false
    end

    local cx, cy = rx + rw * 0.5, ry + rh * 0.5
    local worldX = session.mapCX + (mouseX - cx) / session.mapZoom
    local worldY = session.mapCY + (mouseY - cy) / session.mapZoom
    local nodes = GalaxyMap.queryRegion(session.state.seed, worldX - 12, worldY - 12, worldX + 12, worldY + 12)

    local bestNode, bestDist = nil, 2.8
    for _, node in ipairs(nodes) do
        local dist = GalaxyMap.distanceBetween(node.x, node.y, worldX, worldY)
        if dist < bestDist then
            bestNode, bestDist = node, dist
        end
    end
    if bestNode then
        session.selectedNode = bestNode
    end

    session.mapDragging = true
    session.dragLastX = mouseX
    session.dragLastY = mouseY
    return true
end

function UIStarMap.draw(session, screenWidth, screenHeight, topY, isHubOverlay)
    local state = session.state
    local currentNode = GalaxyMap.getNodeByKey(state.seed, state.currentNodeKey)
    local rx, ry, rw, rh = UIStarMap.getMapRect(screenWidth, screenHeight, topY)

    -- Map viewport background & frame
    love.graphics.setColor(0.05, 0.07, 0.12, 0.96)
    love.graphics.rectangle("fill", rx, ry, rw, rh, 8, 8)
    love.graphics.setColor(0.28, 0.48, 0.68, 0.9)
    love.graphics.rectangle("line", rx, ry, rw, rh, 8, 8)
    love.graphics.setScissor(rx + 2, ry + 2, rw - 4, rh - 4)

    local cx, cy = rx + rw * 0.5, ry + rh * 0.5
    for radius = 20, 100, 20 do
        love.graphics.setColor(0.22, 0.34, 0.48, 0.25)
        love.graphics.circle("line", cx + (0 - session.mapCX) * session.mapZoom, cy + (0 - session.mapCY) * session.mapZoom, radius * session.mapZoom)
    end

    local spanX, spanY = (rw * 0.5) / session.mapZoom, (rh * 0.5) / session.mapZoom
    local nodes = GalaxyMap.queryRegion(state.seed, session.mapCX - spanX, session.mapCY - spanY, session.mapCX + spanX, session.mapCY + spanY)
    local labels = {}

    for _, node in ipairs(nodes) do
        local sx = cx + (node.x - session.mapCX) * session.mapZoom
        local sy = cy + (node.y - session.mapCY) * session.mapZoom

        if node.key == currentNode.key then
            love.graphics.setColor(0.30, 0.98, 0.65, 0.9)
            love.graphics.circle("line", sx, sy, 13)
        end
        if session.selectedNode and node.key == session.selectedNode.key then
            love.graphics.setColor(1, 1, 1, 0.95)
            love.graphics.circle("line", sx, sy, 10)
        end

        if node.kind == "hub" then
            love.graphics.setColor(0.32, 0.88, 1.0, 1)
            love.graphics.rectangle("fill", sx - 6, sy - 6, 12, 12)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.rectangle("fill", sx - 1, sy - 4, 2, 8)
            love.graphics.rectangle("fill", sx - 4, sy - 1, 8, 2)
        elseif node.isOmega then
            love.graphics.setColor(1.0, 0.24, 0.92, 1)
            love.graphics.circle("fill", sx, sy, 8)
        elseif node.isStarter then
            local guidePulse = 0.65 + 0.35 * math.sin((state.gameTime or 0) * 5.0)
            if (state.campaignGuideStep or 0) == 2 then
                love.graphics.setColor(1.0, 0.90, 0.32, 0.92 * guidePulse)
                love.graphics.circle("line", sx, sy, 15 + 4 * guidePulse)
                love.graphics.setColor(0.32, 1.0, 0.64, 0.95)
                love.graphics.printf("START HERE", sx - 44, sy - 30, 88, "center")
            end
            love.graphics.setColor(0.32, 0.96, 0.56, 0.9)
            love.graphics.circle("line", sx, sy, 11)
            love.graphics.setColor(Biomes.LIST[node.biomeIdx].planetCol)
            love.graphics.circle("fill", sx, sy, 7)
        else
            love.graphics.setColor(Biomes.LIST[node.biomeIdx].planetCol)
            love.graphics.circle("fill", sx, sy, 5 + node.threat * 0.6)
        end

        local priority = 3
        if node.key == currentNode.key or (session.selectedNode and node.key == session.selectedNode.key) then
            priority = 0
        elseif node.isOmega or node.isStarter then
            priority = 1
        elseif node.kind == "hub" then
            priority = 2
        end
        labels[#labels + 1] = {
            text = node.isOmega and "[OMEGA BOSS]" or (node.isStarter and "[STARTER] Verdant Prime" or node.name),
            x = sx + 10,
            y = sy - 6,
            priority = priority,
        }
    end

    drawDeclutteredLabels(labels, session.mapZoom)
    love.graphics.setScissor()

    -- Omega compass hint
    local omegaDist = GalaxyMap.distanceBetween(currentNode.x, currentNode.y, GalaxyMap.OMEGA_POS.x, GalaxyMap.OMEGA_POS.y)
    love.graphics.setColor(1.0, 0.30, 0.92, 0.95)
    love.graphics.print(string.format("[OMEGA SIGNAL: 68,51 | %.1f LY from Ship]  (Drag map / Scroll zoom)", omegaDist), rx + 12, ry + rh - 24)

    -- Right Sidebar: Selected Star & Warp / Portal actions
    local px, py, pw, ph = screenWidth - 350, topY, 326, screenHeight - topY - 24
    love.graphics.setColor(0.08, 0.11, 0.18, 0.96)
    love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
    love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
    love.graphics.rectangle("line", px, py, pw, ph, 8, 8)

    local selected = session.selectedNode or currentNode
    local distLY = GalaxyMap.distanceBetween(currentNode.x, currentNode.y, selected.x, selected.y)
    local nearestHub, hubDist = GalaxyMap.nearestHub(state.seed, selected.x, selected.y)
    local fuelPower = ShipFuel.totalPower(state.ship)

    love.graphics.setColor(selected.isOmega and { 1, 0.3, 0.92 } or (selected.kind == "hub" and { 0.35, 0.9, 1 } or { 0.95, 0.95, 1 }))
    love.graphics.print(selected.name, px + 16, py + 16)
    love.graphics.setColor(0.78, 0.84, 0.92, 1)
    love.graphics.print(selected.kind == "hub" and "Type: Hospital & Hub Bank Station" or (selected.isStarter and ("Starter Planet — " .. Biomes.LIST[selected.biomeIdx].name) or ("Biome: " .. Biomes.LIST[selected.biomeIdx].name)), px + 16, py + 40)
    love.graphics.print(string.format("Threat Tier: %d / 5", selected.threat), px + 16, py + 60)
    love.graphics.print(string.format("Coords: (%.1f, %.1f)  |  Dist: %.1f LY", selected.x, selected.y, distLY), px + 16, py + 80)
    love.graphics.print(string.format("Nearest Hub: %s (%.1f LY)", nearestHub.name, hubDist), px + 16, py + 100)
    love.graphics.print(string.format("Fuel Power: %.1f / %.1f needed", fuelPower, distLY), px + 16, py + 124)

    if selected.key ~= currentNode.key then
        local canJump = fuelPower + 0.001 >= distLY
        UIButtons.draw("warp_go", px + 16, py + 154, pw - 32, 40, string.format("WARP JUMP (%.1f LY)", distLY), function()
            session:warpToNode(selected)
        end, canJump and { 0.18, 0.56, 0.78 } or { 0.35, 0.2, 0.2 }, canJump)
    elseif isHubOverlay then
        love.graphics.setColor(0.45, 0.92, 0.72, 1)
        love.graphics.printf("Currently Docked Inside\n" .. currentNode.name, px + 16, py + 162, pw - 32, "center")
        UIButtons.draw("hub_back_in", px + 16, py + 206, pw - 32, 38, "Return to Station Interior", function()
            session.hubOverlay = nil
        end, { 0.18, 0.58, 0.38 })
        if (state.campaignGuideStep or 0) == 2 and currentNode.key == "0,0" then
            UIButtons.draw("guide_sel_starter", px + 16, py + 254, pw - 32, 38, "Select [STARTER] Verdant Prime ->", function()
                local starter = GalaxyMap.collapseCell(state.seed, 1, 0)
                if starter then
                    session.selectedNode = starter
                    session.mapCX = starter.x
                    session.mapCY = starter.y
                end
            end, { 0.16, 0.52, 0.62 })
        end
    elseif currentNode.kind == "planet" then
        love.graphics.setColor(0.45, 0.92, 0.72, 1)
        love.graphics.print("UNLOCKED BEAM PORTALS:", px + 16, py + 160)
        local unlocked = state.unlockedPortals[currentNode.key] or { surf_1 = true }
        local row = 0
        for portalId, isOn in pairs(unlocked) do
            if isOn and row < 6 then
                UIButtons.draw("bp_" .. portalId, px + 16, py + 186 + row * 38, pw - 32, 32, "Beam -> " .. (PORTAL_LABELS[portalId] or portalId), function()
                    session:beamDown(portalId)
                end, { 0.18, 0.58, 0.40 })
                row = row + 1
            end
        end
    end

    if not isHubOverlay and currentNode.kind == "planet" then
        UIButtons.draw("tow_btn", px + 16, py + ph - 58, pw - 32, 38, "Emergency Tow to Hub (Debt)", function()
            session:emergencyTow()
        end, { 0.58, 0.22, 0.22 })
    end

    if state.victory then
        love.graphics.setColor(1.0, 0.86, 0.25, 1)
        love.graphics.printf("VICTORY! FINAL BOSS DEFEATED", px + 16, py + ph - 98, pw - 32, "center")
    end
end

return UIStarMap
