-- Flat FFI byte grid and horizontal wrapping helpers for planets and Hub stations.
local ffi = require("ffi")
local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")

local WorldGrid = {}

function WorldGrid.newByteGrid(width, height)
    return ffi.new("uint8_t[?]", width * height)
end

function WorldGrid.wrapTileX(tileX, world)
    local w = (world and world.W) or Constants.WORLD_WIDTH_TILES
    if world and world.noWrap then
        if tileX < 0 then return 0 elseif tileX >= w then return w - 1 else return tileX end
    end
    return tileX % w
end

function WorldGrid.wrapPixelX(pixelX, world)
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local pixelW = (world and world.W) and (world.W * tilePx) or Constants.WORLD_WIDTH_PIXELS
    if world and world.noWrap then
        if pixelX < 0 then return 0 elseif pixelX > pixelW then return pixelW else return pixelX end
    end
    return pixelX % pixelW
end

-- Shortest signed horizontal distance from pointB to pointA on a wrapping planet (or direct difference on bounded arenas).
function WorldGrid.shortestHorizontalDistance(pointA, pointB, world)
    if world and world.noWrap then
        return pointA - pointB
    end
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local pixelW = (world and world.W) and (world.W * tilePx) or Constants.WORLD_WIDTH_PIXELS
    local halfW = pixelW * 0.5
    local delta = (pointA - pointB) % pixelW
    if delta > halfW then
        delta = delta - pixelW
    end
    return delta
end

function WorldGrid.getTile(world, tileX, tileY)
    if tileY < 0 then
        return Tiles.ID.EMPTY
    end
    if tileY >= world.H then
        return Tiles.ID.ROCK
    end
    if world.noWrap and (tileX < 0 or tileX >= world.W) then
        return Tiles.ID.ROCK
    end
    local wrappedX = tileX % world.W
    return world.tiles[tileY * world.W + wrappedX]
end

function WorldGrid.setTile(world, tileX, tileY, tileId)
    if tileY < 0 or tileY >= world.H then
        return
    end
    if world.noWrap and (tileX < 0 or tileX >= world.W) then
        return
    end
    local wrappedX = tileX % world.W
    local idx = tileY * world.W + wrappedX
    local oldId = world.tiles[idx]
    world.tiles[idx] = tileId
    if oldId == Tiles.ID.GRAV_PULL_WALL or oldId == Tiles.ID.GRAV_PUSH_WALL
        or tileId == Tiles.ID.GRAV_PULL_WALL or tileId == Tiles.ID.GRAV_PUSH_WALL then
        world._gravWallGroups = nil
    end
end

function WorldGrid.getBackground(world, tileX, tileY)
    if tileY < 0 or tileY >= world.H then
        return 0
    end
    if world.noWrap and (tileX < 0 or tileX >= world.W) then
        return 0
    end
    local wrappedX = tileX % world.W
    return world.bg[tileY * world.W + wrappedX]
end

function WorldGrid.setBackground(world, tileX, tileY, bgValue)
    if tileY < 0 or tileY >= world.H then
        return
    end
    if world.noWrap and (tileX < 0 or tileX >= world.W) then
        return
    end
    local wrappedX = tileX % world.W
    world.bg[tileY * world.W + wrappedX] = bgValue
end

function WorldGrid.isSolid(world, tileX, tileY)
    return Tiles.IS_SOLID[WorldGrid.getTile(world, tileX, tileY)] == true
end

function WorldGrid.isPlatform(world, tileX, tileY)
    return WorldGrid.getTile(world, tileX, tileY) == Tiles.ID.CATWALK
end

function WorldGrid.isHazard(world, tileX, tileY)
    return WorldGrid.getTile(world, tileX, tileY) == Tiles.ID.HAZARD
end

function WorldGrid.getTileDef(world, tileX, tileY)
    return Tiles.getDef(WorldGrid.getTile(world, tileX, tileY))
end

function WorldGrid.getGrappleMode(world, tileX, tileY)
    return Tiles.getGrappleMode(WorldGrid.getTile(world, tileX, tileY))
end

function WorldGrid.getFrictionAt(world, pixelX, pixelY)
    local tilePx = Constants.TILE_SIZE
    local tx = math.floor(pixelX / tilePx)
    local ty = math.floor((pixelY + 1) / tilePx)
    return Tiles.getFriction(WorldGrid.getTile(world, tx, ty))
end

function WorldGrid.carveRect(world, startX, startY, rectWidth, rectHeight, tileId, bgValue)
    for y = startY, startY + rectHeight - 1 do
        for x = startX, startX + rectWidth - 1 do
            WorldGrid.setTile(world, x, y, tileId or Tiles.ID.EMPTY)
            if bgValue then
                WorldGrid.setBackground(world, x, y, bgValue)
            end
        end
    end
end

function WorldGrid.placeHorizontalLine(world, startX, endX, tileY, tileId)
    for x = startX, endX do
        WorldGrid.setTile(world, x, tileY, tileId)
    end
end

function WorldGrid.attachGraphicsCaches(world, assets)
    if love.graphics and assets and assets.tiles then
        world.spriteBatch = love.graphics.newSpriteBatch(assets.tiles, Constants.SPRITE_BATCH_CAPACITY, "dynamic")
        world.lightCanvas = love.graphics.newCanvas(320, 180)
    end
end

return WorldGrid
