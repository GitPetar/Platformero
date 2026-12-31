-- =============================================================================
-- UNIFIED AUTHORITATIVE SERVER CORE (src/net/server_core.lua — v0.29.0)
-- Transport-agnostic fixed-60Hz MMO server simulation:
--   - Owns PlayerStore (server-side character profiles + token verification)
--   - Owns WorldManager (multi-zone lazy-load, hibernate, spatial interest)
--   - Handles independent travel (enterHub, beamDown, beamUp, warpToNode),
--     social alliances (Party / Guild / Friends), Hub Banks, sequenced input
--     frames, and interest-managed snapshot construction for ENet (Milestone 2).
-- =============================================================================

local Constants = require("src.config.constants")
local GameState = require("src.core.game_state")
local GalaxyMap = require("src.galaxy.galaxy_map")
local ShipFuel = require("src.galaxy.ship_fuel")
local HubBank = require("src.items.hub_bank")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local PlayerStore = require("src.net.player_store")
local WorldManager = require("src.net.world_manager")

local ServerCore = {}
ServerCore.__index = ServerCore

local function syncSocialFields(entry)
    if not entry or not entry.player or not entry.state then return end
    entry.player.playerId = entry.state.playerId
    entry.player.playerName = entry.state.playerName
    entry.player.partyId = entry.state.partyId
    entry.player.guildId = entry.state.guildId
    entry.player.friends = entry.state.friends
    entry.player.wantedLevel = entry.state.wantedLevel or 0
end

function ServerCore.new(opts)
    opts = opts or {}
    local seed = opts.seed or 12345
    local self = setmetatable({
        seed = seed,
        assets = opts.assets,
        tick = 0,
        accumulator = 0,
        tickDt = 1.0 / Constants.SERVER_TICK_HZ,
        nextPartySeq = 1,
        sessions = {},
        store = PlayerStore.new({ seed = seed, inMemory = opts.inMemory }),
        worlds = WorldManager.new({ seed = seed, assets = opts.assets }),
    }, ServerCore)
    return self
end

function ServerCore:connectPlayer(name, token)
    local record, err = self.store:loadOrCreate(name, token)
    if not record then
        return nil, err
    end
    local pid = record.playerId
    local state = record.state
    local player = PlayerStats.newPlayer(state)
    local entry = {
        playerId = pid,
        record = record,
        state = state,
        player = player,
        input = nil,
        lastInputSeq = 0,
    }
    syncSocialFields(entry)
    self.sessions[pid] = entry

    if state.location == "hub" then
        self:enterHub(pid, "dock")
    elseif state.location == "planet" then
        self:beamDown(pid, "surf_1")
    end
    return entry
end

function ServerCore:disconnectPlayer(playerId)
    local entry = self.sessions[playerId]
    if not entry then return false end
    if entry.player and entry.player.zoneKey then
        self.worlds:removePlayer(entry.player.zoneKey, playerId)
    end
    self.store:saveProfile(entry.record)
    self.sessions[playerId] = nil
    return true
end

function ServerCore:setPlayerInput(playerId, inputFrame)
    local entry = self.sessions[playerId]
    if not entry then return false end
    entry.input = inputFrame
    if inputFrame and inputFrame.seq ~= nil then
        entry.lastInputSeq = inputFrame.seq
    end
    return true
end

function ServerCore:enterHub(playerId, spawnTag)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    local node = GalaxyMap.getNodeByKey(self.seed, entry.state.currentNodeKey)
    if node.kind ~= "hub" then
        return false, "Current node is not a Hub."
    end
    local zone = self.worlds:addPlayer(node.key, node, entry, self.assets)
    local spawn = (spawnTag == "med" and zone.world.medSpawn) or zone.world.dockSpawn
    entry.player.x = spawn.x
    entry.player.y = spawn.y
    entry.player.vx = 0
    entry.player.vy = 0
    entry.player.hp = entry.player.maxHP
    entry.player.energy = entry.player.maxEnergy
    GrapplingHook.reset(entry.player)
    entry.state.location = "hub"
    self.store:saveProfile(entry.record)
    return true, zone
end

function ServerCore:beamDown(playerId, portalId)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    local node = GalaxyMap.getNodeByKey(self.seed, entry.state.currentNodeKey)
    if node.kind ~= "planet" then
        return false, "Dock at a Planet to beam down."
    end
    local zone = self.worlds:addPlayer(node.key, node, entry, self.assets)
    local targetPortal = zone.world.portals[1]
    for _, portal in ipairs(zone.world.portals) do
        if portal.id == portalId then
            targetPortal = portal
            break
        end
    end
    entry.player.x = targetPortal.x
    entry.player.y = targetPortal.y
    entry.player.vx = 0
    entry.player.vy = 0
    entry.player.hp = entry.player.maxHP
    entry.player.energy = entry.player.maxEnergy
    GrapplingHook.reset(entry.player)
    entry.state.location = "planet"
    entry.state.unlockedPortals[node.key] = entry.state.unlockedPortals[node.key] or { surf_1 = true }
    self.store:saveProfile(entry.record)
    return true, zone
end

function ServerCore:beamUp(playerId)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    if entry.player.zoneKey then
        self.worlds:removePlayer(entry.player.zoneKey, playerId)
        entry.player.zoneKey = nil
    end
    GrapplingHook.reset(entry.player)
    entry.state.location = "ship"
    self.store:saveProfile(entry.record)
    return true
end

function ServerCore:warpToNode(playerId, nodeKey)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    local curNode = GalaxyMap.getNodeByKey(self.seed, entry.state.currentNodeKey)
    local targetNode = GalaxyMap.getNodeByKey(self.seed, nodeKey)
    local distLY = GalaxyMap.distanceBetween(curNode.x, curNode.y, targetNode.x, targetNode.y)
    if distLY > 0.01 then
        local ok, err = ShipFuel.consumeForJump(entry.state.ship, distLY)
        if not ok then
            return false, err
        end
    end
    if entry.player.zoneKey then
        self.worlds:removePlayer(entry.player.zoneKey, playerId)
        entry.player.zoneKey = nil
    end
    entry.state.currentNodeKey = targetNode.key
    entry.state.visited = entry.state.visited or {}
    entry.state.visited[targetNode.key] = true
    entry.state.location = "ship"
    self.store:saveProfile(entry.record)
    return true, targetNode
end

-- Social Alliance RPCs (Party / Guild / Friends automatically disable PvP & body collision)
function ServerCore:createParty(leaderId)
    local entry = self.sessions[leaderId]
    if not entry then return nil, "Player not connected." end
    local partyId = "party_" .. tostring(self.nextPartySeq)
    self.nextPartySeq = self.nextPartySeq + 1
    entry.state.partyId = partyId
    syncSocialFields(entry)
    self.store:saveProfile(entry.record)
    return partyId
end

function ServerCore:joinParty(playerId, partyId)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    entry.state.partyId = partyId
    syncSocialFields(entry)
    self.store:saveProfile(entry.record)
    return true
end

function ServerCore:leaveParty(playerId)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    entry.state.partyId = nil
    syncSocialFields(entry)
    self.store:saveProfile(entry.record)
    return true
end

function ServerCore:setGuild(playerId, guildId)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    entry.state.guildId = guildId
    syncSocialFields(entry)
    self.store:saveProfile(entry.record)
    return true
end

function ServerCore:addFriend(playerIdA, playerIdB)
    local a = self.sessions[playerIdA]
    local b = self.sessions[playerIdB]
    if not a or not b then return false, "Player not connected." end
    a.state.friends = a.state.friends or {}
    b.state.friends = b.state.friends or {}
    a.state.friends[playerIdB] = true
    b.state.friends[playerIdA] = true
    syncSocialFields(a)
    syncSocialFields(b)
    self.store:saveProfile(a.record)
    self.store:saveProfile(b.record)
    return true
end

-- Authoritative Hub Bank RPCs
function ServerCore:bankDeposit(playerId, backpackIdx)
    local entry = self.sessions[playerId]
    if not entry or entry.state.location ~= "hub" then
        return false, "Must be inside a Hub to access Bank."
    end
    local ok, res = HubBank.depositFromBackpack(entry.state, entry.player, entry.state.currentNodeKey, backpackIdx, PlayerStats.recalculate)
    if ok then self.store:saveProfile(entry.record) end
    return ok, res
end

function ServerCore:bankWithdraw(playerId, vaultIdx)
    local entry = self.sessions[playerId]
    if not entry or entry.state.location ~= "hub" then
        return false, "Must be inside a Hub to access Bank."
    end
    local ok, res = HubBank.withdrawToBackpack(entry.state, entry.player, entry.state.currentNodeKey, vaultIdx, PlayerStats.recalculate)
    if ok then self.store:saveProfile(entry.record) end
    return ok, res
end

function ServerCore:bankTransfer(playerId, fromHubKey, toHubKey, vaultIdx)
    local entry = self.sessions[playerId]
    if not entry then return false, "Player not connected." end
    local ok, fee, distLY, item = HubBank.transferItem(entry.state, fromHubKey, toHubKey, vaultIdx)
    if ok then self.store:saveProfile(entry.record) end
    return ok, fee, distLY, item
end

function ServerCore:stepFixed(dt)
    self.tick = self.tick + 1
    self.worlds:stepAll(dt, self.assets)
    for _, entry in pairs(self.sessions) do
        entry.state.gameTime = (entry.state.gameTime or 0) + dt
        GameState.applyDebtInterest(entry.state)
    end
end

function ServerCore:update(dt)
    self.accumulator = self.accumulator + math.max(0, dt or 0)
    local step = self.tickDt
    local steps = 0
    while self.accumulator >= step and steps < 8 do
        self.accumulator = self.accumulator - step
        self:stepFixed(step)
        steps = steps + 1
    end
    return steps
end

function ServerCore:buildSnapshotForPlayer(playerId)
    local entry = self.sessions[playerId]
    if not entry then return nil end
    local zoneKey = entry.player.zoneKey
    local zone = zoneKey and self.worlds:getZone(zoneKey) or nil
    if not zone then
        return {
            tick = self.tick,
            ackSeq = entry.lastInputSeq,
            zoneKey = nil,
            selfState = {
                hp = entry.player.hp, maxHP = entry.player.maxHP,
                pixels = entry.state.pixels, debt = entry.state.debt,
                level = entry.state.level, xp = entry.state.xp,
            },
        }
    end
    local interest = self.worlds:queryInterest(zone, entry.player.x, entry.player.y)
    local players = {}
    for i = 1, #interest.players do
        local p = interest.players[i]
        players[i] = {
            playerId = p.playerId, playerName = p.playerName,
            x = p.x, y = p.y, vx = p.vx, vy = p.vy,
            hp = p.hp, maxHP = p.maxHP, facing = p.facing,
            crouching = p.crouching, partyId = p.partyId, guildId = p.guildId,
        }
    end
    local enemies = {}
    for i = 1, #interest.enemies do
        local e = interest.enemies[i]
        enemies[i] = { x = e.x, y = e.y, vx = e.vx, vy = e.vy, hp = e.hp, maxHP = e.maxHP, kind = e.kind, level = e.level }
    end
    local projectiles = {}
    for i = 1, #interest.projectiles do
        local pr = interest.projectiles[i]
        projectiles[i] = { x = pr.x, y = pr.y, vx = pr.vx, vy = pr.vy, elem = pr.elem }
    end
    local loot = {}
    for i = 1, #interest.loot do
        local dr = interest.loot[i]
        loot[i] = { x = dr.x, y = dr.y, kind = dr.payload and dr.payload.kind or "item", spawnedAt = dr.spawnedAt }
    end
    return {
        tick = self.tick,
        ackSeq = entry.lastInputSeq,
        zoneKey = zoneKey,
        zoneTime = zone.zoneTime,
        selfState = {
            x = entry.player.x, y = entry.player.y, vx = entry.player.vx, vy = entry.player.vy,
            hp = entry.player.hp, maxHP = entry.player.maxHP,
            energy = entry.player.energy, maxEnergy = entry.player.maxEnergy,
            pixels = entry.state.pixels, debt = entry.state.debt,
            level = entry.state.level, xp = entry.state.xp,
        },
        players = players,
        enemies = enemies,
        guards = interest.guards,
        projectiles = projectiles,
        loot = loot,
        floatingPlatforms = interest.floatingPlatforms,
        tileDeltas = zone.tileDeltas,
    }
end

return ServerCore
