-- =============================================================================
-- MODULAR COMPONENT-BRAIN SENSORS, 4-FLOAT INTENT BUS & DECODERS (v0.31.1)
-- Strictly separates Locomotion and Combat perception/action spaces while
-- bridging them with a compact 4-float Intent Bus:
--   intentBus[1] = want_range     (-1 rush/dive, 0 hold, +1 kite)
--   intentBus[2] = want_brace     (+1 hold still / crouch-brace)
--   intentBus[3] = want_strafe    (-1..+1 flank / dodge bias)
--   intentBus[4] = combat_urgency (0..1 combat pressure vs safe transit)
-- Zero-sensor-shift guarantee: Phase 1 waypoint B and Phase 3 combat focus
-- share the exact same goal input slots (goal_visible, goal_los, goal_dx, ...).
-- =============================================================================

local Constants = require("src.config.constants")
local WeaponComponents = require("src.config.weapon_components")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AIController = require("src.entities.ai_controller")
local NNEngine = require("src.ai.nn_engine")
local NNSensors = require("src.ai.nn_sensors")

local NNComponentSensors = {}

-- Named input/output schemas for exact Net2Net cross-patch migration per component.
local SCHEMAS = {}

-- 1. loco_walk: 90 -> 8
local lwIn = {
    -- [0..15] Self kinematics & body multipliers (16)
    "self_vx", "self_vy", "self_on_ground", "self_crouching", "self_can_crouch",
    "self_hp", "self_energy", "self_mass_log", "self_walk_speed_rel", "self_jump_vel_rel",
    "self_body_height", "self_glider", "self_grapple_ready", "self_tether_state",
    "self_wall_coyote", "self_prev_move_x",
    -- [16..29] Environment & local feelers (14)
    "env_gravity_rel", "env_grav_ax", "env_grav_ay", "env_wind_y", "env_friction_log",
    "env_ground_restitution", "self_last_wall_dir", "self_last_ceil", "self_last_haz",
    "feeler_floor_near_fwd", "feeler_floor_far_fwd", "feeler_floor_near_back",
    "feeler_head_overhang_fwd", "feeler_wall_clearable_fwd",
    -- [30..35] Goal / Focus vector — zero-sensor-shift slot (6)
    "goal_visible", "goal_los", "goal_dx", "goal_dy", "goal_dist", "goal_rel_vx",
    -- [36..41] Intent Bus + role posture (6)
    "intent_want_range", "intent_want_brace", "intent_want_strafe", "intent_urgency",
    "drive_protect_ally", "drive_hold_post",
    -- [42..45] Ally / escort / post anchor (4)
    "ally_or_post_dx", "ally_or_post_dy", "ally_hp_or_threat", "ally_visible",
}
for r = 0, 15 do
    lwIn[#lwIn + 1] = "ray_" .. r .. "_dist"
    lwIn[#lwIn + 1] = "ray_" .. r .. "_cls"
end
for _, nm in ipairs({ "plat_dx", "plat_dy", "plat_vy", "plat_visible" }) do lwIn[#lwIn + 1] = nm end
for p = 1, 2 do
    lwIn[#lwIn + 1] = "proj" .. p .. "_dx"
    lwIn[#lwIn + 1] = "proj" .. p .. "_dy"
    lwIn[#lwIn + 1] = "proj" .. p .. "_vx"
    lwIn[#lwIn + 1] = "proj" .. p .. "_vy"
end
SCHEMAS.loco_walk = {
    inNames = lwIn,
    outNames = { "move_x", "move_y", "jump", "crouch", "drop_through", "grapple", "grapple_aim_x", "grapple_aim_y" },
}

-- 2. loco_fly: 74 -> 4
local lfIn = {
    -- [0..11] Self Newtonian flyer state (12)
    "self_vx", "self_vy", "self_on_ground", "self_hp", "self_fly_fuel", "self_fuel_low",
    "self_mass_log", "self_walk_speed_rel", "self_body_height",
    "self_last_wall_dir", "self_last_ceil", "self_last_haz",
    -- [12..17] Environment (6)
    "env_gravity_rel", "env_grav_ax", "env_grav_ay", "env_wind_y", "env_ground_restitution", "self_prev_move_x",
    -- [18..23] Goal / Focus vector (6)
    "goal_visible", "goal_los", "goal_dx", "goal_dy", "goal_dist", "goal_rel_vx",
    -- [24..29] Intent Bus + role posture (6)
    "intent_want_range", "intent_want_brace", "intent_want_strafe", "intent_urgency",
    "drive_protect_ally", "drive_hold_post",
    -- [30..33] Ally / post anchor (4)
    "ally_or_post_dx", "ally_or_post_dy", "ally_hp_or_threat", "ally_visible",
}
for r = 0, 15 do
    lfIn[#lfIn + 1] = "ray_" .. r .. "_dist"
    lfIn[#lfIn + 1] = "ray_" .. r .. "_cls"
end
for p = 1, 2 do
    lfIn[#lfIn + 1] = "proj" .. p .. "_dx"
    lfIn[#lfIn + 1] = "proj" .. p .. "_dy"
    lfIn[#lfIn + 1] = "proj" .. p .. "_vx"
    lfIn[#lfIn + 1] = "proj" .. p .. "_vy"
end
SCHEMAS.loco_fly = {
    inNames = lfIn,
    outNames = { "thrust_x", "thrust_y", "hover_throttle", "land_refuel" },
}

-- 3. combat_ranged: 52 -> 8
SCHEMAS.combat_ranged = {
    inNames = {
        -- [0..17] Self weapon & kinematics (18)
        "self_vx", "self_vy", "self_on_ground", "self_crouching", "self_hp", "self_energy",
        "self_ready_fire", "self_can_afford", "self_windup_frac", "proj_gravity_mode",
        "self_launch_speed", "self_weapon_blast", "self_weapon_mode",
        "self_aim_cos", "self_aim_sin", "self_can_fly", "self_fly_fuel", "self_prev_move_x",
        -- [18..21] Ballistic environment (4)
        "env_gravity_rel", "env_grav_ax", "env_grav_ay", "env_wind_y",
        -- [22..35] Primary target (14)
        "target_visible", "target_los", "target_dir_x", "target_dir_y",
        "target_rel_vx", "target_rel_vy", "target_dist", "target_hp",
        "target_on_ground", "target_crouching", "target_windup", "target_flying",
        "target_explosive_threat", "target_mass_ratio",
        -- [36..43] Secondary threat + nearest ally / friendly-fire line (8)
        "threat2_dx", "threat2_dy", "threat2_closing", "threat2_visible",
        "ally_dx", "ally_dy", "ally_in_line_or_hp", "ally_visible",
        -- [44..47] Role drives (4)
        "drive_hunt", "drive_protect_ally", "drive_hold_post", "drive_self_preserve",
        -- [48..51] Top-1 incoming projectile (4)
        "proj1_dx", "proj1_dy", "proj1_vx", "proj1_vy",
    },
    outNames = {
        "aim_x", "aim_y", "fire", "utility",
        "intent_want_range", "intent_want_brace", "intent_want_strafe", "intent_urgency",
    },
}

-- 4. combat_melee: 40 -> 7
SCHEMAS.combat_melee = {
    inNames = {
        -- [0..9] Self melee kinematics (10)
        "self_vx", "self_vy", "self_on_ground", "self_hp", "self_energy",
        "self_ready_pounce", "self_mass_log", "self_walk_speed_rel", "self_jump_vel_rel", "self_prev_move_x",
        -- [10..11] Environment (2)
        "env_gravity_rel", "env_friction_log",
        -- [12..23] Primary target (12)
        "target_visible", "target_los", "target_dir_x", "target_dir_y",
        "target_rel_vx", "target_rel_vy", "target_dist", "target_hp",
        "target_on_ground", "target_crouching", "target_windup", "target_flying",
        -- [24..31] Threat2 + Ally + Role (8)
        "threat2_dx", "threat2_dy", "threat2_visible",
        "ally_dx", "ally_dy", "ally_visible", "drive_hunt", "drive_self_preserve",
        -- [32..39] Proj1 + local combat feelers (8)
        "proj1_dx", "proj1_dy", "proj1_vx", "proj1_vy",
        "feeler_floor_near_fwd", "feeler_wall_clearable_fwd", "target_explosive_threat", "target_mass_ratio",
    },
    outNames = {
        "aim_x", "aim_y", "pounce_strike",
        "intent_want_range", "intent_want_brace", "intent_want_strafe", "intent_urgency",
    },
}

-- 5. combat_bomber: 44 -> 7
SCHEMAS.combat_bomber = {
    inNames = {
        -- [0..11] Self explosive/flight state (12)
        "self_vx", "self_vy", "self_hp", "self_fly_fuel", "self_detonate_armed", "self_detonate_frac",
        "self_blast_radius", "self_mass_log", "self_walk_speed_rel", "env_gravity_rel", "env_grav_ax", "env_grav_ay",
        -- [12..21] Primary target (10)
        "target_visible", "target_los", "target_dir_x", "target_dir_y",
        "target_rel_vx", "target_rel_vy", "target_dist", "target_hp",
        "target_flying", "target_in_blast_radius",
        -- [22..35] Multi-enemy cluster + ally blast safety + role (14)
        "enemy2_dx", "enemy2_dy", "enemy2_dist", "enemy2_in_blast", "enemies_in_blast_norm",
        "ally_dx", "ally_dy", "ally_dist", "ally_in_blast", "allies_in_blast_norm", "ally_visible",
        "drive_hunt", "drive_protect_ally", "drive_self_preserve",
        -- [36..43] Top-2 incoming projectiles (8)
        "proj1_dx", "proj1_dy", "proj1_vx", "proj1_vy",
        "proj2_dx", "proj2_dy", "proj2_vx", "proj2_vy",
    },
    outNames = {
        "dive_x", "dive_y", "arm_fuse",
        "intent_want_range", "intent_want_brace", "intent_want_strafe", "intent_urgency",
    },
}

NNComponentSensors.SCHEMAS = SCHEMAS

-- Sanity-check schema lengths against constants on module load
assert(#SCHEMAS.loco_walk.inNames == Constants.NN_LOCO_WALK_IN and #SCHEMAS.loco_walk.outNames == Constants.NN_LOCO_WALK_OUT)
assert(#SCHEMAS.loco_fly.inNames == Constants.NN_LOCO_FLY_IN and #SCHEMAS.loco_fly.outNames == Constants.NN_LOCO_FLY_OUT)
assert(#SCHEMAS.combat_ranged.inNames == Constants.NN_COMBAT_RANGED_IN and #SCHEMAS.combat_ranged.outNames == Constants.NN_COMBAT_RANGED_OUT)
assert(#SCHEMAS.combat_melee.inNames == Constants.NN_COMBAT_MELEE_IN and #SCHEMAS.combat_melee.outNames == Constants.NN_COMBAT_MELEE_OUT)
assert(#SCHEMAS.combat_bomber.inNames == Constants.NN_COMBAT_BOMBER_IN and #SCHEMAS.combat_bomber.outNames == Constants.NN_COMBAT_BOMBER_OUT)

local LOG2 = math.log(2)
local function clamp1(v)
    if v ~= v then return 0.0 end
    if v > 1.0 then return 1.0 elseif v < -1.0 then return -1.0 else return v end
end
local function clamp01(v)
    if v ~= v then return 0.0 end
    if v > 1.0 then return 1.0 elseif v < 0.0 then return 0.0 else return v end
end
local function log2Norm(ratio, scale)
    local r = math.max(0.05, ratio or 1.0)
    return clamp1((math.log(r) / LOG2) / (scale or 1.0))
end

local function isSolidTile(world, tx, ty)
    local tid = WorldGrid.getTile(world, tx, ty)
    return tid ~= 0 and (Tiles.IS_SOLID[tid] == true or tid == Tiles.ID.CATWALK)
end

-- Computes local 5-tile footing / overhang / wall-clearable feelers in actor facing direction.
local function computeLocalFeelers(world, actor)
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local dir = (actor.facing and actor.facing < 0) and -1 or 1
    local footTx = math.floor(WorldGrid.wrapPixelX(actor.x or 0, world) / tilePx)
    local footTy = math.floor(((actor.y or 0) + 4) / tilePx)
    local bodyTy = math.floor(((actor.y or 0) - 20) / tilePx)
    local headTy = math.floor(((actor.y or 0) - (actor.h or 52) - 8) / tilePx)
    local nearFwd = isSolidTile(world, footTx + dir, footTy) and 1.0 or (isSolidTile(world, footTx + dir, footTy + 1) and 0.3 or -1.0)
    local farFwd = isSolidTile(world, footTx + dir * 2, footTy) and 1.0 or (isSolidTile(world, footTx + dir * 2, footTy + 1) and 0.3 or -1.0)
    local nearBack = isSolidTile(world, footTx - dir, footTy) and 1.0 or (isSolidTile(world, footTx - dir, footTy + 1) and 0.3 or -1.0)
    local overhang = isSolidTile(world, footTx + dir, headTy) and 1.0 or -1.0
    local wallLow = isSolidTile(world, footTx + dir, bodyTy)
    local wallHigh = isSolidTile(world, footTx + dir, bodyTy - 1)
    local wallClear = (wallLow and not wallHigh) and 1.0 or ((wallLow and wallHigh) and -1.0 or 0.0)
    return nearFwd, farFwd, nearBack, overhang, wallClear
end

local function sampleEnvPhysics(world, actor)
    local grav = (world and world.gravity) or Constants.GRAVITY
    local gravRel = log2Norm(grav / math.max(1, Constants.GRAVITY), 1.0)
    local gAx, gAy = 0.0, 0.0
    if Physics.sampleGravityField then
        gAx, gAy = Physics.sampleGravityField(world, actor.x or 0, (actor.y or 0) - (actor.h or 32) * 0.5)
    end
    local windY = (world and world.windY) or 0.0
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local tx = math.floor(WorldGrid.wrapPixelX(actor.x or 0, world) / tilePx)
    local tyFoot = math.floor(((actor.y or 0) + 4) / tilePx)
    local tid = WorldGrid.getTile(world, tx, tyFoot)
    local def = Tiles.getDef(tid)
    local fric = (def and def.friction) or 1.0
    local rest = (def and def.restitution) or 0.0
    return gravRel, clamp1(gAx / 600.0), clamp1(gAy / 600.0), clamp1(windY / 400.0), log2Norm(fric, 2.0), clamp1(rest * 2.0 - 1.0)
end

local function gatherTopProjectiles(world, actor, ctx, maxKeep)
    local p1, p2 = nil, nil
    local d1, d2 = math.huge, math.huge
    local projs = ctx and ctx.projectiles
    if not projs or #projs == 0 then return nil, nil end
    local ax = actor.x or 0
    local ay = (actor.y or 0) - (actor.h or 32) * 0.5
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local shortDx = WorldGrid.shortestHorizontalDistance
    for i = 1, #projs do
        local pr = projs[i]
        if pr and Factions.canDamage(pr, actor) then
            local dx = shortDx(pr.x or 0, ax, world)
            local dy = (pr.y or 0) - ay
            if math.abs(dx) <= halfW and math.abs(dy) <= halfH then
                local dSq = dx * dx + dy * dy
                if dSq < d1 then
                    d2 = d1; p2 = p1
                    d1 = dSq; p1 = pr
                elseif maxKeep >= 2 and dSq < d2 then
                    d2 = dSq; p2 = pr
                end
            end
        end
    end
    return p1, p2
end

local function writeVisionRays(world, actor, inp, startIdx)
    local ax = actor.x or 0
    local ay = (actor.y or 0) - (actor.h or 32) * 0.5
    local plats = (world and world.floatingPlatforms) or nil
    local nPlats = plats and #plats or 0
    local minPlatY, maxPlatY = math.huge, -math.huge
    if nPlats > 0 then
        for i = 1, nPlats do
            local pl = plats[i]
            if pl.y < minPlatY then minPlatY = pl.y end
            if pl.y + (pl.h or 16) > maxPlatY then maxPlatY = pl.y + (pl.h or 16) end
        end
    end
    local dirs = NNSensors.RAY_DIRS
    local cast = NNSensors.castSensorRay
    for r = 1, 16 do
        local d = dirs[r]
        local normDist, cls = cast(world, ax, ay, d[1], d[2], plats, nPlats, minPlatY, maxPlatY)
        inp[startIdx + (r - 1) * 2] = clamp1(normDist * 2.0 - 1.0)
        inp[startIdx + (r - 1) * 2 + 1] = clamp1(cls)
    end
end

local function writePlatform(world, actor, inp, startIdx)
    local plats = world and world.floatingPlatforms
    if not plats or #plats == 0 then
        inp[startIdx] = 0; inp[startIdx + 1] = 0; inp[startIdx + 2] = 0; inp[startIdx + 3] = -1.0
        return
    end
    local ax, ay = actor.x or 0, actor.y or 0
    local best, bestD = nil, math.huge
    for i = 1, #plats do
        local pl = plats[i]
        local pdx = WorldGrid.shortestHorizontalDistance(pl.x, ax, world)
        local pdy = pl.y - ay
        if math.abs(pdx) <= Constants.NN_SIGHT_HALF_W and math.abs(pdy) <= Constants.NN_SIGHT_HALF_H then
            local d = pdx * pdx + pdy * pdy
            if d < bestD then bestD = d; best = pl end
        end
    end
    if best then
        inp[startIdx] = clamp1(WorldGrid.shortestHorizontalDistance(best.x, ax, world) / Constants.NN_SIGHT_HALF_W)
        inp[startIdx + 1] = clamp1((best.y - ay) / Constants.NN_SIGHT_HALF_H)
        inp[startIdx + 2] = clamp1((best.vy or 0) / Constants.NN_PLAT_VEL_NORM)
        inp[startIdx + 3] = 1.0
    else
        inp[startIdx] = 0; inp[startIdx + 1] = 0; inp[startIdx + 2] = 0; inp[startIdx + 3] = -1.0
    end
end

local function writeProjSlot(world, actor, pr, inp, base)
    if pr then
        local ax = actor.x or 0
        local ay = (actor.y or 0) - (actor.h or 32) * 0.5
        local vn = Constants.NN_PROJ_VEL_NORM
        inp[base] = clamp1(WorldGrid.shortestHorizontalDistance(pr.x or 0, ax, world) / Constants.NN_SIGHT_HALF_W)
        inp[base + 1] = clamp1(((pr.y or 0) - ay) / Constants.NN_SIGHT_HALF_H)
        inp[base + 2] = clamp1((pr.vx or 0) / vn)
        inp[base + 3] = clamp1((pr.vy or 0) / vn)
    else
        inp[base] = 0; inp[base + 1] = 0; inp[base + 2] = 0; inp[base + 3] = 0
    end
end

-- Computes role conditioning drives from creature `rewardProfile` & health state.
function NNComponentSensors.getRoleDrives(actor, allyRef)
    local prof = (actor.def and actor.def.brains and actor.def.brains.rewardProfile) or actor.rewardProfile or "standard"
    local hpFrac = clamp01((actor.hp or 0) / math.max(1, actor.maxHP or 100))
    if prof == "guard" then
        local allyLow = allyRef and ((allyRef.hp or 0) / math.max(1, allyRef.maxHP or 100) < 0.7) or false
        return 0.55, allyLow and 1.0 or 0.75, 0.65, clamp01(1.0 - hpFrac * 0.7)
    elseif prof == "bomber" then
        return 1.0, 0.35, 0.0, 0.10
    end
    return 0.85, 0.0, 0.0, clamp01(1.0 - hpFrac)
end

-- Scans ctx.enemies / ctx.guards / ctx.player for nearest secondary hostile & nearest living ally.
function NNComponentSensors.scanEntities(world, actor, ctx, primaryTarget)
    local ax = actor.x or 0
    local ay = (actor.y or 0) - (actor.h or 32) * 0.5
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local blastR = Constants.BOMBER_PROBE_BLAST_RADIUS
    local threat2, threat2D = nil, math.huge
    local ally, allyD = nil, math.huge
    local enemiesInBlast, alliesInBlast = 0, 0
    local function visit(other)
        if not other or other == actor or (other.hp or 0) <= 0 then return end
        local dx = WorldGrid.shortestHorizontalDistance(other.x or 0, ax, world)
        local dy = ((other.y or 0) - (other.h or 32) * 0.5) - ay
        if math.abs(dx) > halfW or math.abs(dy) > halfH then return end
        local d = math.sqrt(dx * dx + dy * dy)
        if Factions.canDamage(actor, other) then
            if d <= blastR then enemiesInBlast = enemiesInBlast + 1 end
            if other ~= primaryTarget and d < threat2D then
                threat2D = d; threat2 = other
            end
        elseif not Factions.isHostile(actor, other) then
            if d <= blastR then alliesInBlast = alliesInBlast + 1 end
            if d < allyD then allyD = d; ally = other end
        end
    end
    if ctx then
        if ctx.enemies then
            for i = 1, #ctx.enemies do visit(ctx.enemies[i]) end
        end
        if ctx.guards then
            for i = 1, #ctx.guards do visit(ctx.guards[i]) end
        end
        if ctx.player then visit(ctx.player) end
        if ctx.allies then
            for i = 1, #ctx.allies do visit(ctx.allies[i]) end
        end
    end
    return threat2, ally, enemiesInBlast, alliesInBlast
end

-- Checks if an ally sits close to the line-of-fire toward the primary target (friendly-fire guard sensor).
local function allyInLineOfFire(world, actor, ally, target)
    if not ally or not target then return 0.0 end
    local ax, ay = actor.x or 0, (actor.y or 0) - (actor.h or 32) * 0.5
    local tx = WorldGrid.shortestHorizontalDistance(target.x or 0, ax, world)
    local ty = ((target.y or 0) - (target.h or 32) * 0.5) - ay
    local tLen = math.sqrt(tx * tx + ty * ty)
    if tLen < 8 then return 0.0 end
    local alx = WorldGrid.shortestHorizontalDistance(ally.x or 0, ax, world)
    local aly = ((ally.y or 0) - (ally.h or 32) * 0.5) - ay
    local proj = (alx * tx + aly * ty) / tLen
    if proj < 0 or proj > tLen + 40 then return 0.0 end
    local perp = math.abs(alx * ty - aly * tx) / tLen
    return (perp <= 44) and 1.0 or 0.0
end

-- =============================================================================
-- 1. LOCOMOTION: loco_walk (90 -> 8)
-- =============================================================================
function NNComponentSensors.encodeLocoWalk(world, actor, ctx, goalInfo, intentBus, inp)
    local vnX, vnY = Constants.NN_VEL_NORM_X, Constants.NN_VEL_NORM_Y
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local canJump = (actor.tags and actor.tags.canJump ~= false) and ((actor.jumpVel or 0) > 0)
    local canCrouch = (actor.tags and actor.tags.canCrouch == true)

    inp[0] = clamp1((actor.vx or 0) / vnX)
    inp[1] = clamp1((actor.vy or 0) / vnY)
    inp[2] = actor.onGround and 1.0 or -1.0
    inp[3] = actor.crouching and 1.0 or -1.0
    inp[4] = canCrouch and 1.0 or -1.0
    inp[5] = clamp1(((actor.hp or 0) / math.max(1, actor.maxHP or 100)) * 2.0 - 1.0)
    inp[6] = clamp1(((actor.energy or 0) / math.max(1, actor.maxEnergy or 100)) * 2.0 - 1.0)
    inp[7] = log2Norm(Physics.getMass(actor) / Constants.MASS_BASE, 2.0)
    inp[8] = log2Norm((actor.speed or Constants.WALK_SPEED_BASE) / Constants.WALK_SPEED_BASE, 1.0)
    inp[9] = canJump and log2Norm((actor.jumpVel or Constants.JUMP_SPEED_BASE) / Constants.JUMP_SPEED_BASE, 1.0) or -1.0
    inp[10] = clamp1(((actor.h or 52) / 64.0) - 0.8)
    inp[11] = (actor.pack and actor.pack.sub == "glider") and 1.0 or -1.0
    inp[12] = (actor.grapple ~= nil) and 1.0 or -1.0
    inp[13] = actor.tether and (actor.tether.isTaut and 1.0 or 0.5) or -1.0
    inp[14] = ((actor.wallCoyote or 0) > 0) and (actor.wallTouchDir or 0) or 0.0
    inp[15] = clamp1(actor._prevMoveX or 0.0)

    local gravRel, gAx, gAy, windY, fricLog, rest = sampleEnvPhysics(world, actor)
    inp[16] = gravRel; inp[17] = gAx; inp[18] = gAy; inp[19] = windY; inp[20] = fricLog; inp[21] = rest
    inp[22] = clamp1(actor._lastWallDir or 0)
    inp[23] = actor._lastCeilHit and 1.0 or -1.0
    inp[24] = actor._lastHazardHit and 1.0 or -1.0
    local fNear, fFar, fBack, fOver, fWall = computeLocalFeelers(world, actor)
    inp[25] = fNear; inp[26] = fFar; inp[27] = fBack; inp[28] = fOver; inp[29] = fWall

    -- [30..35] Goal / Focus (zero-sensor-shift between Phase 1 waypoint & Phase 3 combat target!)
    if goalInfo and goalInfo.visible then
        inp[30] = 1.0
        inp[31] = goalInfo.hasLOS and 1.0 or -1.0
        inp[32] = clamp1((goalInfo.dx or 0) / halfW)
        inp[33] = clamp1((goalInfo.dy or 0) / halfH)
        inp[34] = clamp1(((goalInfo.dist or 0) / Constants.NN_SIGHT_RADIUS) * 2.0 - 1.0)
        inp[35] = clamp1((goalInfo.relVx or 0) / vnX)
    else
        inp[30] = -1.0; inp[31] = -1.0; inp[32] = 0; inp[33] = 0; inp[34] = 1.0; inp[35] = 0
    end

    -- [36..41] Intent Bus + role posture
    local ib = intentBus
    local _, dProtect, dPost, _ = NNComponentSensors.getRoleDrives(actor, goalInfo and goalInfo.ally)
    inp[36] = clamp1(ib and ib[1] or 0)
    inp[37] = clamp1(ib and ib[2] or 0)
    inp[38] = clamp1(ib and ib[3] or 0)
    inp[39] = clamp01(ib and ib[4] or 0)
    inp[40] = dProtect
    inp[41] = dPost

    -- [42..45] Ally / Post anchor
    local anchorX, anchorY, anchorHp = nil, nil, 1.0
    if goalInfo and goalInfo.ally and (goalInfo.ally.hp or 0) > 0 then
        anchorX, anchorY = goalInfo.ally.x, goalInfo.ally.y
        anchorHp = clamp01((goalInfo.ally.hp or 0) / math.max(1, goalInfo.ally.maxHP or 100))
    elseif actor.leashPost then
        anchorX, anchorY = actor.leashPost.x, actor.leashPost.y
    end
    if anchorX then
        inp[42] = clamp1(WorldGrid.shortestHorizontalDistance(anchorX, actor.x or 0, world) / halfW)
        inp[43] = clamp1((anchorY - (actor.y or 0)) / halfH)
        inp[44] = clamp1(anchorHp * 2.0 - 1.0)
        inp[45] = 1.0
    else
        inp[42] = 0; inp[43] = 0; inp[44] = 0; inp[45] = -1.0
    end

    writeVisionRays(world, actor, inp, 46)       -- [46..77]
    writePlatform(world, actor, inp, 78)         -- [78..81]
    local p1, p2 = gatherTopProjectiles(world, actor, ctx, 2)
    writeProjSlot(world, actor, p1, inp, 82)     -- [82..85]
    writeProjSlot(world, actor, p2, inp, 86)     -- [86..89]
end

function NNComponentSensors.decodeLocoWalk(actor, out, cmd)
    local moveX = out[0]
    if math.abs(moveX) < Constants.NN_MOVE_DEADZONE then
        cmd.moveDir = 0; cmd.speedScale = 0
    else
        cmd.moveDir = moveX > 0 and 1 or -1
        cmd.speedScale = math.min(1.0, math.abs(moveX))
    end
    actor._prevMoveX = cmd.moveDir * cmd.speedScale

    local moveY = out[1]
    cmd.moveY = (math.abs(moveY) < Constants.NN_MOVE_DEADZONE) and 0 or clamp1(moveY)

    local canJump = (actor.tags and actor.tags.canJump ~= false) and ((actor.jumpVel or 0) > 0)
    local wantJump = canJump and (out[2] > Constants.NN_THRESH_JUMP)
    cmd.jump = wantJump
    cmd.jumpHeld = wantJump
    cmd.jumpPressed = nil

    cmd.crouch = (actor.tags and actor.tags.canCrouch == true) and (out[3] > Constants.NN_THRESH_CROUCH)
    cmd.dropThrough = out[4] > Constants.NN_THRESH_DROP

    local wantGrapple = (actor.grapple ~= nil) and (out[5] > Constants.NN_THRESH_GRAPPLE)
    cmd.grappleHold = wantGrapple
    cmd.allowHorizontalGrapple = true
    if actor.tether then
        if not wantGrapple then
            cmd.grappleRelease = true; cmd.wantClimb = false
        else
            cmd.wantClimb = true
            cmd.tetherReel = (math.abs(moveY) > Constants.NN_THRESH_REEL) and clamp1(moveY) or 0
            cmd.tetherPump = (math.abs(moveX) >= Constants.NN_MOVE_DEADZONE) and clamp1(moveX) or 0
        end
    else
        cmd.grappleRelease = false
        if wantGrapple then
            cmd.wantClimb = true
            local gx, gy = out[6], out[7]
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

    if actor.pack and actor.pack.sub == "glider" and not actor.onGround and not actor.tether then
        cmd.gliderActive = (wantJump and (actor.vy or 0) > Constants.GLIDER_AUTO_DEPLOY_VY) or (moveY < -0.25)
    else
        cmd.gliderActive = nil
    end
    return cmd
end

-- =============================================================================
-- 2. LOCOMOTION: loco_fly (74 -> 4)
-- =============================================================================
function NNComponentSensors.encodeLocoFly(world, actor, ctx, goalInfo, intentBus, inp)
    local vnX, vnY = Constants.NN_VEL_NORM_X, Constants.NN_VEL_NORM_Y
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local fRatio = clamp01((actor.fuel or 0) / math.max(0.1, actor.maxFuel or Constants.FLY_FUEL_MAX))

    inp[0] = clamp1((actor.vx or 0) / vnX)
    inp[1] = clamp1((actor.vy or 0) / vnY)
    inp[2] = actor.onGround and 1.0 or -1.0
    inp[3] = clamp1(((actor.hp or 0) / math.max(1, actor.maxHP or 100)) * 2.0 - 1.0)
    inp[4] = clamp1(fRatio * 2.0 - 1.0)
    inp[5] = (fRatio < 0.25 or actor.refueling) and 1.0 or -1.0
    inp[6] = log2Norm(Physics.getMass(actor) / Constants.MASS_BASE, 2.0)
    inp[7] = log2Norm((actor.speed or Constants.WALK_SPEED_BASE) / Constants.WALK_SPEED_BASE, 1.0)
    inp[8] = clamp1(((actor.h or 24) / 48.0) - 0.5)
    inp[9] = clamp1(actor._lastWallDir or 0)
    inp[10] = actor._lastCeilHit and 1.0 or -1.0
    inp[11] = actor._lastHazardHit and 1.0 or -1.0

    local gravRel, gAx, gAy, windY, _, rest = sampleEnvPhysics(world, actor)
    inp[12] = gravRel; inp[13] = gAx; inp[14] = gAy; inp[15] = windY; inp[16] = rest
    inp[17] = clamp1(actor._prevMoveX or 0.0)

    if goalInfo and goalInfo.visible then
        inp[18] = 1.0
        inp[19] = goalInfo.hasLOS and 1.0 or -1.0
        inp[20] = clamp1((goalInfo.dx or 0) / halfW)
        inp[21] = clamp1((goalInfo.dy or 0) / halfH)
        inp[22] = clamp1(((goalInfo.dist or 0) / Constants.NN_SIGHT_RADIUS) * 2.0 - 1.0)
        inp[23] = clamp1((goalInfo.relVx or 0) / vnX)
    else
        inp[18] = -1.0; inp[19] = -1.0; inp[20] = 0; inp[21] = 0; inp[22] = 1.0; inp[23] = 0
    end

    local ib = intentBus
    local _, dProtect, dPost, _ = NNComponentSensors.getRoleDrives(actor, goalInfo and goalInfo.ally)
    inp[24] = clamp1(ib and ib[1] or 0)
    inp[25] = clamp1(ib and ib[2] or 0)
    inp[26] = clamp1(ib and ib[3] or 0)
    inp[27] = clamp01(ib and ib[4] or 0)
    inp[28] = dProtect
    inp[29] = dPost

    local anchor = goalInfo and goalInfo.ally
    if anchor and (anchor.hp or 0) > 0 then
        inp[30] = clamp1(WorldGrid.shortestHorizontalDistance(anchor.x, actor.x or 0, world) / halfW)
        inp[31] = clamp1((anchor.y - (actor.y or 0)) / halfH)
        inp[32] = clamp1(((anchor.hp or 0) / math.max(1, anchor.maxHP or 100)) * 2.0 - 1.0)
        inp[33] = 1.0
    else
        inp[30] = 0; inp[31] = 0; inp[32] = 0; inp[33] = -1.0
    end

    writeVisionRays(world, actor, inp, 34)       -- [34..65]
    local p1, p2 = gatherTopProjectiles(world, actor, ctx, 2)
    writeProjSlot(world, actor, p1, inp, 66)     -- [66..69]
    writeProjSlot(world, actor, p2, inp, 70)     -- [70..73]
end

function NNComponentSensors.decodeLocoFly(actor, out, cmd)
    local tx, ty = out[0], out[1]
    local hover = out[2]
    local landRefuel = out[3] > 0.35
    if landRefuel then
        cmd.moveDir = (math.abs(tx) >= Constants.NN_MOVE_DEADZONE) and (tx > 0 and 1 or -1) or 0
        cmd.speedScale = math.min(0.45, math.abs(tx))
        cmd.moveY = 0.65 -- gentle descent toward landing surface to recharge fuel
        cmd.crouch = true
    else
        if math.abs(tx) < Constants.NN_MOVE_DEADZONE then
            cmd.moveDir = 0; cmd.speedScale = 0
        else
            cmd.moveDir = tx > 0 and 1 or -1
            cmd.speedScale = math.min(1.0, math.abs(tx))
        end
        -- Blend direct vertical thrust with hover bias (negative moveY = upward thrust)
        local combinedY = clamp1(ty + hover * 0.35)
        cmd.moveY = (math.abs(combinedY) < Constants.NN_MOVE_DEADZONE * 0.7) and 0 or combinedY
        cmd.crouch = false
    end
    actor._prevMoveX = cmd.moveDir * cmd.speedScale
    cmd.jump = false; cmd.jumpHeld = false; cmd.jumpPressed = nil
    cmd.dropThrough = false; cmd.grappleHold = false; cmd.grappleRelease = false
    return cmd
end

-- =============================================================================
-- 3. COMBAT: combat_ranged (52 -> 8)
-- =============================================================================
function NNComponentSensors.encodeCombatRanged(world, actor, ctx, targetInfo, inp)
    local vnX, vnY = Constants.NN_VEL_NORM_X, Constants.NN_VEL_NORM_Y
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local wpn = actor.weapon
    local isBeam = wpn and wpn.continuous
    local isZeroGProj = (wpn and (wpn.zeroGProj == true or (wpn.gravityScale ~= nil and wpn.gravityScale == 0) or wpn.sub == "plasma" or wpn.sub == "laser" or wpn.projectileType == "energy")) or (actor.aiBehavior == "flying_ranged")
    local gravMode = (not isBeam and not isZeroGProj) and 1.0 or -1.0
    local readyFire = ((actor.shootCd or 0) <= 0.05) and 1.0 or -1.0
    local shotCost = (wpn and (wpn.energy or wpn.chargePerSec or 0)) or 0
    local canAfford = ((actor.energy or 0) >= shotCost * 0.5) and 1.0 or -1.0
    local windupFrac = ((actor.windupTimer or 0) > 0 and (actor.windupTotal or 0) > 0) and clamp01(1.0 - (actor.windupTimer / actor.windupTotal)) or 0.0
    local launchSpd = 0.0
    if isBeam then
        launchSpd = 1800
    else
        local projMass = (wpn and wpn.projMass) or (isZeroGProj and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
        local shotDmg = (wpn and wpn.energyPerShot) or actor.shotEnergy or Constants.WEAPON_RAW_DPS_BASE
        local pellets = math.max(1, (wpn and wpn.pellets) or actor.pellets or 1)
        if wpn and (WeaponComponents.hasComponent(wpn, "thruster") or wpn.sub == "rocket" or wpn.sub == "homing") then
            local isHm = WeaponComponents.hasComponent(wpn, "homing") or wpn.sub == "homing"
            if wpn.accelRocket or (not isHm and wpn.sub == "rocket") then
                local launchE = (shotDmg * (wpn.launchEnergyShare or Constants.ROCKET_LAUNCH_ENERGY_SHARE)) / pellets
                launchSpd = Physics.projectileSpeedFromEnergy(launchE, projMass)
                    + 0.5 * (wpn.rocketAccel or Constants.ROCKET_BASE_THRUST_ACCEL) * 0.65
            else
                local launchE = (shotDmg * (wpn.launchEnergyShare or Constants.HOMING_LAUNCH_ENERGY_SHARE)) / pellets
                launchSpd = Physics.projectileSpeedFromEnergy(launchE, projMass)
                    + 0.5 * (wpn.rocketAccel or Constants.HOMING_BASE_THRUST_ACCEL) * 0.35
            end
        else
            launchSpd = Physics.projectileSpeedFromEnergy(shotDmg / pellets, projMass)
        end
    end
    local blastNorm = (wpn and wpn.explosive) and clamp1((wpn.blastRadius or wpn.blast or Constants.BLAST_BASE_RADIUS) / 200.0) or 0.0
    local modeVal = isBeam and 1.0 or ((wpn and wpn.bouncesAllSolids) and 0.5 or ((wpn and wpn.sub == "mine") and -0.5 or 0.0))
    local fRatio = actor.flying and clamp01((actor.fuel or 0) / math.max(0.1, actor.maxFuel or Constants.FLY_FUEL_MAX)) or 0.5

    inp[0] = clamp1((actor.vx or 0) / vnX)
    inp[1] = clamp1((actor.vy or 0) / vnY)
    inp[2] = actor.onGround and 1.0 or -1.0
    inp[3] = actor.crouching and 1.0 or -1.0
    inp[4] = clamp1(((actor.hp or 0) / math.max(1, actor.maxHP or 100)) * 2.0 - 1.0)
    inp[5] = clamp1(((actor.energy or 0) / math.max(1, actor.maxEnergy or 100)) * 2.0 - 1.0)
    inp[6] = readyFire
    inp[7] = canAfford
    inp[8] = clamp1(windupFrac * 2.0 - 1.0)
    inp[9] = gravMode
    inp[10] = clamp1((launchSpd / 1200.0) - 0.5)
    inp[11] = blastNorm
    inp[12] = modeVal
    inp[13] = math.cos(actor.aimAngle or 0)
    inp[14] = math.sin(actor.aimAngle or 0)
    inp[15] = actor.flying and 1.0 or -1.0
    inp[16] = clamp1(fRatio * 2.0 - 1.0)
    inp[17] = clamp1(actor._prevMoveX or 0.0)

    local gravRel, gAx, gAy, windY = sampleEnvPhysics(world, actor)
    inp[18] = gravRel; inp[19] = gAx; inp[20] = gAy; inp[21] = windY

    local t = targetInfo and targetInfo.target
    if t and targetInfo.visible and (t.hp or 0) > 0 then
        local dx, dy = targetInfo.dx or 0, targetInfo.dy or 0
        local dist = math.max(1, targetInfo.dist or math.sqrt(dx * dx + dy * dy))
        local expThreat = (t.aiBehavior == "flying_bomber" or t.kind == "bomber_probe") and 1.0
            or ((t.weapon and t.weapon.explosive) and 0.6 or 0.0)
        inp[22] = 1.0
        inp[23] = targetInfo.hasLOS and 1.0 or -1.0
        inp[24] = clamp1(dx / dist)
        inp[25] = clamp1(dy / dist)
        inp[26] = clamp1(((t.vx or 0) - (actor.vx or 0)) / vnX)
        inp[27] = clamp1(((t.vy or 0) - (actor.vy or 0)) / vnY)
        inp[28] = clamp1((dist / Constants.NN_SIGHT_RADIUS) * 2.0 - 1.0)
        inp[29] = clamp1(((t.hp or 0) / math.max(1, t.maxHP or 100)) * 2.0 - 1.0)
        inp[30] = t.onGround and 1.0 or -1.0
        inp[31] = t.crouching and 1.0 or -1.0
        inp[32] = ((t.windupTimer or 0) > 0) and 1.0 or -1.0
        inp[33] = t.flying and 1.0 or -1.0
        inp[34] = expThreat
        inp[35] = log2Norm(Physics.getMass(t) / math.max(1, Physics.getMass(actor)), 2.0)
    else
        for k = 22, 35 do inp[k] = 0 end
        inp[22] = -1.0; inp[23] = -1.0; inp[28] = 1.0
    end

    local threat2 = targetInfo and targetInfo.threat2
    local ally = targetInfo and targetInfo.ally
    if threat2 then
        local t2dx = WorldGrid.shortestHorizontalDistance(threat2.x, actor.x or 0, world)
        local t2dy = threat2.y - (actor.y or 0)
        inp[36] = clamp1(t2dx / halfW)
        inp[37] = clamp1(t2dy / halfH)
        inp[38] = (((threat2.vx or 0) * (-t2dx) + (threat2.vy or 0) * (-t2dy)) > 0) and 1.0 or -1.0
        inp[39] = 1.0
    else
        inp[36] = 0; inp[37] = 0; inp[38] = 0; inp[39] = -1.0
    end
    if ally then
        inp[40] = clamp1(WorldGrid.shortestHorizontalDistance(ally.x, actor.x or 0, world) / halfW)
        inp[41] = clamp1((ally.y - (actor.y or 0)) / halfH)
        inp[42] = allyInLineOfFire(world, actor, ally, t)
        inp[43] = 1.0
    else
        inp[40] = 0; inp[41] = 0; inp[42] = 0; inp[43] = -1.0
    end

    local dHunt, dProtect, dPost, dSurvive = NNComponentSensors.getRoleDrives(actor, ally)
    inp[44] = dHunt; inp[45] = dProtect; inp[46] = dPost; inp[47] = dSurvive

    local p1 = gatherTopProjectiles(world, actor, ctx, 1)
    writeProjSlot(world, actor, p1, inp, 48) -- [48..51]
end

function NNComponentSensors.decodeCombatRanged(actor, out, cmd, intentBus)
    local ax, ay = out[0], out[1]
    if math.abs(ax) > Constants.NN_AIM_DEADZONE or math.abs(ay) > Constants.NN_AIM_DEADZONE then
        cmd.aimAngle = math.atan2(ay, ax)
        actor.facing = ax >= 0 and 1 or -1
    end
    cmd.fire = out[2] > Constants.NN_THRESH_FIRE
    cmd.utility = out[3] > Constants.NN_THRESH_UTILITY
    if intentBus then
        intentBus[1] = clamp1(out[4])
        intentBus[2] = clamp1(out[5])
        intentBus[3] = clamp1(out[6])
        intentBus[4] = clamp01((out[7] + 1.0) * 0.5)
    end
    return cmd
end

-- =============================================================================
-- 4. COMBAT: combat_melee (40 -> 7)
-- =============================================================================
function NNComponentSensors.encodeCombatMelee(world, actor, ctx, targetInfo, inp)
    local vnX, vnY = Constants.NN_VEL_NORM_X, Constants.NN_VEL_NORM_Y
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local canJump = (actor.tags and actor.tags.canJump ~= false) and ((actor.jumpVel or 0) > 0)

    inp[0] = clamp1((actor.vx or 0) / vnX)
    inp[1] = clamp1((actor.vy or 0) / vnY)
    inp[2] = actor.onGround and 1.0 or -1.0
    inp[3] = clamp1(((actor.hp or 0) / math.max(1, actor.maxHP or 100)) * 2.0 - 1.0)
    inp[4] = clamp1(((actor.energy or 0) / math.max(1, actor.maxEnergy or 100)) * 2.0 - 1.0)
    inp[5] = ((actor.pounceCd or 0) <= 0.05) and 1.0 or -1.0
    inp[6] = log2Norm(Physics.getMass(actor) / Constants.MASS_BASE, 2.0)
    inp[7] = log2Norm((actor.speed or Constants.WALK_SPEED_BASE) / Constants.WALK_SPEED_BASE, 1.0)
    inp[8] = canJump and log2Norm((actor.jumpVel or Constants.JUMP_SPEED_BASE) / Constants.JUMP_SPEED_BASE, 1.0) or -1.0
    inp[9] = clamp1(actor._prevMoveX or 0.0)

    local gravRel, _, _, _, fricLog = sampleEnvPhysics(world, actor)
    inp[10] = gravRel; inp[11] = fricLog

    local t = targetInfo and targetInfo.target
    if t and targetInfo.visible and (t.hp or 0) > 0 then
        local dx, dy = targetInfo.dx or 0, targetInfo.dy or 0
        local dist = math.max(1, targetInfo.dist or math.sqrt(dx * dx + dy * dy))
        inp[12] = 1.0
        inp[13] = targetInfo.hasLOS and 1.0 or -1.0
        inp[14] = clamp1(dx / dist)
        inp[15] = clamp1(dy / dist)
        inp[16] = clamp1(((t.vx or 0) - (actor.vx or 0)) / vnX)
        inp[17] = clamp1(((t.vy or 0) - (actor.vy or 0)) / vnY)
        inp[18] = clamp1((dist / Constants.NN_SIGHT_RADIUS) * 2.0 - 1.0)
        inp[19] = clamp1(((t.hp or 0) / math.max(1, t.maxHP or 100)) * 2.0 - 1.0)
        inp[20] = t.onGround and 1.0 or -1.0
        inp[21] = t.crouching and 1.0 or -1.0
        inp[22] = ((t.windupTimer or 0) > 0) and 1.0 or -1.0
        inp[23] = t.flying and 1.0 or -1.0
    else
        for k = 12, 23 do inp[k] = 0 end
        inp[12] = -1.0; inp[13] = -1.0; inp[18] = 1.0
    end

    local threat2 = targetInfo and targetInfo.threat2
    local ally = targetInfo and targetInfo.ally
    if threat2 then
        inp[24] = clamp1(WorldGrid.shortestHorizontalDistance(threat2.x, actor.x or 0, world) / halfW)
        inp[25] = clamp1((threat2.y - (actor.y or 0)) / halfH)
        inp[26] = 1.0
    else
        inp[24] = 0; inp[25] = 0; inp[26] = -1.0
    end
    if ally then
        inp[27] = clamp1(WorldGrid.shortestHorizontalDistance(ally.x, actor.x or 0, world) / halfW)
        inp[28] = clamp1((ally.y - (actor.y or 0)) / halfH)
        inp[29] = 1.0
    else
        inp[27] = 0; inp[28] = 0; inp[29] = -1.0
    end
    local dHunt, _, _, dSurvive = NNComponentSensors.getRoleDrives(actor, ally)
    inp[30] = dHunt; inp[31] = dSurvive

    local p1 = gatherTopProjectiles(world, actor, ctx, 1)
    writeProjSlot(world, actor, p1, inp, 32) -- [32..35]
    local fNear, _, _, _, fWall = computeLocalFeelers(world, actor)
    inp[36] = fNear; inp[37] = fWall
    inp[38] = (t and (t.aiBehavior == "flying_bomber" or t.kind == "bomber_probe")) and 1.0 or 0.0
    inp[39] = (t and log2Norm(Physics.getMass(t) / math.max(1, Physics.getMass(actor)), 2.0)) or 0.0
end

function NNComponentSensors.decodeCombatMelee(actor, out, cmd, intentBus)
    local ax, ay = out[0], out[1]
    if math.abs(ax) > Constants.NN_AIM_DEADZONE or math.abs(ay) > Constants.NN_AIM_DEADZONE then
        cmd.aimAngle = math.atan2(ay, ax)
        actor.facing = ax >= 0 and 1 or -1
    end
    cmd.fire = out[2] > 0.25 -- triggers Stalker coiled ballistic pounce
    if intentBus then
        intentBus[1] = clamp1(out[3])
        intentBus[2] = clamp1(out[4])
        intentBus[3] = clamp1(out[5])
        intentBus[4] = clamp01((out[6] + 1.0) * 0.5)
    end
    return cmd
end

-- =============================================================================
-- 5. COMBAT: combat_bomber (44 -> 7)
-- =============================================================================
function NNComponentSensors.encodeCombatBomber(world, actor, ctx, targetInfo, inp)
    local vnX, vnY = Constants.NN_VEL_NORM_X, Constants.NN_VEL_NORM_Y
    local halfW, halfH = Constants.NN_SIGHT_HALF_W, Constants.NN_SIGHT_HALF_H
    local blastR = Constants.BOMBER_PROBE_BLAST_RADIUS
    local fRatio = clamp01((actor.fuel or 0) / math.max(0.1, actor.maxFuel or Constants.FLY_FUEL_MAX))
    local armed = (actor.detonateTimer ~= nil)
    local armFrac = armed and clamp01(1.0 - (actor.detonateTimer / math.max(0.05, Constants.BOMBER_PROBE_FUSE))) or 0.0

    inp[0] = clamp1((actor.vx or 0) / vnX)
    inp[1] = clamp1((actor.vy or 0) / vnY)
    inp[2] = clamp1(((actor.hp or 0) / math.max(1, actor.maxHP or 100)) * 2.0 - 1.0)
    inp[3] = clamp1(fRatio * 2.0 - 1.0)
    inp[4] = armed and 1.0 or -1.0
    inp[5] = clamp1(armFrac * 2.0 - 1.0)
    inp[6] = clamp1(blastR / 200.0)
    inp[7] = log2Norm(Physics.getMass(actor) / Constants.MASS_BASE, 2.0)
    inp[8] = log2Norm((actor.speed or Constants.WALK_SPEED_BASE) / Constants.WALK_SPEED_BASE, 1.0)
    local gravRel, gAx, gAy = sampleEnvPhysics(world, actor)
    inp[9] = gravRel; inp[10] = gAx; inp[11] = gAy

    local t = targetInfo and targetInfo.target
    if t and targetInfo.visible and (t.hp or 0) > 0 then
        local dx, dy = targetInfo.dx or 0, targetInfo.dy or 0
        local dist = math.max(1, targetInfo.dist or math.sqrt(dx * dx + dy * dy))
        inp[12] = 1.0
        inp[13] = targetInfo.hasLOS and 1.0 or -1.0
        inp[14] = clamp1(dx / dist)
        inp[15] = clamp1(dy / dist)
        inp[16] = clamp1(((t.vx or 0) - (actor.vx or 0)) / vnX)
        inp[17] = clamp1(((t.vy or 0) - (actor.vy or 0)) / vnY)
        inp[18] = clamp1((dist / Constants.NN_SIGHT_RADIUS) * 2.0 - 1.0)
        inp[19] = clamp1(((t.hp or 0) / math.max(1, t.maxHP or 100)) * 2.0 - 1.0)
        inp[20] = t.flying and 1.0 or -1.0
        inp[21] = (dist <= blastR) and 1.0 or -1.0
    else
        for k = 12, 21 do inp[k] = 0 end
        inp[12] = -1.0; inp[13] = -1.0; inp[18] = 1.0; inp[21] = -1.0
    end

    local e2 = targetInfo and targetInfo.threat2
    local ally = targetInfo and targetInfo.ally
    local eInBlast = (targetInfo and targetInfo.enemiesInBlast) or 0
    local aInBlast = (targetInfo and targetInfo.alliesInBlast) or 0
    if e2 then
        local e2dx = WorldGrid.shortestHorizontalDistance(e2.x, actor.x or 0, world)
        local e2dy = e2.y - (actor.y or 0)
        local e2d = math.sqrt(e2dx * e2dx + e2dy * e2dy)
        inp[22] = clamp1(e2dx / halfW)
        inp[23] = clamp1(e2dy / halfH)
        inp[24] = clamp1((e2d / Constants.NN_SIGHT_RADIUS) * 2.0 - 1.0)
        inp[25] = (e2d <= blastR) and 1.0 or -1.0
    else
        inp[22] = 0; inp[23] = 0; inp[24] = 1.0; inp[25] = -1.0
    end
    inp[26] = clamp1((eInBlast / 3.0) * 2.0 - 1.0)

    if ally then
        local adx = WorldGrid.shortestHorizontalDistance(ally.x, actor.x or 0, world)
        local ady = ally.y - (actor.y or 0)
        local ad = math.sqrt(adx * adx + ady * ady)
        inp[27] = clamp1(adx / halfW)
        inp[28] = clamp1(ady / halfH)
        inp[29] = clamp1((ad / Constants.NN_SIGHT_RADIUS) * 2.0 - 1.0)
        inp[30] = (ad <= blastR) and 1.0 or -1.0
        inp[32] = 1.0
    else
        inp[27] = 0; inp[28] = 0; inp[29] = 1.0; inp[30] = -1.0; inp[32] = -1.0
    end
    inp[31] = clamp1((aInBlast / 2.0) * 2.0 - 1.0)
    local dHunt, dProtect, _, dSurvive = NNComponentSensors.getRoleDrives(actor, ally)
    inp[33] = dHunt; inp[34] = dProtect; inp[35] = dSurvive

    local p1, p2 = gatherTopProjectiles(world, actor, ctx, 2)
    writeProjSlot(world, actor, p1, inp, 36) -- [36..39]
    writeProjSlot(world, actor, p2, inp, 40) -- [40..43]
end

function NNComponentSensors.decodeCombatBomber(actor, out, cmd, intentBus)
    local dx, dy = out[0], out[1]
    if math.abs(dx) > Constants.NN_AIM_DEADZONE or math.abs(dy) > Constants.NN_AIM_DEADZONE then
        cmd.aimAngle = math.atan2(dy, dx)
        actor.facing = dx >= 0 and 1 or -1
    end
    cmd.fire = out[2] > 0.25 -- explicit neural proximity-fuse arm signal
    if intentBus then
        intentBus[1] = clamp1(out[3])
        intentBus[2] = clamp1(out[4])
        intentBus[3] = clamp1(out[5])
        intentBus[4] = clamp01((out[6] + 1.0) * 0.5)
    end
    return cmd
end

-- Dispatch tables by component brain ID
NNComponentSensors.ENCODERS = {
    loco_walk = NNComponentSensors.encodeLocoWalk,
    loco_fly = NNComponentSensors.encodeLocoFly,
    combat_ranged = NNComponentSensors.encodeCombatRanged,
    combat_melee = NNComponentSensors.encodeCombatMelee,
    combat_bomber = NNComponentSensors.encodeCombatBomber,
}
NNComponentSensors.DECODERS = {
    loco_walk = NNComponentSensors.decodeLocoWalk,
    loco_fly = NNComponentSensors.decodeLocoFly,
    combat_ranged = NNComponentSensors.decodeCombatRanged,
    combat_melee = NNComponentSensors.decodeCombatMelee,
    combat_bomber = NNComponentSensors.decodeCombatBomber,
}

-- =============================================================================
-- COMPOSITE 2-BRAIN PER-TICK EXECUTION (Combat -> 4-Float Intent Bus -> Loco)
-- =============================================================================
function NNComponentSensors.stepCompositeCommand(world, actor, ctx, targetInfo, composite, dt)
    composite.decisionTimer = (composite.decisionTimer or 0) - dt
    if composite.decisionTimer <= 0 or not actor._lastCompCmd then
        composite.decisionTimer = Constants.NN_DECISION_INTERVAL
        local cmd = actor._lastCompCmd or AIController.newCommand()
        cmd.fire = false
        cmd.utility = false
        local bus = composite.intentBus
        if not bus then
            bus = {}
            for i = 1, Constants.NN_INTENT_BUS_SIZE do bus[i] = 0.0 end
            composite.intentBus = bus
        end

        -- Ensure threat2 / ally / blast counts are populated once per decision tick
        local info = targetInfo or {}
        if not info._scanned then
            local t2, ally, eIn, aIn = NNComponentSensors.scanEntities(world, actor, ctx, info.target)
            info.threat2 = info.threat2 or t2
            info.ally = info.ally or ally
            info.enemiesInBlast = info.enemiesInBlast or eIn
            info.alliesInBlast = info.alliesInBlast or aIn
            info._scanned = true
        end

        -- 1. Combat Brain runs FIRST -> outputs combat actions + 4-float Intent Bus
        if composite.combatBrain and composite.combatId then
            local cEnc = NNComponentSensors.ENCODERS[composite.combatId]
            local cDec = NNComponentSensors.DECODERS[composite.combatId]
            if cEnc and cDec then
                cEnc(world, actor, ctx, info, composite.combatBrain.inp)
                local cOut = NNEngine.forward(composite.combatBrain)
                cDec(actor, cOut, cmd, bus)
            end
        elseif info.syntheticIntent then
            bus[1] = clamp1(info.syntheticIntent[1] or 0)
            bus[2] = clamp1(info.syntheticIntent[2] or 0)
            bus[3] = clamp1(info.syntheticIntent[3] or 0)
            bus[4] = clamp01(info.syntheticIntent[4] or 0)
        else
            bus[1] = 0; bus[2] = 0; bus[3] = 0; bus[4] = 0
        end

        -- 2. Build Goal / Focus slot (zero-sensor-shift between Phase 1 waypoint & Phase 3 enemy/post)
        local goal = info.goalOverride
        if not goal then
            if info.visible then
                goal = {
                    visible = true,
                    hasLOS = info.hasLOS,
                    dx = info.dx,
                    dy = info.dy,
                    dist = info.dist,
                    relVx = info.target and ((info.target.vx or 0) - (actor.vx or 0)) or 0,
                    ally = info.ally,
                }
            elseif info.ally and (info.ally.hp or 0) > 0 and ((actor.def and actor.def.brains and actor.def.brains.rewardProfile) == "guard") then
                local adx = WorldGrid.shortestHorizontalDistance(info.ally.x, actor.x or 0, world)
                local ady = info.ally.y - (actor.y or 0)
                goal = {
                    visible = true, hasLOS = false, dx = adx, dy = ady,
                    dist = math.sqrt(adx * adx + ady * ady), relVx = (info.ally.vx or 0) - (actor.vx or 0),
                    ally = info.ally,
                }
            else
                goal = { visible = false, hasLOS = false, dx = 0, dy = 0, dist = Constants.NN_SIGHT_RADIUS, relVx = 0, ally = info.ally }
            end
        end

        -- 3. Locomotion Brain runs SECOND -> reads Intent Bus + Goal -> outputs physical movement
        if composite.locoBrain and composite.locoId then
            local lEnc = NNComponentSensors.ENCODERS[composite.locoId]
            local lDec = NNComponentSensors.DECODERS[composite.locoId]
            if lEnc and lDec then
                lEnc(world, actor, ctx, goal, bus, composite.locoBrain.inp)
                local lOut = NNEngine.forward(composite.locoBrain)
                lDec(actor, lOut, cmd)
            end
        end

        -- Fallback aim along movement if creature has no combat brain
        if not composite.combatBrain and cmd.moveDir ~= 0 then
            cmd.aimAngle = cmd.moveDir > 0 and 0 or math.pi
            actor.facing = cmd.moveDir
        end
        actor._lastCompCmd = cmd
    end
    return actor._lastCompCmd
end

return NNComponentSensors
