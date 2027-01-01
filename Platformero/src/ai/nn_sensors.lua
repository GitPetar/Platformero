-- =============================================================================
-- SIMPLE GUIDE TO THIS FILE (src/ai/nn_sensors.lua):
--   Think of this file as the creature's EYES (encode) and HANDS (decodeToCommand).
--   - EYES (116 numbers in [-1, 1]): Strictly player-parity 1920x1080 vision +
--     local biome/footing/head-overhang feelers + ecological drives (hunt,
--     survive, forage, social) + multi-entity awareness (target, secondary apex
--     threat, conspecific/ally/mate/resource waypoint). Off-screen is hidden (0).
--   - HANDS (12 numbers in [-1, 1]): Exact player-equivalent controller actions
--     (moveX, moveY/reel, jump+hold+wall-kick, crouch/pounce, dropThrough,
--     aimX/aimY, fire, grapple hold/release/glider, 2D grappleAim, utility).
--   - NAMED SCHEMAS: INPUT_CHANNELS & OUTPUT_CHANNELS enable exact Net2Net
--     cross-patch migration when future updates add or reorder sensors/gadgets.
-- =============================================================================
-- UNIVERSAL ECOSYSTEM & CONTINUAL-LEARNING SENSORS (src/ai/nn_sensors.lua — v0.27.0)
-- =============================================================================

local Constants = require("src.config.constants")
local WeaponComponents = require("src.config.weapon_components")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")

local NNSensors = {}

NNSensors.INPUT_CHANNELS = {
    -- [0..23] Self body & continuous tool/gadget physics
    "self_vx", "self_vy", "self_on_ground", "self_crouching", "self_hp", "self_energy",
    "self_can_fly", "self_is_melee", "self_can_crouch", "proj_gravity_mode", "self_ready_fire", "self_can_afford",
    "self_windup_frac", "self_launch_speed", "self_mass_log", "self_walk_speed_rel", "self_jump_vel_rel", "self_glider",
    "self_grapple_ready", "self_tether_state", "self_aim_cos", "self_aim_sin", "self_wall_coyote", "self_body_height",
    -- [24..33] Local biome physics & proprioception
    "env_gravity_rel", "env_grav_ax", "env_grav_ay", "env_wind_y", "env_friction_log",
    "env_world_scale_log", "self_last_wall_dir", "self_last_ceil", "self_last_haz", "self_swing_or_prev_move",
    -- [34..39] Local visual footing, pit, head-overhang & wall-clearable feelers + restitution
    "feeler_floor_near_fwd", "feeler_floor_far_fwd", "feeler_floor_near_back",
    "feeler_head_overhang_fwd", "feeler_wall_clearable_fwd", "env_ground_restitution",
    -- [40..45] Ecological drives & homeostasis
    "drive_hunt", "drive_survive", "drive_forage", "drive_social", "need_energy", "need_injury",
    -- [46..59] Primary focus entity (target / prey)
    "target_visible", "target_los", "target_dir_x", "target_dir_y", "target_rel_vx", "target_rel_vy", "target_dist",
    "target_hp", "target_on_ground", "target_crouching", "target_windup", "target_flying", "target_melee", "target_mass_ratio",
    -- [60..63] Secondary hostile / apex threat
    "threat2_dx", "threat2_dy", "threat2_closing", "threat2_visible",
    -- [64..67] Nearest conspecific / ally / mate / resource waypoint
    "eco_dx", "eco_dy", "eco_role", "eco_visible",
}
for r = 0, 15 do
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = "ray_" .. r .. "_dist"
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = "ray_" .. r .. "_cls"
end
for _, nm in ipairs({ "plat_dx", "plat_dy", "plat_vy", "plat_visible" }) do
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = nm
end
for p = 1, 3 do
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = "proj" .. p .. "_dx"
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = "proj" .. p .. "_dy"
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = "proj" .. p .. "_vx"
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = "proj" .. p .. "_vy"
end
-- [116..119] v0.30.1 Newtonian flight fuel & weapon/explosive physics channels (Net2Net appended)
for _, nm in ipairs({ "self_fly_fuel", "self_weapon_blast", "self_weapon_mode", "target_explosive_threat" }) do
    NNSensors.INPUT_CHANNELS[#NNSensors.INPUT_CHANNELS + 1] = nm
end

NNSensors.OUTPUT_CHANNELS = {
    "move_x", "move_y", "jump", "crouch", "drop_through",
    "aim_x", "aim_y", "fire", "grapple", "grapple_aim_x", "grapple_aim_y", "utility_interact",
}

local LOG2 = math.log(2)

local function clamp1(v)
    if v > 1 then return 1 elseif v < -1 then return -1 else return v end
end

local function log2Norm(ratio, scale)
    local r = math.max(0.05, ratio or 1.0)
    return clamp1((math.log(r) / LOG2) / (scale or 1.0))
end

-- 16 evenly spaced vision rays (every 22.5 degrees) covering the full 360-degree viewport.
local RAY_DIRS = {}
for i = 0, 15 do
    local ang = (i / 16) * (math.pi * 2)
    RAY_DIRS[i + 1] = { math.cos(ang), math.sin(ang) }
end

-- Semantic O(1) tile-classification lookup table for 16-ray sub-tile sensor casts:
--   -1.00 = Hazard (spikes/acid/lava)
--   -0.50 = Trapping / pulling anomaly (TAR, GRAV_PULL_WALL, GRAV_PULL_BG)
--    0.00 = Normal solid wall (TURF, DIRT, ROCK, RUIN, METAL, DOOR_CLOSED)
--   +0.25 = Destructible cover (BRITTLE_ROCK)
--   +0.50 = One-way / grappleable / floating platform (CATWALK, TREE_TRUNK, GRAPPLE_BG, PILLAR)
--   +0.75 = High-energy mover / repulsor (ICE, MAG_RAIL, UPDRAFT, GRAV_PUSH_WALL, GRAV_PUSH_BG)
--   +1.00 = Perfectly elastic surface (BOUNCY_WALL, e = 1.0)
local TILE_CLASS = {}
for tid, isSolid in pairs(Tiles.IS_SOLID) do
    if isSolid then TILE_CLASS[tid] = 0.0 end
end
TILE_CLASS[Tiles.ID.HAZARD] = -1.00
TILE_CLASS[Tiles.ID.TAR] = -0.50
TILE_CLASS[Tiles.ID.GRAV_PULL_WALL] = -0.50
TILE_CLASS[Tiles.ID.GRAV_PULL_BG] = -0.50
TILE_CLASS[Tiles.ID.BRITTLE_ROCK] = 0.25
TILE_CLASS[Tiles.ID.CATWALK] = 0.50
TILE_CLASS[Tiles.ID.TREE_TRUNK] = 0.50
TILE_CLASS[Tiles.ID.GRAPPLE_BG] = 0.50
TILE_CLASS[Tiles.ID.PILLAR] = 0.50
TILE_CLASS[Tiles.ID.ICE] = 0.75
TILE_CLASS[Tiles.ID.MAG_RAIL] = 0.75
TILE_CLASS[Tiles.ID.UPDRAFT] = 0.75
TILE_CLASS[Tiles.ID.GRAV_PUSH_WALL] = 0.75
TILE_CLASS[Tiles.ID.GRAV_PUSH_BG] = 0.75
TILE_CLASS[Tiles.ID.BOUNCY_WALL] = 1.00

-- Casts a sub-tile (NN_RAY_STEP_PX) vision ray out to the 1920x1080 screen edge.
-- Checks tiles AND dynamic FloatingPlatforms (skipped cleanly when outside platform Y-band).
-- Returns (normDist in [0, 1], semanticTileClass in [-1, 1]).
local function castSensorRay(world, sx, sy, dx, dy, plats, nPlats, minPlatY, maxPlatY)
    local maxDist = Constants.NN_RAY_MAX_DIST
    local invMax = 1.0 / maxDist
    local stepPx = Constants.NN_RAY_STEP_PX
    local halfW = Constants.NN_SIGHT_HALF_W
    local halfH = Constants.NN_SIGHT_HALF_H
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local invTile = 1.0 / tilePx
    local abs, floor = math.abs, math.floor
    local wrapX = WorldGrid.wrapPixelX
    local getTile = WorldGrid.getTile
    local shortDx = WorldGrid.shortestHorizontalDistance

    if nPlats == 0 then
        for dist = stepPx, maxDist, stepPx do
            local ox = dx * dist
            local oy = dy * dist
            if abs(ox) > halfW or abs(oy) > halfH then
                return dist * invMax, 0.0
            end
            local tid = getTile(world, floor(wrapX(sx + ox, world) * invTile), floor((sy + oy) * invTile))
            if tid ~= 0 then
                local cls = TILE_CLASS[tid]
                if cls ~= nil then
                    return dist * invMax, cls
                end
            end
        end
        return 1.0, 0.0
    end

    for dist = stepPx, maxDist, stepPx do
        local ox = dx * dist
        local oy = dy * dist
        if abs(ox) > halfW or abs(oy) > halfH then
            return dist * invMax, 0.0
        end
        local wx = wrapX(sx + ox, world)
        local wy = sy + oy
        local tid = getTile(world, floor(wx * invTile), floor(wy * invTile))
        if tid ~= 0 then
            local cls = TILE_CLASS[tid]
            if cls ~= nil then
                return dist * invMax, cls
            end
        end
        if wy >= minPlatY and wy <= maxPlatY then
            for p = 1, nPlats do
                local plat = plats[p]
                if wy >= plat.y and wy <= plat.y + plat.h then
                    local pdx = shortDx(wx, plat.x, world)
                    if abs(pdx) <= plat.w * 0.5 then
                        return dist * invMax, 0.50
                    end
                end
            end
        end
    end
    return 1.0, 0.0
end

local function isMeleeActor(actor)
    if not actor then return false end
    return actor.aiBehavior == "melee_leap" or actor.kind == "stalker"
end

-- Computes threat priority for an on-screen hostile projectile.
-- Smaller score = higher priority (fast closing shots outrank receding missed shots).
local function projectileThreatScore(px, py, pvx, pvy, ax, ay, d2)
    local dist = math.sqrt(d2)
    -- Negative dot means projectile is moving TOWARD the creature
    local approachDot = -(px * pvx + py * pvy)
    if approachDot > 0 then
        local closingSpeed = approachDot / math.max(1.0, dist)
        local ttc = dist / math.max(60.0, closingSpeed)
        return ttc * 200.0 + dist * 0.25
    end
    -- Receding shots get pushed behind incoming threats
    return 100000.0 + dist
end

-- Short-range visual column support probe (<= 72 px from body; strictly fair player-parity sight).
-- Returns: +1.0 solid floor within 2 tiles, +0.5 catwalk/floating platform, -1.0 hazard, -0.6 deep pit/cliff.
local function probeColumnSupport(world, px, footY, plats, nPlats)
    if not world then return 0.0 end
    local tilePx = world.TILE or Constants.TILE_SIZE
    local wx = WorldGrid.wrapPixelX(px, world)
    local tx = math.floor(wx / tilePx)
    local baseTy = math.floor((footY + 2) / tilePx)
    for drop = 0, 3 do
        local ty = baseTy + drop
        local tid = WorldGrid.getTile(world, tx, ty)
        if tid == Tiles.ID.HAZARD then
            return -1.0
        elseif Tiles.IS_SOLID[tid] then
            return (drop <= 2) and 1.0 or 0.5
        elseif tid == Tiles.ID.CATWALK then
            return 0.5
        end
    end
    if nPlats and nPlats > 0 then
        for i = 1, nPlats do
            local plat = plats[i]
            if plat.y >= footY - 12 and plat.y <= footY + tilePx * 3.5 then
                local pdx = WorldGrid.shortestHorizontalDistance(wx, plat.x, world)
                if math.abs(pdx) <= plat.w * 0.5 then
                    return 0.5
                end
            end
        end
    end
    return -0.6
end

-- Fills `nnBrain.inp[0..119]` with normalized player-parity, feeler, drive, multi-entity & fuel/explosive inputs.
function NNSensors.encode(world, actor, ctx, target, hasLOS, dx, dy, dist, nnBrain)
    local inp = nnBrain.inp
    local ax = actor.x or 0
    local footY = actor.y or 0
    local bodyH = actor.h or 48
    local halfBodyW = (actor.w or 24) * 0.5
    local ay = footY - bodyH * 0.5
    local halfW = Constants.NN_SIGHT_HALF_W
    local halfH = Constants.NN_SIGHT_HALF_H
    local sightR = Constants.NN_SIGHT_RADIUS
    local velNorm = Constants.NN_PROJ_VEL_NORM
    local plats = world and world.floatingPlatforms
    local nPlats = plats and #plats or 0

    -- [0..23] Self body & continuous tool/gadget physics (species-, biome- & weapon-agnostic!)
    local wpn = actor.weapon
    local isMelee = isMeleeActor(actor)
    local isBomber = (actor.aiBehavior == "flying_bomber" or actor.kind == "bomber_probe")
    local canFly = (actor.flying == true) or (actor.tags and actor.tags.canFly == true)
    local canCrouch = (actor.tags and actor.tags.canCrouch == true)
    local isBeam = (wpn and (wpn.continuous == true or wpn.projectileType == "beam")) or false
    local isZeroGProj = isBeam
        or (wpn and ((wpn.gravityScale ~= nil and wpn.gravityScale == 0) or wpn.sub == "plasma" or wpn.sub == "laser" or wpn.projectileType == "energy"))
        or (not actor.hasGear and not isMelee and not isBomber and canFly)
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    -- Continuous projectile gravity ratio: 0 melee/bomber, -1 zero-G energy/beam, else projGrav/GRAVITY in [-1, 1]
    local projGravMode = 0.0
    if not isMelee and not isBomber then
        if isZeroGProj then
            projGravMode = -1.0
        else
            local pg = worldGrav * ((wpn and wpn.gravityScale) or 1.0)
            projGravMode = clamp1(pg / math.max(1.0, Constants.GRAVITY))
        end
    end
    local shotCost = (wpn and wpn.energy) or actor.attackEnergyCost or Constants.WEAPON_CHARGE_PER_SEC
    local readyToFire = ((actor.attackCd or 0) <= 0 and (actor.shootCd or 0) <= 0
        and (actor.windupTimer or 0) <= 0 and (actor.pounceWindup or 0) <= 0)
    local canAffordShot
    if isBomber then
        canAffordShot = true
    elseif isBeam then
        canAffordShot = (actor.energy or 0) > 1.0
    else
        canAffordShot = (actor.energy or 0) >= shotCost
    end
    local windupFrac = 0.0
    if (actor.windupTimer or 0) > 0 and (actor.windupTotal or 0) > 0 then
        windupFrac = clamp1(1.0 - actor.windupTimer / actor.windupTotal)
    elseif (actor.pounceWindup or 0) > 0 then
        windupFrac = -clamp1(actor.pounceWindup / math.max(0.05, Constants.AI_POUNCE_WINDUP))
    elseif (actor.detonateTimer or 0) > 0 then
        windupFrac = clamp1(1.0 - actor.detonateTimer / math.max(0.05, Constants.BOMBER_PROBE_FUSE))
    end
    local launchSpeedNorm = 0.0
    if not isMelee and not isBomber then
        if isBeam then
            launchSpeedNorm = 1.0
        else
            local projMass = (wpn and wpn.projMass) or (isZeroGProj and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
            local shotDmg = (wpn and wpn.energyPerShot) or actor.shotEnergy or Constants.WEAPON_RAW_DPS_BASE
            local pellets = math.max(1, (wpn and wpn.pellets) or actor.pellets or 1)
            local estSpeed
            if wpn and (WeaponComponents.hasComponent(wpn, "thruster") or wpn.sub == "rocket" or wpn.sub == "homing") then
                local isHm = WeaponComponents.hasComponent(wpn, "homing") or wpn.sub == "homing"
                if wpn.accelRocket or (not isHm and wpn.sub == "rocket") then
                    local launchE = (shotDmg * (wpn.launchEnergyShare or Constants.ROCKET_LAUNCH_ENERGY_SHARE)) / pellets
                    estSpeed = Physics.projectileSpeedFromEnergy(launchE, projMass)
                        + 0.5 * (wpn.rocketAccel or Constants.ROCKET_BASE_THRUST_ACCEL) * 0.65
                else
                    local launchE = (shotDmg * (wpn.launchEnergyShare or Constants.HOMING_LAUNCH_ENERGY_SHARE)) / pellets
                    estSpeed = Physics.projectileSpeedFromEnergy(launchE, projMass)
                        + 0.5 * (wpn.rocketAccel or Constants.HOMING_BASE_THRUST_ACCEL) * 0.35
                end
            else
                estSpeed = Physics.projectileSpeedFromEnergy(shotDmg / pellets, projMass)
            end
            launchSpeedNorm = clamp1(estSpeed / velNorm)
        end
    end
    local aimAngle = actor.aimAngle or ((actor.facing or 1) >= 0 and 0 or math.pi)
    local hasGrapple = (actor.grapple ~= nil)
    local grappleReady = hasGrapple and ((actor.aiGrappleCd or 0) <= 0 and 1.0 or 0.0) or -1.0
    local tetherVal = -1.0
    if actor.tether then
        tetherVal = actor.tether.isTaut and 1.0 or 0.5
    end
    local hasGlider = (actor.pack and actor.pack.sub == "glider") and true or false
    local gliderVal = actor.gliding and 1.0 or (hasGlider and 0.5 or -1.0)
    local wallCoyoteVal = ((actor.wallCoyote or 0) > 0) and (actor.wallTouchDir or 0) or 0.0

    inp[0]  = clamp1((actor.vx or 0) / Constants.NN_VEL_NORM_X)
    inp[1]  = clamp1((actor.vy or 0) / Constants.NN_VEL_NORM_Y)
    inp[2]  = actor.onGround and 1.0 or -1.0
    inp[3]  = actor.crouching and 1.0 or -1.0
    local hpRatio = (actor.hp or 0) / math.max(1, actor.maxHP or 1)
    local energyRatio = (actor.energy or 0) / math.max(1, actor.maxEnergy or 1)
    inp[4]  = clamp1(hpRatio * 2.0 - 1.0)
    inp[5]  = clamp1(energyRatio * 2.0 - 1.0)
    inp[6]  = canFly and 1.0 or -1.0
    inp[7]  = isMelee and 1.0 or -1.0
    inp[8]  = canCrouch and 1.0 or -1.0
    inp[9]  = projGravMode
    inp[10] = readyToFire and 1.0 or -1.0
    inp[11] = canAffordShot and 1.0 or -1.0
    inp[12] = windupFrac
    inp[13] = launchSpeedNorm
    inp[14] = log2Norm((actor.mass or Constants.MASS_BASE) / Constants.MASS_BASE, 2.0)
    inp[15] = clamp1(((actor.speed or Constants.WALK_SPEED_BASE) / Constants.WALK_SPEED_BASE) - 1.0)
    inp[16] = clamp1(((actor.jumpVel or Constants.JUMP_SPEED_BASE) / Constants.JUMP_SPEED_BASE) - 1.0)
    inp[17] = gliderVal
    inp[18] = grappleReady
    inp[19] = tetherVal
    inp[20] = math.cos(aimAngle)
    inp[21] = math.sin(aimAngle)
    inp[22] = wallCoyoteVal
    inp[23] = clamp1((bodyH / 64.0) * 2.0 - 1.0)

    -- [24..33] Local environment physics & proprioceptive feedback (online system identification!)
    local effGrav = worldGrav * (actor.gravityScale ~= nil and actor.gravityScale or 1.0)
    local gax, gay = 0.0, 0.0
    if world then
        gax, gay = Physics.sampleGravityFieldAccel(world, ax, ay)
    end
    local windY = actor._localWindY or 0.0
    local frictionLog = 0.0
    local gf = actor.groundFriction or 1.0
    if actor.onGround and gf > 0 then
        frictionLog = clamp1(math.log(math.max(0.05, gf)) / LOG2 * 0.5)
    end
    local worldScale = Physics.getWorldLevelScale(world)
    local lc = actor._lastContact
    local lastWallDir = (lc and lc.hitWall) and (lc.wallDir or 0) or 0.0
    local lastCeil = (lc and lc.hitCeiling) and 1.0 or -1.0
    local lastHaz = (lc and lc.touchedHazard) and 1.0 or -1.0
    local swingOrPrevMove = actor.tether
        and clamp1((actor.tether.anchorY - ay) / 300.0)
        or clamp1((actor._lastNNCmd and actor._lastNNCmd.moveDir or 0) * (actor._lastNNCmd and actor._lastNNCmd.speedScale or 1.0))

    inp[24] = clamp1((effGrav / Constants.GRAVITY) - 1.0)
    inp[25] = clamp1(gax / Constants.GRAV_WALL_ACCEL)
    inp[26] = clamp1(gay / Constants.GRAV_WALL_ACCEL)
    inp[27] = clamp1(windY / Constants.UPDRAFT_WIND_SPEED)
    inp[28] = frictionLog
    inp[29] = log2Norm(worldScale, 3.0)
    inp[30] = lastWallDir
    inp[31] = lastCeil
    inp[32] = lastHaz
    inp[33] = swingOrPrevMove

    -- [34..39] Local visual footing, pit, head-overhang & wall-clearable feelers + ground restitution
    local probeDir = (actor._lastNNCmd and actor._lastNNCmd.moveDir ~= 0 and actor._lastNNCmd.moveDir)
        or (dx and math.abs(dx) > 8 and (dx >= 0 and 1 or -1))
        or (actor.facing or 1)
    inp[34] = probeColumnSupport(world, ax + probeDir * (halfBodyW + 24), footY, plats, nPlats)
    inp[35] = probeColumnSupport(world, ax + probeDir * (halfBodyW + 64), footY, plats, nPlats)
    inp[36] = probeColumnSupport(world, ax - probeDir * (halfBodyW + 24), footY, plats, nPlats)

    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local standH = actor.standingHeight or (canCrouch and Constants.HUMANOID_STANDING_HEIGHT or bodyH)
    local ohX = WorldGrid.wrapPixelX(ax + probeDir * (halfBodyW + 22), world)
    local ohTx = math.floor(ohX / tilePx)
    local footTy = math.floor((footY - 10) / tilePx)
    local headTy = math.floor((footY - standH + 6) / tilePx)
    local footBlocked = world and WorldGrid.isSolid(world, ohTx, footTy) or false
    local headBlocked = world and (headTy ~= footTy and WorldGrid.isSolid(world, ohTx, headTy) or footBlocked) or false
    if headBlocked and not footBlocked then
        inp[37] = 1.0  -- Low overhang: crouch tunnel!
    elseif footBlocked then
        inp[37] = -0.5 -- Full wall
    else
        inp[37] = 0.0  -- Open air
    end
    if footBlocked or headBlocked then
        local jv = actor.jumpVel or Constants.JUMP_SPEED_BASE
        local maxJumpPx = (jv * jv) / (2.0 * math.max(200.0, effGrav > 0 and effGrav or Constants.GRAVITY))
        local maxClearTiles = math.max(1, math.floor(maxJumpPx / tilePx))
        local clearable = false
        for lift = 1, maxClearTiles do
            local topTy = footTy - lift
            if not WorldGrid.isSolid(world, ohTx, topTy) and not WorldGrid.isSolid(world, ohTx, topTy - 1) then
                clearable = true
                break
            end
        end
        inp[38] = clearable and 1.0 or -1.0
    else
        inp[38] = 0.0
    end
    inp[39] = clamp1((((lc and lc.floorRestitution) or 0.2) * 2.0) - 1.0)

    -- [40..45] Ecological Drives & Homeostasis Conditioning (food chain / flee / forage / social!)
    local drives = actor.drives
    local profile = actor.brain and actor.brain.profile
    local dHunt, dSurvive, dForage, dSocial
    if drives then
        dHunt = drives.hunt or 0.0
        dSurvive = drives.survive or 0.0
        dForage = drives.forage or 0.0
        dSocial = drives.social or 0.0
    elseif actor.isGuard or (actor.brain and actor.brain.profileName == "guard") then
        -- Guards: keep allies alive > stay alive > kill enemies
        dHunt = (target ~= nil) and 0.65 or 0.15
        dSurvive = math.min(1.0, 0.55 + (1.0 - hpRatio) * 0.45)
        dForage = 0.0
        dSocial = 1.0
    elseif isBomber then
        -- Kamikaze Probes: maximize enemy blast damage, minimize ally blast damage
        dHunt = 1.0
        dSurvive = 0.0
        dForage = 0.0
        dSocial = 0.85
    else
        dHunt = (target ~= nil) and (profile and profile.aggression or 0.8) or 0.2
        dSurvive = math.min(1.0, (profile and profile.caution or 0.35) + (1.0 - hpRatio) * 0.65)
        dForage = (actor.ecoWaypoint and actor.ecoWaypoint.kind == "forage") and 1.0 or ((target == nil) and 0.6 or 0.0)
        dSocial = (actor.leashPost ~= nil or (actor.ecoWaypoint and actor.ecoWaypoint.kind == "social")) and 0.85 or 0.0
    end
    inp[40] = clamp1(dHunt * 2.0 - 1.0)
    inp[41] = clamp1(dSurvive * 2.0 - 1.0)
    inp[42] = clamp1(dForage * 2.0 - 1.0)
    inp[43] = clamp1(dSocial * 2.0 - 1.0)
    inp[44] = clamp1(1.0 - 2.0 * energyRatio)
    inp[45] = clamp1(1.0 - 2.0 * hpRatio)

    -- [46..59] Primary focus entity (target / prey; strictly zeroed outside +/-960 x +/-540 viewport)
    local targetOnScreen = target ~= nil and (target.hp or 0) > 0
        and math.abs(dx or 0) <= halfW and math.abs(dy or 0) <= halfH
    if targetOnScreen then
        inp[46] = 1.0
        inp[47] = hasLOS and 1.0 or -1.0
        local safeDist = math.max(1.0, dist or math.sqrt((dx or 0) * (dx or 0) + (dy or 0) * (dy or 0)))
        inp[48] = clamp1((dx or 0) / safeDist)
        inp[49] = clamp1((dy or 0) / safeDist)
        inp[50] = clamp1(((target.vx or 0) - (actor.vx or 0)) / Constants.NN_VEL_NORM_X)
        inp[51] = clamp1(((target.vy or 0) - (actor.vy or 0)) / Constants.NN_VEL_NORM_Y)
        inp[52] = clamp1(((dist or 0) / sightR) * 2.0 - 1.0)
        inp[53] = clamp1(((target.hp or 0) / math.max(1, target.maxHP or 1)) * 2.0 - 1.0)
        inp[54] = target.onGround and 1.0 or -1.0
        inp[55] = target.crouching and 1.0 or -1.0
        inp[56] = (((target.windupTimer or 0) > 0) or ((target.pounceWindup or 0) > 0) or ((target.detonateTimer or 0) > 0) or (target.activeBeam ~= nil)) and 1.0 or -1.0
        inp[57] = (target.flying == true) and 1.0 or -1.0
        inp[58] = isMeleeActor(target) and 1.0 or -1.0
        inp[59] = log2Norm((actor.mass or Constants.MASS_BASE) / math.max(1.0, target.mass or Constants.MASS_BASE), 2.0)
    else
        inp[46] = -1.0
        inp[47] = -1.0
        for i = 48, 59 do inp[i] = 0.0 end
    end

    -- [60..63] Secondary hostile / apex threat inside viewport
    local threat2, threat2D2 = nil, math.huge
    local function considerThreat2(e)
        if not e or e == actor or e == target or (e.hp or 0) <= 0 then return end
        if not Factions.isHostile(actor, e) then return end
        local edx = WorldGrid.shortestHorizontalDistance(e.x or 0, ax, world)
        local edy = ((e.y or 0) - (e.h or 48) * 0.5) - ay
        if math.abs(edx) <= halfW and math.abs(edy) <= halfH then
            local d2 = edx * edx + edy * edy
            if d2 < threat2D2 then threat2D2 = d2; threat2 = e end
        end
    end
    if ctx then
        if ctx.players then
            for i = 1, #ctx.players do
                local entry = ctx.players[i]
                considerThreat2(entry and (entry.player or entry))
            end
        end
        if ctx.localPlayer then considerThreat2(ctx.localPlayer) end
        if ctx.player then considerThreat2(ctx.player) end
        if ctx.enemies then
            for i = 1, #ctx.enemies do considerThreat2(ctx.enemies[i]) end
        end
        if ctx.guards then
            for i = 1, #ctx.guards do considerThreat2(ctx.guards[i]) end
        end
    end
    if threat2 then
        local tdx = WorldGrid.shortestHorizontalDistance(threat2.x or 0, ax, world)
        local tdy = ((threat2.y or 0) - (threat2.h or 48) * 0.5) - ay
        local tDist = math.max(1.0, math.sqrt(threat2D2))
        local closing = -((tdx * ((threat2.vx or 0) - (actor.vx or 0))) + (tdy * ((threat2.vy or 0) - (actor.vy or 0)))) / tDist
        inp[60] = clamp1(tdx / halfW)
        inp[61] = clamp1(tdy / halfH)
        inp[62] = clamp1(closing / Constants.NN_VEL_NORM_X)
        inp[63] = 1.0
    else
        inp[60] = 0.0; inp[61] = 0.0; inp[62] = 0.0; inp[63] = -1.0
    end

    -- [64..67] Nearest conspecific / ally / mate / resource waypoint inside viewport
    local ecoX, ecoY, ecoRole, ecoVis = 0.0, 0.0, 0.0, -1.0
    local wp = actor.ecoWaypoint
    if wp and wp.x and wp.y then
        local wdx = WorldGrid.shortestHorizontalDistance(wp.x, ax, world)
        local wdy = wp.y - ay
        if math.abs(wdx) <= halfW and math.abs(wdy) <= halfH then
            ecoX = clamp1(wdx / halfW)
            ecoY = clamp1(wdy / halfH)
            ecoRole = wp.roleFlag ~= nil and wp.roleFlag or ((wp.kind == "forage") and -1.0 or ((wp.kind == "social") and 1.0 or 0.0))
            ecoVis = 1.0
        end
    end
    -- Scan visible same-faction allies BEFORE falling back to static leashPost so Guards
    -- always sense endangered allies and Kamikaze Probes always sense nearby allies to avoid!
    if ecoVis < 0 and ctx then
        local isGuardRole = actor.isGuard or (actor.brain and actor.brain.profileName == "guard") or dSocial >= 0.90
        local pickAlly, pickHpRatio, pickD2 = nil, 2.0, math.huge
        local function considerAlly(e)
            if not e or e == actor or (e.hp or 0) <= 0 or not Factions.isSameFaction(actor, e) then return end
            local adx = WorldGrid.shortestHorizontalDistance(e.x or 0, ax, world)
            local ady = ((e.y or 0) - (e.h or 48) * 0.5) - ay
            if math.abs(adx) <= halfW and math.abs(ady) <= halfH then
                local d2 = adx * adx + ady * ady
                local eHpR = (e.hp or 0) / math.max(1.0, e.maxHP or 1.0)
                if isGuardRole and not isBomber then
                    -- Guards prioritize the most injured visible ally (tie-break: closest)
                    if eHpR < pickHpRatio - 0.01 or (math.abs(eHpR - pickHpRatio) <= 0.01 and d2 < pickD2) then
                        pickHpRatio = eHpR; pickD2 = d2; pickAlly = e
                    end
                elseif d2 < pickD2 then
                    pickHpRatio = eHpR; pickD2 = d2; pickAlly = e
                end
            end
        end
        if ctx.players then
            for i = 1, #ctx.players do
                local entry = ctx.players[i]
                considerAlly(entry and (entry.player or entry))
            end
        end
        if ctx.localPlayer then considerAlly(ctx.localPlayer) end
        if ctx.player then considerAlly(ctx.player) end
        if ctx.enemies then for i = 1, #ctx.enemies do considerAlly(ctx.enemies[i]) end end
        if ctx.guards then for i = 1, #ctx.guards do considerAlly(ctx.guards[i]) end end
        if pickAlly then
            ecoX = clamp1(WorldGrid.shortestHorizontalDistance(pickAlly.x or 0, ax, world) / halfW)
            ecoY = clamp1((((pickAlly.y or 0) - (pickAlly.h or 48) * 0.5) - ay) / halfH)
            ecoRole = (isGuardRole and not isBomber) and (0.5 + 0.5 * (1.0 - math.max(0.0, math.min(1.0, pickHpRatio)))) or 1.0
            ecoVis = 1.0
        end
    end
    if ecoVis < 0 and actor.leashPost and actor.leashPost.x and actor.leashPost.y then
        local ldx = WorldGrid.shortestHorizontalDistance(actor.leashPost.x, ax, world)
        local ldy = actor.leashPost.y - ay
        if math.abs(ldx) <= halfW and math.abs(ldy) <= halfH then
            ecoX = clamp1(ldx / halfW); ecoY = clamp1(ldy / halfH); ecoRole = 0.0; ecoVis = 1.0
        end
    end
    inp[64] = ecoX; inp[65] = ecoY; inp[66] = ecoRole; inp[67] = ecoVis

    -- [68..99] 16-direction sub-tile + FloatingPlatform semantic raycasts out to viewport edge
    local minPlatY, maxPlatY = math.huge, -math.huge
    for p = 1, nPlats do
        local plat = plats[p]
        if plat.y < minPlatY then minPlatY = plat.y end
        local pb = plat.y + plat.h
        if pb > maxPlatY then maxPlatY = pb end
    end
    for r = 1, 16 do
        local dir = RAY_DIRS[r]
        local dNorm, flag = castSensorRay(world, ax, ay, dir[1], dir[2], plats, nPlats, minPlatY, maxPlatY)
        local base = 66 + r * 2
        inp[base]     = dNorm * 2.0 - 1.0
        inp[base + 1] = flag
    end

    -- [100..103] Nearest on-screen dynamic Floating Platform
    local nearPlat, nearPlatD2 = nil, math.huge
    if nPlats > 0 then
        for i = 1, nPlats do
            local plat = plats[i]
            local pdx = WorldGrid.shortestHorizontalDistance(plat.x, ax, world)
            local pdy = plat.y - ay
            if math.abs(pdx) <= halfW and math.abs(pdy) <= halfH then
                local d2 = pdx * pdx + pdy * pdy
                if d2 < nearPlatD2 then
                    nearPlatD2 = d2
                    nearPlat = plat
                end
            end
        end
    end
    if nearPlat then
        inp[100] = clamp1(WorldGrid.shortestHorizontalDistance(nearPlat.x, ax, world) / halfW)
        inp[101] = clamp1((nearPlat.y - ay) / halfH)
        inp[102] = clamp1((nearPlat.vy or 0) / Constants.NN_PLAT_VEL_NORM)
        inp[103] = 1.0
    else
        inp[100] = 0.0; inp[101] = 0.0; inp[102] = 0.0; inp[103] = -1.0
    end

    -- [104..115] Nearest 3 threat-ranked visible hostile projectiles inside +/-960 x +/-540
    local p1S, p2S, p3S = math.huge, math.huge, math.huge
    local p1, p2, p3 = nil, nil, nil
    if ctx and ctx.projectiles then
        local projs = ctx.projectiles
        for i = 1, #projs do
            local proj = projs[i]
            if Factions.canDamage(proj, actor) then
                local pdx = WorldGrid.shortestHorizontalDistance(proj.x or 0, ax, world)
                local pdy = (proj.y or 0) - ay
                if math.abs(pdx) <= halfW and math.abs(pdy) <= halfH then
                    local score = projectileThreatScore(pdx, pdy, proj.vx or 0, proj.vy or 0, ax, ay, pdx * pdx + pdy * pdy)
                    if score < p1S then
                        p3S, p3 = p2S, p2
                        p2S, p2 = p1S, p1
                        p1S, p1 = score, proj
                    elseif score < p2S then
                        p3S, p3 = p2S, p2
                        p2S, p2 = score, proj
                    elseif score < p3S then
                        p3S, p3 = score, proj
                    end
                end
            end
        end
    end
    local function writeProj(slot, proj)
        local base = 104 + (slot - 1) * 4
        if proj then
            inp[base]     = clamp1(WorldGrid.shortestHorizontalDistance(proj.x or 0, ax, world) / halfW)
            inp[base + 1] = clamp1(((proj.y or 0) - ay) / halfH)
            inp[base + 2] = clamp1((proj.vx or 0) / velNorm)
            inp[base + 3] = clamp1((proj.vy or 0) / velNorm)
        else
            inp[base] = 0.0; inp[base + 1] = 0.0; inp[base + 2] = 0.0; inp[base + 3] = 0.0
        end
    end
    writeProj(1, p1)
    writeProj(2, p2)
    writeProj(3, p3)

    -- [116..119] v0.30.1 Newtonian flight fuel & weapon/explosive physics channels
    if canFly then
        local fRatio = (actor.fuel or 0) / math.max(0.1, actor.maxFuel or Constants.FLY_FUEL_MAX)
        inp[116] = clamp1(fRatio * 2.0 - 1.0)
    else
        inp[116] = 0.0
    end
    if isBomber then
        inp[117] = clamp1(Constants.BOMBER_PROBE_BLAST_RADIUS / 200.0)
    elseif wpn and wpn.explosive then
        inp[117] = clamp1((wpn.blastRadius or wpn.blast or Constants.BLAST_BASE_RADIUS) / 200.0)
    else
        inp[117] = 0.0
    end
    if isBeam then
        inp[118] = 1.0
    elseif wpn and wpn.bouncesAllSolids then
        inp[118] = 0.5
    elseif wpn and wpn.sub == "mine" then
        inp[118] = -0.5
    elseif isBomber then
        inp[118] = -1.0
    else
        inp[118] = 0.0
    end
    if targetOnScreen then
        if target.aiBehavior == "flying_bomber" or target.kind == "bomber_probe" then
            inp[119] = (target.detonateTimer or 0) > 0 and 1.0 or 0.75
        elseif target.weapon and target.weapon.explosive then
            inp[119] = clamp1(((target.weapon.blastRadius or target.weapon.blast or 100) / 200.0) * 0.8)
        else
            inp[119] = 0.0
        end
    else
        inp[119] = 0.0
    end
end

-- Decodes `nnBrain.out[0..11]` into `cmd` (universal AIController command struct).
function NNSensors.decodeToCommand(actor, out, cmd)
    local moveX = out[0]
    if math.abs(moveX) < Constants.NN_MOVE_DEADZONE then
        cmd.moveDir = 0
        cmd.speedScale = 0
    else
        cmd.moveDir = moveX > 0 and 1 or -1
        cmd.speedScale = math.min(1.0, math.abs(moveX))
    end

    local moveY = out[1]
    if math.abs(moveY) < Constants.NN_MOVE_DEADZONE then
        cmd.moveY = 0
    else
        cmd.moveY = clamp1(moveY)
    end

    local wantJump = out[2] > Constants.NN_THRESH_JUMP
    cmd.jump = wantJump
    cmd.jumpHeld = wantJump
    cmd.jumpPressed = nil -- Computed per physics tick inside AIController.executeGround via actor._prevJumpHeld

    cmd.crouch = out[3] > Constants.NN_THRESH_CROUCH
    cmd.dropThrough = out[4] > Constants.NN_THRESH_DROP

    local aimX, aimY = out[5], out[6]
    if math.abs(aimX) > Constants.NN_AIM_DEADZONE or math.abs(aimY) > Constants.NN_AIM_DEADZONE then
        cmd.aimAngle = math.atan2(aimY, aimX)
        actor.facing = aimX >= 0 and 1 or -1
    elseif cmd.moveDir ~= 0 then
        actor.facing = cmd.moveDir
        cmd.aimAngle = cmd.moveDir > 0 and 0 or math.pi
    end

    cmd.fire = out[7] > Constants.NN_THRESH_FIRE

    local grappleOut = out[8]
    local wantGrapple = grappleOut > Constants.NN_THRESH_GRAPPLE
    cmd.grappleHold = wantGrapple
    cmd.allowHorizontalGrapple = true

    -- Tether control (reel in/out via moveY + tangential swing pump via moveX + clean release)
    if actor.tether then
        if not wantGrapple then
            cmd.grappleRelease = true
            cmd.wantClimb = false
        else
            cmd.wantClimb = true
            if math.abs(moveY) > Constants.NN_THRESH_REEL then
                cmd.tetherReel = clamp1(moveY)
            else
                cmd.tetherReel = 0
            end
            cmd.tetherPump = (math.abs(moveX) >= Constants.NN_MOVE_DEADZONE) and clamp1(moveX) or 0
        end
    else
        cmd.grappleRelease = false
        if wantGrapple then
            cmd.wantClimb = true
            local gx, gy = out[9], out[10]
            if math.abs(gx) < Constants.NN_AIM_DEADZONE and math.abs(gy) < Constants.NN_AIM_DEADZONE then
                gx, gy = 0, -1
            end
            local gLen = math.sqrt(gx * gx + gy * gy)
            local dist = Constants.NN_GRAPPLE_AIM_DIST
            cmd.climbTargetX = (actor.x or 0) + (gx / gLen) * dist
            cmd.climbTargetY = (actor.y or 0) - 26 + (gy / gLen) * dist
            cmd.tetherReel = (math.abs(moveY) > Constants.NN_THRESH_REEL) and clamp1(moveY) or 0.8
        else
            cmd.wantClimb = false
        end
    end

    -- Voluntary Glider deployment when airborne with a glider and not holding grapple
    if actor.pack and actor.pack.sub == "glider" and not actor.onGround and not actor.tether then
        cmd.gliderActive = (wantJump and (actor.vy or 0) > Constants.GLIDER_AUTO_DEPLOY_VY) or (moveY < -0.25)
    else
        cmd.gliderActive = nil
    end

    -- Secondary utility / gadget / eat / mate / interact trigger (future-proof out[11])
    cmd.utility = (out[11] or -1.0) > Constants.NN_THRESH_UTILITY

    return cmd
end

NNSensors.RAY_DIRS = RAY_DIRS
NNSensors.TILE_CLASS = TILE_CLASS
NNSensors.castSensorRay = castSensorRay

return NNSensors
