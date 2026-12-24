-- =============================================================================
-- INTERACTIONS
-- Handles pressing [E] inside Hub Stations (doors, turbolift, terminals)
-- and on Planets (item/fuel loot drops, supply chests, beam portals).
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local AssetLoader = require("src.assets.asset_loader")
local Inventory = require("src.items.inventory")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")
local LootAndChests = require("src.entities.loot_and_chests")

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

    -- 1. Pick up nearby gear or fuel loot drop
    for index, drop in ipairs(ctx.loot) do
        if (drop.payload.kind == "item" or drop.payload.kind == "fuel")
            and math.abs(WorldGrid.shortestHorizontalDistance(drop.x, player.x)) < 48
            and math.abs(drop.y - (player.y - 16)) < 56 then
            local ok, err = Inventory.tryAddToBackpack(state, drop.payload)
            if ok then
                local itemName = drop.payload.kind == "item"
                    and drop.payload.item.name
                    or Fuels.BY_ID[drop.payload.fuelId].name
                session:toast("Looted: " .. itemName)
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
            and math.abs(WorldGrid.shortestHorizontalDistance(chest.x, player.x)) < 48
            and math.abs(chest.y - player.y) < 52 then
            LootAndChests.openChest(ctx, state, chest, session.assets)
            return
        end
    end

    -- 3. Unlock or beam up from a planetary portal
    for _, portal in ipairs(ctx.world.portals or {}) do
        if math.abs(WorldGrid.shortestHorizontalDistance(portal.x, player.x)) < 52
            and math.abs(portal.y - player.y) < 76 then
            if not ctx.unlocked[portal.id] then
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

function Interactions.handleInteractKey(session)
    if not session.ctx then return end
    if session.ctx.world.isHub then
        interactInHub(session)
    else
        interactOnPlanet(session)
    end
end

return Interactions
