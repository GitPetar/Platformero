-- =============================================================================
-- STARTER PLANET GENERATOR — "VERDANT PRIME" (src/world/starter_planet_generator.lua)
-- Fixed, 100% deterministic starter planet (cell 1,0 | planetSeed = 10001)
-- serving as the canonical gameplay blueprint for future level generation.
--
-- Reusable primitives inspired by Starbound (terrestrial_worlds.config,
-- forest.biome, distributions.config, and ASCII .dungeon microdungeons):
--   - composeHeightProfile : smooth cosine-interpolated wrapping terrain heights
--   - paintStrata          : turf/dirt/rock strata with deterministic rock clumps
--   - carveNaturalTunnel   : organic diagonal/winding sloping cave corridors
--   - stampBlueprint       : ASCII microdungeon stamper (tiles, bg, chests, spawns)
--   - scatterClumpedFlora  : periodic clumped groves with landmark clearings
-- =============================================================================

local Constants = require("src.config.constants")
local Biomes = require("src.config.biomes")
local Tiles = require("src.config.tiles")
local Random = require("src.core.random")
local WorldGrid = require("src.world.world_grid")
local FloatingPlatforms = require("src.world.floating_platforms")
local NavGraph = require("src.world.nav_graph")

local StarterPlanetGenerator = {}

local TILE_ID = Tiles.ID

-- -----------------------------------------------------------------------------
-- Reusable Starbound-Inspired Level Generation Primitives
-- -----------------------------------------------------------------------------

-- Smooth cosine-interpolated wrapping height profile from sorted { x, y } points.
function StarterPlanetGenerator.composeHeightProfile(W, controlPoints)
    local heights = {}
    local n = #controlPoints
    if n == 0 then
        for tx = 0, W - 1 do heights[tx] = 36 end
        return heights
    end
    for i = 1, n do
        local a = controlPoints[i]
        local b = controlPoints[(i % n) + 1]
        local x0 = a.x
        local x1 = (b.x > a.x) and b.x or (b.x + W)
        local span = math.max(1, x1 - x0)
        for tx = x0, x1 - 1 do
            local t = (tx - x0) / span
            local blend = (1 - math.cos(t * math.pi)) * 0.5
            heights[tx % W] = math.floor(a.y + (b.y - a.y) * blend + 0.5)
        end
    end
    return heights
end

-- Paints turf, dirt, deterministic rock clump pockets, and subsurface background.
function StarterPlanetGenerator.paintStrata(world, surfaceY, seed)
    local W, H = world.W, world.H
    for tx = 0, W - 1 do
        local sy = surfaceY[tx]
        world.surfaceY[tx] = sy
        local dirtDepth = 5 + (Random.makeHash(seed, tx, 4) % 3)
        for ty = sy, H - 1 do
            if ty == sy then
                WorldGrid.setTile(world, tx, ty, TILE_ID.TURF)
            elseif ty < sy + dirtDepth then
                WorldGrid.setTile(world, tx, ty, TILE_ID.DIRT)
            else
                WorldGrid.setTile(world, tx, ty, TILE_ID.ROCK)
            end
            -- Deterministic "largeClumps" cobble/rock pockets inside dirt layer
            if ty > sy + 1 and ty < sy + dirtDepth then
                local clump = Random.makeHash(seed, math.floor(tx / 3), math.floor(ty / 2), 19) % 7
                if clump == 0 then
                    WorldGrid.setTile(world, tx, ty, TILE_ID.ROCK)
                end
            end
            if ty > sy + 1 then
                WorldGrid.setBackground(world, tx, ty, 1)
            end
        end
    end
end

-- Carves an organic diagonal/winding cave tunnel between { x, y } waypoints.
function StarterPlanetGenerator.carveNaturalTunnel(world, waypoints, radius, bgKind, seed)
    local r = radius or 3
    bgKind = bgKind or 1
    for i = 1, #waypoints - 1 do
        local a = waypoints[i]
        local b = waypoints[i + 1]
        local dx = b.x - a.x
        local dy = b.y - a.y
        local steps = math.max(1, math.ceil(math.max(math.abs(dx), math.abs(dy))))
        for s = 0, steps do
            local t = s / steps
            local cx = math.floor(a.x + dx * t + 0.5)
            local cy = math.floor(a.y + dy * t + 0.5)
            local jitter = ((Random.makeHash(seed or 1, math.floor(cx / 3), math.floor(cy / 3), 53) % 3) - 1)
            local localR = math.max(2, r + (jitter > 0 and 1 or 0))
            for oy = -localR, localR - 1 do
                for ox = -localR, localR do
                    if (ox * ox) / (localR * localR + 1) + (oy * oy) / (localR * localR + 1) <= 1.05 then
                        local tx = (cx + ox) % world.W
                        local ty = cy + oy
                        if ty >= 2 and ty < world.H - 2 then
                            WorldGrid.setTile(world, tx, ty, TILE_ID.EMPTY)
                            WorldGrid.setBackground(world, tx, ty, bgKind)
                        end
                    end
                end
            end
        end
    end
end

-- Stamps an ASCII microdungeon blueprint (Starbound .dungeon style) at top-left (x0, y0).
-- Legend values can specify: { tile, bg, chest, spawn, light }.
function StarterPlanetGenerator.stampBlueprint(world, x0, y0, rows, legend)
    local tilePx = world.TILE
    for rIdx = 1, #rows do
        local row = rows[rIdx]
        local ty = y0 + rIdx - 1
        for cIdx = 1, #row do
            local ch = row:sub(cIdx, cIdx)
            local spec = legend[ch]
            if spec then
                local tx = (x0 + cIdx - 1) % world.W
                if spec.tile ~= nil then
                    WorldGrid.setTile(world, tx, ty, spec.tile)
                end
                if spec.bg ~= nil then
                    WorldGrid.setBackground(world, tx, ty, spec.bg)
                end
                if spec.chest then
                    world.chests[#world.chests + 1] = {
                        id = spec.chest.id or ("bp_" .. tx .. "_" .. ty),
                        x = (tx + 0.5) * tilePx,
                        y = (ty + 1) * tilePx,
                        tier = spec.chest.tier or 1,
                        opened = false,
                        kind = spec.chest.kind or "supply",
                    }
                end
                if spec.spawn then
                    world.spawnMarkers[#world.spawnMarkers + 1] = {
                        x = (tx + 0.5) * tilePx,
                        y = (ty + 1) * tilePx - 6,
                        kind = spec.spawn.kind or "humanoid",
                        levelOverride = spec.spawn.levelOverride,
                    }
                end
                if spec.light then
                    world.lights[#world.lights + 1] = {
                        x = (tx + 0.5) * tilePx,
                        y = (ty + 0.5) * tilePx,
                        r = spec.light.r or 150,
                        col = spec.light.col or { 0.40, 0.96, 0.85 },
                    }
                end
            end
        end
    end
end

-- Scatters periodic clumped surface flora while respecting landmark clearings.
function StarterPlanetGenerator.scatterClumpedFlora(world, biome, rng, exclusions)
    local tilePx = world.TILE
    local nextTreeX = 4
    for tx = 0, world.W - 1 do
        local excluded = false
        for i = 1, #exclusions do
            local ex = exclusions[i]
            local dist = math.abs(WorldGrid.shortestHorizontalDistance(tx * tilePx, ex.x * tilePx, world))
            if dist <= ex.r * tilePx then
                excluded = true
                break
            end
        end
        local sy = world.surfaceY[tx]
        if not excluded
            and WorldGrid.getTile(world, tx, sy) == TILE_ID.TURF
            and WorldGrid.getTile(world, tx, sy - 1) == TILE_ID.EMPTY
            and WorldGrid.getTile(world, tx, sy - 4) ~= TILE_ID.CATWALK then
            local leftY = world.surfaceY[(tx - 1) % world.W] or sy
            local rightY = world.surfaceY[(tx + 1) % world.W] or sy
            local isFlat = math.abs(leftY - sy) <= 1 and math.abs(rightY - sy) <= 1
            local wave = math.sin((tx / world.W) * math.pi * 16)
            if wave > -0.35 and tx >= nextTreeX and isFlat then
                local kind = rng:next() < 0.65 and "treeOak" or "treePine"
                world.decor[#world.decor + 1] = {
                    kind = kind,
                    x = (tx + 0.5) * tilePx,
                    y = sy * tilePx + 2,
                    scale = 1.45 + rng:next() * 0.25,
                    flip = rng:next() < 0.5 and -1 or 1,
                    phase = rng:next() * 6.28,
                }
                nextTreeX = tx + rng:int(6, 10)
            elseif tx % 4 == 0 and rng:next() < 0.55 then
                local propKind = rng:pick({ "bush", "bush", "rock1", "rock2", "shrooms" })
                world.decor[#world.decor + 1] = {
                    kind = propKind,
                    x = (tx + 0.5) * tilePx,
                    y = sy * tilePx + 2,
                    scale = propKind == "shrooms" and 1.55 or (propKind == "bush" and 1.3 or 1.0),
                    flip = rng:next() < 0.5 and -1 or 1,
                    phase = rng:next() * 6.28,
                }
            end
        end
    end
end

-- -----------------------------------------------------------------------------
-- Local Builders for Verdant Prime
-- -----------------------------------------------------------------------------

local function clearColumnAbove(world, x0, x1, floorY)
    for tx = x0, x1 do
        for ty = floorY - 12, floorY - 1 do
            WorldGrid.setTile(world, tx, ty, TILE_ID.EMPTY)
            WorldGrid.setBackground(world, tx, ty, 0)
        end
    end
end

local function flattenPad(world, centerX, halfW, padY, tileId)
    for tx = centerX - halfW, centerX + halfW do
        local wx = tx % world.W
        clearColumnAbove(world, wx, wx, padY)
        WorldGrid.setTile(world, wx, padY, tileId or TILE_ID.METAL)
        WorldGrid.setBackground(world, wx, padY, 1)
        for ty = padY + 1, padY + 4 do
            if WorldGrid.getTile(world, wx, ty) == TILE_ID.EMPTY then
                WorldGrid.setTile(world, wx, ty, TILE_ID.DIRT)
            end
            WorldGrid.setBackground(world, wx, ty, 1)
        end
        world.surfaceY[wx] = padY
    end
end

local function placePortal(world, tx, floorY, id, label, depth)
    world.portals[#world.portals + 1] = {
        id = id,
        label = label,
        x = (tx + 0.5) * world.TILE,
        y = floorY * world.TILE,
        depth = depth,
    }
end

local function buildGiantTree(world, tx, height, chestId)
    local baseY = world.surfaceY[tx % world.W]
    local topY = math.max(8, baseY - height)
    for y = topY, baseY - 1 do
        WorldGrid.setTile(world, tx, y, TILE_ID.TREE_TRUNK)
        WorldGrid.setTile(world, tx + 1, y, TILE_ID.TREE_TRUNK)
        if (baseY - y) % 4 == 0 then
            local side = (((baseY - y) / 4) % 2 == 0) and -1 or 1
            local b0 = side < 0 and (tx - 5) or (tx + 2)
            local b1 = side < 0 and (tx - 1) or (tx + 6)
            WorldGrid.placeHorizontalLine(world, b0, b1, y, TILE_ID.CATWALK)
            WorldGrid.setTile(world, side < 0 and (tx - 4) or (tx + 5), y + 1, TILE_ID.GRAPPLE_BG)
        end
    end
    WorldGrid.placeHorizontalLine(world, tx - 4, tx + 5, topY, TILE_ID.CATWALK)
    if chestId then
        world.chests[#world.chests + 1] = {
            id = chestId,
            x = (tx + 0.5) * world.TILE,
            y = topY * world.TILE,
            tier = 1,
            opened = false,
            kind = "supply",
        }
    end
end

-- -----------------------------------------------------------------------------
-- Canonical Verdant Prime Generator (Fixed Starter Planet)
-- -----------------------------------------------------------------------------

function StarterPlanetGenerator.generate(node, assets)
    local W = Constants.WORLD_WIDTH_TILES
    local H = Constants.WORLD_HEIGHT_TILES
    local tilePx = Constants.TILE_SIZE
    local seed = (node and node.planetSeed) or 10001
    local biome = Biomes.LIST[1] -- Emerald Meadow
    local rng = Random.new(seed)

    local world = {
        node = node,
        biome = biome,
        W = W,
        H = H,
        TILE = tilePx,
        isStarter = true,
        tiles = WorldGrid.newByteGrid(W, H),
        bg = WorldGrid.newByteGrid(W, H),
        surfaceY = {},
        portals = {},
        chests = {},
        spawnMarkers = {},
        stars = {},
        lights = {},
        decor = {},
        floatingPlatforms = {},
        spriteBatch = nil,
        lightCanvas = nil,
    }

    for i = 1, 90 do
        world.stars[i] = { x = rng:next(), y = rng:next() * 0.62, s = rng:next() < 0.25 and 2 or 1, a = 0.4 + rng:next() * 0.6 }
    end

    -- 1. Hand-shaped wrapping regional height profile (7 distinct sectors)
    local profile = StarterPlanetGenerator.composeHeightProfile(W, {
        { x = 0,   y = 36 }, -- Wrap meadow
        { x = 24,  y = 36 }, -- Sector A: Landing Meadow
        { x = 44,  y = 36 },
        { x = 54,  y = 33 }, -- Sector B: Terraced Cliffs
        { x = 66,  y = 33 }, -- Watchtower plateau
        { x = 80,  y = 33 },
        { x = 90,  y = 37 }, -- Sector C: Cave Mouth approach
        { x = 108, y = 32 }, -- High ridge above Crystal Grotto
        { x = 128, y = 33 },
        { x = 140, y = 40 }, -- Sector D: Giant Canopy Valley
        { x = 172, y = 40 },
        { x = 186, y = 33 }, -- Sector E: Far Side Mesa
        { x = 204, y = 33 },
        { x = 216, y = 36 }, -- Kinetic Canyon / Cave Mouth B
        { x = 236, y = 35 }, -- Sector F: Ruined Viaduct
        { x = 264, y = 35 },
        { x = 284, y = 34 }, -- Sector G: Ancient Gate
        { x = 306, y = 35 },
    })
    StarterPlanetGenerator.paintStrata(world, profile, seed)

    -- 2. Sector A (x = 10..44): Sunlit Landing Meadow + surf_1 (2 Guards spawn here)
    flattenPad(world, 24, 5, 36, TILE_ID.METAL)
    placePortal(world, 24, 36, "surf_1", "Surface Landing", "Surface")

    -- 3. Sector B (x = 45..88): Terraced Climbable Cliffs + 2-Story Frontier Watchtower
    for tx = 48, 51 do
        WorldGrid.setTile(world, tx, 31, TILE_ID.ROCK)
        WorldGrid.setTile(world, tx, 32, TILE_ID.ROCK)
    end
    for tx = 54, 56 do
        WorldGrid.setTile(world, tx, 28, TILE_ID.ROCK)
        WorldGrid.setTile(world, tx, 29, TILE_ID.ROCK)
        WorldGrid.setTile(world, tx, 30, TILE_ID.ROCK)
        WorldGrid.setTile(world, tx, 31, TILE_ID.ROCK)
    end
    flattenPad(world, 70, 8, 33, TILE_ID.TURF)
    StarterPlanetGenerator.stampBlueprint(world, 64, 24, {
        "RR===RRR===RR",
        "P..C..g..L..P",
        "P..R.....R..P",
        "P===.....===P",
        "P...........P",
        "P..E.....E..P",
        "P...=====...P",
        "P...........P",
        "RRRRRRRRRRRRR",
    }, {
        R = { tile = TILE_ID.RUIN, bg = 3 },
        P = { tile = TILE_ID.PILLAR, bg = 3 },
        ["="] = { tile = TILE_ID.CATWALK, bg = 3 },
        ["."] = { tile = TILE_ID.EMPTY, bg = 3 },
        g = { tile = TILE_ID.GRAPPLE_BG, bg = 3 },
        C = { tile = TILE_ID.EMPTY, bg = 3, chest = { id = "st_tower", tier = 1, kind = "supply" } },
        E = { tile = TILE_ID.EMPTY, bg = 3, spawn = { kind = "humanoid", levelOverride = -2 } },
        L = { tile = TILE_ID.EMPTY, bg = 3, light = { r = 150, col = { 1.0, 0.85, 0.45 } } },
    })

    -- 4. Sector C (x = 89..132): Sloping Natural Cave Mouth -> Crystal Grotto + Brittle Secret Pocket
    StarterPlanetGenerator.carveNaturalTunnel(world, {
        { x = 95,  y = 35 },
        { x = 99,  y = 40 },
        { x = 105, y = 48 },
        { x = 110, y = 57 },
        { x = 114, y = 65 },
    }, 3, 1, seed + 11)
    -- Crystal Grotto main chamber (x = 104..128, y = 60..69)
    WorldGrid.carveRect(world, 104, 60, 25, 10, TILE_ID.EMPTY, 1)
    WorldGrid.placeHorizontalLine(world, 104, 128, 70, TILE_ID.ROCK)
    WorldGrid.placeHorizontalLine(world, 110, 120, 65, TILE_ID.CATWALK)
    WorldGrid.setTile(world, 108, 61, TILE_ID.GRAPPLE_BG)
    WorldGrid.setTile(world, 118, 61, TILE_ID.GRAPPLE_BG)
    WorldGrid.setTile(world, 106, 69, TILE_ID.CRYSTAL)
    WorldGrid.setTile(world, 124, 69, TILE_ID.CRYSTAL)
    world.lights[#world.lights + 1] = { x = 106.5 * tilePx, y = 68.5 * tilePx, r = 155, col = biome.crystal }
    world.lights[#world.lights + 1] = { x = 124.5 * tilePx, y = 68.5 * tilePx, r = 155, col = biome.crystal }
    WorldGrid.placeHorizontalLine(world, 110, 118, 70, TILE_ID.METAL)
    placePortal(world, 114, 70, "mid_1", "Cavern Relay A", "Mid Caverns")
    -- Secret pocket sealed by destructible BRITTLE_ROCK
    for ty = 65, 69 do
        WorldGrid.setTile(world, 129, ty, TILE_ID.BRITTLE_ROCK)
    end
    WorldGrid.carveRect(world, 130, 65, 5, 5, TILE_ID.EMPTY, 3)
    WorldGrid.placeHorizontalLine(world, 129, 134, 70, TILE_ID.RUIN)
    world.chests[#world.chests + 1] = {
        id = "st_brittle_secret",
        x = 132.5 * tilePx,
        y = 70 * tilePx,
        tier = 1,
        opened = false,
        kind = "vault",
    }
    world.lights[#world.lights + 1] = { x = 132.5 * tilePx, y = 67.5 * tilePx, r = 120, col = { 1.0, 0.78, 0.30 } }
    world.spawnMarkers[#world.spawnMarkers + 1] = { x = 122 * tilePx, y = 69 * tilePx, kind = "stalker", levelOverride = -2 }

    -- 5. Sector D (x = 133..178): Giant Canopy Grove + Floating Platforms + Thermal Updraft
    buildGiantTree(world, 139, 14, "st_tree_1")
    buildGiantTree(world, 152, 17, "st_tree_2")
    buildGiantTree(world, 167, 13, nil)
    -- Rising thermal updraft column & 3 spring-buoyant floating platforms
    for vy = 22, 39 do
        if WorldGrid.getTile(world, 145, vy) == TILE_ID.EMPTY then
            WorldGrid.setTile(world, 145, vy, TILE_ID.UPDRAFT)
            WorldGrid.setTile(world, 146, vy, TILE_ID.UPDRAFT)
        end
    end
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 148.5 * tilePx, y = 32 * tilePx, w = 112, mass = 220 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 160.5 * tilePx, y = 26 * tilePx, w = 112, mass = 200 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 171.5 * tilePx, y = 31 * tilePx, w = 112, mass = 220 })
    WorldGrid.setTile(world, 160, 22, TILE_ID.GRAPPLE_BG)
    world.spawnMarkers[#world.spawnMarkers + 1] = { x = 148 * tilePx, y = 39 * tilePx, kind = "stalker", levelOverride = -2 }
    world.spawnMarkers[#world.spawnMarkers + 1] = { x = 162 * tilePx, y = 39 * tilePx, kind = "stalker", levelOverride = -2 }

    -- 6. Sector E (x = 179..226): Far Side Relay + Kinetic Canyon + Second Sloping Cave Mouth
    flattenPad(world, 196, 5, 33, TILE_ID.METAL)
    placePortal(world, 196, 33, "surf_2", "Far Side Relay", "Surface")
    -- Kinetic Canyon strip (MAG_RAIL -> ICE -> BOUNCY_WALL)
    for tx = 204, 208 do WorldGrid.setTile(world, tx, world.surfaceY[tx], TILE_ID.MAG_RAIL) end
    for tx = 209, 213 do WorldGrid.setTile(world, tx, world.surfaceY[tx], TILE_ID.ICE) end
    for ty = world.surfaceY[214] - 3, world.surfaceY[214] - 1 do
        WorldGrid.setTile(world, 214, ty, TILE_ID.BOUNCY_WALL)
    end
    WorldGrid.setTile(world, 214, world.surfaceY[214] - 7, TILE_ID.GRAPPLE_BG)
    -- Sloping Cave Mouth B -> Cavern Relay B (mid_2 at x = 232, y = 70)
    StarterPlanetGenerator.carveNaturalTunnel(world, {
        { x = 217, y = 34 },
        { x = 222, y = 42 },
        { x = 226, y = 52 },
        { x = 230, y = 62 },
        { x = 232, y = 66 },
    }, 3, 1, seed + 29)
    WorldGrid.carveRect(world, 224, 62, 17, 8, TILE_ID.EMPTY, 1)
    WorldGrid.placeHorizontalLine(world, 224, 240, 70, TILE_ID.ROCK)
    WorldGrid.placeHorizontalLine(world, 228, 236, 70, TILE_ID.METAL)
    placePortal(world, 232, 70, "mid_2", "Cavern Relay B", "Mid Caverns")
    world.lights[#world.lights + 1] = { x = 232.5 * tilePx, y = 67.5 * tilePx, r = 165, col = biome.crystal }

    -- 7. Sector F (x = 227..272): Surface Ruined Viaduct + Subterranean Aqueduct connecting mid_1 <-> mid_2
    flattenPad(world, 247, 12, 35, TILE_ID.TURF)
    StarterPlanetGenerator.stampBlueprint(world, 236, 28, {
        "RR====RRRR====RRRR====RR",
        "P..E..g..C..L..g..F..P.P",
        "P..R..R..R..R..R..R..P.P",
        "P..R..R..R..R..R..R..P.P",
        "P..=..=..=..=..=..=..P.P",
        "P....................P.P",
        "RRRRRRRRRRRRRRRRRRRRRRRR",
    }, {
        R = { tile = TILE_ID.RUIN, bg = 3 },
        P = { tile = TILE_ID.PILLAR, bg = 3 },
        ["="] = { tile = TILE_ID.CATWALK, bg = 3 },
        ["."] = { tile = TILE_ID.EMPTY, bg = 3 },
        g = { tile = TILE_ID.GRAPPLE_BG, bg = 3 },
        C = { tile = TILE_ID.EMPTY, bg = 3, chest = { id = "st_viaduct", tier = 1, kind = "supply" } },
        E = { tile = TILE_ID.EMPTY, bg = 3, spawn = { kind = "humanoid", levelOverride = -2 } },
        F = { tile = TILE_ID.EMPTY, bg = 3, spawn = { kind = "drone", levelOverride = -2 } },
        L = { tile = TILE_ID.EMPTY, bg = 3, light = { r = 155, col = { 0.45, 0.92, 1.0 } } },
    })
    -- Subterranean Ruined Aqueduct linking mid_1 (114) <-> mid_2 (232) cleanly
    WorldGrid.carveRect(world, 135, 63, 89, 7, TILE_ID.EMPTY, 3)
    WorldGrid.placeHorizontalLine(world, 135, 224, 70, TILE_ID.RUIN)
    for tx = 140, 220, 12 do
        WorldGrid.setTile(world, tx, 64, TILE_ID.PILLAR)
        WorldGrid.setTile(world, tx, 69, TILE_ID.PILLAR)
        WorldGrid.setTile(world, tx + 6, 63, TILE_ID.GRAPPLE_BG)
        if tx % 24 == 16 then
            WorldGrid.setTile(world, tx + 4, 69, TILE_ID.CRYSTAL)
            world.lights[#world.lights + 1] = { x = (tx + 4.5) * tilePx, y = 68.5 * tilePx, r = 140, col = biome.crystal }
        end
    end
    world.spawnMarkers[#world.spawnMarkers + 1] = { x = 165 * tilePx, y = 69 * tilePx, kind = "humanoid", levelOverride = -2 }
    world.spawnMarkers[#world.spawnMarkers + 1] = { x = 198 * tilePx, y = 69 * tilePx, kind = "drone", levelOverride = -2 }
    -- Diagonal cavern ramp descending from aqueduct (240) toward Deep Vault (296)
    StarterPlanetGenerator.carveNaturalTunnel(world, {
        { x = 240, y = 66 },
        { x = 254, y = 78 },
        { x = 268, y = 92 },
        { x = 282, y = 104 },
        { x = 294, y = 113 },
    }, 3, 3, seed + 47)

    -- 8. Sector G (x = 273..319): Surface Ancient Gate ("gardengate") + Deep Vault & Guardian Sanctuary
    flattenPad(world, 296, 10, 34, TILE_ID.RUIN)
    StarterPlanetGenerator.stampBlueprint(world, 288, 26, {
        "RRRRRR====RRRRRR",
        "P..g..C..L..g..P",
        "P..R........R..P",
        "P...==....==...P",
        "P..............P",
        "P..............P",
        "P..............P",
        "RRRRRR====RRRRRR",
    }, {
        R = { tile = TILE_ID.RUIN, bg = 3 },
        P = { tile = TILE_ID.PILLAR, bg = 3 },
        ["="] = { tile = TILE_ID.CATWALK, bg = 3 },
        ["."] = { tile = TILE_ID.EMPTY, bg = 3 },
        g = { tile = TILE_ID.GRAPPLE_BG, bg = 3 },
        C = { tile = TILE_ID.EMPTY, bg = 3, chest = { id = "st_gate", tier = 1, kind = "supply" } },
        L = { tile = TILE_ID.EMPTY, bg = 3, light = { r = 180, col = { 0.45, 0.96, 0.78 } } },
    })
    -- Stepped vertical drop shaft directly under Ancient Gate to Deep Vault + Tar landing pad
    for ty = 34, 117 do
        WorldGrid.carveRect(world, 294, ty, 5, 1, TILE_ID.EMPTY, 3)
        if ty % 3 == 0 then
            WorldGrid.placeHorizontalLine(world, 295, 297, ty, TILE_ID.CATWALK)
        end
    end
    WorldGrid.setTile(world, 296, 117, TILE_ID.TAR)

    -- Deep Vault corridor linking x = 130..304 at y = 110..118
    WorldGrid.carveRect(world, 130, 110, 174, 8, TILE_ID.EMPTY, 3)
    WorldGrid.placeHorizontalLine(world, 130, 304, 109, TILE_ID.RUIN)
    WorldGrid.placeHorizontalLine(world, 130, 304, 118, TILE_ID.RUIN)
    for tx = 166, 290, 14 do
        WorldGrid.setTile(world, tx, 110, TILE_ID.PILLAR)
        WorldGrid.setTile(world, tx, 117, TILE_ID.PILLAR)
        if tx % 28 == 12 then
            WorldGrid.setTile(world, tx + 6, 117, TILE_ID.CRYSTAL)
            world.lights[#world.lights + 1] = { x = (tx + 6.5) * tilePx, y = 116.5 * tilePx, r = 160, col = biome.crystal }
        end
    end
    WorldGrid.placeHorizontalLine(world, 292, 300, 118, TILE_ID.METAL)
    placePortal(world, 296, 118, "deep_1", "Vault Gate Alpha", "Deep Vault")
    WorldGrid.placeHorizontalLine(world, 152, 160, 118, TILE_ID.METAL)
    placePortal(world, 156, 118, "deep_2", "Vault Gate Omega", "Deep Vault")

    -- Sunken Guardian Sanctuary (x = 126..152, y = 104..118) — Lv.1 Starter Vault Guardian (4 + CREATURE_LEVEL_OFFSET)
    WorldGrid.carveRect(world, 126, 104, 26, 14, TILE_ID.EMPTY, 3)
    WorldGrid.placeHorizontalLine(world, 125, 152, 118, TILE_ID.METAL)
    WorldGrid.placeHorizontalLine(world, 125, 152, 103, TILE_ID.RUIN)
    WorldGrid.placeHorizontalLine(world, 129, 134, 115, TILE_ID.CATWALK)
    WorldGrid.placeHorizontalLine(world, 143, 148, 115, TILE_ID.CATWALK)
    WorldGrid.placeHorizontalLine(world, 136, 141, 112, TILE_ID.CATWALK)
    WorldGrid.setTile(world, 132, 106, TILE_ID.GRAPPLE_BG)
    WorldGrid.setTile(world, 145, 106, TILE_ID.GRAPPLE_BG)
    world.lights[#world.lights + 1] = { x = 139 * tilePx, y = 112 * tilePx, r = 270, col = { 1.0, 0.76, 0.28 } }
    world.bossSpawn = {
        x = 139 * tilePx,
        y = 118 * tilePx - 10,
        isOmega = false,
        levelOverride = 1,
    }
    world.chests[#world.chests + 1] = {
        id = "boss_vault",
        x = 128.5 * tilePx,
        y = 118 * tilePx,
        tier = 2,
        opened = false,
        kind = "boss",
    }

    -- 9. Clumped surface flora with clearings around landmarks & portals
    StarterPlanetGenerator.scatterClumpedFlora(world, biome, rng, {
        { x = 24,  r = 9 },
        { x = 70,  r = 10 },
        { x = 96,  r = 6 },
        { x = 139, r = 5 },
        { x = 152, r = 5 },
        { x = 167, r = 5 },
        { x = 196, r = 9 },
        { x = 216, r = 6 },
        { x = 247, r = 14 },
        { x = 296, r = 11 },
    })

    world.navGraph = NavGraph.build(world)
    WorldGrid.attachGraphicsCaches(world, assets)
    return world
end

return StarterPlanetGenerator
