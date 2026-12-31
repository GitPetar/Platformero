-- Superposition galaxy map: collapses star systems on demand without storing a huge array.
local Random = require("src.core.random")
local Biomes = require("src.config.biomes")

local GalaxyMap = {}

GalaxyMap.CELL_SIZE_LY = 8
GalaxyMap.HUB_POS = { x = 0, y = 0 }
GalaxyMap.STARTER_POS = { x = 4, y = 0 }
GalaxyMap.STARTER_SEED = 10001
GalaxyMap.MID_HUB_POS = { x = 24, y = 18 }
GalaxyMap.OMEGA_POS = { x = 68, y = 51 }

local NAME_PREFIXES = { "Vex", "Kael", "Sol", "Aeth", "Oru", "Nyx", "Thal", "Cry", "Zyr", "Hel", "Vor", "Isk" }
local NAME_SUFFIXES = { "aris", "ion", "os", "ea", "uma", "on", "ix", "or", "is", "en", "ax", "ul" }
local ROMAN_NUMERALS = { "I", "II", "III", "IV", "V", "VI", "VII", "Prime", "IX", "Beta" }

local function buildSystemName(rng, isHub)
    local baseName = rng:pick(NAME_PREFIXES) .. rng:pick(NAME_SUFFIXES)
    if isHub then
        return baseName .. " Med-Station"
    end
    return baseName .. " " .. rng:pick(ROMAN_NUMERALS)
end

local function makeNodeKey(cellX, cellY)
    return cellX .. "," .. cellY
end

function GalaxyMap.distanceBetween(ax, ay, bx, by)
    local deltaX = ax - bx
    local deltaY = ay - by
    return math.sqrt(deltaX * deltaX + deltaY * deltaY)
end

-- Deterministically collapses one coarse galaxy cell into a Hub, Planet, or empty space.
function GalaxyMap.collapseCell(seed, cellX, cellY)
    if cellX == 0 and cellY == 0 then
        return {
            key = "0,0",
            cx = 0, cy = 0,
            x = 0, y = 0,
            kind = "hub",
            name = "Aegis Central Hub",
            threat = 1,
            biomeIdx = 3,
            planetSeed = Random.makeHash(seed, 0, 0, 77),
            isCentral = true,
        }
    end

    if cellX == 1 and cellY == 0 then
        return {
            key = "1,0",
            cx = 1, cy = 0,
            x = GalaxyMap.STARTER_POS.x,
            y = GalaxyMap.STARTER_POS.y,
            kind = "planet",
            isStarter = true,
            name = "Verdant Prime",
            threat = 1,
            biomeIdx = 1,
            planetSeed = GalaxyMap.STARTER_SEED,
        }
    end

    if cellX == 3 and cellY == 2 then
        return {
            key = "3,2",
            cx = 3, cy = 2,
            x = GalaxyMap.MID_HUB_POS.x,
            y = GalaxyMap.MID_HUB_POS.y,
            kind = "hub",
            name = "Helios Med-Outpost",
            threat = 2,
            biomeIdx = 1,
            planetSeed = Random.makeHash(seed, 3, 2, 77),
        }
    end

    if cellX == 8 and cellY == 6 then
        return {
            key = "8,6",
            cx = 8, cy = 6,
            x = GalaxyMap.OMEGA_POS.x,
            y = GalaxyMap.OMEGA_POS.y,
            kind = "planet",
            isOmega = true,
            name = "Singularity Citadel",
            threat = 5,
            biomeIdx = 5,
            planetSeed = Random.makeHash(seed, 68, 51, 999),
        }
    end

    local cellHash = Random.makeHash(seed, cellX, cellY, 31)
    local rng = Random.new(cellHash)
    if rng:next() > 0.68 then
        return nil
    end

    local offsetX = (rng:next() - 0.5) * (GalaxyMap.CELL_SIZE_LY * 0.62)
    local offsetY = (rng:next() - 0.5) * (GalaxyMap.CELL_SIZE_LY * 0.62)
    local starX = math.floor((cellX * GalaxyMap.CELL_SIZE_LY + offsetX) * 10 + 0.5) / 10
    local starY = math.floor((cellY * GalaxyMap.CELL_SIZE_LY + offsetY) * 10 + 0.5) / 10
    local distanceFromCenter = math.sqrt(starX * starX + starY * starY)
    local threat = math.max(1, math.min(5, 1 + math.floor(distanceFromCenter / 20)))

    local isHub = (distanceFromCenter >= 20) and (rng:next() < 0.16)
    local biomeIndex = rng:int(1, math.min(#Biomes.LIST, math.max(2, threat + 1)))
    if threat >= 4 then
        biomeIndex = rng:pick({ 2, 3, 4, 5 })
    end

    return {
        key = makeNodeKey(cellX, cellY),
        cx = cellX, cy = cellY,
        x = starX, y = starY,
        kind = isHub and "hub" or "planet",
        name = buildSystemName(rng, isHub),
        threat = threat,
        biomeIdx = biomeIndex,
        planetSeed = Random.makeHash(seed, cellX, cellY, 505),
    }
end

function GalaxyMap.getNodeByKey(seed, key)
    local cellX, cellY = key:match("^(-?%d+),(-?%d+)$")
    if not cellX then
        return GalaxyMap.collapseCell(seed, 0, 0)
    end
    return GalaxyMap.collapseCell(seed, tonumber(cellX), tonumber(cellY))
end

function GalaxyMap.queryRegion(seed, minX, minY, maxX, maxY)
    local results = {}
    local startCellX = math.floor(minX / GalaxyMap.CELL_SIZE_LY) - 1
    local endCellX = math.ceil(maxX / GalaxyMap.CELL_SIZE_LY) + 1
    local startCellY = math.floor(minY / GalaxyMap.CELL_SIZE_LY) - 1
    local endCellY = math.ceil(maxY / GalaxyMap.CELL_SIZE_LY) + 1

    for cellY = startCellY, endCellY do
        for cellX = startCellX, endCellX do
            local node = GalaxyMap.collapseCell(seed, cellX, cellY)
            if node and node.x >= minX and node.x <= maxX and node.y >= minY and node.y <= maxY then
                results[#results + 1] = node
            end
        end
    end
    return results
end

function GalaxyMap.nearestHub(seed, x, y)
    local bestHub = GalaxyMap.collapseCell(seed, 0, 0)
    local bestDistance = GalaxyMap.distanceBetween(x, y, bestHub.x, bestHub.y)

    local midHub = GalaxyMap.collapseCell(seed, 3, 2)
    local midDistance = GalaxyMap.distanceBetween(x, y, midHub.x, midHub.y)
    if midDistance < bestDistance then
        bestHub = midHub
        bestDistance = midDistance
    end

    local centerCellX = math.floor(x / GalaxyMap.CELL_SIZE_LY)
    local centerCellY = math.floor(y / GalaxyMap.CELL_SIZE_LY)
    local searchRadius = 6

    for cellY = centerCellY - searchRadius, centerCellY + searchRadius do
        for cellX = centerCellX - searchRadius, centerCellX + searchRadius do
            local node = GalaxyMap.collapseCell(seed, cellX, cellY)
            if node and node.kind == "hub" then
                local dist = GalaxyMap.distanceBetween(x, y, node.x, node.y)
                if dist < bestDistance then
                    bestHub = node
                    bestDistance = dist
                end
            end
        end
    end

    local roundedDistance = math.floor(bestDistance * 10 + 0.5) / 10
    return bestHub, roundedDistance
end

return GalaxyMap
