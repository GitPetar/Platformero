-- Hub station moving parts: sliding bulkhead doors and the 3-deck Turbolift elevator.
local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")

local HubMechanics = {}

function HubMechanics.applyDoorTiles(world, door)
    local tileId = door.open and Tiles.ID.DOOR_OPEN or Tiles.ID.DOOR_CLOSED
    for tileY = door.tyTop, door.tyTop + door.h - 1 do
        WorldGrid.setTile(world, door.tx, tileY, tileId)
    end
end

function HubMechanics.toggleDoor(world, door)
    door.open = not door.open
    HubMechanics.applyDoorTiles(world, door)
    return door.open
end

function HubMechanics.findNearestElevatorStop(elevator, playerY)
    local bestIndex = 1
    local bestDistance = math.huge
    for index, stopY in ipairs(elevator.stops) do
        local dist = math.abs(playerY - stopY)
        if dist < bestDistance then
            bestIndex = index
            bestDistance = dist
        end
    end
    return bestIndex, bestDistance
end

function HubMechanics.update(world, player, dt)
    if not world or not world.isHub then
        return
    end

    -- Animate sliding doors smoothly
    for _, door in ipairs(world.doors or {}) do
        local targetAnim = door.open and 1 or 0
        local currentAnim = door.anim or 0
        if math.abs(targetAnim - currentAnim) > 0.001 then
            local step = Constants.DOOR_ANIMATION_SPEED * dt
            door.anim = targetAnim > currentAnim and math.min(targetAnim, currentAnim + step) or math.max(targetAnim, currentAnim - step)
        else
            door.anim = targetAnim
        end
    end

    -- Move the Turbolift elevator and carry the player with it
    local elevator = world.elevator
    if not elevator then
        return
    end

    local targetY = elevator.stops[elevator.stopIdx]
    local previousY = elevator.y
    if math.abs(targetY - elevator.y) > 0.5 then
        local step = Constants.HUB_ELEVATOR_SPEED * dt
        if targetY > elevator.y then
            elevator.y = math.min(targetY, elevator.y + step)
        else
            elevator.y = math.max(targetY, elevator.y - step)
        end

        if player then
            local onPlatformX = math.abs(WorldGrid.shortestHorizontalDistance(player.x, elevator.x)) <= (elevator.w + player.w) * 0.5 - 2
            local onPlatformY = math.abs(player.y - previousY) <= 6
            if onPlatformX and onPlatformY and player.vy >= -10 and (player.dropTimer or 0) <= 0 then
                player.y = elevator.y
                player.vy = 0
                player.onGround = true
            end
        end
    end
end

return HubMechanics
