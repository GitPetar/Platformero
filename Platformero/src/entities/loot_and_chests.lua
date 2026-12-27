-- =============================================================================
-- LOOT, CHESTS & VISUAL EFFECTS UPDATE
-- Opens chests, simulates bouncy physics loot drops and particles via the
-- unified Physics engine, and auto-collects Pixels, Health Stims, and Jump Fuel
-- (instantly piped into the Ship Fuel Tank if there is space).
-- =============================================================================

local Fuels = require("src.config.fuels")
local AssetLoader = require("src.assets.asset_loader")
local LootBudget = require("src.items.loot_budget")
local ShipFuel = require("src.galaxy.ship_fuel")
local EnemySpawner = require("src.entities.enemy_spawner")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local PlayerStats = require("src.player.player_stats")
local Effects = require("src.entities.effects")

local LootAndChests = {}

function LootAndChests.openChest(ctx, gameState, chest, assets)
    if chest.opened then return end
    chest.opened = true
    chest.anim = 0.01

    local threat = chest.tier or ctx.world.node.threat
    AssetLoader.playSound(assets, "portal")
    Effects.spawnParticles(ctx, chest.x, chest.y - 16, { 1.0, 0.85, 0.25 }, 16, 170)
    Effects.spawnSpriteFx(ctx, "fxPickup", chest.x, chest.y - 22, 0.34, 1.8)

    -- Unified 5-Step Pareto Loot Pipeline scaled strictly to Planet Power (100% Loot, 0 XP)
    local planetPower = EnemySpawner.planetRewardPower(ctx.world.node)
    local payout = LootBudget.settleChest(chest, planetPower, threat)

    if payout.pixelsNow > 0 then
        Effects.spawnLootDrop(ctx, chest.x - 10, chest.y, { kind = "pixels", amount = payout.pixelsNow })
    end
    for idx, entry in ipairs(payout.drops) do
        local offsetX = (idx - (#payout.drops + 1) * 0.5) * 24
        Effects.spawnLootDrop(ctx, chest.x + offsetX, chest.y - 6, entry.payload)
    end
end

function LootAndChests.updateLootDrops(ctx, gameState, player, dt, assets)
    local world = ctx.world
    for index = #ctx.loot, 1, -1 do
        local drop = ctx.loot[index]
        drop.bob = (drop.bob or 0) + dt * 4
        drop.w = drop.w or 14
        drop.h = drop.h or 14
        drop.mass = drop.mass or 6
        drop.drag = drop.drag or 0.0010
        drop.linearDrag = drop.linearDrag or 0.35
        drop.gravityScale = drop.gravityScale or 0.75
        drop.restitution = drop.restitution or 0.48
        if drop.fullNoticeCd and drop.fullNoticeCd > 0 then
            drop.fullNoticeCd = math.max(0, drop.fullNoticeCd - dt)
        end

        if drop.onGround then
            Physics.applyGroundFriction(drop, 420, dt)
        end
        Physics.step(world, drop, dt)

        -- Instant auto-pickup for Pixels, Health Stims, and Ship Fuel on walk-over.
        local dx = WorldGrid.shortestHorizontalDistance(drop.x, player.x)
        local dy = drop.y - (player.y - 16)
        if math.abs(dx) < 34 and math.abs(dy) < 42 then
            if drop.payload.kind == "pixels" then
                gameState.pixels = gameState.pixels + drop.payload.amount
                Effects.spawnText(ctx, player.x, player.y - 54, "+" .. drop.payload.amount .. " px", { 0.42, 0.96, 0.56 })
                Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.28, 1.3)
                AssetLoader.playSound(assets, "cash")
                table.remove(ctx.loot, index)
            elseif drop.payload.kind == "stim" then
                gameState.stims = gameState.stims + (drop.payload.amount or 1)
                PlayerStats.recalculate(gameState, player) -- picked-up stims immediately add carry weight
                Effects.spawnText(ctx, player.x, player.y - 54, "+1 Health Stim", { 1, 0.45, 0.55 })
                Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.28, 1.3)
                AssetLoader.playSound(assets, "cash")
                table.remove(ctx.loot, index)
            elseif drop.payload.kind == "fuel" then
                local amt = math.max(0, drop.payload.amount or 0)
                local added = ShipFuel.addFuel(gameState.ship, amt)
                if added > 0.01 then
                    local label = (math.abs(added - math.floor(added + 0.5)) < 0.05)
                        and string.format("+%d LY Fuel", math.floor(added + 0.5))
                        or string.format("+%.1f LY Fuel", added)
                    Effects.spawnText(ctx, player.x, player.y - 54, label, Fuels.COLOR)
                    Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.28, 1.3)
                    AssetLoader.playSound(assets, "cash")
                    local leftover = amt - added
                    if leftover > 0.1 then
                        drop.payload.amount = leftover
                    else
                        table.remove(ctx.loot, index)
                    end
                elseif (drop.fullNoticeCd or 0) <= 0 then
                    Effects.spawnText(ctx, player.x, player.y - 54, "Ship Fuel Tank Full", { 0.95, 0.72, 0.35 })
                    drop.fullNoticeCd = 1.6
                end
            end
        end
    end
end

function LootAndChests.updateVisualEffects(ctx, dt)
    for _, chest in ipairs(ctx.world.chests or {}) do
        if chest.opened and (chest.anim or 0) < 1 then
            chest.anim = math.min(1, (chest.anim or 0) + dt * 5.0)
        end
    end

    ctx.fx = ctx.fx or {}
    for index = #ctx.fx, 1, -1 do
        local fx = ctx.fx[index]
        fx.t = fx.t + dt
        if fx.t >= fx.dur then table.remove(ctx.fx, index) end
    end

    for index = #ctx.particles, 1, -1 do
        local particle = ctx.particles[index]
        particle.life = particle.life - dt
        particle.linearDrag = particle.linearDrag or 1.8
        particle.restitution = particle.restitution or 0.45
        Physics.stepPoint(ctx.world, particle, dt, { gravityOverride = 260, floorFriction = 0.65 })
        if particle.life <= 0 then table.remove(ctx.particles, index) end
    end

    for index = #ctx.texts, 1, -1 do
        local text = ctx.texts[index]
        text.life = text.life - dt
        text.y = text.y + text.vy * dt
        if text.life <= 0 then table.remove(ctx.texts, index) end
    end
end

return LootAndChests
