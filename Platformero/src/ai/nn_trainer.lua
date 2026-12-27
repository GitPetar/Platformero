-- =============================================================================
-- SIMPLE GUIDE TO THIS FILE (src/ai/nn_trainer.lua):
--   Think of this file as the GYM where neural creatures practice fighting.
--   1. buildArenaWorld: Builds a brand-new random map every fight (hills, pits,
--      walls, catwalks, physics tiles, floating platforms, random planet level).
--   2. stepBoutTick: Runs 1/30th of a second of a real physics duel (shared by
--      BOTH headless training and the live Watch Lab so they can never disagree).
--   3. computeEpisodeReward: Grades the fight (deal damage & get kills = big +,
--      take damage or die = big -, plus small capped helper nudges that fade to 0
--      once the bot learns to hit reliably).
--   4. runGeneration: Tests 24 twin pairs on 2 balanced L/R maps (96 fights/gen),
--      updates the brain, probes 6 held-out test maps every 10 gens, and saves.
-- =============================================================================
-- DEEP NEURAL AI TRAINER & LIVE WATCH LAB (src/ai/nn_trainer.lua — v0.26.8)
-- 100% Pure LuaJIT OpenAI Evolution Strategies (ES) training on Platformero's
-- real Newtonian physics, procedural randomized arenas, random gear/stats/levels,
-- swept kinetic projectiles, floating platforms, glider, and grapple:
--   - Stage 1: Randomized arenas vs. slower sparring bot
--   - Stage 2: Randomized arenas vs. equal-level ballistic/laser sparring bot
--   - Stage 3: Hall-of-Fame League Self-Play (50% self / 35% HoF / 15% scripted)
-- Patch-Proof S-Tier Reward Architecture:
--   - Combat Core: -100*dmgTaken%, +200*dmgDealt%, +400 kill, adaptive -400->-800 death, -1/s
--   - Competence-Gated Auto-Annealing Shaping (fades 1.0 -> 0.0 as emaDmg -> 75%):
--     * Projectile Closest-Approach Aiming Funnel (capped +15/ep, zero action spam)
--     * PBRS Hunting Potential outside 500px (telescoping, un-hackable, zero bias <500px)
--     * Air + Ground Grid Exploration (+2/new tile, capped +36/ep)
--     * Effective Grapple Displacement (+2/swing >= 128px tethered, capped +12/ep)
-- Modes:
--   - `love . --train` : Maximum-speed headless training with auto-checkpointing
--   - `love . --watch` : Live visual Evolution Lab (SPACE speed, 1/2/3 stage, R reset, S save)
--   - In-game `[F8]`   : Toggle loaded trained neural weights on campaign Raiders/Guards
-- =============================================================================

local Constants = require("src.config.constants")
local Formulas = require("src.config.formulas")
local Tiles = require("src.config.tiles")
local Factions = require("src.config.factions")
local Random = require("src.core.random")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local FloatingPlatforms = require("src.world.floating_platforms")
local CreatureMod = require("src.entities.creature")
local ItemFactory = require("src.items.item_factory")
local AIPerception = require("src.entities.ai_perception")
local AIBrain = require("src.entities.ai_brain")
local AIController = require("src.entities.ai_controller")
local NNEngine = require("src.ai.nn_engine")
local NNSensors = require("src.ai.nn_sensors")

local NNTrainer = {}

-- Loaded policy used during live campaign play when toggled via [F8]
NNTrainer.campaignWeights = nil
NNTrainer.campaignMeta = nil
NNTrainer.campaignEnabled = false

function NNTrainer.reloadCampaignPolicy()
    local w, meta = NNEngine.loadCheckpoint()
    if w then
        NNTrainer.campaignWeights = w
        NNTrainer.campaignMeta = meta or { gen = 0, stage = 1 }
        return true, NNTrainer.campaignMeta
    end
    return false, nil
end

-- =============================================================================
-- DOMAIN-RANDOMIZED PROCEDURAL ARENA GENERATOR (DETERMINISTIC PER EPISODE SEED)
-- Both antithetic (+eps / -eps) ES rollouts share the exact same seed so every
-- agent adapts to randomized terrain, hazards, physics tiles, and planet levels.
-- =============================================================================
function NNTrainer.buildArenaWorld(seed, forceSide)
    local rng = Random.new(seed or 1337)
    local W, H = 56, 26
    local tilePx = Constants.TILE_SIZE
    local planetLevel = rng:int(1, 15)
    local world = {
        W = W,
        H = H,
        TILE = tilePx,
        planetLevel = planetLevel,
        tiles = WorldGrid.newByteGrid(W, H),
        bg = WorldGrid.newByteGrid(W, H),
        floatingPlatforms = {},
        node = { threat = planetLevel },
    }

    -- Solid bedrock + side boundary walls
    for tx = 0, W - 1 do
        WorldGrid.setTile(world, tx, H - 1, Tiles.ID.ROCK)
        WorldGrid.setTile(world, tx, H - 2, Tiles.ID.ROCK)
    end
    for ty = 0, H - 1 do
        WorldGrid.setTile(world, 0, ty, Tiles.ID.ROCK)
        WorldGrid.setTile(world, 1, ty, Tiles.ID.ROCK)
        WorldGrid.setTile(world, W - 2, ty, Tiles.ID.ROCK)
        WorldGrid.setTile(world, W - 1, ty, Tiles.ID.ROCK)
    end

    -- Procedural hills & valleys surface profile
    local baseSurf = rng:int(18, 20)
    local amp1 = rng:next() * 2.4
    local amp2 = rng:next() * 1.4
    local phase1 = rng:next() * math.pi * 2
    local phase2 = rng:next() * math.pi * 2
    local freq1 = 0.12 + rng:next() * 0.14
    local freq2 = 0.25 + rng:next() * 0.18
    local surfaceY = {}
    for tx = 2, W - 3 do
        local sy = math.floor(baseSurf + math.sin(tx * freq1 + phase1) * amp1 + math.cos(tx * freq2 + phase2) * amp2 + 0.5)
        sy = math.max(14, math.min(H - 5, sy))
        surfaceY[tx] = sy
        WorldGrid.setTile(world, tx, sy, Tiles.ID.TURF)
        for ty = sy + 1, H - 3 do
            WorldGrid.setTile(world, tx, ty, Tiles.ID.DIRT)
        end
    end

    -- Optional 1-2 jumpable hazard pits in the middle region
    local pitCount = rng:int(1, 2)
    for _ = 1, pitCount do
        local px = rng:int(14, W - 16)
        local pw = rng:int(2, 3)
        for tx = px, math.min(W - 4, px + pw - 1) do
            local sy = surfaceY[tx]
            for ty = sy, H - 4 do
                WorldGrid.setTile(world, tx, ty, Tiles.ID.EMPTY)
            end
            WorldGrid.setTile(world, tx, H - 3, Tiles.ID.HAZARD)
            surfaceY[tx] = H - 3
        end
    end

    -- Random cover pillars & low walls
    local pillarCount = rng:int(1, 3)
    for _ = 1, pillarCount do
        local px = rng:int(10, W - 12)
        local ph = rng:int(2, 4)
        local sy = surfaceY[px]
        if sy < H - 3 then
            for dy = 1, ph do
                if sy - dy > 4 then
                    WorldGrid.setTile(world, px, sy - dy, Tiles.ID.ROCK)
                end
            end
        end
    end

    -- Random elevated catwalk bridges & optional giant tree + grapple anchor
    local bridgeCount = rng:int(1, 3)
    for _ = 1, bridgeCount do
        local bx = rng:int(8, W - 18)
        local bw = rng:int(5, 10)
        local by = rng:int(9, 14)
        for tx = bx, math.min(W - 4, bx + bw - 1) do
            WorldGrid.setTile(world, tx, by, Tiles.ID.CATWALK)
        end
        if rng:next() < 0.5 then
            WorldGrid.setTile(world, math.floor(bx + bw * 0.5), math.max(4, by - 3), Tiles.ID.GRAPPLE_BG)
        end
    end
    if rng:next() < 0.65 then
        local treeX = rng:int(10, W - 10)
        local sy = surfaceY[treeX]
        if sy < H - 3 then
            local topY = math.max(6, sy - rng:int(6, 9))
            for ty = topY, sy - 1 do
                WorldGrid.setTile(world, treeX, ty, Tiles.ID.TREE_TRUNK)
            end
            for tx = math.max(3, treeX - 2), math.min(W - 4, treeX + 2) do
                WorldGrid.setTile(world, tx, topY, Tiles.ID.CATWALK)
            end
        end
    end

    -- Random special physics tiles (bounce / ice / slime / gravity push-pull)
    local physPool = { Tiles.ID.BOUNCY_WALL, Tiles.ID.ICE, Tiles.ID.MAG_RAIL, Tiles.ID.GRAV_PULL_WALL, Tiles.ID.GRAV_PUSH_WALL, Tiles.ID.BRITTLE_ROCK }
    local physCount = rng:int(1, 3)
    for _ = 1, physCount do
        local px = rng:int(6, W - 8)
        local sy = surfaceY[px]
        if sy < H - 3 then
            local tid = rng:pick(physPool)
            for tx = px, math.min(W - 4, px + rng:int(1, 3)) do
                if surfaceY[tx] == sy then
                    WorldGrid.setTile(world, tx, sy, tid)
                end
            end
        end
    end

    -- 1-2 real-physics floating platforms
    local platCount = rng:int(1, 2)
    for pIdx = 1, platCount do
        local plx = rng:int(12, W - 14) * tilePx
        local ply = rng:int(8, 13) * tilePx
        world.floatingPlatforms[pIdx] = FloatingPlatforms.new({
            x = plx, y = ply, w = Constants.FLOAT_PLAT_WIDTH, h = Constants.FLOAT_PLAT_HEIGHT,
        })
    end

    -- Pick two guaranteed-safe solid ground spawn points separated by 10..26 tiles (320..832 px)
    local function findSafeSpawnX(minTx, maxTx)
        for _ = 1, 20 do
            local tx = rng:int(minTx, maxTx)
            local sy = surfaceY[tx]
            if sy and sy < H - 3
                and not WorldGrid.isSolid(world, tx, sy - 1)
                and not WorldGrid.isSolid(world, tx, sy - 2) then
                return tx * tilePx + tilePx * 0.5, sy * tilePx
            end
        end
        local fallbackTx = math.floor((minTx + maxTx) * 0.5)
        return fallbackTx * tilePx + tilePx * 0.5, (surfaceY[fallbackTx] or 18) * tilePx
    end

    local ax, ay = findSafeSpawnX(4, 18)
    local bx, by = findSafeSpawnX(24, W - 6)
    local swapSides = (forceSide == -1) or (forceSide == nil and rng:next() < 0.5)
    if swapSides then
        ax, ay, bx, by = bx, by, ax, ay
    end
    world.spawnA = { x = ax, y = ay }
    world.spawnB = { x = bx, y = by }
    return world
end

local function randomStatTokens(level, rng)
    local stats = { vit = 0, bat = 0, str = 0, acc = 0 }
    local keys = { "vit", "bat", "str", "acc" }
    for _ = 1, math.max(0, (level or 1) - 1) do
        local k = rng:pick(keys)
        stats[k] = stats[k] + 1
    end
    return stats
end

local function spawnArenaFighter(world, x, y, faction, seed, withGear)
    local rng = Random.new(seed or 99)
    local level = (world and world.planetLevel) or 1
    local fighter = CreatureMod.GearedCreature.new({
        x = x, y = y, vx = 0, vy = 0, w = 24, h = Constants.HUMANOID_STANDING_HEIGHT,
        standingHeight = Constants.HUMANOID_STANDING_HEIGHT,
        tags = { canCrouch = true },
        level = level,
        stats = randomStatTokens(level, rng),
        faction = faction,
        baseHP = Constants.HP_BASE,
        baseMass = Constants.MASS_BASE,
        brain = AIBrain.new("raider"),
    })
    local wpnSub = (rng:next() < 0.5) and "gun" or "laser"
    fighter.weapon = ItemFactory.makeWeapon(rng:int(1, 999999), 1, 1.0, false, "ranged", wpnSub, level)
    if rng:next() < 0.85 then
        fighter.armor = ItemFactory.makeArmor(rng:int(1, 999999), 1, 1.0, nil, level)
    end
    if withGear then
        -- Respect Jetpack pause: randomize glider + grapple hook
        if rng:next() < 0.5 then
            fighter.pack = ItemFactory.makePack(rng:int(1, 999999), 1, 1.0, false, "glider", level)
        end
        if rng:next() < 0.5 then
            fighter.grapple = ItemFactory.makeGrappleHook(rng:int(1, 999999), 1, 1.0, false, "cable", level)
        end
    end
    fighter:recalculateStats()
    fighter.hp = fighter.maxHP
    fighter.energy = fighter.maxEnergy
    fighter.onGround = true
    fighter.facing = (faction == Factions.ID.HOSTILE) and 1 or -1
    fighter.aimAngle = fighter.facing == 1 and 0 or math.pi
    fighter.shootCd = 0
    fighter.windupTimer = 0
    fighter.windupTotal = 0
    fighter.damageDealt = 0
    fighter.damageTaken = 0
    return fighter
end

local function fireArenaShot(ctx, shooter, aimAngle)
    local wpn = shooter.weapon
    if not wpn then return false end
    local cost = wpn.energy or Constants.WEAPON_CHARGE_PER_SEC
    if not shooter:spendEnergy(cost, 0) then
        return false
    end
    local isLaser = (wpn.sub == "laser")
    local pellets = math.max(1, wpn.pellets or 1)
    local projMass = wpn.projMass or (isLaser and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
    local shotDmg = wpn.energyPerShot or (cost * Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
    local totalShotKE = shotDmg / Constants.DAMAGE_PER_JOULE
    local braceImpulse = shooter:computeGroundBraceImpulse()
    local launchSpeed, recoilJx, recoilJy = Formulas.solveShotRecoilAndSpeed(
        totalShotKE, pellets * projMass, Physics.getMass(shooter), aimAngle, shooter.onGround, braceImpulse
    )
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    local muzzleX = WorldGrid.wrapPixelX(shooter.x + dirX * 22)
    local muzzleY = shooter.y + AIController.shoulderOffsetY(shooter) + dirY * 18
    local inherit = Constants.PROJECTILE_INHERIT_VELOCITY
    local spread = wpn.spread or 0
    for k = 1, pellets do
        local ang = aimAngle + (pellets > 1 and ((k - (pellets + 1) * 0.5) * math.max(0.04, spread)) or 0)
        local cDirX, cDirY = math.cos(ang), math.sin(ang)
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = muzzleX, y = muzzleY,
            vx = (shooter.vx or 0) * inherit + cDirX * launchSpeed,
            vy = (shooter.vy or 0) * inherit + cDirY * launchSpeed,
            owner = shooter,
            faction = Factions.get(shooter),
            projectileType = isLaser and "energy" or "ballistic",
            dmg = shotDmg / pellets,
            pen = shooter.penetration or (Constants.PENETRATION_BASE + (wpn.penetration or 0)),
            projMass = projMass,
            grav = isLaser and 0 or Constants.GRAVITY,
            drag = isLaser and Constants.LASER_DRAG_COEFF or Constants.BALLISTIC_DRAG_COEFF,
            r = isLaser and 3.5 or 4.0,
            life = Constants.PROJECTILE_MAX_LIFE,
            pelletCount = pellets,
            minOppDist = math.huge,
            color = (Factions.get(shooter) == Factions.ID.HOSTILE) and { 1.0, 0.35, 0.25 } or { 0.35, 0.96, 1.0 },
        }
    end
    if recoilJx ~= 0 or recoilJy ~= 0 then
        shooter:applyRecoilImpulse(recoilJx, recoilJy)
    end
    return true
end

-- Exact real-game projectile step: swept sub-stepping (zero tunneling),
-- mass-aware quadratic drag, gravity, min-speed despawn, and kinetic impact damage.
local function stepArenaProjectiles(world, ctx, fighters, dt)
    local tilePx = world.TILE or Constants.TILE_SIZE
    local minSpeed = Constants.PROJECTILE_MIN_SPEED
    for i = #ctx.projectiles, 1, -1 do
        local p = ctx.projectiles[i]
        p.life = p.life - dt
        p.vy = p.vy + (p.grav or 0) * dt
        local quadDrag = p.drag or 0
        local speed = math.sqrt(p.vx * p.vx + p.vy * p.vy)
        if quadDrag > 0 and speed > 0 then
            local baseProjMass = (p.grav == 0) and Constants.LASER_MASS or Constants.BALLISTIC_MASS
            local dragMassScale = baseProjMass / math.max(0.1, p.projMass or baseProjMass)
            local damping = 1 / (1 + (quadDrag * speed * dragMassScale) * dt)
            p.vx = p.vx * damping
            p.vy = p.vy * damping
            speed = speed * damping
        end

        local hit = (p.life <= 0 or speed ~= speed or speed <= minSpeed)
        local hitTarget = false
        if not hit then
            local dist = speed * dt
            local steps = math.min(8, math.max(1, math.ceil(dist / 12)))
            local subDx = (p.vx * dt) / steps
            local subDy = (p.vy * dt) / steps
            for _ = 1, steps do
                p.x = WorldGrid.wrapPixelX(p.x + subDx)
                p.y = p.y + subDy
                if WorldGrid.isSolid(world, math.floor(p.x / tilePx), math.floor(p.y / tilePx)) then
                    hit = true
                    break
                end
                for fIdx = 1, #fighters do
                    local f = fighters[fIdx]
                    if (f.hp or 0) > 0 and Factions.canDamage(p, f) then
                        local fDx = WorldGrid.shortestHorizontalDistance(p.x, f.x)
                        local fDy = p.y - (f.y - (f.h or 52) * 0.5)
                        local fDist = math.sqrt(fDx * fDx + fDy * fDy)
                        if fDist < (p.minOppDist or math.huge) then
                            p.minOppDist = fDist
                        end
                        local halfW = (f.w or 24) * 0.5 + (p.r or 4)
                        if math.abs(fDx) <= halfW
                            and p.y >= (f.y - f.h - 4) and p.y <= (f.y + 4) then
                            local relVx = p.vx - (f.vx or 0)
                            local relVy = p.vy - (f.vy or 0)
                            local relSpeed = math.sqrt(relVx * relVx + relVy * relVy)
                            local impactDmg = Physics.projectileEnergyFromSpeed(relSpeed, p.projMass)
                            local applied = f:takeDamage(impactDmg, p.pen, p.vx, p.vy, p.projMass)
                            if p.owner then p.owner.damageDealt = (p.owner.damageDealt or 0) + applied end
                            f.damageTaken = (f.damageTaken or 0) + applied
                            hit = true
                            hitTarget = true
                            break
                        end
                    end
                end
                if hit then break end
            end
        end
        if hit then
            -- Closest-approach aiming funnel on missed shots (divided by pellet count so shotguns can't exploit)
            if not hitTarget and p.owner and (p.minOppDist or math.huge) < Constants.NN_CLOSE_MISS_RADIUS then
                local prox = 1.0 - (p.minOppDist / Constants.NN_CLOSE_MISS_RADIUS)
                local bonus = (Constants.NN_REWARD_CLOSE_MISS_MAX / math.max(1, p.pelletCount or 1)) * prox
                p.owner.closeMissRaw = (p.owner.closeMissRaw or 0) + bonus
            end
            table.remove(ctx.projectiles, i)
        end
    end
end

-- Executes a single creature tick using its FFI recurrent neural brain (at ~12.5 Hz decision rate).
-- Campaign callers pass `{ skipTimers = true, skipDamage = true }` since CreatureAI handles timers/VFX/damage.
function NNTrainer.stepActorWithNN(world, actor, ctx, target, hasLOS, dx, dy, dist, nnBrain, dt, opts)
    nnBrain.decisionTimer = (nnBrain.decisionTimer or 0) - dt
    if nnBrain.decisionTimer <= 0 or not actor._lastNNCmd then
        nnBrain.decisionTimer = Constants.NN_DECISION_INTERVAL
        NNSensors.encode(world, actor, ctx, target, hasLOS, dx, dy, dist, nnBrain)
        local out = NNEngine.forward(nnBrain)
        local cmd = AIController.newCommand()
        NNSensors.decodeToCommand(actor, out, cmd)
        actor._lastNNCmd = cmd
    end
    local cmd = actor._lastNNCmd
    if not (opts and opts.skipTimers) then
        actor:tickTimers(dt)
    end
    actor.aimAngle = cmd.aimAngle
    local contact = AIController.executeGround(world, actor, cmd, dt, 1.0, Constants.CREATURE_GROUND_ACCEL)
    if not (opts and opts.skipDamage) then
        local actorMass = Physics.getMass(actor)
        local actorCushion = actor:getCollisionCushionSpeed()
        if contact.hitWall and math.abs(contact.impactVx) > 0 then
            local rawWall = Physics.computeImpactDamage(actorMass, Constants.TILE_WALL_MASS, contact.impactVx, actorCushion, contact.wallRestitution)
            if rawWall > 0 then
                actor.damageTaken = (actor.damageTaken or 0) + actor:takeCollisionDamage(rawWall)
            end
        end
        if contact.impactVy > 0 then
            local rawFall = Physics.computeImpactDamage(actorMass, Constants.TILE_WALL_MASS, contact.impactVy, actorCushion, contact.floorRestitution)
            if rawFall > 0 then
                actor.damageTaken = (actor.damageTaken or 0) + actor:takeCollisionDamage(rawFall)
            end
        end
        if contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
            local rawCeil = Physics.computeImpactDamage(actorMass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
            if rawCeil > 0 then
                actor.damageTaken = (actor.damageTaken or 0) + actor:takeCollisionDamage(rawCeil)
            end
        end
        -- Universal hazard contact (identical to Player, Enemies, and Guards)
        if contact.touchedHazard then
            local hazardDamage = actor:applyHazardContact(world, contact)
            actor.damageTaken = (actor.damageTaken or 0) + hazardDamage
        end
    end
    return cmd, contact
end

-- Realistic sparring bot for Stages 1 & 2 (uses real weapon ballistics, gravity, collisions & hazards).
local function stepSparringBot(world, bot, ctx, target, hasLOS, dx, dy, dist, dt, fireRateMult, moveSpeedScale, aimJitterRad)
    bot:tickTimers(dt)
    local oppCmd = AIController.newCommand()
    if math.abs(dx) > Constants.NN_BOT_MAX_RANGE then
        oppCmd.moveDir = dx > 0 and 1 or -1
    elseif math.abs(dx) < Constants.NN_BOT_MIN_RANGE then
        oppCmd.moveDir = dx > 0 and -1 or 1
    else
        oppCmd.moveDir = 0
    end
    oppCmd.speedScale = moveSpeedScale or 1.0
    local contact = AIController.executeGround(world, bot, oppCmd, dt, moveSpeedScale or 1.0, Constants.CREATURE_GROUND_ACCEL)
    local botMass = Physics.getMass(bot)
    local botCushion = bot:getCollisionCushionSpeed()
    if contact.hitWall and math.abs(contact.impactVx) > 0 then
        local rawWall = Physics.computeImpactDamage(botMass, Constants.TILE_WALL_MASS, contact.impactVx, botCushion, contact.wallRestitution)
        if rawWall > 0 then bot.damageTaken = (bot.damageTaken or 0) + bot:takeCollisionDamage(rawWall) end
    end
    if contact.impactVy > 0 then
        local rawFall = Physics.computeImpactDamage(botMass, Constants.TILE_WALL_MASS, contact.impactVy, botCushion, contact.floorRestitution)
        if rawFall > 0 then bot.damageTaken = (bot.damageTaken or 0) + bot:takeCollisionDamage(rawFall) end
    end
    if contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
        local rawCeil = Physics.computeImpactDamage(botMass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
        if rawCeil > 0 then bot.damageTaken = (bot.damageTaken or 0) + bot:takeCollisionDamage(rawCeil) end
    end
    if contact.touchedHazard then
        bot.damageTaken = (bot.damageTaken or 0) + bot:applyHazardContact(world, contact)
    end

    local wpn = bot.weapon
    local isLaser = wpn and (wpn.sub == "laser")
    local projMass = (wpn and wpn.projMass) or (isLaser and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
    local shotDmg = (wpn and wpn.energyPerShot) or Constants.WEAPON_RAW_DPS_BASE
    local launchSpeed = Physics.projectileSpeedFromEnergy(shotDmg / math.max(1, (wpn and wpn.pellets) or 1), projMass)
    local grav = isLaser and 0 or Constants.GRAVITY
    local baseAim = AIPerception.solveAimAngle(bot.x, bot.y + AIController.shoulderOffsetY(bot), target, launchSpeed, grav)
    local jitter = aimJitterRad or 0
    if jitter > 0 then
        bot._shotIdx = (bot._shotIdx or 0)
        -- Deterministic smooth sinusoidal aim sway so CRN pairs see identical opponent trajectories
        local sway = math.sin((bot._shotIdx * 1.7 + (bot.x or 0) * 0.013) * 2.1) * jitter
        bot.aimAngle = baseAim + sway
    else
        bot.aimAngle = baseAim
    end
    local onScreen = math.abs(dx) <= Constants.NN_SIGHT_HALF_W and math.abs(dy) <= Constants.NN_SIGHT_HALF_H
    local fireRate = ((wpn and wpn.rate) or Constants.TARGET_HIT_INTERVAL) * (fireRateMult or 1.0)
    AIController.updateWeaponWindup(bot, onScreen and hasLOS, dt, fireRate, function()
        bot._shotIdx = (bot._shotIdx or 0) + 1
        return fireArenaShot(ctx, bot, bot.aimAngle)
    end)
end

-- =============================================================================
-- S-TIER PATCH-PROOF REWARD ARCHITECTURE (v0.26.4)
-- 1. Permanent Combat Core: -100*dmgTaken%, +200*dmgDealt%, +400 kill, -1/s,
--    plus adaptive death penalty (-400 early -> -800 once win rate >= 65%).
-- 2. Competence-Gated Auto-Annealing Shaping (scales 1.0 -> 0.0 as emaDmg -> 75%,
--    and automatically wakes back up if a future patch temporarily hurts accuracy):
--    - Projectile Closest-Approach Aiming Funnel (capped +15/ep, zero spam)
--    - PBRS Hunting Potential outside 500px (telescoping, un-hackable, 0 bias <500px)
--    - Air + Ground Grid Exploration (+2/new tile, capped +36/ep)
--    - Effective Grapple Displacement (+2/swing >= 128px while tethered, capped +12/ep)
-- =============================================================================
function NNTrainer.getShapingScale(emaDmgFrac)
    local fadeAt = math.max(0.05, Constants.NN_SHAPING_FADE_DMG or 0.75)
    local raw = 1.0 - ((emaDmgFrac or 0) / fadeAt)
    if raw < 0 then return 0 elseif raw > 1 then return 1 else return raw end
end

function NNTrainer.getAdaptiveDeathPenalty(emaWinRate)
    local early = Constants.NN_REWARD_DEATH_EARLY or -400
    local full = Constants.NN_REWARD_DEATH or -800
    local wStart = Constants.NN_DEATH_SCALE_WIN_START or 0.25
    local wEnd = Constants.NN_DEATH_SCALE_WIN_END or 0.65
    local w = emaWinRate or 0
    if w <= wStart then return early end
    if w >= wEnd then return full end
    local t = (w - wStart) / math.max(0.01, wEnd - wStart)
    return early + (full - early) * t
end

function NNTrainer.initEpisodeTracking(agent, opponent)
    local dx = WorldGrid.shortestHorizontalDistance(opponent.x or 0, agent.x or 0)
    local dy = ((opponent.y or 0) - (opponent.h or 52) * 0.5) - ((agent.y or 0) - (agent.h or 52) * 0.5)
    local initDist = math.sqrt(dx * dx + dy * dy)
    agent.tilesVisitedCount = 0
    agent.shotsFiredCount = 0
    agent.effectiveGrapples = 0
    agent.closeMissRaw = 0
    agent.huntStartDist = initDist
    agent.huntEndDist = initDist
    agent._wasTethered = false
    agent._tetherStartX = agent.x or 0
    agent._tetherStartY = agent.y or 0
    agent._tetherCredited = false
    return {}
end

function NNTrainer.stepEpisodeTracking(world, agent, opponent, visitedTiles)
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    -- 1. Air + ground unique tile exploration
    local tx = math.floor((agent.x or 0) / tilePx)
    local ty = math.floor(((agent.y or 0) - 8) / tilePx)
    local tKey = ty * 1024 + tx
    if not visitedTiles[tKey] then
        visitedTiles[tKey] = true
        agent.tilesVisitedCount = (agent.tilesVisitedCount or 0) + 1
    end

    -- 2. Effective grapple swing tracking (must displace >= NN_GRAPPLE_MIN_DISP_PX while tethered)
    local isTethered = (agent.tether ~= nil)
    if isTethered and not agent._wasTethered then
        agent._tetherStartX = agent.x or 0
        agent._tetherStartY = agent.y or 0
        agent._tetherCredited = false
    elseif isTethered and not agent._tetherCredited then
        local gdx = WorldGrid.shortestHorizontalDistance(agent.x or 0, agent._tetherStartX or 0)
        local gdy = (agent.y or 0) - (agent._tetherStartY or 0)
        local gDisp = math.sqrt(gdx * gdx + gdy * gdy)
        if gDisp >= (Constants.NN_GRAPPLE_MIN_DISP_PX or 128) then
            agent.effectiveGrapples = (agent.effectiveGrapples or 0) + 1
            agent._tetherCredited = true
        end
    end
    agent._wasTethered = isTethered

    -- 3. Live distance for telescoping PBRS hunting potential
    if (opponent.hp or 0) <= 0 then
        -- Never penalize long-range kills for not walking closer
        agent.huntEndDist = math.min(agent.huntStartDist or 0, Constants.NN_HUNT_RANGE_PX or 500)
    else
        local dx = WorldGrid.shortestHorizontalDistance(opponent.x or 0, agent.x or 0)
        local dy = ((opponent.y or 0) - (opponent.h or 52) * 0.5) - ((agent.y or 0) - (agent.h or 52) * 0.5)
        agent.huntEndDist = math.sqrt(dx * dx + dy * dy)
    end
end

function NNTrainer.computeEpisodeReward(agent, opponent, elapsedSec, rewardOpts)
    local dmgTakenFrac = (agent.damageTaken or 0) / math.max(1, agent.maxHP or Constants.HP_BASE)
    local dmgDealtFrac = (agent.damageDealt or 0) / math.max(1, opponent.maxHP or Constants.HP_BASE)
    local shapingScale = (rewardOpts and rewardOpts.shapingScale ~= nil) and rewardOpts.shapingScale or 1.0
    local deathPenalty = (rewardOpts and rewardOpts.deathPenalty ~= nil) and rewardOpts.deathPenalty or Constants.NN_REWARD_DEATH_EARLY

    -- Layer 1: Permanent Dominant Combat Core
    local reward = dmgTakenFrac * Constants.NN_REWARD_DAMAGE_TAKEN_PER_MAX_HP
        + dmgDealtFrac * Constants.NN_REWARD_DAMAGE_DEALT_PER_MAX_HP
        + (elapsedSec or 0) * Constants.NN_REWARD_TIME_PER_SEC
    -- Only award kill credit if the agent actually damaged the opponent (>= 5% maxHP);
    -- prevents noisy +400 freebies when a sparring bot walks into a hazard pit untouched.
    if (opponent.hp or 0) <= 0 and dmgDealtFrac >= Constants.NN_MIN_KILL_DMG_FRAC then
        reward = reward + Constants.NN_REWARD_KILL
    end
    if (agent.hp or 0) <= 0 then
        reward = reward + deathPenalty
    end

    -- Layer 2: Bounded, Competence-Gated Auto-Annealing Shaping
    if shapingScale > 0 then
        local tileBonus = math.min(Constants.NN_REWARD_NEW_TILE_CAP, (agent.tilesVisitedCount or 0) * Constants.NN_REWARD_NEW_TILE)
        local grappleBonus = math.min(Constants.NN_REWARD_GRAPPLE_CAP, (agent.effectiveGrapples or 0) * Constants.NN_REWARD_GRAPPLE_SWING)
        local closeMissBonus = math.min(Constants.NN_REWARD_CLOSE_MISS_CAP, agent.closeMissRaw or 0)

        -- Telescoping Potential-Based Hunting (only outside NN_HUNT_RANGE_PX; 0 bias inside combat range)
        local huntBonus = 0
        if agent.huntStartDist ~= nil and agent.huntEndDist ~= nil then
            local rangePx = Constants.NN_HUNT_RANGE_PX or 500
            local phiStart = -math.max(0, agent.huntStartDist - rangePx) / 100.0
            local phiEnd = -math.max(0, agent.huntEndDist - rangePx) / 100.0
            huntBonus = (phiEnd - phiStart) * (Constants.NN_REWARD_HUNT_PER_100PX or 4.0)
            local hCap = Constants.NN_REWARD_HUNT_CAP or 20.0
            if huntBonus > hCap then huntBonus = hCap elseif huntBonus < -hCap then huntBonus = -hCap end
        end

        reward = reward + shapingScale * (tileBonus + grappleBonus + closeMissBonus + huntBonus)
    end
    return reward
end

-- Reusable zero-allocation FFI scratch brains for headless ES rollouts
local _evalAgentBrain = nil
local _evalOppBrain = nil

-- Steps 1 fixed physics tick of an arena duel. Shared by headless training AND Watch Lab
-- so both modes run bit-for-bit identical physics, timers (1.0x Charge regen), and tracking.
function NNTrainer.stepBoutTick(world, ctx, fighters, agent, opponent, agentNN, oppNN, stage, visitedTiles, dt)
    FloatingPlatforms.updateAll(world, dt)

    local dx = WorldGrid.shortestHorizontalDistance(opponent.x, agent.x)
    local dy = (opponent.y - opponent.h * 0.5) - (agent.y - agent.h * 0.5)
    local dist = math.sqrt(dx * dx + dy * dy)
    local hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, opponent.x, opponent.y - opponent.h * 0.5)

    -- Note: stepActorWithNN / stepSparringBot already call actor:tickTimers(dt) -> tickEnergy(dt) once.
    local cmd = NNTrainer.stepActorWithNN(world, agent, ctx, opponent, hasLOS, dx, dy, dist, agentNN, dt)
    local rate = (agent.weapon and agent.weapon.rate) or Constants.TARGET_HIT_INTERVAL
    AIController.updateWeaponWindup(agent, cmd.fire, dt, rate, function()
        local fired = fireArenaShot(ctx, agent, agent.aimAngle)
        if fired then
            agent.shotsFiredCount = (agent.shotsFiredCount or 0) + 1
        end
        return fired
    end)

    if stage == 1 then
        stepSparringBot(world, opponent, ctx, agent, hasLOS, -dx, -dy, dist, dt,
            Constants.NN_STAGE1_BOT_FIRE_MULT, Constants.NN_STAGE1_BOT_SPEED, Constants.NN_STAGE1_BOT_JITTER)
    elseif stage == 2 or not oppNN then
        stepSparringBot(world, opponent, ctx, agent, hasLOS, -dx, -dy, dist, dt,
            Constants.NN_STAGE2_BOT_FIRE_MULT, Constants.NN_STAGE2_BOT_SPEED, Constants.NN_STAGE2_BOT_JITTER)
    else
        local oCmd = NNTrainer.stepActorWithNN(world, opponent, ctx, agent, hasLOS, -dx, -dy, dist, oppNN, dt)
        local oRate = (opponent.weapon and opponent.weapon.rate) or Constants.TARGET_HIT_INTERVAL
        AIController.updateWeaponWindup(opponent, oCmd.fire, dt, oRate, function()
            return fireArenaShot(ctx, opponent, opponent.aimAngle)
        end)
    end

    stepArenaProjectiles(world, ctx, fighters, dt)
    NNTrainer.stepEpisodeTracking(world, agent, opponent, visitedTiles)
end

-- Runs one deterministic domain-randomized episode and returns (scalarFitness, metrics).
function NNTrainer.evaluateCandidate(weights, stage, episodeSeed, opponentWeights, rewardOpts, forceSide)
    local world = NNTrainer.buildArenaWorld(episodeSeed, forceSide)
    local ctx = { world = world, projectiles = {}, enemies = {}, guards = {} }

    local agent = spawnArenaFighter(world, world.spawnA.x, world.spawnA.y, Factions.ID.HOSTILE, episodeSeed + 101, true)
    if not _evalAgentBrain then _evalAgentBrain = NNEngine.newBrain(weights) end
    _evalAgentBrain.weights = weights
    NNEngine.resetBrain(_evalAgentBrain)
    local agentNN = _evalAgentBrain

    local opponent = spawnArenaFighter(world, world.spawnB.x, world.spawnB.y, Factions.ID.CORPORATE, episodeSeed + 207, true)
    local oppNN = nil
    if stage >= 3 and opponentWeights then
        if not _evalOppBrain then _evalOppBrain = NNEngine.newBrain(opponentWeights) end
        _evalOppBrain.weights = opponentWeights
        NNEngine.resetBrain(_evalOppBrain)
        oppNN = _evalOppBrain
    end

    local fighters = { agent, opponent }
    local dt = Constants.NN_SIM_DT
    local maxSteps = math.floor(Constants.NN_EPISODE_SECONDS / dt)
    local elapsedSec = 0
    local visitedTiles = NNTrainer.initEpisodeTracking(agent, opponent)

    for _ = 1, maxSteps do
        if agent.hp <= 0 or opponent.hp <= 0 then
            break
        end
        elapsedSec = elapsedSec + dt
        NNTrainer.stepBoutTick(world, ctx, fighters, agent, opponent, agentNN, oppNN, stage, visitedTiles, dt)
    end

    local reward = NNTrainer.computeEpisodeReward(agent, opponent, elapsedSec, rewardOpts)
    local dmgDealtFrac = (agent.damageDealt or 0) / math.max(1, opponent.maxHP or Constants.HP_BASE)
    local metrics = {
        dmgDealtFrac = dmgDealtFrac,
        won = ((opponent.hp or 0) <= 0 and dmgDealtFrac >= Constants.NN_MIN_KILL_DMG_FRAC) and 1 or 0,
        died = ((agent.hp or 0) <= 0) and 1 or 0,
    }
    return reward, metrics
end

-- Picks deterministic CRN opponent for Stage 3 League Self-Play:
--   Arena 0: Latest self (50% of rollouts)
--   Arena 1: 70% random past Hall-of-Fame checkpoint (35% total) / 30% full scripted bot (15% total)
local function selectLeagueOpponent(opt, arenaIdx)
    if opt.stage < 3 then
        return opt.stage, nil
    end
    if arenaIdx == 0 then
        return 3, opt.mean
    end
    local slot = (opt.gen * 7 + arenaIdx * 13) % 10
    if slot < 3 then
        return 2, nil -- 30% of Arena 1 (= 15% total) vs full scripted bot to prevent forgetting
    end
    local hof = opt.hallOfFame
    local hIdx = ((opt.gen * 5 + arenaIdx) % #hof) + 1
    return 3, hof[hIdx]
end

-- Evaluates `opt.mean` on 6 fixed held-out arenas (3 L->R, 3 R->L) for unbiased generalization tracking.
function NNTrainer.evaluateValidation(opt)
    local rOpts = {
        shapingScale = NNTrainer.getShapingScale(opt.emaDmgFrac or 0),
        deathPenalty = NNTrainer.getAdaptiveDeathPenalty(opt.emaWinRate or 0),
    }
    local evalStage = math.min(2, opt.stage or 1)
    local sumFit, sumDmg, sumWin = 0, 0, 0
    local nVal = Constants.NN_VAL_ARENAS
    for i = 1, nVal do
        local side = (i % 2 == 1) and 1 or -1
        local f, m = NNTrainer.evaluateCandidate(opt.mean, evalStage, 90000 + i * 7919, nil, rOpts, side)
        sumFit = sumFit + f
        sumDmg = sumDmg + m.dmgDealtFrac
        sumWin = sumWin + m.won
    end
    return sumFit / nVal, sumDmg / nVal, sumWin / nVal
end

-- Runs one full OpenAI ES generation (antithetic pairs + AdamW update + auto-annealing + curriculum + save).
function NNTrainer.runGeneration(opt)
    local numPairs = Constants.NN_ES_PAIRS
    local results = {}
    local evalArenas = math.max(1, Constants.NN_EVAL_ARENAS or 1)
    local baseArenaSeed = opt.gen * 97 + 13

    local rewardOpts = {
        shapingScale = NNTrainer.getShapingScale(opt.emaDmgFrac or 0),
        deathPenalty = NNTrainer.getAdaptiveDeathPenalty(opt.emaWinRate or 0),
    }

    -- Pre-select CRN opponent per arena so all antithetic pairs share identical arenas & opponents
    local arenaStage, arenaOpp = {}, {}
    for a = 0, evalArenas - 1 do
        arenaStage[a], arenaOpp[a] = selectLeagueOpponent(opt, a)
    end

    -- Strict Left/Right spawn parity across arenas: Arena 0 = L->R (+1), Arena 1 = R->L (-1)
    local sumDmgFrac, sumWins, totalRollouts = 0, 0, 0
    for p = 1, numPairs do
        local pairSeed = NNEngine.nextSeed(opt)
        local wPos = NNEngine.sampleCandidate(opt, pairSeed, 1)
        local sumPos = 0
        for a = 0, evalArenas - 1 do
            local side = (a % 2 == 0) and 1 or -1
            local fit, m = NNTrainer.evaluateCandidate(wPos, arenaStage[a], baseArenaSeed + a * 10007, arenaOpp[a], rewardOpts, side)
            sumPos = sumPos + fit
            sumDmgFrac = sumDmgFrac + m.dmgDealtFrac
            sumWins = sumWins + m.won
            totalRollouts = totalRollouts + 1
        end
        local wNeg = NNEngine.sampleCandidate(opt, pairSeed, -1)
        local sumNeg = 0
        for a = 0, evalArenas - 1 do
            local side = (a % 2 == 0) and 1 or -1
            local fit, m = NNTrainer.evaluateCandidate(wNeg, arenaStage[a], baseArenaSeed + a * 10007, arenaOpp[a], rewardOpts, side)
            sumNeg = sumNeg + fit
            sumDmgFrac = sumDmgFrac + m.dmgDealtFrac
            sumWins = sumWins + m.won
            totalRollouts = totalRollouts + 1
        end
        results[p] = { seed = pairSeed, fitPos = sumPos / evalArenas, fitNeg = sumNeg / evalArenas }
    end

    local meanFit, genBest = NNEngine.applyESUpdate(opt, results)

    -- Update competence-gated auto-annealing & adaptive death penalty EMAs
    local genDmgFrac = totalRollouts > 0 and (sumDmgFrac / totalRollouts) or 0
    local genWinRate = totalRollouts > 0 and (sumWins / totalRollouts) or 0
    local alpha = Constants.NN_EMA_ALPHA
    local keep = 1.0 - alpha
    opt.emaDmgFrac = (opt.emaDmgFrac or 0) * keep + genDmgFrac * alpha
    opt.emaWinRate = (opt.emaWinRate or 0) * keep + genWinRate * alpha

    -- Smooth rolling EMA across randomized arenas so one fluke arena cannot prematurely skip a stage
    opt.stageGens = (opt.stageGens or 0) + 1
    opt.emaFit = opt.emaFit and (opt.emaFit * keep + meanFit * alpha) or meanFit
    if opt.gen % 10 == 0 then
        local vFit, vDmg, vWin = NNTrainer.evaluateValidation(opt)
        opt.valFit, opt.valDmg, opt.valWin = vFit, vDmg, vWin
        if vFit > (opt.bestFitness or -math.huge) then
            opt.bestFitness = vFit
            opt.best = NNEngine.cloneWeights(opt.mean)
        end
    elseif opt.stageGens >= 5 and opt.emaFit > (opt.bestFitness or -math.huge) and opt.valFit == nil then
        opt.bestFitness = opt.emaFit
        opt.best = NNEngine.cloneWeights(opt.mean)
    end
    if opt.stage == 1 and opt.stageGens >= Constants.NN_STAGE_MIN_GENS and opt.emaFit >= Constants.NN_STAGE1_THRESHOLD then
        opt.stage = 2
        opt.stageGens = 0
        opt.emaFit = nil
        opt.bestFitness = -math.huge
    elseif opt.stage == 2 and opt.stageGens >= Constants.NN_STAGE_MIN_GENS and opt.emaFit >= Constants.NN_STAGE2_THRESHOLD then
        opt.stage = 3
        opt.stageGens = 0
        opt.emaFit = nil
        opt.bestFitness = -math.huge
    end

    -- Save `opt.mean` (the live OpenAI ES trained policy, never a frozen single-rollout outlier)
    NNEngine.saveCheckpoint(opt.mean, {
        gen = opt.gen,
        step = opt.step,
        stage = opt.stage,
        valFit = opt.valFit,
        stageGens = opt.stageGens,
        emaFit = opt.emaFit,
        emaDmgFrac = opt.emaDmgFrac,
        emaWinRate = opt.emaWinRate,
        bestFitness = opt.bestFitness,
        meanFitness = meanFit,
    })
    return meanFit, genBest
end

-- Maximum-speed headless training loop (`love . --train`).
function NNTrainer.runHeadless(maxGens)
    local loadedW, meta = NNEngine.loadCheckpoint()
    local opt = NNEngine.newESOptimizer(loadedW, os.time())
    if meta then
        opt.gen = meta.gen or 0
        opt.step = meta.step or opt.gen
        opt.stage = meta.stage or 1
        opt.valFit = (meta.valFit and meta.valFit > -900) and meta.valFit or nil
        opt.stageGens = meta.stageGens or 0
        opt.emaFit = meta.emaFit
        opt.emaDmgFrac = meta.emaDmgFrac or 0
        opt.emaWinRate = meta.emaWinRate or 0
        opt.bestFitness = meta.bestFitness or -math.huge
    end
    local layout = NNEngine.getLayout()
    print(string.format("[NEURAL LAB] Headless LuaJIT FFI Deep GRU (%d->%d->GRU%d->%d, %d params)",
        layout.nIn, layout.nHid, layout.nGru, layout.nOut, layout.totalParams))
    print(string.format("[NEURAL LAB] Resuming Gen %d | Stage %d | Pairs/Gen: %d | Best: %.1f",
        opt.gen, opt.stage, Constants.NN_ES_PAIRS, opt.bestFitness > -1e9 and opt.bestFitness or 0))
    local limit = (maxGens and maxGens > 0) and (opt.gen + maxGens) or math.huge
    while opt.gen < limit do
        local t0 = os.clock()
        local meanFit, genBest = NNTrainer.runGeneration(opt)
        local dtGen = os.clock() - t0
        local shapePct = math.floor(NNTrainer.getShapingScale(opt.emaDmgFrac) * 100 + 0.5)
        print(string.format("[GEN %04d | STG %d] mean=%7.1f | best=%7.1f | dmg=%3.0f%% | win=%3.0f%% | shape=%3d%% | %.2fs",
            opt.gen, opt.stage, meanFit, genBest, (opt.emaDmgFrac or 0) * 100, (opt.emaWinRate or 0) * 100, shapePct, dtGen))
        if opt.gen % 10 == 0 and opt.valFit then
            print(string.format("  >>> [VAL %04d] valFit=%+7.1f | valDmg=%3.0f%% | valWin=%3.0f%% | allTimeBest=%+7.1f",
                opt.gen, opt.valFit, (opt.valDmg or 0) * 100, (opt.valWin or 0) * 100, opt.bestFitness > -1e9 and opt.bestFitness or 0))
        end
        io.flush()
    end
    return opt
end

-- =============================================================================
-- LIVE VISUAL WATCH LAB (`love . --watch`)
-- =============================================================================
function NNTrainer.newWatchLab()
    local loadedW, meta = NNEngine.loadCheckpoint()
    local opt = NNEngine.newESOptimizer(loadedW, os.time())
    if meta then
        opt.gen = meta.gen or 0
        opt.step = meta.step or opt.gen
        opt.stage = meta.stage or 1
        opt.valFit = (meta.valFit and meta.valFit > -900) and meta.valFit or nil
        opt.stageGens = meta.stageGens or 0
        opt.emaFit = meta.emaFit
        opt.emaDmgFrac = meta.emaDmgFrac or 0
        opt.emaWinRate = meta.emaWinRate or 0
        opt.bestFitness = meta.bestFitness or -math.huge
    end

    local lab = {
        opt = opt,
        world = nil,
        speedIdx = 1,
        speeds = { 1, 4, 16 },
        fastTrain = false,
        showVision = true,
        visitedTiles = {},
        lastMean = meta and meta.meanFitness or 0,
        lastBest = opt.bestFitness > -1e9 and opt.bestFitness or 0,
        epTimer = 0,
        ctx = nil,
        agent = nil,
        agentNN = nil,
        opponent = nil,
        oppNN = nil,
    }

    local function resetDemoEpisode()
        local curOpt = lab.opt
        local epSeed = curOpt.gen * 97 + 13
        lab.world = NNTrainer.buildArenaWorld(epSeed)
        lab.ctx = { world = lab.world, projectiles = {}, enemies = {}, guards = {} }
        lab.agent = spawnArenaFighter(lab.world, lab.world.spawnA.x, lab.world.spawnA.y, Factions.ID.HOSTILE, epSeed + 101, true)
        lab.agentNN = NNEngine.newBrain(curOpt.mean)
        NNEngine.resetBrain(lab.agentNN)

        lab.opponent = spawnArenaFighter(lab.world, lab.world.spawnB.x, lab.world.spawnB.y, Factions.ID.CORPORATE, epSeed + 207, true)
        if curOpt.stage >= 3 then
            local _, oppW = selectLeagueOpponent(curOpt, (curOpt.gen % 2))
            if oppW then
                lab.oppNN = NNEngine.newBrain(oppW)
                NNEngine.resetBrain(lab.oppNN)
            else
                lab.oppNN = nil
            end
        else
            lab.oppNN = nil
        end
        lab.visitedTiles = NNTrainer.initEpisodeTracking(lab.agent, lab.opponent)
        lab.epTimer = 0
    end

    lab.resetDemoEpisode = resetDemoEpisode
    resetDemoEpisode()
    return lab
end

function NNTrainer.updateWatchLab(lab, dt)
    local opt = lab.opt
    if lab.fastTrain then
        local meanFit, genBest = NNTrainer.runGeneration(opt)
        lab.lastMean = meanFit
        lab.lastBest = genBest
        lab.resetDemoEpisode()
        return
    end

    local mult = lab.speeds[lab.speedIdx] or 1
    local stepDt = Constants.NN_SIM_DT
    local totalSteps = math.max(1, math.floor((dt * mult) / stepDt + 0.5))
    local world = lab.world
    local agent, opponent = lab.agent, lab.opponent
    local fighters = { agent, opponent }

    for _ = 1, totalSteps do
        lab.epTimer = lab.epTimer + stepDt
        if lab.epTimer >= Constants.NN_EPISODE_SECONDS or agent.hp <= 0 or opponent.hp <= 0 then
            local meanFit, genBest = NNTrainer.runGeneration(opt)
            lab.lastMean = meanFit
            lab.lastBest = genBest
            lab.resetDemoEpisode()
            return
        end

        NNTrainer.stepBoutTick(world, lab.ctx, fighters, agent, opponent, lab.agentNN, lab.oppNN, opt.stage, lab.visitedTiles, stepDt)
    end
end

function NNTrainer.handleWatchKey(lab, key)
    if key == "space" then
        if lab.fastTrain then
            lab.fastTrain = false
            lab.speedIdx = 1
        elseif lab.speedIdx < #lab.speeds then
            lab.speedIdx = lab.speedIdx + 1
        else
            lab.fastTrain = true
        end
    elseif key == "1" then
        lab.opt.stage = 1; lab.resetDemoEpisode()
    elseif key == "2" then
        lab.opt.stage = 2; lab.resetDemoEpisode()
    elseif key == "3" then
        lab.opt.stage = 3; lab.resetDemoEpisode()
    elseif key == "r" then
        lab.opt = NNEngine.newESOptimizer(nil, os.time())
        lab.lastMean = 0; lab.lastBest = 0
        lab.resetDemoEpisode()
    elseif key == "v" then
        lab.showVision = not lab.showVision
    elseif key == "s" then
        NNEngine.saveCheckpoint(lab.opt.mean, {
            gen = lab.opt.gen, step = lab.opt.step, stage = lab.opt.stage, valFit = lab.opt.valFit,
            stageGens = lab.opt.stageGens, emaFit = lab.opt.emaFit,
            emaDmgFrac = lab.opt.emaDmgFrac, emaWinRate = lab.opt.emaWinRate,
            bestFitness = lab.opt.bestFitness, meanFitness = lab.lastMean,
        })
    end
end

function NNTrainer.drawWatchLab(lab)
    local lg = love.graphics
    local wScreen, hScreen = lg.getDimensions()
    lg.clear(0.07, 0.09, 0.14)

    local world = lab.world
    local tilePx = world.TILE
    local arenaW = world.W * tilePx
    local arenaH = world.H * tilePx
    local scale = math.min((wScreen - 40) / arenaW, (hScreen - 110) / arenaH)
    local ox = (wScreen - arenaW * scale) * 0.5
    local oy = 76

    lg.push()
    lg.translate(ox, oy)
    lg.scale(scale, scale)

    -- Draw tiles
    for ty = 0, world.H - 1 do
        for tx = 0, world.W - 1 do
            local tid = WorldGrid.getTile(world, tx, ty)
            if tid ~= Tiles.ID.EMPTY then
                local def = Tiles.getDef(tid)
                local c = (def and def.fallbackColor) or { 0.4, 0.4, 0.45 }
                lg.setColor(c[1], c[2], c[3], 1)
                if tid == Tiles.ID.CATWALK then
                    lg.rectangle("fill", tx * tilePx, ty * tilePx, tilePx, 7)
                else
                    lg.rectangle("fill", tx * tilePx, ty * tilePx, tilePx, tilePx)
                end
            end
        end
    end

    -- Draw floating platforms
    for _, plat in ipairs(world.floatingPlatforms or {}) do
        lg.setColor(0.35, 0.85, 1.0, 1)
        lg.rectangle("fill", plat.x - plat.w * 0.5, plat.y, plat.w, plat.h, 3, 3)
    end

    -- Draw fighters + tethers + jetpack flames
    local function drawFighter(f, col, label)
        if f.tether then
            lg.setColor(1.0, 0.92, 0.45, 0.9)
            lg.setLineWidth(2)
            lg.line(f.x, f.y + (f.tether.offsetY or -30), f.tether.anchorX, f.tether.anchorY)
        end
        if f.jetpacking then
            lg.setColor(1.0, 0.58, 0.16, 0.9)
            lg.polygon("fill", f.x - 5, f.y - 6, f.x + 5, f.y - 6, f.x, f.y + 14)
        end
        lg.setColor(col[1], col[2], col[3], 1)
        lg.rectangle("fill", f.x - f.w * 0.5, f.y - f.h, f.w, f.h, 3, 3)
        -- Aim line
        lg.setColor(1, 1, 1, 0.7)
        local sy = f.y + AIController.shoulderOffsetY(f)
        lg.line(f.x, sy, f.x + math.cos(f.aimAngle or 0) * 26, sy + math.sin(f.aimAngle or 0) * 26)
        -- HP bar
        local hpR = math.max(0, (f.hp or 0) / math.max(1, f.maxHP or 1))
        lg.setColor(0.12, 0.12, 0.16, 0.9)
        lg.rectangle("fill", f.x - 18, f.y - f.h - 10, 36, 5)
        lg.setColor(col[1], col[2], col[3], 1)
        lg.rectangle("fill", f.x - 18, f.y - f.h - 10, 36 * hpR, 5)
        lg.setColor(1, 1, 1, 0.9)
        lg.print(label, f.x - 18, f.y - f.h - 24)
    end

    -- Optional 16-ray live vision overlay ([V] toggle)
    if lab.showVision and lab.agentNN and lab.agentNN.inp then
        local ax = lab.agent.x
        local ay = lab.agent.y - lab.agent.h * 0.5
        local inp = lab.agentNN.inp
        local maxR = Constants.NN_RAY_MAX_DIST
        lg.setLineWidth(1)
        for r = 1, 16 do
            local ang = ((r - 1) / 16) * (math.pi * 2)
            local base = 26 + r * 2
            local dNorm = (inp[base] + 1.0) * 0.5
            local flag = inp[base + 1]
            local rayLen = dNorm * maxR
            if flag < -0.5 then
                lg.setColor(1.0, 0.25, 0.25, 0.35) -- Hazard
            elseif flag > 0.75 then
                lg.setColor(0.30, 0.90, 1.0, 0.30) -- Physics tile
            elseif flag > 0.25 then
                lg.setColor(0.40, 1.0, 0.50, 0.28) -- Catwalk / Tree / Grapple
            else
                lg.setColor(0.75, 0.80, 0.90, 0.14) -- Wall / Open
            end
            lg.line(ax, ay, ax + math.cos(ang) * rayLen, ay + math.sin(ang) * rayLen)
        end
    end

    local aTag = (lab.agent.weapon and lab.agent.weapon.sub == "laser") and "NN [LASER]" or "NN [GUN]"
    local oBase = lab.opt.stage == 1 and "BOT (SLOW)" or ((lab.opt.stage == 2 or not lab.oppNN) and "BOT (FULL)" or "LEAGUE")
    local oTag = (lab.opponent.weapon and lab.opponent.weapon.sub == "laser") and (oBase .. " [LASER]") or (oBase .. " [GUN]")
    drawFighter(lab.agent, { 1.0, 0.36, 0.28 }, aTag)
    drawFighter(lab.opponent, { 0.32, 0.88, 1.0 }, oTag)

    for _, p in ipairs(lab.ctx.projectiles) do
        local c = p.color or { 1, 0.9, 0.4 }
        lg.setColor(c[1], c[2], c[3], 1)
        lg.circle("fill", p.x, p.y, p.r or 4)
    end
    lg.pop()

    -- Top HUD overlay
    local shapingScale = NNTrainer.getShapingScale(lab.opt.emaDmgFrac or 0)
    local deathPen = NNTrainer.getAdaptiveDeathPenalty(lab.opt.emaWinRate or 0)
    local liveScore = NNTrainer.computeEpisodeReward(lab.agent, lab.opponent, lab.epTimer, {
        shapingScale = shapingScale,
        deathPenalty = deathPen,
    })
    lg.setColor(0.05, 0.07, 0.11, 0.92)
    lg.rectangle("fill", 0, 0, wScreen, 70)
    lg.setColor(0.35, 0.95, 0.82, 1)
    local modeStr = lab.fastTrain and "MAX TURBO (HEADLESS)" or (tostring(lab.speeds[lab.speedIdx]) .. "x LIVE")
    local valStr = lab.opt.valFit and string.format("%+.1f", lab.opt.valFit) or "n/a"
    lg.print(string.format(
        "STARSTRIDER // DEEP GRU LAB  |  GEN: %d  |  STG: %d/3  |  MEAN: %.1f  |  VAL: %s  |  WIN: %.0f%%  |  SHAPE: %.0f%%  |  DEATH: %.0f  |  LV.%d  |  %s",
        lab.opt.gen, lab.opt.stage, lab.lastMean or 0, valStr, (lab.opt.emaWinRate or 0) * 100,
        shapingScale * 100, deathPen, world.planetLevel or 1, modeStr
    ), 18, 10)
    lg.setColor(1.0, 0.86, 0.45, 1)
    lg.print(string.format(
        "LIVE BOUT: Score %+.1f  |  Dealt %.0f  |  Taken %.0f  |  Tiles %d  |  Grapple %d  |  NearMiss %.1f  |  Time %.1fs",
        liveScore, lab.agent.damageDealt or 0, lab.agent.damageTaken or 0,
        lab.agent.tilesVisitedCount or 0, lab.agent.effectiveGrapples or 0,
        math.min(Constants.NN_REWARD_CLOSE_MISS_CAP, lab.agent.closeMissRaw or 0), lab.epTimer or 0
    ), 18, 30)
    lg.setColor(0.74, 0.80, 0.88, 1)
    lg.print("[SPACE] Speed (1x/4x/16x/MAX)  |  [1/2/3] Stage  |  [V] Vision Rays  |  [R] Reset Gen 0  |  [S] Save  |  [ESC] Quit", 18, 50)
end

return NNTrainer
