-- =============================================================================
-- TILE CLASS REGISTRY & DEFINITIONS (v0.23.0)
-- Organizes all 32x32 world tiles into clean metatable-based TileDef classes:
--   SolidTile      : blocks movement, bounces/corner-wraps grappling hook
--   PlatformTile   : one-way jump-through, grapple latches on retraction
--   BackgroundTile : non-solid decor / anchor / trunk, optional grapple on retraction
--   FieldTile      : gravity push/pull, updraft thermal vent, or viscous tar
-- Preserves 100% backward compatibility with Tiles.ID, Tiles.IS_SOLID, Tiles.RESTITUTION.
-- =============================================================================

local Constants = require("src.config.constants")

local Tiles = {}

-- Base TileDef class
local TileDef = {}
TileDef.__index = TileDef

function TileDef.new(spec)
    return setmetatable({
        id = spec.id,
        name = spec.name or "Unknown",
        category = spec.category or "background",
        solid = spec.solid == true,
        platform = spec.platform == true,
        hazard = spec.hazard == true,
        stairDir = spec.stairDir or 0, -- +1 STAIR_R, -1 STAIR_L
        restitution = spec.restitution or 0.25,
        friction = spec.friction or 1.0,
        grappleMode = spec.grappleMode, -- "bite", "bounce", "retract", or nil
        -- Field properties (gravity wells, updrafts, tar, mag-rails)
        gravSign = spec.gravSign or 0, -- +1 pull toward tile, -1 push away from tile
        gravAccel = spec.gravAccel or 0,
        updraftSpeed = spec.updraftSpeed or 0,
        viscousDrag = spec.viscousDrag or 0,
        boostAccel = spec.boostAccel or 0,
        -- Breakable structure (Joules to shatter)
        breakEnergy = spec.breakEnergy or 0,
        -- Optional custom atlas slot (128+ for v0.23.0 procedural physics tiles)
        atlasSlot = spec.atlasSlot,
        fallbackColor = spec.fallbackColor,
    }, TileDef)
end

function TileDef:isSolid() return self.solid end
function TileDef:isPlatform() return self.platform end
function TileDef:isField()
    return self.gravSign ~= 0 or self.updraftSpeed ~= 0 or self.viscousDrag ~= 0
end
function TileDef:isBreakable() return self.breakEnergy > 0 end
function TileDef:canGrappleOnImpact() return self.grappleMode == "impact" end
function TileDef:canGrappleOnRetract() return self.grappleMode == "retract" end

-- Subclass constructors for clarity and clean organization
local function SolidTile(spec)
    spec.category = "solid"
    spec.solid = true
    if spec.grappleMode == nil then spec.grappleMode = "bite" end
    return TileDef.new(spec)
end

local function PlatformTile(spec)
    spec.category = "platform"
    spec.solid = false
    spec.platform = true
    if spec.grappleMode == nil then spec.grappleMode = "retract" end
    return TileDef.new(spec)
end

local function BackgroundTile(spec)
    spec.category = "background"
    spec.solid = false
    spec.platform = false
    return TileDef.new(spec)
end

local function FieldTile(spec)
    spec.category = spec.solid and "field_solid" or "field_bg"
    if spec.solid and spec.grappleMode == nil then
        spec.grappleMode = "bite"
    end
    return TileDef.new(spec)
end

Tiles.TileDef = TileDef

Tiles.ID = {
    EMPTY          = 0,
    TURF           = 1,
    DIRT           = 2,
    ROCK           = 3,
    RUIN           = 4,
    METAL          = 5,
    CATWALK        = 6,  -- One-way jump-through platform
    HAZARD         = 7,  -- Magma / acid pool
    CRYSTAL        = 8,  -- Glowing crystal (non-solid)
    PILLAR         = 9,  -- Background support pillar (non-solid, hookable on retract)
    BG_WALL        = 10, -- Background vault wall (non-solid)
    STAIR_R        = 11, -- Diagonal stair going up-right
    STAIR_L        = 12, -- Diagonal stair going up-left
    WINDOW         = 13, -- Station viewport glass (non-solid)
    DOOR_CLOSED    = 14, -- Closed sliding bulkhead door (solid)
    DOOR_OPEN      = 15, -- Open sliding bulkhead door (non-solid)

    -- v0.23.0 Physics & Verticality Tiles (procedural atlas slots 128..139)
    BOUNCY_WALL    = 16, -- Solid, e = 1.0 perfectly elastic bumper wall
    ICE            = 17, -- Solid, ultra-low Coulomb friction
    GRAPPLE_BG     = 18, -- Non-solid background anchor (latches grapple on retraction)
    GRAV_PULL_BG   = 19, -- Non-solid background gravitational attractor field
    GRAV_PUSH_BG   = 20, -- Non-solid background gravitational repulsor field
    GRAV_PULL_WALL = 21, -- Solid wall projecting gravitational pull field
    GRAV_PUSH_WALL = 22, -- Solid wall projecting gravitational push field
    UPDRAFT        = 23, -- Non-solid rising thermal wind vent (supercharges gliders)
    BRITTLE_ROCK   = 24, -- Solid fractured rock; shatters on kinetic impact >= breakEnergy
    MAG_RAIL       = 25, -- Solid tangential magnetic accelerator floor/wall
    TAR            = 26, -- Non-solid viscous tar brake pad (kills bounce & damps speed)
    TREE_TRUNK     = 27, -- Non-solid giant tree trunk (latches grapple on retraction)
}

local ID = Tiles.ID

Tiles.DEFS = {
    [ID.EMPTY]          = BackgroundTile({ id = ID.EMPTY, name = "Empty", restitution = 0 }),
    [ID.TURF]           = SolidTile({ id = ID.TURF, name = "Turf", restitution = 0.14, friction = 1.0 }),
    [ID.DIRT]           = SolidTile({ id = ID.DIRT, name = "Dirt", restitution = 0.10, friction = 1.05 }),
    [ID.ROCK]           = SolidTile({ id = ID.ROCK, name = "Rock", restitution = 0.34, friction = 1.0 }),
    [ID.RUIN]           = SolidTile({ id = ID.RUIN, name = "Ruin", restitution = 0.38, friction = 1.0 }),
    [ID.METAL]          = SolidTile({ id = ID.METAL, name = "Metal", restitution = 0.52, friction = 0.95 }),
    [ID.CATWALK]        = PlatformTile({ id = ID.CATWALK, name = "Catwalk", restitution = 0.44, friction = 1.0, grappleMode = "retract" }),
    [ID.HAZARD]         = BackgroundTile({ id = ID.HAZARD, name = "Hazard", hazard = true, restitution = 0.10 }),
    [ID.CRYSTAL]        = BackgroundTile({ id = ID.CRYSTAL, name = "Crystal", restitution = 0.25 }),
    [ID.PILLAR]         = BackgroundTile({ id = ID.PILLAR, name = "Pillar", restitution = 0.25, grappleMode = "retract" }),
    [ID.BG_WALL]        = BackgroundTile({ id = ID.BG_WALL, name = "BG Wall", restitution = 0.25 }),
    [ID.STAIR_R]        = BackgroundTile({ id = ID.STAIR_R, name = "Stair Right", stairDir = 1, restitution = 0.25 }),
    [ID.STAIR_L]        = BackgroundTile({ id = ID.STAIR_L, name = "Stair Left", stairDir = -1, restitution = 0.25 }),
    [ID.WINDOW]         = BackgroundTile({ id = ID.WINDOW, name = "Window", restitution = 0.25 }),
    [ID.DOOR_CLOSED]    = SolidTile({ id = ID.DOOR_CLOSED, name = "Closed Door", restitution = 0.50, friction = 0.95 }),
    [ID.DOOR_OPEN]      = BackgroundTile({ id = ID.DOOR_OPEN, name = "Open Door", restitution = 0.25 }),

    -- New Physics & Verticality Tiles
    [ID.BOUNCY_WALL]    = SolidTile({
        id = ID.BOUNCY_WALL, name = "Bouncy Wall", restitution = 1.0, friction = 0.9, grappleMode = "bounce",
        atlasSlot = 128, fallbackColor = { 0.22, 0.95, 0.72 },
    }),
    [ID.ICE]            = SolidTile({
        id = ID.ICE, name = "Ice", restitution = 0.28, friction = Constants.ICE_FRICTION_MULT,
        atlasSlot = 129, fallbackColor = { 0.65, 0.92, 1.00 },
    }),
    [ID.GRAPPLE_BG]     = BackgroundTile({
        id = ID.GRAPPLE_BG, name = "Grapple Anchor", restitution = 0.25, grappleMode = "retract",
        atlasSlot = 130, fallbackColor = { 0.95, 0.78, 0.28 },
    }),
    [ID.GRAV_PULL_BG]   = FieldTile({
        id = ID.GRAV_PULL_BG, name = "Gravity Well", solid = false,
        gravSign = 1, gravAccel = Constants.GRAV_BG_ACCEL,
        atlasSlot = 131, fallbackColor = { 0.58, 0.34, 1.00 },
    }),
    [ID.GRAV_PUSH_BG]   = FieldTile({
        id = ID.GRAV_PUSH_BG, name = "Repulsor Field", solid = false,
        gravSign = -1, gravAccel = Constants.GRAV_BG_ACCEL,
        atlasSlot = 132, fallbackColor = { 1.00, 0.42, 0.24 },
    }),
    [ID.GRAV_PULL_WALL] = FieldTile({
        id = ID.GRAV_PULL_WALL, name = "Attractor Wall", solid = true, restitution = 0.35, friction = 1.0,
        gravSign = 1, gravAccel = Constants.GRAV_WALL_ACCEL,
        atlasSlot = 133, fallbackColor = { 0.45, 0.25, 0.92 },
    }),
    [ID.GRAV_PUSH_WALL] = FieldTile({
        id = ID.GRAV_PUSH_WALL, name = "Repulsor Wall", solid = true, restitution = 0.45, friction = 0.9,
        gravSign = -1, gravAccel = Constants.GRAV_WALL_ACCEL,
        atlasSlot = 134, fallbackColor = { 0.96, 0.36, 0.20 },
    }),
    [ID.UPDRAFT]        = FieldTile({
        id = ID.UPDRAFT, name = "Thermal Updraft", solid = false,
        updraftSpeed = Constants.UPDRAFT_WIND_SPEED,
        atlasSlot = 135, fallbackColor = { 0.72, 0.96, 1.00 },
    }),
    [ID.BRITTLE_ROCK]   = SolidTile({
        id = ID.BRITTLE_ROCK, name = "Brittle Rock", restitution = 0.15, friction = 1.0,
        breakEnergy = Constants.BRITTLE_TILE_BREAK_ENERGY,
        atlasSlot = 136, fallbackColor = { 0.62, 0.52, 0.42 },
    }),
    [ID.MAG_RAIL]       = SolidTile({
        id = ID.MAG_RAIL, name = "Mag-Rail", restitution = 0.40, friction = Constants.MAG_RAIL_FRICTION_MULT,
        boostAccel = Constants.MAG_RAIL_BOOST_ACCEL,
        atlasSlot = 137, fallbackColor = { 0.22, 0.80, 1.00 },
    }),
    [ID.TAR]            = FieldTile({
        id = ID.TAR, name = "Viscous Tar", solid = false, restitution = 0.02,
        friction = Constants.TAR_FRICTION_MULT, viscousDrag = Constants.TAR_VISCOUS_DRAG,
        atlasSlot = 138, fallbackColor = { 0.16, 0.12, 0.20 },
    }),
    [ID.TREE_TRUNK]     = BackgroundTile({
        id = ID.TREE_TRUNK, name = "Giant Tree Trunk", restitution = 0.18, grappleMode = "retract",
        atlasSlot = 139, fallbackColor = { 0.46, 0.30, 0.18 },
    }),
}

-- Fast backward-compatible lookup tables auto-populated from Tiles.DEFS
Tiles.IS_SOLID = {}
Tiles.IS_PLATFORM = {}
Tiles.IS_FIELD = {}
Tiles.RESTITUTION = {}
Tiles.FRICTION = {}
Tiles.ATLAS_SLOT = {}
Tiles.DEFAULT_RESTITUTION = 0.25

for tileId, def in pairs(Tiles.DEFS) do
    if def.solid then Tiles.IS_SOLID[tileId] = true end
    if def.platform then Tiles.IS_PLATFORM[tileId] = true end
    if def:isField() then Tiles.IS_FIELD[tileId] = true end
    Tiles.RESTITUTION[tileId] = def.restitution
    Tiles.FRICTION[tileId] = def.friction
    if def.atlasSlot then Tiles.ATLAS_SLOT[tileId] = def.atlasSlot end
end

function Tiles.getDef(tileId)
    return Tiles.DEFS[tileId] or Tiles.DEFS[ID.EMPTY]
end

function Tiles.isSolid(tileId)
    return Tiles.IS_SOLID[tileId] == true
end

function Tiles.isPlatform(tileId)
    return Tiles.IS_PLATFORM[tileId] == true
end

function Tiles.isField(tileId)
    return Tiles.IS_FIELD[tileId] == true
end

function Tiles.getRestitution(tileId)
    return Tiles.RESTITUTION[tileId] or Tiles.DEFAULT_RESTITUTION
end

function Tiles.getFriction(tileId)
    return Tiles.FRICTION[tileId] or 1.0
end

function Tiles.getGrappleMode(tileId)
    local def = Tiles.DEFS[tileId]
    return def and def.grappleMode or nil
end

function Tiles.isBreakable(tileId)
    local def = Tiles.DEFS[tileId]
    return def ~= nil and def.breakEnergy > 0
end

return Tiles
