-- =============================================================================
-- SERVER-OWNED PLAYER PROFILE STORE (src/net/player_store.lua — v0.29.0)
-- Persists character profiles per universe under:
--   server_data/u_<seed>/players/<sanitized_name>.lua
-- Uses Character Name + auto-generated client secret token to prevent casual
-- impersonation with zero external auth servers. Supports opts.inMemory = true
-- for headless unit tests.
-- =============================================================================

local SaveGame = require("src.core.save_game")
local GameState = require("src.core.game_state")

local PlayerStore = {}
PlayerStore.__index = PlayerStore

local function sanitizeId(name)
    local s = tostring(name or "drifter"):lower():gsub("[^a-z0-9_%-]", "")
    if s == "" then s = "drifter" end
    return s:sub(1, 24)
end

function PlayerStore.new(opts)
    opts = opts or {}
    return setmetatable({
        seed = opts.seed or 12345,
        inMemory = opts.inMemory == true,
        memory = {},
    }, PlayerStore)
end

function PlayerStore:dirPath()
    return "server_data/u_" .. tostring(self.seed) .. "/players"
end

function PlayerStore:filePath(playerId)
    return self:dirPath() .. "/" .. sanitizeId(playerId) .. ".lua"
end

function PlayerStore:loadOrCreate(displayName, token)
    local playerId = sanitizeId(displayName)
    local cleanName = tostring(displayName or playerId)
    if cleanName == "" then cleanName = playerId end
    if not token or tostring(token) == "" then
        return nil, "Missing client secret token."
    end

    local existing = nil
    if self.inMemory then
        existing = self.memory[playerId]
    elseif love and love.filesystem and love.filesystem.getInfo then
        local path = self:filePath(playerId)
        if love.filesystem.getInfo(path) then
            local src = love.filesystem.read(path)
            if src then
                local fn = loadstring(src)
                if fn then
                    local ok, data = pcall(fn)
                    if ok and type(data) == "table" then
                        existing = data
                    end
                end
            end
        end
    end

    if existing then
        if existing.token ~= token then
            return nil, "Invalid player token."
        end
        existing.state = GameState.normalizeLoaded(existing.state or GameState.new(self.seed))
        existing.state.playerId = playerId
        existing.state.playerName = existing.playerName or cleanName
        return existing
    end

    local state = GameState.new(self.seed)
    state.playerId = playerId
    state.playerName = cleanName
    local record = {
        playerId = playerId,
        playerName = cleanName,
        token = tostring(token),
        state = state,
    }
    self:saveProfile(record)
    return record
end

function PlayerStore:saveProfile(record)
    if not record or not record.playerId then
        return false
    end
    local pid = sanitizeId(record.playerId)
    if self.inMemory then
        self.memory[pid] = record
        return true
    end
    if love and love.filesystem and love.filesystem.write then
        love.filesystem.createDirectory(self:dirPath())
        local payload = {
            playerId = pid,
            playerName = record.playerName or pid,
            token = record.token,
            state = record.state,
        }
        return love.filesystem.write(self:filePath(pid), "return " .. SaveGame.serialize(payload))
    end
    return false
end

return PlayerStore
