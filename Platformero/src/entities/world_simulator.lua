-- =============================================================================
-- WORLD SIMULATOR
-- Runs one clean gameplay tick for either a Planet or the Hub Station interior:
-- 1. Tick player timers
-- 2. Update Hub mechanics (when in Hub)
-- 3. Update grappling hook tether controls (sole runtime caller)
-- 4. Update crouch posture (with ceiling clearance) & apply motor intent
-- 5. Advance weapon windup/fire/alt BEFORE Physics.step so recoil integrates
--    on the exact same frame without getting erased by the ground motor!
-- 6. Run ONE unified Physics.step() for forces, tether, and tile collisions
-- 7. Apply unified kinetic collision damage (zero safe speed; %maxHP cushion)
-- 8. Simulate projectiles, enemies, loot, and visual effects
-- =============================================================================

local Constants = require("src.config.constants")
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

function WorldSimulator.update(ctx, gameState, player, dt, input, assets)
    local world = ctx.world

    -- 1. Tick cooldowns, energy regeneration, motion trail, recoil lock, and weapon swap timer.
    PlayerMovement.tickTimers(gameState, player, dt)

    -- 2. Update Hub doors and turbolift when inside a Hub Station.
    if world.isHub then
        HubMechanics.update(world, player, dt)
    end

    -- 3. Grappling hook input & tether control (sole runtime caller).
    local grappleControlled = GrapplingHook.update(ctx, gameState, player, dt, input, assets)

    -- 4. Crouch hitbox & standard ground/air motor (skipped when tether owns controls).
    PlayerMovement.updateCrouch(world, player, input)
    if not grappleControlled then
        PlayerMovement.updateVelocity(ctx, gameState, player, dt, input, assets)
    end

    -- 5. Weapons (windup -> fire -> recoil impulse BEFORE Physics.step integrates motion!).
    local weapon = PlayerStats.activeWeapon(gameState, player)
    if weapon and player.swapTimer <= 0 then
        PlayerCombat.updateAttackAnimation(ctx, gameState, player, dt, input.aimAngle, assets, CreatureAI.damageCreature)
        if input.fire and (player.windupTimer or 0) <= 0 and player.attackCd <= 0 then
            PlayerCombat.beginPrimaryAttack(ctx, gameState, player, weapon, input.aimAngle, assets)
        end
    else
        player.windupTimer = 0
        player.windupTotal = 0
        player.pendingFireWeapon = nil
    end

    -- 5b. Update dynamic floating platforms and expose jumpHeld for enemy stomp vaulting.
    FloatingPlatforms.updateAll(world, dt)
    player._jumpHeld = input.jumpHeld and true or false

    -- 6. ONE unified physics step: gravity + fields + drag + tether/winch + substepped collision.
    local contact = Physics.step(world, player, dt, {
        dropThroughPlatforms = player.dropTimer > 0,
        jumpHeld = input.jumpHeld and true or false,
    })
    FloatingPlatforms.resolveBody(world, player, dt, player.dropTimer > 0, input.jumpHeld and true or false)

    -- Track mid-air wall touch for energy-conserving Wall-Kick
    if contact.hitWall and not player.onGround and (contact.wallDir or 0) ~= 0 then
        player.wallTouchDir = contact.wallDir
        player.wallCoyote = Constants.WALL_KICK_COYOTE_SECONDS
    end

    -- Spawn debris for any shattered BRITTLE_ROCK tiles
    if contact.shatteredTiles then
        for _, tile in ipairs(contact.shatteredTiles) do
            Effects.spawnParticles(ctx, tile.x, tile.y, { 0.65, 0.55, 0.44 }, 12, 175)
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

    -- Hazard tiles (spikes / acid / lava): uses the EXACT same Creature:applyHazardContact
    -- method as Enemies, Guards, and Neural Lab fighters (universal creature symmetry).
    if contact.touchedHazard then
        local hazardDamage = player:applyHazardContact(world, contact)
        if hazardDamage > 0 then
            if ctx and ctx.onShake then ctx.onShake(6.0, 0.16) end
            Effects.spawnText(ctx, player.x, player.y - 60, "HAZARD -" .. math.floor(hazardDamage + 0.5), { 1.0, 0.30, 0.28 })
            Effects.spawnParticles(ctx, player.x, player.y - 28, { 1.0, 0.25, 0.25 }, 10, 170)
            AssetLoader.playSound(assets, "hit")
            if player.hp <= 0 then
                PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets)
            end
        end
    end

    -- Stop simulating if the player just died and warped back to Hospital.
    if gameState.location ~= "planet" and not world.isHub then
        return
    end

    -- 7. Facing direction and walk cycle animation.
    player.facing = math.cos(input.aimAngle) >= 0 and 1 or -1
    if math.abs(player.vx) > 15 and player.onGround then
        player.animTime = player.animTime + dt * 9
    else
        player.animTime = 0
    end

    -- 8. Simulate projectiles, enemies, loot drops, and visual effects.
    Projectiles.updateAll(ctx, gameState, player, dt, assets)
    GuardAI.updateAll(ctx, dt, assets)
    CreatureAI.updateAll(ctx, gameState, player, dt, assets)
    LootAndChests.updateLootDrops(ctx, gameState, player, dt, assets)
    LootAndChests.updateVisualEffects(ctx, dt)
end

return WorldSimulator
