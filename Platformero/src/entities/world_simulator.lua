-- =============================================================================
-- WORLD SIMULATOR (v0.29.0 — MULTI-PLAYER & PERSISTENT ZONE READY)
-- Exposes:
--   - WorldSimulator.stepZone(ctx, dt, assets): steps all players in ctx.players,
--     PvP collisions, projectiles, Guards, Creatures, loot/xp_orbs, respawns & FX.
--   - WorldSimulator.update(ctx, gameState, player, dt, input, assets): clean
--     single-player entry point delegating through the exact same helpers.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local WorldGrid = require("src.world.world_grid")
local HubMechanics = require("src.world.hub_mechanics")
local Physics = require("src.world.physics")
local FloatingPlatforms = require("src.world.floating_platforms")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local PlayerMovement = require("src.player.player_movement")
local AssetLoader = require("src.assets.asset_loader")
local PlayerCombat = require("src.player.player_combat")
local PlayerDeath = require("src.player.player_death")
local Effects = require("src.entities.effects")
local Projectiles = require("src.entities.projectiles")
local CreatureAI = require("src.entities.creature_ai")
local GuardAI = require("src.entities.guard_ai")
local LootAndChests = require("src.entities.loot_and_chests")

local WorldSimulator = {}

local EMPTY_INPUT = {
    left = false, right = false, up = false, down = false,
    jumpPressed = false, jumpHeld = false, crouch = false,
    fire = false, aimAngle = 0,
    grapplePressed = false, grappleDown = false,
}

local function stepSinglePlayer(ctx, gameState, player, dt, input, assets)
    local world = ctx.world
    input = input or EMPTY_INPUT

    -- 1. Tick cooldowns, energy regeneration, motion trail, recoil lock, and weapon swap timer.
    PlayerMovement.tickTimers(gameState, player, dt)

    -- 2. Grappling hook input & tether control (sole runtime caller).
    local grappleControlled = GrapplingHook.update(ctx, gameState, player, dt, input, assets)

    -- 3. Crouch hitbox & standard ground/air motor (skipped when tether owns controls).
    PlayerMovement.updateCrouch(world, player, input)
    if not grappleControlled then
        PlayerMovement.updateVelocity(ctx, gameState, player, dt, input, assets)
    end

    -- 4. Weapons (continuous beam OR windup -> fire -> recoil impulse BEFORE Physics.step!).
    local weapon = PlayerStats.activeWeapon(gameState, player)
    if weapon and player.swapTimer <= 0 then
        if weapon.continuous then
            player.windupTimer = 0
            player.windupTotal = 0
            player.pendingFireWeapon = nil
            if input.fire then
                PlayerCombat.updateContinuousBeam(ctx, gameState, player, weapon, dt, input.aimAngle or 0, assets, CreatureAI.damageCreature)
            else
                PlayerCombat.clearContinuousBeam(player)
            end
        else
            PlayerCombat.clearContinuousBeam(player)
            PlayerCombat.updateAttackAnimation(ctx, gameState, player, dt, input.aimAngle or 0, assets, CreatureAI.damageCreature)
            if input.fire and (player.windupTimer or 0) <= 0 and player.attackCd <= 0 then
                PlayerCombat.beginPrimaryAttack(ctx, gameState, player, weapon, input.aimAngle or 0, assets)
            end
        end
    else
        PlayerCombat.clearContinuousBeam(player)
        player.windupTimer = 0
        player.windupTotal = 0
        player.pendingFireWeapon = nil
    end

    player._jumpHeld = input.jumpHeld and true or false

    -- 5. ONE unified physics step: gravity + fields + drag + tether/winch + substepped collision.
    -- Holding down while airborne (or during dropTimer) lets the player descend through multiple platforms.
    local dropThrough = ((player.dropTimer or 0) > 0) or (input.down and not player.onGround)
    local contact = Physics.step(world, player, dt, {
        dropThroughPlatforms = dropThrough,
        jumpHeld = input.jumpHeld and true or false,
    })
    FloatingPlatforms.resolveBody(world, player, dt, dropThrough, input.jumpHeld and true or false)

    -- Track mid-air wall touch for energy-conserving Wall-Kick
    if contact.hitWall and not player.onGround and (contact.wallDir or 0) ~= 0 then
        player.wallTouchDir = contact.wallDir
        player.wallCoyote = Constants.WALL_KICK_COYOTE_SECONDS
    end

    -- Spawn debris & record tile delta for any shattered BRITTLE_ROCK tiles
    if contact.shatteredTiles then
        local tilePx = Constants.TILE_SIZE
        for _, tile in ipairs(contact.shatteredTiles) do
            Effects.spawnParticles(ctx, tile.x, tile.y, { 0.65, 0.55, 0.44 }, 12, 175)
            local tx = tile.tx or math.floor(tile.x / tilePx)
            local ty = tile.ty or math.floor(tile.y / tilePx)
            if ctx.onTileDelta then
                ctx.onTileDelta(tx, ty, 0)
            elseif ctx.tileDeltas then
                ctx.tileDeltas[ty * world.W + tx] = { tx = tx, ty = ty, tid = 0 }
            end
            if world.isTestArena then
                ctx.brittleRestoreQueue = ctx.brittleRestoreQueue or {}
                ctx.brittleRestoreQueue[#ctx.brittleRestoreQueue + 1] = { tx = tx, ty = ty, timer = Constants.TEST_ARENA_BRITTLE_RESPAWN_SECONDS }
            end
        end
        if ctx.onShake then ctx.onShake(3.5, 0.10) end
    end

    -- Keep HUD/renderer grapple flags in sync with the tether solver immediately.
    if player.tether and player.grapple and player.grapple.state == "latched" then
        player.grapple.ropeLength = player.tether.length
        player.grapple.isTaut = player.tether.isTaut
    end

    -- Heavy landing dust burst & camera thud scaled by mass and impact speed.
    if contact.landed and contact.impactVy > Constants.HEAVY_LANDING_SPEED then
        local impactRatio = (contact.impactVy - Constants.HEAVY_LANDING_SPEED) / Constants.HEAVY_LANDING_SPEED
        local massBoost = (player.mass or Constants.MASS_BASE) / Constants.MASS_BASE
        Effects.spawnParticles(ctx, player.x, player.y, { 0.82, 0.78, 0.68 }, math.floor(6 + impactRatio * 6), 110 + impactRatio * 70)
        if ctx.onShake then
            ctx.onShake(2.2 * impactRatio * massBoost, 0.11)
        end
    end

    -- Unified kinetic collision damage against solid tiles (applies everywhere, including Hub, for all creatures).
    local cushionSpeed = player:getCollisionCushionSpeed()
    if contact.impactVy > 0 then
        local rawFall = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.impactVy, cushionSpeed, contact.floorRestitution)
        PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawFall, "FALL", assets)
    end
    if contact.hitWall and math.abs(contact.impactVx) > 0 then
        local rawWall = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.impactVx, cushionSpeed, contact.wallRestitution)
        local applied = PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawWall, "WALL SLAM", assets)
        if applied > 0 or math.abs(contact.impactVx) > Constants.WALL_SLAM_MIN_SPEED then
            Effects.spawnParticles(ctx, player.x, player.y - 26, { 1.0, 0.78, 0.35 }, 10, 170)
        end
    end
    if contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
        local rawCeil = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
        PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawCeil, "CEILING SLAM", assets)
    end

    -- Hazard tiles (spikes / acid / lava): exact same Creature:applyHazardContact as all creatures.
    if contact.touchedHazard then
        local hazardDamage = player:applyHazardContact(world, contact)
        if hazardDamage > 0 then
            if ctx and ctx.onShake then ctx.onShake(6.0, 0.16) end
            Effects.spawnText(ctx, player.x, player.y - 60, "HAZARD -" .. math.floor(hazardDamage + 0.5), { 1.0, 0.30, 0.28 })
            Effects.spawnParticles(ctx, player.x, player.y - 28, { 1.0, 0.25, 0.25 }, 10, 170)
            AssetLoader.playSound(assets, "hit")
            if player.hp <= 0 then
                PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets, ctx)
            end
        end
    end

    -- Facing direction and walk cycle animation.
    player.facing = math.cos(input.aimAngle or 0) >= 0 and 1 or -1
    if math.abs(player.vx) > 15 and player.onGround then
        player.animTime = (player.animTime or 0) + dt * 9
    else
        player.animTime = 0
    end
end

-- Newtonian collisions & stomp/ram damage between unallied players (Party/Guild/Friends pass through).
local function resolvePlayerVsPlayerCollisions(ctx, assets)
    local entries = ctx and ctx.players
    if not entries or #entries < 2 then return end

    for i = 1, #entries - 1 do
        local eA = entries[i]
        local pA = eA and eA.player
        local sA = eA and eA.state
        if pA and sA and (pA.hp or 0) > 0 then
            for j = i + 1, #entries do
                local eB = entries[j]
                local pB = eB and eB.player
                local sB = eB and eB.state
                if pB and sB and (pB.hp or 0) > 0 and Factions.canCollide(pA, pB) then
                    local cdx = WorldGrid.shortestHorizontalDistance(pA.x, pB.x, ctx.world)
                    local cdy = (pA.y - (pA.h or 52) * 0.5) - (pB.y - (pB.h or 52) * 0.5)
                    if math.abs(cdx) < ((pA.w or 24) + (pB.w or 24)) * Constants.BODY_COLLISION_OVERLAP_RATIO
                        and math.abs(cdy) < ((pA.h or 52) + (pB.h or 52)) * Constants.BODY_COLLISION_OVERLAP_RATIO then
                        local relVx = (pA.vx or 0) - (pB.vx or 0)
                        local relVy = (pA.vy or 0) - (pB.vy or 0)
                        local relSpeed = math.sqrt(relVx * relVx + relVy * relVy)
                        if relSpeed > 0 then
                            local mA = Physics.getMass(pA)
                            local mB = Physics.getMass(pB)
                            local pairE = Physics.combineRestitution(pA.restitution, pB.restitution)
                            local nx, ny = -cdx, -cdy
                            if nx == 0 and ny == 0 then nx = (relVx >= 0 and 1 or -1) end
                            local nLen = math.sqrt(nx * nx + ny * ny)
                            local uy = nLen > 0 and (ny / nLen) or 0
                            local _, closingSpeed = Physics.resolvePairCollision(pA, pB, nx, ny, pairE)
                            if closingSpeed > 0 then
                                local aStompedB = uy >= Constants.STOMP_NORMAL_MIN_Y
                                local bStompedA = uy <= -Constants.STOMP_NORMAL_MIN_Y
                                local safeA = bStompedA and 0 or pA:getCollisionCushionSpeed()
                                local safeB = aStompedB and 0 or pB:getCollisionCushionSpeed()
                                local rawA = Physics.computeImpactDamage(mA, mB, closingSpeed, safeA, pairE)
                                local rawB = Physics.computeImpactDamage(mB, mA, closingSpeed, safeB, pairE)
                                PlayerCombat.applyCollisionDamage(ctx, sA, pA, rawA, bStompedA and "STOMP!" or "IMPACT", assets, Physics.collisionPenetrationFromMass(mB))
                                PlayerCombat.applyCollisionDamage(ctx, sB, pB, rawB, aStompedB and "STOMP!" or "IMPACT", assets, Physics.collisionPenetrationFromMass(mA))
                            end
                        end
                    end
                end
            end
        end
    end
end

-- Steps an entire multi-player zone (used by ServerCore & WorldManager).
function WorldSimulator.stepZone(ctx, dt, assets)
    local world = ctx.world
    if not world then return end
    local entries = ctx.players or {}

    if world.isHub then
        HubMechanics.update(world, entries, dt)
    elseif world.doors and #world.doors > 0 then
        HubMechanics.updateDoors(world, dt)
    end
    FloatingPlatforms.updateAll(world, dt)

    for i = 1, #entries do
        local entry = entries[i]
        if entry and entry.player and entry.state and (entry.player.hp or 0) > 0 then
            stepSinglePlayer(ctx, entry.state, entry.player, dt, entry.input, assets)
        end
    end

    resolvePlayerVsPlayerCollisions(ctx, assets)

    local primary = entries[1]
    local pState = primary and primary.state or nil
    local pActor = primary and primary.player or nil
    Projectiles.updateAll(ctx, pState, pActor, dt, assets)
    GuardAI.updateAll(ctx, dt, assets)
    CreatureAI.updateAll(ctx, pState, pActor, dt, assets)
    LootAndChests.updateLootDrops(ctx, pState, pActor, dt, assets)
    LootAndChests.updateZoneRespawns(ctx, dt)
    LootAndChests.updateVisualEffects(ctx, dt)
end

-- Backward-compatible single-player tick (delegates through the exact same helpers).
function WorldSimulator.update(ctx, gameState, player, dt, input, assets)
    local world = ctx.world
    if world.isHub then
        HubMechanics.update(world, player, dt)
    elseif world.doors and #world.doors > 0 then
        HubMechanics.updateDoors(world, dt)
    end
    FloatingPlatforms.updateAll(world, dt)

    stepSinglePlayer(ctx, gameState, player, dt, input, assets)

    -- Stop simulating if the single player just died and warped back to Hospital.
    if gameState.location ~= "planet" and not world.isHub then
        return
    end

    if ctx.players and #ctx.players > 1 then
        resolvePlayerVsPlayerCollisions(ctx, assets)
    end

    Projectiles.updateAll(ctx, gameState, player, dt, assets)
    GuardAI.updateAll(ctx, dt, assets)
    CreatureAI.updateAll(ctx, gameState, player, dt, assets)
    LootAndChests.updateLootDrops(ctx, gameState, player, dt, assets)
    LootAndChests.updateZoneRespawns(ctx, dt)
    LootAndChests.updateVisualEffects(ctx, dt)
end

return WorldSimulator
