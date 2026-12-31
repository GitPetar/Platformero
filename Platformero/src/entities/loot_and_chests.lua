-- =============================================================================
-- LOOT, CHESTS, XP ORBS, ZONE RESPAWNS & VISUAL EFFECTS (v0.29.0)
-- Currency (Pixels) is virtual (credited directly to gameState.pixels on chest
-- open / kill). Physical loot drops include gear items, stims, fuel canisters,
-- and xp_orb drops spawned by non-player kills (guards, environment, NPCs).
-- =============================================================================

local Constants = require("src.config.constants")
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

function LootAndChests.openChest(ctx, gameState, chest, assets, openerPlayer)
    if chest.opened then return end
    chest.opened = true
    chest.anim = 0.01
    if ctx.world and not ctx.world.isTestArena and not ctx.world.isHub then
        chest.respawnTimer = Constants.ZONE_CHEST_RESPAWN_SECONDS
    end

    local threat = chest.tier or ctx.world.node.threat
    AssetLoader.playSound(assets, "portal")
    Effects.spawnParticles(ctx, chest.x, chest.y - 16, { 1.0, 0.85, 0.25 }, 16, 170)
    Effects.spawnSpriteFx(ctx, "fxPickup", chest.x, chest.y - 22, 0.34, 1.8)

    -- Unified 5-Step Pareto Loot Pipeline scaled strictly to Planet Power (100% Loot, 0 XP)
    local planetPower = EnemySpawner.planetRewardPower(ctx.world.node)
    local payout = LootBudget.settleChest(chest, planetPower, threat)

    -- Virtual currency: credit Pixels directly to opener (NO physical "pixels" loot drop).
    if payout.pixelsNow > 0 and gameState then
        gameState.pixels = (gameState.pixels or 0) + payout.pixelsNow
        local tx = openerPlayer and openerPlayer.x or chest.x
        local ty = openerPlayer and (openerPlayer.y - 54) or (chest.y - 34)
        Effects.spawnText(ctx, tx, ty, "+" .. payout.pixelsNow .. " px", { 0.42, 0.96, 0.56 })
        AssetLoader.playSound(assets, "cash")
    end
    for idx, entry in ipairs(payout.drops) do
        local offsetX = (idx - (#payout.drops + 1) * 0.5) * 24
        Effects.spawnLootDrop(ctx, chest.x + offsetX, chest.y - 6, entry.payload)
    end
end

local function buildPlayerList(ctx, gameState, player)
    if ctx and ctx.players and #ctx.players > 0 then
        return ctx.players
    end
    if player and gameState then
        return { { player = player, state = gameState } }
    end
    return {}
end

function LootAndChests.updateLootDrops(ctx, gameState, player, dt, assets)
    local world = ctx.world
    local playerEntries = buildPlayerList(ctx, gameState, player)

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

        -- Auto-pickup for xp_orb, Health Stims, Ship Fuel, and legacy pixels (first living player in range wins).
        for pi = 1, #playerEntries do
            local entry = playerEntries[pi]
            local p = entry.player
            local pState = entry.state
            if p and pState and (p.hp or 0) > 0 then
                local dx = WorldGrid.shortestHorizontalDistance(drop.x, p.x, world)
                local dy = drop.y - (p.y - 16)
                if math.abs(dx) < 34 and math.abs(dy) < 42 then
                    if drop.payload.kind == "xp_orb" then
                        local xpAmt = math.max(1, math.floor((drop.payload.amount or 0) + 0.5))
                        PlayerStats.grantExperience(pState, p, xpAmt, ctx, assets)
                        Effects.spawnText(ctx, p.x, p.y - 58, "+" .. xpAmt .. " XP", { 0.42, 0.90, 1.0 })
                        Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.30, 1.35)
                        AssetLoader.playSound(assets, "portal")
                        table.remove(ctx.loot, index)
                        break
                    elseif drop.payload.kind == "pixels" then
                        pState.pixels = (pState.pixels or 0) + drop.payload.amount
                        Effects.spawnText(ctx, p.x, p.y - 54, "+" .. drop.payload.amount .. " px", { 0.42, 0.96, 0.56 })
                        Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.28, 1.3)
                        AssetLoader.playSound(assets, "cash")
                        table.remove(ctx.loot, index)
                        break
                    elseif drop.payload.kind == "stim" then
                        pState.stims = (pState.stims or 0) + (drop.payload.amount or 1)
                        PlayerStats.recalculate(pState, p) -- picked-up stims immediately add carry weight
                        Effects.spawnText(ctx, p.x, p.y - 54, "+" .. (drop.payload.amount or 1) .. " Health Stim", { 1, 0.45, 0.55 })
                        Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.28, 1.3)
                        AssetLoader.playSound(assets, "cash")
                        table.remove(ctx.loot, index)
                        break
                    elseif drop.payload.kind == "fuel" then
                        local amt = math.max(0, drop.payload.amount or 0)
                        local added = ShipFuel.addFuel(pState.ship, amt)
                        if added > 0.01 then
                            local label = (math.abs(added - math.floor(added + 0.5)) < 0.05)
                                and string.format("+%d LY Fuel", math.floor(added + 0.5))
                                or string.format("+%.1f LY Fuel", added)
                            Effects.spawnText(ctx, p.x, p.y - 54, label, Fuels.COLOR)
                            Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.28, 1.3)
                            AssetLoader.playSound(assets, "cash")
                            local leftover = amt - added
                            if leftover > 0.1 then
                                drop.payload.amount = leftover
                            else
                                table.remove(ctx.loot, index)
                            end
                            break
                        elseif (drop.fullNoticeCd or 0) <= 0 then
                            Effects.spawnText(ctx, p.x, p.y - 54, "Ship Fuel Tank Full", { 0.95, 0.72, 0.35 })
                            drop.fullNoticeCd = 1.6
                        end
                    end
                end
            end
        end
    end
end

-- Persistent MMO zone & Tutorial Playground respawn timers for chests, enemies, targets, and brittle rock.
function LootAndChests.updateZoneRespawns(ctx, dt)
    if not ctx then return end
    ctx.zoneTime = (ctx.zoneTime or 0) + dt
    local world = ctx.world
    if not world or world.isHub then
        return
    end

    -- Auto-restore shattered BRITTLE_ROCK inside Tutorial Playground
    if world.isTestArena and ctx.brittleRestoreQueue and #ctx.brittleRestoreQueue > 0 then
        local Tiles = require("src.config.tiles")
        for i = #ctx.brittleRestoreQueue, 1, -1 do
            local b = ctx.brittleRestoreQueue[i]
            b.timer = (b.timer or 0) - dt
            if b.timer <= 0 then
                WorldGrid.setTile(world, b.tx, b.ty, Tiles.ID.BRITTLE_ROCK)
                table.remove(ctx.brittleRestoreQueue, i)
            end
        end
    end

    -- Chest respawns (persistent planets only)
    if not world.isTestArena then
        for _, chest in ipairs(world.chests or {}) do
            if chest.opened and chest.respawnTimer and chest.respawnTimer > 0 then
                chest.respawnTimer = chest.respawnTimer - dt
                if chest.respawnTimer <= 0 then
                    chest.respawnTimer = nil
                    chest.opened = false
                    chest.anim = 0
                end
            end
        end
    end

    -- Creature / Target Dummy / Vault Guardian respawns (defer 2s if a player stands right on the spawn point)
    local queue = ctx.respawnQueue
    if not queue or #queue == 0 then return end
    for i = #queue, 1, -1 do
        local entry = queue[i]
        entry.timer = (entry.timer or 0) - dt
        if entry.timer <= 0 then
            local src = entry.targetSpec or entry.bossSpawn or entry.marker
            local blocked = false
            if src and not entry.targetSpec and ctx.players then
                for pi = 1, #ctx.players do
                    local p = ctx.players[pi].player
                    if p and (p.hp or 0) > 0 then
                        local dx = WorldGrid.shortestHorizontalDistance(src.x, p.x, world)
                        local dy = src.y - p.y
                        if dx * dx + dy * dy <= 96 * 96 then
                            blocked = true
                            break
                        end
                    end
                end
            end
            if blocked then
                entry.timer = 2.0
            else
                entry.respawnCount = (entry.respawnCount or 0) + 1
                local spawned = EnemySpawner.respawnFromMarker(world, world.node, entry)
                if spawned then
                    ctx.enemies[#ctx.enemies + 1] = spawned
                    if world.isTestArena then
                        Effects.spawnParticles(ctx, spawned.x, spawned.y - (spawned.h or 40) * 0.5, { 0.36, 0.94, 1.0 }, 10, 140)
                        if not spawned.isTargetDummy then
                            Effects.spawnText(ctx, spawned.x, spawned.y - (spawned.h or 48) - 12, "RESPAWNED", { 0.45, 0.94, 1.0 })
                        end
                    end
                end
                table.remove(queue, i)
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
