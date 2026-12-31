-- =============================================================================
-- TUTORIAL PLAYGROUND GENERATOR (src/world/test_arena_generator.lua)
-- Hand-crafted tutorial & physics playground (enabled via BuildFlags.ENABLE_TEST_ARENA)
-- with 9 clearly labeled zones covering movement, climbable walls & 3-button grapple,
-- bounces, special surfaces, anchors/tree, gravity wells, updraft/platforms, combat, and range.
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
local ARENA_RIGHT_X = 252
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
        node = { key = "test_arena", x = 0, y = 0, name = "Tutorial Playground", kind = "planet", threat = 1, planetSeed = 9999 },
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
    -- ZONE 2 (x = 41..68): CLIMBABLE WALLS & 3-BUTTON GRAPPLE COURSE
    -- =========================================================================
    fillBox(world, 41, ARENA_GROUND_Y, 55, ARENA_GROUND_Y, Tiles.ID.TURF)
    fillBox(world, 56, ARENA_GROUND_Y, 68, ARENA_GROUND_Y, Tiles.ID.ROCK)
    -- Wall A (x = 45): 4-tile (128px) starter climbable ROCK wall (> jump height)
    fillBox(world, 45, ARENA_GROUND_Y - 4, 45, ARENA_GROUND_Y - 1, Tiles.ID.ROCK)
    -- Wall B (x = 52..53): 6-tile (192px) tall ROCK tower with 2-tile landing roof
    fillBox(world, 52, ARENA_GROUND_Y - 6, 53, ARENA_GROUND_Y - 1, Tiles.ID.ROCK)
    -- Wall C (x = 61..62): 8-tile (256px) RUIN cliff + overhead ROCK ceiling arch + far-side catwalk
    fillBox(world, 61, ARENA_GROUND_Y - 8, 62, ARENA_GROUND_Y - 1, Tiles.ID.RUIN)
    fillBox(world, 57, ARENA_GROUND_Y - 12, 66, ARENA_GROUND_Y - 12, Tiles.ID.ROCK)
    fillBox(world, 64, ARENA_GROUND_Y - 5, 66, ARENA_GROUND_Y - 5, Tiles.ID.CATWALK)

    -- =========================================================================
    -- ZONE 3 (x = 69..86): BOUNCY WALLS, ACTIVE-BOUNCE PIT & RICOCHET CHAMBER
    -- =========================================================================
    fillBox(world, 69, ARENA_GROUND_Y, 86, ARENA_GROUND_Y, Tiles.ID.BOUNCY_WALL)
    -- Side bumper walls & ceiling reflector for 1.0x bounce + 3-bounce bullet ricochet
    fillBox(world, 71, ARENA_GROUND_Y - 9, 71, ARENA_GROUND_Y - 3, Tiles.ID.BOUNCY_WALL)
    fillBox(world, 84, ARENA_GROUND_Y - 9, 84, ARENA_GROUND_Y - 3, Tiles.ID.BOUNCY_WALL)
    fillBox(world, 74, ARENA_GROUND_Y - 10, 81, ARENA_GROUND_Y - 10, Tiles.ID.BOUNCY_WALL)
    -- 3-tile half-wall sheltering a bank-shot target dummy
    fillBox(world, 79, ARENA_GROUND_Y - 3, 79, ARENA_GROUND_Y - 1, Tiles.ID.RUIN)
    -- High drop platform to test fall-into-bouncy vs hold-Jump super-bounce
    fillBox(world, 75, ARENA_GROUND_Y - 5, 80, ARENA_GROUND_Y - 5, Tiles.ID.CATWALK)

    -- =========================================================================
    -- ZONE 4 (x = 87..112): MAG-RAIL -> ICE RUNWAY -> BRITTLE ROCK -> TAR PAD
    -- =========================================================================
    fillBox(world, 87, ARENA_GROUND_Y, 95, ARENA_GROUND_Y, Tiles.ID.MAG_RAIL)
    fillBox(world, 96, ARENA_GROUND_Y, 104, ARENA_GROUND_Y, Tiles.ID.ICE)
    -- Brittle Rock smash barrier (shatters at high speed or heavy shot, auto-restores)
    fillBox(world, 105, ARENA_GROUND_Y - 4, 105, ARENA_GROUND_Y - 1, Tiles.ID.BRITTLE_ROCK)
    world.brittleTiles = {
        { tx = 105, ty = ARENA_GROUND_Y - 4 },
        { tx = 105, ty = ARENA_GROUND_Y - 3 },
        { tx = 105, ty = ARENA_GROUND_Y - 2 },
        { tx = 105, ty = ARENA_GROUND_Y - 1 },
    }
    fillBox(world, 105, ARENA_GROUND_Y, 112, ARENA_GROUND_Y, Tiles.ID.ROCK)
    -- Viscous Tar arrestor pad right behind Brittle Rock
    fillBox(world, 107, ARENA_GROUND_Y - 1, 111, ARENA_GROUND_Y - 1, Tiles.ID.TAR)

    -- =========================================================================
    -- ZONE 5 (x = 113..134): GRAPPLE ANCHORS & GIANT TREE CANOPY
    -- =========================================================================
    fillBox(world, 113, ARENA_GROUND_Y, 134, ARENA_GROUND_Y, Tiles.ID.TURF)
    -- Overhead Grapple Anchor line (shoot past, release to open claw, hold W to reel-latch)
    for gx = 115, 125, 3 do
        WorldGrid.setTile(world, gx, ARENA_GROUND_Y - 8, Tiles.ID.GRAPPLE_BG)
    end
    fillBox(world, 116, ARENA_GROUND_Y - 5, 119, ARENA_GROUND_Y - 5, Tiles.ID.CATWALK)
    fillBox(world, 122, ARENA_GROUND_Y - 11, 126, ARENA_GROUND_Y - 11, Tiles.ID.CATWALK)
    -- Giant Tree (x = 129..130, 16 tiles tall with tiered catwalk branches)
    fillBox(world, 129, ARENA_GROUND_Y - 16, 130, ARENA_GROUND_Y - 1, Tiles.ID.TREE_TRUNK)
    fillBox(world, 126, ARENA_GROUND_Y - 5,  133, ARENA_GROUND_Y - 5,  Tiles.ID.CATWALK)
    fillBox(world, 125, ARENA_GROUND_Y - 10, 134, ARENA_GROUND_Y - 10, Tiles.ID.CATWALK)
    fillBox(world, 127, ARENA_GROUND_Y - 15, 132, ARENA_GROUND_Y - 15, Tiles.ID.CATWALK)

    -- =========================================================================
    -- ZONE 6 (x = 135..154): GRAVITY WELLS & REPULSOR WALLS
    -- =========================================================================
    fillBox(world, 135, ARENA_GROUND_Y, 154, ARENA_GROUND_Y, Tiles.ID.ROCK)
    -- Open-space Gravity Pull & Push BG fields (bullet curvature + body slingshot)
    WorldGrid.setTile(world, 139, ARENA_GROUND_Y - 6, Tiles.ID.GRAV_PULL_BG)
    WorldGrid.setTile(world, 144, ARENA_GROUND_Y - 6, Tiles.ID.GRAV_PUSH_BG)
    -- Solid Attractor & Repulsor Wall pillars
    fillBox(world, 148, ARENA_GROUND_Y - 8, 148, ARENA_GROUND_Y - 5, Tiles.ID.GRAV_PULL_WALL)
    fillBox(world, 152, ARENA_GROUND_Y - 8, 152, ARENA_GROUND_Y - 5, Tiles.ID.GRAV_PUSH_WALL)

    -- =========================================================================
    -- ZONE 7 (x = 155..175): SKY TOWER — THERMAL UPDRAFT & FLOATING PLATFORMS
    -- =========================================================================
    fillBox(world, 155, ARENA_GROUND_Y, 175, ARENA_GROUND_Y, Tiles.ID.TURF)
    -- Tall Thermal Updraft chimney (supercharges Aero Glider Wing)
    fillBox(world, 158, ARENA_GROUND_Y - 22, 160, ARENA_GROUND_Y - 1, Tiles.ID.UPDRAFT)
    -- Staggered real-physics spring-buoyant Floating Platforms up to Sky Deck
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 165.5 * tilePx, y = (ARENA_GROUND_Y - 5) * tilePx,  w = 112, mass = 180 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 170.5 * tilePx, y = (ARENA_GROUND_Y - 10) * tilePx, w = 112, mass = 160 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 165.5 * tilePx, y = (ARENA_GROUND_Y - 15) * tilePx, w = 112, mass = 140 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 170.5 * tilePx, y = (ARENA_GROUND_Y - 20) * tilePx, w = 128, mass = 220 })
    -- High Sky Deck with Grapple Anchor
    fillBox(world, 156, ARENA_GROUND_Y - 23, 173, ARENA_GROUND_Y - 23, Tiles.ID.CATWALK)
    WorldGrid.setTile(world, 164, ARENA_GROUND_Y - 27, Tiles.ID.GRAPPLE_BG)

    -- =========================================================================
    -- ZONE 8 (x = 176..204): RESPAWNABLE COMBAT & STOMP TRAINING YARD
    -- =========================================================================
    fillBox(world, 176, ARENA_GROUND_Y, 204, ARENA_GROUND_Y, Tiles.ID.METAL)
    -- Jumpable 1-tile divider curb + flanking step catwalks so armored Zone 8 enemies climb out & fight back
    fillBox(world, 176, ARENA_GROUND_Y - 1, 176, ARENA_GROUND_Y - 1, Tiles.ID.RUIN)
    fillBox(world, 173, ARENA_GROUND_Y - 2, 175, ARENA_GROUND_Y - 2, Tiles.ID.CATWALK)
    fillBox(world, 177, ARENA_GROUND_Y - 2, 179, ARENA_GROUND_Y - 2, Tiles.ID.CATWALK)
    fillBox(world, 180, ARENA_GROUND_Y - 3, 188, ARENA_GROUND_Y - 3, Tiles.ID.CATWALK)
    fillBox(world, 188, ARENA_GROUND_Y - 2, 190, ARENA_GROUND_Y - 2, Tiles.ID.CATWALK)
    fillBox(world, 192, ARENA_GROUND_Y - 4, 201, ARENA_GROUND_Y - 4, Tiles.ID.CATWALK)

    -- =========================================================================
    -- ZONE 9 (x = 205..252): BALLISTICS & LIVE DPS SHOOTING RANGE
    -- =========================================================================
    fillBox(world, 205, ARENA_GROUND_Y, 252, ARENA_GROUND_Y, Tiles.ID.METAL)
    fillBox(world, 205, ARENA_GROUND_Y - 1, 205, ARENA_GROUND_Y - 1, Tiles.ID.RUIN)
    -- Overhead bouncy ceiling strip for ricochet bank-shot tests
    fillBox(world, 213, ARENA_GROUND_Y - 9, 223, ARENA_GROUND_Y - 9, Tiles.ID.BOUNCY_WALL)
    -- Elevated 2-tile sniper pedestal (x = 226..228)
    fillBox(world, 226, ARENA_GROUND_Y - 2, 228, ARENA_GROUND_Y - 1, Tiles.ID.RUIN)
    -- Moving target rail catwalk
    fillBox(world, 228, ARENA_GROUND_Y - 5, 239, ARENA_GROUND_Y - 5, Tiles.ID.CATWALK)

    world.spawnMarkers = {
        { x = 182 * tilePx, y = ARENA_GROUND_Y * tilePx,       kind = "stalker",      levelOverride = 2 },
        { x = 185 * tilePx, y = (ARENA_GROUND_Y - 4) * tilePx, kind = "bomber_probe", levelOverride = 2 },
        { x = 188 * tilePx, y = ARENA_GROUND_Y * tilePx,       kind = "humanoid",       levelOverride = 2 },
        { x = 194 * tilePx, y = (ARENA_GROUND_Y - 5) * tilePx, kind = "drone",        levelOverride = 2 },
        { x = 199 * tilePx, y = ARENA_GROUND_Y * tilePx,       kind = "humanoid",       levelOverride = 2 },
    }
    world.targetDummies = {
        -- Starter target right next to spawn hub
        { x = 39   * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "STARTER TARGET", hp = 250, level = 3, seed = 9940 },
        -- Ricochet bank-shot target tucked behind Zone 3 half-wall
        { x = 82.5 * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "BANK SHOT",      hp = 250, level = 3, seed = 9941 },
        -- Gravity-well curve target behind Zone 6 anomalies
        { x = 153  * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "GRAV TARGET",    hp = 250, level = 3, seed = 9942 },
        -- Zone 9 Shooting Range (from firing line ~x = 208.5..209)
        { x = 212  * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "TARGET 100px",   hp = 300, level = 3, seed = 9950 },
        { x = 217  * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "TARGET 250px",   hp = 300, level = 3, seed = 9951 },
        { x = 221  * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "ARMORED [Lv.6]", hp = 500, level = 3, armorLevel = 6, seed = 9952 },
        { x = 227  * tilePx, y = (ARENA_GROUND_Y - 2) * tilePx, mode = "post",   label = "SNIPER 570px",   hp = 300, level = 3, seed = 9953 },
        { x = 233  * tilePx, y = (ARENA_GROUND_Y - 5) * tilePx, mode = "patrol", label = "MOVING RAIL",    hp = 300, level = 3, minX = 229 * tilePx, maxX = 238 * tilePx, patrolSpeed = 135, seed = 9954 },
        { x = 244  * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "CLUSTER A",      hp = 200, level = 3, seed = 9955 },
        { x = 246  * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "CLUSTER B",      hp = 200, level = 3, seed = 9956 },
        { x = 248  * tilePx, y = ARENA_GROUND_Y * tilePx,       mode = "post",   label = "CLUSTER C",      hp = 200, level = 3, seed = 9957 },
    }
    world.weaponRacks = {
        { id = "rack_spawn",  x = 28.5  * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Weapon Rack" },
        { id = "rack_combat", x = 177.5 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Weapon Rack" },
        { id = "rack_range",  x = 208.5 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Weapon Rack" },
    }
    world.arenaConsoles = {
        { id = "console_respawn",       kind = "respawn_all", x = 179.5 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Respawn Enemies & Targets" },
        { id = "console_guard",         kind = "spawn_guard", x = 181.5 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Summon Friendly Guard" },
        { id = "console_respawn_range", kind = "respawn_all", x = 210.0 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Respawn Enemies & Targets" },
    }

    -- Spawn & Playground Utility Portals (Quick-Warp, Reset/Heal + Return to Main Menu)
    world.spawn = { x = 24 * tilePx, y = ARENA_GROUND_Y * tilePx }
    world.portals = {
        { id = "arena_to_range", x = 20.5  * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Shooting Range & Combat", isArenaWarp = true, warpTo = { x = 206.5 * tilePx, y = ARENA_GROUND_Y * tilePx } },
        { id = "arena_reset",    x = 22    * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Reset Playground & Heal", isArenaReset = true },
        { id = "arena_exit",     x = 26    * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Main Menu",               isArenaExit = true },
        { id = "arena_to_spawn", x = 206.5 * tilePx, y = ARENA_GROUND_Y * tilePx, label = "Spawn Hub",               isArenaWarp = true, warpTo = { x = 24 * tilePx, y = ARENA_GROUND_Y * tilePx } },
    }

    -- Clear overhead Tutorial Plaques (rendered by WorldObjectsRenderer)
    world.signs = {
        { x = 24.0  * tilePx, y = (ARENA_GROUND_Y - 6.0) * tilePx,  text = "TUTORIAL PLAYGROUND",                             subtext = "[1/2] Weapons  [E] Weapon Rack (8)  [TAB] Jetpack/Glider", col = { 0.40, 0.96, 0.85 } },
        { x = 33.5  * tilePx, y = (ARENA_GROUND_Y - 6.8) * tilePx,  text = "1. SURFACES (METAL / TURF / DIRT / RUIN)",        subtext = "[A/D] Move  [SPACE] Jump  [S] Crouch  [S+SPACE] Drop Catwalk", col = { 0.85, 0.92, 1.00 } },
        { x = 53.5  * tilePx, y = (ARENA_GROUND_Y - 14.2) * tilePx, text = "2. CLIMBABLE WALLS (4 / 6 / 8 TILES + CEILING)",  subtext = "Hold MMB/[F] Bounce  |  Release Bite  |  W/S Reel  |  SPACE Vault", col = { 1.00, 0.88, 0.36 } },
        { x = 77.5  * tilePx, y = (ARENA_GROUND_Y - 12.2) * tilePx, text = "3. BOUNCY WALL (e=1.0) & RICOCHET",               subtext = "Hold [SPACE] Active Super-Bounce  |  Bank-Shot Target Behind Wall", col = { 0.25, 0.98, 0.74 } },
        { x = 99.0  * tilePx, y = (ARENA_GROUND_Y - 6.8) * tilePx,  text = "4. MAG-RAIL -> ICE -> BRITTLE ROCK -> TAR",       subtext = "Smash or Shoot Brittle Rock (Auto-Restores)  |  Tar Brakes", col = { 0.36, 0.88, 1.00 } },
        { x = 123.5 * tilePx, y = (ARENA_GROUND_Y - 13.8) * tilePx, text = "5. GRAPPLE ANCHORS & GIANT TREE CANOPY",          subtext = "Shoot Past Anchor -> Release MMB/[F] -> Hold [W] to Snag", col = { 1.00, 0.84, 0.34 } },
        { x = 145.0 * tilePx, y = (ARENA_GROUND_Y - 10.8) * tilePx, text = "6. GRAVITY WELLS & REPULSOR WALLS",               subtext = "Fields Curve Bullets & Slingshot Creatures",               col = { 0.74, 0.54, 1.00 } },
        { x = 164.5 * tilePx, y = (ARENA_GROUND_Y - 12.8) * tilePx, text = "7. UPDRAFT + GLIDER + FLOATING PLATFORMS",        subtext = "Swap Glider in [TAB] to Ride Thermal Updraft",             col = { 0.64, 0.96, 1.00 } },
        { x = 190.0 * tilePx, y = (ARENA_GROUND_Y - 8.8) * tilePx,  text = "8. RESPAWNABLE COMBAT YARD (5 ENEMIES)",          subtext = "Auto-Respawn (4s)  |  [E] Respawn Console / Summon Guard  |  Lv.2", col = { 1.00, 0.56, 0.42 } },
        { x = 228.0 * tilePx, y = (ARENA_GROUND_Y - 11.4) * tilePx, text = "9. BALLISTICS & LIVE DPS SHOOTING RANGE",         subtext = "100px / 250px / Armored Lv.6 / 570px / Moving Rail / AoE Cluster", col = { 1.00, 0.86, 0.34 } },
    }

    world.navGraph = NavGraph.build(world)
    WorldGrid.attachGraphicsCaches(world, assets)
    return world
end

return TestArenaGenerator
