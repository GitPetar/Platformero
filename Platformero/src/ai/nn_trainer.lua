-- =============================================================================
-- SIMPLE GUIDE TO THIS FILE (src/ai/nn_trainer.lua):
--   Think of this file as the UNIVERSAL GYM where neural creatures train to
--   adapt to ANY environment and ANY creature body.
--   1. buildArenaWorld: Generates 8 distinct procedural arena archetypes
--      (frontier hills, subterranean cavern, canopy forest, sky archipelago,
--      cryo/mag rink, ricochet pinball, gravity anomaly, vertical shaft) with
--      randomized planet levels (1..25) and gravity (0.50G..1.55G).
--   2. spawnArenaFighter: Spawns Raiders (humanoids + gun/laser/armor/glider/
--      grapple), Stalkers (fast melee pouncers), or Flying Probes (0G hover).
--   3. stepBoutTick: Runs 1/30s of EXACT Platformero physics (curved bullets
--      in gravity fields, ricochets, shattering brittle rock, floating platforms,
--      body collisions, head-stomps, wall-kicks, 2D grapple swings, crits, and
--      Stalker bites) — shared bit-for-bit by headless training & Watch Lab.
--   4. runGeneration: Antithetic OpenAI ES across CRN arenas, PFSP Stage 3
--      League Self-Play, 8-biome held-out OOD validation, auto-annealing
--      S-tier rewards, and v2 checkpointing.
-- =============================================================================
-- UNIVERSAL ADAPTIVE NEURAL TRAINER & WATCH LAB (src/ai/nn_trainer.lua — v0.27.0)
-- Modes:
--   - `love . --train`              : Headless training indefinitely (no window!)
--   - `love . --train-gens=N`       : Headless training for N generations & exit
--   - `love . --watch`              : Live visual Evolution Lab (SPACE, 1/2/3, B, V, R, S)
--   - In-game `[F8]`                : Toggle loaded neural brain on campaign creatures
-- =============================================================================

local ffi = require("ffi")
local Constants = require("src.config.constants")
local WeaponComponents = require("src.config.weapon_components")
local Creatures = require("src.config.creatures")
local Formulas = require("src.config.formulas")
local Tiles = require("src.config.tiles")
local Factions = require("src.config.factions")
local Random = require("src.core.random")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local FloatingPlatforms = require("src.world.floating_platforms")
local NavGraph = require("src.world.nav_graph")
local CreatureMod = require("src.entities.creature")
local ItemFactory = require("src.items.item_factory")
local ItemsData = require("src.config.items_data")
local AIPerception = require("src.entities.ai_perception")
local AIBrain = require("src.entities.ai_brain")
local AIController = require("src.entities.ai_controller")
local NNEngine = require("src.ai.nn_engine")
local NNSensors = require("src.ai.nn_sensors")

local NNTrainer = {}

NNTrainer.ARENA_ARCHETYPES = {
    "frontier_hills",
    "subterranean_cavern",
    "canopy_forest",
    "sky_archipelago",
    "cryo_mag_rink",
    "ricochet_pinball",
    "gravity_anomaly",
    "vertical_shaft",
}

local ARCHETYPE_SHORT = {
    frontier_hills = "HILLS",
    subterranean_cavern = "CAVERN",
    canopy_forest = "CANOPY",
    sky_archipelago = "SKY ISLES",
    cryo_mag_rink = "ICE/MAG",
    ricochet_pinball = "RICOCHET",
    gravity_anomaly = "GRAV LAB",
    vertical_shaft = "SHAFT",
}

-- Loaded policy used during live campaign play when toggled via [F8]
NNTrainer.campaignBundle = nil
NNTrainer.campaignWeights = nil
NNTrainer.campaignMeta = nil
NNTrainer.campaignEnabled = false

local SCHEMA_META = {
    inNames = NNSensors.INPUT_CHANNELS,
    outNames = NNSensors.OUTPUT_CHANNELS,
}

function NNTrainer.reloadCampaignPolicy()
    local okB, NNComponentBundle = pcall(require, "src.ai.nn_component_bundle")
    local loadedAny = false
    if okB and NNComponentBundle then
        local b, bMeta = NNComponentBundle.load()
        if b then
            NNTrainer.campaignBundle = b
            NNTrainer.campaignMeta = bMeta or { version = 3 }
            loadedAny = true
        end
    end
    local w, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    if w then
        NNTrainer.campaignWeights = w
        if not loadedAny then
            NNTrainer.campaignMeta = meta or { gen = 0, stage = 1 }
        end
        loadedAny = true
    end
    return loadedAny, NNTrainer.campaignMeta
end

function NNTrainer.hasCampaignPolicy()
    return (NNTrainer.campaignBundle ~= nil) or (NNTrainer.campaignWeights ~= nil)
end

-- Shared coiled ballistic pounce controller for neural-driven melee creatures (Stalker).
function NNTrainer.stepNeuralStalkerPounce(actor, cmd, dt)
    local isMelee = (actor.aiBehavior == "melee_leap" or actor.kind == "stalker")
    if not isMelee or actor.flying then return end
    actor.pounceCd = math.max(0, (actor.pounceCd or 0) - dt)
    if (actor.pounceWindup or 0) > 0 then
        actor.pounceWindup = actor.pounceWindup - dt
        if actor.pounceWindup <= 0 then
            actor.pounceWindup = 0
            actor.pounceCd = Constants.AI_POUNCE_COOLDOWN
            local jv = actor.jumpVel or Constants.JUMP_SPEED_BASE
            local maxLeap = (actor.speed or Constants.WALK_SPEED_BASE) * 1.45
            actor.vx = math.cos(actor.aimAngle or 0) * maxLeap
            actor.vy = math.min(-jv * 0.65, math.sin(actor.aimAngle or 0) * jv * 1.25 - jv * 0.35)
            actor.onGround = false
        end
    elseif actor.onGround and (cmd.crouch or cmd.fire) and actor.pounceCd <= 0 then
        actor.pounceWindup = Constants.AI_POUNCE_WINDUP
    end
end

-- =============================================================================
-- 8-ARCHETYPE PROCEDURAL DOMAIN-RANDOMIZED ARENA GENERATOR
-- =============================================================================
local function fillRect(world, x0, y0, x1, y1, tid)
    for ty = math.max(0, y0), math.min(world.H - 1, y1) do
        for tx = math.max(0, x0), math.min(world.W - 1, x1) do
            WorldGrid.setTile(world, tx, ty, tid)
        end
    end
end

local function makeBaseArena(rng, archetype, forceLevel, forceGravMult)
    local W, H = 58, 28
    local tilePx = Constants.TILE_SIZE
    local planetLevel = forceLevel or rng:int(Constants.NN_ARENA_MIN_LEVEL, Constants.NN_ARENA_MAX_LEVEL)
    local gravMult = forceGravMult
    if not gravMult then
        if rng:next() < Constants.NN_GRAV_DEFAULT_PROB then
            gravMult = 1.0
        else
            gravMult = Constants.NN_GRAV_MIN_MULT + rng:next() * (Constants.NN_GRAV_MAX_MULT - Constants.NN_GRAV_MIN_MULT)
        end
    end
    local world = {
        W = W,
        H = H,
        TILE = tilePx,
        noWrap = true,
        archetype = archetype,
        planetLevel = planetLevel,
        planetLevelScale = math.pow(2, math.max(0, planetLevel - 1) / 10),
        gravity = Constants.GRAVITY * gravMult,
        gravityMult = gravMult,
        tiles = WorldGrid.newByteGrid(W, H),
        bg = WorldGrid.newByteGrid(W, H),
        floatingPlatforms = {},
        node = { threat = planetLevel },
    }
    -- Solid bedrock, top ceiling boundary (prevents 0G drones leaving arena), and side walls
    fillRect(world, 0, H - 2, W - 1, H - 1, Tiles.ID.ROCK)
    fillRect(world, 0, 0, W - 1, 0, Tiles.ID.ROCK)
    fillRect(world, 0, 0, 1, H - 1, Tiles.ID.ROCK)
    fillRect(world, W - 2, 0, W - 1, H - 1, Tiles.ID.ROCK)
    return world
end

local function findSafeFloorY(world, tx, fallbackY)
    for ty = 3, world.H - 3 do
        local tid = WorldGrid.getTile(world, tx, ty)
        if (Tiles.IS_SOLID[tid] or tid == Tiles.ID.CATWALK)
            and not WorldGrid.isSolid(world, tx, ty - 1)
            and not WorldGrid.isSolid(world, tx, ty - 2) then
            return ty
        end
    end
    return fallbackY
end

local function pickSafeSpawn(world, rng, minTx, maxTx, surfaceY, fallbackY)
    local tilePx = world.TILE
    for _ = 1, 24 do
        local tx = rng:int(minTx, maxTx)
        local sy = surfaceY and surfaceY[tx] or findSafeFloorY(world, tx, fallbackY)
        if sy and sy >= 5 and sy < world.H - 3
            and WorldGrid.getTile(world, tx, sy) ~= Tiles.ID.HAZARD
            and WorldGrid.getTile(world, tx, sy - 1) ~= Tiles.ID.HAZARD
            and not WorldGrid.isSolid(world, tx, sy - 1)
            and not WorldGrid.isSolid(world, tx, sy - 2) then
            return tx * tilePx + tilePx * 0.5, sy * tilePx
        end
    end
    local ftx = math.floor((minTx + maxTx) * 0.5)
    local fsy = surfaceY and surfaceY[ftx] or fallbackY
    return ftx * tilePx + tilePx * 0.5, math.min(world.H - 3, fsy or 20) * tilePx
end

local function addFloatingPlat(world, xTile, yTile, wPx)
    world.floatingPlatforms[#world.floatingPlatforms + 1] = FloatingPlatforms.new({
        x = xTile * world.TILE,
        y = yTile * world.TILE,
        w = wPx or Constants.FLOAT_PLAT_WIDTH,
        h = Constants.FLOAT_PLAT_HEIGHT,
        levelScale = world.planetLevelScale,
    })
end

function NNTrainer.buildArenaWorld(seed, forceSide, archetypeOverride, forceLevel, forceGravMult)
    local rng = Random.new(seed or 1337)
    local archetype = archetypeOverride or rng:pick(NNTrainer.ARENA_ARCHETYPES)
    local world = makeBaseArena(rng, archetype, forceLevel, forceGravMult)
    local W, H = world.W, world.H
    local surfaceY = {}

    if archetype == "frontier_hills" then
        local baseSurf = rng:int(19, 21)
        local amp1, amp2 = rng:next() * 2.5, rng:next() * 1.4
        local p1, p2 = rng:next() * math.pi * 2, rng:next() * math.pi * 2
        local f1, f2 = 0.12 + rng:next() * 0.14, 0.25 + rng:next() * 0.18
        for tx = 2, W - 3 do
            local sy = math.max(15, math.min(H - 5, math.floor(baseSurf + math.sin(tx * f1 + p1) * amp1 + math.cos(tx * f2 + p2) * amp2 + 0.5)))
            surfaceY[tx] = sy
            WorldGrid.setTile(world, tx, sy, Tiles.ID.TURF)
            fillRect(world, tx, sy + 1, tx, H - 3, Tiles.ID.DIRT)
        end
        -- Keep hazard pits in the central contested zone (23..30) away from spawn margins
        local px = rng:int(23, 30)
        local pw = rng:int(2, 3)
        for tx = px, px + pw - 1 do
            fillRect(world, tx, surfaceY[tx], tx, H - 4, Tiles.ID.EMPTY)
            WorldGrid.setTile(world, tx, H - 3, Tiles.ID.HAZARD)
            surfaceY[tx] = H - 3
        end
        for _ = 1, rng:int(1, 3) do
            local px = rng:int(10, W - 12)
            local sy = surfaceY[px]
            if sy < H - 3 then fillRect(world, px, sy - rng:int(1, 2), px, sy - 1, Tiles.ID.ROCK) end
        end
        for _ = 1, rng:int(2, 3) do
            local bx, bw, by = rng:int(8, W - 18), rng:int(5, 9), rng:int(10, 15)
            fillRect(world, bx, by, bx + bw - 1, by, Tiles.ID.CATWALK)
            if rng:next() < 0.6 then WorldGrid.setTile(world, bx + math.floor(bw * 0.5), by - 3, Tiles.ID.GRAPPLE_BG) end
        end
        addFloatingPlat(world, rng:int(14, W - 14), rng:int(9, 13))

    elseif archetype == "subterranean_cavern" then
        -- Enclosed ceiling punishes blind jumping & rewards crouching + ceiling-grapple swings
        fillRect(world, 2, 0, W - 3, rng:int(6, 8), Tiles.ID.ROCK)
        local floorBase = rng:int(21, 23)
        for tx = 2, W - 3 do
            local sy = math.max(18, math.min(H - 4, floorBase + math.floor(math.sin(tx * 0.18 + rng:next() * 0.2) * 1.5)))
            surfaceY[tx] = sy
            WorldGrid.setTile(world, tx, sy, Tiles.ID.ROCK)
            fillRect(world, tx, sy + 1, tx, H - 3, Tiles.ID.ROCK)
        end
        -- Low overhang crouch tunnel in center + brittle rock barricade
        local mid = math.floor(W * 0.5)
        fillRect(world, mid - 5, floorBase - 3, mid + 5, floorBase - 2, Tiles.ID.RUIN)
        fillRect(world, mid + 8, floorBase - 3, mid + 8, floorBase - 1, Tiles.ID.BRITTLE_ROCK)
        fillRect(world, mid - 9, floorBase - 3, mid - 9, floorBase - 1, Tiles.ID.BRITTLE_ROCK)
        -- Overhead grapple rail across cavern ceiling
        for tx = 8, W - 10, 5 do
            WorldGrid.setTile(world, tx, 10, Tiles.ID.GRAPPLE_BG)
        end
        -- Hazard crystal pools along outer cavern pockets
        for _, hx in ipairs({ 15, W - 18 }) do
            fillRect(world, hx, H - 3, hx + 2, H - 3, Tiles.ID.HAZARD)
            surfaceY[hx] = H - 3; surfaceY[hx + 1] = H - 3; surfaceY[hx + 2] = H - 3
        end
        fillRect(world, 10, 14, 18, 14, Tiles.ID.CATWALK)
        fillRect(world, W - 19, 14, W - 11, 14, Tiles.ID.CATWALK)

    elseif archetype == "canopy_forest" then
        -- Towering Giant Trees + alternating catwalk boughs over hazard floor
        fillRect(world, 2, H - 3, W - 3, H - 3, Tiles.ID.HAZARD)
        for tx = 2, W - 3 do surfaceY[tx] = H - 3 end
        -- Safe starting ledges inside 1920x1080 sightline
        fillRect(world, 6, 21, 16, 25, Tiles.ID.TURF)
        fillRect(world, W - 17, 21, W - 7, 25, Tiles.ID.TURF)
        for tx = 6, 16 do surfaceY[tx] = 21 end
        for tx = W - 17, W - 7 do surfaceY[tx] = 21 end
        -- 3 Giant Trees across the arena
        local treeXs = { 21, 29, 37 }
        for idx, ttx in ipairs(treeXs) do
            local topY = rng:int(7, 10)
            fillRect(world, ttx, topY, ttx + 1, H - 3, Tiles.ID.TREE_TRUNK)
            for by = topY, 21, 4 do
                local side = (((by + idx) % 8) < 4) and -1 or 1
                local bx0 = side < 0 and (ttx - 4) or (ttx + 1)
                fillRect(world, bx0, by, bx0 + 4, by, Tiles.ID.CATWALK)
                WorldGrid.setTile(world, bx0 + 2, math.max(4, by - 3), Tiles.ID.GRAPPLE_BG)
            end
        end
        addFloatingPlat(world, 23, 13, 96)
        addFloatingPlat(world, 35, 13, 96)

    elseif archetype == "sky_archipelago" then
        -- Sky islands suspended over hazard abyss bridged by FloatingPlatforms & UPDRAFT vents
        fillRect(world, 2, H - 3, W - 3, H - 3, Tiles.ID.HAZARD)
        for tx = 2, W - 3 do surfaceY[tx] = H - 3 end
        local islands = { { 9, 18, 19 }, { 24, 33, rng:int(16, 18) }, { 39, 48, 19 } }
        for _, isl in ipairs(islands) do
            fillRect(world, isl[1], isl[3], isl[2], isl[3], Tiles.ID.TURF)
            fillRect(world, isl[1] + 1, isl[3] + 1, isl[2] - 1, isl[3] + 2, Tiles.ID.DIRT)
            for tx = isl[1], isl[2] do surfaceY[tx] = isl[3] end
        end
        -- Thermal updraft chimneys boosting gliders between islands
        for _, ux in ipairs({ 20, 36 }) do
            fillRect(world, ux, 8, ux + 2, H - 4, Tiles.ID.UPDRAFT)
        end
        addFloatingPlat(world, 21, 17, 96)
        addFloatingPlat(world, 36, 17, 96)
        addFloatingPlat(world, 29, 11, 112)
        for gx = 15, 43, 7 do WorldGrid.setTile(world, gx, 7, Tiles.ID.GRAPPLE_BG) end

    elseif archetype == "cryo_mag_rink" then
        -- Ultra-low-friction ICE + high-speed MAG_RAIL + TAR arrestor pads + BRITTLE_ROCK walls
        local fy = 22
        for tx = 2, W - 3 do
            surfaceY[tx] = fy
            fillRect(world, tx, fy + 1, tx, H - 3, Tiles.ID.ROCK)
            local tid = Tiles.ID.ICE
            if (tx >= 18 and tx <= 25) or (tx >= 32 and tx <= 39) then
                tid = Tiles.ID.MAG_RAIL
            elseif tx >= 26 and tx <= 31 then
                tid = Tiles.ID.ICE
            end
            WorldGrid.setTile(world, tx, fy, tid)
        end
        -- Viscous TAR crash pads near edges
        fillRect(world, 6, fy - 1, 9, fy - 1, Tiles.ID.TAR)
        fillRect(world, W - 10, fy - 1, W - 7, fy - 1, Tiles.ID.TAR)
        -- Brittle rock bunker walls
        fillRect(world, 21, fy - 4, 21, fy - 1, Tiles.ID.BRITTLE_ROCK)
        fillRect(world, 36, fy - 4, 36, fy - 1, Tiles.ID.BRITTLE_ROCK)
        fillRect(world, 24, 15, 33, 15, Tiles.ID.CATWALK)
        fillRect(world, 10, 17, 17, 17, Tiles.ID.ICE)
        fillRect(world, W - 18, 17, W - 11, 17, Tiles.ID.ICE)

    elseif archetype == "ricochet_pinball" then
        -- Perfectly elastic BOUNCY_WALL (e=1.0) chamber for bank-shot ricochets & super-bounces
        local fy = 22
        for tx = 2, W - 3 do
            surfaceY[tx] = fy
            WorldGrid.setTile(world, tx, fy, (tx % 5 < 3) and Tiles.ID.BOUNCY_WALL or Tiles.ID.METAL)
            fillRect(world, tx, fy + 1, tx, H - 3, Tiles.ID.METAL)
        end
        -- Bumper towers & elastic ceiling reflectors
        fillRect(world, 18, 15, 18, 20, Tiles.ID.BOUNCY_WALL)
        fillRect(world, 39, 15, 39, 20, Tiles.ID.BOUNCY_WALL)
        fillRect(world, 25, 10, 32, 10, Tiles.ID.BOUNCY_WALL)
        fillRect(world, 10, 11, 16, 11, Tiles.ID.BOUNCY_WALL)
        fillRect(world, 41, 11, 47, 11, Tiles.ID.BOUNCY_WALL)
        fillRect(world, 24, 17, 33, 17, Tiles.ID.CATWALK)
        WorldGrid.setTile(world, 28, 13, Tiles.ID.GRAPPLE_BG)

    elseif archetype == "gravity_anomaly" then
        -- Curved-bullet gravity wells & repulsor walls forcing online force adaptation
        local fy = 22
        for tx = 2, W - 3 do
            surfaceY[tx] = fy
            WorldGrid.setTile(world, tx, fy, Tiles.ID.RUIN)
            fillRect(world, tx, fy + 1, tx, H - 3, Tiles.ID.ROCK)
        end
        local pullX = rng:int(21, 25)
        local pushX = rng:int(32, 36)
        WorldGrid.setTile(world, pullX, 15, Tiles.ID.GRAV_PULL_BG)
        WorldGrid.setTile(world, pushX, 15, Tiles.ID.GRAV_PUSH_BG)
        fillRect(world, 28, 14, 29, 17, (rng:next() < 0.5) and Tiles.ID.GRAV_PULL_WALL or Tiles.ID.GRAV_PUSH_WALL)
        WorldGrid.setTile(world, 14, 16, Tiles.ID.GRAV_PUSH_BG)
        WorldGrid.setTile(world, 43, 16, Tiles.ID.GRAV_PULL_BG)
        fillRect(world, 9, 17, 17, 17, Tiles.ID.CATWALK)
        fillRect(world, 40, 17, 48, 17, Tiles.ID.CATWALK)
        fillRect(world, 23, 10, 34, 10, Tiles.ID.CATWALK)
        WorldGrid.setTile(world, 28, 7, Tiles.ID.GRAPPLE_BG)

    else -- "vertical_shaft"
        -- Multi-deck vertical canyon with staggered catwalks, TAR crash pad & grapple hooks
        local fy = 24
        for tx = 2, W - 3 do
            surfaceY[tx] = fy
            WorldGrid.setTile(world, tx, fy, Tiles.ID.METAL)
            fillRect(world, tx, fy + 1, tx, H - 3, Tiles.ID.ROCK)
        end
        fillRect(world, 24, fy - 1, 33, fy - 1, Tiles.ID.TAR)
        local tiers = { 20, 16, 12, 8 }
        for idx, ty in ipairs(tiers) do
            if idx % 2 == 1 then
                fillRect(world, 4, ty, 20, ty, Tiles.ID.CATWALK)
                fillRect(world, 37, ty, 53, ty, Tiles.ID.CATWALK)
            else
                fillRect(world, 18, ty, 39, ty, Tiles.ID.CATWALK)
            end
            WorldGrid.setTile(world, 28, ty - 2, Tiles.ID.GRAPPLE_BG)
        end
        fillRect(world, 12, 18, 12, 19, Tiles.ID.ROCK)
        fillRect(world, 45, 18, 45, 19, Tiles.ID.ROCK)
        addFloatingPlat(world, 28, 18, 96)
    end

    -- Spawn points guaranteed strictly inside 1920x1080 sightline (416..928 px apart <= 960 px)
    local ax, ay = pickSafeSpawn(world, rng, 12, 21, surfaceY, 20)
    local bx, by = pickSafeSpawn(world, rng, 34, 41, surfaceY, 20)
    local swapSides = (forceSide == -1) or (forceSide == nil and rng:next() < 0.5)
    if swapSides then
        ax, ay, bx, by = bx, by, ax, ay
    end
    world.spawnA = { x = ax, y = ay }
    world.spawnB = { x = bx, y = by }
    world.navGraph = NavGraph.build(world)
    return world
end

local function randomStatTokens(level, rng)
    local stats = { vit = 0, bat = 0, str = 0, acc = 0 }
    local keys = { "vit", "bat", "str", "acc" }
    for _ = 1, math.max(0, (level or 1) - 1) do
        local k = rng:pick(keys)
        stats[k] = stats[k] + 1
    end
    return stats
end

local function pickMorphology(rng, override)
    if override then return override end
    local r = rng:next()
    if r < 0.42 then return "raider"
    elseif r < 0.58 then return "stalker"
    elseif r < 0.72 then return "drone"
    elseif r < 0.86 then return "bomber_probe"
    else return "guard" end
end

local function spawnArenaFighter(world, x, y, faction, seed, withGear, morphOverride)
    local rng = Random.new(seed or 99)
    local level = (world and world.planetLevel) or 1
    local morph = pickMorphology(rng, morphOverride)
    local isGuardMorph = (morph == "guard")
    local isHybrid = (morph == "hybrid")
    local def
    local isFlying, isMelee, isBomber, isGeared
    local stats = randomStatTokens(level, rng)

    if isGuardMorph then
        def = Creatures.get("guard")
        isBomber = false; isFlying = false; isMelee = false; isGeared = true
    elseif isHybrid then
        -- Procedural synthetic creature (simulates future unannounced species & bred hybrids!)
        isFlying = (rng:next() < 0.24)
        isBomber = isFlying and (rng:next() < 0.25)
        isMelee = (not isFlying) and (rng:next() < 0.28)
        isGeared = (not isMelee) and (not isBomber) and (rng:next() < 0.55)
        local bodyW = rng:int(18, 42)
        local bodyH = isFlying and rng:int(18, 34) or rng:int(24, 62)
        def = {
            displayName = "Hybrid",
            creatureClass = isGeared and "geared" or "gearless",
            aiBehavior = isBomber and "flying_bomber" or (isFlying and "flying_ranged" or (isMelee and "melee_leap" or "ranged_kite")),
            hpMult = 0.65 + rng:next() * 0.80,
            massMult = 0.55 + rng:next() * 1.05,
            chargeMult = 0.80 + rng:next() * 0.60,
            attackMult = 0.85 + rng:next() * 0.45,
            walkSpeedMult = 0.75 + rng:next() * 0.60,
            jumpSpeedMult = isFlying and 0 or (0.80 + rng:next() * 0.50),
            groundAccelMult = 0.75 + rng:next() * 0.60,
            w = bodyW,
            h = bodyH,
            pellets = rng:int(1, 3),
            shootCd = (isMelee or isBomber) and 0 or (0.85 + rng:next() * 0.85),
            gravityScale = isFlying and 1.0 or (0.70 + rng:next() * 0.55),
        }
    else
        def = Creatures.get(morph)
        isBomber = (def.aiBehavior == "flying_bomber")
        isFlying = (def.aiBehavior == "flying_ranged" or isBomber)
        isMelee = (def.aiBehavior == "melee_leap")
        isGeared = (def.creatureClass == "geared")
    end
    local spawnY = isFlying and math.max(120, y - 96) or y

    local fighter
    if isGeared then
        fighter = CreatureMod.GearedCreature.new({
            x = x, y = spawnY, vx = 0, vy = 0,
            w = def.w or 24, h = def.h or Constants.HUMANOID_STANDING_HEIGHT,
            standingHeight = def.h or Constants.HUMANOID_STANDING_HEIGHT,
            tags = { humanoid = true, canWalk = true, canJump = true, canFly = false, canCrouch = true },
            level = level,
            stats = stats,
            faction = faction,
            baseHP = Constants.HP_BASE * (def.hpMult or 1.0),
            baseMass = Constants.MASS_BASE * (def.massMult or 1.0),
            baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0),
            baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0),
            baseJumpSpeed = Constants.JUMP_SPEED_BASE * (def.jumpSpeedMult or 1.0),
            groundAccelMult = def.groundAccelMult or 1.0,
            gravityScale = def.gravityScale or 1.0,
            restitution = Constants.BODY_RESTITUTION,
            brain = AIBrain.new(morph),
        })
        local wpnSub = ItemsData.RANGED_TYPES[rng:int(1, #ItemsData.RANGED_TYPES)].sub
        fighter.weapon = ItemFactory.makeWeapon(rng:int(1, 999999), 1, 1.0, false, "ranged", wpnSub, level)
        if rng:next() < 0.85 then
            fighter.armor = ItemFactory.makeArmor(rng:int(1, 999999), 1, 1.0, nil, level)
        end
        if withGear then
            if rng:next() < 0.55 then
                fighter.pack = ItemFactory.makePack(rng:int(1, 999999), 1, 1.0, false, "glider", level)
            end
            if rng:next() < 0.65 then
                fighter.grapple = ItemFactory.makeGrappleHook(rng:int(1, 999999), 1, 1.0, false, nil, level)
            end
        end
    else
        fighter = CreatureMod.GearlessCreature.new({
            x = x, y = spawnY, vx = 0, vy = 0,
            w = def.w or 30, h = def.h or 28,
            tags = { humanoid = false, canWalk = not isFlying, canJump = not isFlying, canFly = isFlying, canCrouch = false },
            level = level,
            stats = stats,
            faction = faction,
            baseHP = Constants.HP_BASE * (def.hpMult or 1.0),
            baseMass = Constants.MASS_BASE * (def.massMult or 1.0),
            baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0),
            baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0),
            baseJumpSpeed = Constants.JUMP_SPEED_BASE * ((def.jumpSpeedMult ~= nil) and def.jumpSpeedMult or 1.0),
            groundAccelMult = def.groundAccelMult or 1.0,
            baseAttackEnergy = Constants.WEAPON_CHARGE_PER_SEC * (def.attackMult or 1.0),
            baseAttackInterval = Constants.TARGET_HIT_INTERVAL,
            gravityScale = 1.0,
            restitution = Constants.BODY_RESTITUTION,
            brain = AIBrain.new(morph),
        })
    end

    fighter.kind = morph
    fighter.name = def.displayName or morph
    fighter.aiBehavior = def.aiBehavior or "ranged_kite"
    fighter.flying = isFlying
    if isFlying then
        fighter.maxFuel = Constants.FLY_FUEL_MAX
        fighter.fuel = Constants.FLY_FUEL_MAX
        fighter.refueling = false
        fighter.thrustX = 0
        fighter.thrustY = 0
    end
    fighter.pellets = math.max(1, def.pellets or 1)
    fighter.baseShootCd = def.shootCd or (isMelee and 0 or Constants.TARGET_HIT_INTERVAL)
    fighter:recalculateStats()
    -- Ensure geared fighters always equip a weapon their suit Charge pool can actually fire
    if fighter.weapon and not fighter.weapon.continuous and (fighter.weapon.energy or 0) > fighter.maxEnergy * 0.85 then
        local wpnSub = fighter.weapon.sub or "gun"
        for attempt = 1, 16 do
            local cand = ItemFactory.makeWeapon(rng:int(1, 999999) + attempt * 31, 1, 1.0, false, "ranged", wpnSub, level)
            if (cand.energy or 0) <= fighter.maxEnergy * 0.85 then
                fighter.weapon = cand
                break
            end
        end
        if (fighter.weapon.energy or 0) > fighter.maxEnergy * 0.85 then
            -- Match battery stat or cap shot cost cleanly via real weapon tier so high-level fights stay active
            fighter.weapon = ItemFactory.makeWeapon(rng:int(1, 999999) + 777, 1, 1.0, false, "ranged", wpnSub, math.max(1, math.floor(level * 0.5)))
        end
        fighter:recalculateStats()
    end
    fighter.hp = fighter.maxHP
    fighter.energy = fighter.maxEnergy
    fighter.onGround = not isFlying
    fighter.facing = (faction == Factions.ID.HOSTILE) and 1 or -1
    fighter.aimAngle = fighter.facing == 1 and 0 or math.pi
    fighter.shootCd = 0
    fighter.windupTimer = 0
    fighter.windupTotal = 0
    fighter.detonateTimer = nil
    fighter._detonated = false
    fighter.activeBeam = nil
    fighter.pounceWindup = 0
    fighter.pounceCd = 0
    fighter.damageDealt = 0
    fighter.damageTaken = 0
    fighter.allyDamageDealt = 0
    fighter.allyKills = 0
    fighter.enemyKills = 0
    if isGuardMorph then
        fighter.isGuard = true
        fighter.name = "Guard"
        fighter.leashPost = { x = x, y = spawnY, range = Constants.GUARD_LEASH_RANGE }
        fighter.drives = { hunt = 0.65, survive = 0.70, forage = 0.0, social = 1.0 }
    elseif isBomber then
        fighter.drives = { hunt = 1.0, survive = 0.0, forage = 0.0, social = 0.85 }
    end
    fighter.baseY = spawnY
    fighter.animTime = 0
    return fighter
end

local function registerArenaFighter(ctx, f)
    if not ctx or not f then return end
    if Factions.get(f) == Factions.ID.CORPORATE then
        ctx.guards[#ctx.guards + 1] = f
    else
        ctx.enemies[#ctx.enemies + 1] = f
    end
end

-- Spawns a role-appropriate arena scenario with real ctx.enemies / ctx.guards visibility:
--   - Guard:         1 Guard + 1 Allied humanoid + 1-2 Hostile attackers (Allies > Self > Kills)
--   - Bomber Probe:  1 Kamikaze Probe + 1 nearby Ally + 2 Clustered Hostiles (Max Enemy Dmg, Min Ally Dmg)
--   - Standard:      1v1 Duel (zero change to existing #52d/#52f behavior)
local function buildArenaScenario(world, ctx, seed, agentMorph, oppMorph, allowSquads)
    local rng = Random.new((seed or 1) + 551)
    local isGuardAgent = (agentMorph == "guard")
    local agentFaction = isGuardAgent and Factions.ID.CORPORATE or Factions.ID.HOSTILE
    local oppFaction = isGuardAgent and Factions.ID.HOSTILE or Factions.ID.CORPORATE
    local agent = spawnArenaFighter(world, world.spawnA.x, world.spawnA.y, agentFaction, seed + 101, true, agentMorph)
    local opponent = spawnArenaFighter(world, world.spawnB.x, world.spawnB.y, oppFaction, seed + 207, true, oppMorph)
    local fighters = { agent, opponent }
    local sideDir = (world.spawnB.x >= world.spawnA.x) and 1 or -1
    local isBomberAgent = (agent.aiBehavior == "flying_bomber" or agent.kind == "bomber_probe")
    local tilePx = world.TILE or Constants.TILE_SIZE
    local minX, maxX = tilePx * 3, (world.W - 3) * tilePx

    if isGuardAgent then
        local allyX = math.max(minX, math.min(maxX, world.spawnA.x - sideDir * 56))
        local ally = spawnArenaFighter(world, allyX, world.spawnA.y, agentFaction, seed + 313, false, "raider")
        ally.name = "Ally"
        ally.hp = math.floor(ally.maxHP * 0.75)
        fighters[#fighters + 1] = ally
        local trackedEnemies = { opponent }
        if (seed % 2) == 1 then
            local e2X = math.max(minX, math.min(maxX, world.spawnB.x - sideDir * 52))
            local e2Morph = (rng:next() < 0.5) and "stalker" or "bomber_probe"
            local enemy2 = spawnArenaFighter(world, e2X, world.spawnB.y, oppFaction, seed + 419, true, e2Morph)
            fighters[#fighters + 1] = enemy2
            trackedEnemies[#trackedEnemies + 1] = enemy2
        end
        agent._trackedAlly = ally
        agent._trackedEnemies = trackedEnemies
    elseif isBomberAgent then
        -- Place 1 same-faction ally near the mid-arena flank + 2 clustered enemies near spawnB
        local allyX = math.max(minX, math.min(maxX, (world.spawnA.x + world.spawnB.x) * 0.5 + sideDir * 44))
        local ally = spawnArenaFighter(world, allyX, world.spawnB.y, agentFaction, seed + 313, false, "raider")
        ally.name = "Ally"
        fighters[#fighters + 1] = ally
        local e2X = math.max(minX, math.min(maxX, world.spawnB.x + sideDir * 56))
        local enemy2 = spawnArenaFighter(world, e2X, world.spawnB.y, oppFaction, seed + 419, false, "raider")
        fighters[#fighters + 1] = enemy2
        agent._trackedAlly = ally
        agent._trackedEnemies = { opponent, enemy2 }
    elseif allowSquads and (seed % 3 == 0) then
        -- 3v3 chaotic squad battlefield (~33% of standard training episodes)
        local squadMorphs = { "raider", "stalker", "drone" }
        local offs = { -46, 46 }
        local trackedEnemies = { opponent }
        for k = 1, 2 do
            local ax = math.max(minX, math.min(maxX, world.spawnA.x + offs[k]))
            local bx = math.max(minX, math.min(maxX, world.spawnB.x + offs[k]))
            local aM = squadMorphs[((seed + k) % #squadMorphs) + 1]
            local bM = squadMorphs[((seed + k + 1) % #squadMorphs) + 1]
            fighters[#fighters + 1] = spawnArenaFighter(world, ax, world.spawnA.y, agentFaction, seed + 300 + k * 37, true, aM)
            local eExtra = spawnArenaFighter(world, bx, world.spawnB.y, oppFaction, seed + 400 + k * 41, true, bM)
            fighters[#fighters + 1] = eExtra
            trackedEnemies[#trackedEnemies + 1] = eExtra
        end
        agent._trackedEnemies = trackedEnemies
    end

    for i = 1, #fighters do
        registerArenaFighter(ctx, fighters[i])
    end
    return agent, opponent, fighters
end

-- Exact arena physical blast wave matching src/entities/explosions.lua 1:1.
-- IMPORTANT: Self-damage applies to target.damageTaken + upward impulse, NEVER owner.damageDealt!
local function detonateArenaBlast(world, ctx, fighters, bx, by, totalEnergy, radius, radiusScale, pen, owner, damageAll, sourceEntity, sourceProj)
    if sourceProj and sourceProj.accelRocket then
        local spd = math.sqrt((sourceProj.vx or 0) ^ 2 + (sourceProj.vy or 0) ^ 2)
        local spdScale = Formulas.rocketSpeedDamageScale(spd)
        totalEnergy = math.max(0, totalEnergy or 0) * spdScale
        radius = math.max(16, radius or Constants.BLAST_BASE_RADIUS) * Formulas.rocketBlastRadiusScale(spdScale)
    end
    local effRadius = math.max(16, radius or Constants.BLAST_BASE_RADIUS)
    local effScale = math.max(0.3, radiusScale or 1.0)
    local intensity = math.min(1.35, 1.0 / math.sqrt(effScale))
    local dmgShare = Constants.BLAST_DAMAGE_SHARE
    local impShare = 1.0 - dmgShare
    local filterObj = { owner = owner, faction = owner and Factions.get(owner) or nil }

    for i = 1, #fighters do
        local f = fighters[i]
        if f and (f.hp or 0) > 0 and f ~= sourceEntity then
            local isSelf = (owner ~= nil and f == owner)
            if damageAll or isSelf or Factions.canDamage(filterObj, f) then
                local tx = f.x or 0
                local ty = (f.y or 0) - (f.h or 32) * 0.5
                local dx = WorldGrid.shortestHorizontalDistance(tx, bx, world)
                local dy = ty - by
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist <= effRadius and (dist <= 8 or AIPerception.hasLineOfSight(world, bx, by, tx, ty)) then
                    local falloff = math.max(0, 1.0 - math.pow(dist / effRadius, 1.5))
                    if falloff > 0 then
                        local effE = math.max(0, totalEnergy or 0) * intensity * falloff
                        local blastDmg = effE * dmgShare
                        local impE = effE * impShare
                        local nx, ny = 0, -1
                        if dist >= 6 then nx, ny = dx / dist, dy / dist end
                        local mass = Physics.getMass(f)
                        local impSpd = Physics.knockbackSpeedFromEnergy(impE, mass)
                        if impSpd > 0 then
                            Physics.applyImpulse(f, nx * impSpd * mass, ny * impSpd * mass)
                            if ny < -0.1 then f.onGround = false end
                        end
                        local wasAlive = (f.hp or 0) > 0
                        local applied = f:takeDamage(blastDmg, pen or Constants.PENETRATION_BASE, 0, 0, 0)
                        f.damageTaken = (f.damageTaken or 0) + applied
                        if owner and not isSelf and applied > 0 then
                            if Factions.isSameFaction(owner, f) then
                                owner.allyDamageDealt = (owner.allyDamageDealt or 0) + applied
                                if wasAlive and (f.hp or 0) <= 0 then
                                    owner.allyKills = (owner.allyKills or 0) + 1
                                end
                            else
                                owner.damageDealt = (owner.damageDealt or 0) + applied
                                if wasAlive and (f.hp or 0) <= 0 then
                                    owner.enemyKills = (owner.enemyKills or 0) + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if world then
        local tilePx = world.TILE or Constants.TILE_SIZE
        local baseTx = math.floor(bx / tilePx)
        local baseTy = math.floor(by / tilePx)
        local tileRad = math.ceil(effRadius / tilePx)
        local baseTileKE = ((totalEnergy or 0) / Constants.DAMAGE_PER_JOULE) * Constants.BLAST_SHATTER_MULT
        for ty = math.max(0, baseTy - tileRad), math.min((world.H or 28) - 1, baseTy + tileRad) do
            for tx = baseTx - tileRad, baseTx + tileRad do
                if WorldGrid.getTile(world, tx, ty) == Tiles.ID.BRITTLE_ROCK then
                    local tcx = (tx + 0.5) * tilePx
                    local tcy = (ty + 0.5) * tilePx
                    local dtx = WorldGrid.shortestHorizontalDistance(tcx, bx, world)
                    local dty = tcy - by
                    local tdist = math.sqrt(dtx * dtx + dty * dty)
                    if tdist <= effRadius then
                        local falloff = math.max(0, 1.0 - math.pow(tdist / effRadius, 1.5))
                        Physics.tryShatterTile(world, tx, ty, baseTileKE * falloff, nil)
                    end
                end
            end
        end
        if world.floatingPlatforms then
            for _, plat in ipairs(world.floatingPlatforms) do
                local pdx = WorldGrid.shortestHorizontalDistance(plat.x, bx, world)
                local pdy = (plat.y + plat.h * 0.5) - by
                local pdist = math.sqrt(pdx * pdx + pdy * pdy)
                if pdist <= effRadius then
                    local falloff = math.max(0, 1.0 - math.pow(pdist / effRadius, 1.5))
                    local pMass = math.max(1, plat.mass or Constants.FLOAT_PLAT_DEFAULT_MASS)
                    local spd = Physics.knockbackSpeedFromEnergy((totalEnergy or 0) * impShare * falloff, pMass)
                    local nx = pdist >= 6 and (pdx / pdist) or 0
                    local ny = pdist >= 6 and (pdy / pdist) or -1
                    plat.vx = (plat.vx or 0) + nx * spd
                    plat.vy = (plat.vy or 0) + ny * spd
                end
            end
        end
    end

    if ctx and ctx.projectiles then
        for _, other in ipairs(ctx.projectiles) do
            if other ~= sourceProj and other.shootable and not other.forceDetonate then
                local odx = WorldGrid.shortestHorizontalDistance(other.x, bx, world)
                local ody = other.y - by
                local odist = math.sqrt(odx * odx + ody * ody)
                if odist <= effRadius and (odist <= 8 or AIPerception.hasLineOfSight(world, bx, by, other.x, other.y)) then
                    other.forceDetonate = true
                end
            end
        end
    end
end

-- Exact arena continuous Beam Laser matching PlayerCombat.updateContinuousBeam
-- (big pre-ignition warm-up telegraph -> full-efficiency 1.8x burst, 0 recoil, 0 knockback).
local function stepArenaBeam(world, ctx, fighters, shooter, weapon, aimAngle, dt)
    local stepDt = math.max(0, dt or 0)
    local maxEnergy = shooter.maxEnergy or Constants.CHARGE_BASE
    if shooter._beamOverheated then
        if (shooter.energy or 0) >= maxEnergy * Constants.LASER_BEAM_RESTART_CHARGE_RATIO then
            shooter._beamOverheated = false
        else
            shooter.activeBeam = nil
            shooter._beamSpool = 0
            shooter._beamWarmup = 0
            shooter._beamIgnited = false
            shooter.windupTimer = 0
            shooter.windupTotal = 0
            return false
        end
    end
    local ratePerSec = weapon.chargePerSec or weapon.energy or ((Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * Constants.LASER_BEAM_CHARGE_MULT)
    local wantCharge = math.max(0, ratePerSec * stepDt)
    local avail = shooter.energy or 0
    if wantCharge <= 0 or avail <= 0.5 or (shooter._beamIgnited and avail < wantCharge * 0.5) then
        shooter._beamOverheated = true
        shooter.activeBeam = nil
        shooter._beamSpool = 0
        shooter._beamWarmup = 0
        shooter._beamIgnited = false
        shooter.windupTimer = 0
        shooter.windupTotal = 0
        return false
    end

    local windupTotal = (weapon and weapon.beamWindup ~= nil) and weapon.beamWindup or Constants.LASER_BEAM_WINDUP
    local isCharging = false
    local chargeFrac = 1.0
    if not shooter._beamIgnited and windupTotal > 0 then
        local nextWarmup = (shooter._beamWarmup or 0) + stepDt
        if nextWarmup < windupTotal then
            shooter._beamWarmup = nextWarmup
            shooter.windupTotal = windupTotal
            shooter.windupTimer = math.max(0, windupTotal - nextWarmup)
            isCharging = true
            chargeFrac = math.max(0, math.min(1, nextWarmup / windupTotal))
        else
            shooter._beamWarmup = windupTotal
            shooter._beamIgnited = true
            shooter.windupTimer = 0
            shooter.windupTotal = 0
        end
    end

    local spent = 0
    local spoolMult = 1.0
    if not isCharging then
        spent = math.min(avail, wantCharge)
        if not shooter:spendEnergy(spent, 0) then
            shooter._beamOverheated = true
            shooter.activeBeam = nil
            shooter._beamSpool = 0
            shooter._beamWarmup = 0
            shooter._beamIgnited = false
            shooter.windupTimer = 0
            shooter.windupTotal = 0
            return false
        end
        local spoolTime = Constants.LASER_BEAM_SPOOL_TIME or 0
        if spoolTime > 0 then
            shooter._beamSpool = math.min(spoolTime, (shooter._beamSpool or 0) + stepDt)
            spoolMult = Constants.LASER_BEAM_SPOOL_MIN + (1.0 - Constants.LASER_BEAM_SPOOL_MIN) * (shooter._beamSpool / spoolTime)
        end
    end

    local shoulderY = shooter.flying and -12 or AIController.shoulderOffsetY(shooter)
    local muzzleX = WorldGrid.wrapPixelX(shooter.x + math.cos(aimAngle) * 24, world)
    local muzzleY = shooter.y + shoulderY + math.sin(aimAngle) * 24
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    local maxRange = Constants.LASER_BEAM_MAX_RANGE
    local stepPx = Constants.LASER_BEAM_STEP_PX
    local steps = math.max(1, math.floor(maxRange / stepPx))
    local endX, endY = WorldGrid.wrapPixelX(muzzleX + dirX * maxRange, world), muzzleY + dirY * maxRange
    local hitDist = maxRange
    local hitTarget, hitProj = nil, nil
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE

    for i = 1, steps do
        local dist = i * stepPx
        local px = WorldGrid.wrapPixelX(muzzleX + dirX * dist, world)
        local py = muzzleY + dirY * dist
        if world and WorldGrid.isSolid(world, math.floor(px / tilePx), math.floor(py / tilePx)) then
            endX, endY, hitDist = px, py, dist
            break
        end
        if ctx.projectiles then
            for pi = 1, #ctx.projectiles do
                local pr = ctx.projectiles[pi]
                if pr and pr.shootable and not pr.forceDetonate then
                    local isHostileWarhead = Factions.canDamage(shooter, pr)
                    local isOwnArmedMine = (pr.owner == shooter) and pr.isMine and ((pr.armTimer or 0) <= 0)
                    if isHostileWarhead or isOwnArmedMine then
                        local pdx = WorldGrid.shortestHorizontalDistance(px, pr.x, world)
                        local pdy = py - pr.y
                        local prR = (pr.r or 5) + 6
                        if pdx * pdx + pdy * pdy <= prR * prR then
                            endX, endY, hitDist, hitProj = px, py, dist, pr
                            break
                        end
                    end
                end
            end
            if hitProj then break end
        end
        for fi = 1, #fighters do
            local f = fighters[fi]
            if f and f ~= shooter and (f.hp or 0) > 0 and Factions.canDamage(shooter, f) then
                local fdx = WorldGrid.shortestHorizontalDistance(px, f.x, world)
                local fdy = py - (f.y - (f.h or 32) * 0.5)
                if math.abs(fdx) <= (f.w or 24) * 0.5 and math.abs(fdy) <= (f.h or 32) * 0.5 then
                    endX, endY, hitDist, hitTarget = px, py, dist, f
                    break
                end
            end
        end
        if hitTarget then break end
    end

    if isCharging then
        shooter.activeBeam = {
            x1 = muzzleX, y1 = muzzleY, x2 = endX, y2 = endY,
            color = weapon.elemColor or { 1.0, 0.35, 0.35 },
            width = 1.0 + 1.8 * chargeFrac,
            hit = (hitTarget ~= nil or hitProj ~= nil),
            charging = true,
            chargeFrac = chargeFrac,
        }
        return true
    end

    local atten = 1.0 / (1.0 + (weapon.beamAtten or Constants.LASER_BEAM_ATTENUATION) * hitDist)
    local rawDmg = spent * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE) * Constants.LASER_BEAM_EFFICIENCY * spoolMult * atten
    if hitProj then
        hitProj.forceDetonate = true
    elseif hitTarget then
        local finalDmg = CreatureMod.Creature.rollCrit(rawDmg, shooter.critRating)
        local applied = hitTarget:takeDamage(finalDmg, shooter.penetration or Constants.PENETRATION_BASE, 0, 0, 0, { forcedRoll = 1.0 })
        shooter.damageDealt = (shooter.damageDealt or 0) + applied
        hitTarget.damageTaken = (hitTarget.damageTaken or 0) + applied
    end
    shooter.activeBeam = {
        x1 = muzzleX, y1 = muzzleY, x2 = endX, y2 = endY,
        color = weapon.elemColor or { 1.0, 0.35, 0.35 },
        width = (2.8 + atten * 4.2) * (0.75 + 0.25 * spoolMult),
        hit = (hitTarget ~= nil or hitProj ~= nil),
        charging = false,
        chargeFrac = 1.0,
    }
    return true
end

local function findArenaHomingTarget(world, fighters, proj)
    local speed = math.sqrt(proj.vx * proj.vx + proj.vy * proj.vy)
    if speed < 1e-3 then return nil end
    local fx, fy = proj.vx / speed, proj.vy / speed
    local maxRangeSq = Constants.HOMING_LOCK_RANGE * Constants.HOMING_LOCK_RANGE
    local cosMin = Constants.HOMING_LOCK_COS_MIN
    local best, bestD2 = nil, maxRangeSq
    for i = 1, #fighters do
        local f = fighters[i]
        if f and (f.hp or 0) > 0 and Factions.canDamage(proj, f) then
            local dx = WorldGrid.shortestHorizontalDistance(f.x or 0, proj.x, world)
            local dy = ((f.y or 0) - (f.h or 32) * 0.5) - proj.y
            local d2 = dx * dx + dy * dy
            if d2 >= 1 and d2 <= bestD2 then
                local d = math.sqrt(d2)
                if ((dx * fx + dy * fy) / d) >= cosMin and AIPerception.hasLineOfSight(world, proj.x, proj.y, f.x or 0, (f.y or 0) - (f.h or 32) * 0.5) then
                    bestD2 = d2; best = f
                end
            end
        end
    end
    return best
end

local function fireArenaShot(world, ctx, shooter, aimAngle)
    local wpn = shooter.weapon
    if wpn and wpn.continuous then
        return false
    end
    local sub = wpn and wpn.sub or nil
    local isEnergy = (wpn and (WeaponComponents.hasComponent(wpn, "zero_g") or wpn.sub == "plasma" or wpn.sub == "laser" or wpn.projectileType == "energy")) or (not shooter.hasGear and shooter.flying)
    local hasThruster = (wpn and (WeaponComponents.hasComponent(wpn, "thruster") or sub == "rocket" or sub == "homing")) or false
    local isHoming = (wpn and (WeaponComponents.hasComponent(wpn, "homing") or sub == "homing")) or false
    local isAccelRocket = (wpn and wpn.accelRocket == true) or (hasThruster and not isHoming and not (wpn and WeaponComponents.hasComponent(wpn, "thruster")))
    local isExplosive = (wpn and (WeaponComponents.hasComponent(wpn, "explosive") or wpn.explosive == true or sub == "rocket" or sub == "homing" or sub == "grenade" or sub == "mine")) or false
    local hasBounce = (wpn and (WeaponComponents.hasComponent(wpn, "bounce") or wpn.bouncesAllSolids == true or sub == "ricochet" or sub == "grenade")) or false
    local hasFuse = (wpn and (WeaponComponents.hasComponent(wpn, "fuse") or sub == "grenade")) or false
    local isSticky = (wpn and (WeaponComponents.hasComponent(wpn, "sticky") or sub == "mine")) or false
    local isRocket = hasThruster
    local cost = (wpn and wpn.energy) or shooter.attackEnergyCost or Constants.WEAPON_CHARGE_PER_SEC
    if not shooter:spendEnergy(cost, 0) then
        return false
    end
    if isSticky and ctx and ctx.projectiles then
        local owned = {}
        for pi = 1, #ctx.projectiles do
            local pr = ctx.projectiles[pi]
            if pr and pr.isMine and pr.owner == shooter and not pr.forceDetonate then
                owned[#owned + 1] = pr
            end
        end
        if #owned >= Constants.MINE_MAX_ACTIVE_PER_OWNER then
            owned[1].forceDetonate = true
        end
    end
    local pellets = math.max(1, (wpn and wpn.pellets) or shooter.pellets or 1)
    local projMass = (wpn and wpn.projMass) or ((isEnergy and Constants.LASER_MASS or Constants.BALLISTIC_MASS) * (shooter.batteryMult or 1.0))
    local shotDmg = (wpn and wpn.energyPerShot) or shooter.shotEnergy or (cost * Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
    local totalShotKE = shotDmg / Constants.DAMAGE_PER_JOULE
    local launchShare = hasThruster
        and ((wpn and wpn.launchEnergyShare) or (isHoming and Constants.HOMING_LAUNCH_ENERGY_SHARE or Constants.ROCKET_LAUNCH_ENERGY_SHARE))
        or 1.0
    local launchKE = hasThruster and (totalShotKE * launchShare) or totalShotKE
    local braceImpulse = shooter:computeGroundBraceImpulse()
    local launchSpeed, recoilJx, recoilJy = Formulas.solveShotRecoilAndSpeed(
        launchKE, pellets * projMass, Physics.getMass(shooter), aimAngle, shooter.onGround and not shooter.flying, braceImpulse
    )
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    local shoulderY = shooter.flying and -12 or AIController.shoulderOffsetY(shooter)
    local muzzleX = WorldGrid.wrapPixelX(shooter.x + dirX * 22, world)
    local muzzleY = shooter.y + shoulderY + dirY * 18
    local inherit = Constants.PROJECTILE_INHERIT_VELOCITY
    local spread = (wpn and wpn.spread) or 0
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    local gravScale = (wpn and wpn.gravityScale ~= nil) and wpn.gravityScale or (isEnergy and 0.0 or 1.0)
    local effGrav = worldGrav * gravScale
    local drag = (wpn and wpn.drag ~= nil) and wpn.drag or (isEnergy and Constants.LASER_DRAG_COEFF or Constants.BALLISTIC_DRAG_COEFF)
    local baseCol = (wpn and wpn.elemColor) or ((Factions.get(shooter) == Factions.ID.HOSTILE) and { 1.0, 0.35, 0.25 } or { 0.35, 0.96, 1.0 })
    for k = 1, pellets do
        local ang = aimAngle + (pellets > 1 and ((k - (pellets + 1) * 0.5) * math.max(0.04, spread)) or 0)
        local cDirX, cDirY = math.cos(ang), math.sin(ang)
        local critDmg, isCrit, critMult = CreatureMod.Creature.rollCrit(shotDmg / pellets, shooter.critRating)
        local proj = {
            x = muzzleX, y = muzzleY,
            vx = (shooter.vx or 0) * inherit + cDirX * launchSpeed,
            vy = (shooter.vy or 0) * inherit + cDirY * launchSpeed,
            owner = shooter,
            faction = Factions.get(shooter),
            projectileType = (wpn and wpn.projectileType) or (isEnergy and "energy" or "ballistic"),
            dmg = critDmg,
            isCrit = isCrit,
            critMult = critMult,
            kineticSpeedDamage = not isExplosive,
            pen = shooter.penetration or Constants.PENETRATION_BASE,
            projMass = projMass,
            grav = effGrav,
            drag = drag,
            pierce = wpn and wpn.pierce or false,
            hitIds = (wpn and wpn.pierce) and {} or nil,
            r = isCrit and 5.0 or (hasBounce and 5.0 or (isEnergy and 3.5 or 4.0)),
            bounces = 0,
            life = isSticky and Constants.MINE_LIFETIME or Constants.PROJECTILE_MAX_LIFE,
            pelletCount = pellets,
            minOppDist = math.huge,
            color = isCrit and { 1.0, 0.94, 0.30 } or baseCol,
        }
        if isExplosive then
            proj.explosive = true
            proj.shootable = (wpn and wpn.shootable ~= false)
            proj.detonateOnSolid = (not wpn or wpn.detonateOnSolid ~= false) and (not hasBounce) and (not isSticky)
            proj.detonateOnCreature = (not wpn or wpn.detonateOnCreature ~= false)
            proj.warheadEnergy = critDmg * ((wpn and (wpn.warheadShare or wpn.payloadShare)) or 1.0)
            proj.blastRadius = (wpn and (wpn.blastRadius or wpn.blast)) or Constants.BLAST_BASE_RADIUS
            proj.blastRadiusScale = (wpn and wpn.blastRadiusScale) or 1.0
            proj.r = math.max(proj.r, 5.5)
        end
        if hasThruster then
            proj.rocketThrust = (wpn and wpn.rocketAccel) or (isHoming and Constants.HOMING_BASE_THRUST_ACCEL or Constants.ROCKET_BASE_THRUST_ACCEL)
            proj.rocketFuel = (wpn and wpn.rocketFuel) or (isHoming and Constants.HOMING_BASE_FUEL_SEC or Constants.ROCKET_BASE_FUEL_SEC)
            proj.stabilized = true
            proj.gyroLiftRatio = (wpn and wpn.gyroLiftRatio) or Constants.ROCKET_GYRO_LIFT_RATIO
            proj.thrustDirX = cDirX
            proj.thrustDirY = cDirY
            proj.accelRocket = isAccelRocket or nil
            proj.r = math.max(proj.r, 5.5)
        end
        if isHoming then
            proj.homing = true
            proj.turnAccel = (wpn and wpn.turnAccel) or Constants.HOMING_BASE_TURN_ACCEL
            proj.armTimer = (wpn and wpn.homingArmDelay) or Constants.HOMING_ARM_DELAY
            proj.r = math.max(proj.r, 5.0)
        end
        if hasBounce then
            proj.bouncesAllSolids = true
            proj.maxBounces = (not isExplosive or not hasFuse) and ((wpn and wpn.maxBounces) or Constants.RICOCHET_BASE_BOUNCES) or nil
            proj.restitution = (wpn and wpn.restitution) or (hasFuse and Constants.GRENADE_BASE_RESTITUTION or Constants.RICOCHET_RESTITUTION)
            proj.r = math.max(proj.r, 5.0)
        end
        if hasFuse then
            proj.fuse = (wpn and wpn.fuseTime) or Constants.GRENADE_BASE_FUSE
            proj.r = math.max(proj.r, 5.5)
        end
        if isSticky then
            proj.isMine = true
            proj.sticksToSolid = true
            proj.detonateOnCreature = true
            proj.shootable = true
            proj.armTimer = (wpn and wpn.armDelay) or Constants.MINE_BASE_ARM_DELAY
            proj.triggerRadius = (wpn and wpn.triggerRadius) or Constants.MINE_BASE_TRIGGER_RADIUS
            proj.r = math.max(proj.r, 6.0)
        end
        ctx.projectiles[#ctx.projectiles + 1] = proj
    end
    if recoilJx ~= 0 or recoilJy ~= 0 then
        shooter:applyRecoilImpulse(recoilJx, recoilJy)
    end
    return true
end

-- Exact real-game projectile step: gravity override, gravity anomaly curvature,
-- mass-aware quadratic drag, swept anti-tunneling, BOUNCY_WALL + all-solid ricochets,
-- grenade fuses, rocket thrust, finite-turn homing, sticky mines, shootable warhead
-- interception, physical blast waves, BRITTLE_ROCK shattering, FloatingPlatform momentum.
local function stepArenaProjectiles(world, ctx, fighters, dt)
    local tilePx = world.TILE or Constants.TILE_SIZE
    local minSpeed = Constants.PROJECTILE_MIN_SPEED
    local plats = world.floatingPlatforms
    for i = #ctx.projectiles, 1, -1 do
        local p = ctx.projectiles[i]
        p.life = (p.life or Constants.PROJECTILE_MAX_LIFE) - dt
        local hit = false
        local hitTarget = false
        local skipMove = false

        if p.forceDetonate then
            detonateArenaBlast(world, ctx, fighters, p.x, p.y, p.warheadEnergy or p.dmg or 0, p.blastRadius or Constants.BLAST_BASE_RADIUS, p.blastRadiusScale or 1.0, p.pen, p.owner, false, nil, p)
            hit = true
            skipMove = true
        elseif p.isMine and p.planted then
            p.vx, p.vy = 0, 0
            skipMove = true
            if (p.armTimer or 0) > 0 then
                p.armTimer = math.max(0, p.armTimer - dt)
            else
                local trigR = p.triggerRadius or Constants.MINE_BASE_TRIGGER_RADIUS
                local trigSq = trigR * trigR
                for fi = 1, #fighters do
                    local f = fighters[fi]
                    if f and (f.hp or 0) > 0 and Factions.canDamage(p, f) then
                        local dx = WorldGrid.shortestHorizontalDistance(f.x or 0, p.x, world)
                        local dy = ((f.y or 0) - (f.h or 32) * 0.5) - p.y
                        if dx * dx + dy * dy <= trigSq then
                            detonateArenaBlast(world, ctx, fighters, p.x, p.y, p.warheadEnergy or p.dmg or 0, p.blastRadius or Constants.MINE_BASE_RADIUS, p.blastRadiusScale or 1.0, p.pen, p.owner, false, nil, p)
                            hit = true
                            break
                        end
                    end
                end
            end
            if p.life <= 0 then hit = true end
        elseif p.fuse then
            p.fuse = p.fuse - dt
            if p.fuse <= 0 then
                detonateArenaBlast(world, ctx, fighters, p.x, p.y, p.warheadEnergy or p.dmg or 0, p.blastRadius or Constants.GRENADE_BASE_RADIUS, p.blastRadiusScale or 1.0, p.pen, p.owner, false, nil, p)
                hit = true
                skipMove = true
            end
        end

        if not skipMove and not hit then
            if (p.rocketFuel or 0) > 0 and (p.rocketThrust or 0) > 0 then
                p.rocketFuel = math.max(0, p.rocketFuel - dt)
                local spdNow = math.sqrt(p.vx * p.vx + p.vy * p.vy)
                local dirX = spdNow > 1e-3 and (p.vx / spdNow) or 1
                local dirY = spdNow > 1e-3 and (p.vy / spdNow) or 0
                if p.stabilized then
                    p.vy = p.vy - (p.grav or 0) * (p.gyroLiftRatio or Constants.ROCKET_GYRO_LIFT_RATIO) * dt
                end
                local tDirX = (not p.homing and not p.bouncesAllSolids and p.stabilized and p.thrustDirX) or dirX
                local tDirY = (not p.homing and not p.bouncesAllSolids and p.stabilized and p.thrustDirY) or dirY
                p.vx = p.vx + tDirX * p.rocketThrust * dt
                p.vy = p.vy + tDirY * p.rocketThrust * dt
                if p.homing then
                    if (p.armTimer or 0) > 0 then
                        p.armTimer = math.max(0, p.armTimer - dt)
                    else
                        local tgt = findArenaHomingTarget(world, fighters, p)
                        if tgt then
                            local tdx = WorldGrid.shortestHorizontalDistance(tgt.x or 0, p.x, world)
                            local tdy = ((tgt.y or 0) - (tgt.h or 32) * 0.5) - p.y
                            local tDist = math.sqrt(tdx * tdx + tdy * tdy)
                            if tDist > 1 then
                                local latX, latY = -dirY, dirX
                                local latDot = (tdx / tDist) * latX + (tdy / tDist) * latY
                                local maxTurnDV = (p.turnAccel or Constants.HOMING_BASE_TURN_ACCEL) * dt
                                local turnDV = math.max(-maxTurnDV, math.min(maxTurnDV, spdNow * latDot))
                                p.vx = p.vx + latX * turnDV
                                p.vy = p.vy + latY * turnDV
                            end
                        end
                    end
                end
            end

            p.vy = p.vy + (p.grav or 0) * dt
            if (p.grav or 0) > 0 then
                local gax, gay = Physics.sampleGravityFieldAccel(world, p.x, p.y)
                if gax ~= 0 or gay ~= 0 then
                    p.vx = p.vx + gax * dt
                    p.vy = p.vy + gay * dt
                end
            end
            local quadDrag = p.drag or 0
            local speed = math.sqrt(p.vx * p.vx + p.vy * p.vy)
            if quadDrag > 0 and speed > 0 then
                local baseProjMass = (p.projectileType == "energy") and Constants.LASER_MASS or Constants.BALLISTIC_MASS
                local dragMassScale = baseProjMass / math.max(0.1, p.projMass or baseProjMass)
                local damping = 1 / (1 + (quadDrag * speed * dragMassScale) * dt)
                p.vx = p.vx * damping
                p.vy = p.vy * damping
                speed = speed * damping
            end

            local hasPersistentLife = p.isMine or p.fuse ~= nil or (p.rocketFuel or 0) > 0
            local despawnSlow = (not hasPersistentLife) and ((p.grav or 0) == 0) and (speed <= minSpeed)
            hit = (p.life <= 0 or speed ~= speed or despawnSlow)
            if not hit then
                local dist = speed * dt
                local steps = math.min(10, math.max(1, math.ceil(dist / 12)))
                local subDx = (p.vx * dt) / steps
                local subDy = (p.vy * dt) / steps
                for _ = 1, steps do
                    local prevX, prevY = p.x, p.y
                    p.x = WorldGrid.wrapPixelX(p.x + subDx, world)
                    p.y = p.y + subDy

                    -- Mid-air shootable warhead/mine interception
                    if (not p.isMine) or p.detonateOnCreature then
                        for oi = 1, #ctx.projectiles do
                            local other = ctx.projectiles[oi]
                            if other and other ~= p and other.shootable and not other.forceDetonate then
                                local isHostileWarhead = Factions.canDamage(p, other)
                                local isOwnArmedMine = (other.owner == p.owner) and other.isMine and ((other.armTimer or 0) <= 0)
                                if isHostileWarhead or isOwnArmedMine then
                                    local odx = WorldGrid.shortestHorizontalDistance(p.x, other.x, world)
                                    local ody = p.y - other.y
                                    local rSum = (p.r or 4) + (other.r or 5) + 4
                                    if odx * odx + ody * ody <= rSum * rSum then
                                        other.forceDetonate = true
                                        if not p.pierce then hit = true; break end
                                    end
                                end
                            end
                        end
                        if hit then break end
                    end

                    local tx = math.floor(p.x / tilePx)
                    local ty = math.floor(p.y / tilePx)
                    if WorldGrid.isSolid(world, tx, ty) then
                        local tid = WorldGrid.getTile(world, tx, ty)
                        local projKE = 0.5 * (p.projMass or Constants.BALLISTIC_MASS) * (p.vx * p.vx + p.vy * p.vy)
                        if Physics.tryShatterTile(world, tx, ty, projKE, nil) then
                            if p.explosive and p.detonateOnSolid then
                                detonateArenaBlast(world, ctx, fighters, p.x, p.y, p.warheadEnergy or p.dmg or 0, p.blastRadius or Constants.BLAST_BASE_RADIUS, p.blastRadiusScale or 1.0, p.pen, p.owner, false, nil, p)
                            end
                            hit = true
                            break
                        elseif p.sticksToSolid and tid ~= Tiles.ID.BOUNCY_WALL then
                            p.x, p.y = prevX, prevY
                            p.vx, p.vy, p.grav = 0, 0, 0
                            p.planted = true
                            break
                        elseif p.explosive and p.detonateOnSolid and not p.bouncesAllSolids then
                            detonateArenaBlast(world, ctx, fighters, p.x, p.y, p.warheadEnergy or p.dmg or 0, p.blastRadius or Constants.BLAST_BASE_RADIUS, p.blastRadiusScale or 1.0, p.pen, p.owner, false, nil, p)
                            hit = true
                            break
                        elseif p.bouncesAllSolids then
                            if p.maxBounces and (p.bounces or 0) >= p.maxBounces then
                                hit = true
                                break
                            end
                            local prevTx = math.floor(prevX / tilePx)
                            local prevTy = math.floor(prevY / tilePx)
                            local effE = (tid == Tiles.ID.BOUNCY_WALL) and 1.0 or (p.restitution or Constants.RICOCHET_RESTITUTION)
                            p.x, p.y = prevX, prevY
                            if prevTx ~= tx then p.vx = -p.vx * effE end
                            if prevTy ~= ty then
                                p.vy = -p.vy * effE
                                if p.fuse and math.abs(p.vy) < 35 then p.vy = 0; p.vx = p.vx * 0.90 end
                            end
                            if prevTx == tx and prevTy == ty then p.vx = -p.vx * effE; p.vy = -p.vy * effE end
                            p.bounces = (p.bounces or 0) + 1
                            break
                        elseif tid == Tiles.ID.BOUNCY_WALL and (p.bounces or 0) < Constants.PROJECTILE_MAX_BOUNCES then
                            local prevTx = math.floor(prevX / tilePx)
                            local prevTy = math.floor(prevY / tilePx)
                            p.x, p.y = prevX, prevY
                            if prevTx ~= tx then p.vx = -p.vx end
                            if prevTy ~= ty then p.vy = -p.vy end
                            if prevTx == tx and prevTy == ty then p.vx = -p.vx; p.vy = -p.vy end
                            p.bounces = (p.bounces or 0) + 1
                            break
                        end
                        hit = true
                        break
                    end

                    -- Floating platform momentum transfer
                    if plats and #plats > 0 then
                        for pIdx = 1, #plats do
                            local plat = plats[pIdx]
                            local pdx = WorldGrid.shortestHorizontalDistance(p.x, plat.x, world)
                            if math.abs(pdx) <= plat.w * 0.5 and p.y >= plat.y and p.y <= plat.y + plat.h then
                                local pm = p.projMass or Constants.BALLISTIC_MASS
                                local invM = 1 / math.max(1, plat.mass or Constants.FLOAT_PLAT_DEFAULT_MASS)
                                plat.vx = (plat.vx or 0) + p.vx * pm * invM
                                plat.vy = (plat.vy or 0) + p.vy * pm * invM
                                if p.explosive and p.detonateOnSolid and not p.bouncesAllSolids then
                                    detonateArenaBlast(world, ctx, fighters, p.x, p.y, p.warheadEnergy or p.dmg or 0, p.blastRadius or Constants.BLAST_BASE_RADIUS, p.blastRadiusScale or 1.0, p.pen, p.owner, false, nil, p)
                                end
                                hit = true
                                break
                            end
                        end
                        if hit then break end
                    end

                    if (not p.isMine) or p.detonateOnCreature then
                        for fIdx = 1, #fighters do
                            local f = fighters[fIdx]
                            if (f.hp or 0) > 0 and Factions.canDamage(p, f) and not (p.hitIds and p.hitIds[f]) then
                                local fDx = WorldGrid.shortestHorizontalDistance(p.x, f.x, world)
                                local fDy = p.y - (f.y - (f.h or 52) * 0.5)
                                local fDist = math.sqrt(fDx * fDx + fDy * fDy)
                                if fDist < (p.minOppDist or math.huge) then
                                    p.minOppDist = fDist
                                end
                                local halfW = (f.w or 24) * 0.5 + (p.r or 4)
                                if math.abs(fDx) <= halfW
                                    and p.y >= (f.y - f.h - 4) and p.y <= (f.y + 4) then
                                    if p.explosive and (p.detonateOnCreature or p.detonateOnSolid) then
                                        detonateArenaBlast(world, ctx, fighters, p.x, p.y, p.warheadEnergy or p.dmg or 0, p.blastRadius or Constants.BLAST_BASE_RADIUS, p.blastRadiusScale or 1.0, p.pen, p.owner, false, nil, p)
                                        hitTarget = true
                                        hit = true
                                        break
                                    end
                                    if p.pierce then
                                        p.hitIds = p.hitIds or {}
                                        p.hitIds[f] = true
                                    end
                                    local relVx = p.vx - (f.vx or 0)
                                    local relVy = p.vy - (f.vy or 0)
                                    local impactDmg = p.dmg or 0
                                    if p.kineticSpeedDamage ~= false and (p.projMass or 0) > 0 then
                                        local relSpeed = math.sqrt(relVx * relVx + relVy * relVy)
                                        impactDmg = Physics.projectileEnergyFromSpeed(relSpeed, p.projMass) * (p.critMult or 1.0)
                                    end
                                    local applied = f:takeDamage(impactDmg, p.pen, relVx, relVy, p.projMass)
                                    if p.owner then p.owner.damageDealt = (p.owner.damageDealt or 0) + applied end
                                    f.damageTaken = (f.damageTaken or 0) + applied
                                    hitTarget = true
                                    if not p.pierce then
                                        hit = true
                                        break
                                    end
                                end
                            end
                        end
                        if hit then break end
                    end
                end
            end
        end
        if hit then
            if not hitTarget and p.owner and (p.minOppDist or math.huge) < Constants.NN_CLOSE_MISS_RADIUS then
                local prox = 1.0 - (p.minOppDist / Constants.NN_CLOSE_MISS_RADIUS)
                local bonus = (Constants.NN_REWARD_CLOSE_MISS_MAX / math.max(1, p.pelletCount or 1)) * prox
                p.owner.closeMissRaw = (p.owner.closeMissRaw or 0) + bonus
            end
            table.remove(ctx.projectiles, i)
        end
    end
end

-- Unified arena weapon/bomber execution shared by stepBoutTick, DAgger & Anchor Replay.
local function stepArenaActorWeapons(world, ctx, fighters, actor, target, hasLOS, dist, fireFlag, dt, countShots)
    local isBomber = (actor.aiBehavior == "flying_bomber" or actor.kind == "bomber_probe")
    if isBomber then
        if (actor.hp or 0) <= 0 and not actor._detonated then
            actor._detonated = true
            local payload = (actor.shotEnergy or actor.dmg or Constants.WEAPON_RAW_DPS_BASE) * Constants.BOMBER_PROBE_BLAST_MULT
            detonateArenaBlast(world, ctx, fighters, actor.x, actor.y - (actor.h or 24) * 0.5, payload, Constants.BOMBER_PROBE_BLAST_RADIUS, 1.0, actor.penetration, actor, true, actor, nil)
        elseif (actor.hp or 0) > 0 and not actor._detonated then
            local shouldArm = (actor.detonateTimer ~= nil)
            if not shouldArm and target and (target.hp or 0) > 0 and hasLOS and (dist or math.huge) <= Constants.BOMBER_PROBE_TRIGGER_DIST then
                local _, _, allyTooClose, enemiesInBlast = AIController.computeBomberDiveGoal(world, actor, ctx, target)
                if not (allyTooClose and enemiesInBlast < 2 and (actor.hp or 0) >= (actor.maxHP or 100) * 0.35) then
                    shouldArm = true
                end
            end
            if shouldArm then
                actor.detonateTimer = (actor.detonateTimer or Constants.BOMBER_PROBE_FUSE) - dt
                if actor.detonateTimer <= 0 then
                    actor._detonated = true
                    actor.hp = 0
                    actor.detonateTimer = nil
                    local payload = (actor.shotEnergy or actor.dmg or Constants.WEAPON_RAW_DPS_BASE) * Constants.BOMBER_PROBE_BLAST_MULT
                    detonateArenaBlast(world, ctx, fighters, actor.x, actor.y - (actor.h or 24) * 0.5, payload, Constants.BOMBER_PROBE_BLAST_RADIUS, 1.0, actor.penetration, actor, true, actor, nil)
                end
            end
        end
        return
    end
    if actor.aiBehavior == "melee_leap" or actor.kind == "stalker" then return end
    if actor.weapon and actor.weapon.continuous then
        if fireFlag then
            local fired = stepArenaBeam(world, ctx, fighters, actor, actor.weapon, actor.aimAngle or 0, dt)
            if fired and countShots then actor.shotsFiredCount = (actor.shotsFiredCount or 0) + 1 end
        else
            if (actor._beamWarmup or 0) > 0 then actor.windupTimer = 0; actor.windupTotal = 0 end
            actor.activeBeam = nil
            actor._beamSpool = 0
            actor._beamWarmup = 0
            actor._beamIgnited = false
        end
        return
    end
    if (actor._beamWarmup or 0) > 0 then actor.windupTimer = 0; actor.windupTotal = 0 end
    actor.activeBeam = nil
    actor._beamSpool = 0
    actor._beamWarmup = 0
    actor._beamIgnited = false
    local rate = (actor.weapon and actor.weapon.rate) or actor.baseShootCd or Constants.TARGET_HIT_INTERVAL
    AIController.updateWeaponWindup(actor, fireFlag, dt, rate, function()
        local fired = fireArenaShot(world, ctx, actor, actor.aimAngle or 0)
        if fired and countShots then actor.shotsFiredCount = (actor.shotsFiredCount or 0) + 1 end
        return fired
    end)
end

local function applyArenaTileDamage(world, actor, contact)
    local actorMass = Physics.getMass(actor)
    local actorCushion = actor:getCollisionCushionSpeed()
    if contact.hitWall and math.abs(contact.impactVx) > 0 then
        local rawWall = Physics.computeImpactDamage(actorMass, Constants.TILE_WALL_MASS, contact.impactVx, actorCushion, contact.wallRestitution)
        if rawWall > 0 then
            actor.damageTaken = (actor.damageTaken or 0) + actor:takeCollisionDamage(rawWall)
        end
    end
    if contact.impactVy > 0 then
        local rawFall = Physics.computeImpactDamage(actorMass, Constants.TILE_WALL_MASS, contact.impactVy, actorCushion, contact.floorRestitution)
        if rawFall > 0 then
            actor.damageTaken = (actor.damageTaken or 0) + actor:takeCollisionDamage(rawFall)
        end
    end
    if contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
        local rawCeil = Physics.computeImpactDamage(actorMass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
        if rawCeil > 0 then
            actor.damageTaken = (actor.damageTaken or 0) + actor:takeCollisionDamage(rawCeil)
        end
    end
    if contact.touchedHazard then
        local hazardDamage = actor:applyHazardContact(world, contact)
        actor.damageTaken = (actor.damageTaken or 0) + hazardDamage
    end
end

-- Exact body-vs-body collision, head-stomping, stomp vaulting, and Stalker melee biting in arena.
local function resolveArenaBodyContact(world, a, b)
    if not a or not b or (a.hp or 0) <= 0 or (b.hp or 0) <= 0 or not Factions.canCollide(a, b) then
        return
    end
    local cdx = WorldGrid.shortestHorizontalDistance(a.x, b.x, world)
    local cdy = (a.y - (a.h or 52) * 0.5) - (b.y - (b.h or 52) * 0.5)
    if math.abs(cdx) >= ((a.w or 24) + (b.w or 24)) * Constants.BODY_COLLISION_OVERLAP_RATIO
        or math.abs(cdy) >= ((a.h or 52) + (b.h or 52)) * Constants.BODY_COLLISION_OVERLAP_RATIO then
        return
    end
    local relVx = (a.vx or 0) - (b.vx or 0)
    local relVy = (a.vy or 0) - (b.vy or 0)
    local rammed = false
    if relVx ~= 0 or relVy ~= 0 then
        local aMass, bMass = Physics.getMass(a), Physics.getMass(b)
        local pairE = Physics.combineRestitution(a.restitution, b.restitution)
        local nx, ny = -cdx, -cdy
        if nx == 0 and ny == 0 then nx = (relVx >= 0 and 1 or -1) end
        local nLen = math.sqrt(nx * nx + ny * ny)
        local uy = nLen > 0 and (ny / nLen) or 0
        local isStompOnB = uy >= Constants.STOMP_NORMAL_MIN_Y
        local isStompOnA = uy <= -Constants.STOMP_NORMAL_MIN_Y
        local impulseMag, closingSpeed = Physics.resolvePairCollision(a, b, nx, ny, pairE)
        if closingSpeed > 0 then
            if impulseMag > 0 and closingSpeed > Constants.RAM_MIN_CLOSING_SPEED then rammed = true end
            local aSafe = isStompOnA and 0 or a:getCollisionCushionSpeed()
            local bSafe = isStompOnB and 0 or b:getCollisionCushionSpeed()
            local aDmg = a:takeCollisionDamage(Physics.computeImpactDamage(aMass, bMass, closingSpeed, aSafe, pairE), Physics.collisionPenetrationFromMass(bMass))
            local bDmg = b:takeCollisionDamage(Physics.computeImpactDamage(bMass, aMass, closingSpeed, bSafe, pairE), Physics.collisionPenetrationFromMass(aMass))
            if aDmg > 0 then a.damageTaken = (a.damageTaken or 0) + aDmg; b.damageDealt = (b.damageDealt or 0) + aDmg end
            if bDmg > 0 then b.damageTaken = (b.damageTaken or 0) + bDmg; a.damageDealt = (a.damageDealt or 0) + bDmg end
            if isStompOnB and a._jumpHeld and (a.jumpVel or 0) > 0 then
                local prevVy = a.vy or 0
                local newVy = -math.sqrt(prevVy * prevVy + a.jumpVel * a.jumpVel)
                a.vy = newVy
                b.vy = (b.vy or 0) + (aMass * (prevVy - newVy)) / math.max(1, bMass)
            elseif isStompOnA and b._jumpHeld and (b.jumpVel or 0) > 0 then
                local prevVy = b.vy or 0
                local newVy = -math.sqrt(prevVy * prevVy + b.jumpVel * b.jumpVel)
                b.vy = newVy
                a.vy = (a.vy or 0) + (bMass * (prevVy - newVy)) / math.max(1, aMass)
            end
        end
    end
    local function tryBite(attacker, victim, dirSign)
        if (attacker.aiBehavior == "melee_leap" or attacker.kind == "stalker")
            and (attacker.hp or 0) > 0 and not rammed and (attacker.attackCd or 0) <= 0 and Factions.canDamage(attacker, victim) then
            if attacker:spendEnergy(attacker.attackEnergyCost or 0, 0) then
                attacker.attackCd = attacker.attackInterval or Constants.TARGET_HIT_INTERVAL
                local hitDmg = CreatureMod.Creature.rollCrit(attacker.shotEnergy or attacker.dmg, attacker.critRating)
                local dealt = victim:takeDamage(hitDmg, attacker.penetration, dirSign, 0, Physics.getMass(attacker))
                attacker.damageDealt = (attacker.damageDealt or 0) + dealt
                victim.damageTaken = (victim.damageTaken or 0) + dealt
            end
        end
    end
    tryBite(a, b, cdx >= 0 and -1 or 1)
    tryBite(b, a, cdx >= 0 and 1 or -1)
end

-- Executes a single creature tick using its FFI recurrent neural brain (at ~12.5 Hz decision rate).
-- Handles ALL morphologies: humanoid ground + grapple + glider, Stalker melee pounce, and Flying Probe 0G flight!
-- Campaign callers pass `{ skipTimers = true, skipDamage = true }` since CreatureAI/GuardAI handles timers/VFX/damage.
function NNTrainer.stepActorWithNN(world, actor, ctx, target, hasLOS, dx, dy, dist, nnBrain, dt, opts)
    nnBrain.decisionTimer = (nnBrain.decisionTimer or 0) - dt
    if nnBrain.decisionTimer <= 0 or not actor._lastNNCmd then
        nnBrain.decisionTimer = Constants.NN_DECISION_INTERVAL
        NNSensors.encode(world, actor, ctx, target, hasLOS, dx, dy, dist, nnBrain)
        local out = NNEngine.forward(nnBrain)
        local cmd = actor._lastNNCmd or AIController.newCommand()
        NNSensors.decodeToCommand(actor, out, cmd)
        actor._lastNNCmd = cmd
    end
    local cmd = actor._lastNNCmd
    if not (opts and opts.skipTimers) then
        actor:tickTimers(dt)
    end
    actor.aimAngle = cmd.aimAngle

    NNTrainer.stepNeuralStalkerPounce(actor, cmd, dt)

    local contact
    if actor.flying then
        contact = AIController.executeFlying(world, actor, cmd, dt, 1.0)
    else
        contact = AIController.executeGround(world, actor, cmd, dt, 1.0, Constants.CREATURE_GROUND_ACCEL)
    end
    if not (opts and opts.skipDamage) then
        applyArenaTileDamage(world, actor, contact)
    end
    return cmd, contact
end

-- Shared campaign [F8] neural brain runner (prefers v3 modular component bundle, falls back to v2 monolith).
function NNTrainer.resolveCampaignStep(ctx, actor, player, target, hasLOS, dx, dy, dist, dt)
    local nnTarget, nnHasLOS, nnDx, nnDy, nnDist = target, hasLOS, dx, dy, dist
    if not nnTarget then
        local cand = nil
        local brain = actor.brain
        local centerOffY = (actor.h or (actor.flying and 24 or 52)) * 0.5
        if brain and (brain.attackerTimer or 0) > 0 and brain.lastAttacker and (brain.lastAttacker.hp or 0) > 0 then
            cand = brain.lastAttacker
        elseif player and (player.hp or 0) > 0 and Factions.canDamage(actor, player) then
            local pDx = WorldGrid.shortestHorizontalDistance(player.x, actor.x, ctx.world)
            local pDy = (player.y - (player.h or 52) * 0.5) - (actor.y - centerOffY)
            if math.abs(pDx) <= Constants.NN_SIGHT_HALF_W and math.abs(pDy) <= Constants.NN_SIGHT_HALF_H then
                cand = player
            end
        elseif ctx.enemies then
            for ei = 1, #ctx.enemies do
                local en = ctx.enemies[ei]
                if en and en ~= actor and (en.hp or 0) > 0 and Factions.isHostile(actor, en) then
                    local eDx = WorldGrid.shortestHorizontalDistance(en.x, actor.x, ctx.world)
                    local eDy = (en.y - (en.h or 52) * 0.5) - (actor.y - centerOffY)
                    if math.abs(eDx) <= Constants.NN_SIGHT_HALF_W and math.abs(eDy) <= Constants.NN_SIGHT_HALF_H then
                        cand = en
                        break
                    end
                end
            end
        end
        if cand then
            local cDx = WorldGrid.shortestHorizontalDistance(cand.x, actor.x, ctx.world)
            local cDy = (cand.y - (cand.h or 52) * 0.5) - (actor.y - centerOffY)
            nnTarget = cand
            nnDx, nnDy = cDx, cDy
            nnDist = math.sqrt(cDx * cDx + cDy * cDy)
            nnHasLOS = AIPerception.hasLineOfSight(ctx.world, actor.x, actor.y - centerOffY, cand.x, cand.y - (cand.h or 52) * 0.5)
        end
    end

    if NNTrainer.campaignBundle then
        local NNComponentBundle = require("src.ai.nn_component_bundle")
        local NNComponentSensors = require("src.ai.nn_component_sensors")
        if not actor.nnComposite or actor.nnComposite.bundle ~= NNTrainer.campaignBundle then
            actor.nnComposite = NNComponentBundle.newCompositeBrain(actor, NNTrainer.campaignBundle)
        end
        local info = {
            target = nnTarget,
            visible = (nnTarget ~= nil),
            hasLOS = nnHasLOS,
            dx = nnDx or 0,
            dy = nnDy or 0,
            dist = nnDist or Constants.NN_SIGHT_RADIUS,
        }
        local cmd = NNComponentSensors.stepCompositeCommand(ctx.world, actor, ctx, info, actor.nnComposite, dt)
        actor.aimAngle = cmd.aimAngle or actor.aimAngle
        NNTrainer.stepNeuralStalkerPounce(actor, cmd, dt)
        local contact
        if actor.flying then
            contact = AIController.executeFlying(ctx.world, actor, cmd, dt, 1.0)
        else
            contact = AIController.executeGround(ctx.world, actor, cmd, dt, 1.0, Constants.CREATURE_GROUND_ACCEL)
        end
        return cmd, contact, nnTarget, nnHasLOS, nnDx, nnDy, nnDist
    end

    if not actor.nnBrain or actor.nnBrain.weights ~= NNTrainer.campaignWeights then
        actor.nnBrain = NNEngine.newBrain(NNTrainer.campaignWeights)
        NNEngine.resetBrain(actor.nnBrain)
    end
    local cmd, contact = NNTrainer.stepActorWithNN(ctx.world, actor, ctx, nnTarget, nnHasLOS, nnDx, nnDy, nnDist, actor.nnBrain, dt, { skipTimers = true, skipDamage = true })
    return cmd, contact, nnTarget, nnHasLOS, nnDx, nnDy, nnDist
end

-- Realistic campaign-parity sparring bot for Stages 1 & 2 (uses AIBrain + NavGraph + crouch + pounce + flying fuel/bomber + 8 weapons!).
local function stepSparringBot(world, bot, ctx, target, hasLOS, dx, dy, dist, dt, fireRateMult, moveSpeedScale, aimJitterRad)
    bot:tickTimers(dt)
    local oppCmd = AIController.newCommand()
    local isMelee = (bot.aiBehavior == "melee_leap" or bot.kind == "stalker")
    local isBomber = (bot.aiBehavior == "flying_bomber" or bot.kind == "bomber_probe")
    local targetIsBomber = (target and (target.aiBehavior == "flying_bomber" or target.kind == "bomber_probe"))
    local brain = bot.brain or AIBrain.new(bot.kind or "raider")
    bot.brain = brain
    oppCmd.speedScale = moveSpeedScale or 1.0
    local contact

    if bot.flying then
        bot.maxFuel = bot.maxFuel or Constants.FLY_FUEL_MAX
        if bot.fuel == nil then bot.fuel = bot.maxFuel end
        if bot.fuel <= bot.maxFuel * Constants.FLY_FUEL_LAND_RATIO then bot.refueling = true end
        local targetDirX = 0
        if isBomber then
            targetDirX = dx >= 0 and 1 or -1
        elseif dist > (targetIsBomber and 320 or 220) then
            targetDirX = dx > 0 and 1 or -1
        elseif dist < (targetIsBomber and 240 or 120) then
            targetDirX = dx > 0 and -1 or 1
        else
            brain.strafeTimer = (brain.strafeTimer or 0) - dt
            if brain.strafeTimer <= 0 then
                brain.strafeTimer = Constants.AI_FLY_STRAFE_INTERVAL
                brain.strafeDir = -(brain.strafeDir or 1)
            end
            targetDirX = (brain.strafeDir or 1) * 0.55
        end
        local avoidX, avoidY, blockedAhead, climbDirY = AIPerception.senseFlyingAvoidance(world, bot, targetDirX)
        local dodgeDirY = isBomber and 0 or AIController.senseFlyingThreatDodge(bot, ctx)
        local desiredY = isBomber and (target.y - (target.h or 48) * 0.5 + avoidY * 50) or ((target.y - 105) + avoidY * 70)
        oppCmd.moveDir = (targetDirX + avoidX * 0.75) >= 0 and 1 or -1
        if math.abs(targetDirX + avoidX * 0.75) < 0.1 then oppCmd.moveDir = 0 end
        if dodgeDirY ~= 0 then
            oppCmd.moveY = dodgeDirY
        elseif blockedAhead and climbDirY ~= 0 then
            oppCmd.moveY = climbDirY
        else
            oppCmd.moveY = math.max(-1, math.min(1, (desiredY - bot.y) / 60))
        end
        oppCmd.refuelResumeRatio = Constants.FLY_FUEL_RESUME_RATIO
        contact = AIController.executeFlying(world, bot, oppCmd, dt, moveSpeedScale or 1.0)
    else
        local unsafeClose = AIController.isWeaponUnsafeClose(bot, dist, world, bot.x, bot.y + AIController.shoulderOffsetY(bot), bot.aimAngle)
        local minPref = targetIsBomber and 240 or Constants.NN_BOT_MIN_RANGE
        if isMelee then
            oppCmd.moveDir = dx >= 0 and 1 or -1
        elseif unsafeClose or math.abs(dx) < minPref then
            oppCmd.moveDir = dx > 0 and -1 or 1
        elseif math.abs(dx) > Constants.NN_BOT_MAX_RANGE then
            oppCmd.moveDir = dx > 0 and 1 or -1
        end
        local navActive, navKind = AIController.followNavPath(world, bot, brain, target.x, target.y, dt, oppCmd)
        local terrain = AIPerception.senseGroundTerrain(world, bot, oppCmd.moveDir)
        local allowCliff = isMelee or terrain.gapJumpable or (navActive and (navKind == "jump" or navKind == "drop" or navKind == "grapple"))
        if terrain.hazardAhead or (terrain.cliffAhead and not allowCliff) then
            oppCmd.moveDir = 0
        elseif terrain.cliffAhead and terrain.gapJumpable then
            oppCmd.jump = true
        elseif terrain.crouchUnder then
            oppCmd.crouch = true
        elseif terrain.wallAhead and terrain.wallClearable then
            oppCmd.jump = true
        end
        if terrain.onCatwalk and dy > 42 then oppCmd.dropThrough = true end
        if isMelee then
            bot.pounceCd = math.max(0, (bot.pounceCd or 0) - dt)
            if bot.onGround and (bot.pounceWindup or 0) > 0 then
                oppCmd.moveDir = 0
                bot.pounceWindup = bot.pounceWindup - dt
                if bot.pounceWindup <= 0 then
                    bot.pounceWindup = 0
                    bot.pounceCd = Constants.AI_POUNCE_COOLDOWN
                    local jv = bot.jumpVel or Constants.JUMP_SPEED_BASE
                    local tAir = math.max(0.25, (2 * jv) / ((world and world.gravity) or Constants.GRAVITY))
                    local maxLeap = (bot.speed or Constants.WALK_SPEED_BASE) * 1.45
                    bot.vx = math.max(-maxLeap, math.min(maxLeap, dx / tAir))
                    bot.vy = -jv
                    bot.onGround = false
                end
            elseif bot.onGround and bot.pounceCd <= 0 and dist >= Constants.AI_POUNCE_MIN_DIST and dist <= Constants.AI_POUNCE_MAX_DIST then
                bot.pounceWindup = Constants.AI_POUNCE_WINDUP
                oppCmd.moveDir = 0
            end
        elseif dy < -96 or (terrain.wallAhead and not terrain.wallClearable) then
            oppCmd.wantClimb = true
            oppCmd.climbTargetX = target.x
            oppCmd.climbTargetY = target.y - (target.h or 32)
        end
        AIController.updateStuckRecovery(bot, brain, oppCmd, dt, world)
        oppCmd.crouch = oppCmd.crouch or AIController.shouldCrouch(bot, ctx, oppCmd, false)
        contact = AIController.executeGround(world, bot, oppCmd, dt, moveSpeedScale or 1.0, Constants.CREATURE_GROUND_ACCEL)
    end
    applyArenaTileDamage(world, bot, contact)

    if isMelee then return end
    if isBomber then
        stepArenaActorWeapons(world, ctx, { bot, target }, bot, target, hasLOS, dist, false, dt, false)
        return
    end
    local muzzleY = bot.y + (bot.flying and -12 or AIController.shoulderOffsetY(bot))
    local baseAim = AIController.solveWeaponAim(bot, target, bot.x, muzzleY, dx, dy, world)
    local jitter = aimJitterRad or 0
    if jitter > 0 then
        bot._shotIdx = (bot._shotIdx or 0)
        local sway = math.sin((bot._shotIdx * 1.7 + (bot.x or 0) * 0.013) * 2.1) * jitter
        bot.aimAngle = baseAim + sway
    else
        bot.aimAngle = baseAim
    end
    local onScreen = math.abs(dx) <= Constants.NN_SIGHT_HALF_W and math.abs(dy) <= Constants.NN_SIGHT_HALF_H
    local wantFire = onScreen and hasLOS and not AIController.isWeaponUnsafeClose(bot, dist, world, bot.x, muzzleY, bot.aimAngle)
    if bot.weapon and bot.weapon.continuous then
        stepArenaActorWeapons(world, ctx, { bot, target }, bot, target, hasLOS, dist, wantFire, dt, false)
    else
        local wpn = bot.weapon
        local fireRate = ((wpn and wpn.rate) or Constants.TARGET_HIT_INTERVAL) * (fireRateMult or 1.0)
        AIController.updateWeaponWindup(bot, wantFire, dt, fireRate, function()
            bot._shotIdx = (bot._shotIdx or 0) + 1
            return fireArenaShot(world, ctx, bot, bot.aimAngle)
        end)
    end
end

-- =============================================================================
-- S-TIER PATCH-PROOF REWARD ARCHITECTURE
-- =============================================================================
function NNTrainer.getShapingScale(emaDmgFrac)
    local fadeAt = math.max(0.05, Constants.NN_SHAPING_FADE_DMG or 0.75)
    local raw = 1.0 - ((emaDmgFrac or 0) / fadeAt)
    if raw < 0 then return 0 elseif raw > 1 then return 1 else return raw end
end

function NNTrainer.getAdaptiveDeathPenalty(emaWinRate)
    local early = Constants.NN_REWARD_DEATH_EARLY or -400
    local full = Constants.NN_REWARD_DEATH or -800
    local wStart = Constants.NN_DEATH_SCALE_WIN_START or 0.25
    local wEnd = Constants.NN_DEATH_SCALE_WIN_END or 0.65
    local w = emaWinRate or 0
    if w <= wStart then return early end
    if w >= wEnd then return full end
    local t = (w - wStart) / math.max(0.01, wEnd - wStart)
    return early + (full - early) * t
end

function NNTrainer.initEpisodeTracking(agent, opponent)
    local dx = (opponent.x or 0) - (agent.x or 0)
    local dy = ((opponent.y or 0) - (opponent.h or 52) * 0.5) - ((agent.y or 0) - (agent.h or 52) * 0.5)
    local initDist = math.sqrt(dx * dx + dy * dy)
    agent.tilesVisitedCount = 0
    agent.shotsFiredCount = 0
    agent.effectiveGrapples = 0
    agent.closeMissRaw = 0
    agent.aimTrackRaw = 0
    agent.huntStartDist = initDist
    agent.huntEndDist = initDist
    agent._wasTethered = false
    agent._tetherStartX = agent.x or 0
    agent._tetherStartY = agent.y or 0
    agent._tetherCredited = false
    return {}
end

function NNTrainer.stepEpisodeTracking(world, agent, opponent, visitedTiles, dt)
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local tx = math.floor((agent.x or 0) / tilePx)
    local ty = math.floor(((agent.y or 0) - 8) / tilePx)
    local tKey = ty * 1024 + tx
    if not visitedTiles[tKey] then
        visitedTiles[tKey] = true
        agent.tilesVisitedCount = (agent.tilesVisitedCount or 0) + 1
    end

    local isTethered = (agent.tether ~= nil)
    if isTethered and not agent._wasTethered then
        agent._tetherStartX = agent.x or 0
        agent._tetherStartY = agent.y or 0
        agent._tetherCredited = false
    elseif isTethered and not agent._tetherCredited then
        local gdx = WorldGrid.shortestHorizontalDistance(agent.x or 0, agent._tetherStartX or 0, world)
        local gdy = (agent.y or 0) - (agent._tetherStartY or 0)
        if math.sqrt(gdx * gdx + gdy * gdy) >= (Constants.NN_GRAPPLE_MIN_DISP_PX or 128) then
            agent.effectiveGrapples = (agent.effectiveGrapples or 0) + 1
            agent._tetherCredited = true
        end
    end
    agent._wasTethered = isTethered

    if (opponent.hp or 0) <= 0 then
        agent.huntEndDist = math.min(agent.huntStartDist or 0, Constants.NN_HUNT_RANGE_PX or 500)
    else
        local dx = WorldGrid.shortestHorizontalDistance(opponent.x or 0, agent.x or 0, world)
        local dy = ((opponent.y or 0) - (opponent.h or 52) * 0.5) - ((agent.y or 0) - (agent.h or 52) * 0.5)
        local dist = math.sqrt(dx * dx + dy * dy)
        agent.huntEndDist = dist
        -- Sharp cos^4 sightline aim-alignment shaping (peaks strictly on target, zero floor-aim reward)
        if dt and dist > 1.0 and math.abs(dx) <= Constants.NN_SIGHT_HALF_W and math.abs(dy) <= Constants.NN_SIGHT_HALF_H then
            local aimAng = agent.aimAngle or 0
            local cosSim = math.cos(aimAng) * (dx / dist) + math.sin(aimAng) * (dy / dist)
            if cosSim > 0.0 then
                local s2 = cosSim * cosSim
                local rate = Constants.NN_REWARD_AIM_TRACK_PER_SEC or 4.5
                agent.aimTrackRaw = (agent.aimTrackRaw or 0) + (s2 * s2) * rate * dt
            end
        end
    end
end

function NNTrainer.computeEpisodeReward(agent, opponent, elapsedSec, rewardOpts)
    local shapingScale = (rewardOpts and rewardOpts.shapingScale ~= nil) and rewardOpts.shapingScale or 1.0
    local timeCost = (elapsedSec or 0) * Constants.NN_REWARD_TIME_PER_SEC
    local tileBonus = math.min(Constants.NN_REWARD_NEW_TILE_CAP, (agent.tilesVisitedCount or 0) * Constants.NN_REWARD_NEW_TILE)
    local huntBonus = 0
    if agent.huntStartDist ~= nil and agent.huntEndDist ~= nil then
        local rangePx = Constants.NN_HUNT_RANGE_PX or 500
        local phiStart = -math.max(0, agent.huntStartDist - rangePx) / 100.0
        local phiEnd = -math.max(0, agent.huntEndDist - rangePx) / 100.0
        huntBonus = (phiEnd - phiStart) * (Constants.NN_REWARD_HUNT_PER_100PX or 4.0)
        local hCap = Constants.NN_REWARD_HUNT_CAP or 20.0
        if huntBonus > hCap then huntBonus = hCap elseif huntBonus < -hCap then huntBonus = -hCap end
    end

    -- Role 1: Guards — strictly lexicographic: Allies Alive > Stay Alive > Kill Enemies
    if agent.isGuard then
        local ally = agent._trackedAlly
        local allyDmgFrac, allyDead = 0, false
        if ally then
            allyDmgFrac = (ally.damageTaken or 0) / math.max(1, ally.maxHP or Constants.HP_BASE)
            allyDead = (ally.hp or 0) <= 0
        end
        local selfDmgFrac = (agent.damageTaken or 0) / math.max(1, agent.maxHP or Constants.HP_BASE)
        local selfDead = (agent.hp or 0) <= 0
        local refMaxHP = math.max(1, (opponent and opponent.maxHP) or Constants.HP_BASE)
        local enemyDmgFrac = (agent.damageDealt or 0) / refMaxHP
        local enemiesKilled = agent.enemyKills or 0
        if enemiesKilled == 0 and opponent and (opponent.hp or 0) <= 0 and enemyDmgFrac >= Constants.NN_MIN_KILL_DMG_FRAC then
            enemiesKilled = 1
        end
        local reward = allyDmgFrac * Constants.NN_GUARD_REWARD_ALLY_DMG_PER_HP
            + (allyDead and Constants.NN_GUARD_REWARD_ALLY_DEATH or Constants.NN_GUARD_REWARD_ALLY_ALIVE)
            + selfDmgFrac * Constants.NN_GUARD_REWARD_SELF_DMG_PER_HP
            + (selfDead and Constants.NN_GUARD_REWARD_SELF_DEATH or 0)
            + enemyDmgFrac * Constants.NN_GUARD_REWARD_ENEMY_DMG_PER_HP
            + enemiesKilled * Constants.NN_GUARD_REWARD_ENEMY_KILL
            + timeCost
        if shapingScale > 0 then
            local closeMissBonus = math.min(Constants.NN_REWARD_CLOSE_MISS_CAP, agent.closeMissRaw or 0)
            local aimTrackBonus = math.min(Constants.NN_REWARD_AIM_TRACK_CAP or 12.0, agent.aimTrackRaw or 0)
            reward = reward + shapingScale * (tileBonus + closeMissBonus + aimTrackBonus + huntBonus)
        end
        return reward
    end

    -- Role 2: Kamikaze Probes — Max Enemy Damage, Min Ally Damage (ZERO death penalty on productive detonation!)
    if agent.aiBehavior == "flying_bomber" or agent.kind == "bomber_probe" then
        local refMaxHP = math.max(1, (opponent and opponent.maxHP) or Constants.HP_BASE)
        local enemyDmgFrac = (agent.damageDealt or 0) / refMaxHP
        local enemiesKilled = agent.enemyKills or 0
        local allyRefHP = math.max(1, (agent._trackedAlly and agent._trackedAlly.maxHP) or Constants.HP_BASE)
        local allyDmgFrac = (agent.allyDamageDealt or 0) / allyRefHP
        local allyKills = agent.allyKills or 0
        local wastedDeath = ((agent.hp or 0) <= 0 and enemyDmgFrac < Constants.NN_MIN_KILL_DMG_FRAC)
            and Constants.NN_BOMBER_REWARD_WASTED_DEATH or 0
        local reward = enemyDmgFrac * Constants.NN_BOMBER_REWARD_ENEMY_DMG_PER_HP
            + enemiesKilled * Constants.NN_BOMBER_REWARD_ENEMY_KILL
            + allyDmgFrac * Constants.NN_BOMBER_REWARD_ALLY_DMG_PER_HP
            + allyKills * Constants.NN_BOMBER_REWARD_ALLY_KILL
            + wastedDeath
            + timeCost
        if shapingScale > 0 then
            reward = reward + shapingScale * (huntBonus + tileBonus)
        end
        return reward
    end

    -- Standard Fighters (100% preserved exact #52d math!)
    local dmgTakenFrac = (agent.damageTaken or 0) / math.max(1, agent.maxHP or Constants.HP_BASE)
    local dmgDealtFrac = (agent.damageDealt or 0) / math.max(1, opponent.maxHP or Constants.HP_BASE)
    local deathPenalty = (rewardOpts and rewardOpts.deathPenalty ~= nil) and rewardOpts.deathPenalty or Constants.NN_REWARD_DEATH_EARLY

    local reward = dmgTakenFrac * Constants.NN_REWARD_DAMAGE_TAKEN_PER_MAX_HP
        + dmgDealtFrac * Constants.NN_REWARD_DAMAGE_DEALT_PER_MAX_HP
        + timeCost
    if (opponent.hp or 0) <= 0 and dmgDealtFrac >= Constants.NN_MIN_KILL_DMG_FRAC then
        reward = reward + Constants.NN_REWARD_KILL
    end
    if (agent.hp or 0) <= 0 then
        reward = reward + deathPenalty
    end

    if shapingScale > 0 then
        local grappleBonus = math.min(Constants.NN_REWARD_GRAPPLE_CAP, (agent.effectiveGrapples or 0) * Constants.NN_REWARD_GRAPPLE_SWING)
        local closeMissBonus = math.min(Constants.NN_REWARD_CLOSE_MISS_CAP, agent.closeMissRaw or 0)
        local aimTrackBonus = math.min(Constants.NN_REWARD_AIM_TRACK_CAP or 12.0, agent.aimTrackRaw or 0)
        reward = reward + shapingScale * (tileBonus + grappleBonus + closeMissBonus + aimTrackBonus + huntBonus)
    end

    -- Anti-pacifist non-engagement timeout penalty (strictly opt-in during ES search; leaves unit test #52d untouched!)
    if rewardOpts and rewardOpts.antiPacifist and (agent.hp or 0) > 0 and (opponent.hp or 0) > 0 then
        reward = reward - (1.0 - math.min(1.0, dmgDealtFrac * 2.5)) * 180.0
    end
    return reward
end

local _evalAgentBrain = nil
local _evalOppBrain = nil

local function stepArenaExtraUnits(world, ctx, fighters, dt)
    if #fighters <= 2 then return end
    for fi = 3, #fighters do
        local unit = fighters[fi]
        if unit and (unit.hp or 0) > 0 then
            local bestFoe, bestD2 = nil, math.huge
            for fj = 1, #fighters do
                local cand = fighters[fj]
                if cand and cand ~= unit and (cand.hp or 0) > 0 and Factions.isHostile(unit, cand) then
                    local udx = WorldGrid.shortestHorizontalDistance(cand.x, unit.x, world)
                    local udy = cand.y - unit.y
                    local d2 = udx * udx + udy * udy
                    if d2 < bestD2 then bestD2 = d2; bestFoe = cand end
                end
            end
            if bestFoe then
                local udx = WorldGrid.shortestHorizontalDistance(bestFoe.x, unit.x, world)
                local udy = (bestFoe.y - bestFoe.h * 0.5) - (unit.y - unit.h * 0.5)
                local udist = math.sqrt(udx * udx + udy * udy)
                local uLOS = AIPerception.hasLineOfSight(world, unit.x, unit.y - unit.h * 0.5, bestFoe.x, bestFoe.y - bestFoe.h * 0.5)
                stepSparringBot(world, unit, ctx, bestFoe, uLOS, udx, udy, udist, dt, 1.35, 0.65, 0.08)
            end
        end
    end
end

-- Steps 1 fixed physics tick of an arena duel or multi-unit Guard/Bomber squad bout
-- (shared bit-for-bit by headless training & Watch Lab).
function NNTrainer.stepBoutTick(world, ctx, fighters, agent, opponent, agentNN, oppNN, stage, visitedTiles, dt)
    FloatingPlatforms.updateAll(world, dt)

    -- Pick nearest live hostile as primary focus if primary opponent died in multi-enemy bout
    local focusOpp = opponent
    if (not focusOpp or (focusOpp.hp or 0) <= 0) and #fighters > 2 then
        local bestD2 = math.huge
        for fi = 1, #fighters do
            local f = fighters[fi]
            if f and f ~= agent and (f.hp or 0) > 0 and Factions.isHostile(agent, f) then
                local fdx = WorldGrid.shortestHorizontalDistance(f.x, agent.x, world)
                local fdy = f.y - agent.y
                local d2 = fdx * fdx + fdy * fdy
                if d2 < bestD2 then bestD2 = d2; focusOpp = f end
            end
        end
    end

    local dx = WorldGrid.shortestHorizontalDistance(focusOpp.x, agent.x, world)
    local dy = (focusOpp.y - focusOpp.h * 0.5) - (agent.y - agent.h * 0.5)
    local dist = math.sqrt(dx * dx + dy * dy)
    local hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, focusOpp.x, focusOpp.y - focusOpp.h * 0.5)

    local cmd = NNTrainer.stepActorWithNN(world, agent, ctx, focusOpp, hasLOS, dx, dy, dist, agentNN, dt)
    stepArenaActorWeapons(world, ctx, fighters, agent, focusOpp, hasLOS, dist, cmd.fire, dt, true)

    -- Step primary opponent
    if (opponent.hp or 0) > 0 then
        local odx = WorldGrid.shortestHorizontalDistance(agent.x, opponent.x, world)
        local ody = (agent.y - agent.h * 0.5) - (opponent.y - opponent.h * 0.5)
        local odist = math.sqrt(odx * odx + ody * ody)
        if stage == 1 then
            stepSparringBot(world, opponent, ctx, agent, hasLOS, odx, ody, odist, dt,
                Constants.NN_STAGE1_BOT_FIRE_MULT, Constants.NN_STAGE1_BOT_SPEED, Constants.NN_STAGE1_BOT_JITTER)
        elseif stage == 2 or not oppNN then
            stepSparringBot(world, opponent, ctx, agent, hasLOS, odx, ody, odist, dt,
                Constants.NN_STAGE2_BOT_FIRE_MULT, Constants.NN_STAGE2_BOT_SPEED, Constants.NN_STAGE2_BOT_JITTER)
        else
            local oCmd = NNTrainer.stepActorWithNN(world, opponent, ctx, agent, hasLOS, odx, ody, odist, oppNN, dt)
            stepArenaActorWeapons(world, ctx, fighters, opponent, agent, hasLOS, odist, oCmd.fire, dt, false)
        end
    end

    -- Step any extra squad units (tracked Ally, 2nd Hostile) cleanly against their nearest live foe
    stepArenaExtraUnits(world, ctx, fighters, dt)

    stepArenaProjectiles(world, ctx, fighters, dt)
    for fi = 1, #fighters - 1 do
        for fj = fi + 1, #fighters do
            resolveArenaBodyContact(world, fighters[fi], fighters[fj])
        end
    end
    -- Trigger living-bomb death detonation immediately for any fallen Bomber Probe
    for fi = 1, #fighters do
        local f = fighters[fi]
        if f and (f.hp or 0) <= 0 and not f._detonated and (f.aiBehavior == "flying_bomber" or f.kind == "bomber_probe") then
            stepArenaActorWeapons(world, ctx, fighters, f, focusOpp, hasLOS, dist, false, dt, false)
        end
    end
    NNTrainer.stepEpisodeTracking(world, agent, focusOpp, visitedTiles, dt)
end

-- Fast zero-rebuild arena clone for CRN rollouts: copies the FFI tile grid and
-- resets dynamic floating platforms while sharing the immutable pre-baked NavGraph.
local function cloneArenaWorld(base)
    local gridBytes = base.W * base.H
    local tilesCopy = ffi.new("uint8_t[?]", gridBytes)
    ffi.copy(tilesCopy, base.tiles, gridBytes)
    local platsCopy = {}
    local basePlats = base.floatingPlatforms
    if basePlats then
        for i = 1, #basePlats do
            local p = basePlats[i]
            platsCopy[i] = {
                x = p.homeX, y = p.homeY, homeX = p.homeX, homeY = p.homeY,
                w = p.w, h = p.h, vx = 0, vy = 0,
                mass = p.mass, kSpring = p.kSpring, cDamp = p.cDamp,
                kHoriz = p.kHoriz, cHoriz = p.cHoriz, restitution = p.restitution,
            }
        end
    end
    return {
        W = base.W, H = base.H, TILE = base.TILE, noWrap = base.noWrap,
        archetype = base.archetype,
        planetLevel = base.planetLevel, planetLevelScale = base.planetLevelScale,
        gravity = base.gravity, gravityMult = base.gravityMult,
        tiles = tilesCopy, bg = base.bg,
        floatingPlatforms = platsCopy,
        node = base.node,
        spawnA = base.spawnA, spawnB = base.spawnB,
        navGraph = base.navGraph,
    }
end

-- Runs one deterministic domain-randomized episode and returns (scalarFitness, metrics).
function NNTrainer.evaluateCandidate(weights, stage, episodeSeed, opponentWeights, rewardOpts, forceSide, archetypeOverride, agentMorph, oppMorph, forceLevel, forceGravMult, prebuiltWorld, allowSquads)
    -- Seed math.random deterministically per episode so rollCrit & 50%..150% damage rolls obey true CRN!
    math.randomseed(math.max(1, math.floor(math.abs(episodeSeed or 1))))
    local world = prebuiltWorld and cloneArenaWorld(prebuiltWorld) or NNTrainer.buildArenaWorld(episodeSeed, forceSide, archetypeOverride, forceLevel, forceGravMult)
    local ctx = { world = world, projectiles = {}, enemies = {}, guards = {} }

    local agent, opponent, fighters = buildArenaScenario(world, ctx, episodeSeed, agentMorph, oppMorph, allowSquads)
    if not _evalAgentBrain then _evalAgentBrain = NNEngine.newBrain(weights) end
    _evalAgentBrain.weights = weights
    NNEngine.resetBrain(_evalAgentBrain)
    local agentNN = _evalAgentBrain

    local oppNN = nil
    if stage >= 3 and opponentWeights then
        if not _evalOppBrain then _evalOppBrain = NNEngine.newBrain(opponentWeights) end
        _evalOppBrain.weights = opponentWeights
        NNEngine.resetBrain(_evalOppBrain)
        oppNN = _evalOppBrain
    end

    local dt = Constants.NN_SIM_DT
    local maxSteps = math.floor(Constants.NN_EPISODE_SECONDS / dt)
    local elapsedSec = 0
    local visitedTiles = NNTrainer.initEpisodeTracking(agent, opponent)

    local function allHostilesDead()
        if agent._trackedEnemies then
            for ei = 1, #agent._trackedEnemies do
                if (agent._trackedEnemies[ei].hp or 0) > 0 then return false end
            end
            return true
        end
        return (opponent.hp or 0) <= 0
    end

    for _ = 1, maxSteps do
        if agent.hp <= 0 or allHostilesDead() then
            break
        end
        elapsedSec = elapsedSec + dt
        NNTrainer.stepBoutTick(world, ctx, fighters, agent, opponent, agentNN, oppNN, stage, visitedTiles, dt)
    end

    local reward = NNTrainer.computeEpisodeReward(agent, opponent, elapsedSec, rewardOpts)
    local dmgDealtFrac = (agent.damageDealt or 0) / math.max(1, opponent.maxHP or Constants.HP_BASE)
    local metrics = {
        dmgDealtFrac = dmgDealtFrac,
        won = ((opponent.hp or 0) <= 0 and dmgDealtFrac >= Constants.NN_MIN_KILL_DMG_FRAC) and 1 or 0,
        died = ((agent.hp or 0) <= 0) and 1 or 0,
        archetype = world.archetype,
        agentMorph = agent.kind,
        oppMorph = opponent.kind,
    }
    return reward, metrics
end

-- Picks deterministic CRN opponent for Stage 3 PFSP League Self-Play:
--   Arena 0: Latest self (50%)
--   Arena 1: 70% PFSP-weighted Hall-of-Fame snapshot (35% total) / 30% full scripted bot (15% total)
local function selectLeagueOpponent(opt, arenaIdx)
    if opt.stage < 3 then
        return opt.stage, nil, nil
    end
    if arenaIdx == 0 then
        return 3, opt.mean, nil
    end
    local slot = (opt.gen * 7 + arenaIdx * 13) % 10
    if slot < 3 then
        return 2, nil, nil
    end
    local hIdx = NNEngine.selectPFSPIndex(opt, opt.gen * 97 + arenaIdx * 31 + 1)
    return 3, opt.hallOfFame[hIdx], hIdx
end

-- Fixed 8-biome held-out OOD validation suite spanning ALL archetypes, gravity extremes & all 3 morphologies.
local VAL_SUITE = {
    { arch = "frontier_hills",      side =  1, aM = "raider",  oM = "raider",  lvl =  1, g = 1.00 },
    { arch = "subterranean_cavern", side = -1, aM = "raider",  oM = "stalker", lvl =  6, g = 1.00 },
    { arch = "canopy_forest",       side =  1, aM = "raider",  oM = "drone",   lvl = 10, g = 0.85 },
    { arch = "sky_archipelago",     side = -1, aM = "drone",        oM = "bomber_probe", lvl = 12, g = 0.60 },
    { arch = "cryo_mag_rink",       side =  1, aM = "guard",        oM = "raider",       lvl =  8, g = 1.00 },
    { arch = "ricochet_pinball",    side = -1, aM = "raider",       oM = "raider",       lvl = 15, g = 1.40 },
    { arch = "gravity_anomaly",     side =  1, aM = "raider",       oM = "raider",       lvl = 18, g = 1.00 },
    { arch = "vertical_shaft",      side = -1, aM = "bomber_probe", oM = "raider",       lvl = 22, g = 0.70 },
}

function NNTrainer.evaluateValidation(opt)
    local rOpts = {
        shapingScale = NNTrainer.getShapingScale(opt.emaDmgFrac or 0),
        deathPenalty = NNTrainer.getAdaptiveDeathPenalty(opt.emaWinRate or 0),
    }
    local evalStage = math.min(2, opt.stage or 1)
    local sumFit, sumDmg, sumWin = 0, 0, 0
    local nVal = math.min(Constants.NN_VAL_ARENAS, #VAL_SUITE)
    local reps = 2 -- 2 deterministic seeds per biome = 16 balanced bouts
    local perBiome = {}
    for i = 1, nVal do
        local s = VAL_SUITE[i]
        local bFit, bDmg, bWin = 0, 0, 0
        for rep = 1, reps do
            local seed = 90000 + i * 7919 + (rep - 1) * 104729
            local f, m = NNTrainer.evaluateCandidate(
                opt.mean, evalStage, seed, nil, rOpts, s.side, s.arch, s.aM, s.oM, s.lvl, s.g
            )
            bFit = bFit + f
            bDmg = bDmg + m.dmgDealtFrac
            bWin = bWin + m.won
        end
        bFit = bFit / reps; bDmg = bDmg / reps; bWin = bWin / reps
        sumFit = sumFit + bFit
        sumDmg = sumDmg + bDmg
        sumWin = sumWin + bWin
        perBiome[i] = { arch = s.arch, fit = bFit, dmg = bDmg, won = bWin }
    end
    math.randomseed(os.time())
    return sumFit / nVal, sumDmg / nVal, sumWin / nVal, perBiome
end

local STAGE1_ARCHETYPES = {
    "frontier_hills",
    "subterranean_cavern",
    "cryo_mag_rink",
    "ricochet_pinball",
    "gravity_anomaly",
    "vertical_shaft",
}

-- Automatic Domain Randomization (ADR) curriculum envelope:
--   Stage 1: ground-connected arenas, Lv.1..8, 0.85G..1.15G, 80% Raider / 10% Stalker / 10% Probe
--   Stage 2/3: ALL 8 archetypes (incl. abysses), Lv.1..25, 0.50G..1.55G, 60% Raider / 20% Stalker / 20% Probe
function NNTrainer.sampleCurriculumArenaConfig(opt, arenaIdx)
    local rng = Random.new((opt.gen or 0) * 131 + arenaIdx * 1009 + 17)
    local stage = opt.stage or 1
    if stage <= 1 then
        local arch = STAGE1_ARCHETYPES[((opt.gen or 0) + arenaIdx * 2) % #STAGE1_ARCHETYPES + 1]
        local lvl = rng:int(1, 8)
        local grav = (rng:next() < 0.5) and 1.0 or (0.85 + rng:next() * 0.30)
        local rA, rO = rng:next(), rng:next()
        local aM = rA < 0.80 and "raider" or (rA < 0.90 and "stalker" or "drone")
        local oM = rO < 0.80 and "raider" or (rO < 0.90 and "stalker" or "drone")
        return arch, lvl, grav, aM, oM
    end
    local nArch = #NNTrainer.ARENA_ARCHETYPES
    local arch = NNTrainer.ARENA_ARCHETYPES[((opt.gen or 0) + arenaIdx * 3) % nArch + 1]
    local lvl = rng:int(Constants.NN_ARENA_MIN_LEVEL, Constants.NN_ARENA_MAX_LEVEL)
    local grav = (rng:next() < Constants.NN_GRAV_DEFAULT_PROB) and 1.0
        or (Constants.NN_GRAV_MIN_MULT + rng:next() * (Constants.NN_GRAV_MAX_MULT - Constants.NN_GRAV_MIN_MULT))
    return arch, lvl, grav, nil, nil
end

function NNTrainer.runGeneration(opt)
    local numPairs = Constants.NN_ES_PAIRS
    local results = {}
    local evalArenas = math.max(1, Constants.NN_EVAL_ARENAS or 1)
    local baseArenaSeed = opt.gen * 97 + 13

    local rewardOpts = {
        shapingScale = NNTrainer.getShapingScale(opt.emaDmgFrac or 0),
        deathPenalty = (opt.stage < 3) and -180 or NNTrainer.getAdaptiveDeathPenalty(opt.emaWinRate or 0),
        antiPacifist = true,
    }

    local arenaStage, arenaOpp, arenaHofIdx, arenaWorlds, arenaAM, arenaOM = {}, {}, {}, {}, {}, {}
    for a = 0, evalArenas - 1 do
        arenaStage[a], arenaOpp[a], arenaHofIdx[a] = selectLeagueOpponent(opt, a)
        local side = (a % 2 == 0) and 1 or -1
        local arch, lvl, grav, aM, oM = NNTrainer.sampleCurriculumArenaConfig(opt, a)
        arenaWorlds[a] = NNTrainer.buildArenaWorld(baseArenaSeed + a * 10007, side, arch, lvl, grav)
        arenaAM[a], arenaOM[a] = aM, oM
    end

    -- Rotate deterministically across curriculum archetypes with strict L/R parity
    local sumDmgFrac, sumWins, totalRollouts = 0, 0, 0
    for p = 1, numPairs do
        local pairSeed = NNEngine.nextSeed(opt)
        local wPos = NNEngine.sampleCandidate(opt, pairSeed, 1)
        local sumPos = 0
        for a = 0, evalArenas - 1 do
            local side = (a % 2 == 0) and 1 or -1
            local fit, m = NNTrainer.evaluateCandidate(wPos, arenaStage[a], baseArenaSeed + a * 10007, arenaOpp[a], rewardOpts, side, nil, arenaAM[a], arenaOM[a], nil, nil, arenaWorlds[a], true)
            sumPos = sumPos + fit
            sumDmgFrac = sumDmgFrac + m.dmgDealtFrac
            sumWins = sumWins + m.won
            totalRollouts = totalRollouts + 1
            if arenaHofIdx[a] then NNEngine.recordHofResult(opt, arenaHofIdx[a], m.won == 1) end
        end
        local wNeg = NNEngine.sampleCandidate(opt, pairSeed, -1)
        local sumNeg = 0
        for a = 0, evalArenas - 1 do
            local side = (a % 2 == 0) and 1 or -1
            local fit, m = NNTrainer.evaluateCandidate(wNeg, arenaStage[a], baseArenaSeed + a * 10007, arenaOpp[a], rewardOpts, side, nil, arenaAM[a], arenaOM[a], nil, nil, arenaWorlds[a], true)
            sumNeg = sumNeg + fit
            sumDmgFrac = sumDmgFrac + m.dmgDealtFrac
            sumWins = sumWins + m.won
            totalRollouts = totalRollouts + 1
            if arenaHofIdx[a] then NNEngine.recordHofResult(opt, arenaHofIdx[a], m.won == 1) end
        end
        results[p] = { seed = pairSeed, fitPos = sumPos / evalArenas, fitNeg = sumNeg / evalArenas }
    end

    local meanFit, genBest = NNEngine.applyESUpdate(opt, results)

    local genDmgFrac = totalRollouts > 0 and (sumDmgFrac / totalRollouts) or 0
    local genWinRate = totalRollouts > 0 and (sumWins / totalRollouts) or 0
    local alpha = Constants.NN_EMA_ALPHA
    local keep = 1.0 - alpha
    opt.emaDmgFrac = (opt.emaDmgFrac or 0) * keep + genDmgFrac * alpha
    opt.emaWinRate = (opt.emaWinRate or 0) * keep + genWinRate * alpha

    opt.stageGens = (opt.stageGens or 0) + 1
    opt.emaFit = opt.emaFit and (opt.emaFit * keep + meanFit * alpha) or meanFit
    if opt.gen % 10 == 0 then
        local vFit, vDmg, vWin, perBiome = NNTrainer.evaluateValidation(opt)
        opt.valFit, opt.valDmg, opt.valWin, opt.valPerBiome = vFit, vDmg, vWin, perBiome
        local valScore = vFit + vDmg * 250.0 + vWin * 250.0
        if valScore > (opt.bestScore or -math.huge) then
            opt.bestScore = valScore
            opt.bestFitness = vFit
            opt.best = NNEngine.cloneWeights(opt.mean)
        end
    elseif opt.stageGens >= 5 and opt.emaFit > (opt.bestFitness or -math.huge) and opt.valFit == nil then
        opt.bestFitness = opt.emaFit
        opt.best = NNEngine.cloneWeights(opt.mean)
    end
    -- Online Anchor Replay inside continual fine-tuning keeps aiming, pit-jumping & ecosystem reflexes sharp!
    if opt.fineTune and opt.gen % 4 == 0 and NNTrainer.runAnchorReplayStep then
        NNTrainer.runAnchorReplayStep(opt, opt.gen * 173 + 29)
    end
    if opt.stage == 1 and opt.stageGens >= Constants.NN_STAGE_MIN_GENS and opt.emaFit >= Constants.NN_STAGE1_THRESHOLD then
        opt.stage = 2
        opt.stageGens = 0
        opt.emaFit = nil
        opt.bestFitness = -math.huge
        opt.bestScore = -math.huge
    elseif opt.stage == 2 and opt.stageGens >= Constants.NN_STAGE_MIN_GENS and opt.emaFit >= Constants.NN_STAGE2_THRESHOLD then
        opt.stage = 3
        opt.stageGens = 0
        opt.emaFit = nil
        opt.bestFitness = -math.huge
        opt.bestScore = -math.huge
    end

    NNEngine.saveCheckpoint(opt.mean, {
        gen = opt.gen,
        step = opt.step,
        stage = opt.stage,
        valFit = opt.valFit,
        valDmg = opt.valDmg,
        valWin = opt.valWin,
        stageGens = opt.stageGens,
        emaFit = opt.emaFit,
        emaDmgFrac = opt.emaDmgFrac,
        emaWinRate = opt.emaWinRate,
        bestFitness = opt.bestFitness,
        meanFitness = meanFit,
        schema = SCHEMA_META,
    })
    return meanFit, genBest
end

-- =============================================================================
-- PRIVILEGED TEACHER ORACLE & ONLINE DAgger DISTILLATION (v0.27.0)
-- Phase 1 of the AlphaStar / ANYmal Two-Phase Pipeline:
--   The Teacher uses privileged AIBrain + NavGraph + exact gravity-field lead
--   DURING TRAINING ONLY. The Student ONLY sees the 96 fair player-parity
--   1920x1080 inputs. DAgger rolls out the student itself (beta: 0 -> 0.85) so
--   covariate shift vanishes before Phase 2 OpenAI ES + PFSP League Self-Play!
-- =============================================================================
local function findBestGrappleAnchor(world, actor, targetX, targetY)
    local hook = actor.grapple
    if not hook or (actor.aiGrappleCd or 0) > 0 then return nil, nil end
    local sx = actor.x or 0
    local sy = (actor.y or 0) + AIController.shoulderOffsetY(actor)
    local maxR = hook.range or 260
    local bestX, bestY, bestScore = nil, nil, -math.huge
    local aimPref = math.atan2((targetY - 90) - sy, WorldGrid.shortestHorizontalDistance(targetX, sx, world))
    for i = 0, 11 do
        local ang = -math.pi + (i / 12) * math.pi -- upper hemisphere
        local dx, dy = math.cos(ang), math.sin(ang)
        for dist = 48, maxR, 24 do
            local px = WorldGrid.wrapPixelX(sx + dx * dist, world)
            local py = sy + dy * dist
            local tx = math.floor(px / Constants.TILE_SIZE)
            local ty = math.floor(py / Constants.TILE_SIZE)
            local mode = WorldGrid.getGrappleMode(world, tx, ty)
            local isLedgeTop = WorldGrid.isSolid(world, tx, ty) and not WorldGrid.isSolid(world, tx, ty - 1)
            if mode == "retract" or isLedgeTop then
                local aimY = isLedgeTop and ((ty - 0.35) * Constants.TILE_SIZE) or py
                local align = math.cos(ang - aimPref)
                local score = align * 2.0 + (mode == "retract" and 0.4 or 0.25) - (aimY - sy) * 0.002
                if score > bestScore then
                    bestScore = score
                    bestX, bestY = px, aimY
                end
                break
            end
        end
    end
    return bestX, bestY
end

function NNTrainer.queryTeacherAction(world, actor, ctx, target, hasLOS, dx, dy, dist, targetOut)
    for j = 0, 11 do targetOut[j] = 0.0 end
    local isMelee = (actor.aiBehavior == "melee_leap" or actor.kind == "stalker")
    local brain = actor.brain or AIBrain.new(actor.kind or "raider")
    actor.brain = brain
    local targetOnScreen = target ~= nil and (target.hp or 0) > 0
        and math.abs(dx or 0) <= Constants.NN_SIGHT_HALF_W and math.abs(dy or 0) <= Constants.NN_SIGHT_HALF_H

    -- Defaults (safe neutral grounded stance)
    targetOut[2] = -0.65 -- jump off
    targetOut[3] = -0.65 -- crouch off
    targetOut[4] = -0.75 -- drop off
    targetOut[7] = -0.75 -- fire off
    targetOut[8] = -0.75 -- grapple off
    targetOut[9] = 0.0
    targetOut[10] = -0.85
    targetOut[11] = -0.75 -- utility/gadget/interact off

    -- Ecological Drive Dispatch (SURVIVE/FLEE & FORAGE/SOCIAL modes on the exact same brain!)
    local drives = actor.drives
    local fleeMode = drives and (drives.survive or 0) > 0.75 and (drives.hunt or 0) < 0.25
    local forageMode = drives and ((drives.forage or 0) > 0.70 or (drives.social or 0) > 0.70) and (drives.hunt or 0) < 0.25 and actor.ecoWaypoint ~= nil
    if fleeMode and targetOnScreen then
        local awayDir = (dx >= 0) and -1 or 1
        if actor.flying then
            targetOut[0] = awayDir * 0.90
            local minSafeY, maxSafeY = 96, ((world and world.H or 28) - 4) * ((world and world.TILE) or Constants.TILE_SIZE)
            local desY = math.max(minSafeY, math.min(maxSafeY, (target.y - 140)))
            targetOut[1] = math.max(-0.90, math.min(0.90, (desY - actor.y) / 60))
            return targetOut
        end
        local cmd = AIController.newCommand()
        cmd.moveDir = awayDir
        local terrain = AIPerception.senseGroundTerrain(world, actor, awayDir)
        if terrain.hazardAhead or (terrain.cliffAhead and not terrain.gapJumpable) then
            cmd.moveDir = -awayDir; cmd.jump = true
        elseif terrain.cliffAhead and terrain.gapJumpable then
            cmd.jump = true
        elseif terrain.crouchUnder then
            cmd.crouch = true
        elseif terrain.wallAhead then
            cmd.jump = true
        end
        targetOut[0] = cmd.moveDir * 0.90
        targetOut[2] = cmd.jump and 0.85 or -0.65
        targetOut[3] = (cmd.crouch or AIController.shouldCrouch(actor, ctx, cmd, false)) and 0.85 or -0.65
        targetOut[5] = -awayDir * 0.85 -- watch the predator while escaping
        targetOut[7] = (dist < 110 and not isMelee) and 0.80 or -0.75 -- only fight back if cornered
        return targetOut
    elseif forageMode then
        local wp = actor.ecoWaypoint
        local wdx = WorldGrid.shortestHorizontalDistance(wp.x, actor.x or 0, world)
        local wdy = wp.y - (actor.y or 0)
        local wDist = math.sqrt(wdx * wdx + wdy * wdy)
        if actor.flying then
            targetOut[0] = math.max(-0.90, math.min(0.90, wdx / 96))
            targetOut[1] = math.max(-0.90, math.min(0.90, wdy / 64))
            targetOut[11] = (wDist <= 56) and 0.85 or -0.75
            return targetOut
        end
        local cmd = AIController.newCommand()
        cmd.moveDir = (math.abs(wdx) > 18) and (wdx > 0 and 1 or -1) or 0
        AIController.followNavPath(world, actor, brain, wp.x, wp.y, Constants.NN_SIM_DT, cmd)
        local terrain = AIPerception.senseGroundTerrain(world, actor, cmd.moveDir)
        if terrain.cliffAhead and terrain.gapJumpable then cmd.jump = true
        elseif terrain.crouchUnder then cmd.crouch = true
        elseif terrain.wallAhead then cmd.jump = true end
        if terrain.onCatwalk and wdy > 42 then cmd.dropThrough = true end
        targetOut[0] = (cmd.moveDir or 0) * 0.85
        targetOut[2] = cmd.jump and 0.85 or -0.65
        targetOut[3] = cmd.crouch and 0.85 or -0.65
        targetOut[4] = cmd.dropThrough and 0.85 or -0.75
        targetOut[5] = (wdx >= 0) and 0.85 or -0.85
        targetOut[11] = (wDist <= 56) and 0.85 or -0.75 -- trigger forage/mate/interact on arrival
        return targetOut
    end

    if not targetOnScreen then
        local dir = ((world.W * world.TILE * 0.5) >= (actor.x or 0)) and 1 or -1
        targetOut[0] = dir * 0.65
        targetOut[5] = dir * 0.85
        targetOut[6] = 0.0
        return targetOut
    end

    -- 1. Aim: exact ballistic gravity-arc + velocity lead + gravity-anomaly field compensation across all 8 weapons!
    local isBomber = (actor.aiBehavior == "flying_bomber" or actor.kind == "bomber_probe")
    local targetIsBomber = (target.aiBehavior == "flying_bomber" or target.kind == "bomber_probe")
    local shoulderY = actor.flying and -12 or AIController.shoulderOffsetY(actor)
    local muzzleX = actor.x or 0
    local muzzleY = (actor.y or 0) + shoulderY
    local aimAngle
    if isMelee or isBomber then
        aimAngle = math.atan2(dy - 24, dx)
    else
        local wpn = actor.weapon
        if wpn and wpn.continuous then
            aimAngle = math.atan2(dy, dx)
        else
            local isEnergy = (wpn and (wpn.sub == "plasma" or wpn.sub == "laser" or wpn.projectileType == "energy")) or (not actor.hasGear and actor.flying)
            local projMass = (wpn and wpn.projMass) or ((isEnergy and Constants.LASER_MASS or Constants.BALLISTIC_MASS) * (actor.batteryMult or 1.0))
            local shotDmg = (wpn and wpn.energyPerShot) or actor.shotEnergy or Constants.WEAPON_RAW_DPS_BASE
            local pellets = math.max(1, (wpn and wpn.pellets) or actor.pellets or 1)
            local launchSpeed
            local grav
            if wpn and (WeaponComponents.hasComponent(wpn, "thruster") or wpn.sub == "rocket" or wpn.sub == "homing") then
                local isHm = WeaponComponents.hasComponent(wpn, "homing") or wpn.sub == "homing"
                if wpn.accelRocket or (not isHm and wpn.sub == "rocket") then
                    local a = wpn.rocketAccel or Constants.ROCKET_BASE_THRUST_ACCEL
                    local ls = wpn.launchEnergyShare or Constants.ROCKET_LAUNCH_ENERGY_SHARE
                    local v0 = Physics.projectileSpeedFromEnergy((shotDmg * ls) / pellets, projMass)
                    local distR = math.max(1, math.sqrt(dx * dx + dy * dy))
                    local tFlight = (-v0 + math.sqrt(v0 * v0 + 2 * a * distR)) / math.max(1, a)
                    launchSpeed = distR / math.max(0.05, tFlight)
                    grav = 0
                else
                    local ls = wpn.launchEnergyShare or Constants.HOMING_LAUNCH_ENERGY_SHARE
                    launchSpeed = Physics.projectileSpeedFromEnergy((shotDmg * ls) / pellets, projMass)
                        + 0.5 * (wpn.rocketAccel or Constants.HOMING_BASE_THRUST_ACCEL) * 0.35
                    grav = ((world and world.gravity) or Constants.GRAVITY) * 0.35
                end
            else
                launchSpeed = Physics.projectileSpeedFromEnergy(shotDmg / pellets, projMass)
                grav = isEnergy and 0 or ((world and world.gravity) or Constants.GRAVITY)
            end
            local midX = (muzzleX + (target.x or muzzleX)) * 0.5
            local midY = (muzzleY + (target.y or muzzleY) - (target.h or 52) * 0.5) * 0.5
            local gax, gay = 0, 0
            if not isEnergy and world then
                gax, gay = Physics.sampleGravityFieldAccel(world, midX, midY)
            end
            local effTarget = {
                x = target.x, y = target.y, h = target.h,
                vx = (target.vx or 0) - gax * 0.25,
                vy = (target.vy or 0),
            }
            aimAngle = AIPerception.solveAimAngle(muzzleX, muzzleY, effTarget, launchSpeed, grav + gay * 0.5, world)
        end
    end
    targetOut[5] = math.cos(aimAngle) * 0.90
    targetOut[6] = math.sin(aimAngle) * 0.90

    -- 2. Movement & Morphology-Specific Control (incl. Newtonian Probe fuel/refueling & Bomber diving)
    if actor.flying then
        local maxFuel = actor.maxFuel or Constants.FLY_FUEL_MAX
        local curFuel = (actor.fuel ~= nil) and actor.fuel or maxFuel
        if curFuel <= maxFuel * Constants.FLY_FUEL_LAND_RATIO then
            actor.refueling = true
        elseif actor.refueling and curFuel >= maxFuel * Constants.FLY_FUEL_RESUME_RATIO then
            actor.refueling = false
        end
        if actor.refueling and not actor.onGround then
            targetOut[0] = (dx >= 0 and -0.45 or 0.45)
            targetOut[1] = 0.85 -- descend gently to land and refuel
            targetOut[7] = (not isBomber and hasLOS) and 0.80 or -0.75
            return targetOut
        end
        local targetDirX = 0
        local bomberGoalX, bomberGoalY = nil, nil
        if isBomber then
            bomberGoalX, bomberGoalY = AIController.computeBomberDiveGoal(world, actor, ctx, target)
            local bdx = WorldGrid.shortestHorizontalDistance(bomberGoalX, actor.x, world)
            targetDirX = bdx >= 0 and 0.92 or -0.92
        elseif dist > (targetIsBomber and 320 or 260) then
            targetDirX = dx > 0 and 0.85 or -0.85
        elseif dist < (targetIsBomber and 240 or 120) then
            targetDirX = dx > 0 and -0.85 or 0.85
        else
            targetDirX = ((brain.strafeDir or 1) >= 0) and 0.55 or -0.55
        end
        local avoidX, avoidY, blockedAhead, climbDirY = AIPerception.senseFlyingAvoidance(world, actor, targetDirX)
        local dodgeDirY = isBomber and 0 or AIController.senseFlyingThreatDodge(actor, ctx)
        local mvX = math.max(-0.92, math.min(0.92, targetDirX + avoidX * 0.7))
        local minSafeY = 96
        local maxSafeY = ((world and world.H or 28) - 4) * ((world and world.TILE) or Constants.TILE_SIZE)
        local desiredY = (bomberGoalY ~= nil)
            and math.max(minSafeY, math.min(maxSafeY, bomberGoalY + avoidY * 50))
            or math.max(minSafeY, math.min(maxSafeY, (target.y - 100) + avoidY * 70))
        if not hasLOS then
            local losY = AIPerception.findFlyingLOSAltitude(world, actor, target)
            if losY then desiredY = math.max(minSafeY, math.min(maxSafeY, losY)) end
        end
        local mvY
        if actor.y <= minSafeY + 24 then
            mvY = 0.85 -- stay strictly beneath sky ceiling
        elseif dodgeDirY ~= 0 then
            mvY = dodgeDirY * 0.92
        elseif blockedAhead and climbDirY ~= 0 then
            mvY = climbDirY * 0.90
        else
            mvY = math.max(-0.90, math.min(0.90, (desiredY - actor.y) / 60))
        end
        targetOut[0] = mvX
        targetOut[1] = mvY
        local tMuzzleY = actor.y + (actor.flying and -12 or AIController.shoulderOffsetY(actor))
        local tUnsafe = AIController.isWeaponUnsafeClose(actor, dist, world, actor.x, tMuzzleY, math.atan2(dy, dx))
        targetOut[7] = (not isBomber and hasLOS and not tUnsafe) and 0.88 or -0.75
        return targetOut
    end

    -- Grounded humanoid (Raider/Guard) or Melee Stalker
    local cmd = AIController.newCommand()
    local tMuzzleY = actor.y + AIController.shoulderOffsetY(actor)
    local unsafeClose = AIController.isWeaponUnsafeClose(actor, dist, world, actor.x, tMuzzleY, math.atan2(dy, dx))
    local preferredMax = isMelee and 20 or 320
    local preferredMin = isMelee and 0 or (targetIsBomber and 240 or 160)
    -- Guard Bodyguard Priority: intercept threat to endangered ally > self-preserve > chase kill
    local guardHandled = false
    if actor.isGuard then
        local ally, allyHpR, _, allyThreat, allyThreatDist = AIController.findEndangeredAlly(actor, ctx, world)
        if ally and allyThreat and (allyThreatDist < Constants.GUARD_ALLY_PROTECT_RANGE or allyHpR < 0.85) then
            local atdx = WorldGrid.shortestHorizontalDistance(allyThreat.x or 0, ally.x or 0, world)
            local guardPostX = WorldGrid.wrapPixelX((ally.x or 0) + atdx * 0.45, world)
            local toPost = WorldGrid.shortestHorizontalDistance(guardPostX, actor.x or 0, world)
            if unsafeClose then
                cmd.moveDir = dx > 0 and -1 or 1
            elseif math.abs(toPost) > 18 then
                cmd.moveDir = toPost > 0 and 1 or -1
            else
                cmd.moveDir = 0
            end
            guardHandled = true
        elseif ((actor.hp or 0) / math.max(1, actor.maxHP or 1)) <= Constants.GUARD_SELF_PRESERVE_HP_RATIO then
            cmd.moveDir = dx > 0 and -1 or 1
            cmd.crouch = true
            guardHandled = true
        end
    end
    if not guardHandled then
        if not hasLOS or isMelee then
            cmd.moveDir = dx >= 0 and 1 or -1
        elseif unsafeClose or math.abs(dx) < preferredMin then
            cmd.moveDir = dx > 0 and -1 or 1
        elseif math.abs(dx) > preferredMax then
            cmd.moveDir = dx > 0 and 1 or -1
        else
            cmd.moveDir = 0
        end
    end
    local navActive, navKind = AIController.followNavPath(world, actor, brain, target.x, target.y, Constants.NN_SIM_DT, cmd)
    local terrain = AIPerception.senseGroundTerrain(world, actor, cmd.moveDir)
    local allowCliff = isMelee or terrain.gapJumpable or (navActive and (navKind == "jump" or navKind == "drop" or navKind == "grapple"))
    if terrain.hazardAhead or (terrain.cliffAhead and not allowCliff) then
        cmd.moveDir = 0
    elseif terrain.cliffAhead and terrain.gapJumpable then
        cmd.jump = true
    elseif terrain.crouchUnder then
        cmd.crouch = true
    elseif terrain.wallAhead and terrain.wallClearable then
        cmd.jump = true
    elseif terrain.wallAhead and dist < 160 then
        cmd.jump = true -- hop over 1-tile cover pillars instead of deadlocking
    end
    if terrain.onCatwalk and dy > 42 then cmd.dropThrough = true end
    if actor._lastContact and actor._lastContact.touchedHazard then cmd.jump = true end
    if (actor.wallCoyote or 0) > 0 and dy < -32 then cmd.jump = true end
    AIController.updateStuckRecovery(actor, brain, cmd, Constants.NN_SIM_DT * 2.0, world)

    local wantCrouch = cmd.crouch or AIController.shouldCrouch(actor, ctx, cmd, false)
    if isMelee then
        local canPounce = actor.onGround and (actor.pounceCd or 0) <= 0
            and dist >= Constants.AI_POUNCE_MIN_DIST and dist <= Constants.AI_POUNCE_MAX_DIST
        if canPounce then
            wantCrouch = true
            targetOut[7] = 0.88
        elseif actor.onGround and dy < -60 and math.abs(dx) < 220 then
            cmd.jump = true -- leap up to engage airborne targets
        end
    else
        local wpn = actor.weapon
        local isBeam = (wpn and wpn.continuous == true)
        local shotCost = isBeam and 1.0 or ((wpn and wpn.energy) or actor.attackEnergyCost or Constants.WEAPON_CHARGE_PER_SEC)
        local canFire = (not unsafeClose) and hasLOS and (actor.energy or 0) >= shotCost
        -- Also shoot through BRITTLE_ROCK blocking sightline along aimAngle OR horizontal target direction
        if not canFire and not unsafeClose and not hasLOS and (actor.energy or 0) >= shotCost then
            local hDir = (dx >= 0) and 1 or -1
            for stepR = 24, 96, 24 do
                local cxA = WorldGrid.wrapPixelX(muzzleX + math.cos(aimAngle) * stepR, world)
                local cyA = muzzleY + math.sin(aimAngle) * stepR
                if WorldGrid.getTile(world, math.floor(cxA / Constants.TILE_SIZE), math.floor(cyA / Constants.TILE_SIZE)) == Tiles.ID.BRITTLE_ROCK then
                    canFire = true
                    break
                end
                local cxH = WorldGrid.wrapPixelX(muzzleX + hDir * stepR, world)
                if WorldGrid.getTile(world, math.floor(cxH / Constants.TILE_SIZE), math.floor(muzzleY / Constants.TILE_SIZE)) == Tiles.ID.BRITTLE_ROCK then
                    aimAngle = (hDir > 0) and 0.0 or math.pi
                    targetOut[5] = hDir * 0.90
                    targetOut[6] = 0.0
                    canFire = true
                    break
                end
            end
        end
        targetOut[7] = canFire and 0.88 or -0.75
    end

    targetOut[0] = (cmd.moveDir or 0) * 0.88
    targetOut[2] = cmd.jump and 0.85 or -0.65
    targetOut[3] = wantCrouch and 0.85 or -0.65
    targetOut[4] = cmd.dropThrough and 0.85 or -0.75

    -- 2D Grapple anchor selection only when truly climbing or stuck (avoid spamming next to target)
    local needClimb = (dy < -104)
        or (navKind == "grapple" and dist > 160)
        or (terrain.wallAhead and not terrain.wallClearable and dist > 140)
        or (actor._lastContact and actor._lastContact.touchedHazard)
    if actor.tether then
        if (actor.aiGrappleTimer and actor.aiGrappleTimer > 0.75) or (dist < 140 and math.abs(dy) < 80) then
            targetOut[8] = -0.80
            targetOut[2] = 0.85
        else
            targetOut[8] = 0.85
            targetOut[1] = 0.85
            targetOut[0] = dx >= 0 and 0.80 or -0.80
        end
    elseif needClimb and actor.grapple then
        local axG, ayG = findBestGrappleAnchor(world, actor, target.x, target.y)
        if axG then
            local gdx = WorldGrid.shortestHorizontalDistance(axG, muzzleX, world)
            local gdy = ayG - muzzleY
            local gLen = math.max(1.0, math.sqrt(gdx * gdx + gdy * gdy))
            targetOut[8] = 0.85
            targetOut[9] = (gdx / gLen) * 0.90
            targetOut[10] = (gdy / gLen) * 0.90
            targetOut[1] = 0.85
        end
    elseif actor.pack and actor.pack.sub == "glider" and not actor.onGround and (actor.vy or 0) > 120 then
        targetOut[2] = 0.85 -- hold jump to deploy glider wing on hard descent / updrafts
    end

    return targetOut
end

-- Phase 1: Event-Boosted Multi-Drive Online DAgger Distillation across ALL 8 biomes,
-- ALL morphologies (incl. Guardian & procedural Hybrid mutants), variable 0.50G..1.55G, Lv.1..25,
-- and ecosystem drives (75% HUNT, 12.5% SURVIVE/FLEE, 12.5% FORAGE/SOCIAL).
local DISTILL_LOSS_WEIGHTS = ffi.new("float[12]", { 1.4, 1.1, 1.4, 1.4, 1.0, 4.5, 4.5, 4.0, 1.1, 0.8, 0.8, 1.0 })
local DISTILL_SAMPLE_LW = ffi.new("float[12]")
local DISTILL_TARGET_BUF = ffi.new("float[12]")

local function fillEventBoostedWeights(targetOut, dstLW)
    for j = 0, 11 do
        dstLW[j] = DISTILL_LOSS_WEIGHTS[j]
    end
    -- Gentle 2.0x boost on rare decisive reflexes without destabilizing ballistic aim/fire
    if targetOut[2] > 0.20 then dstLW[2] = dstLW[2] * 2.0 end -- jump
    if targetOut[3] > 0.30 then dstLW[3] = dstLW[3] * 2.0 end -- crouch
    if targetOut[4] > 0.40 then dstLW[4] = dstLW[4] * 2.0 end -- dropThrough
    if targetOut[8] > 0.35 then dstLW[8] = dstLW[8] * 2.0 end -- grapple
    if targetOut[11] > 0.35 then dstLW[11] = dstLW[11] * 2.0 end -- utility / forage / interact
end

local DISTILL_MORPHS = { "raider", "guard", "stalker", "drone", "bomber_probe", "guard", "bomber_probe", "guardian", "hybrid" }

-- Fast 2-episode online anchor replay step used during continual ES fine-tuning
-- so tactical evolution never forgets ballistic aim, pit-jumping, or ecosystem drives.
function NNTrainer.runAnchorReplayStep(opt, seedBase, lr, anchorPull)
    if not opt or not opt.mean then return 0 end
    local layout = NNEngine.getLayout()
    local studentNN = NNEngine.newBrain(opt.mean)
    local grad = ffi.new("float[?]", layout.totalParams)
    local dt = Constants.NN_SIM_DT
    local epSteps = math.floor(6.0 / dt)
    local nArch = #NNTrainer.ARENA_ARCHETYPES
    local totalSamples = 0
    local totalLoss = 0.0
    for ep = 1, 2 do
        local seed = (seedBase or 101) + ep * 97
        local arch = NNTrainer.ARENA_ARCHETYPES[((seed + ep) % nArch) + 1]
        local side = (ep % 2 == 1) and 1 or -1
        local world = NNTrainer.buildArenaWorld(seed, side, arch)
        local aMorph = DISTILL_MORPHS[((seed + ep) % #DISTILL_MORPHS) + 1]
        local oMorph = DISTILL_MORPHS[((seed + ep * 3) % #DISTILL_MORPHS) + 1]
        local ctx = { world = world, projectiles = {}, enemies = {}, guards = {} }
        local agent, opponent, fighters = buildArenaScenario(world, ctx, seed, aMorph, oMorph)
        NNEngine.resetBrain(studentNN)
        for step = 1, epSteps do
            if agent.hp <= 0 or opponent.hp <= 0 then break end
            FloatingPlatforms.updateAll(world, dt)
            local focusTarget = opponent
            local dx = WorldGrid.shortestHorizontalDistance(focusTarget.x, agent.x, world)
            local dy = (focusTarget.y - focusTarget.h * 0.5) - (agent.y - agent.h * 0.5)
            local dist = math.sqrt(dx * dx + dy * dy)
            local hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, focusTarget.x, focusTarget.y - focusTarget.h * 0.5)
            if agent.isGuard then
                local ally, allyHpR, _, allyThreat, allyThreatDist = AIController.findEndangeredAlly(agent, ctx, world)
                if ally and allyThreat and (allyThreatDist < Constants.GUARD_ALLY_PROTECT_RANGE or allyHpR < 0.85) then
                    focusTarget = allyThreat
                    dx = WorldGrid.shortestHorizontalDistance(focusTarget.x, agent.x, world)
                    dy = (focusTarget.y - focusTarget.h * 0.5) - (agent.y - agent.h * 0.5)
                    dist = math.sqrt(dx * dx + dy * dy)
                    hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, focusTarget.x, focusTarget.y - focusTarget.h * 0.5)
                end
            end
            if step % 2 == 1 then
                NNSensors.encode(world, agent, ctx, focusTarget, hasLOS, dx, dy, dist, studentNN)
                local out = NNEngine.forward(studentNN)
                NNTrainer.queryTeacherAction(world, agent, ctx, focusTarget, hasLOS, dx, dy, dist, DISTILL_TARGET_BUF)
                fillEventBoostedWeights(DISTILL_TARGET_BUF, DISTILL_SAMPLE_LW)
                totalLoss = totalLoss + NNEngine.backwardStep(studentNN, DISTILL_TARGET_BUF, DISTILL_SAMPLE_LW, grad)
                totalSamples = totalSamples + 1
                local cmd = AIController.newCommand()
                NNSensors.decodeToCommand(agent, out, cmd)
                agent._lastNNCmd = cmd
            end
            local cmd = agent._lastNNCmd or AIController.newCommand()
            agent:tickTimers(dt)
            agent.aimAngle = cmd.aimAngle
            stepArenaActorWeapons(world, ctx, fighters, agent, focusTarget, hasLOS, dist, cmd.fire, dt, false)
            local contact = agent.flying
                and AIController.executeFlying(world, agent, cmd, dt, 1.0)
                or AIController.executeGround(world, agent, cmd, dt, 1.0, Constants.CREATURE_GROUND_ACCEL)
            applyArenaTileDamage(world, agent, contact)
            local odx = WorldGrid.shortestHorizontalDistance(agent.x, opponent.x, world)
            local ody = (agent.y - agent.h * 0.5) - (opponent.y - opponent.h * 0.5)
            local odist = math.sqrt(odx * odx + ody * ody)
            local oLOS = AIPerception.hasLineOfSight(world, opponent.x, opponent.y - opponent.h * 0.5, agent.x, agent.y - agent.h * 0.5)
            stepSparringBot(world, opponent, ctx, agent, oLOS, odx, ody, odist, dt, 1.4, 0.65, 0.10)
            stepArenaExtraUnits(world, ctx, fighters, dt)
            stepArenaProjectiles(world, ctx, fighters, dt)
            for fi = 1, #fighters - 1 do
                for fj = fi + 1, #fighters do
                    resolveArenaBodyContact(world, fighters[fi], fighters[fj])
                end
            end
        end
    end
    if totalSamples > 0 then
        NNEngine.applyAdamWGrad(opt, grad, lr or 0.0008, totalSamples, anchorPull or 0.002)
    end
    return totalSamples > 0 and (totalLoss / totalSamples) or 0
end

function NNTrainer.runDistillation(numEpochs, opts)
    opts = opts or {}
    local epochs = math.max(1, numEpochs or 45)
    local episodesPerEpoch = opts.episodesPerEpoch or 24
    local loadedW, meta = nil, nil
    if not opts.fresh then
        loadedW, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    end
    local opt = NNEngine.newESOptimizer(loadedW, os.time())
    if meta and not opts.fresh then
        opt.gen = meta.gen or 0
        opt.stage = meta.stage or 1
        opt.bestFitness = meta.bestFitness or -math.huge
    end
    local anchorPull = opts.anchorPull or 0.0
    local layout = NNEngine.getLayout()
    local studentNN = NNEngine.newBrain(opt.mean)
    local grad = ffi.new("float[?]", layout.totalParams)
    local dt = Constants.NN_SIM_DT
    local epSteps = math.floor(9.0 / dt)
    local nArch = #NNTrainer.ARENA_ARCHETYPES
    local miniBatchEps = opts.miniBatchEps or 4

    print(string.format("[DAGGER DISTILL] Starting %d epochs x %d episodes (batch=%d ep) | 8 Biomes | 8 Morphs incl. Guard, Bomber & Hybrid | 3 Eco Drives | %d params",
        epochs, episodesPerEpoch, miniBatchEps, layout.totalParams))
    local bestValDmg = 0
    local bestValWin = 0
    local bestValFit = -math.huge
    local bestScore = -math.huge
    local bestW = NNEngine.cloneWeights(opt.mean)
    local chErr = ffi.new("double[12]")

    for e = 1, epochs do
        local t0 = os.clock()
        -- DAgger beta: starts near teacher control (0.0), transitions smoothly to 80% student control!
        local beta = opts.betaOverride or math.min(0.80, (e - 1) / math.max(1, epochs * 0.65))
        local baseLR = opts.lr or 0.0020
        local lr = baseLR / (1.0 + (e - 1) * 0.025)
        for i = 0, layout.totalParams - 1 do grad[i] = 0.0 end
        for j = 0, 11 do chErr[j] = 0.0 end
        local batchSamples = 0
        local totalSamples = 0
        local totalLoss = 0.0

        for ep = 1, episodesPerEpoch do
            local seed = e * 1009 + ep * 97 + 13
            local arch = NNTrainer.ARENA_ARCHETYPES[((e + ep) % nArch) + 1]
            local side = (ep % 2 == 1) and 1 or -1
            local world = NNTrainer.buildArenaWorld(seed, side, arch)
            local aMorph = DISTILL_MORPHS[((e * 3 + ep) % #DISTILL_MORPHS) + 1]
            local oMorph = DISTILL_MORPHS[((e + ep * 2) % #DISTILL_MORPHS) + 1]
            local ctx = { world = world, projectiles = {}, enemies = {}, guards = {} }
            local agent, opponent, fighters = buildArenaScenario(world, ctx, seed, aMorph, oMorph, true)

            -- Ecological drive mix: Guard/Bomber keep role drives; others mix HUNT/FLEE/FORAGE
            if not agent.isGuard and agent.aiBehavior ~= "flying_bomber" and agent.kind ~= "bomber_probe" then
                local modeSlot = (ep - 1) % 8
                if modeSlot == 6 then
                    agent.drives = { hunt = 0.0, survive = 1.0, forage = 0.2, social = 0.0 }
                    agent.weapon = nil -- Unarmed prey fleeing armed predator
                elseif modeSlot == 7 then
                    agent.drives = { hunt = 0.0, survive = 0.4, forage = 1.0, social = 0.8 }
                    agent.ecoWaypoint = { x = world.spawnB.x, y = world.spawnB.y, kind = (ep % 2 == 0) and "forage" or "social" }
                else
                    agent.drives = { hunt = 1.0, survive = 0.35, forage = 0.0, social = 0.0 }
                end
            end
            NNEngine.resetBrain(studentNN)
            studentNN.weights = opt.mean

            for step = 1, epSteps do
                if agent.hp <= 0 or opponent.hp <= 0 then break end
                FloatingPlatforms.updateAll(world, dt)
                local focusTarget = opponent
                local dx = WorldGrid.shortestHorizontalDistance(focusTarget.x, agent.x, world)
                local dy = (focusTarget.y - focusTarget.h * 0.5) - (agent.y - agent.h * 0.5)
                local dist = math.sqrt(dx * dx + dy * dy)
                local hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, focusTarget.x, focusTarget.y - focusTarget.h * 0.5)
                -- Also pick endangered ally's attacker as primary focus for Guard DAgger supervision
                if agent.isGuard then
                    local ally, allyHpR, _, allyThreat, allyThreatDist = AIController.findEndangeredAlly(agent, ctx, world)
                    if ally and allyThreat and (allyThreatDist < Constants.GUARD_ALLY_PROTECT_RANGE or allyHpR < 0.85) then
                        focusTarget = allyThreat
                        dx = WorldGrid.shortestHorizontalDistance(focusTarget.x, agent.x, world)
                        dy = (focusTarget.y - focusTarget.h * 0.5) - (agent.y - agent.h * 0.5)
                        dist = math.sqrt(dx * dx + dy * dy)
                        hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, focusTarget.x, focusTarget.y - focusTarget.h * 0.5)
                    end
                end

                local doQuery = (step % 2 == 1)
                if doQuery then
                    NNSensors.encode(world, agent, ctx, focusTarget, hasLOS, dx, dy, dist, studentNN)
                    local out = NNEngine.forward(studentNN)
                    NNTrainer.queryTeacherAction(world, agent, ctx, focusTarget, hasLOS, dx, dy, dist, DISTILL_TARGET_BUF)
                    fillEventBoostedWeights(DISTILL_TARGET_BUF, DISTILL_SAMPLE_LW)
                    totalLoss = totalLoss + NNEngine.backwardStep(studentNN, DISTILL_TARGET_BUF, DISTILL_SAMPLE_LW, grad)
                    for j = 0, 11 do
                        local df = out[j] - DISTILL_TARGET_BUF[j]
                        chErr[j] = chErr[j] + df * df
                    end
                    batchSamples = batchSamples + 1
                    totalSamples = totalSamples + 1

                    local cmd = AIController.newCommand()
                    local useStudent = (((step + ep * 7 + e * 3) % 100) / 100.0) < beta
                    NNSensors.decodeToCommand(agent, useStudent and out or DISTILL_TARGET_BUF, cmd)
                    agent._lastNNCmd = cmd
                end

                local cmd = agent._lastNNCmd or AIController.newCommand()
                agent:tickTimers(dt)
                agent.aimAngle = cmd.aimAngle
                if agent.aiBehavior == "melee_leap" or agent.kind == "stalker" then
                    agent.pounceCd = math.max(0, (agent.pounceCd or 0) - dt)
                    if (agent.pounceWindup or 0) > 0 then
                        agent.pounceWindup = agent.pounceWindup - dt
                        if agent.pounceWindup <= 0 then
                            agent.pounceWindup = 0
                            agent.pounceCd = Constants.AI_POUNCE_COOLDOWN
                            local jv = agent.jumpVel or Constants.JUMP_SPEED_BASE
                            local maxLeap = (agent.speed or Constants.WALK_SPEED_BASE) * 1.45
                            agent.vx = math.cos(agent.aimAngle) * maxLeap
                            agent.vy = math.min(-jv * 0.65, math.sin(agent.aimAngle) * jv * 1.25 - jv * 0.35)
                            agent.onGround = false
                        end
                    elseif agent.onGround and (cmd.crouch or cmd.fire) and agent.pounceCd <= 0 then
                        agent.pounceWindup = Constants.AI_POUNCE_WINDUP
                    end
                else
                    stepArenaActorWeapons(world, ctx, fighters, agent, focusTarget, hasLOS, dist, cmd.fire, dt, false)
                end
                local contact = agent.flying
                    and AIController.executeFlying(world, agent, cmd, dt, 1.0)
                    or AIController.executeGround(world, agent, cmd, dt, 1.0, Constants.CREATURE_GROUND_ACCEL)
                applyArenaTileDamage(world, agent, contact)

                local odx = WorldGrid.shortestHorizontalDistance(agent.x, opponent.x, world)
                local ody = (agent.y - agent.h * 0.5) - (opponent.y - opponent.h * 0.5)
                local odist = math.sqrt(odx * odx + ody * ody)
                local oLOS = AIPerception.hasLineOfSight(world, opponent.x, opponent.y - opponent.h * 0.5, agent.x, agent.y - agent.h * 0.5)
                stepSparringBot(world, opponent, ctx, agent, oLOS, odx, ody, odist, dt, 1.4, 0.65, 0.10)
                stepArenaExtraUnits(world, ctx, fighters, dt)
                stepArenaProjectiles(world, ctx, fighters, dt)
                for fi = 1, #fighters - 1 do
                    for fj = fi + 1, #fighters do
                        resolveArenaBodyContact(world, fighters[fi], fighters[fj])
                    end
                end
            end

            -- Mini-batch AdamW update every `miniBatchEps` episodes (~200 samples -> 8x more updates/epoch!)
            if (ep % miniBatchEps == 0 or ep == episodesPerEpoch) and batchSamples > 0 then
                NNEngine.applyAdamWGrad(opt, grad, lr, batchSamples, anchorPull)
                for i = 0, layout.totalParams - 1 do grad[i] = 0.0 end
                batchSamples = 0
            end
        end

        if e == 1 or e % 5 == 0 or e == epochs then
            opt.stage = 2 -- Evaluate on full uncompromising Stage-2 8-biome OOD suite!
            local vFit, vDmg, vWin, perBiome = NNTrainer.evaluateValidation(opt)
            local valScore = vFit + vDmg * 250.0 + vWin * 250.0
            local savedMark = ""
            if (e > 1 or epochs == 1) and valScore > bestScore then
                bestScore = valScore
                bestValFit = vFit
                bestValDmg = vDmg
                bestValWin = vWin
                bestW = NNEngine.cloneWeights(opt.mean)
                savedMark = " *"
            end
            local invS = 1.0 / math.max(1, totalSamples)
            print(string.format("[DAGGER %02d/%02d | beta=%.2f] loss=%.4f [mv=%.2f,%.2f jmp=%.2f crch=%.2f aim=%.2f,%.2f fir=%.2f utl=%.2f] | OOD valFit=%+6.1f | valDmg=%3.0f%% | valWin=%3.0f%%%s | %.2fs",
                e, epochs, beta, totalLoss * invS,
                chErr[0]*invS, chErr[1]*invS, chErr[2]*invS, chErr[3]*invS, chErr[5]*invS, chErr[6]*invS, chErr[7]*invS, chErr[11]*invS,
                vFit, vDmg * 100, vWin * 100, savedMark, os.clock() - t0))
            if perBiome then
                local parts = {}
                for i = 1, #perBiome do
                    local b = perBiome[i]
                    parts[#parts + 1] = string.format("%s:%+.0f(%.0f%%)", ARCHETYPE_SHORT[b.arch] or b.arch, b.fit, b.dmg * 100)
                end
                print("    " .. table.concat(parts, " | "))
            end
            io.flush()
        end
    end

    -- Save best OOD-validated distilled brain ready for anchored Stage-2 ES + PFSP Self-Play!
    NNEngine.saveCheckpoint(bestW, {
        gen = 0, step = epochs, stage = 2, stageGens = 0,
        emaFit = bestValFit, emaDmgFrac = bestValDmg, emaWinRate = bestValWin,
        valFit = bestValFit, valDmg = bestValDmg, valWin = bestValWin,
        bestFitness = bestValFit, meanFitness = bestValFit,
        schema = SCHEMA_META,
    })
    print(string.format("[DAGGER DISTILL] COMPLETE! Saved best OOD-validated student (valFit=%+6.1f, valDmg=%3.0f%%, valWin=%3.0f%%) -> ai_brain_v2.bin",
        bestValFit, bestValDmg * 100, bestValWin * 100))
    return bestW, bestValFit, bestValDmg
end

-- Fast Prior-Anchored Continual Patch Adaptation (`love . --patch-train=N`):
-- Loads & auto-migrates any prior checkpoint by named channel schema, wakes newly added
-- neurons/gadgets with symmetry-breaking weights, runs a quick anchored warm-in if schema
-- expanded, then refines via variance-floored prior-anchored ES + Online Anchor Replay.
function NNTrainer.runPatchAdaptation(numGens, opts)
    opts = opts or {}
    local gens = math.max(1, numGens or 25)
    local loadedW, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    local layout = NNEngine.getLayout()
    if not loadedW then
        print("[PATCH ADAPT] No existing checkpoint found -> running full Phase 1 DAgger warmstart (45 epochs)...")
        loadedW = NNTrainer.runDistillation(45, { fresh = true })
        loadedW, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    end
    if meta and meta.migratedFromParams then
        print(string.format("[PATCH ADAPT] Auto-migrated prior brain (%d -> %d params) via function-preserving Net2Net!",
            meta.migratedFromParams, layout.totalParams))
        if meta.oldLayout then
            NNEngine.wakeExpandedUnits(loadedW, meta.oldLayout, layout, os.time())
        end
    end
    local initOpt = NNEngine.newESOptimizer(loadedW, os.time())
    initOpt.stage = math.max(2, (meta and meta.stage) or 2)
    initOpt.emaDmgFrac = (meta and meta.emaDmgFrac) or 0.40
    initOpt.emaWinRate = (meta and meta.emaWinRate) or 0.25
    local preFit, preDmg, preWin = NNTrainer.evaluateValidation(initOpt)
    local preScore = preFit + preDmg * 250.0 + preWin * 250.0
    local bestW = NNEngine.cloneWeights(loadedW)
    local bestFit, bestDmg, bestWin, bestScore = preFit, preDmg, preWin, preScore
    print(string.format("[PATCH ADAPT] BEFORE (%d params, %d gens): valFit=%+6.1f | valDmg=%3.0f%% | valWin=%3.0f%% | score=%+6.1f",
        layout.totalParams, gens, preFit, preDmg * 100, preWin * 100, preScore))

    -- Step A: Fast anchored behavioral warm-in (aligns new channels/physics with zero coward collapse)
    local warmEpochs = (meta and meta.migratedFromParams)
        and math.max(8, math.min(16, math.floor(gens * 0.4)))
        or 6
    print(string.format("[PATCH ADAPT] Step A: %d-epoch anchored DAgger warm-in...", warmEpochs))
    local dW = NNTrainer.runDistillation(warmEpochs, { lr = 0.0010, anchorPull = 0.004, betaOverride = 0.70, episodesPerEpoch = 16 })
    loadedW, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    local opt = NNEngine.newESOptimizer(dW or loadedW, os.time())
    opt.stage = math.max(2, (meta and meta.stage) or 2)
    opt.gen = (meta and meta.gen) or 0
    opt.step = (meta and meta.step) or opt.gen
    opt.fineTune = true
    opt.esSigma = opts.sigma or 0.010
    opt.esLR = opts.lr or 0.003
    opt.emaDmgFrac = (meta and meta.emaDmgFrac) or preDmg
    opt.emaWinRate = (meta and meta.emaWinRate) or preWin
    opt.best = NNEngine.cloneWeights(bestW)
    opt.bestFitness = bestFit
    opt.bestScore = bestScore

    local wFit, wDmg, wWin = NNTrainer.evaluateValidation(opt)
    local wScore = wFit + wDmg * 250.0 + wWin * 250.0
    if wScore > opt.bestScore then
        opt.bestScore, opt.bestFitness = wScore, wFit
        opt.best = NNEngine.cloneWeights(opt.mean)
        bestFit, bestDmg, bestWin, bestScore = wFit, wDmg, wWin, wScore
    end
    print(string.format("[PATCH ADAPT] Step A DONE -> valFit=%+6.1f | valDmg=%3.0f%% | valWin=%3.0f%% | score=%+6.1f",
        wFit, wDmg * 100, wWin * 100, wScore))

    -- Step B: Deterministic-CRN anti-pacifist anchored ES + online replay
    local targetGen = opt.gen + gens
    while opt.gen < targetGen do
        local t0 = os.clock()
        local meanFit, genBest = NNTrainer.runGeneration(opt)
        print(string.format("[PATCH GEN %04d | STG %d] mean=%7.1f | best=%7.1f | dmg=%3.0f%% | win=%3.0f%% | %.2fs",
            opt.gen, opt.stage, meanFit, genBest, (opt.emaDmgFrac or 0) * 100, (opt.emaWinRate or 0) * 100, os.clock() - t0))
        if opt.gen % 5 == 0 then
            local vFit, vDmg, vWin, perBiome = NNTrainer.evaluateValidation(opt)
            local vScore = vFit + vDmg * 250.0 + vWin * 250.0
            opt.valFit, opt.valDmg, opt.valWin, opt.valPerBiome = vFit, vDmg, vWin, perBiome
            local mark = ""
            if vScore > opt.bestScore then
                opt.bestScore, opt.bestFitness = vScore, vFit
                opt.best = NNEngine.cloneWeights(opt.mean)
                bestFit, bestDmg, bestWin, bestScore = vFit, vDmg, vWin, vScore
                mark = " *"
            end
            print(string.format("  >>> [OOD VAL %04d] valFit=%+7.1f | valDmg=%3.0f%% | valWin=%3.0f%% | score=%+7.1f%s",
                opt.gen, vFit, vDmg * 100, vWin * 100, vScore, mark))
        end
        io.flush()
    end

    -- Save highest-competence non-regressing checkpoint (verified deterministic BEFORE vs AFTER!)
    NNEngine.saveCheckpoint(opt.best, {
        gen = opt.gen, step = opt.step, stage = opt.stage, stageGens = opt.stageGens,
        emaFit = opt.emaFit, emaDmgFrac = bestDmg, emaWinRate = bestWin,
        valFit = bestFit, valDmg = bestDmg, valWin = bestWin,
        bestFitness = bestFit, meanFitness = opt.emaFit or bestFit,
        schema = SCHEMA_META,
    })
    print(string.format("[PATCH ADAPT] AFTER  -> valFit=%+6.1f | valDmg=%3.0f%% | valWin=%3.0f%% | score=%+6.1f (non-regressing!)",
        bestFit, bestDmg * 100, bestWin * 100, bestScore))
    return opt, bestFit, bestDmg, bestWin
end

function NNTrainer.runHeadless(maxGens, opts)
    local loadedW, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    if not loadedW and not (opts and opts.skipWarmstart) then
        print("[NEURAL LAB v2] No existing checkpoint found -> running Phase 1 DAgger Warmstart (45 epochs)...")
        loadedW, _, _ = NNTrainer.runDistillation(45, { fresh = true })
        loadedW, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    end
    local opt = NNEngine.newESOptimizer(loadedW, os.time())
    if meta then
        opt.gen = meta.gen or 0
        opt.step = meta.step or opt.gen
        opt.stage = meta.stage or 1
        opt.valFit = (meta.valFit and meta.valFit > -900) and meta.valFit or nil
        opt.valDmg = meta.valDmg or 0
        opt.valWin = meta.valWin or 0
        opt.stageGens = meta.stageGens or 0
        opt.emaFit = meta.emaFit
        opt.emaDmgFrac = meta.emaDmgFrac or 0
        opt.emaWinRate = meta.emaWinRate or 0
        opt.bestFitness = meta.bestFitness or -math.huge
        if opt.valFit then
            opt.bestScore = opt.valFit + (opt.valDmg or 0) * 250.0 + (opt.valWin or 0) * 250.0
        end
    end
    if opt.stage >= 2 then
        -- Fine-tune trust region: variance-floored anchored ES + online anchor replay
        opt.fineTune = true
        opt.esSigma = opts and opts.sigma or 0.012
        opt.esLR = opts and opts.lr or 0.004
    end
    local layout = NNEngine.getLayout()
    print(string.format("[NEURAL LAB v2] Universal Residual RMSNorm-GRU (%d->%d->GRU%d+Skip->%d, %d params)",
        layout.nIn, layout.nHid, layout.nGru, layout.nOut, layout.totalParams))
    print(string.format("[NEURAL LAB v2] Resuming Gen %d | Stage %d | Pairs/Gen: %d | 8 Biomes | 3 Morphologies | Variable G",
        opt.gen, opt.stage, Constants.NN_ES_PAIRS))
    local limit = (maxGens and maxGens > 0) and (opt.gen + maxGens) or math.huge
    while opt.gen < limit do
        local t0 = os.clock()
        local meanFit, genBest = NNTrainer.runGeneration(opt)
        local dtGen = os.clock() - t0
        local shapePct = math.floor(NNTrainer.getShapingScale(opt.emaDmgFrac) * 100 + 0.5)
        print(string.format("[GEN %04d | STG %d] mean=%7.1f | best=%7.1f | dmg=%3.0f%% | win=%3.0f%% | shape=%3d%% | %.2fs",
            opt.gen, opt.stage, meanFit, genBest, (opt.emaDmgFrac or 0) * 100, (opt.emaWinRate or 0) * 100, shapePct, dtGen))
        if opt.gen % 10 == 0 and opt.valFit then
            print(string.format("  >>> [OOD VAL %04d] valFit=%+7.1f | valDmg=%3.0f%% | valWin=%3.0f%% | allTimeBest=%+7.1f",
                opt.gen, opt.valFit, (opt.valDmg or 0) * 100, (opt.valWin or 0) * 100, opt.bestFitness > -1e9 and opt.bestFitness or 0))
            if opt.valPerBiome then
                local parts = {}
                for i = 1, #opt.valPerBiome do
                    local b = opt.valPerBiome[i]
                    parts[#parts + 1] = string.format("%s:%+.0f", ARCHETYPE_SHORT[b.arch] or b.arch, b.fit)
                end
                print("      " .. table.concat(parts, " | "))
            end
        end
        io.flush()
    end
    -- For bounded runs (`--train-gens=N`), export the highest OOD-validated generalist policy
    if maxGens and maxGens > 0 and opt.best and (opt.bestScore or -math.huge) > -1e9 then
        NNEngine.saveCheckpoint(opt.best, {
            gen = opt.gen, step = opt.step, stage = opt.stage,
            valFit = opt.bestFitness, valDmg = opt.valDmg, valWin = opt.valWin,
            stageGens = opt.stageGens, emaFit = opt.emaFit,
            emaDmgFrac = opt.emaDmgFrac, emaWinRate = opt.emaWinRate,
            bestFitness = opt.bestFitness, meanFitness = opt.emaFit or 0,
            schema = SCHEMA_META,
        })
        print(string.format("[NEURAL LAB v2] Exported best OOD-validated checkpoint (allTimeBest=%+.1f)", opt.bestFitness))
    end
    return opt
end

-- =============================================================================
-- LIVE VISUAL WATCH LAB (`love . --watch`)
-- =============================================================================
function NNTrainer.newWatchLab()
    local loadedW, meta = NNEngine.loadCheckpoint(NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
    local opt = NNEngine.newESOptimizer(loadedW, os.time())
    if meta then
        opt.gen = meta.gen or 0
        opt.step = meta.step or opt.gen
        opt.stage = meta.stage or 1
        opt.valFit = (meta.valFit and meta.valFit > -900) and meta.valFit or nil
        opt.valDmg = meta.valDmg or 0
        opt.valWin = meta.valWin or 0
        opt.stageGens = meta.stageGens or 0
        opt.emaFit = meta.emaFit
        opt.emaDmgFrac = meta.emaDmgFrac or 0
        opt.emaWinRate = meta.emaWinRate or 0
        opt.bestFitness = meta.bestFitness or -math.huge
    end

    local lab = {
        opt = opt,
        world = nil,
        biomeLockIdx = 0, -- 0 = random rotation, 1..8 = locked preview biome
        speedIdx = 1,
        speeds = { 1, 4, 16 },
        fastTrain = false,
        showVision = true,
        visitedTiles = {},
        lastMean = meta and meta.meanFitness or 0,
        lastBest = opt.bestFitness > -1e9 and opt.bestFitness or 0,
        epTimer = 0,
        ctx = nil,
        agent = nil,
        agentNN = nil,
        opponent = nil,
        oppNN = nil,
    }

    local function resetDemoEpisode()
        local curOpt = lab.opt
        local epSeed = curOpt.gen * 97 + 13
        local arch = (lab.biomeLockIdx > 0) and NNTrainer.ARENA_ARCHETYPES[lab.biomeLockIdx] or nil
        lab.world = NNTrainer.buildArenaWorld(epSeed, nil, arch)
        lab.ctx = { world = lab.world, projectiles = {}, enemies = {}, guards = {} }
        lab.agent = spawnArenaFighter(lab.world, lab.world.spawnA.x, lab.world.spawnA.y, Factions.ID.HOSTILE, epSeed + 101, true)
        lab.agentNN = NNEngine.newBrain(curOpt.mean)
        NNEngine.resetBrain(lab.agentNN)

        lab.opponent = spawnArenaFighter(lab.world, lab.world.spawnB.x, lab.world.spawnB.y, Factions.ID.CORPORATE, epSeed + 207, true)
        if curOpt.stage >= 3 then
            local _, oppW = selectLeagueOpponent(curOpt, (curOpt.gen % 2))
            if oppW then
                lab.oppNN = NNEngine.newBrain(oppW)
                NNEngine.resetBrain(lab.oppNN)
            else
                lab.oppNN = nil
            end
        else
            lab.oppNN = nil
        end
        lab.visitedTiles = NNTrainer.initEpisodeTracking(lab.agent, lab.opponent)
        lab.epTimer = 0
    end

    lab.resetDemoEpisode = resetDemoEpisode
    resetDemoEpisode()
    return lab
end

function NNTrainer.updateWatchLab(lab, dt)
    local opt = lab.opt
    if lab.fastTrain then
        local meanFit, genBest = NNTrainer.runGeneration(opt)
        lab.lastMean = meanFit
        lab.lastBest = genBest
        lab.resetDemoEpisode()
        return
    end

    local mult = lab.speeds[lab.speedIdx] or 1
    local stepDt = Constants.NN_SIM_DT
    local totalSteps = math.max(1, math.floor((dt * mult) / stepDt + 0.5))
    local world = lab.world
    local agent, opponent = lab.agent, lab.opponent
    local fighters = { agent, opponent }

    for _ = 1, totalSteps do
        lab.epTimer = lab.epTimer + stepDt
        if lab.epTimer >= Constants.NN_EPISODE_SECONDS or agent.hp <= 0 or opponent.hp <= 0 then
            local meanFit, genBest = NNTrainer.runGeneration(opt)
            lab.lastMean = meanFit
            lab.lastBest = genBest
            lab.resetDemoEpisode()
            return
        end

        NNTrainer.stepBoutTick(world, lab.ctx, fighters, agent, opponent, lab.agentNN, lab.oppNN, opt.stage, lab.visitedTiles, stepDt)
    end
end

function NNTrainer.handleWatchKey(lab, key)
    if key == "space" then
        if lab.fastTrain then
            lab.fastTrain = false
            lab.speedIdx = 1
        elseif lab.speedIdx < #lab.speeds then
            lab.speedIdx = lab.speedIdx + 1
        else
            lab.fastTrain = true
        end
    elseif key == "1" then
        lab.opt.stage = 1; lab.resetDemoEpisode()
    elseif key == "2" then
        lab.opt.stage = 2; lab.resetDemoEpisode()
    elseif key == "3" then
        lab.opt.stage = 3; lab.resetDemoEpisode()
    elseif key == "b" then
        lab.biomeLockIdx = ((lab.biomeLockIdx or 0) + 1) % (#NNTrainer.ARENA_ARCHETYPES + 1)
        lab.resetDemoEpisode()
    elseif key == "r" then
        lab.opt = NNEngine.newESOptimizer(nil, os.time())
        lab.lastMean = 0; lab.lastBest = 0
        lab.resetDemoEpisode()
    elseif key == "v" then
        lab.showVision = not lab.showVision
    elseif key == "s" then
        NNEngine.saveCheckpoint(lab.opt.mean, {
            gen = lab.opt.gen, step = lab.opt.step, stage = lab.opt.stage,
            valFit = lab.opt.valFit, valDmg = lab.opt.valDmg, valWin = lab.opt.valWin,
            stageGens = lab.opt.stageGens, emaFit = lab.opt.emaFit,
            emaDmgFrac = lab.opt.emaDmgFrac, emaWinRate = lab.opt.emaWinRate,
            bestFitness = lab.opt.bestFitness, meanFitness = lab.lastMean,
            schema = SCHEMA_META,
        })
    end
end

function NNTrainer.drawWatchLab(lab)
    local lg = love.graphics
    local wScreen, hScreen = lg.getDimensions()
    lg.clear(0.07, 0.09, 0.14)

    local world = lab.world
    local tilePx = world.TILE
    local arenaW = world.W * tilePx
    local arenaH = world.H * tilePx
    local scale = math.min((wScreen - 40) / arenaW, (hScreen - 110) / arenaH)
    local ox = (wScreen - arenaW * scale) * 0.5
    local oy = 76

    lg.push()
    lg.translate(ox, oy)
    lg.scale(scale, scale)

    for ty = 0, world.H - 1 do
        for tx = 0, world.W - 1 do
            local tid = WorldGrid.getTile(world, tx, ty)
            if tid ~= Tiles.ID.EMPTY then
                local def = Tiles.getDef(tid)
                local c = (def and def.fallbackColor) or { 0.4, 0.4, 0.45 }
                lg.setColor(c[1], c[2], c[3], 1)
                if tid == Tiles.ID.CATWALK then
                    lg.rectangle("fill", tx * tilePx, ty * tilePx, tilePx, 7)
                else
                    lg.rectangle("fill", tx * tilePx, ty * tilePx, tilePx, tilePx)
                end
            end
        end
    end

    for _, plat in ipairs(world.floatingPlatforms or {}) do
        lg.setColor(0.35, 0.85, 1.0, 1)
        lg.rectangle("fill", plat.x - plat.w * 0.5, plat.y, plat.w, plat.h, 3, 3)
    end

    local function drawFighter(f, col, label)
        if f.tether then
            local t = f.tether
            local sy = f.y + (t.offsetY or -30)
            local pts = { f.x, sy }
            if t.pivots and #t.pivots > 0 then
                for pi = #t.pivots, 1, -1 do
                    pts[#pts + 1] = t.pivots[pi].x
                    pts[#pts + 1] = t.pivots[pi].y
                end
            end
            local hx = (t.hookBody and t.hookBody.x) or t.anchorX
            local hy = (t.hookBody and t.hookBody.y) or t.anchorY
            pts[#pts + 1] = hx
            pts[#pts + 1] = hy
            lg.setColor(1.0, 0.92, 0.45, 0.9)
            lg.setLineWidth(2)
            lg.line(pts)
            lg.circle("fill", hx, hy, 4)
        end
        if f.gliding then
            lg.setColor(0.35, 0.95, 1.0, 0.8)
            lg.polygon("fill", f.x - 18, f.y - f.h, f.x + 18, f.y - f.h, f.x, f.y - f.h - 10)
        end
        if f.activeBeam then
            local b = f.activeBeam
            local bc = b.color or { 1.0, 0.35, 0.35 }
            lg.setLineWidth(b.charging and 1.5 or (b.width or 3))
            lg.setColor(bc[1], bc[2], bc[3], b.charging and 0.45 or 0.9)
            lg.line(b.x1, b.y1, b.x2, b.y2)
            lg.setLineWidth(1)
        end
        if f.detonateTimer and f.detonateTimer > 0 then
            local armFrac = math.max(0, math.min(1, 1.0 - (f.detonateTimer / math.max(0.05, Constants.BOMBER_PROBE_FUSE))))
            lg.setColor(1.0, 0.25, 0.16, 0.75)
            lg.setLineWidth(2)
            lg.circle("line", f.x, f.y - f.h * 0.5, Constants.BOMBER_PROBE_BLAST_RADIUS * armFrac)
            lg.setLineWidth(1)
        end
        lg.setColor(col[1], col[2], col[3], 1)
        if f.flying then
            lg.circle("fill", f.x, f.y - f.h * 0.5, f.w * 0.5)
        else
            lg.rectangle("fill", f.x - f.w * 0.5, f.y - f.h, f.w, f.h, 3, 3)
        end
        lg.setColor(1, 1, 1, 0.7)
        local sy = f.y + (f.flying and -12 or AIController.shoulderOffsetY(f))
        lg.line(f.x, sy, f.x + math.cos(f.aimAngle or 0) * 26, sy + math.sin(f.aimAngle or 0) * 26)
        local hpR = math.max(0, (f.hp or 0) / math.max(1, f.maxHP or 1))
        lg.setColor(0.12, 0.12, 0.16, 0.9)
        lg.rectangle("fill", f.x - 18, f.y - f.h - 10, 36, 5)
        lg.setColor(col[1], col[2], col[3], 1)
        lg.rectangle("fill", f.x - 18, f.y - f.h - 10, 36 * hpR, 5)
        lg.setColor(1, 1, 1, 0.9)
        lg.print(label, f.x - 22, f.y - f.h - 24)
    end

    if lab.showVision and lab.agentNN and lab.agentNN.inp then
        local ax = lab.agent.x
        local ay = lab.agent.y - lab.agent.h * 0.5
        local inp = lab.agentNN.inp
        local maxR = Constants.NN_RAY_MAX_DIST
        lg.setLineWidth(1)
        for r = 1, 16 do
            local ang = ((r - 1) / 16) * (math.pi * 2)
            local base = 66 + r * 2
            local dNorm = (inp[base] + 1.0) * 0.5
            local flag = inp[base + 1]
            local rayLen = dNorm * maxR
            if flag <= -0.75 then
                lg.setColor(1.0, 0.25, 0.25, 0.35) -- Hazard
            elseif flag <= -0.25 then
                lg.setColor(0.75, 0.35, 1.0, 0.32) -- Tar / Gravity Pull
            elseif flag >= 0.9 then
                lg.setColor(0.25, 1.0, 0.72, 0.35) -- Bouncy Wall
            elseif flag >= 0.65 then
                lg.setColor(0.30, 0.90, 1.0, 0.32) -- Ice / Mag / Updraft / Push
            elseif flag >= 0.4 then
                lg.setColor(0.45, 1.0, 0.45, 0.28) -- Catwalk / Tree / Grapple / FloatPlat
            elseif flag >= 0.15 then
                lg.setColor(0.95, 0.75, 0.45, 0.30) -- Brittle Rock
            else
                lg.setColor(0.75, 0.80, 0.90, 0.14) -- Wall / Open
            end
            lg.line(ax, ay, ax + math.cos(ang) * rayLen, ay + math.sin(ang) * rayLen)
        end
    end

    local function morphTag(f)
        if f.aiBehavior == "flying_bomber" or f.kind == "bomber_probe" then return "BOMBER" end
        if f.flying then return "PROBE" end
        if f.aiBehavior == "melee_leap" then return "STALKER" end
        return string.upper((f.weapon and f.weapon.sub) or "GUN")
    end
    local oBase = lab.opt.stage == 1 and "BOT1" or ((lab.opt.stage == 2 or not lab.oppNN) and "BOT2" or "PFSP")
    drawFighter(lab.agent, { 1.0, 0.36, 0.28 }, "NN [" .. morphTag(lab.agent) .. "]")
    drawFighter(lab.opponent, { 0.32, 0.88, 1.0 }, oBase .. " [" .. morphTag(lab.opponent) .. "]")

    for _, p in ipairs(lab.ctx.projectiles) do
        local c = p.color or { 1, 0.9, 0.4 }
        lg.setColor(c[1], c[2], c[3], 1)
        lg.circle("fill", p.x, p.y, p.r or 4)
    end
    lg.pop()

    local shapingScale = NNTrainer.getShapingScale(lab.opt.emaDmgFrac or 0)
    local deathPen = NNTrainer.getAdaptiveDeathPenalty(lab.opt.emaWinRate or 0)
    local liveScore = NNTrainer.computeEpisodeReward(lab.agent, lab.opponent, lab.epTimer, {
        shapingScale = shapingScale,
        deathPenalty = deathPen,
    })
    lg.setColor(0.05, 0.07, 0.11, 0.92)
    lg.rectangle("fill", 0, 0, wScreen, 70)
    lg.setColor(0.35, 0.95, 0.82, 1)
    local modeStr = lab.fastTrain and "MAX TURBO" or (tostring(lab.speeds[lab.speedIdx]) .. "x LIVE")
    local valStr = lab.opt.valFit and string.format("%+.1f", lab.opt.valFit) or "n/a"
    local biomeLabel = (ARCHETYPE_SHORT[world.archetype] or world.archetype or "?") .. (lab.biomeLockIdx > 0 and " [LOCK]" or "")
    lg.print(string.format(
        "STARSTRIDER v2 // %s | %.2fG | LV.%d | GEN %d | STG %d/3 | MEAN %.1f | VAL %s | WIN %.0f%% | %s",
        biomeLabel, world.gravityMult or 1.0, world.planetLevel or 1,
        lab.opt.gen, lab.opt.stage, lab.lastMean or 0, valStr, (lab.opt.emaWinRate or 0) * 100, modeStr
    ), 18, 10)
    lg.setColor(1.0, 0.86, 0.45, 1)
    lg.print(string.format(
        "BOUT: Score %+.1f | Dealt %.0f | Taken %.0f | Tiles %d | Grapple %d | NearMiss %.1f | Shape %.0f%% | Time %.1fs",
        liveScore, lab.agent.damageDealt or 0, lab.agent.damageTaken or 0,
        lab.agent.tilesVisitedCount or 0, lab.agent.effectiveGrapples or 0,
        math.min(Constants.NN_REWARD_CLOSE_MISS_CAP, lab.agent.closeMissRaw or 0), shapingScale * 100, lab.epTimer or 0
    ), 18, 30)
    lg.setColor(0.74, 0.80, 0.88, 1)
    lg.print("[SPACE] Speed  |  [1/2/3] Stage  |  [B] Cycle Biome  |  [V] Vision Rays  |  [R] Reset Gen 0  |  [S] Save  |  [ESC] Quit", 18, 50)
end

-- Exported simulation helpers shared cleanly by src/ai/nn_component_trainer.lua
NNTrainer.ArenaSim = {
    buildArenaWorld = NNTrainer.buildArenaWorld,
    cloneArenaWorld = cloneArenaWorld,
    findSafeFloorY = findSafeFloorY,
    pickSafeSpawn = pickSafeSpawn,
    spawnArenaFighter = spawnArenaFighter,
    registerArenaFighter = registerArenaFighter,
    buildArenaScenario = buildArenaScenario,
    stepArenaProjectiles = stepArenaProjectiles,
    stepArenaActorWeapons = stepArenaActorWeapons,
    applyArenaTileDamage = applyArenaTileDamage,
    resolveArenaBodyContact = resolveArenaBodyContact,
    fireArenaShot = fireArenaShot,
    detonateArenaBlast = detonateArenaBlast,
    stepSparringBot = stepSparringBot,
    stepArenaExtraUnits = stepArenaExtraUnits,
    findBestGrappleAnchor = findBestGrappleAnchor,
    queryTeacherAction = NNTrainer.queryTeacherAction,
    initEpisodeTracking = NNTrainer.initEpisodeTracking,
    stepEpisodeTracking = NNTrainer.stepEpisodeTracking,
    computeEpisodeReward = NNTrainer.computeEpisodeReward,
    getShapingScale = NNTrainer.getShapingScale,
    getAdaptiveDeathPenalty = NNTrainer.getAdaptiveDeathPenalty,
    randomStatTokens = randomStatTokens,
    stepNeuralStalkerPounce = NNTrainer.stepNeuralStalkerPounce,
}

return NNTrainer
