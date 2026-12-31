-- =============================================================================
-- INTERACTIONS
-- Handles pressing [E] inside Hub Stations (doors, turbolift, terminals)
-- and on Planets (gear loot drops, supply chests, beam portals).
-- Note: Pixels, Health Stims, and Jump Fuel auto-collect on walk-over.
-- =============================================================================

local Constants = require("src.config.constants")
local ItemsData = require("src.config.items_data")
local ItemFactory = require("src.items.item_factory")
local AssetLoader = require("src.assets.asset_loader")
local Inventory = require("src.items.inventory")
local PlayerStats = require("src.player.player_stats")
local PlayerCombat = require("src.player.player_combat")
local GrapplingHook = require("src.player.grappling_hook")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")
local LootAndChests = require("src.entities.loot_and_chests")
local EnemySpawner = require("src.entities.enemy_spawner")
local Tiles = require("src.config.tiles")
local Tutorial = require("src.game.tutorial")

local Interactions = {}

local function interactInHub(session)
    local world = session.ctx.world
    local player = session.player

    -- 1. Toggle nearby blast door
    for _, door in ipairs(world.doors or {}) do
        local doorCenterX = (door.tx + 0.5) * Constants.TILE_SIZE
        local doorCenterY = (door.tyTop + 1.5) * Constants.TILE_SIZE
        if math.abs(player.x - doorCenterX) < Constants.HUB_DOOR_RANGE_X
            and math.abs((player.y - 24) - doorCenterY) < Constants.HUB_DOOR_RANGE_Y then
            if door.open and math.abs(player.x - doorCenterX) < player.w * 0.5 + Constants.HUB_DOOR_CLEAR_PADDING then
                session:toast("Step clear of the doorway to close it.")
            else
                HubMechanics.toggleDoor(world, door)
                AssetLoader.playSound(session.assets, "swap")
                session:toast((door.open and "Opened " or "Closed ") .. door.label)
            end
            return
        end
    end

    -- 2. Ride or call the Turbolift
    if world.elevator then
        local lift = world.elevator
        if math.abs(player.x - lift.x) <= lift.w * 0.5 and math.abs(player.y - lift.y) <= Constants.HUB_LIFT_STAND_TOLERANCE then
            lift.stopIdx = (lift.stopIdx % #lift.stops) + 1
            AssetLoader.playSound(session.assets, "swap")
            session:toast("Turbolift -> " .. lift.names[lift.stopIdx])
            return
        end
        local nearStop, nearDist = HubMechanics.findNearestElevatorStop(lift, player.y)
        if math.abs(player.x - lift.x) <= lift.w * 0.5 + Constants.HUB_LIFT_CALL_RANGE_X and nearDist < 40 then
            lift.stopIdx = nearStop
            AssetLoader.playSound(session.assets, "swap")
            session:toast("Turbolift called to " .. lift.names[nearStop])
            return
        end
    end

    -- 3. Activate room terminal / NPC counter
    for _, terminal in ipairs(world.terminals or {}) do
        if math.abs(player.x - terminal.x) < Constants.HUB_TERMINAL_RANGE_X
            and math.abs(player.y - terminal.y) < Constants.HUB_TERMINAL_RANGE_Y then
            if terminal.id == "cargo" then
                session.invOpen = true
                AssetLoader.playSound(session.assets, "portal")
            elseif terminal.id == "med" then
                player.hp = player.maxHP
                player.energy = player.maxEnergy
                session.hubOverlay = "med"
                session:toast("Vitals restored to 100%.")
                AssetLoader.playSound(session.assets, "portal")
            elseif terminal.id == "depot" or terminal.id == "qol" or terminal.id == "map" then
                session.hubOverlay = terminal.id
                AssetLoader.playSound(session.assets, "portal")
            end
            return
        end
    end
end

local function interactOnPlanet(session)
    local ctx = session.ctx
    local state = session.state
    local player = session.player

    -- 1. Pick up nearby gear loot drop (adds item mass to backpack encumbrance immediately)
    for index, drop in ipairs(ctx.loot) do
        if drop.payload.kind == "item"
            and math.abs(WorldGrid.shortestHorizontalDistance(drop.x, player.x, ctx.world)) < 48
            and math.abs(drop.y - (player.y - 16)) < 56 then
            local ok, err = Inventory.tryAddToBackpack(state, drop.payload, player, PlayerStats.recalculate)
            if ok then
                local item = drop.payload.item
                session:toast(string.format("Looted: %s (+%.1f kg)", item.name, item.mass or 0))
                AssetLoader.playSound(session.assets, "cash")
                table.remove(ctx.loot, index)
                session:save()
            else
                session:toast(err)
            end
            return
        end
    end

    -- 2. Open nearby supply chest
    for _, chest in ipairs(ctx.world.chests or {}) do
        if not chest.opened
            and math.abs(WorldGrid.shortestHorizontalDistance(chest.x, player.x, ctx.world)) < 48
            and math.abs(chest.y - player.y) < 52 then
            LootAndChests.openChest(ctx, state, chest, session.assets)
            return
        end
    end

    -- 2a. Proving Grounds Tutorial reward pedestals
    for _, pickup in ipairs(ctx.world.tutorialPickups or {}) do
        if not pickup.claimed
            and math.abs(WorldGrid.shortestHorizontalDistance(pickup.x, player.x, ctx.world)) < 56
            and math.abs(pickup.y - player.y) < 68 then
            Tutorial.claimPickup(session, pickup)
            return
        end
    end

    -- 2b. Tutorial Playground / Stage 5 Weapon Test Rack ([E] cycle all 8 weapon archetypes)
    for _, rack in ipairs(ctx.world.weaponRacks or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(rack.x, player.x, ctx.world)) < 52
            and math.abs(rack.y - player.y) < 64 then
            Interactions.cycleTestArenaWeapon(session)
            return
        end
    end

    -- 2c. Tutorial Playground Consoles (Respawn All / Summon Friendly Guard)
    for _, console in ipairs(ctx.world.arenaConsoles or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(console.x, player.x, ctx.world)) < 52
            and math.abs(console.y - player.y) < 64 then
            if console.kind == "respawn_all" then
                Interactions.respawnTestArenaEntities(session)
            elseif console.kind == "spawn_guard" then
                Interactions.spawnTestArenaGuard(session)
            end
            return
        end
    end

    -- 3. Unlock, quick-warp, or beam up from a planetary portal
    for _, portal in ipairs(ctx.world.portals or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(portal.x, player.x, ctx.world)) < 52
            and math.abs(portal.y - player.y) < 76 then
            if portal.isTutorialExtract then
                session:completeTutorialMission()
            elseif portal.isArenaReset then
                session:enterTestArena()
                session:toast("Tutorial Playground reset & vitals restored!")
            elseif portal.isArenaExit then
                session.titleOpen = true
                session:toast("Returned to Main Menu.")
            elseif portal.warpTo then
                player.x = portal.warpTo.x
                player.y = portal.warpTo.y
                player.vx = 0
                player.vy = 0
                GrapplingHook.reset(player)
                AssetLoader.playSound(session.assets, "portal")
                session:toast("Warped -> " .. (portal.label or "Zone"))
            elseif not ctx.unlocked[portal.id] then
                ctx.unlocked[portal.id] = true
                session:toast("Beam Portal Unlocked: " .. portal.label .. "!")
                AssetLoader.playSound(session.assets, "portal")
                session:save()
            else
                session:beamUp()
            end
            return
        end
    end
end

function Interactions.cycleTestArenaWeapon(session)
    if not session or not session.state or not session.player then return nil end
    local list = ItemsData.RANGED_TYPES
    local idx = ((session._arenaWeaponIdx or 2) % #list) + 1
    session._arenaWeaponIdx = idx
    local spec = list[idx]
    local slot = (session.player and session.player.activeSlot) or session.state.activeWeaponSlot or 2
    local wpn = ItemFactory.makeWeapon(9910 + idx, 1, 1.0, false, "ranged", spec.sub, 3, Constants.GEAR_RANDOM_ROLL_MEAN)
    session.state.weaponSlots[slot] = wpn
    session._arenaRackUsed = true
    PlayerStats.recalculate(session.state, session.player)
    session.player.swapTimer = 0
    PlayerCombat.clearContinuousBeam(session.player)
    session.player.windupTimer = 0
    AssetLoader.playSound(session.assets, "portal")
    if session.toast then
        session:toast(string.format("Weapon Rack [%d/%d]: %s", idx, #list, wpn.name))
    end
    return wpn
end

function Interactions.respawnTestArenaEntities(session)
    local ctx = session and session.ctx
    local world = ctx and ctx.world
    if not world then return 0 end
    ctx.respawnQueue = {}
    ctx.brittleRestoreQueue = {}
    ctx.projectiles = {}
    ctx.enemies = EnemySpawner.populatePlanet(world, world.node)
    for _, bt in ipairs(world.brittleTiles or {}) do
        if WorldGrid.getTile(world, bt.tx, bt.ty) ~= Tiles.ID.BRITTLE_ROCK then
            WorldGrid.setTile(world, bt.tx, bt.ty, Tiles.ID.BRITTLE_ROCK)
        end
    end
    if session.player then
        session.player.hp = session.player.maxHP
        session.player.energy = session.player.maxEnergy
    end
    AssetLoader.playSound(session.assets, "portal")
    if session.toast then
        session:toast("Playground reset: all enemies, targets & brittle rock respawned!")
    end
    return #ctx.enemies
end

function Interactions.spawnTestArenaGuard(session)
    local ctx = session and session.ctx
    local world = ctx and ctx.world
    local player = session and session.player
    if not world or not ctx then return nil end
    ctx.guards = ctx.guards or {}
    if #ctx.guards >= 2 then
        table.remove(ctx.guards, 1)
    end
    local side = (#ctx.guards % 2 == 0) and 1 or -1
    local gx = WorldGrid.wrapPixelX(((player and player.x) or (181.5 * Constants.TILE_SIZE)) + side * 44, world)
    local gy = (player and player.y) or (48 * Constants.TILE_SIZE)
    session._arenaGuardSeq = (session._arenaGuardSeq or 0) + 1
    local guard = EnemySpawner.spawnSingleGuard(world, gx, gy, 3, 9980 + session._arenaGuardSeq * 131, side)
    ctx.guards[#ctx.guards + 1] = guard
    AssetLoader.playSound(session.assets, "portal")
    if session.toast then
        session:toast(string.format("Friendly Guard Lv.%d deployed (%d/2 active)!", guard.level, #ctx.guards))
    end
    return guard
end

function Interactions.handleInteractKey(session)
    if not session.ctx then return end
    if session.ctx.world.isHub then
        interactInHub(session)
    else
        interactOnPlanet(session)
    end
end

return Interactions
