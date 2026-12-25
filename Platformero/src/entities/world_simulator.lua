-- =============================================================================
-- WORLD SIMULATOR
-- Runs one clean gameplay tick for either a Planet or the Hub Station interior:
-- 1. Tick player timers
-- 2. Update Hub mechanics (when in Hub)
-- 3. Update grappling hook tether controls (sole runtime caller)
-- 4. Apply player motor / jump / dash intent (when not tethered)
-- 5. Run ONE unified Physics.step() for forces, tether, and tile collisions
-- 6. Apply unified kinetic collision damage (fall, wall slam, ceiling slam)
-- 7. Run weapons, projectiles, enemies, loot, and visual effects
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

    -- 1. Tick cooldowns, energy regeneration, motion trail, and weapon swap timer.
    PlayerMovement.tickTimers(gameState, player, dt)
    player.collisionDamageCd = math.max(0, (player.collisionDamageCd or 0) - dt)

    -- 2. Update Hub doors and turbolift when inside a Hub Station.
    if world.isHub then
        HubMechanics.update(world, player, dt)
    end

    -- 3. Grappling hook input & tether control (sole runtime caller).
    local grappleControlled = GrapplingHook.update(ctx, gameState, player, dt, input, assets)

    -- 4. Standard ground/air motor, jumping, and dash (skipped when tether owns controls).
    if not grappleControlled then
        PlayerMovement.updateVelocity(ctx, gameState, player, dt, input, assets)
    end

    -- Enable temporary wall-bounce restitution while knocked back for weighty impacts.
    player.restitution = ((player.knockbackTimer or 0) > 0) and Constants.PLAYER_KNOCKBACK_BOUNCE or 0.0

    -- 5. ONE unified physics step: gravity + drag + tether/winch + substepped collision.
    local contact = Physics.step(world, player, dt, {
        skipForces = player.dashTimer > 0,
        dropThroughPlatforms = player.dropTimer > 0,
    })

    -- Keep HUD/renderer grapple flags in sync with the tether solver immediately.
    if player.tether and player.grapple and player.grapple.state == "latched" then
        player.grapple.ropeLength = player.tether.length
        player.grapple.isTaut = player.tether.isTaut
    end

    -- Heavy landing dust burst & camera thud scaled by mass and impact speed.
    if contact.landed and contact.impactVy > Constants.HEAVY_LANDING_SPEED then
        local impactRatio = math.min(1.6, (contact.impactVy - Constants.HEAVY_LANDING_SPEED) / 360)
        local massBoost = (player.mass or Constants.PLAYER_MASS) / Constants.PLAYER_MASS
        Effects.spawnParticles(ctx, player.x, player.y, { 0.82, 0.78, 0.68 }, math.floor(6 + impactRatio * 6), 110 + impactRatio * 70)
        if ctx.onShake then
            ctx.onShake(2.2 * impactRatio * massBoost, 0.11)
        end
    end

    -- Unified kinetic collision damage against solid tiles (using Constants.TILE_WALL_MASS).
    -- Ignored automatically inside Safe Hub stations or when mitigated damage < 1% maxHP.
    if not world.isHub then
        if contact.landed and contact.impactVy > Constants.COLLISION_SAFE_FALL_SPEED then
            local rawFall = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.impactVy, Constants.COLLISION_SAFE_FALL_SPEED, contact.floorRestitution)
            PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawFall, "FALL", assets)
        end
        if contact.hitWall and math.abs(contact.impactVx) > Constants.COLLISION_SAFE_WALL_SPEED then
            Effects.spawnParticles(ctx, player.x, player.y - 26, { 1.0, 0.78, 0.35 }, 10, 170)
            local rawWall = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.impactVx, Constants.COLLISION_SAFE_WALL_SPEED, contact.wallRestitution)
            PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawWall, "WALL SLAM", assets)
        end
        if contact.hitCeiling and (contact.ceilingImpactVy or 0) > Constants.COLLISION_SAFE_WALL_SPEED then
            local rawCeil = Physics.computeImpactDamage(player.mass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, Constants.COLLISION_SAFE_WALL_SPEED, contact.ceilingRestitution)
            PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawCeil, "CEILING SLAM", assets)
        end
    end

    if contact.touchedHazard then
        PlayerCombat.damagePlayer(ctx, gameState, player, 12 + world.node.threat * 4, assets, -player.facing, 16000)
        player.vy = -340
    end

    -- Stop simulating if the player just died and warped back to Hospital.
    if gameState.location ~= "planet" and not world.isHub then
        return
    end

    -- 6. Facing direction and walk cycle animation.
    player.facing = math.cos(input.aimAngle) >= 0 and 1 or -1
    if math.abs(player.vx) > 15 and player.onGround then
        player.animTime = player.animTime + dt * 9
    else
        player.animTime = 0
    end

    -- 7. Weapons (blocked during the 1.5s weapon swap animation).
    local weapon = PlayerStats.activeWeapon(gameState, player)
    if weapon and player.swapTimer <= 0 then
        if input.fire and player.attackCd <= 0 then
            PlayerCombat.firePrimary(ctx, gameState, player, weapon, input.aimAngle, assets, EnemyAI.damageEnemy)
        elseif input.alt then
            PlayerCombat.fireAltAbility(ctx, gameState, player, weapon, input.aimAngle, assets, EnemyAI.damageEnemy)
        end
    end

    -- 8. Simulate projectiles, enemies, loot drops, and visual effects.
    Projectiles.updateAll(ctx, gameState, player, dt, assets)
    EnemyAI.updateAll(ctx, gameState, player, dt, assets)
    LootAndChests.updateLootDrops(ctx, gameState, player, dt, assets)
    LootAndChests.updateVisualEffects(ctx, dt)
end

return WorldSimulator
