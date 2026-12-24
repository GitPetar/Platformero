-- =============================================================================
-- UI PLANET & HUB HUD
-- Draws player vitals (HP/EN/XP/Pixels/Debt), weapon hotbar, grappling hook
-- status badge, Boss HP bar, Telemetry Scanner, [E] context prompts, and
-- bottom control hints.
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local ItemsData = require("src.config.items_data")
local ItemFactory = require("src.items.item_factory")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")

local UIPlanetHud = {}

local function drawVitalsBox(state, player)
    love.graphics.setColor(0.06, 0.08, 0.14, 0.84)
    love.graphics.rectangle("fill", 14, 14, 290, 92, 6, 6)

    -- HP bar
    love.graphics.setColor(0.24, 0.08, 0.08, 1)
    love.graphics.rectangle("fill", 26, 26, 200, 16, 3, 3)
    love.graphics.setColor(0.94, 0.26, 0.28, 1)
    love.graphics.rectangle("fill", 26, 26, 200 * math.max(0, player.hp / player.maxHP), 16, 3, 3)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("HP %d/%d", math.ceil(player.hp), player.maxHP), 32, 27)

    -- Energy bar
    love.graphics.setColor(0.06, 0.16, 0.26, 1)
    love.graphics.rectangle("fill", 26, 48, 200, 14, 3, 3)
    love.graphics.setColor(0.24, 0.82, 1.0, 1)
    love.graphics.rectangle("fill", 26, 48, 200 * math.max(0, player.energy / player.maxEnergy), 14, 3, 3)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("EN %d/%d", math.floor(player.energy), player.maxEnergy), 32, 48)

    -- Level, Pixels, Stims, Debt, XP
    love.graphics.setColor(0.95, 0.88, 0.42, 1)
    love.graphics.print(string.format("LVL %d | %d px | Stims:%d [H]", state.level, state.pixels, state.stims), 26, 68)
    if state.debt > 0 then
        love.graphics.setColor(1.0, 0.36, 0.34, 1)
        love.graphics.print(string.format("DEBT: %d px", state.debt), 26, 86)
    end
    love.graphics.setColor(0.42, 0.92, 0.72, 1)
    love.graphics.print(string.format("XP\n%d%%", math.floor((state.xp / state.xpNext) * 100)), 238, 28)
    if state.statPoints > 0 then
        love.graphics.setColor(1, 0.85, 0.22, 1)
        love.graphics.print("+" .. state.statPoints .. " PTS", 236, 68)
    end
end

local function drawWeaponAndGrappleHotbar(state, player, screenWidth, screenHeight)
    local slotW, gap = 210, 10
    local grappleW = 190
    local totalW = slotW * state.maxWeaponSlots + gap * state.maxWeaponSlots + grappleW
    local startX = (screenWidth - totalW) * 0.5
    local barY = screenHeight - 82

    -- Weapon Slots (1..maxWeaponSlots)
    for slot = 1, state.maxWeaponSlots do
        local bx = startX + (slot - 1) * (slotW + gap)
        local weapon = state.weaponSlots[slot]
        local isActive = (slot == player.activeSlot)
        love.graphics.setColor(0.06, 0.08, 0.14, 0.88)
        love.graphics.rectangle("fill", bx, barY, slotW, 54, 5, 5)
        love.graphics.setColor(isActive and { 0.98, 0.82, 0.25 } or { 0.32, 0.42, 0.56 })
        love.graphics.rectangle("line", bx, barY, slotW, 54, 5, 5)

        if weapon then
            love.graphics.setColor(ItemsData.RARITIES[weapon.rarity].color)
            love.graphics.print(string.format("[%d] %s", slot, weapon.name), bx + 8, barY + 6)
            love.graphics.setColor(0.78, 0.86, 0.94, 1)
            local cdText = player.altCd > 0 and string.format("(%.1fs)", player.altCd) or "[RDY]"
            love.graphics.print(string.format("RMB: %s %s", weapon.altName, cdText), bx + 8, barY + 28)
        else
            love.graphics.setColor(0.55, 0.60, 0.68, 1)
            love.graphics.print("[" .. slot .. "] EMPTY", bx + 8, barY + 18)
        end
    end

    -- Grappling Hook Badge ([F] / MMB)
    local gx = startX + state.maxWeaponSlots * (slotW + gap)
    local hook = state.equipped.grapple
    local grapple = player.grapple
    local isActiveHook = grapple and grapple.state ~= "idle"

    love.graphics.setColor(0.06, 0.08, 0.14, 0.88)
    love.graphics.rectangle("fill", gx, barY, grappleW, 54, 5, 5)
    love.graphics.setColor(isActiveHook and { 0.35, 0.95, 1.0 } or { 0.36, 0.54, 0.68 })
    love.graphics.rectangle("line", gx, barY, grappleW, 54, 5, 5)

    if hook then
        love.graphics.setColor(ItemsData.RARITIES[hook.rarity].color)
        love.graphics.print("[F] " .. hook.name, gx + 8, barY + 6)
        local statusText = "[READY]"
        if grapple and grapple.state == "latched" then
            statusText = "[LATCHED - Space Jump]"
        elseif grapple and grapple.state == "shooting" then
            statusText = "[FIRING...]"
        elseif grapple and (grapple.cooldown or 0) > 0 then
            statusText = string.format("[CD %.1fs]", grapple.cooldown)
        end
        love.graphics.setColor(isActiveHook and { 0.45, 0.98, 1.0 } or { 0.78, 0.86, 0.94 })
        love.graphics.print(statusText, gx + 8, barY + 28)
    else
        love.graphics.setColor(0.55, 0.60, 0.68, 1)
        love.graphics.print("[F] NO GRAPPLE HOOK", gx + 8, barY + 18)
    end
end

local function drawBossBar(ctx, player, screenWidth)
    for _, enemy in ipairs(ctx.enemies) do
        if enemy.isBoss and math.abs(WorldGrid.shortestHorizontalDistance(enemy.x, player.x)) < 680 and math.abs(enemy.y - player.y) < 420 then
            local barW = 480
            local bx = (screenWidth - barW) * 0.5
            love.graphics.setColor(0.06, 0.04, 0.10, 0.88)
            love.graphics.rectangle("fill", bx, 18, barW, 36, 5, 5)
            love.graphics.setColor(enemy.isOmega and { 0.96, 0.24, 0.88 } or { 0.96, 0.66, 0.18 })
            love.graphics.rectangle("fill", bx + 4, 34, (barW - 8) * math.max(0, enemy.hp / enemy.maxHP), 14, 3, 3)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.printf(enemy.name .. string.format("  (%d / %d)", math.max(0, math.ceil(enemy.hp)), enemy.maxHP), bx, 19, barW, "center")
            break
        end
    end
end

local function drawTelemetryScanner(state, world, player, screenWidth)
    if not state.hasScanner then return end

    local nearestPortal, bestDist = nil, 999999
    for _, portal in ipairs(world.portals or {}) do
        local dx = WorldGrid.shortestHorizontalDistance(portal.x, player.x)
        local dy = portal.y - player.y
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist < bestDist then
            nearestPortal, bestDist = { portal = portal, dx = dx, dy = dy }, dist
        end
    end

    if nearestPortal then
        love.graphics.setColor(0.32, 0.92, 1.0, 0.9)
        love.graphics.printf(
            string.format("PORTAL: %s  (%dm %s/%s)", nearestPortal.portal.label, math.floor(bestDist / 32), nearestPortal.dx > 0 and "E" or "W", nearestPortal.dy > 0 and "DOWN" or "UP"),
            screenWidth - 330, 18, 316, "right"
        )
    end

    if world.bossSpawn then
        local bdx = WorldGrid.shortestHorizontalDistance(world.bossSpawn.x, player.x)
        local bdy = world.bossSpawn.y - player.y
        local bDist = math.sqrt(bdx * bdx + bdy * bdy)
        love.graphics.setColor(1.0, 0.42, 0.88, 0.9)
        love.graphics.printf(
            string.format("VAULT BOSS: %dm %s/%s", math.floor(bDist / 32), bdx > 0 and "E" or "W", bdy > 0 and "DOWN" or "UP"),
            screenWidth - 330, 38, 316, "right"
        )
    end
end

local function findContextPrompt(ctx, world, player)
    if world.isHub then
        for _, door in ipairs(world.doors or {}) do
            local dcx = (door.tx + 0.5) * Constants.TILE_SIZE
            local dcy = (door.tyTop + 1.5) * Constants.TILE_SIZE
            if math.abs(player.x - dcx) < Constants.HUB_DOOR_RANGE_X and math.abs((player.y - 24) - dcy) < Constants.HUB_DOOR_RANGE_Y then
                return string.format("[E] %s %s", door.open and "Close" or "Open", door.label)
            end
        end

        if world.elevator then
            local lift = world.elevator
            if math.abs(player.x - lift.x) <= lift.w * 0.5 and math.abs(player.y - lift.y) <= Constants.HUB_LIFT_STAND_TOLERANCE then
                return "[W/S] Select Deck  |  [E] Next Deck (" .. lift.names[lift.stopIdx] .. ")"
            end
            local nearStop, nearDist = HubMechanics.findNearestElevatorStop(lift, player.y)
            if math.abs(player.x - lift.x) <= lift.w * 0.5 + Constants.HUB_LIFT_CALL_RANGE_X and nearDist < 40 then
                return "[E] Call Turbolift (" .. lift.names[nearStop] .. ")"
            end
        end

        for _, terminal in ipairs(world.terminals or {}) do
            if math.abs(player.x - terminal.x) < Constants.HUB_TERMINAL_RANGE_X and math.abs(player.y - terminal.y) < Constants.HUB_TERMINAL_RANGE_Y then
                return terminal.prompt
            end
        end
        return nil
    end

    -- Planet interactions: loot -> chests -> portals
    for _, drop in ipairs(ctx.loot) do
        if (drop.payload.kind == "item" or drop.payload.kind == "fuel")
            and math.abs(WorldGrid.shortestHorizontalDistance(drop.x, player.x)) < 48
            and math.abs(drop.y - (player.y - 16)) < 56 then
            if drop.payload.kind == "item" then
                return "[E] Loot " .. drop.payload.item.name .. " (" .. ItemFactory.describeItem(drop.payload.item) .. ")"
            end
            local fuelDef = Fuels.BY_ID[drop.payload.fuelId]
            return "[E] Loot " .. fuelDef.name .. " (" .. fuelDef.bulk .. " Bulk)"
        end
    end

    for _, chest in ipairs(world.chests or {}) do
        if not chest.opened and math.abs(WorldGrid.shortestHorizontalDistance(chest.x, player.x)) < 48 and math.abs(chest.y - player.y) < 52 then
            return "[E] Open Supply Cache"
        end
    end

    for _, portal in ipairs(world.portals or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(portal.x, player.x)) < 52 and math.abs(portal.y - player.y) < 76 then
            if ctx.unlocked[portal.id] then
                return "[E] Beam Up to Ship (" .. portal.label .. ")"
            end
            return "[E] Unlock Portal: " .. portal.label
        end
    end
    return nil
end

function UIPlanetHud.draw(session, screenWidth, screenHeight)
    local state = session.state
    local player = session.player
    local ctx = session.ctx
    local world = ctx.world

    drawVitalsBox(state, player)
    drawWeaponAndGrappleHotbar(state, player, screenWidth, screenHeight)
    drawBossBar(ctx, player, screenWidth)
    drawTelemetryScanner(state, world, player, screenWidth)

    if world.isHub then
        love.graphics.setColor(0.06, 0.11, 0.18, 0.88)
        love.graphics.rectangle("fill", screenWidth - 330, 14, 316, 28, 5, 5)
        love.graphics.setColor(0.38, 0.92, 1.0, 1)
        love.graphics.printf("SAFE STATION: " .. world.node.name, screenWidth - 322, 21, 300, "center")
    end

    local prompt = findContextPrompt(ctx, world, player)
    if prompt then
        love.graphics.setColor(0.05, 0.08, 0.14, 0.88)
        love.graphics.rectangle("fill", screenWidth * 0.5 - 240, screenHeight - 120, 480, 28, 4, 4)
        love.graphics.setColor(1.0, 0.90, 0.36, 1)
        love.graphics.printf(prompt, screenWidth * 0.5 - 236, screenHeight - 113, 472, "center")
    end

    love.graphics.setColor(0.75, 0.82, 0.9, 0.72)
    if world.isHub then
        love.graphics.print("[A/D] Walk  [Space] Jump  [F] Grapple  [W/S] Turbolift  [E] Door/Lift/Console  [Tab] Cargo  [Esc] Pause", 14, screenHeight - 20)
    else
        love.graphics.print("[A/D] Move  [Space] Jump  [F/MMB] Grapple  [S+Space] Drop  [Shift] Tech  [LMB/RMB] Attack  [Tab] Cargo  [E] Use", 14, screenHeight - 20)
    end
end

return UIPlanetHud
