-- =============================================================================
-- MULTI-ZONE WORLD MANAGER (src/net/world_manager.lua — v0.29.0)
-- Lazy-loads Hub & Planet zones on demand, steps every occupied zone at the
-- server tick rate, logs persistent tile deltas (e.g., shattered BRITTLE_ROCK),
-- hibernates empty zones after ZONE_HIBERNATE_SECONDS, and provides wrapped
-- spatial interest queries for bandwidth-efficient network snapshots.
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local HubGenerator = require("src.world.hub_generator")
local PlanetGenerator = require("src.world.planet_generator")
local EnemySpawner = require("src.entities.enemy_spawner")
local WorldSimulator = require("src.entities.world_simulator")

local WorldManager = {}
WorldManager.__index = WorldManager

function WorldManager.new(opts)
    opts = opts or {}
    return setmetatable({
        seed = opts.seed or 12345,
        assets = opts.assets,
        zones = {},
        onPlayerDeath = opts.onPlayerDeath,
    }, WorldManager)
end

function WorldManager:getZone(zoneKey)
    return self.zones[zoneKey]
end

function WorldManager:recordTileDelta(zone, tx, ty, tileId)
    if not zone or not zone.world then return end
    zone.tileDeltas = zone.tileDeltas or {}
    zone.tileDeltas[ty * zone.world.W + tx] = { tx = tx, ty = ty, tid = tileId }
end

function WorldManager:getOrLoadZone(zoneKey, node, assets)
    local existing = self.zones[zoneKey]
    if existing then
        existing.emptyTimer = 0
        return existing
    end

    local useAssets = assets or self.assets
    local isHub = (node and node.kind == "hub")
    local world = isHub and HubGenerator.generate(node, useAssets) or PlanetGenerator.generate(node, useAssets)
    local zone = {
        zoneKey = zoneKey,
        node = node,
        world = world,
        players = {},
        enemies = isHub and {} or EnemySpawner.populatePlanet(world, node),
        guards = isHub and {} or EnemySpawner.spawnLandingGuards(world, node),
        projectiles = {},
        particles = {},
        texts = {},
        fx = {},
        loot = {},
        unlocked = { surf_1 = true },
        respawnQueue = {},
        tileDeltas = {},
        zoneTime = 0,
        emptyTimer = 0,
    }
    zone.onTileDelta = function(tx, ty, tid)
        self:recordTileDelta(zone, tx, ty, tid)
    end
    self.zones[zoneKey] = zone
    return zone
end

function WorldManager:addPlayer(zoneKey, node, entry, assets)
    local zone = self:getOrLoadZone(zoneKey, node, assets)
    if entry.player and entry.player.zoneKey and entry.player.zoneKey ~= zoneKey then
        self:removePlayer(entry.player.zoneKey, entry.player.playerId)
    end
    for i = 1, #zone.players do
        if zone.players[i] == entry or (entry.player and zone.players[i].player.playerId == entry.player.playerId) then
            zone.players[i] = entry
            zone.emptyTimer = 0
            if entry.player then entry.player.zoneKey = zoneKey end
            return zone
        end
    end
    zone.players[#zone.players + 1] = entry
    zone.emptyTimer = 0
    if entry.player then entry.player.zoneKey = zoneKey end
    return zone
end

function WorldManager:removePlayer(zoneKey, playerId)
    local zone = self.zones[zoneKey]
    if not zone then return false end
    for i = #zone.players, 1, -1 do
        local e = zone.players[i]
        if e and e.player and e.player.playerId == playerId then
            table.remove(zone.players, i)
            return true
        end
    end
    return false
end

function WorldManager:stepAll(dt, assets)
    local useAssets = assets or self.assets
    local hibernateAfter = Constants.ZONE_HIBERNATE_SECONDS
    local toHibernate = nil

    for key, zone in pairs(self.zones) do
        if #zone.players > 0 then
            zone.emptyTimer = 0
            WorldSimulator.stepZone(zone, dt, useAssets)
        else
            zone.emptyTimer = (zone.emptyTimer or 0) + dt
            if zone.emptyTimer >= hibernateAfter then
                toHibernate = toHibernate or {}
                toHibernate[#toHibernate + 1] = key
            end
        end
    end

    if toHibernate then
        for i = 1, #toHibernate do
            self.zones[toHibernate[i]] = nil
        end
    end
end

-- Returns only entities within NET_INTEREST_HALF_W x NET_INTEREST_HALF_H of (focusX, focusY).
function WorldManager:queryInterest(zone, focusX, focusY)
    local result = {
        players = {},
        enemies = {},
        guards = {},
        projectiles = {},
        loot = {},
        floatingPlatforms = {},
    }
    if not zone or not zone.world then
        return result
    end
    local world = zone.world
    local hw = Constants.NET_INTEREST_HALF_W
    local hh = Constants.NET_INTEREST_HALF_H

    local function inRange(x, y)
        local dx = math.abs(WorldGrid.shortestHorizontalDistance(x or 0, focusX or 0, world))
        local dy = math.abs((y or 0) - (focusY or 0))
        return dx <= hw and dy <= hh
    end

    for _, entry in ipairs(zone.players or {}) do
        if entry.player and inRange(entry.player.x, entry.player.y) then
            result.players[#result.players + 1] = entry.player
        end
    end
    for _, en in ipairs(zone.enemies or {}) do
        if inRange(en.x, en.y) then result.enemies[#result.enemies + 1] = en end
    end
    for _, g in ipairs(zone.guards or {}) do
        if inRange(g.x, g.y) then result.guards[#result.guards + 1] = g end
    end
    for _, pr in ipairs(zone.projectiles or {}) do
        if inRange(pr.x, pr.y) then result.projectiles[#result.projectiles + 1] = pr end
    end
    for _, dr in ipairs(zone.loot or {}) do
        if inRange(dr.x, dr.y) then result.loot[#result.loot + 1] = dr end
    end
    for _, fp in ipairs(world.floatingPlatforms or {}) do
        if inRange(fp.x, fp.y) then result.floatingPlatforms[#result.floatingPlatforms + 1] = fp end
    end
    return result
end

return WorldManager
