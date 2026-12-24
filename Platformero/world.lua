local ffi = require("ffi")
local Data = require("data")

local World = {}

World.W = 320
World.H = 144
World.TILE = 32
World.PIX_W = World.W * World.TILE
World.PIX_H = World.H * World.TILE
World.HALF_PIX_W = World.PIX_W * 0.5

local T = Data.TILE

-- Hub Station layout constants (zero magic numbers)
local HUB_X0, HUB_X1 = 100, 177
local HUB_CEIL_Y, HUB_UPPER_Y, HUB_MAIN_Y, HUB_LOWER_Y, HUB_BASE_Y = 19, 26, 34, 42, 45
local HUB_WEST_INNER_X = 106
local HUB_HANGAR_X0 = 102
local HUB_LIFT_WALL_W, HUB_LIFT_WALL_E = 133, 141
local HUB_LIFT_SHAFT_X0, HUB_LIFT_SHAFT_W = 136, 3
local HUB_QOL_WALL_X = 154
local HUB_DOOR_H = 3
local HUB_STAIR_LEN = 8
local HUB_UP_STAIR_X0 = 158   -- climbs UP-LEFT (tx 158..151, ty 33..26)
local HUB_LOW_STAIR_X0 = 163  -- descends DOWN-RIGHT (tx 163..170, ty 34..41)
local HUB_ELEVATOR_SPEED = 190
local HUB_AMBIENT_DARK = 0.14
local DOOR_ANIM_SPEED = 4.2
local BATCH_CAPACITY = 4200
local STAIR_SNAP_BELOW, STAIR_SNAP_ABOVE = 8, 24

-- Wrap helpers for seamless planet circumference
function World.wrapTileX(tx)
    return tx % World.W
end

function World.wrapX(px)
    return px % World.PIX_W
end

-- Shortest signed horizontal delta on a wrapping planet
function World.shortestDX(ax, bx)
    local d = (ax - bx) % World.PIX_W
    if d > World.HALF_PIX_W then d = d - World.PIX_W end
    return d
end

local function newGrid(w, h)
    local arr = ffi.new("uint8_t[?]", w * h)
    return arr
end

function World.getTile(w, tx, ty)
    if ty < 0 then return T.EMPTY end
    if ty >= w.H then return T.ROCK end
    tx = tx % w.W
    return w.tiles[ty * w.W + tx]
end

function World.setTile(w, tx, ty, val)
    if ty < 0 or ty >= w.H then return end
    tx = tx % w.W
    w.tiles[ty * w.W + tx] = val
end

function World.getBg(w, tx, ty)
    if ty < 0 or ty >= w.H then return 0 end
    tx = tx % w.W
    return w.bg[ty * w.W + tx]
end

function World.setBg(w, tx, ty, val)
    if ty < 0 or ty >= w.H then return end
    tx = tx % w.W
    w.bg[ty * w.W + tx] = val
end

function World.isSolid(w, tx, ty)
    return Data.SOLID_TILES[World.getTile(w, tx, ty)] == true
end

function World.isPlatform(w, tx, ty)
    return World.getTile(w, tx, ty) == T.CATWALK
end

function World.isHazard(w, tx, ty)
    return World.getTile(w, tx, ty) == T.HAZARD
end

local function carveRect(w, x0, y0, rw, rh, val, bgVal)
    for y = y0, y0 + rh - 1 do
        for x = x0, x0 + rw - 1 do
            World.setTile(w, x, y, val or T.EMPTY)
            if bgVal then World.setBg(w, x, y, bgVal) end
        end
    end
end

local function placeLine(w, x0, x1, y, val)
    for x = x0, x1 do
        World.setTile(w, x, y, val)
    end
end

-- Generate wrapping planet with surface, shafts, caves, dungeon vaults, boss arena, portals, chests & spawn markers
function World.generate(node, assets)
    local rng = Data.newRng(node.planetSeed)
    local biome = Data.BIOMES[node.biomeIdx] or Data.BIOMES[1]
    local W, H, TILE = World.W, World.H, World.TILE

    local w = {
        node = node,
        biome = biome,
        W = W, H = H, TILE = TILE,
        tiles = newGrid(W, H),
        bg = newGrid(W, H),
        surfaceY = {},
        portals = {},
        chests = {},
        spawnMarkers = {},
        stars = {},
        lights = {},
        spriteBatch = nil,
        lightCanvas = nil,
    }

    -- Pre-fill background starfield for sky parallax
    for i = 1, 90 do
        w.stars[i] = {
            x = rng:next(),
            y = rng:next() * 0.62,
            s = rng:next() < 0.25 and 2 or 1,
            a = 0.4 + rng:next() * 0.6,
        }
    end

    -- 1. Seamless periodic surface heightmap (integer harmonics guarantee wrap at x=0 / x=W)
    local p1 = rng:next() * math.pi * 2
    local p2 = rng:next() * math.pi * 2
    local p3 = rng:next() * math.pi * 2
    local a1 = 2.0 + rng:next() * 2.2
    local a2 = 1.2 + rng:next() * 1.4
    local a3 = 0.6 + rng:next() * 0.9
    for tx = 0, W - 1 do
        local th = (tx / W) * math.pi * 2
        local sy = math.floor(35 + math.sin(th * 3 + p1) * a1 + math.sin(th * 7 + p2) * a2 + math.sin(th * 13 + p3) * a3)
        sy = math.max(28, math.min(43, sy))
        w.surfaceY[tx] = sy

        for ty = sy, H - 1 do
            if ty == sy then
                World.setTile(w, tx, ty, T.TURF)
            elseif ty < sy + 6 + (Data.hash(node.planetSeed, tx, 4) % 3) then
                World.setTile(w, tx, ty, T.DIRT)
            else
                World.setTile(w, tx, ty, T.ROCK)
            end
            if ty > sy + 1 then
                World.setBg(w, tx, ty, 1)
            end
        end
    end

    -- Flatten small ruin landing pads on surface for portals & ruins
    local function flattenPad(cx, halfW)
        local sy = w.surfaceY[cx % W]
        for dx = -halfW, halfW do
            local tx = (cx + dx) % W
            -- clear above
            for ty = sy - 10, sy - 1 do
                World.setTile(w, tx, ty, T.EMPTY)
                World.setBg(w, tx, ty, 0)
            end
            World.setTile(w, tx, sy, T.METAL)
            World.setBg(w, tx, sy, 1)
            for ty = sy + 1, sy + 4 do
                if World.getTile(w, tx, ty) == T.EMPTY then
                    World.setTile(w, tx, ty, T.DIRT)
                end
                World.setBg(w, tx, ty, 1)
            end
            w.surfaceY[tx] = sy
        end
        return sy
    end

    -- 2. Surface Beam Portals (2 evenly spaced; #1 auto-unlocked on beam-down)
    local p1x = 24
    local p2x = 184
    local p1y = flattenPad(p1x, 5)
    local p2y = flattenPad(p2x, 5)
    w.portals[#w.portals + 1] = { id = "surf_1", label = "Surface Landing", x = (p1x + 0.5) * TILE, y = p1y * TILE, depth = "Surface" }
    w.portals[#w.portals + 1] = { id = "surf_2", label = "Far Side Relay",  x = (p2x + 0.5) * TILE, y = p2y * TILE, depth = "Surface" }

    -- 3. Surface ruins & elevated one-way catwalks (fun vertical platforming!)
    for i = 0, 9 do
        local rx = (48 + i * 28 + rng:int(-4, 4)) % W
        if math.abs(World.shortestDX(rx * TILE, p1x * TILE)) > 9 * TILE and math.abs(World.shortestDX(rx * TILE, p2x * TILE)) > 9 * TILE then
            local sy = w.surfaceY[rx]
            local rw = rng:int(6, 10)
            -- Pillars & elevated catwalk deck
            for ty = sy - 4, sy - 1 do
                World.setBg(w, rx, ty, 2)
                World.setBg(w, rx + rw - 1, ty, 2)
                World.setTile(w, rx, ty, T.PILLAR)
                World.setTile(w, rx + rw - 1, ty, T.PILLAR)
            end
            placeLine(w, rx, rx + rw - 1, sy - 4, T.CATWALK)
            if rng:next() < 0.72 then
                w.chests[#w.chests + 1] = {
                    id = "s_" .. i, x = (rx + math.floor(rw / 2) + 0.5) * TILE, y = (sy - 4) * TILE,
                    tier = node.threat, opened = false, kind = "supply",
                }
            end
            w.spawnMarkers[#w.spawnMarkers + 1] = { x = (rx + 2) * TILE, y = sy * TILE - 8, kind = rng:next() < 0.5 and "raider" or "stalker" }
        end
    end

    -- 4. Mid-Depth Connected Caverns (ty = 56..86)
    local midY = 68
    for tx = 0, W - 1 do
        local th = (tx / W) * math.pi * 2
        local cy = math.floor(midY + math.sin(th * 5 + p2) * 8 + math.cos(th * 9 + p1) * 4)
        local ch = 6 + (Data.hash(node.planetSeed, math.floor(tx / 8), 88) % 3)
        for ty = cy, cy + ch - 1 do
            World.setTile(w, tx, ty, T.EMPTY)
            World.setBg(w, tx, ty, 1)
        end
        -- Occasional crystal glow
        if tx % 13 == 0 and rng:next() < 0.75 then
            World.setTile(w, tx, cy + ch - 1, T.CRYSTAL)
            w.lights[#w.lights + 1] = { x = (tx + 0.5) * TILE, y = (cy + ch - 1.5) * TILE, r = 135, col = biome.crystal }
        end
        -- Hazard pit with catwalk bridge over it
        if tx % 44 >= 18 and tx % 44 <= 25 then
            World.setTile(w, tx, cy + ch, T.HAZARD)
            World.setTile(w, tx, cy + ch - 2, T.CATWALK)
        end
    end

    -- Mid-depth Beam Portals (2)
    local mp1x, mp2x = 96, 256
    local function placeSubPortal(px, targetY, id, label, depthName)
        -- Find floor around targetY
        local fy = targetY
        while fy < H - 4 and not World.isSolid(w, px, fy) do fy = fy + 1 end
        carveRect(w, px - 4, fy - 6, 9, 6, T.EMPTY, 3)
        placeLine(w, px - 4, px + 4, fy, T.METAL)
        placeLine(w, px - 4, px + 4, fy - 7, T.RUIN)
        w.portals[#w.portals + 1] = { id = id, label = label, x = (px + 0.5) * TILE, y = fy * TILE, depth = depthName }
    end
    placeSubPortal(mp1x, 66, "mid_1", "Cavern Relay A", "Mid Caverns")
    placeSubPortal(mp2x, 66, "mid_2", "Cavern Relay B", "Mid Caverns")

    -- 5. Deep Dungeon Vault Corridors (ty = 104..128)
    local vaultY = 112
    for tx = 0, W - 1 do
        local vh = 7
        for ty = vaultY, vaultY + vh - 1 do
            World.setTile(w, tx, ty, T.EMPTY)
            World.setBg(w, tx, ty, 3)
        end
        World.setTile(w, tx, vaultY - 1, T.RUIN)
        World.setTile(w, tx, vaultY + vh, T.RUIN)
        if tx % 9 == 0 then
            World.setTile(w, tx, vaultY, T.PILLAR)
            World.setTile(w, tx, vaultY + vh - 1, T.PILLAR)
        end
        if tx % 15 == 4 then
            World.setTile(w, tx, vaultY + vh - 1, T.CRYSTAL)
            w.lights[#w.lights + 1] = { x = (tx + 0.5) * TILE, y = (vaultY + vh - 1.5) * TILE, r = 155, col = biome.crystal }
        end
        -- Mid catwalk tier in deep vault
        if tx % 18 >= 4 and tx % 18 <= 11 then
            World.setTile(w, tx, vaultY + 3, T.CATWALK)
        end
    end

    -- Deep Vault Portals (2)
    placeSubPortal(56, vaultY + 4, "deep_1", "Vault Gate Alpha", "Deep Vault")
    placeSubPortal(216, vaultY + 4, "deep_2", "Vault Gate Omega", "Deep Vault")

    -- 6. Deep Vault Boss Arena (centered around tx = 144)
    local bx0 = 132
    local bw = 24
    local byFloor = vaultY + 7
    carveRect(w, bx0, vaultY - 5, bw, 12, T.EMPTY, 3)
    placeLine(w, bx0 - 1, bx0 + bw, byFloor, T.METAL)
    placeLine(w, bx0 - 1, bx0 + bw, vaultY - 6, T.RUIN)
    placeLine(w, bx0 + 3, bx0 + 8, byFloor - 3, T.CATWALK)
    placeLine(w, bx0 + bw - 9, bx0 + bw - 4, byFloor - 3, T.CATWALK)
    placeLine(w, bx0 + 9, bx0 + 14, byFloor - 6, T.CATWALK)
    w.lights[#w.lights + 1] = { x = (bx0 + bw * 0.5) * TILE, y = (byFloor - 4) * TILE, r = 280, col = node.isOmega and {1.0, 0.3, 0.9} or {1.0, 0.72, 0.25} }

    w.bossSpawn = {
        x = (bx0 + bw * 0.5) * TILE,
        y = byFloor * TILE - 10,
        isOmega = node.isOmega and true or false,
    }
    w.chests[#w.chests + 1] = {
        id = "boss_vault", x = (bx0 + bw - 2.5) * TILE, y = byFloor * TILE,
        tier = math.min(5, node.threat + 1), opened = false, kind = "boss",
    }

    -- 7. Vertical Ruin Elevator Shafts (5 shafts connecting Surface -> Mid Caverns -> Deep Vault with climbable catwalks!)
    local shaftXs = { 40, 108, 172, 236, 292 }
    for _, sx in ipairs(shaftXs) do
        local topY = w.surfaceY[sx % W]
        for ty = topY, vaultY + 6 do
            carveRect(w, sx - 2, ty, 5, 1, T.EMPTY, 3)
            -- Ruin side walls
            if ty >= topY + 2 and not World.isSolid(w, sx - 3, ty) then
                -- Leave cavern/vault mouths open!
            end
            if ty >= topY and (ty - topY) % 3 == 0 then
                placeLine(w, sx - 1, sx + 1, ty, T.CATWALK)
            end
        end
        -- Torch/crystal beacons at shaft top and junctions
        w.lights[#w.lights + 1] = { x = (sx + 0.5) * TILE, y = (topY + 1) * TILE, r = 140, col = {0.95, 0.85, 0.45} }
    end

    -- 8. Mid Cavern & Deep Vault Supply Chests + Enemy Spawns
    for i = 0, 13 do
        local cx = (18 + i * 22 + rng:int(-3, 3)) % W
        -- Mid cavern floor
        local fy = midY - 6
        while fy < 98 and not World.isSolid(w, cx, fy) do fy = fy + 1 end
        if fy >= 56 and fy <= 94 then
            if i % 2 == 0 then
                w.chests[#w.chests + 1] = {
                    id = "m_" .. i, x = (cx + 0.5) * TILE, y = fy * TILE,
                    tier = math.min(5, node.threat), opened = false, kind = "supply",
                }
            end
            w.spawnMarkers[#w.spawnMarkers + 1] = {
                x = (cx + 0.5) * TILE, y = fy * TILE - 10,
                kind = rng:pick({ "raider", "stalker", "drone" }),
            }
        end
        -- Deep vault enemy & occasional fuel/gear cache
        local dx = (cx + 10) % W
        if math.abs(World.shortestDX(dx * TILE, w.bossSpawn.x)) > 16 * TILE then
            if i % 3 == 0 then
                w.chests[#w.chests + 1] = {
                    id = "d_" .. i, x = (dx + 0.5) * TILE, y = byFloor * TILE,
                    tier = math.min(5, node.threat + 1), opened = false, kind = "vault",
                }
            end
            w.spawnMarkers[#w.spawnMarkers + 1] = {
                x = (dx + 0.5) * TILE, y = byFloor * TILE - 10,
                kind = rng:pick({ "raider", "drone", "raider" }),
            }
        end
    end

    -- Surface roamers
    for i = 0, 11 do
        local ex = (36 + i * 25) % W
        if math.abs(World.shortestDX(ex * TILE, p1x * TILE)) > 7 * TILE then
            local sy = w.surfaceY[ex]
            w.spawnMarkers[#w.spawnMarkers + 1] = {
                x = (ex + 0.5) * TILE, y = sy * TILE - 10,
                kind = rng:pick({ "raider", "stalker", "drone" }),
            }
        end
    end

    -- Surface lush trees, bushes, boulders & mushrooms (placed outside landing pads, shafts & ruins)
    w.decor = {}
    local function pickTree()
        local ts = biome.treeSet or "oak_pine"
        if ts == "oak_pine" then return rng:next() < 0.6 and "treeOak" or "treePine"
        elseif ts == "oak_palm" then return rng:next() < 0.55 and "treeOak" or "treePalm"
        elseif ts == "palm_oak" then return rng:next() < 0.6 and "treePalm" or "treeOak"
        else return rng:next() < 0.6 and "treePine" or "treeOak" end
    end
    local nextTree = 4
    for tx = 0, W - 1 do
        local sy = w.surfaceY[tx]
        local nearPortal = math.abs(World.shortestDX(tx * TILE, p1x * TILE)) < 7 * TILE or math.abs(World.shortestDX(tx * TILE, p2x * TILE)) < 7 * TILE
        local nearShaft = false
        for _, sx in ipairs(shaftXs) do
            if math.abs(World.shortestDX(tx * TILE, sx * TILE)) < 4 * TILE then nearShaft = true; break end
        end
        local clear = (not nearPortal) and (not nearShaft)
            and World.getTile(w, tx, sy) == T.TURF
            and World.getTile(w, tx, sy - 1) == T.EMPTY
            and World.getTile(w, tx, sy - 4) ~= T.CATWALK
        if clear then
            local flat = math.abs((w.surfaceY[(tx - 1) % W] or sy) - sy) <= 1 and math.abs((w.surfaceY[(tx + 1) % W] or sy) - sy) <= 1
            if tx >= nextTree and flat then
                w.decor[#w.decor + 1] = {
                    kind = pickTree(),
                    x = (tx + 0.5) * TILE,
                    y = sy * TILE + 2,
                    scale = 1.45 + rng:next() * 0.30,
                    flip = rng:next() < 0.5 and -1 or 1,
                    phase = rng:next() * 6.28,
                }
                nextTree = tx + rng:int(6, 9)
            elseif tx % 4 == 0 and rng:next() < 0.62 then
                local pk = rng:pick({ "bush", "bush", "rock1", "rock2", "shrooms" })
                w.decor[#w.decor + 1] = {
                    kind = pk,
                    x = (tx + 0.5) * TILE,
                    y = sy * TILE + 2,
                    scale = pk == "shrooms" and 1.6 or (pk == "bush" and 1.35 or 1.0),
                    flip = rng:next() < 0.5 and -1 or 1,
                    phase = rng:next() * 6.28,
                }
            end
        end
    end

    -- Graphics caches (skipped in headless --test)
    if love.graphics and assets and assets.tiles then
        w.spriteBatch = love.graphics.newSpriteBatch(assets.tiles, BATCH_CAPACITY, "dynamic")
        w.lightCanvas = love.graphics.newCanvas(320, 180)
    end

    return w
end

function World.setDoorTiles(w, door)
    local tid = door.open and T.DOOR_OPEN or T.DOOR_CLOSED
    for ty = door.tyTop, door.tyTop + door.h - 1 do
        World.setTile(w, door.tx, ty, tid)
    end
end

function World.toggleDoor(w, door)
    door.open = not door.open
    World.setDoorTiles(w, door)
    return door.open
end

-- Generate walkable 3-deck multi-room Hub Station Interior (stairs, turbolift, doors & NPC terminals)
function World.generateHub(node, assets)
    local rng = Data.newRng((node and node.planetSeed or 101) + 909)
    local W, H, TILE = World.W, World.H, World.TILE
    local biome = Data.HUB_PALETTE

    local w = {
        isHub = true,
        node = node,
        biome = biome,
        W = W, H = H, TILE = TILE,
        tiles = newGrid(W, H),
        bg = newGrid(W, H),
        surfaceY = {},
        portals = {},
        chests = {},
        spawnMarkers = {},
        stars = {},
        lights = {},
        doors = {},
        terminals = {},
        signs = {},
        spriteBatch = nil,
        lightCanvas = nil,
    }

    for i = 1, 90 do
        w.stars[i] = {
            x = rng:next(),
            y = rng:next() * 0.85,
            s = rng:next() < 0.25 and 2 or 1,
            a = 0.45 + rng:next() * 0.55,
        }
    end

    -- Solid outer station hull
    carveRect(w, HUB_X0, HUB_CEIL_Y, HUB_X1 - HUB_X0 + 1, HUB_BASE_Y - HUB_CEIL_Y + 1, T.METAL, 3)

    -- 3 deck interiors
    carveRect(w, HUB_WEST_INNER_X, HUB_CEIL_Y + 1, (HUB_X1 - 2) - HUB_WEST_INNER_X + 1, (HUB_UPPER_Y - 1) - (HUB_CEIL_Y + 1) + 1, T.EMPTY, 3)
    carveRect(w, HUB_HANGAR_X0, HUB_UPPER_Y + 1, (HUB_X1 - 2) - HUB_HANGAR_X0 + 1, (HUB_MAIN_Y - 1) - (HUB_UPPER_Y + 1) + 1, T.EMPTY, 3)
    carveRect(w, HUB_WEST_INNER_X, HUB_MAIN_Y + 1, (HUB_X1 - 2) - HUB_WEST_INNER_X + 1, (HUB_LOWER_Y - 1) - (HUB_MAIN_Y + 1) + 1, T.EMPTY, 3)

    -- Double-height stairwell openings (generous headroom across every step)
    placeLine(w, HUB_UP_STAIR_X0 - HUB_STAIR_LEN + 1, HUB_X1 - 2, HUB_UPPER_Y, T.EMPTY)
    placeLine(w, HUB_LOW_STAIR_X0, HUB_X1 - 2, HUB_MAIN_Y, T.EMPTY)

    -- Vertical partition walls across decks
    for ty = HUB_CEIL_Y + 1, HUB_LOWER_Y - 1 do
        World.setTile(w, HUB_LIFT_WALL_W, ty, T.METAL)
        World.setTile(w, HUB_LIFT_WALL_E, ty, T.METAL)
    end
    for ty = HUB_MAIN_Y + 1, HUB_LOWER_Y - 1 do
        World.setTile(w, HUB_QOL_WALL_X, ty, T.METAL)
    end

    -- Central Turbolift shaft (carves floor slabs inside shaft, leaves lobby ledges)
    carveRect(w, HUB_LIFT_SHAFT_X0, HUB_CEIL_Y + 1, HUB_LIFT_SHAFT_W, (HUB_LOWER_Y - 1) - (HUB_CEIL_Y + 1) + 1, T.EMPTY, 3)

    -- 7 interactive sliding bulkhead doors
    local doorSpecs = {
        { tx = HUB_LIFT_WALL_W, tyTop = HUB_UPPER_Y - HUB_DOOR_H, label = "Med-Bay Door" },
        { tx = HUB_LIFT_WALL_E, tyTop = HUB_UPPER_Y - HUB_DOOR_H, label = "Promenade Door" },
        { tx = HUB_LIFT_WALL_W, tyTop = HUB_MAIN_Y - HUB_DOOR_H,  label = "Hangar Door" },
        { tx = HUB_LIFT_WALL_E, tyTop = HUB_MAIN_Y - HUB_DOOR_H,  label = "Atrium Door" },
        { tx = HUB_LIFT_WALL_W, tyTop = HUB_LOWER_Y - HUB_DOOR_H, label = "Depot Door" },
        { tx = HUB_LIFT_WALL_E, tyTop = HUB_LOWER_Y - HUB_DOOR_H, label = "Lower Hall Door" },
        { tx = HUB_QOL_WALL_X,  tyTop = HUB_LOWER_Y - HUB_DOOR_H, label = "QoL Lab Door" },
    }
    for i, ds in ipairs(doorSpecs) do
        local door = { id = "door_" .. i, tx = ds.tx, tyTop = ds.tyTop, h = HUB_DOOR_H, open = false, anim = 0, label = ds.label }
        World.setDoorTiles(w, door)
        w.doors[#w.doors + 1] = door
    end

    -- Grand Staircases (one-way diagonal stairs)
    for k = 0, HUB_STAIR_LEN - 1 do
        World.setTile(w, HUB_UP_STAIR_X0 - k, (HUB_MAIN_Y - 1) - k, T.STAIR_L)
        World.setTile(w, HUB_LOW_STAIR_X0 + k, HUB_MAIN_Y + k, T.STAIR_L)
    end

    -- Scenic orbital viewports (bg = 0 lets stars & ringed planet show through)
    local function addWindowRect(x0, x1, y0, y1)
        for y = y0, y1 do
            for x = x0, x1 do
                World.setTile(w, x, y, T.WINDOW)
                World.setBg(w, x, y, 0)
            end
        end
    end
    addWindowRect(109, 116, 22, 23) -- Med-Bay viewport
    addWindowRect(144, 149, 22, 23) -- Observation Promenade
    addWindowRect(156, 171, 22, 24) -- Atrium Skylight
    addWindowRect(105, 116, 29, 31) -- Hangar Bay panoramic glass

    -- Architectural support pillars
    local pillarRuns = {
        { x = 128, y0 = HUB_CEIL_Y + 1, y1 = HUB_UPPER_Y - 1 },
        { x = 143, y0 = HUB_UPPER_Y + 1, y1 = HUB_MAIN_Y - 1 },
        { x = 128, y0 = HUB_MAIN_Y + 1, y1 = HUB_LOWER_Y - 1 },
        { x = 148, y0 = HUB_MAIN_Y + 1, y1 = HUB_LOWER_Y - 1 },
        { x = 173, y0 = HUB_MAIN_Y + 1, y1 = HUB_LOWER_Y - 1 },
    }
    for _, pr in ipairs(pillarRuns) do
        for ty = pr.y0, pr.y1 do
            World.setTile(w, pr.x, ty, T.PILLAR)
        end
    end

    -- Central Turbolift Elevator
    w.elevator = {
        x = (HUB_LIFT_SHAFT_X0 + HUB_LIFT_SHAFT_W * 0.5) * TILE,
        y = HUB_MAIN_Y * TILE,
        w = HUB_LIFT_SHAFT_W * TILE,
        stops = { HUB_UPPER_Y * TILE, HUB_MAIN_Y * TILE, HUB_LOWER_Y * TILE },
        names = { "Upper Deck: Hospital", "Main Deck: Hangar & Atrium", "Lower Deck: Depot & QoL Lab" },
        stopIdx = 2,
    }

    -- Spawns & Hangar Starship visual
    w.dockSpawn = { x = 116.5 * TILE, y = HUB_MAIN_Y * TILE }
    w.medSpawn = { x = 112.5 * TILE, y = HUB_UPPER_Y * TILE }
    w.shipVisual = { x = 109.5 * TILE, y = HUB_MAIN_Y * TILE }

    -- Interactive room terminals & friendly NPCs
    w.terminals = {
        { id = "map",   x = 121.5 * TILE, y = HUB_MAIN_Y * TILE,  title = "NAV CONSOLE",     prompt = "[E] Ship Nav Console (Star Map & Warp)", col = {0.30, 0.88, 1.0} },
        { id = "cargo", x = 147.5 * TILE, y = HUB_MAIN_Y * TILE,  title = "CARGO LOCKER",    prompt = "[E] Personal Locker (Cargo, Gear & Fuel)", col = {0.42, 0.95, 0.65} },
        { id = "med",   x = 122.5 * TILE, y = HUB_UPPER_Y * TILE, title = "HOSPITAL & IMP.", prompt = "[E] Dr. Vance — Hospital & Gear Reclamation", col = {0.35, 0.95, 1.0}, npc = "med", npcDx = -34, npcFace = 1 },
        { id = "depot", x = 120.5 * TILE, y = HUB_LOWER_Y * TILE, title = "FUEL & ARMORY",   prompt = "[E] Quartermaster — Fuel Depot & Loaner Armory", col = {0.98, 0.72, 0.25}, npc = "depot", npcDx = -34, npcFace = 1 },
        { id = "qol",   x = 162.5 * TILE, y = HUB_LOWER_Y * TILE, title = "QoL ENGINEERING", prompt = "[E] Chief Engineer — QoL & Ship Upgrades", col = {0.78, 0.48, 1.0}, npc = "qol", npcDx = 34, npcFace = -1 },
    }

    -- Room plaques / directional signs
    w.signs = {
        { x = 116.5 * TILE, y = (HUB_UPPER_Y - 5.2) * TILE, text = "HANGAR BAY", col = {0.45, 0.88, 1.0} },
        { x = 137.5 * TILE, y = (HUB_UPPER_Y - 5.2) * TILE, text = "TURBOLIFT", col = {0.95, 0.84, 0.36} },
        { x = 151.0 * TILE, y = (HUB_UPPER_Y - 5.2) * TILE, text = "CENTRAL ATRIUM", col = {0.45, 0.95, 0.68} },
        { x = 160.5 * TILE, y = (HUB_UPPER_Y - 4.2) * TILE, text = "^ MED-BAY  |  [S] PASS  |  v QoL LAB", col = {0.86, 0.92, 1.0} },
        { x = 119.5 * TILE, y = (HUB_CEIL_Y + 1.8) * TILE,  text = "HOSPITAL & RECLAMATION", col = {0.35, 0.95, 1.0} },
        { x = 119.5 * TILE, y = (HUB_MAIN_Y + 1.8) * TILE,  text = "FUEL & ARMORY DEPOT", col = {0.98, 0.74, 0.28} },
        { x = 164.5 * TILE, y = (HUB_MAIN_Y + 1.8) * TILE,  text = "QoL ENGINEERING LAB", col = {0.80, 0.52, 1.0} },
    }

    -- Warm interior lighting
    w.lights = {
        { x = 114 * TILE, y = (HUB_UPPER_Y - 3) * TILE, r = 240, col = {0.72, 0.96, 1.0} },
        { x = 123 * TILE, y = (HUB_UPPER_Y - 3) * TILE, r = 200, col = {0.55, 0.94, 1.0} },
        { x = 146 * TILE, y = (HUB_UPPER_Y - 3) * TILE, r = 210, col = {0.78, 0.88, 1.0} },
        { x = 112 * TILE, y = (HUB_MAIN_Y - 3.5) * TILE, r = 290, col = {0.82, 0.90, 1.0} },
        { x = 123 * TILE, y = (HUB_MAIN_Y - 3) * TILE, r = 220, col = {0.52, 0.88, 1.0} },
        { x = 137.5 * TILE, y = (HUB_MAIN_Y - 3) * TILE, r = 190, col = {1.0, 0.88, 0.48} },
        { x = 152 * TILE, y = (HUB_MAIN_Y - 3) * TILE, r = 280, col = {0.85, 0.94, 0.98} },
        { x = 118 * TILE, y = (HUB_LOWER_Y - 3) * TILE, r = 260, col = {1.0, 0.80, 0.44} },
        { x = 147 * TILE, y = (HUB_LOWER_Y - 3) * TILE, r = 210, col = {0.80, 0.86, 0.98} },
        { x = 163 * TILE, y = (HUB_LOWER_Y - 3) * TILE, r = 270, col = {0.80, 0.56, 1.0} },
    }

    -- Station interior decorative props (lockers, barrels, crates, benches)
    w.decor = {
        { kind = "bench",   x = 128.5 * TILE, y = HUB_MAIN_Y * TILE,  scale = 1.3, flip = 1, phase = 0 },
        { kind = "box1",    x = 104.5 * TILE, y = HUB_MAIN_Y * TILE,  scale = 1.15, flip = 1, phase = 0 },
        { kind = "box2",    x = 105.6 * TILE, y = HUB_MAIN_Y * TILE,  scale = 1.15, flip = 1, phase = 0 },
        { kind = "barrel1", x = 124.8 * TILE, y = HUB_MAIN_Y * TILE,  scale = 1.35, flip = 1, phase = 0 },
        { kind = "locker",  x = 145.5 * TILE, y = HUB_MAIN_Y * TILE,  scale = 1.35, flip = 1, phase = 0 },
        { kind = "locker",  x = 149.5 * TILE, y = HUB_MAIN_Y * TILE,  scale = 1.35, flip = 1, phase = 0 },
        { kind = "bench",   x = 115.5 * TILE, y = HUB_UPPER_Y * TILE, scale = 1.3, flip = 1, phase = 0 },
        { kind = "locker",  x = 126.5 * TILE, y = HUB_UPPER_Y * TILE, scale = 1.35, flip = 1, phase = 0 },
        { kind = "bench",   x = 146.5 * TILE, y = HUB_UPPER_Y * TILE, scale = 1.3, flip = 1, phase = 0 },
        { kind = "barrel1", x = 110.5 * TILE, y = HUB_LOWER_Y * TILE, scale = 1.4, flip = 1, phase = 0 },
        { kind = "barrel2", x = 111.5 * TILE, y = HUB_LOWER_Y * TILE, scale = 1.4, flip = 1, phase = 0 },
        { kind = "box1",    x = 113.0 * TILE, y = HUB_LOWER_Y * TILE, scale = 1.2, flip = 1, phase = 0 },
        { kind = "box2",    x = 125.0 * TILE, y = HUB_LOWER_Y * TILE, scale = 1.2, flip = 1, phase = 0 },
        { kind = "locker",  x = 158.0 * TILE, y = HUB_LOWER_Y * TILE, scale = 1.35, flip = 1, phase = 0 },
        { kind = "box1",    x = 167.0 * TILE, y = HUB_LOWER_Y * TILE, scale = 1.2, flip = 1, phase = 0 },
        { kind = "barrel2", x = 168.3 * TILE, y = HUB_LOWER_Y * TILE, scale = 1.4, flip = 1, phase = 0 },
    }

    if love.graphics and assets and assets.tiles then
        w.spriteBatch = love.graphics.newSpriteBatch(assets.tiles, BATCH_CAPACITY, "dynamic")
        w.lightCanvas = love.graphics.newCanvas(320, 180)
    end

    return w
end

function World.updateHub(w, player, dt)
    if not w or not w.isHub then return end
    for _, d in ipairs(w.doors or {}) do
        local tgt = d.open and 1 or 0
        local cur = d.anim or 0
        if math.abs(tgt - cur) > 0.001 then
            local step = DOOR_ANIM_SPEED * dt
            d.anim = tgt > cur and math.min(tgt, cur + step) or math.max(tgt, cur - step)
        else
            d.anim = tgt
        end
    end
    if not w.elevator then return end
    local el = w.elevator
    local target = el.stops[el.stopIdx]
    local prevElY = el.y
    if math.abs(target - el.y) > 0.5 then
        local step = HUB_ELEVATOR_SPEED * dt
        if target > el.y then el.y = math.min(target, el.y + step)
        else el.y = math.max(target, el.y - step) end
        local dy = el.y - prevElY
        if player and math.abs(World.shortestDX(player.x, el.x)) <= (el.w + player.w) * 0.5 - 2
            and math.abs(player.y - prevElY) <= 6 and player.vy >= -10 and (player.dropTimer or 0) <= 0 then
            player.y = el.y
            player.vy = 0
            player.onGround = true
            if dy == 0 then player.y = el.y end
        end
    end
end

-- Fast wrapped collision check (returns adjusted x, y, vx, vy, onGround, hitHazard)
function World.moveAndCollide(w, e, dt, dropThrough)
    local TILE = World.TILE
    e.onGround = false
    local hitHazard = false

    -- Horizontal step
    e.x = World.wrapX(e.x + e.vx * dt)
    local hw = e.w * 0.5
    local tx0 = math.floor((e.x - hw) / TILE)
    local tx1 = math.floor((e.x + hw - 0.01) / TILE)
    local ty0 = math.floor((e.y - e.h + 2) / TILE)
    local ty1 = math.floor((e.y - 2) / TILE)
    if e.vx > 0 then
        for ty = ty0, ty1 do
            if World.isSolid(w, tx1, ty) then
                e.x = World.wrapX(tx1 * TILE - hw - 0.01)
                e.vx = 0
                break
            end
        end
    elseif e.vx < 0 then
        for ty = ty0, ty1 do
            if World.isSolid(w, tx0, ty) then
                e.x = World.wrapX((tx0 + 1) * TILE + hw + 0.01)
                e.vx = 0
                break
            end
        end
    end

    -- Vertical step
    local prevBottom = e.y
    e.y = e.y + e.vy * dt
    tx0 = math.floor((e.x - hw + 2) / TILE)
    tx1 = math.floor((e.x + hw - 2.01) / TILE)
    if e.vy >= 0 then
        local botTy = math.floor(e.y / TILE)
        local prevBotTy = math.floor((prevBottom - 1) / TILE)
        for tx = tx0, tx1 do
            local tid = World.getTile(w, tx, botTy)
            if Data.SOLID_TILES[tid] then
                e.y = botTy * TILE
                e.vy = 0
                e.onGround = true
                break
            elseif tid == T.CATWALK and not dropThrough and prevBotTy < botTy then
                e.y = botTy * TILE
                e.vy = 0
                e.onGround = true
                break
            elseif tid == T.HAZARD then
                hitHazard = true
            end
        end
    else
        local topTy = math.floor((e.y - e.h) / TILE)
        for tx = tx0, tx1 do
            if World.isSolid(w, tx, topTy) then
                e.y = (topTy + 1) * TILE + e.h
                e.vy = 0
                break
            end
        end
    end

    -- One-way diagonal stairs & Hub turbolift elevator
    if not dropThrough and e.vy >= -40 then
        local ctxTx = math.floor(e.x / TILE)
        local sty0 = math.floor((e.y - 2) / TILE)
        for _, sty in ipairs({ sty0 - 1, sty0, math.floor(e.y / TILE) }) do
            local stid = World.getTile(w, ctxTx, sty)
            if stid == T.STAIR_R or stid == T.STAIR_L then
                local u = math.max(0, math.min(1, (e.x - ctxTx * TILE) / TILE))
                local stairY = (stid == T.STAIR_R) and ((sty + 1 - u) * TILE) or ((sty + u) * TILE)
                if e.y >= stairY - STAIR_SNAP_BELOW and prevBottom <= stairY + STAIR_SNAP_ABOVE then
                    e.y = stairY
                    e.vy = 0
                    e.onGround = true
                    break
                end
            end
        end
    end
    if w.elevator and e.vy >= 0 then
        local el = w.elevator
        if math.abs(World.shortestDX(e.x, el.x)) <= (el.w + e.w) * 0.5 - 2 and prevBottom <= el.y + 6 and e.y >= el.y then
            e.y = el.y
            e.vy = 0
            e.onGround = true
        end
    end

    -- Check hazard overlap on body
    local bodyTy = math.floor((e.y - 6) / TILE)
    if World.isHazard(w, math.floor(e.x / TILE), bodyTy) then
        hitHazard = true
    end

    return hitHazard
end

local function tileTint(biome, tid)
    if tid == T.TURF then return biome.turf
    elseif tid == T.DIRT then return biome.dirt
    elseif tid == T.ROCK then return biome.rock
    elseif tid == T.RUIN then return biome.ruin
    elseif tid == T.METAL then return biome.metal
    elseif tid == T.CATWALK then return biome.metal
    elseif tid == T.HAZARD then return biome.hazard
    elseif tid == T.CRYSTAL then return biome.crystal
    elseif tid == T.PILLAR then return biome.ruin
    elseif tid == T.BG_WALL then return biome.rock
    elseif tid == T.STAIR_R or tid == T.STAIR_L then return biome.metal
    elseif tid == T.WINDOW then return biome.window or biome.crystal
    elseif tid == T.DOOR_CLOSED or tid == T.DOOR_OPEN then return biome.door or biome.metal
    end
    return {1, 1, 1}
end

function World.drawBackground(w, camX, camY, sw, sh, time, assets)
    local b = w.biome
    -- Sky gradient bands
    local bands = 8
    local bh = sh / bands
    for i = 0, bands - 1 do
        local t = i / (bands - 1)
        love.graphics.setColor(
            b.skyTop[1] + (b.skyBot[1] - b.skyTop[1]) * t,
            b.skyTop[2] + (b.skyBot[2] - b.skyTop[2]) * t,
            b.skyTop[3] + (b.skyBot[3] - b.skyTop[3]) * t, 1
        )
        love.graphics.rectangle("fill", 0, i * bh, sw, bh + 1)
    end

    -- Underground fade tint when camera descends below surface (skip in orbital Hub)
    local depthFade = w.isHub and 0 or math.max(0, math.min(1, (camY + sh * 0.5 - 40 * w.TILE) / (16 * w.TILE)))

    if w.isHub then
        -- Crisp starfield & orbital planet visible through station viewports
        for _, st in ipairs(w.stars) do
            local sx = ((st.x * sw - camX * 0.04) % sw)
            local twinkle = 0.75 + 0.25 * math.sin(time * 2 + st.x * 50)
            love.graphics.setColor(0.92, 0.96, 1.0, st.a * twinkle)
            love.graphics.rectangle("fill", sx, st.y * sh, st.s, st.s)
        end
        local px = (sw * 0.72 - camX * 0.015) % (sw + 240) - 120
        love.graphics.setColor(b.planetCol[1], b.planetCol[2], b.planetCol[3], 0.55)
        love.graphics.circle("fill", px, sh * 0.30, 74)
        love.graphics.setColor(1, 1, 1, 0.24)
        love.graphics.ellipse("line", px, sh * 0.30, 118, 18)
    elseif depthFade < 0.95 then
        local bg = assets and assets.bg
        local vis = 1 - depthFade
        local mul = b.tileMul or {1, 1, 1}
        -- Sunny drifting clouds + far horizon backdrop
        if bg and bg.sunnyBack and b.id ~= "sanctuary" then
            local iw, ih = bg.sunnyBack:getDimensions()
            local sc = math.max(sh / ih, 2.2)
            local stepW = iw * sc
            local ox = -((camX * 0.03 + time * 4) % stepW)
            love.graphics.setColor(mul[1], mul[2], mul[3], vis * 0.85)
            local x = ox
            while x < sw do
                love.graphics.draw(bg.sunnyBack, x, sh * 0.5 - ih * sc * 0.5, 0, sc, sc)
                x = x + stepW
            end
        elseif bg and bg.sunnyBack then
            -- Starlit Sanctuary: twinkle stars over sapphire sky
            for _, st in ipairs(w.stars) do
                local sx = ((st.x * sw - camX * 0.04) % sw)
                local twinkle = 0.7 + 0.3 * math.sin(time * 2.2 + st.x * 50)
                love.graphics.setColor(0.92, 0.96, 1.0, st.a * twinkle * vis)
                love.graphics.rectangle("fill", sx, st.y * sh, st.s, st.s)
            end
        end
        if bg and bg.clouds then
            local cw, ch = bg.clouds:getDimensions()
            local sc = 1.65
            local stepW = cw * sc
            local ox = -((camX * 0.06 + time * 8) % stepW)
            love.graphics.setColor(1.0, 1.0, 1.0, vis * (b.id == "sanctuary" and 0.25 or 0.72))
            local x = ox
            while x < sw do
                love.graphics.draw(bg.clouds, x, sh * 0.16, 0, sc, sc)
                x = x + stepW
            end
        end
        -- Gas giant subtly glowing in daytime sky
        local px = (sw * 0.76 - camX * 0.015) % (sw + 220) - 110
        love.graphics.setColor(b.planetCol[1], b.planetCol[2], b.planetCol[3], (b.id == "sanctuary" and 0.58 or 0.24) * vis)
        love.graphics.circle("fill", px, sh * 0.22, 56)
        love.graphics.setColor(1, 1, 1, 0.18 * vis)
        love.graphics.ellipse("line", px, sh * 0.22, 92, 14)

        -- Clean distant rolling green hills (skip pine_bg strip which has transparent gaps between frames)
        if bg and bg.farGrounds then
            local fw, fh = bg.farGrounds:getDimensions()
            local sc = 1.55
            local stepW = fw * sc
            local ox = -((camX * 0.24) % stepW)
            love.graphics.setColor(mul[1], mul[2], mul[3], vis * 0.95)
            local x = ox
            while x < sw do
                love.graphics.draw(bg.farGrounds, x, sh - fh * sc + 16, 0, sc, sc)
                x = x + stepW
            end
        end
    end

    if depthFade > 0 then
        love.graphics.setColor(0.05, 0.06, 0.10, depthFade * 0.92)
        love.graphics.rectangle("fill", 0, 0, sw, sh)
    end
end

-- Draw surface flora (trees, bushes, boulders) and Hub station interior props
function World.drawDecor(w, assets, camX, camY, sw, sh, time)
    if not w.decor or not assets or not assets.props then return end
    local centerW = camX + sw * 0.5
    local halfW = sw * 0.5
    for _, d in ipairs(w.decor) do
        local img = assets.props[d.kind]
        if img then
            local sx = World.shortestDX(d.x, centerW) + halfW
            local sy = d.y - camY
            local iw, ih = img:getDimensions()
            local drawW = iw * d.scale
            if sx > -drawW and sx < sw + drawW and sy > -64 and sy < sh + ih * d.scale + 48 then
                local sway = 0
                if d.kind == "treeOak" or d.kind == "treePine" or d.kind == "treePalm" then
                    sway = math.sin(time * 1.4 + (d.phase or 0)) * 0.025
                end
                local mul = (not w.isHub and w.biome.tileMul) or {1, 1, 1}
                love.graphics.setColor(mul[1], mul[2], mul[3], 1)
                love.graphics.draw(img, sx, sy, sway, d.scale * (d.flip or 1), d.scale, iw * 0.5, ih)
            end
        end
    end
end

-- Draw visible 32x32 tiles via single-draw-call SpriteBatch with neighbor autotiling
function World.drawTiles(w, assets, camX, camY, sw, sh, time)
    local TILE = World.TILE
    local batch = w.spriteBatch
    if not batch then return end

    batch:clear()
    local tx0 = math.floor(camX / TILE) - 1
    local tx1 = math.floor((camX + sw) / TILE) + 1
    local ty0 = math.max(0, math.floor(camY / TILE) - 1)
    local ty1 = math.min(w.H - 1, math.floor((camY + sh) / TILE) + 1)
    local pulse = 0.85 + 0.15 * math.sin(time * 5)
    local auto = assets.auto and assets.auto.turfM and assets.auto or nil
    local mul = (not w.isHub and w.biome.tileMul) or {1, 1, 1}

    -- Pass 1: Background walls
    for ty = ty0, ty1 do
        for tx = tx0, tx1 do
            local bg = World.getBg(w, tx, ty)
            if bg > 0 and not Data.SOLID_TILES[World.getTile(w, tx, ty)] then
                local dx = tx * TILE - camX
                local dy = ty * TILE - camY
                if auto then
                    if w.isHub then
                        local slot = auto.indBg[((tx + ty) % #auto.indBg) + 1]
                        batch:setColor(0.62, 0.68, 0.78, 0.95)
                        batch:add(assets.tileQuads[slot], dx, dy)
                    elseif bg == 3 then
                        local slot = auto.ruinC[((tx * 7 + ty * 13) % #auto.ruinC) + 1]
                        batch:setColor(0.50 * mul[1], 0.50 * mul[2], 0.50 * mul[3], 0.95)
                        batch:add(assets.tileQuads[slot], dx, dy)
                    else
                        local slot = auto.earthC[((tx * 5 + ty * 9) % #auto.earthC) + 1]
                        batch:setColor(0.55 * mul[1], 0.55 * mul[2], 0.55 * mul[3], 0.92)
                        batch:add(assets.tileQuads[slot], dx, dy)
                    end
                else
                    local c = bg == 3 and w.biome.ruin or w.biome.rock
                    batch:setColor(c[1] * 0.44, c[2] * 0.44, c[3] * 0.44, 0.92)
                    batch:add(assets.tileQuads[T.BG_WALL], dx, dy)
                end
            end
        end
    end

    -- Pass 2: Foreground neighbor-autotiled terrain & structures
    for ty = ty0, ty1 do
        for tx = tx0, tx1 do
            local tid = World.getTile(w, tx, ty)
            if tid > 0 then
                -- Hub blast doors are drawn as smooth 8-frame animations in Entities.drawWorldObjects
                if w.isHub and (tid == T.DOOR_CLOSED or tid == T.DOOR_OPEN) then
                    -- skip tile quad
                else
                    local dx = tx * TILE - camX
                    local dy = ty * TILE - camY
                    if auto then
                        local upS = World.isSolid(w, tx, ty - 1)
                        local dnS = World.isSolid(w, tx, ty + 1)
                        local ltS = World.isSolid(w, tx - 1, ty)
                        local rtS = World.isSolid(w, tx + 1, ty)
                        local v3 = ((tx * 7 + ty * 13) % 3) + 1
                        local v6 = ((tx * 11 + ty * 17) % 6) + 1
                        local slot = tid
                        local tint = mul

                        if tid == T.TURF then
                            slot = (not ltS) and auto.turfTL or ((not rtS) and auto.turfTR or auto.turfM[v3])
                            if not upS and World.getTile(w, tx, ty - 1) == T.EMPTY then
                                local cap = (not ltS) and auto.grassCapL or ((not rtS) and auto.grassCapR or auto.grassCapM[v3])
                                batch:setColor(tint[1], tint[2], tint[3], 1)
                                batch:add(assets.tileQuads[cap], dx, dy - TILE)
                            end
                        elseif tid == T.DIRT then
                            if not dnS then
                                slot = (not ltS) and auto.earthBL or ((not rtS) and auto.earthBR or auto.earthB[v3])
                            elseif not ltS then
                                slot = auto.earthL[(ty % 2) + 1]
                            elseif not rtS then
                                slot = auto.earthR[(ty % 2) + 1]
                            else
                                slot = auto.earthC[v6]
                            end
                        elseif tid == T.ROCK then
                            if not upS then
                                slot = (not ltS) and auto.rockTL or ((not rtS) and auto.rockTR or auto.rockT[v3])
                            elseif not dnS then
                                slot = (not ltS) and auto.rockBL or ((not rtS) and auto.rockBR or auto.rockB[v3])
                            elseif not ltS then
                                slot = auto.rockL[(ty % 2) + 1]
                            elseif not rtS then
                                slot = auto.rockR[(ty % 2) + 1]
                            else
                                slot = auto.rockC[v6]
                            end
                        elseif tid == T.RUIN then
                            slot = auto.ruinC[v6]
                        elseif tid == T.PILLAR then
                            if w.isHub then
                                slot = auto.indPillar
                                tint = {1, 1, 1}
                            else
                                local upP = World.getTile(w, tx, ty - 1) == T.PILLAR
                                local dnP = World.getTile(w, tx, ty + 1) == T.PILLAR
                                slot = (not upP) and auto.pillar[1] or ((not dnP) and auto.pillar[3] or auto.pillar[2])
                            end
                        elseif tid == T.METAL then
                            tint = {1, 1, 1}
                            if not upS then
                                slot = (not ltS) and auto.metalTL or ((not rtS) and auto.metalTR or auto.metalT[v3])
                            elseif not dnS then
                                slot = (not ltS) and auto.metalBL or ((not rtS) and auto.metalBR or auto.metalB)
                            elseif not ltS then
                                slot = auto.metalL
                            elseif not rtS then
                                slot = auto.metalR
                            else
                                slot = auto.metalC[v3]
                            end
                        elseif tid == T.CATWALK then
                            local ltC = World.getTile(w, tx - 1, ty) == T.CATWALK
                            local rtC = World.getTile(w, tx + 1, ty) == T.CATWALK
                            local useInd = w.isHub or World.getTile(w, tx - 1, ty) == T.METAL or World.getTile(w, tx + 1, ty) == T.METAL
                            local ps = useInd and auto.indPlat or auto.woodPlat
                            tint = useInd and {1, 1, 1} or mul
                            slot = (not ltC and rtC) and ps.l or ((ltC and not rtC) and ps.r or ps.m)
                        elseif tid == T.HAZARD then
                            slot = auto.hazard
                            tint = { pulse, pulse, pulse }
                        elseif tid == T.CRYSTAL then
                            local c = w.biome.crystal
                            tint = { c[1] * pulse, c[2] * pulse, c[3] * pulse }
                        elseif tid == T.STAIR_R or tid == T.STAIR_L or tid == T.WINDOW then
                            local c = tileTint(w.biome, tid)
                            tint = tid == T.WINDOW and c or {1, 1, 1}
                        end

                        batch:setColor(tint[1], tint[2], tint[3], 1)
                        batch:add(assets.tileQuads[slot], dx, dy)
                    else
                        local c = tileTint(w.biome, tid)
                        if tid == T.HAZARD or tid == T.CRYSTAL then
                            batch:setColor(c[1] * pulse, c[2] * pulse, c[3] * pulse, 1)
                        else
                            batch:setColor(c[1], c[2], c[3], 1)
                        end
                        batch:add(assets.tileQuads[tid], dx, dy)
                    end
                end
            end
        end
    end

    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(batch)
end

-- Draw underground flashlight & glow lightmap (multiply blend)
function World.drawLighting(w, assets, camX, camY, sw, sh, player, aimAngle, projectiles)
    if not w.lightCanvas or not assets.lightGrad then return end
    local lc = w.lightCanvas
    local lw, lh = lc:getWidth(), lc:getHeight()
    local sx, sy = lw / sw, lh / sh

    -- Darkness strength scales smoothly with player depth below surface (gentle ambient in Hub)
    local dark
    if w.isHub then
        dark = HUB_AMBIENT_DARK
    else
        local ptx = math.floor(player.x / w.TILE) % w.W
        local surfPix = (w.surfaceY[ptx] or 35) * w.TILE
        dark = math.max(0, math.min(0.84, (player.y - surfPix) / (10 * w.TILE)))
    end
    if dark <= 0.04 then return end

    love.graphics.setCanvas(lc)
    love.graphics.clear(1 - dark, 1 - dark, 1 - dark * 0.92, 1)
    love.graphics.setBlendMode("add")

    local function addGlow(wx, wy, rad, col, alpha)
        local dx = World.shortestDX(wx, camX + sw * 0.5) + sw * 0.5
        local dy = wy - camY
        if dx < -rad or dx > sw + rad or dy < -rad or dy > sh + rad then return end
        local scale = (rad * 2 * sx) / 64
        love.graphics.setColor(col[1], col[2], col[3], alpha or 0.9)
        love.graphics.draw(assets.lightGrad, dx * sx, dy * sy, 0, scale, scale, 32, 32)
    end

    -- Player suit ambient glow
    addGlow(player.x, player.y - 26, 130, {0.95, 0.98, 1.0}, 0.95)

    -- Directional Suit Flashlight Cone following mouse aim (caves/planets only)
    if not w.isHub then
        local psx = (World.shortestDX(player.x, camX + sw * 0.5) + sw * 0.5) * sx
        local psy = (player.y - 34 - camY) * sy
        local coneLen = 370 * sx
        local spread = 0.34
        love.graphics.setColor(1.0, 0.98, 0.85, 0.85)
        love.graphics.polygon("fill",
            psx, psy,
            psx + math.cos(aimAngle - spread) * coneLen, psy + math.sin(aimAngle - spread) * coneLen,
            psx + math.cos(aimAngle - spread * 0.5) * (coneLen * 1.08), psy + math.sin(aimAngle - spread * 0.5) * (coneLen * 1.08),
            psx + math.cos(aimAngle) * (coneLen * 1.12), psy + math.sin(aimAngle) * (coneLen * 1.12),
            psx + math.cos(aimAngle + spread * 0.5) * (coneLen * 1.08), psy + math.sin(aimAngle + spread * 0.5) * (coneLen * 1.08),
            psx + math.cos(aimAngle + spread) * coneLen, psy + math.sin(aimAngle + spread) * coneLen
        )
    end

    -- Crystals & static lights
    for _, l in ipairs(w.lights) do
        addGlow(l.x, l.y, l.r, l.col, 0.72)
    end

    -- Beam portals
    for _, p in ipairs(w.portals) do
        addGlow(p.x, p.y - 36, 175, {0.30, 0.90, 1.0}, 0.95)
    end

    -- Projectiles
    for _, pr in ipairs(projectiles or {}) do
        addGlow(pr.x, pr.y, pr.blast and pr.blast > 0 and 95 or 55, pr.color or {1, 0.8, 0.4}, 0.85)
    end

    love.graphics.setBlendMode("alpha")
    love.graphics.setCanvas()

    love.graphics.setBlendMode("multiply", "premultiplied")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(lc, 0, 0, 0, sw / lw, sh / lh)
    love.graphics.setBlendMode("alpha")
end

return World
