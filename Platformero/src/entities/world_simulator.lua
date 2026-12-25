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
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local PlayerMovement = require("src.player.player_movement")
local PlayerCombat = require("src.player.player_combat")
local Effects = require("src.entities.effects")
local Projectiles = require("src.entities.projectiles")
local EnemyAI = require("src.entities.enemy_ai")
local LootAndChests = require("src.entities.loot_and_chests")

local WorldSimulator = {}

function WorldSimulator.update(ctx, gameState, player, dt, input, assets)
    local world = ctx.world

    -- 1. Tick cooldowns, energy regeneration, motion trail, recoil lock, and weapon swap timer.
    PlayerMovement.tickTimers(gameState, player, dt)
    player.collisionDamageCd = math.max(0, (player.collisionDamageCd or 0) - dt)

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
        PlayerCombat.updateAttackAnimation(ctx, gameState, player, dt, input.aimAngle, assets, EnemyAI.damageEnemy)
        if input.fire and (player.windupTimer or 0) <= 0 and player.attackCd <= 0 then
            PlayerCombat.beginPrimaryAttack(ctx, gameState, player, weapon, input.aimAngle, assets)
        end
    else
        player.windupTimer = 0
        player.windupTotal = 0
        player.pendingFireWeapon = nil
    end

    -- Enable temporary wall-bounce restitution while knocked back for weighty impacts.
    player.restitution = ((player.knockbackTimer or 0) > 0) and Constants.PLAYER_KNOCKBACK_BOUNCE or 0.0

    -- 6. ONE unified physics step: gravity + drag + tether/winch + substepped collision.
    local contact = Physics.step(world, player, dt, {
        dropThroughPlatforms = player.dropTimer > 0,
    })

    -- Keep HUD/renderer grapple flags in sync with the tether solver immediately.
    if player.tether and player.grapple and player.grapple.state == "latched" then
        player.grapple.ropeLength = player.tether.length
        player.grapple.isTaut = player.tether.isTaut
    end

    -- Heavy landing dust burst & camera thud scaled by mass and impact speed.
    if contact.landed and contact.impactVy > Constants.HEAVY_LANDING_SPEED then
        local impactRatio = (contact.impactVy - Constants.HEAVY_LANDING_SPEED) / 360
        local massBoost = (player.mass or Constants.PLAYER_MASS) / Constants.PLAYER_MASS
        Effects.spawnParticles(ctx, player.x, player.y, { 0.82, 0.78, 0.68 }, math.floor(6 + impactRatio * 6), 110 + impactRatio * 70)
        if ctx.onShake then
            ctx.onShake(2.2 * impactRatio * massBoost, 0.11)
        end
    end

    -- Unified kinetic collision damage against solid tiles (zero safe speed; cushioned solely by % maxHP).
    if not world.isHub then
        if contact.landed and contact.impactVy > 0 then
            local safeLand = (player.jumpVel or Constants.PLAYER_BASE_JUMP_SPEED) * 1.15
            local rawFall = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.impactVy, safeLand, contact.floorRestitution)
            PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawFall, "FALL", assets)
        end
        if contact.hitWall and math.abs(contact.impactVx) > 0 then
            local rawWall = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.impactVx, 0, contact.wallRestitution)
            local applied = PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawWall, "WALL SLAM", assets)
            if applied > 0 or math.abs(contact.impactVx) > Constants.WALL_SLAM_MIN_SPEED then
                Effects.spawnParticles(ctx, player.x, player.y - 26, { 1.0, 0.78, 0.35 }, 10, 170)
            end
        end
        if contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
            local rawCeil = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
            PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawCeil, "CEILING SLAM", assets)
        end
    end

    if contact.touchedHazard then
        PlayerCombat.damagePlayer(ctx, gameState, player, 12 + world.node.threat * 4, assets, 0, 0, Constants.BASE_PENETRATION, 0)
        local pMass = Physics.getMass(player)
        local repulseSpeed = Physics.knockbackSpeedFromEnergy(Constants.HAZARD_REPULSION_ENERGY, pMass)
        Physics.applyImpulse(player, -player.facing * repulseSpeed * 0.45 * pMass, -repulseSpeed * pMass)
        player.onGround = false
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
    EnemyAI.updateAll(ctx, gameState, player, dt, assets)
    LootAndChests.updateLootDrops(ctx, gameState, player, dt, assets)
    LootAndChests.updateVisualEffects(ctx, dt)
end

return WorldSimulator
