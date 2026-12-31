-- =============================================================================
-- TUTORIAL MISSION GENERATOR — "PROVING GROUNDS" (src/world/tutorial_mission_generator.lua)
-- Handcrafted, gradual, 7-stage playable prologue (bounded noWrap = true, v0.30.7):
--   Every jump step is strictly 1 tile (32 px) for Lv.1 jump apex (~60 px under drag).
--   1. Crash Site          (x = 18..46)  : 1-tile step, crawl-duct, escapable hollow -> Pistol
--   2. Firing Tunnel       (x = 46..72)  : Recoil, crouch-brace, look-ahead -> Shatter Rock
--   3. Kinetic Courtyard   (x = 72..105) : 4-tile bounce ledge, Mag-Rail, Ice, Tar -> Grapple
--   4. Overgrown Cliff     (x = 105..138): 4-tile grapple cliff & canopy -> Armory Cache
--   5. Suit Calibration    (x = 138..162): Armor, Stat Point, Swap & Optional Rack -> Glider
--   6. Sky Spire           (x = 162..192): Updraft glide, Floating Plats, Grav -> Jetpack
--   7. Frontier Outpost    (x = 192..236): Lazy-spawned Guard + 4 Lv.0 Foes -> Vault & Extract
-- =============================================================================

local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local Biomes = require("src.config.biomes")
local Random = require("src.core.random")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")
local FloatingPlatforms = require("src.world.floating_platforms")
local StarterPlanetGenerator = require("src.world.starter_planet_generator")
local NavGraph = require("src.world.nav_graph")

local TutorialMissionGenerator = {}

local TILE_ID = Tiles.ID
local BASE_Y = 48

local function fillBox(world, x0, y0, x1, y1, tileId, bgId)
    for ty = y0, y1 do
        for tx = x0, x1 do
            if tileId ~= nil then
                WorldGrid.setTile(world, tx, ty, tileId)
            end
            if bgId ~= nil then
                WorldGrid.setBackground(world, tx, ty, bgId)
            end
        end
    end
end

local function makeDoor(world, id, tx, floorY, height, label)
    local h = height or 4
    local door = {
        id = id,
        tx = tx,
        tyTop = floorY - h,
        h = h,
        open = false,
        anim = 0,
        label = label,
    }
    HubMechanics.applyDoorTiles(world, door)
    world.doors[#world.doors + 1] = door
    return door
end

function TutorialMissionGenerator.generate(assets)
    local W, H = 256, 72
    local tilePx = Constants.TILE_SIZE
    local biome = Biomes.LIST[1]
    local rng = Random.new(202607)

    local world = {
        W = W,
        H = H,
        TILE = tilePx,
        noWrap = true,
        isHub = false,
        isTestArena = false,
        isTutorialMission = true,
        node = {
            key = "tutorial_mission",
            x = 0,
            y = 0,
            name = "Proving Grounds",
            kind = "planet",
            threat = 1,
            planetSeed = 202607,
        },
        biome = biome,
        tiles = WorldGrid.newByteGrid(W, H),
        bg = WorldGrid.newByteGrid(W, H),
        surfaceY = {},
        portals = {},
        chests = {},
        spawnMarkers = {},
        stage7SpawnMarkers = {},
        targetDummies = {},
        floatingPlatforms = {},
        weaponRacks = {},
        tutorialPickups = {},
        checkpoints = {},
        tutorialStages = {},
        signs = {},
        lights = {},
        decor = {},
        doors = {},
        terminals = {},
        stars = {},
    }

    -- Rolling lush ground profile underneath our handcrafted stages
    local heights = {}
    for tx = 0, W - 1 do
        heights[tx] = BASE_Y
    end
    StarterPlanetGenerator.paintStrata(world, heights, 202607)

    -- Solid bedrock containment at outer left/right edges
    fillBox(world, 0, 0, 15, H - 1, TILE_ID.ROCK, 1)
    fillBox(world, 240, 0, W - 1, H - 1, TILE_ID.ROCK, 1)
    fillBox(world, 16, 0, 239, 10, TILE_ID.EMPTY, 0)

    -- =========================================================================
    -- STAGE 1 (x = 18..46): CRASH SITE — 1-Tile Step, Crawl-Duct, Escapable Hollow -> Pistol
    -- =========================================================================
    world.spawn = { x = 22.5 * tilePx, y = BASE_Y * tilePx }
    world.shipVisual = { x = 20.0 * tilePx, y = BASE_Y * tilePx, crashed = true }
    fillBox(world, 16, 20, 17, BASE_Y - 1, TILE_ID.ROCK, 1)
    fillBox(world, 18, BASE_Y, 26, BASE_Y, TILE_ID.TURF, 0)
    -- Clean 1-tile (32 px) grassy step — effortless for Lv.1 jump (~60 px apex under drag)
    fillBox(world, 27, BASE_Y - 1, 29, BASE_Y - 1, TILE_ID.TURF, 0)
    fillBox(world, 27, BASE_Y, 29, BASE_Y, TILE_ID.DIRT, 1)
    -- Tall solid ROCK crouch crawl-duct: opening y = BASE_Y - 1 (32 px tall, fits 30 px crouch ONLY!)
    fillBox(world, 31, BASE_Y - 10, 34, BASE_Y - 2, TILE_ID.ROCK, 3)
    fillBox(world, 31, BASE_Y - 1, 34, BASE_Y - 1, TILE_ID.EMPTY, 0)
    fillBox(world, 30, BASE_Y, 35, BASE_Y, TILE_ID.METAL, 0)
    world.lights[#world.lights + 1] = { x = 32.5 * tilePx, y = (BASE_Y - 0.5) * tilePx, r = 160, col = { 0.40, 0.96, 0.85 } }
    -- Escapable 2-tile-deep Supply Hollow with 1-tile recovery CATWALK steps & solid bg seal
    fillBox(world, 35, BASE_Y, 42, BASE_Y + 3, nil, 3)
    fillBox(world, 36, BASE_Y + 1, 41, BASE_Y + 1, TILE_ID.EMPTY, 3)
    fillBox(world, 36, BASE_Y + 2, 41, BASE_Y + 2, TILE_ID.RUIN, 3)
    fillBox(world, 36, BASE_Y, 41, BASE_Y, TILE_ID.CATWALK, 3)
    -- 1-tile stepping catwalks inside hollow so dropping in is a 2-hop climb right back out
    WorldGrid.setTile(world, 36, BASE_Y + 1, TILE_ID.CATWALK)
    WorldGrid.setTile(world, 37, BASE_Y + 1, TILE_ID.CATWALK)
    WorldGrid.setTile(world, 40, BASE_Y + 1, TILE_ID.CATWALK)
    WorldGrid.setTile(world, 41, BASE_Y + 1, TILE_ID.CATWALK)
    world.lights[#world.lights + 1] = { x = 38.5 * tilePx, y = (BASE_Y + 1.0) * tilePx, r = 155, col = { 1.0, 0.86, 0.38 } }
    world.chests[#world.chests + 1] = {
        id = "tut_stage1_cache",
        x = 38.5 * tilePx,
        y = (BASE_Y + 2) * tilePx,
        tier = 1,
        opened = false,
        kind = "supply",
    }
    -- Steel entry deck + Pistol Pedestal + Bulkhead Door 1 cleanly tied into Stage 2 roof
    fillBox(world, 42, BASE_Y, 46, BASE_Y, TILE_ID.METAL, 0)
    fillBox(world, 46, BASE_Y - 9, 46, BASE_Y - 5, TILE_ID.METAL, 3)
    makeDoor(world, "door_stage1", 46, BASE_Y, 4, "Firing Tunnel Gate")
    world.tutorialPickups[#world.tutorialPickups + 1] = {
        id = "pickup_pistol",
        kind = "pistol",
        x = 43.5 * tilePx,
        y = BASE_Y * tilePx,
        label = "Kinetic Pistol",
        prompt = "Claim Kinetic Pistol",
        color = { 0.98, 0.82, 0.28 },
        claimed = false,
    }

    -- =========================================================================
    -- STAGE 2 (x = 46..72): FIRING TUNNEL — Recoil, Brace, Look -> Shatter Rock
    -- =========================================================================
    fillBox(world, 47, BASE_Y - 8, 72, BASE_Y - 1, TILE_ID.EMPTY, 3)
    fillBox(world, 47, BASE_Y - 9, 72, BASE_Y - 9, TILE_ID.RUIN, 3)
    fillBox(world, 47, BASE_Y, 72, BASE_Y, TILE_ID.RUIN, 3)
    for lx = 51, 69, 6 do
        WorldGrid.setTile(world, lx, BASE_Y - 8, TILE_ID.PILLAR)
        world.lights[#world.lights + 1] = { x = (lx + 0.5) * tilePx, y = (BASE_Y - 5) * tilePx, r = 180, col = { 0.45, 0.90, 1.0 } }
    end
    WorldGrid.setTile(world, 57, BASE_Y - 1, TILE_ID.CRYSTAL)
    world.targetDummies[#world.targetDummies + 1] = {
        x = 55.5 * tilePx, y = BASE_Y * tilePx, mode = "post", label = "TARGET POST", hp = 260, level = 1, seed = 20011,
    }
    -- Brittle Rock barrier (1 shot from Kinetic Pistol shatters it cleanly!)
    fillBox(world, 64, BASE_Y - 8, 64, BASE_Y - 5, TILE_ID.RUIN, 3)
    fillBox(world, 64, BASE_Y - 4, 64, BASE_Y - 1, TILE_ID.BRITTLE_ROCK, 3)
    world.stage2BrittleTiles = {
        { tx = 64, ty = BASE_Y - 4 },
        { tx = 64, ty = BASE_Y - 3 },
        { tx = 64, ty = BASE_Y - 2 },
        { tx = 64, ty = BASE_Y - 1 },
    }
    WorldGrid.setTile(world, 68, BASE_Y - 1, TILE_ID.CRYSTAL)
    world.lights[#world.lights + 1] = { x = 68 * tilePx, y = (BASE_Y - 2) * tilePx, r = 175, col = { 0.36, 0.98, 0.80 } }

    -- =========================================================================
    -- STAGE 3 (x = 72..105): KINETIC COURTYARD — 4-Tile Bounce Ledge, Mag-Rail, Ice, Tar -> Grapple
    -- =========================================================================
    local DECK_Y = BASE_Y - 4 -- y = 44 (128 px above courtyard floor)
    fillBox(world, 73, BASE_Y - 12, 104, BASE_Y - 1, TILE_ID.EMPTY, 0)
    fillBox(world, 73, BASE_Y, 80, BASE_Y, TILE_ID.BOUNCY_WALL, 0)
    -- 4-tile elevated ledge (128 px): impossible in 1 jump (60 px), cleared in 2 Hold-SPACE active bounces!
    fillBox(world, 81, DECK_Y, 83, BASE_Y - 1, TILE_ID.ROCK, 1)
    fillBox(world, 81, DECK_Y, 83, DECK_Y, TILE_ID.TURF, 0)
    -- Mag-Rail -> Ice -> Brittle Rock smash wall -> Viscous Tar arrestor pad!
    fillBox(world, 84, DECK_Y, 88, DECK_Y, TILE_ID.MAG_RAIL, 0)
    fillBox(world, 89, DECK_Y, 93, DECK_Y, TILE_ID.ICE, 0)
    fillBox(world, 94, DECK_Y - 4, 94, DECK_Y - 1, TILE_ID.BRITTLE_ROCK, 0)
    world.stage3BrittleTiles = {
        { tx = 94, ty = DECK_Y - 4 },
        { tx = 94, ty = DECK_Y - 3 },
        { tx = 94, ty = DECK_Y - 2 },
        { tx = 94, ty = DECK_Y - 1 },
    }
    fillBox(world, 84, DECK_Y + 1, 105, BASE_Y - 1, TILE_ID.ROCK, 1)
    fillBox(world, 94, DECK_Y, 105, DECK_Y, TILE_ID.METAL, 0)
    fillBox(world, 96, DECK_Y - 1, 100, DECK_Y - 1, TILE_ID.TAR, 0)
    -- Grapple Hook reward pedestal + Bulkhead Door 2 tied to Stage 5 roof line
    fillBox(world, 105, DECK_Y - 8, 105, DECK_Y - 5, TILE_ID.METAL, 3)
    makeDoor(world, "door_stage3", 105, DECK_Y, 4, "Overgrown Cliff Gate")
    world.tutorialPickups[#world.tutorialPickups + 1] = {
        id = "pickup_grapple",
        kind = "grapple",
        x = 102.5 * tilePx,
        y = DECK_Y * tilePx,
        label = "Longline Grapple",
        prompt = "Claim Longline Grapple (+50 XP)",
        color = { 0.34, 0.94, 1.0 },
        claimed = false,
    }

    -- =========================================================================
    -- STAGE 4 (x = 105..138): OVERGROWN CLIFF & CANOPY — 3-Button Grapple -> Armory
    -- =========================================================================
    fillBox(world, 106, DECK_Y, 113, DECK_Y, TILE_ID.TURF, 0)
    fillBox(world, 106, DECK_Y + 1, 113, BASE_Y, TILE_ID.DIRT, 1)
    -- 4-tile climbable mossy cliff wall (x = 114..115, top at DECK_Y - 4 = 40)
    fillBox(world, 114, DECK_Y - 4, 115, DECK_Y, TILE_ID.ROCK, 1)
    fillBox(world, 114, DECK_Y - 4, 115, DECK_Y - 4, TILE_ID.TURF, 0)
    -- Forgiving bouncy safety chasm below canopy anchors (4 tiles below DECK_Y!)
    fillBox(world, 116, DECK_Y, 132, BASE_Y - 1, TILE_ID.EMPTY, 0)
    fillBox(world, 116, BASE_Y, 132, BASE_Y, TILE_ID.BOUNCY_WALL, 0)
    -- Overhead retract anchors (GRAPPLE_BG) + Giant Tree trunk landmark
    WorldGrid.setTile(world, 119, DECK_Y - 8, TILE_ID.GRAPPLE_BG)
    WorldGrid.setTile(world, 124, DECK_Y - 9, TILE_ID.GRAPPLE_BG)
    WorldGrid.setTile(world, 129, DECK_Y - 8, TILE_ID.GRAPPLE_BG)
    fillBox(world, 123, DECK_Y - 7, 124, BASE_Y - 1, TILE_ID.TREE_TRUNK, 0)
    fillBox(world, 121, DECK_Y - 3, 126, DECK_Y - 3, TILE_ID.CATWALK, 0)
    -- Armory Cache landing deck (x = 133..138, flush at DECK_Y)
    fillBox(world, 133, DECK_Y, 138, DECK_Y, TILE_ID.TURF, 0)
    fillBox(world, 133, DECK_Y + 1, 138, BASE_Y, TILE_ID.DIRT, 1)
    world.tutorialPickups[#world.tutorialPickups + 1] = {
        id = "pickup_armory",
        kind = "armory",
        x = 135.5 * tilePx,
        y = DECK_Y * tilePx,
        label = "Armory Cache",
        prompt = "Open Armory Cache (Plasma + Armor + 2 Stims)",
        color = { 0.42, 0.98, 0.62 },
        claimed = false,
    }

    -- =========================================================================
    -- STAGE 5 (x = 138..162): SUIT CALIBRATION & ARSENAL BAY -> Glider
    -- =========================================================================
    fillBox(world, 139, DECK_Y - 8, 158, DECK_Y - 1, TILE_ID.EMPTY, 3)
    fillBox(world, 139, DECK_Y - 9, 158, DECK_Y - 9, TILE_ID.METAL, 3)
    fillBox(world, 139, DECK_Y, 162, DECK_Y, TILE_ID.METAL, 3)
    fillBox(world, 139, DECK_Y + 1, 162, BASE_Y, TILE_ID.ROCK, 1)
    world.lights[#world.lights + 1] = { x = 144 * tilePx, y = (DECK_Y - 5) * tilePx, r = 210, col = { 0.42, 0.90, 1.0 } }
    world.lights[#world.lights + 1] = { x = 152 * tilePx, y = (DECK_Y - 5) * tilePx, r = 210, col = { 0.95, 0.80, 0.36 } }
    world.weaponRacks[#world.weaponRacks + 1] = {
        id = "tut_rack_bay",
        x = 144.5 * tilePx,
        y = DECK_Y * tilePx,
        label = "Arsenal Rack (8 Weapons)",
    }
    world.targetDummies[#world.targetDummies + 1] = {
        x = 152.5 * tilePx, y = DECK_Y * tilePx, mode = "post", label = "ARMORED TEST", hp = 420, level = 2, armorLevel = 4, seed = 20022,
    }
    -- Bulkhead Door 3 opens automatically once armor equipped + stat spent + weapon swapped!
    fillBox(world, 158, DECK_Y - 9, 158, DECK_Y - 5, TILE_ID.METAL, 3)
    makeDoor(world, "door_stage5", 158, DECK_Y, 4, "Sky Spire Gate")
    world.tutorialPickups[#world.tutorialPickups + 1] = {
        id = "pickup_glider",
        kind = "glider",
        x = 160.5 * tilePx,
        y = DECK_Y * tilePx,
        label = "Aero Glider Wing",
        prompt = "Claim Aero Glider Wing",
        color = { 0.62, 0.96, 1.0 },
        claimed = false,
    }

    -- =========================================================================
    -- STAGE 6 (x = 162..192): SKY SPIRE — Updraft, Floating Plats, Grav -> Jetpack
    -- =========================================================================
    local SKY_Y = BASE_Y - 14 -- y = 34
    fillBox(world, 163, BASE_Y - 22, 191, BASE_Y - 1, TILE_ID.EMPTY, 0)
    fillBox(world, 163, BASE_Y, 191, BASE_Y, TILE_ID.TURF, 0)
    -- Tall thermal updraft column (x = 166..168) lifting Glider effortlessly past SKY_Y
    fillBox(world, 166, BASE_Y - 20, 168, BASE_Y - 1, TILE_ID.UPDRAFT, 0)
    -- 3 staggered spring-buoyant real-physics Floating Platforms
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 172.5 * tilePx, y = SKY_Y * tilePx, w = 112, mass = 190 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 178.0 * tilePx, y = (SKY_Y - 2) * tilePx, w = 112, mass = 180 })
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({ x = 183.5 * tilePx, y = SKY_Y * tilePx, w = 112, mass = 190 })
    WorldGrid.setTile(world, 178, SKY_Y - 7, TILE_ID.GRAV_PULL_BG)
    -- Sky Bridge Landing + Jetpack Pedestal (at SKY_Y)
    fillBox(world, 186, SKY_Y, 192, SKY_Y, TILE_ID.METAL, 0)
    fillBox(world, 187, SKY_Y + 1, 191, BASE_Y - 1, TILE_ID.PILLAR, 0)
    world.tutorialPickups[#world.tutorialPickups + 1] = {
        id = "pickup_jetpack",
        kind = "jetpack",
        x = 188.5 * tilePx,
        y = SKY_Y * tilePx,
        label = "Jetpack & Fuel Cell",
        prompt = "Claim Jetpack (+25 LY Ship Fuel)",
        color = { 1.0, 0.68, 0.24 },
        claimed = false,
    }
    -- Backup side updraft at x = 184..185 so falling never feels punishing
    fillBox(world, 184, SKY_Y, 185, BASE_Y - 1, TILE_ID.UPDRAFT, 0)

    -- =========================================================================
    -- STAGE 7 (x = 192..236): FRONTIER OUTPOST — Lazy-Spawned Guard + 4 Lv.0 Foes -> Vault & Extract
    -- =========================================================================
    fillBox(world, 192, SKY_Y, 194, SKY_Y, TILE_ID.CATWALK, 0)
    fillBox(world, 193, DECK_Y, 236, DECK_Y, TILE_ID.RUIN, 0)
    fillBox(world, 193, DECK_Y + 1, 236, BASE_Y, TILE_ID.ROCK, 1)
    -- Ruined Outpost tactical catwalks & cover
    fillBox(world, 202, DECK_Y - 2, 208, DECK_Y - 2, TILE_ID.CATWALK, 0)
    fillBox(world, 211, DECK_Y - 4, 218, DECK_Y - 4, TILE_ID.CATWALK, 0)
    fillBox(world, 206, DECK_Y - 1, 206, DECK_Y - 1, TILE_ID.RUIN, 0)
    fillBox(world, 216, DECK_Y - 1, 216, DECK_Y - 1, TILE_ID.RUIN, 0)
    WorldGrid.setTile(world, 209, DECK_Y - 7, TILE_ID.GRAPPLE_BG)
    -- Lazy-spawned when player approaches Stage 7 so the Guard never kills foes early!
    world.guardSpawn = { x = 196.5 * tilePx, y = DECK_Y * tilePx }
    world.stage7SpawnMarkers = {
        { x = 204 * tilePx, y = DECK_Y * tilePx,       kind = "stalker",      levelOverride = -2 },
        { x = 209 * tilePx, y = DECK_Y * tilePx,       kind = "humanoid",       levelOverride = -2 },
        { x = 214 * tilePx, y = (DECK_Y - 6) * tilePx, kind = "drone",        levelOverride = -2 },
        { x = 220 * tilePx, y = (DECK_Y - 2) * tilePx, kind = "bomber_probe", levelOverride = -2 },
    }
    -- Extraction Vault sealed by Bulkhead Door 4 until Outpost is cleared
    fillBox(world, 226, DECK_Y - 8, 236, DECK_Y - 1, TILE_ID.EMPTY, 3)
    fillBox(world, 226, DECK_Y - 9, 236, DECK_Y - 9, TILE_ID.METAL, 3)
    fillBox(world, 236, DECK_Y - 9, 236, DECK_Y, TILE_ID.METAL, 3)
    makeDoor(world, "door_stage7", 226, DECK_Y, 4, "Extraction Vault Gate")
    world.lights[#world.lights + 1] = { x = 231 * tilePx, y = (DECK_Y - 4) * tilePx, r = 240, col = { 0.34, 0.96, 0.88 } }
    world.chests[#world.chests + 1] = {
        id = "tut_stage7_boss_cache",
        x = 229 * tilePx,
        y = DECK_Y * tilePx,
        tier = 2,
        opened = false,
        kind = "boss",
    }
    world.portals = {
        {
            id = "tutorial_extract",
            x = 233 * tilePx,
            y = DECK_Y * tilePx,
            label = "Launch to Aegis Hub",
            isTutorialExtract = true,
        },
    }

    -- Stage Checkpoints & Metadata (exact floor Y everywhere!)
    world.checkpoints = {
        { stage = 1, x = 22.5 * tilePx,  y = BASE_Y * tilePx },
        { stage = 2, x = 48.5 * tilePx,  y = BASE_Y * tilePx },
        { stage = 3, x = 74.5 * tilePx,  y = BASE_Y * tilePx },
        { stage = 4, x = 107.5 * tilePx, y = DECK_Y * tilePx },
        { stage = 5, x = 140.5 * tilePx, y = DECK_Y * tilePx },
        { stage = 6, x = 164.5 * tilePx, y = BASE_Y * tilePx },
        { stage = 7, x = 194.5 * tilePx, y = DECK_Y * tilePx },
    }
    world.tutorialStages = {
        { stage = 1, startX = 16 * tilePx,  name = "I. CRASH SITE",          sub = "Escape Pod Sector — Recover Your Sidearm" },
        { stage = 2, startX = 46 * tilePx,  name = "II. FIRING TUNNEL",      sub = "Subterranean Breach — Recoil & Brittle Rock" },
        { stage = 3, startX = 72 * tilePx,  name = "III. KINETIC COURTYARD", sub = "Momentum, Bounce & Surface Physics" },
        { stage = 4, startX = 105 * tilePx, name = "IV. OVERGROWN CLIFF",    sub = "3-Button Grapple Climb & Canopy Swing" },
        { stage = 5, startX = 138 * tilePx, name = "V. CALIBRATION BAY",     sub = "Armor Mass, Attributes & Optional Arsenal" },
        { stage = 6, startX = 162 * tilePx, name = "VI. SKY SPIRE",          sub = "Thermal Updrafts, Gliding & Buoyant Platforms" },
        { stage = 7, startX = 192 * tilePx, name = "VII. FRONTIER OUTPOST",  sub = "Clear Hostiles to Unlock Orbital Extraction" },
    }

    -- Lush exterior flora in outdoor sectors only (keeps tunnels & steel bays clean)
    StarterPlanetGenerator.scatterClumpedFlora(world, biome, rng, {
        { x = 0,   r = 19 },
        { x = 32,  r = 16 },
        { x = 60,  r = 15 },
        { x = 94,  r = 13 },
        { x = 123, r = 9 },
        { x = 150, r = 16 },
        { x = 178, r = 18 },
        { x = 220, r = 38 },
    })

    world.navGraph = NavGraph.build(world)
    WorldGrid.attachGraphicsCaches(world, assets)
    return world
end

return TutorialMissionGenerator
