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

-- Realistic material coefficient of restitution (e in [0, 1]) per tile surface.
-- Soft soil/turf damps bounce; stone/ruin rebounds moderately; steel hull plating rebounds crisply.
Tiles.RESTITUTION = {
    [Tiles.ID.TURF]        = 0.14, -- Grassy topsoil: soft, low bounce
    [Tiles.ID.DIRT]        = 0.10, -- Packed soil/clay: very low bounce
    [Tiles.ID.ROCK]        = 0.34, -- Solid stone: moderate rigid rebound
    [Tiles.ID.RUIN]        = 0.38, -- Ancient carved masonry: firm rebound
    [Tiles.ID.METAL]       = 0.52, -- Reinforced hull plating: crisp metallic rebound
    [Tiles.ID.CATWALK]     = 0.44, -- Steel grating catwalk: springy metallic rebound
    [Tiles.ID.DOOR_CLOSED] = 0.50, -- Armored bulkhead door: crisp metallic rebound
}

Tiles.DEFAULT_RESTITUTION = 0.25

function Tiles.getRestitution(tileId)
    return Tiles.RESTITUTION[tileId] or Tiles.DEFAULT_RESTITUTION
end

return Tiles
