local Data = require("data")

local Galaxy = {}

-- Coarse grid size (LY per superposition cell). Zero pre-generated world array!
Galaxy.CELL = 8
Galaxy.HUB_POS = { x = 0, y = 0 }
Galaxy.MID_HUB_POS = { x = 24, y = 18 }
Galaxy.OMEGA_POS = { x = 68, y = 51 } -- Distance = 85.0 LY (Threat V Final Boss World)

local SYLL_A = { "Vex", "Kael", "Sol", "Aeth", "Oru", "Nyx", "Thal", "Cry", "Zyr", "Hel", "Vor", "Isk" }
local SYLL_B = { "aris", "ion", "os", "ea", "uma", "on", "ix", "or", "is", "en", "ax", "ul" }
local NUMS   = { "I", "II", "III", "IV", "V", "VI", "VII", "Prime", "IX", "Beta" }

local function makeName(rng, isHub)
    local base = rng:pick(SYLL_A) .. rng:pick(SYLL_B)
    if isHub then
        return base .. " Med-Station"
    end
    return base .. " " .. rng:pick(NUMS)
end

local function nodeKey(cx, cy)
    return cx .. "," .. cy
end

-- Collapse a single superposition coarse cell (cx, cy) deterministically on demand
function Galaxy.collapseCell(seed, cx, cy)
    -- Fixed landmark anchors
    if cx == 0 and cy == 0 then
        return {
            key = "0,0", cx = 0, cy = 0,
            x = 0, y = 0,
            kind = "hub",
            name = "Aegis Central Hub",
            threat = 1,
            biomeIdx = 3,
            planetSeed = Data.hash(seed, 0, 0, 77),
            isCentral = true,
        }
    end
    -- Mid-Rim Hospital Outpost near (24, 18) -> cell (3, 2)
    if cx == 3 and cy == 2 then
        return {
            key = "3,2", cx = 3, cy = 2,
            x = Galaxy.MID_HUB_POS.x, y = Galaxy.MID_HUB_POS.y,
            kind = "hub",
            name = "Helios Med-Outpost",
            threat = 2,
            biomeIdx = 1,
            planetSeed = Data.hash(seed, 3, 2, 77),
        }
    end
    -- Singularity Citadel (Final Boss World) near (68, 51) -> cell (8, 6)
    if cx == 8 and cy == 6 then
        return {
            key = "8,6", cx = 8, cy = 6,
            x = Galaxy.OMEGA_POS.x, y = Galaxy.OMEGA_POS.y,
            kind = "planet",
            isOmega = true,
            name = "Singularity Citadel",
            threat = 5,
            biomeIdx = 5,
            planetSeed = Data.hash(seed, 68, 51, 999),
        }
    end

    local h = Data.hash(seed, cx, cy, 31)
    local rng = Data.newRng(h)
    -- ~68% of coarse cells collapse into a reachable star system
    if rng:next() > 0.68 then return nil end

    local ox = (rng:next() - 0.5) * (Galaxy.CELL * 0.62)
    local oy = (rng:next() - 0.5) * (Galaxy.CELL * 0.62)
    local x = math.floor((cx * Galaxy.CELL + ox) * 10 + 0.5) / 10
    local y = math.floor((cy * Galaxy.CELL + oy) * 10 + 0.5) / 10
    local d0 = math.sqrt(x * x + y * y)
    local threat = math.max(1, math.min(5, 1 + math.floor(d0 / 20)))

    -- ~15% of outer nodes (>= 20 LY) are Frontier Hospital & Reclamation Stations
    local isHub = (d0 >= 20) and (rng:next() < 0.16)
    local biomeIdx = rng:int(1, math.min(#Data.BIOMES, math.max(2, threat + 1)))
    if threat >= 4 then biomeIdx = rng:pick({2, 3, 4, 5}) end

    return {
        key = nodeKey(cx, cy), cx = cx, cy = cy,
        x = x, y = y,
        kind = isHub and "hub" or "planet",
        name = makeName(rng, isHub),
        threat = threat,
        biomeIdx = biomeIdx,
        planetSeed = Data.hash(seed, cx, cy, 505),
    }
end

function Galaxy.getNodeByKey(seed, key)
    local cx, cy = key:match("^(-?%d+),(-?%d+)$")
    if not cx then return Galaxy.collapseCell(seed, 0, 0) end
    return Galaxy.collapseCell(seed, tonumber(cx), tonumber(cy))
end

function Galaxy.dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

-- Query visible region of the superposition galaxy without storing unvisited stars
function Galaxy.queryRegion(seed, minX, minY, maxX, maxY)
    local out = {}
    local cx0 = math.floor(minX / Galaxy.CELL) - 1
    local cx1 = math.ceil(maxX / Galaxy.CELL) + 1
    local cy0 = math.floor(minY / Galaxy.CELL) - 1
    local cy1 = math.ceil(maxY / Galaxy.CELL) + 1
    for cy = cy0, cy1 do
        for cx = cx0, cx1 do
            local n = Galaxy.collapseCell(seed, cx, cy)
            if n and n.x >= minX and n.x <= maxX and n.y >= minY and n.y <= maxY then
                out[#out + 1] = n
            end
        end
    end
    return out
end

-- Deterministically locate nearest Hospital/Reclamation Hub to any (x, y)
function Galaxy.nearestHub(seed, x, y)
    local best = Galaxy.collapseCell(seed, 0, 0)
    local bestD = Galaxy.dist(x, y, best.x, best.y)
    -- Also check Mid-Rim Hub explicitly
    local mid = Galaxy.collapseCell(seed, 3, 2)
    local dm = Galaxy.dist(x, y, mid.x, mid.y)
    if dm < bestD then best, bestD = mid, dm end

    local cx0 = math.floor(x / Galaxy.CELL)
    local cy0 = math.floor(y / Galaxy.CELL)
    local rad = 6
    for cy = cy0 - rad, cy0 + rad do
        for cx = cx0 - rad, cx0 + rad do
            local n = Galaxy.collapseCell(seed, cx, cy)
            if n and n.kind == "hub" then
                local d = Galaxy.dist(x, y, n.x, n.y)
                if d < bestD then
                    best, bestD = n, d
                end
            end
        end
    end
    return best, math.floor(bestD * 10 + 0.5) / 10
end

-- Ship Fuel Bay utilities (integer Bulk capacity)
function Galaxy.fuelBayUsedBulk(ship)
    local b = 0
    for _, c in ipairs(ship.fuelBay) do
        local def = Data.FUEL_BY_ID[c.id]
        if def then b = b + def.bulk end
    end
    return b
end

function Galaxy.fuelBayPower(ship)
    local p = 0
    for _, c in ipairs(ship.fuelBay) do
        p = p + (c.rem or 0)
    end
    return math.floor(p * 10 + 0.5) / 10
end

function Galaxy.addFuelToBay(ship, fuelId)
    local def = Data.FUEL_BY_ID[fuelId]
    if not def then return false, "Unknown fuel" end
    if Galaxy.fuelBayUsedBulk(ship) + def.bulk > ship.maxFuelBulk then
        return false, "Fuel Bay full (" .. Galaxy.fuelBayUsedBulk(ship) .. "/" .. ship.maxFuelBulk .. " Bulk)"
    end
    ship.fuelBay[#ship.fuelBay + 1] = { id = fuelId, rem = def.power }
    return true
end

function Galaxy.consumeFuel(ship, distLY)
    if Galaxy.fuelBayPower(ship) + 0.001 < distLY then
        return false
    end
    local need = distLY
    -- Burn bulky low-grade fuel first so valuable space frees up cleanly
    table.sort(ship.fuelBay, function(a, b)
        local da = Data.FUEL_BY_ID[a.id]
        local db = Data.FUEL_BY_ID[b.id]
        return (da and da.bulk or 1) > (db and db.bulk or 1)
    end)
    local i = 1
    while need > 0.001 and i <= #ship.fuelBay do
        local c = ship.fuelBay[i]
        if c.rem <= need + 0.001 then
            need = need - c.rem
            table.remove(ship.fuelBay, i)
        else
            c.rem = c.rem - need
            need = 0
        end
    end
    return true
end

return Galaxy
