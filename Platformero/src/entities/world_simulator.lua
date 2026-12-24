-- =============================================================================
-- WORLD SIMULATOR
-- Runs one clean gameplay tick for either a Planet or the Hub Station interior:
-- 1. Tick player timers
-- 2. Handle grappling hook fire / flight / swing / release
-- 3. Apply player movement & collisions
-- 4. Run weapons, projectiles, enemies, loot, and visual effects
-- =============================================================================

local HubMechanics = require("src.world.hub_mechanics")
local PhysicsCollision = require("src.world.physics_collision")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local PlayerMovement = require("src.player.player_movement")
local PlayerCombat = require("src.player.player_combat")
local Projectiles = require("src.entities.projectiles")
local EnemyAI = require("src.entities.enemy_ai")
local LootAndChests = require("src.entities.loot_and_chests")

local WorldSimulator = {}

function WorldSimulator.update(ctx, gameState, player, dt, input, assets)
    local world = ctx.world

    -- 1. Tick cooldowns, energy regeneration, and weapon swap timer.
    PlayerMovement.tickTimers(gameState, player, dt)

    -- 2. Update Hub doors and turbolift when inside a Hub Station.
    if world.isHub then
        HubMechanics.update(world, player, dt)
    end

    -- 3. Grappling hook input & physics (works on planets and inside the Hub).
    local grappleControlledMovement = GrapplingHook.update(ctx, gameState, player, dt, input, assets)

    -- 4. Standard movement & jumping (skipped when grapple is pulling/releasing).
    if not grappleControlledMovement then
        PlayerMovement.updateVelocity(ctx, gameState, player, dt, input, assets)
    end

    -- 5. Move player against solid tiles, stairs, catwalks, and hazards.
    local touchedHazard = PhysicsCollision.moveAndCollide(world, player, dt, player.dropTimer > 0)
    if touchedHazard then
        PlayerCombat.damagePlayer(ctx, gameState, player, 12 + world.node.threat * 4, assets)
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
