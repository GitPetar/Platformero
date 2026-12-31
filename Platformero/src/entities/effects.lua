-- Tiny helper module for floating text, particles, sprite FX, and loot drops.
local Effects = {}

function Effects.spawnText(ctx, x, y, text, color)
    if not ctx then return end
    ctx.texts[#ctx.texts + 1] = {
        x = x,
        y = y,
        vy = -52,
        text = text,
        color = color or { 1, 1, 1 },
        life = 0.85,
    }
end

function Effects.spawnParticles(ctx, x, y, color, count, speed)
    if not ctx then return end
    count = count or 6
    speed = speed or 140
    for _ = 1, count do
        local angle = math.random() * math.pi * 2
        local spd = speed * (0.4 + math.random() * 0.7)
        ctx.particles[#ctx.particles + 1] = {
            x = x,
            y = y,
            vx = math.cos(angle) * spd,
            vy = math.sin(angle) * spd - 40,
            color = color or { 1, 1, 1 },
            life = 0.25 + math.random() * 0.28,
            size = 2 + math.random() * 3,
        }
    end
end

function Effects.spawnSpriteFx(ctx, kind, x, y, duration, scale)
    if not ctx then return end
    ctx.fx = ctx.fx or {}
    ctx.fx[#ctx.fx + 1] = {
        kind = kind,
        x = x,
        y = y,
        t = 0,
        dur = duration or 0.36,
        scale = scale or 1.4,
    }
end

function Effects.spawnLootDrop(ctx, x, y, payload, spawnedAt)
    if not ctx then return end
    ctx.loot[#ctx.loot + 1] = {
        x = x,
        y = y - 16,
        vx = (math.random() - 0.5) * 140,
        vy = -210 - math.random() * 90,
        w = 14,
        h = 14,
        mass = 6,
        drag = 0.0010,
        linearDrag = 0.35,
        gravityScale = 0.75,
        restitution = 0.48,
        onGround = false,
        payload = payload,
        bob = math.random() * 6,
        spawnedAt = spawnedAt or ctx.zoneTime or 0,
    }
end

return Effects
