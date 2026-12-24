-- =============================================================================
-- PHYSICS COLLISION
-- Moves an entity through the wrapping tile grid with axis-separated AABB
-- collision, restitution (bouncing), one-way catwalks, stairs, and hazards.
-- =============================================================================

local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")

local PhysicsCollision = {}

local TILE_ID = Tiles.ID
local MIN_BOUNCE_SPEED = 45 -- Below this speed, bouncing stops cleanly so items rest.

local function resolveHorizontal(world, entity, dt)
    local tilePx = Constants.TILE_SIZE
    local halfWidth = entity.w * 0.5
    local bounce = entity.restitution or 0
    local hitWall = false

    entity.x = WorldGrid.wrapPixelX(entity.x + entity.vx * dt)

    local leftTile = math.floor((entity.x - halfWidth) / tilePx)
    local rightTile = math.floor((entity.x + halfWidth - 0.01) / tilePx)
    local topTile = math.floor((entity.y - entity.h + 2) / tilePx)
    local bottomTile = math.floor((entity.y - 2) / tilePx)

    if entity.vx > 0 then
        for tileY = topTile, bottomTile do
            if WorldGrid.isSolid(world, rightTile, tileY) then
                entity.x = WorldGrid.wrapPixelX(rightTile * tilePx - halfWidth - 0.01)
                if bounce > 0 and math.abs(entity.vx) > MIN_BOUNCE_SPEED then
                    entity.vx = -entity.vx * bounce
                else
                    entity.vx = 0
                end
                hitWall = true
                break
            end
        end
    elseif entity.vx < 0 then
        for tileY = topTile, bottomTile do
            if WorldGrid.isSolid(world, leftTile, tileY) then
                entity.x = WorldGrid.wrapPixelX((leftTile + 1) * tilePx + halfWidth + 0.01)
                if bounce > 0 and math.abs(entity.vx) > MIN_BOUNCE_SPEED then
                    entity.vx = -entity.vx * bounce
                else
                    entity.vx = 0
                end
                hitWall = true
                break
            end
        end
    end

    return hitWall
end

local function resolveVertical(world, entity, dt, dropThroughPlatforms)
    local tilePx = Constants.TILE_SIZE
    local halfWidth = entity.w * 0.5
    local bounce = entity.restitution or 0
    local previousBottom = entity.y
    local touchedHazard = false

    entity.y = entity.y + entity.vy * dt

    local leftTile = math.floor((entity.x - halfWidth + 2) / tilePx)
    local rightTile = math.floor((entity.x + halfWidth - 2.01) / tilePx)

    if entity.vy >= 0 then
        local bottomTile = math.floor(entity.y / tilePx)
        local prevBottomTile = math.floor((previousBottom - 1) / tilePx)
        for tileX = leftTile, rightTile do
            local tileId = WorldGrid.getTile(world, tileX, bottomTile)
            if Tiles.IS_SOLID[tileId] then
                entity.y = bottomTile * tilePx
                if bounce > 0 and entity.vy > MIN_BOUNCE_SPEED then
                    entity.vy = -entity.vy * bounce
                    entity.vx = (entity.vx or 0) * 0.82
                else
                    entity.vy = 0
                    entity.onGround = true
                end
                break
            elseif tileId == TILE_ID.CATWALK and not dropThroughPlatforms and prevBottomTile < bottomTile then
                entity.y = bottomTile * tilePx
                if bounce > 0 and entity.vy > MIN_BOUNCE_SPEED then
                    entity.vy = -entity.vy * bounce
                    entity.vx = (entity.vx or 0) * 0.82
                else
                    entity.vy = 0
                    entity.onGround = true
                end
                break
            elseif tileId == TILE_ID.HAZARD then
                touchedHazard = true
            end
        end
    else
        local topTile = math.floor((entity.y - entity.h) / tilePx)
        for tileX = leftTile, rightTile do
            if WorldGrid.isSolid(world, tileX, topTile) then
                entity.y = (topTile + 1) * tilePx + entity.h
                if bounce > 0 and math.abs(entity.vy) > MIN_BOUNCE_SPEED then
                    entity.vy = -entity.vy * bounce
                else
                    entity.vy = 0
                end
                break
            end
        end
    end

    return previousBottom, touchedHazard
end

local function resolveStairsAndElevator(world, entity, previousBottom, dropThroughPlatforms)
    local tilePx = Constants.TILE_SIZE

    if not dropThroughPlatforms and entity.vy >= -40 then
        local centerTileX = math.floor(entity.x / tilePx)
        local footTileY = math.floor((entity.y - 2) / tilePx)
        local checkRows = { footTileY - 1, footTileY, math.floor(entity.y / tilePx) }

        for _, stairYTile in ipairs(checkRows) do
            local stairTile = WorldGrid.getTile(world, centerTileX, stairYTile)
            if stairTile == TILE_ID.STAIR_R or stairTile == TILE_ID.STAIR_L then
                local fractionX = math.max(0, math.min(1, (entity.x - centerTileX * tilePx) / tilePx))
                local stairSurfaceY
                if stairTile == TILE_ID.STAIR_R then
                    stairSurfaceY = (stairYTile + 1 - fractionX) * tilePx
                else
                    stairSurfaceY = (stairYTile + fractionX) * tilePx
                end

                if entity.y >= stairSurfaceY - Constants.STAIR_SNAP_BELOW and previousBottom <= stairSurfaceY + Constants.STAIR_SNAP_ABOVE then
                    entity.y = stairSurfaceY
                    entity.vy = 0
                    entity.onGround = true
                    break
                end
            end
        end
    end

    if world.elevator and entity.vy >= 0 then
        local elevator = world.elevator
        local withinX = math.abs(WorldGrid.shortestHorizontalDistance(entity.x, elevator.x)) <= (elevator.w + entity.w) * 0.5 - 2
        if withinX and previousBottom <= elevator.y + 6 and entity.y >= elevator.y then
            entity.y = elevator.y
            entity.vy = 0
            entity.onGround = true
        end
    end
end

function PhysicsCollision.moveAndCollide(world, entity, dt, dropThroughPlatforms)
    entity.onGround = false
    local hitWall = resolveHorizontal(world, entity, dt)
    local previousBottom, touchedHazard = resolveVertical(world, entity, dt, dropThroughPlatforms)
    resolveStairsAndElevator(world, entity, previousBottom, dropThroughPlatforms)
    return touchedHazard, hitWall
end

return PhysicsCollision
