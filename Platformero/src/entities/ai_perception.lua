-- =============================================================================
-- UNIFIED AI PERCEPTION, BALLISTIC AIM & TERRAIN FEELERS (v0.24.0 — Chunk 1)
-- Stateless geometric & physics queries shared by ALL creatures (Enemies,
-- Landing-Pad Guards, Bosses, and future Factions/Turrets):
--   - Tile-grid Line-of-Sight (LOS) raycast
--   - Unified Faction-aware hostile target acquisition (player + guards + enemies)
--   - 2-iteration Newtonian velocity-lead & ballistic gravity-arc aim solver
--   - Physics-derived ground feelers (clearable wall height, cliffs, hazards, catwalks)
--   - Flying obstacle-avoidance feelers
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")

local AIPerception = {}

-- Fast stepped tile-grid Line-of-Sight raycast between two world points.
-- Returns true if no solid tile blocks the segment (wraps horizontally across planet seam).
function AIPerception.hasLineOfSight(world, x1, y1, x2, y2)
    if not world then
        return true
    end
    local dx = WorldGrid.shortestHorizontalDistance(x2, x1, world)
    local dy = y2 - y1
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist <= Constants.AI_LOS_STEP_PX then
        return true
    end

    local steps = math.max(1, math.floor(dist / Constants.AI_LOS_STEP_PX))
    local stepX = dx / steps
    local stepY = dy / steps
    local tilePx = Constants.TILE_SIZE

    -- Skip endpoints (step 0 and final step) so shooter/target bounding edges don't self-occlude
    for i = 1, steps - 1 do
        local px = WorldGrid.wrapPixelX(x1 + stepX * i, world)
        local py = y1 + stepY * i
        local tx = math.floor(px / tilePx)
        local ty = math.floor(py / tilePx)
        if WorldGrid.isSolid(world, tx, ty) then
            return false
        end
    end
    return true
end

local function centerY(entity)
    return (entity.y or 0) - (entity.h or 32) * 0.5
end

-- Scans ALL living hostile creatures (player, ctx.guards, ctx.enemies) using Factions.isHostile.
-- Returns (bestTarget, hasLOS, dx, dy, dist).
function AIPerception.acquireTarget(actor, ctx, player, maxRange)
    if not actor then
        return nil, false, 0, 0, math.huge
    end
    local range = maxRange or Constants.AI_CREATURE_DETECT_RANGE
    local rangeSq = range * range
    local world = ctx and ctx.world or nil
    local ax = actor.x or 0
    local ay = centerY(actor)
    local brain = actor.brain
    local recentAttacker = (brain and (brain.attackerTimer or 0) > 0) and brain.lastAttacker or nil

    local bestTarget = nil
    local bestLOS = false
    local bestDx, bestDy, bestDist = 0, 0, math.huge
    local bestScore = -math.huge

    local function consider(candidate)
        if not candidate or candidate == actor or (candidate.hp or 0) <= 0 then
            return
        end
        if not Factions.isHostile(actor, candidate) then
            return
        end
        local dx = WorldGrid.shortestHorizontalDistance(candidate.x or 0, ax, world)
        local dy = centerY(candidate) - ay
        local dSq = dx * dx + dy * dy
        local isRecentAttacker = (candidate == recentAttacker)
        if not isRecentAttacker then
            if dSq > rangeSq or math.abs(dx) > Constants.NN_SIGHT_HALF_W or math.abs(dy) > Constants.NN_SIGHT_HALF_H then
                return
            end
        end
        local dist = math.sqrt(dSq)
        local los = AIPerception.hasLineOfSight(world, ax, ay, candidate.x or 0, centerY(candidate))
        -- Score prioritizes clear LOS, recent attackers, and closer hostiles
        local score = (range - dist) + (los and 260 or 0) + (isRecentAttacker and 180 or 0)
        if score > bestScore then
            bestScore = score
            bestTarget = candidate
            bestLOS = los
            bestDx = dx
            bestDy = dy
            bestDist = dist
        end
    end

    if ctx and ctx.players then
        for i = 1, #ctx.players do
            local entry = ctx.players[i]
            local cand = entry and (entry.player or entry) or nil
            if cand and cand ~= player then
                consider(cand)
            end
        end
    end
    if player then
        consider(player)
    end
    if ctx and ctx.guards then
        for _, g in ipairs(ctx.guards) do
            consider(g)
        end
    end
    if ctx and ctx.enemies then
        for _, e in ipairs(ctx.enemies) do
            consider(e)
        end
    end

    return bestTarget, bestLOS, bestDx, bestDy, bestDist
end

-- 2-iteration Newtonian intercept solver:
--   - Leads moving targets by (target.vx, target.vy) * flightTime
--   - Compensates ballistic drop (-0.5 * gravity * flightTime^2) for gravity-affected rounds
--   - Pure velocity lead for zero-g lasers (gravity == 0)
function AIPerception.solveAimAngle(muzzleX, muzzleY, target, launchSpeed, gravity, world)
    local tx = target.x or 0
    local ty = centerY(target)
    local dx = WorldGrid.shortestHorizontalDistance(tx, muzzleX, world)
    local dy = ty - muzzleY
    local speed = math.max(100, launchSpeed or 800)
    local tvx = target.vx or 0
    local tvy = target.vy or 0
    local grav = gravity or 0

    local t = math.min(Constants.AI_BALLISTIC_MAX_LEAD_TIME, math.sqrt(dx * dx + dy * dy) / speed)
    for _ = 1, 2 do
        local predDx = dx + tvx * t
        local predDy = dy + tvy * t - 0.5 * grav * t * t
        local predDist = math.sqrt(predDx * predDx + predDy * predDy)
        t = math.min(Constants.AI_BALLISTIC_MAX_LEAD_TIME, predDist / speed)
    end

    local aimDx = dx + tvx * t
    local aimDy = dy + tvy * t - 0.5 * grav * t * t
    return math.atan2(aimDy, aimDx)
end

-- Physics-derived terrain feelers for ground creatures moving in `moveDir` (-1 or 1).
-- Computes real max jump clearance from `body.jumpVel` and `Constants.GRAVITY`.
function AIPerception.senseGroundTerrain(world, body, moveDir)
    local result = {
        wallAhead = false,
        wallClearable = false,
        crouchUnder = false,
        hazardAhead = false,
        cliffAhead = false,
        gapJumpable = false,
        onCatwalk = false,
    }
    if not world or not body then
        return result
    end

    local tilePx = Constants.TILE_SIZE
    local belowFootTy = math.floor(((body.y or 0) + 2) / tilePx)
    local centerTx = math.floor((body.x or 0) / tilePx)

    -- Always check if standing on a one-way CATWALK even when stationary (moveDir == 0)
    if WorldGrid.getTile(world, centerTx, belowFootTy) == Tiles.ID.CATWALK then
        result.onCatwalk = true
    end
    if not moveDir or moveDir == 0 then
        return result
    end

    local halfW = (body.w or 24) * 0.5
    -- Look ahead early enough (0.85 tiles) so creatures jump BEFORE toes slam into steps
    local probeX = WorldGrid.wrapPixelX((body.x or 0) + moveDir * (halfW + tilePx * 0.85), world)
    local probeTx = math.floor(probeX / tilePx)
    local footTy = math.floor(((body.y or 0) - 2) / tilePx)

    -- 1. Wall obstacle or low overhang ahead at body height
    local footBlocked = WorldGrid.isSolid(world, probeTx, footTy)
    local headBlocked = WorldGrid.isSolid(world, probeTx, footTy - 1)
    if footBlocked or headBlocked then
        result.wallAhead = true
        if headBlocked and not footBlocked and body.tags and body.tags.canCrouch then
            result.crouchUnder = true
        end
        local jv = body.jumpVel or Constants.JUMP_SPEED_BASE
        local effGrav = math.max(100, (world and world.gravity) or Constants.GRAVITY)
        local maxJumpPx = (jv * jv) / (2 * effGrav)
        local maxClearTiles = math.max(1, math.floor(maxJumpPx / tilePx))
        for lift = 1, maxClearTiles do
            local topTy = footTy - lift
            if not WorldGrid.isSolid(world, probeTx, topTy) and not WorldGrid.isSolid(world, probeTx, topTy - 1) then
                result.wallClearable = true
                break
            end
        end
    end

    -- 2. Hazard, cliff, or jumpable gap ahead
    local foundFloor = false
    for drop = 0, Constants.AI_CLIFF_SAFE_DROP_TILES do
        local ty = belowFootTy + drop
        local tid = WorldGrid.getTile(world, probeTx, ty)
        if tid == Tiles.ID.HAZARD then
            result.hazardAhead = true
            break
        elseif Tiles.IS_SOLID[tid] or tid == Tiles.ID.CATWALK then
            foundFloor = true
            break
        end
    end
    if not foundFloor and not result.wallAhead then
        result.cliffAhead = true
        -- Check if a safe non-hazard landing exists 2..4 tiles across the gap
        local jv = body.jumpVel or Constants.JUMP_SPEED_BASE
        local effGrav = math.max(100, (world and world.gravity) or Constants.GRAVITY)
        local tAir = (2 * jv) / effGrav
        local maxGapTiles = math.max(2, math.min(5, math.floor(((body.speed or Constants.WALK_SPEED_BASE) * tAir * 0.72) / tilePx)))
        for span = 2, maxGapTiles do
            local landTx = probeTx + moveDir * (span - 1)
            for drop = -2, Constants.AI_CLIFF_SAFE_DROP_TILES do
                local ty = belowFootTy + drop
                local tid = WorldGrid.getTile(world, landTx, ty)
                if tid == Tiles.ID.HAZARD then
                    break
                elseif (Tiles.IS_SOLID[tid] or tid == Tiles.ID.CATWALK)
                    and not WorldGrid.isSolid(world, landTx, ty - 1)
                    and not WorldGrid.isSolid(world, landTx, ty - 2) then
                    result.gapJumpable = true
                    break
                end
            end
            if result.gapJumpable then
                break
            end
        end
    end

    return result
end

-- Obstacle-avoidance & vertical wall-clearance feelers for flying creatures (Probes).
-- Returns `(steerX, steerY, blockedAhead, climbDirY)`:
--   - When a solid wall/block is directly ahead in `desiredDirX`, scans vertically up/down
--     to find the shortest open gap so Probes fly OVER or UNDER obstacles instead of stalling.
function AIPerception.senseFlyingAvoidance(world, body, desiredDirX)
    if not world or not body then
        return 0, 0, false, 0
    end
    local d = Constants.AI_FLY_FEELER_DIST_PX
    local cx = body.x or 0
    local cy = centerY(body)
    local tilePx = Constants.TILE_SIZE
    local sx, sy = 0, 0

    local dirs = {
        { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    }
    for _, dir in ipairs(dirs) do
        local px = WorldGrid.wrapPixelX(cx + dir[1] * d, world)
        local py = cy + dir[2] * d
        if WorldGrid.isSolid(world, math.floor(px / tilePx), math.floor(py / tilePx)) then
            sx = sx - dir[1]
            sy = sy - dir[2]
        end
    end

    local blockedAhead = false
    local climbDirY = 0
    if desiredDirX and desiredDirX ~= 0 then
        local dir = desiredDirX > 0 and 1 or -1
        local aheadTx = math.floor(WorldGrid.wrapPixelX(cx + dir * (d + 8), world) / tilePx)
        local curTy = math.floor(cy / tilePx)
        if WorldGrid.isSolid(world, aheadTx, curTy) then
            blockedAhead = true
            local maxScan = Constants.AI_FLY_WALL_SCAN_TILES
            local upClear, downClear = nil, nil
            for step = 1, maxScan do
                if not upClear and not WorldGrid.isSolid(world, aheadTx, curTy - step) and not WorldGrid.isSolid(world, math.floor(cx / tilePx), curTy - step) then
                    upClear = step
                end
                if not downClear and not WorldGrid.isSolid(world, aheadTx, curTy + step) and not WorldGrid.isSolid(world, math.floor(cx / tilePx), curTy + step) then
                    downClear = step
                end
                if upClear or downClear then
                    break
                end
            end
            if upClear and (not downClear or upClear <= downClear) then
                climbDirY = -1
            elseif downClear then
                climbDirY = 1
            else
                climbDirY = -1
            end
        end
    end

    return sx, sy, blockedAhead, climbDirY
end

-- Finds an open altitude (above or below current Y) that restores Line-of-Sight to `target`.
function AIPerception.findFlyingLOSAltitude(world, body, target)
    if not world or not body or not target then
        return nil
    end
    local tilePx = Constants.TILE_SIZE
    local bx = body.x or 0
    local by = centerY(body)
    local tx = target.x or 0
    local ty = centerY(target)
    local btx = math.floor(WorldGrid.wrapPixelX(bx, world) / tilePx)
    local bty = math.floor(by / tilePx)

    for step = 2, 7, 2 do
        -- Prefer climbing above obstacles first, then dipping below
        local upY = by - step * tilePx
        if not WorldGrid.isSolid(world, btx, bty - step) and AIPerception.hasLineOfSight(world, bx, upY, tx, ty) then
            return upY
        end
        local downY = by + step * tilePx
        if not WorldGrid.isSolid(world, btx, bty + step) and AIPerception.hasLineOfSight(world, bx, downY, tx, ty) then
            return downY
        end
    end
    return nil
end

return AIPerception
