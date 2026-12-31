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

function HubMechanics.updateDoors(world, dt)
    if not world or not world.doors or #world.doors == 0 then
        return
    end
    for _, door in ipairs(world.doors) do
        local targetAnim = door.open and 1 or 0
        local currentAnim = door.anim or 0
        if math.abs(targetAnim - currentAnim) > 0.001 then
            local step = Constants.DOOR_ANIMATION_SPEED * dt
            door.anim = targetAnim > currentAnim and math.min(targetAnim, currentAnim + step) or math.max(targetAnim, currentAnim - step)
        else
            door.anim = targetAnim
        end
    end
end

function HubMechanics.update(world, playerOrPlayers, dt)
    if not world then
        return
    end
    HubMechanics.updateDoors(world, dt)
    if not world.isHub then
        return
    end

    -- Move the Turbolift elevator and carry any standing players with it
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

        local function carryPlayer(p)
            if not p then return end
            local onPlatformX = math.abs(WorldGrid.shortestHorizontalDistance(p.x, elevator.x, world)) <= (elevator.w + (p.w or 24)) * 0.5 - 2
            local onPlatformY = math.abs(p.y - previousY) <= 6
            if onPlatformX and onPlatformY and (p.vy or 0) >= -10 and (p.dropTimer or 0) <= 0 then
                p.y = elevator.y
                p.vy = 0
                p.onGround = true
            end
        end

        if type(playerOrPlayers) == "table" then
            if playerOrPlayers.x ~= nil then
                carryPlayer(playerOrPlayers)
            else
                for i = 1, #playerOrPlayers do
                    local entry = playerOrPlayers[i]
                    carryPlayer(entry and (entry.player or entry) or nil)
                end
            end
        end
    end
end

return HubMechanics
