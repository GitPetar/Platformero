-- Generates the walkable 3-deck Orbital Hub Station (stairs, turbolift, doors, terminals, NPCs).
local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local Biomes = require("src.config.biomes")
local Random = require("src.core.random")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")

local HubGenerator = {}

local TILE_ID = Tiles.ID

local function addViewportWindow(world, x0, x1, y0, y1)
    for y = y0, y1 do
        for x = x0, x1 do
            WorldGrid.setTile(world, x, y, TILE_ID.WINDOW)
            WorldGrid.setBackground(world, x, y, 0)
        end
    end
end

function HubGenerator.generate(node, assets)
    local rng = Random.new((node and node.planetSeed or 101) + 909)
    local tilePx = Constants.TILE_SIZE
    local width = Constants.WORLD_WIDTH_TILES
    local height = Constants.WORLD_HEIGHT_TILES

    local world = {
        isHub = true,
        node = node,
        biome = Biomes.HUB_PALETTE,
        W = width,
        H = height,
        TILE = tilePx,
        tiles = WorldGrid.newByteGrid(width, height),
        bg = WorldGrid.newByteGrid(width, height),
        surfaceY = {},
        portals = {},
        chests = {},
        spawnMarkers = {},
        stars = {},
        lights = {},
        doors = {},
        terminals = {},
        signs = {},
        decor = {},
        spriteBatch = nil,
        lightCanvas = nil,
    }

    for i = 1, 90 do
        world.stars[i] = {
            x = rng:next(),
            y = rng:next() * 0.85,
            s = rng:next() < 0.25 and 2 or 1,
            a = 0.45 + rng:next() * 0.55,
        }
    end

    local leftX = Constants.HUB_LEFT_X
    local rightX = Constants.HUB_RIGHT_X
    local ceilY = Constants.HUB_CEILING_Y
    local upperY = Constants.HUB_UPPER_DECK_Y
    local mainY = Constants.HUB_MAIN_DECK_Y
    local lowerY = Constants.HUB_LOWER_DECK_Y
    local baseY = Constants.HUB_BASE_Y

    -- Solid station hull + 3 walkable decks
    WorldGrid.carveRect(world, leftX, ceilY, rightX - leftX + 1, baseY - ceilY + 1, TILE_ID.METAL, 3)
    WorldGrid.carveRect(world, Constants.HUB_WEST_INNER_X, ceilY + 1, (rightX - 2) - Constants.HUB_WEST_INNER_X + 1, (upperY - 1) - (ceilY + 1) + 1, TILE_ID.EMPTY, 3)
    WorldGrid.carveRect(world, Constants.HUB_HANGAR_LEFT_X, upperY + 1, (rightX - 2) - Constants.HUB_HANGAR_LEFT_X + 1, (mainY - 1) - (upperY + 1) + 1, TILE_ID.EMPTY, 3)
    WorldGrid.carveRect(world, Constants.HUB_WEST_INNER_X, mainY + 1, (rightX - 2) - Constants.HUB_WEST_INNER_X + 1, (lowerY - 1) - (mainY + 1) + 1, TILE_ID.EMPTY, 3)

    -- Stairwell openings
    WorldGrid.placeHorizontalLine(world, Constants.HUB_UPPER_STAIR_START_X - Constants.HUB_STAIR_LENGTH + 1, rightX - 2, upperY, TILE_ID.EMPTY)
    WorldGrid.placeHorizontalLine(world, Constants.HUB_LOWER_STAIR_START_X, rightX - 2, mainY, TILE_ID.EMPTY)

    -- Partition walls
    for tileY = ceilY + 1, lowerY - 1 do
        WorldGrid.setTile(world, Constants.HUB_LIFT_WALL_WEST_X, tileY, TILE_ID.METAL)
        WorldGrid.setTile(world, Constants.HUB_LIFT_WALL_EAST_X, tileY, TILE_ID.METAL)
    end
    for tileY = mainY + 1, lowerY - 1 do
        WorldGrid.setTile(world, Constants.HUB_QOL_WALL_X, tileY, TILE_ID.METAL)
    end

    -- Central Turbolift shaft
    WorldGrid.carveRect(world, Constants.HUB_LIFT_SHAFT_X, ceilY + 1, Constants.HUB_LIFT_SHAFT_WIDTH, (lowerY - 1) - (ceilY + 1) + 1, TILE_ID.EMPTY, 3)

    -- 7 sliding bulkhead doors
    local doorSpecs = {
        { tx = Constants.HUB_LIFT_WALL_WEST_X, tyTop = upperY - Constants.HUB_DOOR_HEIGHT, label = "Med-Bay Door" },
        { tx = Constants.HUB_LIFT_WALL_EAST_X, tyTop = upperY - Constants.HUB_DOOR_HEIGHT, label = "Promenade Door" },
        { tx = Constants.HUB_LIFT_WALL_WEST_X, tyTop = mainY - Constants.HUB_DOOR_HEIGHT,  label = "Hangar Door" },
        { tx = Constants.HUB_LIFT_WALL_EAST_X, tyTop = mainY - Constants.HUB_DOOR_HEIGHT,  label = "Atrium Door" },
        { tx = Constants.HUB_LIFT_WALL_WEST_X, tyTop = lowerY - Constants.HUB_DOOR_HEIGHT, label = "Depot Door" },
        { tx = Constants.HUB_LIFT_WALL_EAST_X, tyTop = lowerY - Constants.HUB_DOOR_HEIGHT, label = "Lower Hall Door" },
        { tx = Constants.HUB_QOL_WALL_X,       tyTop = lowerY - Constants.HUB_DOOR_HEIGHT, label = "QoL Lab Door" },
    }
    for index, spec in ipairs(doorSpecs) do
        local door = {
            id = "door_" .. index,
            tx = spec.tx,
            tyTop = spec.tyTop,
            h = Constants.HUB_DOOR_HEIGHT,
            open = false,
            anim = 0,
            label = spec.label,
        }
        HubMechanics.applyDoorTiles(world, door)
        world.doors[#world.doors + 1] = door
    end

    -- Diagonal staircases
    for step = 0, Constants.HUB_STAIR_LENGTH - 1 do
        WorldGrid.setTile(world, Constants.HUB_UPPER_STAIR_START_X - step, (mainY - 1) - step, TILE_ID.STAIR_L)
        WorldGrid.setTile(world, Constants.HUB_LOWER_STAIR_START_X + step, mainY + step, TILE_ID.STAIR_L)
    end

    -- Scenic orbital viewports
    addViewportWindow(world, 109, 116, 22, 23)
    addViewportWindow(world, 144, 149, 22, 23)
    addViewportWindow(world, 156, 171, 22, 24)
    addViewportWindow(world, 105, 116, 29, 31)

    -- Support pillars
    local pillarRuns = {
        { x = 128, y0 = ceilY + 1, y1 = upperY - 1 },
        { x = 143, y0 = upperY + 1, y1 = mainY - 1 },
        { x = 128, y0 = mainY + 1, y1 = lowerY - 1 },
        { x = 148, y0 = mainY + 1, y1 = lowerY - 1 },
        { x = 173, y0 = mainY + 1, y1 = lowerY - 1 },
    }
    for _, run in ipairs(pillarRuns) do
        for tileY = run.y0, run.y1 do
            WorldGrid.setTile(world, run.x, tileY, TILE_ID.PILLAR)
        end
    end

    -- Turbolift elevator
    world.elevator = {
        x = (Constants.HUB_LIFT_SHAFT_X + Constants.HUB_LIFT_SHAFT_WIDTH * 0.5) * tilePx,
        y = mainY * tilePx,
        w = Constants.HUB_LIFT_SHAFT_WIDTH * tilePx,
        stops = { upperY * tilePx, mainY * tilePx, lowerY * tilePx },
        names = { "Upper Deck: Hospital", "Main Deck: Hangar & Atrium", "Lower Deck: Depot & QoL Lab" },
        stopIdx = 2,
    }

    world.dockSpawn = { x = 116.5 * tilePx, y = mainY * tilePx }
    world.medSpawn = { x = 112.5 * tilePx, y = upperY * tilePx }
    world.shipVisual = { x = 109.5 * tilePx, y = mainY * tilePx }

    world.terminals = {
        { id = "map",   x = 121.5 * tilePx, y = mainY * tilePx,  title = "NAV CONSOLE",     prompt = "[E] Ship Nav Console (Star Map & Warp)",          col = { 0.30, 0.88, 1.0 } },
        { id = "cargo", x = 147.5 * tilePx, y = mainY * tilePx,  title = "CARGO LOCKER",    prompt = "[E] Personal Locker (Cargo, Gear & Fuel)",        col = { 0.42, 0.95, 0.65 } },
        { id = "med",   x = 122.5 * tilePx, y = upperY * tilePx, title = "HOSPITAL & IMP.", prompt = "[E] Dr. Vance — Hospital & Gear Reclamation",     col = { 0.35, 0.95, 1.0 }, npc = "med",   npcDx = -34, npcFace = 1 },
        { id = "depot", x = 120.5 * tilePx, y = lowerY * tilePx, title = "FUEL & ARMORY",   prompt = "[E] Quartermaster — Fuel Depot & Loaner Armory",  col = { 0.98, 0.72, 0.25 }, npc = "depot", npcDx = -34, npcFace = 1 },
        { id = "qol",   x = 162.5 * tilePx, y = lowerY * tilePx, title = "QoL ENGINEERING", prompt = "[E] Chief Engineer — QoL & Ship Upgrades",        col = { 0.78, 0.48, 1.0 }, npc = "qol",   npcDx = 34,  npcFace = -1 },
    }

    world.signs = {
        { x = 116.5 * tilePx, y = (upperY - 5.2) * tilePx, text = "HANGAR BAY",                         col = { 0.45, 0.88, 1.0 } },
        { x = 137.5 * tilePx, y = (upperY - 5.2) * tilePx, text = "TURBOLIFT",                          col = { 0.95, 0.84, 0.36 } },
        { x = 151.0 * tilePx, y = (upperY - 5.2) * tilePx, text = "CENTRAL ATRIUM",                     col = { 0.45, 0.95, 0.68 } },
        { x = 160.5 * tilePx, y = (upperY - 4.2) * tilePx, text = "^ MED-BAY  |  [S] PASS  |  v QoL LAB", col = { 0.86, 0.92, 1.0 } },
        { x = 119.5 * tilePx, y = (ceilY + 1.8) * tilePx,  text = "HOSPITAL & RECLAMATION",             col = { 0.35, 0.95, 1.0 } },
        { x = 119.5 * tilePx, y = (mainY + 1.8) * tilePx,  text = "FUEL & ARMORY DEPOT",                col = { 0.98, 0.74, 0.28 } },
        { x = 164.5 * tilePx, y = (mainY + 1.8) * tilePx,  text = "QoL ENGINEERING LAB",                col = { 0.80, 0.52, 1.0 } },
    }

    world.lights = {
        { x = 114 * tilePx,   y = (upperY - 3) * tilePx,   r = 240, col = { 0.72, 0.96, 1.0 } },
        { x = 123 * tilePx,   y = (upperY - 3) * tilePx,   r = 200, col = { 0.55, 0.94, 1.0 } },
        { x = 146 * tilePx,   y = (upperY - 3) * tilePx,   r = 210, col = { 0.78, 0.88, 1.0 } },
        { x = 112 * tilePx,   y = (mainY - 3.5) * tilePx,  r = 290, col = { 0.82, 0.90, 1.0 } },
        { x = 123 * tilePx,   y = (mainY - 3) * tilePx,    r = 220, col = { 0.52, 0.88, 1.0 } },
        { x = 137.5 * tilePx, y = (mainY - 3) * tilePx,    r = 190, col = { 1.0, 0.88, 0.48 } },
        { x = 152 * tilePx,   y = (mainY - 3) * tilePx,    r = 280, col = { 0.85, 0.94, 0.98 } },
        { x = 118 * tilePx,   y = (lowerY - 3) * tilePx,   r = 260, col = { 1.0, 0.80, 0.44 } },
        { x = 147 * tilePx,   y = (lowerY - 3) * tilePx,   r = 210, col = { 0.80, 0.86, 0.98 } },
        { x = 163 * tilePx,   y = (lowerY - 3) * tilePx,   r = 270, col = { 0.80, 0.56, 1.0 } },
    }

    world.decor = {
        { kind = "bench",   x = 128.5 * tilePx, y = mainY * tilePx,  scale = 1.3,  flip = 1, phase = 0 },
        { kind = "box1",    x = 104.5 * tilePx, y = mainY * tilePx,  scale = 1.15, flip = 1, phase = 0 },
        { kind = "box2",    x = 105.6 * tilePx, y = mainY * tilePx,  scale = 1.15, flip = 1, phase = 0 },
        { kind = "barrel1", x = 124.8 * tilePx, y = mainY * tilePx,  scale = 1.35, flip = 1, phase = 0 },
        { kind = "locker",  x = 145.5 * tilePx, y = mainY * tilePx,  scale = 1.35, flip = 1, phase = 0 },
        { kind = "locker",  x = 149.5 * tilePx, y = mainY * tilePx,  scale = 1.35, flip = 1, phase = 0 },
        { kind = "bench",   x = 115.5 * tilePx, y = upperY * tilePx, scale = 1.3,  flip = 1, phase = 0 },
        { kind = "locker",  x = 126.5 * tilePx, y = upperY * tilePx, scale = 1.35, flip = 1, phase = 0 },
        { kind = "bench",   x = 146.5 * tilePx, y = upperY * tilePx, scale = 1.3,  flip = 1, phase = 0 },
        { kind = "barrel1", x = 110.5 * tilePx, y = lowerY * tilePx, scale = 1.4,  flip = 1, phase = 0 },
        { kind = "barrel2", x = 111.5 * tilePx, y = lowerY * tilePx, scale = 1.4,  flip = 1, phase = 0 },
        { kind = "box1",    x = 113.0 * tilePx, y = lowerY * tilePx, scale = 1.2,  flip = 1, phase = 0 },
        { kind = "box2",    x = 125.0 * tilePx, y = lowerY * tilePx, scale = 1.2,  flip = 1, phase = 0 },
        { kind = "locker",  x = 158.0 * tilePx, y = lowerY * tilePx, scale = 1.35, flip = 1, phase = 0 },
        { kind = "box1",    x = 167.0 * tilePx, y = lowerY * tilePx, scale = 1.2,  flip = 1, phase = 0 },
        { kind = "barrel2", x = 168.3 * tilePx, y = lowerY * tilePx, scale = 1.4,  flip = 1, phase = 0 },
    }

    WorldGrid.attachGraphicsCaches(world, assets)
    return world
end

return HubGenerator
