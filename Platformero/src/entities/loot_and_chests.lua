-- =============================================================================
-- LOOT, CHESTS & VISUAL EFFECTS UPDATE
-- Opens chests, simulates bouncy physics loot drops, auto-collects Pixels and
-- Health Stims, and ticks bouncy particles, sprite FX, and combat text.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local WorldGrid = require("src.world.world_grid")
local PhysicsBody = require("src.world.physics_body")
local PhysicsCollision = require("src.world.physics_collision")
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

    local forcedRarity = nil
    if chest.kind == "boss" then
        forcedRarity = math.min(5, math.max(3, threat + 1))
    elseif chest.kind == "vault" then
        forcedRarity = math.max(2, threat)
    end

    local pixelBonus = chest.kind == "boss" and 2.5 or 1.0
    local pixelAmount = math.floor((60 + threat * 45) * pixelBonus)
    Effects.spawnLootDrop(ctx, chest.x - 10, chest.y, { kind = "pixels", amount = pixelAmount })

    local gear = ItemFactory.rollRandomGear(math.random(1, 999999), threat, forcedRarity)
    Effects.spawnLootDrop(ctx, chest.x + 10, chest.y, { kind = "item", item = gear })

    local fuelChance = chest.kind == "boss" and 1.0 or 0.65
    if math.random() < fuelChance then
        local fuelId = (threat >= 4 and math.random() < 0.45) and "antimatter"
            or ((threat >= 2 and math.random() < 0.65) and "refined" or "crude")
        Effects.spawnLootDrop(ctx, chest.x, chest.y - 8, { kind = "fuel", fuelId = fuelId })
    end

    Effects.spawnLootDrop(ctx, chest.x + 2, chest.y - 12, { kind = "stim", amount = 1 })
end

function LootAndChests.updateLootDrops(ctx, gameState, player, dt, assets)
    local world = ctx.world
    for index = #ctx.loot, 1, -1 do
        local drop = ctx.loot[index]
        drop.bob = drop.bob + dt * 4
        drop.w = drop.w or 14
        drop.h = drop.h or 14
        drop.mass = drop.mass or 6
        drop.drag = drop.drag or 0.0010
        drop.linearDrag = drop.linearDrag or 0.35
        drop.gravityScale = drop.gravityScale or 0.75
        drop.restitution = drop.restitution or 0.48

        PhysicsBody.integrateForces(drop, dt)
        if drop.onGround then
            PhysicsBody.applyGroundFriction(drop, 420, dt)
        end
        PhysicsCollision.moveAndCollide(world, drop, dt, false)

        -- Auto-pickup Pixels and Health Stims when walking over them.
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
                Effects.spawnText(ctx, player.x, player.y - 54, "+1 Health Stim", { 1, 0.45, 0.55 })
                Effects.spawnSpriteFx(ctx, "fxPickup", drop.x, drop.y - 8, 0.28, 1.3)
                AssetLoader.playSound(assets, "cash")
                table.remove(ctx.loot, index)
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

    local dragFactor = 1 / (1 + 1.8 * dt)
    for index = #ctx.particles, 1, -1 do
        local particle = ctx.particles[index]
        particle.life = particle.life - dt
        particle.vy = particle.vy + 260 * dt
        particle.vx = particle.vx * dragFactor
        particle.vy = particle.vy * dragFactor

        local nextX = WorldGrid.wrapPixelX(particle.x + particle.vx * dt)
        local nextY = particle.y + particle.vy * dt
        local tileX = math.floor(nextX / Constants.TILE_SIZE)
        local tileY = math.floor(nextY / Constants.TILE_SIZE)
        if ctx.world and WorldGrid.isSolid(ctx.world, tileX, tileY) then
            particle.vy = -particle.vy * 0.45
            particle.vx = particle.vx * 0.65
        else
            particle.x = nextX
            particle.y = nextY
        end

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
