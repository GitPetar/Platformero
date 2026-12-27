-- =============================================================================
-- SIMPLE GUIDE TO THIS FILE (src/ai/nn_sensors.lua):
--   Think of this file as the creature's EYES (encode) and HANDS (decodeToCommand).
--   - EYES: Turns everything visible on a 1920x1080 screen (own HP/speed/weapon,
--     visible enemy, 16 walls/spikes rays, 3 nearest bullets) into 72 numbers in [-1, 1].
--     Anything off-screen is strictly hidden (0) so the bot never cheats.
--   - HANDS: Turns the brain's 9 output numbers into the exact same controller
--     buttons a human player presses (move, jump, crouch, drop, aim, shoot, grapple).
-- =============================================================================
-- NEURAL AI SENSOR ENCODER & ACTION DECODER (src/ai/nn_sensors.lua — v0.26.8)
-- Player-parity vision: encodes 72 normalized [-1, 1] inputs representing
-- ONLY what a human player can see on a 1920x1080 screen (center to corner =
-- +/-960 x +/-540 px, diagonal radius ~1102 px) plus their own HUD state.
-- Zero off-screen cheating, zero scripted memory cheats, zero terrain cheats.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")

local NNSensors = {}

local function clamp1(v)
    if v > 1 then return 1 elseif v < -1 then return -1 else return v end
end

-- 16 evenly spaced vision rays (every 22.5 degrees) covering the full 360-degree viewport.
local RAY_DIRS = {}
for i = 0, 15 do
    local ang = (i / 16) * (math.pi * 2)
    RAY_DIRS[i + 1] = { math.cos(ang), math.sin(ang) }
end

-- Precomputed O(1) tile-classification lookup table for hot 16-ray sensor casts:
--   -1.0 = Hazard (spikes/acid/lava)
--    0.0 = Normal solid wall
--   +0.5 = Climbable / one-way / grapple surface (catwalk, tree trunk, grapple bg)
--   +1.0 = Special physics tile (bounce, ice, tar, gravity field, updraft, mag rail, brittle)
local TILE_CLASS = {}
for tid, isSolid in pairs(Tiles.IS_SOLID) do
    if isSolid then TILE_CLASS[tid] = 0.0 end
end
TILE_CLASS[Tiles.ID.HAZARD] = -1.0
TILE_CLASS[Tiles.ID.CATWALK] = 0.5
TILE_CLASS[Tiles.ID.TREE_TRUNK] = 0.5
TILE_CLASS[Tiles.ID.GRAPPLE_BG] = 0.5
TILE_CLASS[Tiles.ID.BOUNCY_WALL] = 1.0
TILE_CLASS[Tiles.ID.ICE] = 1.0
TILE_CLASS[Tiles.ID.TAR] = 1.0
TILE_CLASS[Tiles.ID.GRAV_PULL_WALL] = 1.0
TILE_CLASS[Tiles.ID.GRAV_PUSH_WALL] = 1.0
TILE_CLASS[Tiles.ID.GRAV_PULL_BG] = 1.0
TILE_CLASS[Tiles.ID.GRAV_PUSH_BG] = 1.0
TILE_CLASS[Tiles.ID.UPDRAFT] = 1.0
TILE_CLASS[Tiles.ID.MAG_RAIL] = 1.0
TILE_CLASS[Tiles.ID.BRITTLE_ROCK] = 1.0

-- Casts a fast stepped tile ray up to NN_SIGHT_RADIUS (~1102 px, 1920x1080 corner).
-- Returns (normDist in [0, 1], tileCategory in [-1, 1]).
local function castSensorRay(world, sx, sy, dx, dy)
    local maxDist = Constants.NN_RAY_MAX_DIST
    local invMax = 1.0 / maxDist
    local halfW = Constants.NN_SIGHT_HALF_W
    local halfH = Constants.NN_SIGHT_HALF_H
    local tilePx = Constants.TILE_SIZE
    local invTile = 1.0 / tilePx
    local abs, floor = math.abs, math.floor
    local wrapX = WorldGrid.wrapPixelX
    local getTile = WorldGrid.getTile
    for dist = tilePx, maxDist, tilePx do
        local ox = dx * dist
        local oy = dy * dist
        if abs(ox) > halfW or abs(oy) > halfH then
            return dist * invMax, 0.0
        end
        local tid = getTile(world, floor(wrapX(sx + ox) * invTile), floor((sy + oy) * invTile))
        if tid ~= 0 then
            local cls = TILE_CLASS[tid]
            if cls ~= nil then
                return dist * invMax, cls
            end
        end
    end
    return 1.0, 0.0
end

-- Fills `nnBrain.inp[0..71]` with normalized fair-vision sensor features for `actor`.
function NNSensors.encode(world, actor, ctx, target, hasLOS, dx, dy, dist, nnBrain)
    local inp = nnBrain.inp
    local ax = actor.x or 0
    local ay = (actor.y or 0) - (actor.h or 48) * 0.5
    local halfW = Constants.NN_SIGHT_HALF_W
    local halfH = Constants.NN_SIGHT_HALF_H
    local sightR = Constants.NN_SIGHT_RADIUS
    local velNorm = Constants.NN_PROJ_VEL_NORM

    -- [0..15] Self kinematics, vitals, weapon readiness & gear (matches player HUD)
    local wpn = actor.weapon
    local isBallistic = (not wpn) or (wpn.sub ~= "laser" and wpn.projectileType ~= "energy")
    local shotCost = (wpn and wpn.energy) or actor.attackEnergyCost or Constants.WEAPON_CHARGE_PER_SEC
    local readyToFire = ((actor.attackCd or 0) <= 0 and (actor.shootCd or 0) <= 0 and (actor.windupTimer or 0) <= 0)
    local canAffordShot = (actor.energy or 0) >= shotCost
    local aimAngle = actor.aimAngle or ((actor.facing or 1) >= 0 and 0 or math.pi)
    local massRatio = ((actor.mass or Constants.MASS_BASE) / Constants.MASS_BASE) - 1.0

    inp[0]  = clamp1((actor.vx or 0) / Constants.NN_VEL_NORM_X)
    inp[1]  = clamp1((actor.vy or 0) / Constants.NN_VEL_NORM_Y)
    inp[2]  = actor.onGround and 1.0 or -1.0
    inp[3]  = actor.crouching and 1.0 or -1.0
    inp[4]  = clamp1(((actor.hp or 0) / math.max(1, actor.maxHP or 1)) * 2.0 - 1.0)
    inp[5]  = clamp1(((actor.energy or 0) / math.max(1, actor.maxEnergy or 1)) * 2.0 - 1.0)
    inp[6]  = isBallistic and 1.0 or -1.0
    inp[7]  = readyToFire and 1.0 or -1.0
    inp[8]  = canAffordShot and 1.0 or -1.0
    inp[9]  = ((actor.windupTimer or 0) > 0) and 1.0 or -1.0
    inp[10] = (actor.pack and actor.pack.sub == "glider") and 1.0 or -1.0
    inp[11] = (actor.grapple ~= nil) and 1.0 or -1.0
    inp[12] = (actor.tether ~= nil) and 1.0 or -1.0
    inp[13] = clamp1(massRatio * 0.5)
    inp[14] = math.cos(aimAngle)
    inp[15] = math.sin(aimAngle)

    -- [16..27] Visible target (STRICTLY invisible/zeroed if outside +/-960 x +/-540 viewport)
    local targetOnScreen = target ~= nil and (target.hp or 0) > 0
        and math.abs(dx or 0) <= halfW and math.abs(dy or 0) <= halfH
    if targetOnScreen then
        inp[16] = 1.0
        inp[17] = hasLOS and 1.0 or -1.0
        local safeDist = math.max(1.0, dist or math.sqrt((dx or 0) * (dx or 0) + (dy or 0) * (dy or 0)))
        inp[18] = clamp1((dx or 0) / safeDist)
        inp[19] = clamp1((dy or 0) / safeDist)
        inp[20] = clamp1((target.vx or 0) / Constants.NN_VEL_NORM_X)
        inp[21] = clamp1((target.vy or 0) / Constants.NN_VEL_NORM_Y)
        inp[22] = clamp1(((dist or 0) / sightR) * 2.0 - 1.0)
        inp[23] = clamp1(((target.hp or 0) / math.max(1, target.maxHP or 1)) * 2.0 - 1.0)
        inp[24] = target.onGround and 1.0 or -1.0
        inp[25] = target.crouching and 1.0 or -1.0
        inp[26] = ((target.windupTimer or 0) > 0) and 1.0 or -1.0
        inp[27] = ((target.facing or 1) >= 0) and 1.0 or -1.0
    else
        inp[16] = -1.0
        inp[17] = -1.0
        for i = 18, 27 do inp[i] = 0.0 end
    end

    -- [28..59] 16-direction visual terrain/hazard/physics raycasts out to viewport edge
    for r = 1, 16 do
        local dir = RAY_DIRS[r]
        local dNorm, flag = castSensorRay(world, ax, ay, dir[1], dir[2])
        local base = 26 + r * 2
        inp[base]     = dNorm * 2.0 - 1.0
        inp[base + 1] = flag
    end

    -- [60..71] Nearest 3 visible hostile projectiles inside the +/-960 x +/-540 viewport
    local p1Dist, p2Dist, p3Dist = math.huge, math.huge, math.huge
    local p1, p2, p3 = nil, nil, nil
    if ctx and ctx.projectiles then
        local projs = ctx.projectiles
        for i = 1, #projs do
            local proj = projs[i]
            if Factions.canDamage(proj, actor) then
                local pdx = WorldGrid.shortestHorizontalDistance(proj.x or 0, ax)
                local pdy = (proj.y or 0) - ay
                if math.abs(pdx) <= halfW and math.abs(pdy) <= halfH then
                    local d2 = pdx * pdx + pdy * pdy
                    if d2 < p1Dist then
                        p3Dist, p3 = p2Dist, p2
                        p2Dist, p2 = p1Dist, p1
                        p1Dist, p1 = d2, proj
                    elseif d2 < p2Dist then
                        p3Dist, p3 = p2Dist, p2
                        p2Dist, p2 = d2, proj
                    elseif d2 < p3Dist then
                        p3Dist, p3 = d2, proj
                    end
                end
            end
        end
    end
    local function writeProj(slot, proj)
        local base = 60 + (slot - 1) * 4
        if proj then
            inp[base]     = clamp1(WorldGrid.shortestHorizontalDistance(proj.x or 0, ax) / halfW)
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
end

-- Decodes `nnBrain.out[0..8]` into `cmd` (AIController command struct).
function NNSensors.decodeToCommand(actor, out, cmd)
    local moveRaw = out[0]
    if math.abs(moveRaw) < Constants.NN_MOVE_DEADZONE then
        cmd.moveDir = 0
    else
        cmd.moveDir = moveRaw > 0 and 1 or -1
        cmd.speedScale = math.min(1.0, math.abs(moveRaw))
    end
    cmd.jump = out[1] > Constants.NN_THRESH_JUMP
    cmd.crouch = out[2] > Constants.NN_THRESH_CROUCH
    cmd.dropThrough = out[3] > Constants.NN_THRESH_DROP

    local aimX, aimY = out[4], out[5]
    if math.abs(aimX) > Constants.NN_AIM_DEADZONE or math.abs(aimY) > Constants.NN_AIM_DEADZONE then
        cmd.aimAngle = math.atan2(aimY, aimX)
        actor.facing = aimX >= 0 and 1 or -1
    elseif cmd.moveDir ~= 0 then
        actor.facing = cmd.moveDir
        cmd.aimAngle = cmd.moveDir > 0 and 0 or math.pi
    end

    cmd.fire = out[6] > Constants.NN_THRESH_FIRE
    if out[7] > Constants.NN_THRESH_GRAPPLE then
        cmd.wantClimb = true
        local climbBias = out[8]
        cmd.climbTargetX = (actor.x or 0) + climbBias * Constants.NN_GRAPPLE_AIM_X
        cmd.climbTargetY = (actor.y or 0) - Constants.NN_GRAPPLE_AIM_Y
    end
    return cmd
end

return NNSensors
