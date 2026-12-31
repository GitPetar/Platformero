-- =============================================================================
-- PROVING GROUNDS TUTORIAL & CAMPAIGN WAYFINDER (src/game/tutorial.lua)
-- Replaces the old ASCII checklist with a real, gradual, reward-driven
-- 7-stage playable prologue + minimal frosted-glass HUD & diegetic world cues:
--   - Tutorial Mission (session.isTutorialMission == true):
--       Stage 1 Crash Site -> Pistol -> Door 1
--       Stage 2 Firing Tunnel -> Shatter Brittle Rock -> XP Orb
--       Stage 3 Kinetic Courtyard -> Bounce/Mag/Ice/Tar -> Grapple + Lv.2 -> Door 2
--       Stage 4 Overgrown Cliff -> 3-Button Grapple & Canopy -> Armory Cache
--       Stage 5 Calibration Bay -> Armor + Stat Point + Swap -> Door 3 -> Glider
--       Stage 6 Sky Spire -> Updraft Glide + Floating Plats -> Jetpack + 25 LY Fuel
--       Stage 7 Frontier Outpost -> 4 Lv.0 Foes + Guard -> Door 4 -> Vault & Extract
--   - Real Campaign Wayfinder (state.campaignGuideStep = 1..4 -> 0):
--       1 Nav Console -> 2 Verdant Prime -> 3 Beam Down -> 4 Loot & [TAB] Cargo
--   - Sandbox (session.isTestArena == true): completely quiet (no nag cards).
-- =============================================================================

local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local Keybinds = require("src.core.keybinds")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local Inventory = require("src.items.inventory")
local PlayerStats = require("src.player.player_stats")
local ShipFuel = require("src.galaxy.ship_fuel")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")
local EnemySpawner = require("src.entities.enemy_spawner")
local Effects = require("src.entities.effects")
local UIButtons = require("src.ui.ui_buttons")
local UIStyle = require("src.ui.ui_style")

local Tutorial = {}

local TOTAL_STAGES = 7
local CAMPAIGN_TOTAL_STEPS = 4

function Tutorial.newMissionState(world)
    local spawn = (world and world.spawn) or { x = 22.5 * Constants.TILE_SIZE, y = 48 * Constants.TILE_SIZE }
    local firstMeta = world and world.tutorialStages and world.tutorialStages[1]
    return {
        stage = 1,
        checkpoint = { x = spawn.x, y = spawn.y },
        stageBannerName = firstMeta and firstMeta.name or "I. CRASH SITE",
        stageBannerSub = firstMeta and firstMeta.sub or "Escape Pod Sector",
        stageBannerTimer = 3.2,
        claimed = {},
        doorsOpened = {},
        stage2OrbSpawned = false,
        calibArmorDone = false,
        calibStatDone = false,
        calibSwapDone = false,
        stage7Spawned = false,
        outpostCleared = false,
        dismissed = false,
    }
end

local function openDoorById(world, tut, doorId, assets)
    if not world or not world.doors then return false end
    for i = 1, #world.doors do
        local door = world.doors[i]
        if door.id == doorId and not door.open then
            door.open = true
            HubMechanics.applyDoorTiles(world, door)
            if tut then tut.doorsOpened[doorId] = true end
            if assets then AssetLoader.playSound(assets, "swap") end
            return true
        end
    end
    return false
end

local function showBanner(tut, name, sub, duration)
    if not tut then return end
    tut.stageBannerName = name
    tut.stageBannerSub = sub or ""
    tut.stageBannerTimer = duration or 3.0
end

local function countAliveHostiles(ctx)
    if not ctx or not ctx.enemies then return 0 end
    local alive = 0
    for i = 1, #ctx.enemies do
        local e = ctx.enemies[i]
        if e and not e.isTargetDummy and (e.hp or 0) > 0 then
            alive = alive + 1
        end
    end
    return alive
end

-- Claims a glowing Proving Grounds reward pedestal and unlocks its gate.
function Tutorial.claimPickup(session, pickup)
    if not session or not pickup or pickup.claimed then return false end
    local state = session.state
    local player = session.player
    local ctx = session.ctx
    local world = ctx and ctx.world
    local tut = session.tutorial
    if not state or not player or not world then return false end

    pickup.claimed = true
    if tut then tut.claimed[pickup.kind] = true end

    if pickup.kind == "pistol" then
        local gun = ItemFactory.makeWeapon(20101, 1, 1.0, false, "ranged", "gun", 1, Constants.GEAR_RANDOM_ROLL_MEAN)
        state.weaponSlots[1] = gun
        player.activeSlot = 1
        state.pixels = (state.pixels or 0) + 60
        PlayerStats.recalculate(state, player)
        openDoorById(world, tut, "door_stage1", session.assets)
        if session.toast then session:toast("Kinetic Pistol acquired! (+60 px) — Gate Unlocked") end
        if ctx then Effects.spawnText(ctx, player.x, player.y - 68, "+KINETIC PISTOL", { 0.98, 0.84, 0.30 }) end
    elseif pickup.kind == "grapple" then
        local hook = ItemFactory.makeGrappleHook(20102, 1, 1.0, false, "tether", 1, Constants.GEAR_RANDOM_ROLL_MEAN)
        state.equipped.grapple = hook
        PlayerStats.recalculate(state, player)
        PlayerStats.grantExperience(state, player, 50, ctx, session.assets)
        openDoorById(world, tut, "door_stage3", session.assets)
        if session.toast then session:toast("Longline Grapple acquired! (+50 XP) — Cliff Gate Unlocked") end
        if ctx then Effects.spawnText(ctx, player.x, player.y - 68, "+LONGLINE GRAPPLE", { 0.34, 0.94, 1.0 }) end
    elseif pickup.kind == "armory" then
        state.maxWeaponSlots = 2
        local plasma = ItemFactory.makeWeapon(20103, 1, 1.0, false, "ranged", "plasma", 1, Constants.GEAR_RANDOM_ROLL_MEAN)
        state.weaponSlots[2] = plasma
        local armor = ItemFactory.makeArmor(20104, 1, 1.0, "medium", 2, Constants.GEAR_RANDOM_ROLL_MEAN)
        Inventory.tryAddToBackpack(state, { kind = "item", item = armor }, player, PlayerStats.recalculate)
        state.stims = (state.stims or 0) + 2
        state.pixels = (state.pixels or 0) + 80
        -- Guarantee at least +1 unspent stat point for Stage 5 calibration!
        if (state.statPoints or 0) <= 0 and ((state.stats.vit or 0) + (state.stats.str or 0) + (state.stats.bat or 0) + (state.stats.acc or 0)) == 0 then
            PlayerStats.grantExperience(state, player, math.max(1, (state.xpNext or 100) - (state.xp or 0)), ctx, session.assets)
        end
        PlayerStats.recalculate(state, player)
        if session.toast then session:toast("Armory Cache! Slot 2 Plasma + Medium Armor + 2 Stims (+80 px)") end
        if ctx then Effects.spawnText(ctx, player.x, player.y - 68, "+ARMORY CACHE", { 0.42, 0.98, 0.62 }) end
    elseif pickup.kind == "glider" then
        local glider = ItemFactory.makePack(20105, 1, 1.0, false, "glider", 2)
        state.equipped.pack = glider
        PlayerStats.recalculate(state, player)
        if session.toast then session:toast("Aero Glider equipped! Hold [L-SHIFT] in Updrafts to soar!") end
        if ctx then Effects.spawnText(ctx, player.x, player.y - 68, "+AERO GLIDER WING", { 0.62, 0.96, 1.0 }) end
    elseif pickup.kind == "jetpack" then
        local prevPack = state.equipped.pack
        if prevPack then
            Inventory.tryAddToBackpack(state, { kind = "item", item = prevPack }, player, PlayerStats.recalculate)
        end
        local jetpack = ItemFactory.makePack(20106, 1, 1.0, false, "jetpack", 2)
        state.equipped.pack = jetpack
        ShipFuel.addFuel(state.ship, 25)
        PlayerStats.recalculate(state, player)
        if session.toast then session:toast("Jetpack equipped! (+25 LY Ship Fuel) — Glider stored in Cargo.") end
        if ctx then Effects.spawnText(ctx, player.x, player.y - 68, "+JETPACK & 25 LY FUEL", { 1.0, 0.70, 0.24 }) end
    end

    if ctx then
        Effects.spawnParticles(ctx, pickup.x, pickup.y - 24, pickup.color or { 0.4, 0.96, 0.85 }, 18, 190)
    end
    if session.assets then
        AssetLoader.playSound(session.assets, "levelup")
    end
    return true
end

local function updateTutorialMission(session, dt)
    local ctx = session.ctx
    local world = ctx and ctx.world
    local player = session.player
    local state = session.state
    if not world or not player or not state then return end

    if not session.tutorial then
        session.tutorial = Tutorial.newMissionState(world)
    end
    local tut = session.tutorial

    if (tut.stageBannerTimer or 0) > 0 then
        tut.stageBannerTimer = math.max(0, tut.stageBannerTimer - dt)
    end

    -- 1. Advance active stage & checkpoint strictly forward based on world progression
    local px = player.x or 0
    for i = #(world.tutorialStages or {}), 1, -1 do
        local st = world.tutorialStages[i]
        if px >= st.startX then
            if st.stage > tut.stage then
                tut.stage = st.stage
                local cp = world.checkpoints and world.checkpoints[st.stage]
                if cp then
                    tut.checkpoint = { x = cp.x, y = cp.y }
                end
                showBanner(tut, st.name, st.sub, 3.0)
            end
            break
        end
    end

    -- 2. Stage 2: When Brittle Rock shatters, spawn a celebratory +55 XP orb behind it!
    if not tut.stage2OrbSpawned and world.stage2BrittleTiles and ctx then
        for _, bt in ipairs(world.stage2BrittleTiles) do
            if WorldGrid.getTile(world, bt.tx, bt.ty) ~= Tiles.ID.BRITTLE_ROCK then
                tut.stage2OrbSpawned = true
                local tilePx = world.TILE or Constants.TILE_SIZE
                Effects.spawnLootDrop(ctx, 68 * tilePx, 46.5 * tilePx, { kind = "xp_orb", amount = 55 })
                if session.assets then AssetLoader.playSound(session.assets, "cash") end
                if session.toast then session:toast("Barrier breached! Collect the glowing XP Orb ahead.") end
                break
            end
        end
    end

    -- 3. Stage 5 Calibration Bay: Armor equipped + Stat Point spent + Weapon swapped -> opens Gate 3
    if tut.stage >= 5 or tut.claimed.armory then
        if state.equipped and state.equipped.armor ~= nil then
            tut.calibArmorDone = true
        end
        local spentPts = (state.stats.vit or 0) + (state.stats.str or 0) + (state.stats.bat or 0) + (state.stats.acc or 0)
        if spentPts > 0 then
            tut.calibStatDone = true
        end
        if (player.activeSlot and player.activeSlot ~= 1) or (player.pendingSlot and player.pendingSlot ~= 1) or session._arenaRackUsed then
            tut.calibSwapDone = true
        end
        if tut.calibArmorDone and tut.calibStatDone and tut.calibSwapDone and not tut.doorsOpened["door_stage5"] then
            openDoorById(world, tut, "door_stage5", session.assets)
            showBanner(tut, "SUIT CALIBRATED", "Sky Spire Gate Unlocked — Claim the Aero Glider!", 2.8)
            if session.assets then AssetLoader.playSound(session.assets, "levelup") end
        end
    end

    -- 4. Stage 7 Frontier Outpost: lazy-spawn Guard + 4 Lv.0 hostiles once player approaches!
    if not tut.stage7Spawned and world.stage7SpawnMarkers and px >= 186 * (world.TILE or Constants.TILE_SIZE) then
        Tutorial.spawnStage7Encounter(session)
    end
    if tut.stage7Spawned and not tut.outpostCleared and countAliveHostiles(ctx) == 0 then
        tut.outpostCleared = true
        openDoorById(world, tut, "door_stage7", session.assets)
        if ctx.unlocked then
            ctx.unlocked["tutorial_extract"] = true
        end
        showBanner(tut, "OUTPOST SECURED", "Loot the Boss Vault & Launch to Aegis Central Hub!", 3.6)
        if session.assets then AssetLoader.playSound(session.assets, "levelup") end
    end
end

function Tutorial.spawnStage7Encounter(session)
    local ctx = session and session.ctx
    local world = ctx and ctx.world
    local tut = session and session.tutorial
    if not ctx or not world or not tut or tut.stage7Spawned then return 0 end
    tut.stage7Spawned = true
    local count = 0
    if world.guardSpawn then
        ctx.guards = ctx.guards or {}
        ctx.guards[#ctx.guards + 1] = EnemySpawner.spawnSingleGuard(world, world.guardSpawn.x, world.guardSpawn.y, 1, 20299, 1)
    end
    if world.stage7SpawnMarkers and #world.stage7SpawnMarkers > 0 then
        local tempWorld = {
            W = world.W, H = world.H, TILE = world.TILE, noWrap = world.noWrap,
            node = world.node, spawnMarkers = world.stage7SpawnMarkers,
        }
        local spawned = EnemySpawner.populatePlanet(tempWorld, world.node)
        for i = 1, #spawned do
            ctx.enemies[#ctx.enemies + 1] = spawned[i]
            count = count + 1
        end
    end
    return count
end

local function updateCampaignGuide(session)
    local state = session.state
    if not state then return end
    local step = state.campaignGuideStep or 0
    if step <= 0 or step > CAMPAIGN_TOTAL_STEPS then return end

    if step == 1 then
        if session.hubOverlay == "map" or state.location ~= "hub" then
            state.campaignGuideStep = 2
            if session.save then session:save() end
        end
    elseif step == 2 then
        if state.currentNodeKey and state.currentNodeKey ~= "0,0" then
            state.campaignGuideStep = 3
            if session.save then session:save() end
        end
    elseif step == 3 then
        if state.location == "planet" then
            state.campaignGuideStep = 4
            session._guideStep4ActionDone = false
            session._guideStep4CargoDone = false
            if session.save then session:save() end
        end
    elseif step == 4 then
        local chestOpened = false
        if session.ctx and session.ctx.world then
            for _, ch in ipairs(session.ctx.world.chests or {}) do
                if ch.opened then
                    chestOpened = true
                    break
                end
            end
        end
        if (state.xp or 0) > 0 or (state.level or 1) > 1 or chestOpened or #(state.backpack or {}) > 1 then
            session._guideStep4ActionDone = true
        end
        if session.invOpen then
            session._guideStep4CargoDone = true
        end
        if session._guideStep4ActionDone and session._guideStep4CargoDone then
            state.campaignGuideStep = 0
            if session.toast then
                session:toast("Frontier Ready! Clear the Vault Guardian and follow the Omega Signal!")
            end
            if session.assets then AssetLoader.playSound(session.assets, "levelup") end
            if session.save then session:save() end
        end
    end
end

function Tutorial.update(session, dt)
    if not session or not session.state then return end
    if session.titleOpen or session.pauseOpen or session.deathModal then return end
    if session.isTutorialMission then
        updateTutorialMission(session, dt or 0)
    elseif not session.isTestArena then
        updateCampaignGuide(session)
    end
end

function Tutorial.dismiss(session)
    if not session then return end
    if session.isTutorialMission and session.tutorial then
        session.tutorial.dismissed = true
    elseif not session.isTestArena and session.state then
        session.state.campaignGuideStep = 0
        if session.save then session:save() end
    end
end

local function findUnclaimedPickup(world, kind)
    if not world or not world.tutorialPickups then return nil end
    for i = 1, #world.tutorialPickups do
        local p = world.tutorialPickups[i]
        if p.kind == kind and not p.claimed then return p end
    end
    return nil
end

function Tutorial.getObjectiveTarget(session)
    if not session or not session.ctx or not session.ctx.world or not session.player then
        return nil
    end
    local world = session.ctx.world
    local tilePx = world.TILE or Constants.TILE_SIZE

    if session.isTutorialMission then
        local tut = session.tutorial
        if not tut then return nil end
        local p = findUnclaimedPickup(world, "pistol")
        if p then return { x = p.x, y = p.y - 46, label = "SIDEARM" } end
        if not tut.stage2OrbSpawned then
            return { x = 64.5 * tilePx, y = 45.5 * tilePx, label = "BREACH WALL" }
        end
        p = findUnclaimedPickup(world, "grapple")
        if p then return { x = p.x, y = p.y - 46, label = "GRAPPLE" } end
        p = findUnclaimedPickup(world, "armory")
        if p then return { x = p.x, y = p.y - 46, label = "ARMORY CACHE" } end
        if not tut.doorsOpened["door_stage5"] then
            return { x = 158.5 * tilePx, y = 40.5 * tilePx, label = "CALIBRATE SUIT" }
        end
        p = findUnclaimedPickup(world, "glider")
        if p then return { x = p.x, y = p.y - 46, label = "GLIDER" } end
        p = findUnclaimedPickup(world, "jetpack")
        if p then return { x = p.x, y = p.y - 46, label = "JETPACK" } end
        if not tut.outpostCleared then
            return { x = 212 * tilePx, y = 40 * tilePx, label = "OUTPOST" }
        end
        return { x = 233 * tilePx, y = 39 * tilePx, label = "EXTRACTION" }
    end

    if not session.isTestArena and session.state and (session.state.campaignGuideStep or 0) == 1 and world.isHub then
        for _, t in ipairs(world.terminals or {}) do
            if t.id == "map" then
                return { x = t.x, y = t.y - 42, label = "NAV CONSOLE" }
            end
        end
    end
    return nil
end

local function buildMissionPillSpec(session)
    local tut = session.tutorial
    local state = session.state
    if not tut or not state then return nil end

    local moveK = Keybinds.label(state, "left") .. "/" .. Keybinds.label(state, "right")
    local jumpK = Keybinds.label(state, "jump")
    local upK = Keybinds.label(state, "up")
    local downK = Keybinds.label(state, "down")
    local grappleK = Keybinds.label(state, "grapple")
    local dashK = Keybinds.label(state, "dash")
    local useK = Keybinds.label(state, "interact")
    local invK = Keybinds.label(state, "inventory")

    local st = tut.stage or 1
    if st == 1 then
        return "I. CRASH SITE", "Recover the Kinetic Pistol", "[" .. moveK .. "] Move  •  [" .. jumpK .. "] Jump  •  [" .. downK .. "] Crouch  •  [" .. downK .. "+" .. jumpK .. "] Drop  •  [" .. useK .. "] Claim"
    elseif st == 2 then
        return "II. FIRING TUNNEL", "Shatter the Brittle Rock Barrier", "[LMB] Fire  •  Hold [" .. downK .. "] Crouch-Brace  •  Hold [RMB] Look Ahead"
    elseif st == 3 then
        return "III. KINETIC COURTYARD", "Claim the Longline Grapple", "Hold [" .. jumpK .. "] on Bouncy Pads  •  Mag-Rail boosts into Brittle Rock"
    elseif st == 4 then
        return "IV. OVERGROWN CLIFF", "Climb the Cliff & Reach the Armory Cache", "Hold [" .. grappleK .. "/MMB] Bounce  →  Release Bite  →  Hold [" .. upK .. "] Winch  →  [" .. jumpK .. "] Vault"
    elseif st == 5 then
        local todo = {}
        if not tut.calibArmorDone then todo[#todo + 1] = "Equip Armor" end
        if not tut.calibStatDone then todo[#todo + 1] = "Spend +1 Stat" end
        if not tut.calibSwapDone then todo[#todo + 1] = "Swap Weapon [2]" end
        local goal = #todo == 0 and "Claim the Aero Glider Wing" or ("In [" .. invK .. "] Cargo: " .. table.concat(todo, "  •  "))
        return "V. CALIBRATION BAY", goal, "Optional: [" .. useK .. "] Arsenal Rack tests all 8 weapons"
    elseif st == 6 then
        return "VI. SKY SPIRE", "Ride the Updraft & Claim the Jetpack", "Hold [" .. dashK .. "] to Glide in thermal vents  •  Floating platforms react to weight"
    else
        local alive = countAliveHostiles(session.ctx)
        if not tut.outpostCleared then
            return "VII. FRONTIER OUTPOST", string.format("Clear Outpost Hostiles (%d remaining)", alive), "Allied Guard supports you  •  [" .. Keybinds.label(state, "heal") .. "] Health Stim"
        end
        return "VII. EXTRACTION READY", "Loot the Boss Vault & Enter the Portal", "[" .. useK .. "] Launch to Aegis Central Hub (+150 px Graduate Bonus)"
    end
end

-- Draws diegetic world-space keycaps, animated Stage 4 grapple arc & minimal objective chevron.
function Tutorial.drawWorldCues(session, camX, camY, sw, sh, time)
    if not session or not session.ctx or not session.ctx.world or not session.player then return end
    local world = session.ctx.world
    local player = session.player
    local state = session.state
    local tilePx = world.TILE or Constants.TILE_SIZE
    local t = time or 0

    local function toScreen(wx, wy)
        local dx = WorldGrid.shortestHorizontalDistance(wx, camX + sw * 0.5, world)
        return dx + sw * 0.5, wy - camY
    end

    if session.isTutorialMission and state then
        local tut = session.tutorial
        local jumpK = Keybinds.label(state, "jump")
        local downK = Keybinds.label(state, "down")
        local upK = Keybinds.label(state, "up")
        local grappleK = Keybinds.label(state, "grapple")
        local dashK = Keybinds.label(state, "dash")

        local cues = {
            { x = 24.5 * tilePx, y = 45.2 * tilePx, label = Keybinds.label(state, "left") .. " / " .. Keybinds.label(state, "right"), maxDist = 280 },
            { x = 28.0 * tilePx, y = 44.8 * tilePx, label = jumpK, maxDist = 220 },
            { x = 32.5 * tilePx, y = 46.2 * tilePx, label = "HOLD " .. downK, maxDist = 240, col = { 0.40, 0.96, 0.85 } },
            { x = 38.5 * tilePx, y = 46.2 * tilePx, label = downK .. " + " .. jumpK, maxDist = 220, col = { 1.0, 0.86, 0.36 } },
            { x = 55.5 * tilePx, y = 44.5 * tilePx, label = "LMB / HOLD " .. downK .. " BRACE", maxDist = 280, col = { 1.0, 0.82, 0.32 } },
            { x = 76.5 * tilePx, y = 45.0 * tilePx, label = "HOLD " .. jumpK, maxDist = 260, col = { 0.30, 0.98, 0.72 } },
            { x = 86.0 * tilePx, y = 42.2 * tilePx, label = "MAG-RAIL →", maxDist = 260, col = { 0.36, 0.88, 1.0 } },
            { x = 167.5 * tilePx, y = 44.0 * tilePx, label = jumpK .. " + HOLD " .. dashK, maxDist = 280, col = { 0.62, 0.96, 1.0 } },
        }
        for i = 1, #cues do
            local cue = cues[i]
            local dist = math.abs(player.x - cue.x)
            if dist < cue.maxDist then
                local fade = math.max(0, math.min(1, 1 - (dist - cue.maxDist * 0.55) / (cue.maxDist * 0.45)))
                local sx, sy = toScreen(cue.x, cue.y + math.sin(t * 3.0 + i) * 3)
                if sx > 24 and sx < sw - 24 and sy > 24 and sy < sh - 24 then
                    UIStyle.drawKeycap(sx, sy, cue.label, cue.col, fade * 0.95)
                end
            end
        end

        -- Animated 3-step grapple arc directly over Stage 4's mossy cliff wall!
        if (player.x or 0) > 103 * tilePx and (player.x or 0) < 120 * tilePx and (not tut or not tut.claimed.armory) then
            local p0x, p0y = toScreen(111.5 * tilePx, 42.5 * tilePx)
            local p1x, p1y = toScreen(114.2 * tilePx, 39.8 * tilePx)
            local cpx, cpy = toScreen(112.4 * tilePx, 37.8 * tilePx)
            love.graphics.setColor(0.36, 0.96, 1.0, 0.48)
            local prevX, prevY = p0x, p0y
            for s = 1, 14 do
                local u = s / 14
                local omt = 1 - u
                local ax = omt * omt * p0x + 2 * omt * u * cpx + u * u * p1x
                local ay = omt * omt * p0y + 2 * omt * u * cpy + u * u * p1y
                if s % 2 == 1 then
                    love.graphics.line(prevX, prevY, ax, ay)
                end
                prevX, prevY = ax, ay
            end
            local pulseU = (t * 0.65) % 1.0
            local omu = 1 - pulseU
            local dotX = omu * omu * p0x + 2 * omu * pulseU * cpx + pulseU * pulseU * p1x
            local dotY = omu * omu * p0y + 2 * omu * pulseU * cpy + pulseU * pulseU * p1y
            love.graphics.setColor(1.0, 0.92, 0.42, 0.95)
            love.graphics.circle("fill", dotX, dotY, 4.5)
            love.graphics.setColor(0.36, 0.96, 1.0, 0.85)
            love.graphics.circle("line", p1x, p1y, 7 + 3 * math.sin(t * 5.0))
            UIStyle.drawKeycap(cpx, cpy - 18, "1. HOLD " .. grappleK .. "/MMB  2. REL  3. " .. upK, { 0.36, 0.96, 1.0 }, 0.92)
        end
    end

    -- Minimal floating chevron on current objective
    local target = Tutorial.getObjectiveTarget(session)
    if target then
        local dx = WorldGrid.shortestHorizontalDistance(target.x, camX + sw * 0.5, world)
        local sx = dx + sw * 0.5
        local sy = target.y - camY - 12 + math.sin(t * 4.5) * 5
        if sx >= 28 and sx <= sw - 28 then
            local cy = math.max(82, math.min(sh - 130, sy))
            love.graphics.setColor(0.32, 0.98, 0.80, 0.92)
            love.graphics.polygon("fill", sx, cy + 9, sx - 7, cy - 1, sx, cy - 7, sx + 7, cy - 1)
            love.graphics.setColor(1, 1, 1, 0.90)
            love.graphics.polygon("line", sx, cy + 9, sx - 7, cy - 1, sx, cy - 7, sx + 7, cy - 1)
        elseif session.isTutorialMission then
            local isRight = sx > sw * 0.5
            local ex = isRight and (sw - 128) or 16
            local ey = math.floor(sh * 0.46)
            UIStyle.drawGlassPanel(ex, ey, 112, 24, { 0.34, 0.96, 0.80 }, 0.84)
            UIStyle.setFont("tiny")
            love.graphics.setColor(0.84, 0.98, 0.94, 0.98)
            love.graphics.printf(isRight and (target.label .. "  ›") or ("‹  " .. target.label), ex + 4, ey + 6, 104, "center")
            UIStyle.resetFont()
        end
    end
end

function Tutorial.drawHud(session, sw, sh)
    if not session or not session.state then return end

    -- Subtle [? F1] Help pill bottom-right everywhere
    if not session.invOpen and not session.pauseOpen and session.hubOverlay == nil then
        UIButtons.draw("hud_help", sw - 88, sh - 32, 74, 22, "? [F1]", function()
            session.helpOpen = not session.helpOpen
        end, { 0.10, 0.18, 0.28 })
    end

    if session.invOpen or session.pauseOpen or session.hubOverlay ~= nil then return end

    -- 1. Proving Grounds Tutorial Mission: ONE sleek top-center pill + cinematic stage fade
    if session.isTutorialMission then
        local tut = session.tutorial
        if not tut then return end

        local stageLabel, goal, hint = buildMissionPillSpec(session)
        if stageLabel then
            local pw, ph = math.min(540, sw - 340), 62
            local px = math.floor((sw - pw) * 0.5)
            local py = 14
            UIStyle.drawGlassPanel(px, py, pw, ph, { 0.32, 0.94, 0.82 }, 0.88)

            UIStyle.setFont("tiny")
            love.graphics.setColor(0.42, 0.96, 0.82, 0.95)
            love.graphics.printf(stageLabel, px + 14, py + 7, 175, "left")
            UIStyle.drawProgressDots(px + pw - 68, py + 12, tut.stage or 1, TOTAL_STAGES, { 0.36, 0.98, 0.82 })

            UIStyle.setFont("body")
            love.graphics.setColor(0.96, 0.98, 1.0, 1.0)
            love.graphics.printf(goal, px + 12, py + 23, pw - 24, "center")

            UIStyle.setFont("tiny")
            love.graphics.setColor(0.72, 0.84, 0.94, 0.92)
            love.graphics.printf(hint, px + 12, py + 43, pw - 24, "center")
            UIStyle.resetFont()
        end

        -- Cinematic Stage Title Fade
        if (tut.stageBannerTimer or 0) > 0 and tut.stageBannerName then
            local alpha = math.min(1, tut.stageBannerTimer * 0.9, (3.2 - (3.2 - tut.stageBannerTimer)) + 0.2)
            local fadeIn = math.min(1, math.max(0, (3.2 - tut.stageBannerTimer) * 3.0 + 0.25))
            local a = math.min(alpha, fadeIn)
            local by = math.floor(sh * 0.24)
            UIStyle.setFont("title")
            love.graphics.setColor(0, 0, 0, 0.55 * a)
            love.graphics.printf(tut.stageBannerName, 2, by + 2, sw, "center")
            love.graphics.setColor(0.92, 0.98, 1.0, a)
            love.graphics.printf(tut.stageBannerName, 0, by, sw, "center")
            love.graphics.setColor(0.36, 0.98, 0.82, 0.78 * a)
            love.graphics.rectangle("fill", sw * 0.5 - 120 * a, by + 30, 240 * a, 2)
            UIStyle.setFont("small")
            love.graphics.setColor(0.78, 0.90, 0.96, 0.92 * a)
            love.graphics.printf(tut.stageBannerSub or "", 0, by + 36, sw, "center")
            UIStyle.resetFont()
        end
        return
    end

    -- 2. Campaign Minimal 1-Line Wayfinder Pill (never in Sandbox!)
    if not session.isTestArena then
        local step = session.state.campaignGuideStep or 0
        if step >= 1 and step <= CAMPAIGN_TOTAL_STEPS then
            local useK = Keybinds.label(session.state, "interact")
            local invK = Keybinds.label(session.state, "inventory")
            local text = (step == 1) and ("Walk to the NAV CONSOLE and press [" .. useK .. "] to open the Star Map")
                or (step == 2 and "Select [STARTER] Verdant Prime (4 LY) and click WARP JUMP")
                or (step == 3 and "Click BEAM DOWN TO PLANET to deploy to Verdant Prime")
                or ("Loot a cache or fight a foe, then press [" .. invK .. "] to inspect your gear")
            local pw = math.min(540, sw - 640)
            if pw < 320 then pw = 360 end
            local px = math.floor((sw - pw) * 0.5)
            local py = 14
            UIStyle.drawGlassPanel(px, py, pw, 30, { 0.36, 0.96, 0.80 }, 0.88)
            UIStyle.setFont("tiny")
            love.graphics.setColor(0.92, 0.98, 0.98, 0.98)
            love.graphics.printf(text, px + 10, py + 8, pw - 62, "center")
            UIStyle.resetFont()
            UIButtons.draw("tut_hide", px + pw - 48, py + 6, 42, 18, "Hide", function()
                Tutorial.dismiss(session)
            end, { 0.20, 0.24, 0.32 })
        end
    end
end

function Tutorial.drawMapBanner(session, sw, sh)
    if not session or not session.state or session.isTestArena or session.isTutorialMission then return end
    local step = session.state.campaignGuideStep or 0
    if step < 1 or step > 3 then return end
    local msg = (step == 2) and "Select [STARTER] Verdant Prime (4 LY, emerald ring) → click WARP JUMP"
        or (step == 3 and "Arrived at Verdant Prime → click BEAM DOWN TO PLANET"
        or "Open the Star Map and select [STARTER] Verdant Prime (4 LY)")
    local bw = math.min(580, sw - 48)
    local bx = math.floor((sw - bw) * 0.5)
    local by = sh - 36
    UIStyle.drawGlassPanel(bx, by, bw, 28, { 0.36, 0.98, 0.72 }, 0.92)
    UIStyle.setFont("small")
    love.graphics.setColor(0.92, 0.99, 0.96, 1)
    love.graphics.printf(msg, bx + 10, by + 7, bw - 20, "center")
    UIStyle.resetFont()
end

function Tutorial.drawQuickHelpModal(session, sw, sh)
    if not session or not session.helpOpen or not session.state then return end
    local state = session.state
    local moveKey = Keybinds.label(state, "left") .. "/" .. Keybinds.label(state, "right")
    local jumpKey = Keybinds.label(state, "jump")
    local upKey = Keybinds.label(state, "up")
    local downKey = Keybinds.label(state, "down")
    local grappleKey = Keybinds.label(state, "grapple")
    local dashKey = Keybinds.label(state, "dash")
    local useKey = Keybinds.label(state, "interact")
    local healKey = Keybinds.label(state, "heal")
    local invKey = Keybinds.label(state, "inventory")
    local swapKey = Keybinds.label(state, "swap")

    love.graphics.setColor(0, 0, 0, 0.72)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local mw, mh = 560, 404
    local mx = math.floor((sw - mw) * 0.5)
    local my = math.floor((sh - mh) * 0.5)
    UIStyle.drawGlassPanel(mx, my, mw, mh, { 0.36, 0.92, 0.88 }, 0.97)

    UIStyle.setFont("heading")
    love.graphics.setColor(0.45, 0.95, 0.90, 1)
    love.graphics.printf("QUICK CONTROLS & PHYSICS GUIDE", mx, my + 16, mw, "center")

    local rows = {
        { "[" .. moveKey .. "]  Move  |  [" .. jumpKey .. "]  Jump / Wall-Kick / Vault", "Hold [" .. jumpKey .. "] on Bouncy Walls to super-bounce." },
        { "[" .. downKey .. "]  Crouch (2.5x recoil brace)", "[" .. downKey .. "+" .. jumpKey .. "] drops through Catwalks." },
        { "[LMB]  Fire Weapon  |  [Hold RMB]  Look Ahead", "All weapons spend Suit Charge & obey real recoil." },
        { "[" .. grappleKey .. " / MMB]  Grappling Hook (3-Button)", "Hold = Bounce (closed)  |  Release = Open Claw & Bite." },
        { "[" .. upKey .. "]  Reel Hook In  |  [" .. downKey .. "]  Extend (when hooked)", "Press [" .. grappleKey .. "/MMB] again to detach & keep speed!" },
        { "[" .. dashKey .. "]  Jetpack / Glider Pack", "Glider rides Updrafts; Jetpack burns Ship LY Fuel." },
        { "[1/2/3/" .. swapKey .. "]  Swap Weapon  |  [" .. healKey .. "]  Health Stim", "Carrying extra gear & stims adds real kg mass." },
        { "[" .. useKey .. "]  Interact / Loot / Weapon Rack", "[" .. invKey .. "]  Cargo / Gear / Stats  |  [F8]  Toggle Neural AI" },
        { "Death Rule: Full-Loot Physical Items", "Items drop at death site; Hub Bank keeps spares safe." },
    }

    local ry = my + 52
    for i = 1, #rows do
        UIStyle.setFont("small")
        love.graphics.setColor(0.96, 0.90, 0.48, 1)
        love.graphics.print(rows[i][1], mx + 24, ry)
        UIStyle.setFont("tiny")
        love.graphics.setColor(0.76, 0.85, 0.94, 0.95)
        love.graphics.print(rows[i][2], mx + 36, ry + 16)
        ry = ry + 34
    end
    UIStyle.resetFont()

    UIButtons.draw("help_close", mx + mw * 0.5 - 85, my + mh - 42, 170, 28, "Close [F1 / Esc]", function()
        session.helpOpen = false
    end, { 0.18, 0.52, 0.46 })
end

return Tutorial
