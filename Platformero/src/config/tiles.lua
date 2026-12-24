-- Tile IDs used by planets and Hub stations (each tile is 32x32 pixels).
local Tiles = {}

Tiles.ID = {
    EMPTY       = 0,
    TURF        = 1,
    DIRT        = 2,
    ROCK        = 3,
    RUIN        = 4,
    METAL       = 5,
    CATWALK     = 6,  -- One-way jump-through platform
    HAZARD      = 7,  -- Magma / acid pool
    CRYSTAL     = 8,  -- Glowing crystal (non-solid)
    PILLAR      = 9,  -- Background support pillar (non-solid)
    BG_WALL     = 10, -- Background vault wall (non-solid)
    STAIR_R     = 11, -- Diagonal stair going up-right
    STAIR_L     = 12, -- Diagonal stair going up-left
    WINDOW      = 13, -- Station viewport glass (non-solid)
    DOOR_CLOSED = 14, -- Closed sliding bulkhead door (solid)
    DOOR_OPEN   = 15, -- Open sliding bulkhead door (non-solid)
}

-- Fast lookup table: which tile IDs block movement and catch grappling hooks?
Tiles.IS_SOLID = {
    [Tiles.ID.TURF]        = true,
    [Tiles.ID.DIRT]        = true,
    [Tiles.ID.ROCK]        = true,
    [Tiles.ID.RUIN]        = true,
    [Tiles.ID.METAL]       = true,
    [Tiles.ID.DOOR_CLOSED] = true,
}

return Tiles
