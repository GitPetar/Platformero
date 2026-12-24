-- Simple counter that gives every generated item a unique ID.
local ItemIds = {}

local nextId = 1

function ItemIds.next()
    nextId = nextId + 1
    return nextId
end

function ItemIds.syncAtLeast(highestSeenId)
    if highestSeenId and highestSeenId > nextId then
        nextId = highestSeenId
    end
end

return ItemIds
