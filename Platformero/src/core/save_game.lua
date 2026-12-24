-- Pure-Lua table serializer and savegame.lua file reader/writer.
local SaveGame = {}

local SAVE_FILENAME = "savegame.lua"

local function isArrayTable(tbl)
    local expectedIndex = 1
    for key, _ in pairs(tbl) do
        if key ~= expectedIndex then
            return false
        end
        expectedIndex = expectedIndex + 1
    end
    return true
end

function SaveGame.serialize(value)
    local valueType = type(value)
    if valueType == "number" then
        return tostring(value)
    elseif valueType == "boolean" then
        return value and "true" or "false"
    elseif valueType == "string" then
        return string.format("%q", value)
    elseif valueType == "table" then
        local parts = { "{" }
        if isArrayTable(value) then
            for i = 1, #value do
                parts[#parts + 1] = SaveGame.serialize(value[i]) .. ","
            end
        else
            for key, item in pairs(value) do
                if type(key) == "string" and key:match("^[%a_][%w_]*$") then
                    parts[#parts + 1] = key .. "=" .. SaveGame.serialize(item) .. ","
                else
                    parts[#parts + 1] = "[" .. SaveGame.serialize(key) .. "]=" .. SaveGame.serialize(item) .. ","
                end
            end
        end
        parts[#parts + 1] = "}"
        return table.concat(parts)
    end
    return "nil"
end

function SaveGame.hasSaveFile()
    return love.filesystem ~= nil and love.filesystem.getInfo(SAVE_FILENAME) ~= nil
end

function SaveGame.write(gameState, allowSave)
    if not allowSave or not love.filesystem or not gameState then
        return false
    end
    return love.filesystem.write(SAVE_FILENAME, "return " .. SaveGame.serialize(gameState))
end

function SaveGame.read()
    if not SaveGame.hasSaveFile() then
        return nil
    end
    local rawText = love.filesystem.read(SAVE_FILENAME)
    if not rawText then
        return nil
    end
    local loader = load(rawText, "savegame", "t", {})
    if not loader then
        return nil
    end
    local ok, loadedTable = pcall(loader)
    if ok and type(loadedTable) == "table" and loadedTable.seed then
        return loadedTable
    end
    return nil
end

return SaveGame
