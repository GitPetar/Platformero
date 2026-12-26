-- Generates a wrapping planet: surface, ruins, mid caverns, deep vault, boss arena, shafts, and flora.
local Constants = require("src.config.constants")
local Creatures = require("src.config.creatures")
local Tiles = require("src.config.tiles")
local Biomes = require("src.config.biomes")
local Random = require("src.core.random")
local WorldGrid = require("src.world.world_grid")

local PlanetGenerator = {}

local TILE_ID = Tiles.ID

local function createBaseWorld(node, biome)
    local width = Constants.WORLD_WIDTH_TILES
    local height = Constants.WORLD_HEIGHT_TILES
    return {
        node = node,
        biome = biome,
        W = width,
        H = height,
        TILE = Constants.TILE_SIZE,
        tiles = WorldGrid.newByteGrid(width, height),
        bg = WorldGrid.newByteGrid(width, height),
        surfaceY = {},
        portals = {},
        chests = {},
        spawnMarkers = {},
        stars = {},
        lights = {},
        decor = {},
        spriteBatch = nil,
        lightCanvas = nil,
    }
end

local function buildStarfield(world, rng)
    for i = 1, 90 do
        world.stars[i] = {
            x = rng:next(),
            y = rng:next() * 0.62,
            s = rng:next() < 0.25 and 2 or 1,
            a = 0.4 + rng:next() * 0.6,
        }
    end
end

local function buildSurfaceTerrain(world, node, rng)
    local width = world.W
    local height = world.H
    local phase1, phase2, phase3 = rng:next() * math.pi * 2, rng:next() * math.pi * 2, rng:next() * math.pi * 2
    local amp1, amp2, amp3 = 2.0 + rng:next() * 2.2, 1.2 + rng:next() * 1.4, 0.6 + rng:next() * 0.9

    for tileX = 0, width - 1 do
        local theta = (tileX / width) * math.pi * 2
        local surfaceY = math.floor(35 + math.sin(theta * 3 + phase1) * amp1 + math.sin(theta * 7 + phase2) * amp2 + math.sin(theta * 13 + phase3) * amp3)
        surfaceY = math.max(28, math.min(43, surfaceY))
        world.surfaceY[tileX] = surfaceY

        for tileY = surfaceY, height - 1 do
            if tileY == surfaceY then
                WorldGrid.setTile(world, tileX, tileY, TILE_ID.TURF)
            elseif tileY < surfaceY + 6 + (Random.makeHash(node.planetSeed, tileX, 4) % 3) then
                WorldGrid.setTile(world, tileX, tileY, TILE_ID.DIRT)
            else
                WorldGrid.setTile(world, tileX, tileY, TILE_ID.ROCK)
            end
            if tileY > surfaceY + 1 then
                WorldGrid.setBackground(world, tileX, tileY, 1)
            end
        end
    end
    return phase1, phase2
end

local function flattenLandingPad(world, centerX, halfWidth)
    local width = world.W
    local padY = world.surfaceY[centerX % width]
    for offsetX = -halfWidth, halfWidth do
        local tileX = (centerX + offsetX) % width
        for tileY = padY - 10, padY - 1 do
            WorldGrid.setTile(world, tileX, tileY, TILE_ID.EMPTY)
            WorldGrid.setBackground(world, tileX, tileY, 0)
        end
        WorldGrid.setTile(world, tileX, padY, TILE_ID.METAL)
        WorldGrid.setBackground(world, tileX, padY, 1)
        for tileY = padY + 1, padY + 4 do
            if WorldGrid.getTile(world, tileX, tileY) == TILE_ID.EMPTY then
                WorldGrid.setTile(world, tileX, tileY, TILE_ID.DIRT)
            end
            WorldGrid.setBackground(world, tileX, tileY, 1)
        end
        world.surfaceY[tileX] = padY
    end
    return padY
end

local function placeUndergroundPortal(world, portalX, targetY, id, label, depthName)
    local floorY = targetY
    while floorY < world.H - 4 and not WorldGrid.isSolid(world, portalX, floorY) do
        floorY = floorY + 1
    end
    WorldGrid.carveRect(world, portalX - 4, floorY - 6, 9, 6, TILE_ID.EMPTY, 3)
    WorldGrid.placeHorizontalLine(world, portalX - 4, portalX + 4, floorY, TILE_ID.METAL)
    WorldGrid.placeHorizontalLine(world, portalX - 4, portalX + 4, floorY - 7, TILE_ID.RUIN)
    world.portals[#world.portals + 1] = {
        id = id,
        label = label,
        x = (portalX + 0.5) * world.TILE,
        y = floorY * world.TILE,
        depth = depthName,
    }
end

local function buildSurfaceRuins(world, node, rng, portal1X, portal2X)
    local tilePx = world.TILE
    for i = 0, 9 do
        local ruinX = (48 + i * 28 + rng:int(-4, 4)) % world.W
        local farFromP1 = math.abs(WorldGrid.shortestHorizontalDistance(ruinX * tilePx, portal1X * tilePx)) > 9 * tilePx
        local farFromP2 = math.abs(WorldGrid.shortestHorizontalDistance(ruinX * tilePx, portal2X * tilePx)) > 9 * tilePx
        if farFromP1 and farFromP2 then
            local surfaceY = world.surfaceY[ruinX]
            local ruinWidth = rng:int(6, 10)
            for tileY = surfaceY - 4, surfaceY - 1 do
                WorldGrid.setBackground(world, ruinX, tileY, 2)
                WorldGrid.setBackground(world, ruinX + ruinWidth - 1, tileY, 2)
                WorldGrid.setTile(world, ruinX, tileY, TILE_ID.PILLAR)
                WorldGrid.setTile(world, ruinX + ruinWidth - 1, tileY, TILE_ID.PILLAR)
            end
            WorldGrid.placeHorizontalLine(world, ruinX, ruinX + ruinWidth - 1, surfaceY - 4, TILE_ID.CATWALK)
            if rng:next() < 0.72 then
                world.chests[#world.chests + 1] = {
                    id = "s_" .. i,
                    x = (ruinX + math.floor(ruinWidth / 2) + 0.5) * tilePx,
                    y = (surfaceY - 4) * tilePx,
                    tier = node.threat,
                    opened = false,
                    kind = "supply",
                }
            end
            world.spawnMarkers[#world.spawnMarkers + 1] = {
                x = (ruinX + 2) * tilePx,
                y = surfaceY * tilePx - 8,
                kind = Creatures.pickStandard(rng, false),
            }
        end
    end
end

local function buildMidCaverns(world, node, biome, rng, phase1, phase2, midY)
    local tilePx = world.TILE
    for tileX = 0, world.W - 1 do
        local theta = (tileX / world.W) * math.pi * 2
        local cavernY = math.floor(midY + math.sin(theta * 5 + phase2) * 8 + math.cos(theta * 9 + phase1) * 4)
        local cavernHeight = 6 + (Random.makeHash(node.planetSeed, math.floor(tileX / 8), 88) % 3)
        for tileY = cavernY, cavernY + cavernHeight - 1 do
            WorldGrid.setTile(world, tileX, tileY, TILE_ID.EMPTY)
            WorldGrid.setBackground(world, tileX, tileY, 1)
        end
        if tileX % 13 == 0 and rng:next() < 0.75 then
            WorldGrid.setTile(world, tileX, cavernY + cavernHeight - 1, TILE_ID.CRYSTAL)
            world.lights[#world.lights + 1] = {
                x = (tileX + 0.5) * tilePx,
                y = (cavernY + cavernHeight - 1.5) * tilePx,
                r = 135,
                col = biome.crystal,
            }
        end
        if tileX % 44 >= 18 and tileX % 44 <= 25 then
            WorldGrid.setTile(world, tileX, cavernY + cavernHeight, TILE_ID.HAZARD)
            WorldGrid.setTile(world, tileX, cavernY + cavernHeight - 2, TILE_ID.CATWALK)
        end
    end
    placeUndergroundPortal(world, 96, 66, "mid_1", "Cavern Relay A", "Mid Caverns")
    placeUndergroundPortal(world, 256, 66, "mid_2", "Cavern Relay B", "Mid Caverns")
end

local function buildDeepVaultAndBossArena(world, node, biome, vaultY)
    local tilePx = world.TILE
    local vaultHeight = 7
    for tileX = 0, world.W - 1 do
        for tileY = vaultY, vaultY + vaultHeight - 1 do
            WorldGrid.setTile(world, tileX, tileY, TILE_ID.EMPTY)
            WorldGrid.setBackground(world, tileX, tileY, 3)
        end
        WorldGrid.setTile(world, tileX, vaultY - 1, TILE_ID.RUIN)
        WorldGrid.setTile(world, tileX, vaultY + vaultHeight, TILE_ID.RUIN)
        if tileX % 9 == 0 then
            WorldGrid.setTile(world, tileX, vaultY, TILE_ID.PILLAR)
            WorldGrid.setTile(world, tileX, vaultY + vaultHeight - 1, TILE_ID.PILLAR)
        end
        if tileX % 15 == 4 then
            WorldGrid.setTile(world, tileX, vaultY + vaultHeight - 1, TILE_ID.CRYSTAL)
            world.lights[#world.lights + 1] = {
                x = (tileX + 0.5) * tilePx,
                y = (vaultY + vaultHeight - 1.5) * tilePx,
                r = 155,
                col = biome.crystal,
            }
        end
        if tileX % 18 >= 4 and tileX % 18 <= 11 then
            WorldGrid.setTile(world, tileX, vaultY + 3, TILE_ID.CATWALK)
        end
    end

    placeUndergroundPortal(world, 56, vaultY + 4, "deep_1", "Vault Gate Alpha", "Deep Vault")
    placeUndergroundPortal(world, 216, vaultY + 4, "deep_2", "Vault Gate Omega", "Deep Vault")

    -- Boss arena centered around tile X = 144
    local arenaX = 132
    local arenaWidth = 24
    local bossFloorY = vaultY + 7
    WorldGrid.carveRect(world, arenaX, vaultY - 5, arenaWidth, 12, TILE_ID.EMPTY, 3)
    WorldGrid.placeHorizontalLine(world, arenaX - 1, arenaX + arenaWidth, bossFloorY, TILE_ID.METAL)
    WorldGrid.placeHorizontalLine(world, arenaX - 1, arenaX + arenaWidth, vaultY - 6, TILE_ID.RUIN)
    WorldGrid.placeHorizontalLine(world, arenaX + 3, arenaX + 8, bossFloorY - 2, TILE_ID.CATWALK)
    WorldGrid.placeHorizontalLine(world, arenaX + arenaWidth - 9, arenaX + arenaWidth - 4, bossFloorY - 2, TILE_ID.CATWALK)
    WorldGrid.placeHorizontalLine(world, arenaX + 9, arenaX + 14, bossFloorY - 4, TILE_ID.CATWALK)

    world.lights[#world.lights + 1] = {
        x = (arenaX + arenaWidth * 0.5) * tilePx,
        y = (bossFloorY - 4) * tilePx,
        r = 280,
        col = node.isOmega and { 1.0, 0.3, 0.9 } or { 1.0, 0.72, 0.25 },
    }
    world.bossSpawn = {
        x = (arenaX + arenaWidth * 0.5) * tilePx,
        y = bossFloorY * tilePx - 10,
        isOmega = node.isOmega and true or false,
    }
    world.chests[#world.chests + 1] = {
        id = "boss_vault",
        x = (arenaX + arenaWidth - 2.5) * tilePx,
        y = bossFloorY * tilePx,
        tier = math.min(5, node.threat + 1),
        opened = false,
        kind = "boss",
    }
    return bossFloorY
end

local function buildVerticalShafts(world, shaftPositions, vaultY)
    local tilePx = world.TILE
    for _, shaftX in ipairs(shaftPositions) do
        local topY = world.surfaceY[shaftX % world.W]
        for tileY = topY, vaultY + 6 do
            WorldGrid.carveRect(world, shaftX - 2, tileY, 5, 1, TILE_ID.EMPTY, 3)
            -- Catwalk every 2 tiles (64px) so reduced jump can always climb out cleanly
            if tileY >= topY and (tileY - topY) % 2 == 0 then
                WorldGrid.placeHorizontalLine(world, shaftX - 1, shaftX + 1, tileY, TILE_ID.CATWALK)
            end
        end
        world.lights[#world.lights + 1] = {
            x = (shaftX + 0.5) * tilePx,
            y = (topY + 1) * tilePx,
            r = 140,
            col = { 0.95, 0.85, 0.45 },
        }
    end
end

local function populateChestsAndSpawns(world, node, rng, midY, bossFloorY, portal1X)
    local tilePx = world.TILE
    for i = 0, 13 do
        local cavernX = (18 + i * 22 + rng:int(-3, 3)) % world.W
        local floorY = midY - 6
        while floorY < 98 and not WorldGrid.isSolid(world, cavernX, floorY) do
            floorY = floorY + 1
        end
        if floorY >= 56 and floorY <= 94 then
            if i % 2 == 0 then
                world.chests[#world.chests + 1] = {
                    id = "m_" .. i,
                    x = (cavernX + 0.5) * tilePx,
                    y = floorY * tilePx,
                    tier = math.min(5, node.threat),
                    opened = false,
                    kind = "supply",
                }
            end
            world.spawnMarkers[#world.spawnMarkers + 1] = {
                x = (cavernX + 0.5) * tilePx,
                y = floorY * tilePx - 10,
                kind = Creatures.pickStandard(rng, true),
            }
        end

        local deepX = (cavernX + 10) % world.W
        if math.abs(WorldGrid.shortestHorizontalDistance(deepX * tilePx, world.bossSpawn.x)) > 16 * tilePx then
            if i % 3 == 0 then
                world.chests[#world.chests + 1] = {
                    id = "d_" .. i,
                    x = (deepX + 0.5) * tilePx,
                    y = bossFloorY * tilePx,
                    tier = math.min(5, node.threat + 1),
                    opened = false,
                    kind = "vault",
                }
            end
            world.spawnMarkers[#world.spawnMarkers + 1] = {
                x = (deepX + 0.5) * tilePx,
                y = bossFloorY * tilePx - 10,
                kind = Creatures.pickStandard(rng, true),
            }
        end
    end

    for i = 0, 11 do
        local enemyX = (36 + i * 25) % world.W
        if math.abs(WorldGrid.shortestHorizontalDistance(enemyX * tilePx, portal1X * tilePx)) > 7 * tilePx then
            local surfaceY = world.surfaceY[enemyX]
            world.spawnMarkers[#world.spawnMarkers + 1] = {
                x = (enemyX + 0.5) * tilePx,
                y = surfaceY * tilePx - 10,
                kind = Creatures.pickStandard(rng, true),
            }
        end
    end
end

local function pickTreeKind(biome, rng)
    local treeSet = biome.treeSet or "oak_pine"
    if treeSet == "oak_pine" then return rng:next() < 0.6 and "treeOak" or "treePine"
    elseif treeSet == "oak_palm" then return rng:next() < 0.55 and "treeOak" or "treePalm"
    elseif treeSet == "palm_oak" then return rng:next() < 0.6 and "treePalm" or "treeOak"
    else return rng:next() < 0.6 and "treePine" or "treeOak" end
end

local function buildSurfaceFlora(world, biome, rng, portal1X, portal2X, shaftPositions)
    local tilePx = world.TILE
    local nextTreeX = 4

    for tileX = 0, world.W - 1 do
        local surfaceY = world.surfaceY[tileX]
        local nearPortal = math.abs(WorldGrid.shortestHorizontalDistance(tileX * tilePx, portal1X * tilePx)) < 7 * tilePx
            or math.abs(WorldGrid.shortestHorizontalDistance(tileX * tilePx, portal2X * tilePx)) < 7 * tilePx

        local nearShaft = false
        for _, shaftX in ipairs(shaftPositions) do
            if math.abs(WorldGrid.shortestHorizontalDistance(tileX * tilePx, shaftX * tilePx)) < 4 * tilePx then
                nearShaft = true
                break
            end
        end

        local spotIsClear = (not nearPortal) and (not nearShaft)
            and WorldGrid.getTile(world, tileX, surfaceY) == TILE_ID.TURF
            and WorldGrid.getTile(world, tileX, surfaceY - 1) == TILE_ID.EMPTY
            and WorldGrid.getTile(world, tileX, surfaceY - 4) ~= TILE_ID.CATWALK

        if spotIsClear then
            local leftY = world.surfaceY[(tileX - 1) % world.W] or surfaceY
            local rightY = world.surfaceY[(tileX + 1) % world.W] or surfaceY
            local isFlat = math.abs(leftY - surfaceY) <= 1 and math.abs(rightY - surfaceY) <= 1

            if tileX >= nextTreeX and isFlat then
                world.decor[#world.decor + 1] = {
                    kind = pickTreeKind(biome, rng),
                    x = (tileX + 0.5) * tilePx,
                    y = surfaceY * tilePx + 2,
                    scale = 1.45 + rng:next() * 0.30,
                    flip = rng:next() < 0.5 and -1 or 1,
                    phase = rng:next() * 6.28,
                }
                nextTreeX = tileX + rng:int(6, 9)
            elseif tileX % 4 == 0 and rng:next() < 0.62 then
                local propKind = rng:pick({ "bush", "bush", "rock1", "rock2", "shrooms" })
                world.decor[#world.decor + 1] = {
                    kind = propKind,
                    x = (tileX + 0.5) * tilePx,
                    y = surfaceY * tilePx + 2,
                    scale = propKind == "shrooms" and 1.6 or (propKind == "bush" and 1.35 or 1.0),
                    flip = rng:next() < 0.5 and -1 or 1,
                    phase = rng:next() * 6.28,
                }
            end
        end
    end
end

function PlanetGenerator.generate(node, assets)
    local rng = Random.new(node.planetSeed)
    local biome = Biomes.LIST[node.biomeIdx] or Biomes.LIST[1]
    local world = createBaseWorld(node, biome)

    buildStarfield(world, rng)
    local phase1, phase2 = buildSurfaceTerrain(world, node, rng)

    local portal1X, portal2X = 24, 184
    local portal1Y = flattenLandingPad(world, portal1X, 5)
    local portal2Y = flattenLandingPad(world, portal2X, 5)
    world.portals[#world.portals + 1] = { id = "surf_1", label = "Surface Landing", x = (portal1X + 0.5) * world.TILE, y = portal1Y * world.TILE, depth = "Surface" }
    world.portals[#world.portals + 1] = { id = "surf_2", label = "Far Side Relay",  x = (portal2X + 0.5) * world.TILE, y = portal2Y * world.TILE, depth = "Surface" }

    local midY = 68
    local vaultY = 112
    local shaftPositions = { 40, 108, 172, 236, 292 }

    buildSurfaceRuins(world, node, rng, portal1X, portal2X)
    buildMidCaverns(world, node, biome, rng, phase1, phase2, midY)
    local bossFloorY = buildDeepVaultAndBossArena(world, node, biome, vaultY)
    buildVerticalShafts(world, shaftPositions, vaultY)
    populateChestsAndSpawns(world, node, rng, midY, bossFloorY, portal1X)
    buildSurfaceFlora(world, biome, rng, portal1X, portal2X, shaftPositions)

    WorldGrid.attachGraphicsCaches(world, assets)
    return world
end

return PlanetGenerator
