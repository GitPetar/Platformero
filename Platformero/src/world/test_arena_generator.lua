-- =============================================================================
-- PHYSICS & TILE TEST ARENA GENERATOR (src/world/test_arena_generator.lua)
-- Hand-crafted sandbox world (enabled via BuildFlags.ENABLE_TEST_ARENA) with
-- 7 clearly labeled zones so every tile, grapple mode, bounce, gravity field,
-- floating platform, glider/jetpack, and combat mechanic can be tested easily.
-- =============================================================================

local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local Biomes = require("src.config.biomes")
local WorldGrid = require("src.world.world_grid")
local FloatingPlatforms = require("src.world.floating_platforms")
local NavGraph = require("src.world.nav_graph")

local TestArenaGenerator = {}

local ARENA_GROUND_Y = 48
local ARENA_LEFT_X = 20
local ARENA_RIGHT_X = 165
local ARENA_CEIL_Y = 12

local function fillBox(world, x0, y0, x1, y1, tileId)
    for ty = y0, y1 do
        for tx = x0, x1 do
            WorldGrid.setTile(world, tx, ty, tileId)
        end
    end
end

function TestArenaGenerator.generate(assets)
    local W = Constants.WORLD_WIDTH_TILES
    local H = Constants.WORLD_HEIGHT_TILES
    local tilePx = Constants.TILE_SIZE
    local biome = Biomes.LIST[1] -- Emerald Meadow palette (bright, readable)

    local world = {
        W = W,
        H = H,
        TILE = tilePx,
        isHub = false,
        isTestArena = true,
        node = { key = "test_arena", x = 0, y = 0, name = "Physics Test Arena", kind = "planet", threat = 1, planetSeed = 9999 },
        biome = biome,
        tiles = WorldGrid.newByteGrid(W, H),
        bg = WorldGrid.newByteGrid(W, H),
        portals = {},
        chests = {},
        spawnMarkers = {},
        floatingPlatforms = {},
        signs = {},
        lights = {},
        decor = {},
        doors = {},
        terminals = {},
        surfaceY = {},
        skyStars = {},
    }

    -- Outer containment walls & solid bedrock floor across the arena
    fillBox(world, ARENA_LEFT_X - 2, ARENA_CEIL_Y, ARENA_LEFT_X - 1, ARENA_GROUND_Y + 6, Tiles.ID.METAL)
    fillBox(world, ARENA_RIGHT_X + 1, ARENA_CEIL_Y, ARENA_RIGHT_X + 2, ARENA_GROUND_Y + 6, Tiles.ID.METAL)
    fillBox(world, ARENA_LEFT_X - 2, ARENA_GROUND_Y + 1, ARENA_RIGHT_X + 2, ARENA_GROUND_Y + 6, Tiles.ID.ROCK)
    for tx = 0, W - 1 do
        world.surfaceY[tx] = ARENA_GROUND_Y
    end

    -- =========================================================================
    -- ZONE 1 (x = 22..40): SPAWN, RESET PORTAL & CORE SURFACES
    -- =========================================================================
    fillBox(world, 20, ARENA_GROUND_Y, 27, ARENA_GROUND_Y, Tiles.ID.METAL)
    fillBox(world, 28, ARENA_GROUND_Y, 32, ARENA_GROUND_Y, Tiles.ID.TURF)
    fillBox(world, 33, ARENA_GROUND_Y, 36, ARENA_GROUND_Y, Tiles.ID.DIRT)
    fillBox(world, 37, ARENA_GROUND_Y, 40, ARENA_GROUND_Y, Tiles.ID.RUIN)
    -- Jump-through Catwalk ledge above spawn
    fillBox(world, 29, ARENA_GROUND_Y - 4, 37, ARENA_GROUND_Y - 4, Tiles.ID.CATWALK)

    -- =========================================================================
    -- ZONE 2 (x = 41..58): BOUNCY WALLS, ACTIVE-BOUNCE PIT & RICOCHET CHAMBER
    -- =========================================================================
    fillBox(world, 41, ARENA_GROUND_Y, 58, ARENA_GROUND_Y, Tiles.ID.BOUNCY_WALL)
    -- Side bumper walls & ceiling reflector for 1.0x bounce + 3-bounce bullet ricochet
    fillBox(world, 43, ARENA_GROUND_Y - 9, 43, ARENA_GROUND_Y - 3, Tiles.ID.BOUNCY_WALL)
    fillBox(world, 56, ARENA_GROUND_Y - 9, 56, ARENA_GROUND_Y - 3, Tiles.ID.BOUNCY_WALL)
    fillBox(world, 46, ARENA_GROUND_Y - 10, 53, ARENA_GROUND_Y - 10, Tiles.ID.BOUNCY_WALL)
    -- High drop platform to test fall-into-bouncy vs hold-Jump super-bounce
    fillBox(world, 47, ARENA_GROUND_Y - 5, 52, ARENA_GROUND_Y - 5, Tiles.ID.CATWALK)

    -- =========================================================================
    -- ZONE 3 (x = 59..84): MAG-RAIL -> ICE RUNWAY -> BRITTLE ROCK -> TAR PAD
    -- =========================================================================
    fillBox(world, 59, ARENA_GROUND_Y, 67, ARENA_GROUND_Y, Tiles.ID.MAG_RAIL)
    fillBox(world, 68, ARENA_GROUND_Y, 76, ARENA_GROUND_Y, Tiles.ID.ICE)
    -- Brittle Rock smash barrier (shatters at high speed or heavy shot)
    fillBox(world, 77, ARENA_GROUND_Y - 4, 77, ARENA_GROUND_Y - 1, Tiles.ID.BRITTLE_ROCK)
    fillBox(world, 77, ARENA_GROUND_Y, 84, ARENA_GROUND_Y, Tiles.ID.ROCK)
    -- Viscous Tar arrestor pad right behind Brittle Rock
    fillBox(world, 79, ARENA_GROUND_Y - 1, 83, ARENA_GROUND_Y - 1, Tiles.ID.TAR)

    -- =========================================================================
    -- ZONE 4 (x = 85..106): GRAPPLE ANCHORS & GIANT TREE CANOPY
    -- =========================================================================
    fillBox(world, 85, ARENA_GROUND_Y, 106, ARENA_GROUND_Y, Tiles.ID.TURF)
    -- Overhead Grapple Anchor line (shoot past, release to retract-latch)
    for gx = 87, 97, 3 do
        WorldGrid.setTile(world, gx, ARENA_GROUND_Y - 8, Tiles.ID.GRAPPLE_BG)
    end
    fillBox(world, 88, ARENA_GROUND_Y - 5, 91, ARENA_GROUND_Y - 5, Tiles.ID.CATWALK)
    fillBox(world, 94, ARENA_GROUND_Y - 11, 98, ARENA_GROUND_Y - 11, Tiles.ID.CATWALK)
    -- Giant Tree (x = 101..102, 16 tiles tall with tiered catwalk branches)
    fillBox(world, 101, ARENA_GROUND_Y - 16, 102, ARENA_GROUND_Y - 1, Tiles.ID.TREE_TRUNK)
    fillBox(world, 98,  ARENA_GROUND_Y - 5,  105, ARENA_GROUND_Y - 5,  Tiles.ID.CATWALK)
    fillBox(world, 97,  ARENA_GROUND_Y - 10, 106, ARENA_GROUND_Y - 10, Tiles.ID.CATWALK)
    fillBox(world, 99,  ARENA_GROUND_Y - 15, 104, ARENA_GROUND_Y - 15, Tiles.ID.CATWALK)

    -- =========================================================================
    -- ZONE 5 (x = 107..126): GRAVITY WELLS & REPULSOR WALLS
    -- =========================================================================
    fillBox(world, 107, ARENA_GROUND_Y, 126, ARENA_GROUND_Y, Tiles.ID.ROCK)
    -- Open-space Gravity Pull & Push BG fields (bullet curvature + body slingshot)
    WorldGrid.setTile(world, 111, ARENA_GROUND_Y - 6, Tiles.ID.GRAV_PULL_BG)
    WorldGrid.setTile(world, 116, ARENA_GROUND_Y - 6, Tiles.ID.GRAV_PUSH_BG)
    -- Solid Attractor & Repulsor Wall pillars
    fillBox(world, 120, ARENA_GROUND_Y - 8, 120, ARENA_GROUND_Y - 5, Tiles.ID.GRAV_PULL_WALL)
    fillBox(world, 124, ARENA_GROUND_Y - 8, 124, ARENA_GROUND_Y - 5, Tiles.ID.GRAV_PUSH_WALL)

    -- =========================================================================
    -- ZONE 6 (x = 127..147): SKY TOWER — THERMAL UPDRAFT & FLOATING PLATFORMS
    -- =========================================================================
    fillBox(world, 127, ARENA_GROUND_Y, 147, ARENA_GROUND_Y, Tiles.ID.TURF)
    -- Tall Thermal Updraft chimney (supercharges Aero Glider Wing)
    fillBox(world, 130, ARENA_GROUND_Y - 22, 132, ARENA_GROUND_Y - 1, Tiles.ID.UPDRAFT)
    -- Staggered real-physics spring-buoyant Floating Platforms up to Sky Deck
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 137.5 * tilePx, y = (ARENA_GROUND_Y - 5) * tilePx,  w = 112, mass = 180 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 142.5 * tilePx, y = (ARENA_GROUND_Y - 10) * tilePx, w = 112, mass = 160 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 137.5 * tilePx, y = (ARENA_GROUND_Y - 15) * tilePx, w = 112, mass = 140 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 142.5 * tilePx, y = (ARENA_GROUND_Y - 20) * tilePx, w = 128, mass = 220 })
    -- High Sky Deck with Grapple Anchor
    fillBox(world, 128, ARENA_GROUND_Y - 23, 145, ARENA_GROUND_Y - 23, Tiles.ID.CATWALK)
    WorldGrid.setTile(world, 136, ARENA_GROUND_Y - 27, Tiles.ID.GRAPPLE_BG)

    -- =========================================================================
    -- ZONE 7 (x = 148..164): SAFE COMBAT & STOMP TRAINING YARD
    -- =========================================================================
    fillBox(world, 148, ARENA_GROUND_Y, 164, ARENA_GROUND_Y, Tiles.ID.METAL)
    -- Jumpable 1-tile divider curb + flanking step catwalks so armored Zone 7 enemies climb out & fight back
    fillBox(world, 148, ARENA_GROUND_Y - 1, 148, ARENA_GROUND_Y - 1, Tiles.ID.RUIN)
    fillBox(world, 145, ARENA_GROUND_Y - 2, 147, ARENA_GROUND_Y - 2, Tiles.ID.CATWALK)
    fillBox(world, 149, ARENA_GROUND_Y - 2, 151, ARENA_GROUND_Y - 2, Tiles.ID.CATWALK)
    fillBox(world, 152, ARENA_GROUND_Y - 3, 160, ARENA_GROUND_Y - 3, Tiles.ID.CATWALK)
    fillBox(world, 160, ARENA_GROUND_Y - 2, 162, ARENA_GROUND_Y - 2, Tiles.ID.CATWALK)
    world.spawnMarkers = {
        { x = 154 * tilePx, y = ARENA_GROUND_Y * tilePx, kind = "stalker" },
        { x = 160 * tilePx, y = ARENA_GROUND_Y * tilePx, kind = "raider" },
    }

    -- Spawn & Arena Utility Portals (Reset/Heal + Return to Main Menu)
    world.spawn = { x = 24 * tilePx, y = ARENA_GROUND_Y * tilePx }
    world.portals = {
        { id = "arena_reset", x = 22 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Reset Arena & Heal", isArenaReset = true },
        { id = "arena_exit",  x = 26 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Main Menu",          isArenaExit = true },
    }

    -- Clear overhead Zone Signs (rendered by WorldObjectsRenderer)
    world.signs = {
        { x = 24.0 * tilePx,  y = (ARENA_GROUND_Y - 6.0) * tilePx,  text = "TEST ARENA  |  [TAB] SWAP JETPACK/GLIDER",   col = { 0.40, 0.96, 0.85 } },
        { x = 33.0 * tilePx,  y = (ARENA_GROUND_Y - 6.5) * tilePx,  text = "1. SURFACES (METAL / TURF / DIRT / RUIN)",   col = { 0.85, 0.92, 1.00 } },
        { x = 49.5 * tilePx,  y = (ARENA_GROUND_Y - 12.0) * tilePx, text = "2. BOUNCY WALL (e=1.0) + HOLD JUMP + RICOCHET", col = { 0.25, 0.98, 0.74 } },
        { x = 71.0 * tilePx,  y = (ARENA_GROUND_Y - 6.5) * tilePx,  text = "3. MAG-RAIL -> ICE -> BRITTLE ROCK -> TAR",  col = { 0.36, 0.88, 1.00 } },
        { x = 95.5 * tilePx,  y = (ARENA_GROUND_Y - 13.5) * tilePx, text = "4. GRAPPLE ANCHORS (RELEASE TO RETRACT) & TREE", col = { 1.00, 0.84, 0.34 } },
        { x = 117.0 * tilePx, y = (ARENA_GROUND_Y - 10.5) * tilePx, text = "5. GRAVITY WELLS & REPULSOR WALLS",          col = { 0.74, 0.54, 1.00 } },
        { x = 136.5 * tilePx, y = (ARENA_GROUND_Y - 12.5) * tilePx, text = "6. UPDRAFT + GLIDER + FLOATING PLATFORMS",   col = { 0.64, 0.96, 1.00 } },
        { x = 156.0 * tilePx, y = (ARENA_GROUND_Y - 8.5) * tilePx,  text = "7. STOMP & TETHER TRAINING YARD",            col = { 1.00, 0.56, 0.42 } },
    }

    world.navGraph = NavGraph.build(world)
    WorldGrid.attachGraphicsCaches(world, assets)
    return world
end

return TestArenaGenerator
