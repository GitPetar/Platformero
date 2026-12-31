-- =============================================================================
-- PHYSICAL BLAST WAVE ENGINE (src/entities/explosions.lua — v0.30.0)
-- Strict 1:1 Energy-Budget Conservation for all explosive weapons, mines, and
-- bomber probes:
--   - Radius concentration scaling: intensity = min(1.35, 1 / sqrt(radiusScale))
--   - Radial distance falloff: max(0, 1 - (dist / radius)^1.5)
--   - Solid-wall LOS occlusion (AIPerception.hasLineOfSight)
--   - Self-damage ON (point-blank risk + underfoot rocket-jumping), allies
--     protected (Party/Guild/Friends zero friendly fire)
--   - Direct damage share (BLAST_DAMAGE_SHARE) + outward Newtonian impulse KE
--     (1 - BLAST_DAMAGE_SHARE) with zero double inelastic division
--   - Shatters BRITTLE_ROCK, pushes floating platforms & loot, and triggers
--     shootable warhead/mine chain reactions cleanly via forceDetonate.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local AIPerception = require("src.entities.ai_perception")

local Explosions = {}

function Explosions.detonate(ctx, gameState, player, opts, assets)
    if not ctx or not opts then return 0 end
    -- Lazy requires avoid circular dependencies with PlayerCombat / CreatureAI / GuardAI
    local PlayerCombat = require("src.player.player_combat")
    local CreatureAI = require("src.entities.creature_ai")
    local GuardAI = require("src.entities.guard_ai")

    local world = ctx.world
    local bx = opts.x or 0
    local by = opts.y or 0
    local radius = math.max(16, opts.radius or Constants.BLAST_BASE_RADIUS)
    local radiusScale = math.max(0.3, opts.blastRadiusScale or 1.0)
    local intensity = math.min(1.35, 1.0 / math.sqrt(radiusScale))
    local totalEnergy = math.max(0, opts.totalDamageEnergy or 0)
    local pen = opts.pen or Constants.PENETRATION_BASE
    local owner = opts.owner
    local faction = opts.faction or (owner and Factions.get(owner)) or nil
    local color = opts.color or { 1.0, 0.58, 0.22 }
    local dmgShare = Constants.BLAST_DAMAGE_SHARE
    local impShare = 1.0 - dmgShare
    local sourceProj = opts.sourceProj
    local hitCount = 0

    local filterObj = { owner = owner, faction = faction }

    local function applyBlastToTarget(target, targetState, kind)
        if not target or (target.hp or 0) <= 0 then return end
        if opts.sourceEntity and target == opts.sourceEntity then return end
        local isSelf = (owner ~= nil and target == owner)
        if not opts.damageAll and not isSelf and not Factions.canDamage(filterObj, target) then
            return
        end
        local tx = target.x or 0
        local ty = (target.y or 0) - (target.h or 32) * 0.5
        local dx = WorldGrid.shortestHorizontalDistance(tx, bx, world)
        local dy = ty - by
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist > radius then return end
        if dist > 8 and not AIPerception.hasLineOfSight(world, bx, by, tx, ty) then
            return
        end

        local falloff = math.max(0, 1.0 - math.pow(dist / radius, 1.5))
        if falloff <= 0 then return end
        local effEnergy = totalEnergy * intensity * falloff
        local blastDmg = effEnergy * dmgShare
        local impEnergy = effEnergy * impShare
        hitCount = hitCount + 1

        -- Outward Newtonian blast wave impulse (straight up if detonated directly underfoot!)
        local nx, ny = 0, -1
        if dist >= 6 then
            nx = dx / dist
            ny = dy / dist
        end
        local mass = Physics.getMass(target)
        local impSpeed = Physics.knockbackSpeedFromEnergy(impEnergy, mass)
        if impSpeed > 0 then
            Physics.applyImpulse(target, nx * impSpeed * mass, ny * impSpeed * mass)
            if ny < -0.1 then
                target.onGround = false
            end
        end

        -- Pass projMass = 0 so inelastic mass-ratio split does not double-reduce blast damage
        if kind == "player" then
            PlayerCombat.damagePlayer(ctx, targetState, target, blastDmg, assets, 0, 0, pen, 0)
        elseif kind == "enemy" then
            if target.brain and owner and owner ~= target then
                target.brain:notifyDamagedBy(owner)
            end
            CreatureAI.damageCreature(ctx, gameState, player, target, blastDmg, 0, 0, opts.elem or "plasma", assets, pen, 0, opts.isCrit, owner)
        elseif kind == "guard" then
            if target.brain and owner and owner ~= target then
                target.brain:notifyDamagedBy(owner)
            end
            GuardAI.damageGuard(ctx, target, blastDmg, 0, 0, assets, pen, 0)
        end
    end

    -- 1. Players (self-damage ON, Party/Guild/Friends protected)
    if ctx.players and #ctx.players > 0 then
        for i = 1, #ctx.players do
            local entry = ctx.players[i]
            if entry and entry.player and entry.state then
                applyBlastToTarget(entry.player, entry.state, "player")
            end
        end
    elseif player and gameState then
        applyBlastToTarget(player, gameState, "player")
    end

    -- 2. Enemies & Guards
    if ctx.enemies then
        for i = 1, #ctx.enemies do
            applyBlastToTarget(ctx.enemies[i], gameState, "enemy")
        end
    end
    if ctx.guards then
        for i = 1, #ctx.guards do
            applyBlastToTarget(ctx.guards[i], gameState, "guard")
        end
    end

    -- 3. Shatter nearby BRITTLE_ROCK tiles (logging tile deltas for MMO sync)
    if world then
        local tilePx = Constants.TILE_SIZE
        local baseTx = math.floor(bx / tilePx)
        local baseTy = math.floor(by / tilePx)
        local tileRad = math.ceil(radius / tilePx)
        local baseTileKE = (totalEnergy / Constants.DAMAGE_PER_JOULE) * Constants.BLAST_SHATTER_MULT
        for ty = math.max(0, baseTy - tileRad), math.min((world.H or 144) - 1, baseTy + tileRad) do
            for tx = baseTx - tileRad, baseTx + tileRad do
                local tid = WorldGrid.getTile(world, tx, ty)
                if tid == Tiles.ID.BRITTLE_ROCK then
                    local tcx = (tx + 0.5) * tilePx
                    local tcy = (ty + 0.5) * tilePx
                    local dtx = WorldGrid.shortestHorizontalDistance(tcx, bx, world)
                    local dty = tcy - by
                    local tdist = math.sqrt(dtx * dtx + dty * dty)
                    if tdist <= radius then
                        local falloff = math.max(0, 1.0 - math.pow(tdist / radius, 1.5))
                        if Physics.tryShatterTile(world, tx, ty, baseTileKE * falloff, nil) then
                            Effects.spawnParticles(ctx, tcx, tcy, { 0.65, 0.55, 0.44 }, 10, 175)
                            local wrappedTx = tx % world.W
                            if ctx.onTileDelta then
                                ctx.onTileDelta(wrappedTx, ty, 0)
                            elseif ctx.tileDeltas then
                                ctx.tileDeltas[ty * world.W + wrappedTx] = { tx = wrappedTx, ty = ty, tid = 0 }
                            end
                            if world.isTestArena then
                                ctx.brittleRestoreQueue = ctx.brittleRestoreQueue or {}
                                ctx.brittleRestoreQueue[#ctx.brittleRestoreQueue + 1] = { tx = wrappedTx, ty = ty, timer = Constants.TEST_ARENA_BRITTLE_RESPAWN_SECONDS }
                            end
                        end
                    end
                end
            end
        end

        -- 4. Outward impulse on dynamic floating platforms
        if world.floatingPlatforms then
            for _, plat in ipairs(world.floatingPlatforms) do
                local pdx = WorldGrid.shortestHorizontalDistance(plat.x, bx, world)
                local pdy = (plat.y + plat.h * 0.5) - by
                local pdist = math.sqrt(pdx * pdx + pdy * pdy)
                if pdist <= radius then
                    local falloff = math.max(0, 1.0 - math.pow(pdist / radius, 1.5))
                    local pMass = math.max(1, plat.mass or Constants.FLOAT_PLAT_DEFAULT_MASS)
                    local spd = Physics.knockbackSpeedFromEnergy(totalEnergy * impShare * falloff, pMass)
                    local nx = pdist >= 6 and (pdx / pdist) or 0
                    local ny = pdist >= 6 and (pdy / pdist) or -1
                    plat.vx = (plat.vx or 0) + nx * spd
                    plat.vy = (plat.vy or 0) + ny * spd
                end
            end
        end
    end

    -- 5. Outward impulse on physical loot drops
    if ctx.loot then
        for _, drop in ipairs(ctx.loot) do
            local ldx = WorldGrid.shortestHorizontalDistance(drop.x, bx, world)
            local ldy = drop.y - by
            local ldist = math.sqrt(ldx * ldx + ldy * ldy)
            if ldist <= radius then
                local falloff = math.max(0, 1.0 - math.pow(ldist / radius, 1.5))
                local lMass = math.max(1, drop.mass or 6)
                local spd = Physics.knockbackSpeedFromEnergy(totalEnergy * impShare * falloff * 0.25, lMass)
                local nx = ldist >= 4 and (ldx / ldist) or 0
                local ny = ldist >= 4 and (ldy / ldist) or -1
                drop.vx = (drop.vx or 0) + nx * spd
                drop.vy = (drop.vy or 0) + ny * spd
                drop.onGround = false
            end
        end
    end

    -- 6. Chain-reaction flag for other shootable mines / warheads inside blast radius & LOS
    if ctx.projectiles then
        for _, other in ipairs(ctx.projectiles) do
            if other ~= sourceProj and other.shootable and not other.forceDetonate then
                local odx = WorldGrid.shortestHorizontalDistance(other.x, bx, world)
                local ody = other.y - by
                local odist = math.sqrt(odx * odx + ody * ody)
                if odist <= radius and (odist <= 8 or AIPerception.hasLineOfSight(world, bx, by, other.x, other.y)) then
                    other.forceDetonate = true
                end
            end
        end
    end

    -- 7. Shockwave VFX, particles, shake & sound
    ctx.fx = ctx.fx or {}
    ctx.fx[#ctx.fx + 1] = {
        kind = "blast_ring",
        x = bx,
        y = by,
        radius = radius,
        color = color,
        t = 0,
        dur = 0.28,
    }
    Effects.spawnSpriteFx(ctx, "fxExplode", bx, by, 0.42, math.max(1.2, radius / 48))
    Effects.spawnParticles(ctx, bx, by, color, 20, 260)
    if ctx.onShake then
        ctx.onShake(math.min(9.0, 3.2 + radius * 0.03), 0.18)
    end
    AssetLoader.playSound(assets, "explosion")

    return hitCount
end

return Explosions
