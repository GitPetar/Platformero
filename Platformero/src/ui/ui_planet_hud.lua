-- =============================================================================
-- UI PLANET & HUB HUD
-- Draws player vitals (HP/EN/XP/Pixels/Debt), live Physics & Armor Telemetry
-- card (speed bar, mass, Armor Rating, speed %, crit %, state), weapon &
-- grappling hook hotbar, Boss HP bar, Telemetry Scanner, and dynamic key hints.
-- =============================================================================

local Constants = require("src.config.constants")
local Keybinds = require("src.core.keybinds")
local Fuels = require("src.config.fuels")
local ItemsData = require("src.config.items_data")
local ItemFactory = require("src.items.item_factory")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")
local Creature = require("src.entities.creature").Creature

local UIPlanetHud = {}

local function drawVitalsBox(state, player)
    local healKey = Keybinds.label(state, "heal")
    love.graphics.setColor(0.06, 0.08, 0.14, 0.86)
    love.graphics.rectangle("fill", 14, 14, 290, 92, 6, 6)
    love.graphics.setColor(0.28, 0.42, 0.58, 0.6)
    love.graphics.rectangle("line", 14, 14, 290, 92, 6, 6)

    -- HP bar
    love.graphics.setColor(0.24, 0.08, 0.08, 1)
    love.graphics.rectangle("fill", 26, 26, 200, 16, 3, 3)
    love.graphics.setColor(0.94, 0.26, 0.28, 1)
    love.graphics.rectangle("fill", 26, 26, 200 * math.max(0, player.hp / player.maxHP), 16, 3, 3)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("HP %d/%d", math.ceil(player.hp), math.floor(player.maxHP + 0.5)), 32, 27)

    -- Energy bar
    love.graphics.setColor(0.06, 0.16, 0.26, 1)
    love.graphics.rectangle("fill", 26, 48, 200, 14, 3, 3)
    love.graphics.setColor(0.24, 0.82, 1.0, 1)
    local chgRatio = (player.maxEnergy and player.maxEnergy > 0) and math.max(0, math.min(1, player.energy / player.maxEnergy)) or 0
    love.graphics.rectangle("fill", 26, 48, 200 * chgRatio, 14, 3, 3)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("CHG %d/%d", math.floor(player.energy + 0.5), math.floor(player.maxEnergy + 0.5)), 32, 48)

    -- Level, Pixels, Stims, Debt, XP
    love.graphics.setColor(0.95, 0.88, 0.42, 1)
    love.graphics.print(string.format("LVL %d | %d px | Stims:%d [%s]", state.level, state.pixels, state.stims, healKey), 26, 68)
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

local function drawPhysicsTelemetryBox(player)
    local boxX, boxY, boxW, boxH = 14, 114, 290, 56
    local speed = math.sqrt((player.vx or 0) ^ 2 + (player.vy or 0) ^ 2)
    local mass = math.floor((player.mass or Constants.MASS_BASE) + 0.5)
    local quality = math.floor((player.armorQuality or Constants.ARMOR_QUALITY_BASE) + 0.5)
    local mitPct = math.floor((player.mitigationPct or 50) + 0.5)
    local critPct = math.floor((player.critChance or 0) * 100 + 0.5)

    local stateLabel = "GROUNDED"
    local stateColor = { 0.45, 0.92, 0.65 }
    if (player.windupTimer or 0) > 0 then
        local pct = math.floor((1 - (player.windupTimer / math.max(0.01, player.windupTotal or 0.01))) * 100)
        stateLabel = string.format("CHARGE %d%%", math.max(0, math.min(100, pct)))
        stateColor = { 1.0, 0.86, 0.28 }
    elseif player.grapple and player.grapple.state == "latched" then
        stateLabel = player.grapple.isTaut and "SWING (TAUT)" or "SWING (SLACK)"
        stateColor = { 0.35, 0.96, 1.0 }
    elseif player.crouching then
        stateLabel = "CROUCHED"
        stateColor = { 0.96, 0.82, 0.36 }
    elseif not player.onGround then
        stateLabel = "AIRBORNE"
        stateColor = { 0.78, 0.86, 1.0 }
    end

    love.graphics.setColor(0.06, 0.08, 0.14, 0.82)
    love.graphics.rectangle("fill", boxX, boxY, boxW, boxH, 6, 6)
    love.graphics.setColor(0.28, 0.42, 0.58, 0.55)
    love.graphics.rectangle("line", boxX, boxY, boxW, boxH, 6, 6)

    -- Speed bar (cyan normal -> gold fast -> magenta slingshot boost)
    local fillFrac = math.min(1, speed / 600)
    local barCol = speed > 400 and { 0.96, 0.38, 0.92 }
        or (speed > player.speed * 1.15 and { 1.0, 0.82, 0.25 } or { 0.28, 0.85, 1.0 })

    love.graphics.setColor(0.10, 0.14, 0.22, 1)
    love.graphics.rectangle("fill", boxX + 12, boxY + 10, 170, 14, 3, 3)
    love.graphics.setColor(barCol[1], barCol[2], barCol[3], 0.95)
    love.graphics.rectangle("fill", boxX + 12, boxY + 10, 170 * fillFrac, 14, 3, 3)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("SPD %d px/s", math.floor(speed + 0.5)), boxX + 18, boxY + 10)

    love.graphics.setColor(stateColor[1], stateColor[2], stateColor[3], 1)
    love.graphics.printf(stateLabel, boxX + 184, boxY + 10, 96, "right")

    love.graphics.setColor(0.76, 0.84, 0.94, 0.95)
    love.graphics.print(string.format("MASS %dkg | Q %d | MIT %d%% | CRIT %d%%", mass, quality, mitPct, critPct), boxX + 12, boxY + 32)
end

local function drawWeaponAndGrappleHotbar(state, player, screenWidth, screenHeight)
    local slotW, gap = 210, 10
    local grappleW = 205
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
            love.graphics.setColor(ItemsData.itemColor(weapon))
            love.graphics.print(string.format("[%d] %s", slot, ItemFactory.formatName(weapon)), bx + 8, barY + 6)
            love.graphics.setColor(0.78, 0.86, 0.94, 1)
            local modeLabels = {
                gun = "BALLISTIC",
                plasma = "PLASMA 0G",
                laser = "PLASMA 0G",
                laser_beam = "BEAM LASER",
                ricochet = "RICOCHET",
                grenade = "GRENADE",
                rocket = "ROCKET",
                homing = "HOMING",
                mine = "MINE",
            }
            local modeText = modeLabels[weapon.sub] or ((weapon.projectileType == "energy") and "PLASMA 0G" or "BALLISTIC")
            local enLabel = weapon.continuous and string.format("%d/s", weapon.chargePerSec or weapon.energy or 0) or string.format("%d", weapon.energy or 0)
            love.graphics.print(string.format("%s | DMG %d | EN %s", modeText, weapon.damage or 0, enLabel), bx + 8, barY + 28)
        else
            love.graphics.setColor(0.55, 0.60, 0.68, 1)
            love.graphics.print("[" .. slot .. "] EMPTY", bx + 8, barY + 18)
        end
    end

    -- Grappling Hook Badge (dynamic bound key / MMB)
    local gx = startX + state.maxWeaponSlots * (slotW + gap)
    local hook = state.equipped.grapple
    local grapple = player.grapple
    local isActiveHook = grapple and grapple.state ~= "idle"
    local grappleKey = Keybinds.label(state, "grapple")
    local jumpKey = Keybinds.label(state, "jump")

    love.graphics.setColor(0.06, 0.08, 0.14, 0.88)
    love.graphics.rectangle("fill", gx, barY, grappleW, 54, 5, 5)
    love.graphics.setColor(isActiveHook and { 0.35, 0.95, 1.0 } or { 0.36, 0.54, 0.68 })
    love.graphics.rectangle("line", gx, barY, grappleW, 54, 5, 5)

    if hook then
        love.graphics.setColor(ItemsData.itemColor(hook))
        love.graphics.print("[" .. grappleKey .. "] " .. ItemFactory.formatName(hook), gx + 8, barY + 6)
        local statusText = "[Hold: Bounce | Rel: Bite]"
        local tether = player.tether
        if grapple and grapple.state == "latched" then
            statusText = "[" .. Keybinds.label(state, "up") .. "/" .. Keybinds.label(state, "down") .. " Reel | " .. jumpKey .. " Vault]"
        elseif grapple and grapple.state == "shooting" then
            statusText = (tether and tether.clawOpen) and ("[CLAW OPEN - " .. Keybinds.label(state, "up") .. " Reel]") or "[FLYING - Rel to Bite]"
        elseif grapple and grapple.state == "retracting" then
            statusText = "[REELING IN...]"
        elseif grapple and (grapple.cooldown or 0) > 0 then
            statusText = string.format("[CD %.1fs]", grapple.cooldown)
        end
        love.graphics.setColor(isActiveHook and { 0.45, 0.98, 1.0 } or { 0.78, 0.86, 0.94 })
        love.graphics.print(statusText, gx + 8, barY + 28)
    else
        love.graphics.setColor(0.55, 0.60, 0.68, 1)
        love.graphics.print("[" .. grappleKey .. "] NO GRAPPLE HOOK", gx + 8, barY + 18)
    end
end

local function drawBossBar(ctx, player, screenWidth)
    for _, enemy in ipairs(ctx.enemies) do
        if enemy.isBoss and math.abs(WorldGrid.shortestHorizontalDistance(enemy.x, player.x, ctx.world)) < 680 and math.abs(enemy.y - player.y) < 420 then
            local barW = 480
            local bx = (screenWidth - barW) * 0.5
            love.graphics.setColor(0.06, 0.04, 0.10, 0.88)
            love.graphics.rectangle("fill", bx, 18, barW, 36, 5, 5)
            love.graphics.setColor(enemy.isOmega and { 0.96, 0.24, 0.88 } or { 0.96, 0.66, 0.18 })
            love.graphics.rectangle("fill", bx + 4, 34, (barW - 8) * ((enemy.maxHP and enemy.maxHP > 0) and math.max(0, math.min(1, enemy.hp / enemy.maxHP)) or 0), 14, 3, 3)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.printf(string.format("%s [Lv.%d]  (%d / %d)", enemy.name, Creature.displayLevel(enemy.level), math.max(0, math.ceil(enemy.hp)), enemy.maxHP), bx, 19, barW, "center")
            break
        end
    end
end

local function drawTelemetryScanner(state, world, player, screenWidth)
    if not state.hasScanner then return end

    local nearestPortal, bestDist = nil, 999999
    for _, portal in ipairs(world.portals or {}) do
        local dx = WorldGrid.shortestHorizontalDistance(portal.x, player.x, world)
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
        local bdx = WorldGrid.shortestHorizontalDistance(world.bossSpawn.x, player.x, world)
        local bdy = world.bossSpawn.y - player.y
        local bDist = math.sqrt(bdx * bdx + bdy * bdy)
        love.graphics.setColor(1.0, 0.42, 0.88, 0.9)
        love.graphics.printf(
            string.format("VAULT BOSS: %dm %s/%s", math.floor(bDist / 32), bdx > 0 and "E" or "W", bdy > 0 and "DOWN" or "UP"),
            screenWidth - 330, 38, 316, "right"
        )
    end
end

local function findContextPrompt(state, ctx, world, player)
    local useKey = "[" .. Keybinds.label(state, "interact") .. "] "
    if world.isHub then
        for _, door in ipairs(world.doors or {}) do
            local dcx = (door.tx + 0.5) * Constants.TILE_SIZE
            local dcy = (door.tyTop + 1.5) * Constants.TILE_SIZE
            if math.abs(player.x - dcx) < Constants.HUB_DOOR_RANGE_X and math.abs((player.y - 24) - dcy) < Constants.HUB_DOOR_RANGE_Y then
                return string.format("%s%s %s", useKey, door.open and "Close" or "Open", door.label)
            end
        end

        if world.elevator then
            local lift = world.elevator
            if math.abs(player.x - lift.x) <= lift.w * 0.5 and math.abs(player.y - lift.y) <= Constants.HUB_LIFT_STAND_TOLERANCE then
                return string.format("[%s/%s] Select Deck  |  %sNext Deck (%s)",
                    Keybinds.label(state, "up"), Keybinds.label(state, "down"), useKey, lift.names[lift.stopIdx])
            end
            local nearStop, nearDist = HubMechanics.findNearestElevatorStop(lift, player.y)
            if math.abs(player.x - lift.x) <= lift.w * 0.5 + Constants.HUB_LIFT_CALL_RANGE_X and nearDist < 40 then
                return useKey .. "Call Turbolift (" .. lift.names[nearStop] .. ")"
            end
        end

        for _, terminal in ipairs(world.terminals or {}) do
            if math.abs(player.x - terminal.x) < Constants.HUB_TERMINAL_RANGE_X and math.abs(player.y - terminal.y) < Constants.HUB_TERMINAL_RANGE_Y then
                return useKey .. terminal.prompt
            end
        end
        return nil
    end

    -- Planet interactions: loot -> chests -> portals
    for _, drop in ipairs(ctx.loot) do
        if (drop.payload.kind == "item" or drop.payload.kind == "fuel")
            and math.abs(WorldGrid.shortestHorizontalDistance(drop.x, player.x, world)) < 48
            and math.abs(drop.y - (player.y - 16)) < 56 then
            if drop.payload.kind == "item" then
                return useKey .. "Loot " .. ItemFactory.formatName(drop.payload.item) .. " (" .. ItemFactory.describeItem(drop.payload.item) .. ")"
            end
            return string.format("Ship Fuel Tank Full (+%.0f LY %s)", drop.payload.amount or 0, Fuels.NAME)
        end
    end

    for _, chest in ipairs(world.chests or {}) do
        if not chest.opened and math.abs(WorldGrid.shortestHorizontalDistance(chest.x, player.x, world)) < 48 and math.abs(chest.y - player.y) < 52 then
            return useKey .. "Open Supply Cache"
        end
    end

    for _, pickup in ipairs(world.tutorialPickups or {}) do
        if not pickup.claimed
            and math.abs(WorldGrid.shortestHorizontalDistance(pickup.x, player.x, world)) < 56
            and math.abs(pickup.y - player.y) < 68 then
            return useKey .. (pickup.prompt or ("Claim " .. (pickup.label or "Gear")))
        end
    end

    for _, rack in ipairs(world.weaponRacks or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(rack.x, player.x, world)) < 52 and math.abs(rack.y - player.y) < 64 then
            local slot = (player and player.activeSlot) or state.activeWeaponSlot or 2
            local cur = state.weaponSlots and state.weaponSlots[slot]
            local curName = cur and cur.name or "Weapon"
            return string.format("%sCycle Weapon Rack (8)  [%s]", useKey, curName)
        end
    end

    for _, console in ipairs(world.arenaConsoles or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(console.x, player.x, world)) < 52 and math.abs(console.y - player.y) < 64 then
            return useKey .. (console.label or "Playground Console")
        end
    end

    for _, portal in ipairs(world.portals or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(portal.x, player.x, world)) < 52 and math.abs(portal.y - player.y) < 76 then
            if portal.isTutorialExtract then
                return useKey .. (portal.label or "Launch to Aegis Central Hub")
            elseif portal.isArenaReset then
                return useKey .. (portal.label or "Reset Playground & Heal")
            elseif portal.isArenaExit then
                return useKey .. (portal.label or "Main Menu")
            elseif portal.warpTo then
                return useKey .. "Warp -> " .. (portal.label or "Zone")
            elseif ctx.unlocked[portal.id] then
                return useKey .. "Beam Up to Ship (" .. portal.label .. ")"
            end
            return useKey .. "Unlock Portal: " .. portal.label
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
    drawPhysicsTelemetryBox(player)
    drawWeaponAndGrappleHotbar(state, player, screenWidth, screenHeight)
    drawBossBar(ctx, player, screenWidth)
    drawTelemetryScanner(state, world, player, screenWidth)

    if world.isHub then
        love.graphics.setColor(0.06, 0.11, 0.18, 0.88)
        love.graphics.rectangle("fill", screenWidth - 330, 14, 316, 28, 5, 5)
        love.graphics.setColor(0.38, 0.92, 1.0, 1)
        love.graphics.printf("SAFE STATION: " .. world.node.name, screenWidth - 322, 21, 300, "center")
    end

    local prompt = findContextPrompt(state, ctx, world, player)
    if prompt then
        love.graphics.setColor(0.05, 0.08, 0.14, 0.88)
        love.graphics.rectangle("fill", screenWidth * 0.5 - 240, screenHeight - 120, 480, 28, 4, 4)
        love.graphics.setColor(1.0, 0.90, 0.36, 1)
        love.graphics.printf(prompt, screenWidth * 0.5 - 236, screenHeight - 113, 472, "center")
    end

    local moveHint = Keybinds.label(state, "left") .. "/" .. Keybinds.label(state, "right")
    local jumpHint = Keybinds.label(state, "jump")
    local grappleHint = Keybinds.label(state, "grapple")
    local downHint = Keybinds.label(state, "down")
    local dashHint = Keybinds.label(state, "dash")
    local invHint = Keybinds.label(state, "inventory")
    local useHint = Keybinds.label(state, "interact")

    love.graphics.setColor(0.75, 0.82, 0.9, 0.72)
    if world.isHub then
        love.graphics.print(
            string.format("[%s] Walk  [%s] Jump  [%s] Grapple  [%s/%s] Lift  [%s] Use  [%s] Cargo  [F1] Help  [Esc] Pause",
                moveHint, jumpHint, grappleHint, Keybinds.label(state, "up"), downHint, useHint, invHint),
            14, screenHeight - 20
        )
    elseif not world.isTutorialMission then
        love.graphics.print(
            string.format("[%s] Move  [%s] Jump  [%s/MMB] Grapple  [%s+%s] Drop  [%s] Tech  [LMB] Shoot  [Hold RMB] Look  [%s] Cargo  [%s] Use  [F1] Help",
                moveHint, jumpHint, grappleHint, downHint, jumpHint, dashHint, invHint, useHint),
            14, screenHeight - 20
        )
    end
end

return UIPlanetHud
