-- =============================================================================
-- ENEMY SPAWNER
-- Turns a planet's spawn markers and boss marker into live enemy tables,
-- each with distinct physical mass, air drag, gravity scale, and bounciness.
-- =============================================================================

local Random = require("src.core.random")

local EnemySpawner = {}

local function makeStandardEnemy(marker, threatLevel, threatScale, rng)
    local enemy = {
        x = marker.x,
        y = marker.y,
        vx = 0,
        vy = 0,
        kind = marker.kind,
        facing = rng:next() < 0.5 and 1 or -1,
        aiTimer = rng:next() * 1.5,
        shootCd = 0.6 + rng:next() * 1.4,
        patrolDir = rng:next() < 0.5 and 1 or -1,
        burnTimer = 0,
        burnDps = 0,
        slowTimer = 0,
        hitFlash = 0,
        knockbackTimer = 0,
        animTime = rng:next() * 10,
        variant = rng:int(0, 1),
        onGround = false,
    }

    if marker.kind == "raider" then
        enemy.w, enemy.h = 24, 52
        enemy.hp = math.floor(42 * threatScale)
        enemy.dmg = math.floor(11 * threatScale)
        enemy.speed = 118
        enemy.xp = 24 * threatLevel
        enemy.mass = 70
        enemy.drag = 0.0005
        enemy.linearDrag = 0.35
        enemy.gravityScale = 1.0
        enemy.restitution = 0.12
    elseif marker.kind == "stalker" then
        enemy.w, enemy.h = 34, 28
        enemy.hp = math.floor(34 * threatScale)
        enemy.dmg = math.floor(13 * threatScale)
        enemy.speed = 158
        enemy.xp = 20 * threatLevel
        enemy.mass = 45
        enemy.drag = 0.0006
        enemy.linearDrag = 0.30
        enemy.gravityScale = 1.0
        enemy.restitution = 0.18
    else
        -- Lightweight flying drone / wasp (flies far when hit, bounces off walls).
        enemy.w, enemy.h = 30, 24
        enemy.hp = math.floor(28 * threatScale)
        enemy.dmg = math.floor(10 * threatScale)
        enemy.speed = 105
        enemy.flying = true
        enemy.baseY = marker.y - 44
        enemy.xp = 22 * threatLevel
        enemy.mass = 22
        enemy.drag = 0.0012
        enemy.linearDrag = 1.40
        enemy.gravityScale = 0.0
        enemy.restitution = 0.35
    end

    enemy.maxHP = enemy.hp
    return enemy
end

local function makeBossEnemy(bossSpawn, threatLevel, threatScale)
    if bossSpawn.isOmega then
        return {
            x = bossSpawn.x,
            y = bossSpawn.y,
            vx = 0,
            vy = 0,
            w = 68,
            h = 112,
            kind = "boss",
            name = "THE SOVEREIGN ARCHITECT",
            isBoss = true,
            isOmega = true,
            hp = 1650,
            maxHP = 1650,
            dmg = 34,
            speed = 135,
            mass = 650,
            drag = 0.0003,
            linearDrag = 0.50,
            gravityScale = 1.0,
            restitution = 0.0,
            knockbackTimer = 0,
            phase = 1,
            facing = -1,
            aiTimer = 0,
            shootCd = 1.6,
            slamCd = 4.2,
            burnTimer = 0,
            burnDps = 0,
            slowTimer = 0,
            hitFlash = 0,
            animTime = 0,
            xp = 500,
        }
    end

    local guardianHp = math.floor(165 * threatScale)
    return {
        x = bossSpawn.x,
        y = bossSpawn.y,
        vx = 0,
        vy = 0,
        w = 34,
        h = 58,
        kind = "guardian",
        name = "Vault Guardian Mk." .. threatLevel,
        isBoss = true,
        isOmega = false,
        hp = guardianHp,
        maxHP = guardianHp,
        dmg = math.floor(20 * threatScale),
        speed = 112,
        mass = 180,
        drag = 0.0004,
        linearDrag = 0.45,
        gravityScale = 1.0,
        restitution = 0.05,
        knockbackTimer = 0,
        facing = -1,
        aiTimer = 0,
        shootCd = 1.3,
        patrolDir = -1,
        burnTimer = 0,
        burnDps = 0,
        slowTimer = 0,
        hitFlash = 0,
        animTime = 0,
        xp = 95 * threatLevel,
    }
end

function EnemySpawner.populatePlanet(world, node)
    local enemies = {}
    local rng = Random.new((node.planetSeed or 101) + 999)
    local threatScale = 1 + (node.threat - 1) * 0.42

    for _, marker in ipairs(world.spawnMarkers or {}) do
        enemies[#enemies + 1] = makeStandardEnemy(marker, node.threat, threatScale, rng)
    end

    if world.bossSpawn then
        enemies[#enemies + 1] = makeBossEnemy(world.bossSpawn, node.threat, threatScale)
    end

    return enemies
end

return EnemySpawner
