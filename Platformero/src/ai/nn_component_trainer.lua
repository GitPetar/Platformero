-- =============================================================================
-- MODULAR COMPONENT-BRAIN 3-PHASE TRAINER (src/ai/nn_component_trainer.lua — v0.31.1)
-- Trains composable CreatureComponents neural brains in three clean phases:
--   Phase 1: Isolated Locomotion (loco_walk, loco_fly)
--            4-Drill A->B Curriculum (Obstacle, Live Turret Fire, Moving Ring +
--            Synthetic Intent Bus, Fall Recovery & Fuel Budgeting) across all
--            8 biomes, 0.50G..1.55G, and randomized *Mult overrides (incl. 10%
--            jumpSpeedMult = 0 non-jumper variants).
--   Phase 2: Isolated Combat (combat_ranged, combat_melee, combat_bomber)
--            Paired with strictly frozen Phase-1 Locomotion across all 8 weapon
--            archetypes, Guard+Ally escort, Melee duels, and Bomber+Ally clusters.
--   Phase 3: Joint Alternating-Freeze Co-Evolution
--            Both brains run in ONE body under joint combat rewards (win, survive,
--            protect ally, blast cluster). Strictly alternates freezing Locomotion
--            vs freezing Combat (verified maxAbsDelta == 0.0) with Prior-Anchor
--            pull and 15% Phase-1 A->B retention!
--   Bonus:   Zero-Shot Variant Benchmark (flying_raider, heavy_stalker,
--            fast_guard, crawler_raider) via CreatureComponents.createVariant.
-- =============================================================================

local ffi = require("ffi")
local Constants = require("src.config.constants")
local Creatures = require("src.config.creatures")
local CreatureComponents = require("src.config.creature_components")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local Random = require("src.core.random")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local CreatureMod = require("src.entities.creature")
local ItemFactory = require("src.items.item_factory")
local ItemsData = require("src.config.items_data")
local AIPerception = require("src.entities.ai_perception")
local AIBrain = require("src.entities.ai_brain")
local AIController = require("src.entities.ai_controller")
local NNEngine = require("src.ai.nn_engine")
local NNComponentSensors = require("src.ai.nn_component_sensors")
local NNComponentBundle = require("src.ai.nn_component_bundle")
local NNTrainer = require("src.ai.nn_trainer")

local NNComponentTrainer = {}

local function clamp(v, lo, hi)
    if v < lo then return lo elseif v > hi then return hi else return v end
end

local function randMult(rng)
    local lo = Constants.NN_MULT_RAND_MIN or 0.65
    local hi = Constants.NN_MULT_RAND_MAX or 1.40
    return lo + rng:next() * (hi - lo)
end

-- Spawns any creature purely from its CreatureComponents definition (with optional *Mult randomization).
function NNComponentTrainer.spawnComponentFighter(world, x, y, faction, seed, baseId, opts)
    opts = opts or {}
    local rng = Random.new(seed or 99)
    local level = (world and world.planetLevel) or 1
    local baseDef = opts.def or Creatures.get(baseId or "humanoid")
    local def = baseDef

    if opts.randomizeMults or opts.forceNoJump then
        local patch = {}
        if opts.randomizeMults then
            patch.body = {
                hpMult = (baseDef.components.body.hpMult or 1.0) * randMult(rng),
                massMult = (baseDef.components.body.massMult or 1.0) * randMult(rng),
            }
            local jMult = baseDef.components.movement.jumpSpeedMult or 1.0
            local newJ = (baseDef.tags.canFly or opts.forceNoJump) and 0 or (jMult * randMult(rng))
            patch.movement = {
                walkSpeedMult = (baseDef.components.movement.walkSpeedMult or 1.0) * randMult(rng),
                groundAccelMult = (baseDef.components.movement.groundAccelMult or 1.0) * randMult(rng),
                jumpSpeedMult = newJ,
                fuelMult = (baseDef.components.movement.fuelMult or 1.0) * (baseDef.tags.canFly and randMult(rng) or 1.0),
            }
        elseif opts.forceNoJump then
            patch.movement = { jumpSpeedMult = 0 }
        end
        def = CreatureComponents.createVariant(baseDef, { id = baseDef.id .. "_rnd", components = patch })
    end

    local isFlying = def.tags and def.tags.canFly
    local isGeared = (def.creatureClass == "geared")
    local isMelee = (def.aiBehavior == "melee_leap")
    local isBomber = (def.tags and def.tags.hasExplosiveCore) or (def.aiBehavior == "flying_bomber")
    local spawnY = isFlying and math.max(120, y - 96) or y
    local stats = NNTrainer.ArenaSim.randomStatTokens(level, rng)

    local fighter
    if isGeared then
        fighter = CreatureMod.GearedCreature.new({
            x = x, y = spawnY, vx = 0, vy = 0,
            w = def.w or 24, h = def.h or Constants.HUMANOID_STANDING_HEIGHT,
            standingHeight = def.h or Constants.HUMANOID_STANDING_HEIGHT,
            tags = def.tags,
            components = def.components,
            level = level, stats = stats, faction = faction,
            baseHP = Constants.HP_BASE * (def.hpMult or 1.0),
            baseMass = Constants.MASS_BASE * (def.massMult or 1.0),
            baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0),
            baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0),
            baseJumpSpeed = Constants.JUMP_SPEED_BASE * (def.jumpSpeedMult or 0),
            groundAccelMult = def.groundAccelMult or 1.0,
            gravityScale = 1.0,
            restitution = Constants.BODY_RESTITUTION,
            brain = AIBrain.new(def.aiProfile or def.id),
        })
        local wpnSub = opts.forceWeaponSub or ItemsData.RANGED_TYPES[rng:int(1, #ItemsData.RANGED_TYPES)].sub
        fighter.weapon = ItemFactory.makeWeapon(rng:int(1, 999999), 1, 1.0, false, "ranged", wpnSub, level)
        if rng:next() < 0.85 then
            fighter.armor = ItemFactory.makeArmor(rng:int(1, 999999), 1, 1.0, nil, level)
        end
        if opts.withGear ~= false then
            if rng:next() < 0.55 then
                fighter.pack = ItemFactory.makePack(rng:int(1, 999999), 1, 1.0, false, "glider", level)
            end
            if opts.forceGrapple or rng:next() < 0.65 then
                fighter.grapple = ItemFactory.makeGrappleHook(rng:int(1, 999999), 1, 1.0, false, nil, level)
            end
        end
    else
        fighter = CreatureMod.GearlessCreature.new({
            x = x, y = spawnY, vx = 0, vy = 0,
            w = def.w or 30, h = def.h or 28,
            tags = def.tags,
            components = def.components,
            level = level, stats = stats, faction = faction,
            baseHP = Constants.HP_BASE * (def.hpMult or 1.0),
            baseMass = Constants.MASS_BASE * (def.massMult or 1.0),
            baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0),
            baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0),
            baseJumpSpeed = Constants.JUMP_SPEED_BASE * (def.jumpSpeedMult or 0),
            groundAccelMult = def.groundAccelMult or 1.0,
            baseAttackEnergy = Constants.WEAPON_CHARGE_PER_SEC * (def.attackMult or 1.0),
            baseAttackInterval = Constants.TARGET_HIT_INTERVAL,
            gravityScale = 1.0,
            restitution = Constants.BODY_RESTITUTION,
            brain = AIBrain.new(def.aiProfile or def.id),
        })
    end

    fighter.def = def
    fighter.kind = def.id
    fighter.name = def.displayName or def.id
    fighter.aiBehavior = def.aiBehavior or (isFlying and "flying_ranged" or "ranged_kite")
    fighter.rewardProfile = (def.brains and def.brains.rewardProfile) or "standard"
    fighter.flying = isFlying and true or false
    if isFlying then
        fighter.maxFuel = Constants.FLY_FUEL_MAX * (def.fuelMult or 1.0)
        fighter.fuel = fighter.maxFuel
        fighter.refueling = false
        fighter.thrustX = 0; fighter.thrustY = 0
    end
    fighter.pellets = math.max(1, def.pellets or 1)
    fighter.baseShootCd = def.shootCd or ((isMelee or isBomber) and 0 or Constants.TARGET_HIT_INTERVAL)
    fighter._neuralBomberFuse = isBomber
    fighter:recalculateStats()
    if not def.tags.canJump then
        fighter.jumpVel = 0
    end
    -- Guarantee geared weapons are affordable by the suit charge pool
    if fighter.weapon and not fighter.weapon.continuous and (fighter.weapon.energy or 0) > fighter.maxEnergy * 0.85 then
        local wpnSub = fighter.weapon.sub or "gun"
        for attempt = 1, 14 do
            local cand = ItemFactory.makeWeapon(rng:int(1, 999999) + attempt * 31, 1, 1.0, false, "ranged", wpnSub, level)
            if (cand.energy or 0) <= fighter.maxEnergy * 0.85 then
                fighter.weapon = cand
                break
            end
        end
    end
    fighter.hp = fighter.maxHP
    fighter.energy = fighter.maxEnergy
    fighter.damageDealt = 0
    fighter.damageTaken = 0
    fighter.allyDamageDealt = 0
    fighter.aimAngle = 0
    fighter.facing = 1
    fighter.animTime = 0
    if isBomber then
        fighter.detonateTimer = nil
        fighter._detonated = false
    end
    return fighter
end

-- =============================================================================
-- PHASE 1 REWARD FUNCTION (A -> B + Movement + Progress + Damage/Death + Intent)
-- =============================================================================
function NNComponentTrainer.computeLocoReward(stats)
    local arrived = stats.arrived and true or false
    local alive = stats.alive ~= false
    local startDist = math.max(120, stats.startDist or 400)
    local bestDist = math.max(0, stats.bestDist or startDist)
    local progFrac = clamp((startDist - bestDist) / startDist, -0.5, 1.0)
    local arriveFrac = clamp(stats.arriveFrac or 1.0, 0.0, 1.0)
    local dmgFrac = clamp(stats.dmgFrac or 0.0, 0.0, 2.0)

    local r = 0.0
    if arrived then
        r = r + Constants.NN_LOCO_REWARD_ARRIVAL + Constants.NN_LOCO_REWARD_ARRIVAL_SPEED * (1.0 - arriveFrac)
    end
    r = r + progFrac * Constants.NN_LOCO_REWARD_PROGRESS
    r = r + math.min(1.0, (stats.uniqueTiles or 0) / 14.0) * Constants.NN_LOCO_REWARD_MOVE
    r = r + (alive and Constants.NN_LOCO_REWARD_SURVIVE or Constants.NN_LOCO_PENALTY_DEATH)
    r = r + dmgFrac * Constants.NN_LOCO_PENALTY_DAMAGE
    r = r + math.min(3, stats.shotsDodged or 0) * Constants.NN_LOCO_REWARD_DODGE_SHOT
    if stats.isDrillC then
        r = r + clamp(stats.intentMatchFrac or 0, 0.0, 1.0) * Constants.NN_LOCO_REWARD_INTENT
    end
    if not arrived and (startDist - bestDist) < 48 then
        r = r + Constants.NN_LOCO_PENALTY_STALL
    end
    if stats.isFlying and (stats.fuelEmptyTicks or 0) > 15 then
        r = r + Constants.NN_LOCO_PENALTY_FUEL_EMPTY
    end
    return r
end

-- =============================================================================
-- DEDICATED TEACHERS FOR PHASE 1 (LOCO) AND PHASE 2 (COMBAT) DAgger WARM-START
-- =============================================================================
local function isSolidAt(world, wx, wy)
    local tp = (world and world.TILE) or Constants.TILE_SIZE
    local tid = WorldGrid.getTile(world, math.floor(WorldGrid.wrapPixelX(wx, world) / tp), math.floor(wy / tp))
    return tid ~= 0 and (Tiles.IS_SOLID[tid] == true or tid == Tiles.ID.CATWALK)
end

local function queryLocoTeacher(world, actor, ctx, goalInfo, intentBus, locoId, outBuf)
    for i = 0, (locoId == "loco_fly" and 3 or 7) do outBuf[i] = 0.0 end
    local dx = goalInfo.dx or 0
    local dy = goalInfo.dy or 0
    local dist = math.max(1, goalInfo.dist or math.sqrt(dx * dx + dy * dy))
    local dirX = dx >= 0 and 1.0 or -1.0
    local wantRange = intentBus and intentBus[1] or 0
    local wantBrace = intentBus and intentBus[2] or 0
    local wantStrafe = intentBus and intentBus[3] or 0

    -- Check closest approaching hostile projectile for dodge reflexes
    local dodgeJump, dodgeCrouch, dodgeDirY = false, false, 0.0
    if ctx and ctx.projectiles then
        local ax, ay = actor.x or 0, (actor.y or 0) - (actor.h or 32) * 0.5
        for i = 1, #ctx.projectiles do
            local pr = ctx.projectiles[i]
            if pr and Factions.canDamage(pr, actor) then
                local pdx = WorldGrid.shortestHorizontalDistance(pr.x, ax, world)
                local pdy = pr.y - ay
                local pDist = math.sqrt(pdx * pdx + pdy * pdy)
                if pDist < 190 and ((pdx * (pr.vx or 0) + pdy * (pr.vy or 0)) < 0) then
                    if locoId == "loco_fly" then
                        dodgeDirY = (pdy >= 0) and -0.95 or 0.95
                    elseif actor.onGround then
                        if pdy < -6 and actor.tags and actor.tags.canCrouch then dodgeCrouch = true
                        elseif actor.tags and actor.tags.canJump then dodgeJump = true end
                    end
                    break
                end
            end
        end
    end

    -- Compute desired horizontal sign factoring Intent Bus standoff / brace / strafe
    local moveX = dirX * 0.9
    if wantBrace > 0.45 and actor.onGround and (actor.tags and actor.tags.canCrouch) then
        moveX = 0.0
    elseif wantRange > 0.30 and dist < 270 then
        moveX = -dirX * 0.85
    elseif wantRange < -0.30 then
        moveX = dirX * 0.95
    elseif math.abs(wantStrafe) > 0.25 and math.abs(dx) < 280 then
        moveX = (wantStrafe >= 0 and 1.0 or -1.0) * 0.75
    elseif math.abs(dx) < 24 then
        moveX = 0.0
    end

    if locoId == "loco_fly" then
        local fRatio = (actor.fuel or 0) / math.max(0.1, actor.maxFuel or Constants.FLY_FUEL_MAX)
        if fRatio < 0.30 or (actor.refueling and fRatio < 0.80) then
            -- Land gently to recharge fuel
            outBuf[0] = clamp(moveX * 0.35, -1, 1)
            outBuf[1] = 0.65
            outBuf[2] = 0.25
            outBuf[3] = 0.85
        else
            local desiredVy = clamp((dy / 140.0) * 0.9 + dodgeDirY * 0.7, -1.0, 1.0)
            if math.abs(dy) < 40 and dodgeDirY == 0 then desiredVy = -0.38 end -- counter gravity
            local tx = clamp(moveX * 0.9, -1, 1)
            local wallAhead = isSolidAt(world, (actor.x or 0) + (tx >= 0 and 38 or -38), (actor.y or 0) - 12)
            if wallAhead then desiredVy = -0.95 end
            outBuf[0] = tx
            outBuf[1] = clamp(desiredVy, -1, 1)
            outBuf[2] = -0.45 -- upward hover bias
            outBuf[3] = -0.80
        end
        return
    end

    -- loco_walk teacher: rising-edge jump release when descending so jumpPressed re-arms on landing!
    local canJump = (actor.tags and actor.tags.canJump ~= false) and ((actor.jumpVel or 0) > 0)
    local wallLow = isSolidAt(world, (actor.x or 0) + dirX * 26, (actor.y or 0) - 16)
    local wallMid = isSolidAt(world, (actor.x or 0) + dirX * 30, (actor.y or 0) - 34)
    local wallAhead = wallLow or wallMid
    local pitAhead = not isSolidAt(world, (actor.x or 0) + dirX * 42, (actor.y or 0) + 12)
    local needDrop = (dy > 64) and (math.abs(dx) < 120)
    local groundedOrRising = actor.onGround or ((actor.vy or 0) <= 10)
    local wantJump = groundedOrRising and (dodgeJump or (canJump and (wallAhead or (pitAhead and dy <= 80) or (dy < -56 and math.abs(dx) < 260))))
    local wantCrouch = dodgeCrouch or (wantBrace > 0.45 and actor.onGround and actor.tags and actor.tags.canCrouch)

    outBuf[0] = clamp(moveX, -1, 1)
    outBuf[1] = actor.tether and -0.85 or (needDrop and 0.65 or 0.0)
    outBuf[2] = wantJump and 0.85 or -0.65
    outBuf[3] = wantCrouch and 0.85 or -0.75
    outBuf[4] = needDrop and 0.85 or -0.80

    local wantGrapple = false
    if actor.grapple and (dy < -130 or ((actor.vy or 0) > 220 and not actor.onGround)) then
        local ax, ay = NNTrainer.ArenaSim.findBestGrappleAnchor(world, actor, (actor.x or 0) + dx, (actor.y or 0) + dy)
        if ax then
            wantGrapple = true
            local gdx = WorldGrid.shortestHorizontalDistance(ax, actor.x or 0, world)
            local gdy = ay - ((actor.y or 0) - 26)
            local gl = math.max(1, math.sqrt(gdx * gdx + gdy * gdy))
            outBuf[6] = clamp(gdx / gl, -1, 1)
            outBuf[7] = clamp(gdy / gl, -1, 1)
        end
    end
    outBuf[5] = wantGrapple and 0.85 or -0.80
end

local function queryCombatTeacher(world, actor, ctx, targetInfo, combatId, outBuf)
    local nOut = (combatId == "combat_ranged") and 8 or 7
    for i = 0, nOut - 1 do outBuf[i] = 0.0 end
    local t = targetInfo and targetInfo.target
    if not t or not targetInfo.visible or (t.hp or 0) <= 0 then
        outBuf[0] = actor.facing or 1; outBuf[1] = 0; outBuf[2] = -0.85
        return
    end
    local dx, dy = targetInfo.dx or 0, targetInfo.dy or 0
    local dist = math.max(1, targetInfo.dist or math.sqrt(dx * dx + dy * dy))

    if combatId == "combat_ranged" then
        local wpn = actor.weapon
        local isBeam = wpn and wpn.continuous
        local isZeroGProj = (wpn and wpn.zeroGProj == true) or (actor.aiBehavior == "flying_ranged")
        local spd = 4000
        if not isBeam then
            local projMass = (wpn and wpn.projMass) or (isZeroGProj and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
            local shotDmg = (wpn and wpn.energyPerShot) or actor.shotEnergy or Constants.WEAPON_RAW_DPS_BASE
            local pellets = math.max(1, (wpn and wpn.pellets) or actor.pellets or 1)
            spd = Physics.projectileSpeedFromEnergy(shotDmg / pellets, projMass)
        end
        local tof = math.min(0.8, dist / math.max(120, spd))
        local leadX = dx + ((t.vx or 0) - (actor.vx or 0)) * tof
        local leadY = dy + ((t.vy or 0) - (actor.vy or 0)) * tof
        if not isBeam and not isZeroGProj then
            local gEff = (world and world.gravity) or Constants.GRAVITY
            leadY = leadY - 0.5 * gEff * tof * tof
        end
        local lLen = math.max(1, math.sqrt(leadX * leadX + leadY * leadY))
        local allyBlocking = false
        if targetInfo.ally and (targetInfo.ally.hp or 0) > 0 then
            local alx = WorldGrid.shortestHorizontalDistance(targetInfo.ally.x, actor.x or 0, world)
            local aly = (targetInfo.ally.y - (targetInfo.ally.h or 52) * 0.5) - ((actor.y or 0) - (actor.h or 52) * 0.5)
            local proj = (alx * dx + aly * dy) / dist
            local perp = math.abs(alx * dy - aly * dx) / dist
            if proj > 0 and proj < dist + 20 and perp < 44 then allyBlocking = true end
        end
        local canFire = targetInfo.hasLOS and (not allyBlocking) and dist < 820
        outBuf[0] = clamp(leadX / lLen, -1, 1)
        outBuf[1] = clamp(leadY / lLen, -1, 1)
        outBuf[2] = canFire and 0.85 or -0.80
        outBuf[3] = -0.75
        outBuf[4] = (dist < 220) and 0.70 or ((dist > 440) and -0.60 or 0.0) -- want_range
        outBuf[5] = (canFire and not actor.flying and math.abs(actor.vx or 0) < 60) and 0.60 or -0.50 -- want_brace
        outBuf[6] = ((math.floor((actor.x or 0) / 160) % 2 == 0) and 0.45 or -0.45) -- want_strafe
        outBuf[7] = canFire and 0.80 or 0.25 -- urgency
    elseif combatId == "combat_melee" then
        outBuf[0] = clamp(dx / dist, -1, 1)
        outBuf[1] = clamp((dy - 40) / dist, -1, 1)
        outBuf[2] = (targetInfo.hasLOS and dist < 210 and actor.onGround) and 0.85 or -0.75
        outBuf[3] = -0.90 -- rush
        outBuf[4] = -0.80
        outBuf[5] = 0.0
        outBuf[6] = 0.90
    else -- combat_bomber
        local eIn = targetInfo.enemiesInBlast or 0
        local aIn = targetInfo.alliesInBlast or 0
        local shouldArm = (dist <= Constants.BOMBER_PROBE_TRIGGER_DIST and targetInfo.hasLOS)
            and (aIn == 0 or eIn >= 2)
        local aimX, aimY = dx / dist, dy / dist
        if aIn > 0 and eIn < 2 and targetInfo.ally then
            local adx = WorldGrid.shortestHorizontalDistance(actor.x or 0, targetInfo.ally.x, world)
            local ady = (actor.y or 0) - targetInfo.ally.y
            local al = math.max(1, math.sqrt(adx * adx + ady * ady))
            aimX, aimY = adx / al, ady / al
        end
        outBuf[0] = clamp(aimX, -1, 1)
        outBuf[1] = clamp(aimY, -1, 1)
        outBuf[2] = shouldArm and 0.85 or -0.85
        outBuf[3] = (aIn > 0 and eIn < 2) and 0.70 or -0.95
        outBuf[4] = -0.85
        outBuf[5] = 0.0
        outBuf[6] = 0.95
    end
end

-- =============================================================================
-- PHASE 1: ISOLATED LOCOMOTION A->B (+ TURRET, INTENT RING, FUEL/RECOVERY)
-- =============================================================================
local function buildLocoWaypoint(world, rng, startX, startY, isFlying, forceNoJump, hasGrapple)
    local tilePx = world.TILE
    local minTx, maxTx = 4, world.W - 5
    local shortMode = (rng:next() < 0.5)
    local minD = shortMode and 180 or 340
    local maxD = shortMode and 480 or 780
    local maxDy = forceNoJump and 44 or (isFlying and 220 or (hasGrapple and 260 or 160))
    local bestX, bestY, bestD = startX + 280, startY, math.huge
    for _ = 1, 24 do
        local candTx = rng:int(minTx, maxTx)
        local fy = NNTrainer.ArenaSim.findSafeFloorY(world, candTx, startY)
        local candX = (candTx + 0.5) * tilePx
        local candY = isFlying and math.max(110, fy - rng:int(48, 160)) or fy
        local d = math.sqrt((candX - startX) ^ 2 + (candY - startY) ^ 2)
        local dyOk = math.abs(candY - startY) <= maxDy
        if d >= minD and d <= maxD and dyOk then
            return candX, candY
        elseif dyOk and d >= 140 then
            local err = math.abs(d - (minD + maxD) * 0.5)
            if err < bestD then
                bestX, bestY, bestD = candX, candY, err
            end
        end
    end
    return bestX, bestY
end

function NNComponentTrainer.runLocoEpisode(locoWeights, locoId, epSeed, opts)
    opts = opts or {}
    local rng = Random.new(epSeed or 101)
    local archIdx = opts.archIdx or rng:int(1, #NNTrainer.ARENA_ARCHETYPES)
    local arch = NNTrainer.ARENA_ARCHETYPES[archIdx]
    local world = NNTrainer.buildArenaWorld(epSeed, nil, arch, opts.forceLevel, opts.forceGravMult)
    local ctx = { world = world, projectiles = {}, enemies = {}, guards = {} }

    local isFlying = (locoId == "loco_fly")
    local baseId = isFlying and ((rng:next() < 0.35) and "bomber_probe" or "drone")
        or ((rng:next() < 0.25) and "stalker" or ((rng:next() < 0.3) and "guard" or "humanoid"))
    local forceNoJump = (not isFlying) and (opts.forceNoJump or (not opts.disableNoJump and rng:next() < Constants.NN_LOCO_NO_JUMP_PROB))

    -- Pick Drill: A=35% Obstacle, B=30% Turret Fire, C=20% Moving Target+Intent, D=15% Recovery/Fuel
    local drill
    if type(opts.drillOverride) == "string" then
        drill = opts.drillOverride
    else
        local dr = opts.drillOverride or rng:next()
        drill = (dr < 0.35) and "A" or ((dr < 0.65) and "B" or ((dr < 0.85) and "C" or "D"))
    end

    local spawnSide = (rng:next() < 0.5) and world.spawnA or world.spawnB
    local agent = NNComponentTrainer.spawnComponentFighter(world, spawnSide.x, spawnSide.y, Factions.ID.CORPORATE, epSeed + 31, baseId, {
        randomizeMults = (opts.randomizeMults ~= false),
        forceNoJump = forceNoJump,
        forceGrapple = (not isFlying and drill == "D"),
    })
    if isFlying and drill == "D" then
        agent.fuel = agent.maxFuel * (0.35 + rng:next() * 0.20)
    end
    if (not isFlying) and drill == "D" then
        agent.y = math.max(120, agent.y - 160)
        agent.onGround = false
    end

    local bx, by = buildLocoWaypoint(world, rng, agent.x, agent.y, isFlying, forceNoJump, agent.grapple ~= nil)
    local startDist = math.sqrt((bx - agent.x) ^ 2 + (by - agent.y) ^ 2)
    local bestDist = startDist
    local bVx = (drill == "C") and ((rng:next() < 0.5 and 1 or -1) * 70) or 0

    -- Drill B turret setup
    local turrets = {}
    if drill == "B" then
        local tSide = (spawnSide == world.spawnA) and world.spawnB or world.spawnA
        local turret = NNComponentTrainer.spawnComponentFighter(world, tSide.x, tSide.y, Factions.ID.HOSTILE, epSeed + 97, "humanoid", { withGear = false })
        turret.speed = 0; turret.jumpVel = 0
        turret.shootCd = 0.7
        turrets[#turrets + 1] = turret
    end

    local spec = NNComponentBundle.SPECS[locoId]
    local locoBrain = NNEngine.newBrainForLayout(locoWeights, spec.layout)
    NNEngine.resetBrain(locoBrain)
    local intentBus = { 0.0, 0.0, 0.0, 0.0 }
    local visited = {}
    local uniqueTiles = 0
    local arrived, arriveTime = false, Constants.NN_LOCO_EPISODE_SECONDS
    local shotsDodged, seenProjs = 0, {}
    local intentMatchSum, intentTicks = 0, 0
    local fuelEmptyTicks = 0
    local stepDt = Constants.NN_SIM_DT
    local maxSteps = math.floor(Constants.NN_LOCO_EPISODE_SECONDS / stepDt)
    local cmd = AIController.newCommand()
    local decTimer = 0
    local tp = world.TILE

    -- For Drill C synthetic intent schedule
    local intentPhase = 0
    local function refreshIntent(t)
        if drill ~= "C" then
            intentBus[1] = 0; intentBus[2] = 0; intentBus[3] = 0; intentBus[4] = 0
            return
        end
        local ph = math.floor(t / 2.5)
        if ph ~= intentPhase or t == 0 then
            intentPhase = ph
            local pick = (epSeed + ph) % 3
            if pick == 0 then intentBus[1] = -0.85; intentBus[2] = -0.5; intentBus[3] = 0; intentBus[4] = 0.8
            elseif pick == 1 then intentBus[1] = 0.85; intentBus[2] = -0.3; intentBus[3] = 0.6; intentBus[4] = 0.9
            else intentBus[1] = 0.0; intentBus[2] = 0.90; intentBus[3] = 0; intentBus[4] = 0.6 end
        end
    end

    local fighters = { agent }
    for i = 1, #turrets do fighters[#fighters + 1] = turrets[i] end

    local tNow = 0
    for s = 1, maxSteps do
        tNow = s * stepDt
        refreshIntent(tNow)
        if drill == "C" then
            bx = bx + bVx * stepDt
            if bx < 140 or bx > (world.W - 5) * tp then bVx = -bVx end
        end

        local dx = WorldGrid.shortestHorizontalDistance(bx, agent.x, world)
        local dy = by - (agent.y - agent.h * 0.5)
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist < bestDist then bestDist = dist end
        if drill ~= "C" and dist <= Constants.NN_LOCO_ARRIVAL_RADIUS then
            arrived = true; arriveTime = tNow; break
        end

        decTimer = decTimer - stepDt
        if decTimer <= 0 then
            decTimer = Constants.NN_DECISION_INTERVAL
            local hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, bx, by)
            local goalInfo = { visible = true, hasLOS = hasLOS, dx = dx, dy = dy, dist = dist, relVx = bVx - (agent.vx or 0) }
            NNComponentSensors.ENCODERS[locoId](world, agent, ctx, goalInfo, intentBus, locoBrain.inp)
            local out = NNEngine.forward(locoBrain)
            if opts.onTeacherStep then
                local teacherOut = opts.onTeacherStep(world, agent, ctx, goalInfo, intentBus, locoBrain)
                local useTeacher = teacherOut and opts.daggerBeta and (rng:next() < opts.daggerBeta)
                NNComponentSensors.DECODERS[locoId](agent, useTeacher and teacherOut or out, cmd)
            else
                NNComponentSensors.DECODERS[locoId](agent, out, cmd)
            end
        end

        agent:tickTimers(stepDt)
        local contact
        if agent.flying then
            contact = AIController.executeFlying(world, agent, cmd, stepDt, 1.0)
            if (agent.fuel or 0) <= 0.05 then fuelEmptyTicks = fuelEmptyTicks + 1 end
        else
            contact = AIController.executeGround(world, agent, cmd, stepDt, 1.0, Constants.CREATURE_GROUND_ACCEL)
        end
        NNTrainer.ArenaSim.applyArenaTileDamage(world, agent, contact)

        -- Turret fire in Drill B
        for ti = 1, #turrets do
            local tr = turrets[ti]
            tr:tickTimers(stepDt)
            local tdx = WorldGrid.shortestHorizontalDistance(agent.x, tr.x, world)
            local tdy = (agent.y - agent.h * 0.5) - (tr.y - 30)
            local td = math.sqrt(tdx * tdx + tdy * tdy)
            tr.aimAngle = math.atan2(tdy, tdx)
            local tLOS = AIPerception.hasLineOfSight(world, tr.x, tr.y - 30, agent.x, agent.y - agent.h * 0.5)
            NNTrainer.ArenaSim.stepArenaActorWeapons(world, ctx, fighters, tr, agent, tLOS, td, tLOS and td < 950, stepDt, false)
        end

        -- Count dodged shots & advance projectiles
        for pi = 1, #ctx.projectiles do
            local pr = ctx.projectiles[pi]
            if pr and not seenProjs[pr] and Factions.canDamage(pr, agent) then
                local pdx = WorldGrid.shortestHorizontalDistance(pr.x, agent.x, world)
                local pdy = pr.y - (agent.y - agent.h * 0.5)
                if pdx * pdx + pdy * pdy <= 140 * 140 then
                    seenProjs[pr] = true
                    shotsDodged = shotsDodged + 1
                end
            end
        end
        NNTrainer.ArenaSim.stepArenaProjectiles(world, ctx, fighters, stepDt)

        -- Tile exploration & Drill C intent scoring
        local key = math.floor(agent.y / tp) * world.W + math.floor(WorldGrid.wrapPixelX(agent.x, world) / tp)
        if not visited[key] then visited[key] = true; uniqueTiles = uniqueTiles + 1 end
        if drill == "C" then
            intentTicks = intentTicks + 1
            if intentBus[2] > 0.45 then
                if math.abs(agent.vx or 0) < 60 or agent.crouching then intentMatchSum = intentMatchSum + 1 end
            elseif intentBus[1] > 0.30 then
                if dist >= 220 and dist <= 480 then intentMatchSum = intentMatchSum + 1 end
            elseif intentBus[1] < -0.30 then
                if dist <= 160 then intentMatchSum = intentMatchSum + 1 end
            else
                intentMatchSum = intentMatchSum + 0.5
            end
        end

        if (agent.hp or 0) <= 0 then break end
    end

    local dmgTaken = agent.damageTaken or 0
    local actualDodged = (dmgTaken < 1) and shotsDodged or math.max(0, shotsDodged - 1)
    local stats = {
        arrived = arrived,
        alive = (agent.hp or 0) > 0,
        startDist = startDist,
        bestDist = bestDist,
        arriveFrac = arriveTime / Constants.NN_LOCO_EPISODE_SECONDS,
        dmgFrac = dmgTaken / math.max(1, agent.maxHP or 100),
        uniqueTiles = uniqueTiles,
        shotsDodged = actualDodged,
        isDrillC = (drill == "C"),
        intentMatchFrac = (intentTicks > 0) and (intentMatchSum / intentTicks) or 0,
        isFlying = isFlying,
        fuelEmptyTicks = fuelEmptyTicks,
    }
    return NNComponentTrainer.computeLocoReward(stats), stats
end

function NNComponentTrainer.evaluateLocoValidation(weights, locoId, seedBase)
    seedBase = seedBase or 91000
    local sumFit, arrivals, survives, sumDmg = 0, 0, 0, 0
    local n = #NNTrainer.ARENA_ARCHETYPES
    for i = 1, n do
        local drill = (i % 4 == 1) and "A" or ((i % 4 == 2) and "B" or ((i % 4 == 3) and "C" or "D"))
        local fit, st = NNComponentTrainer.runLocoEpisode(weights, locoId, seedBase + i * 313, {
            archIdx = i, drillOverride = drill, disableNoJump = false,
        })
        sumFit = sumFit + fit
        if st.arrived or (drill == "C" and st.intentMatchFrac > 0.5) then arrivals = arrivals + 1 end
        if st.alive then survives = survives + 1 end
        sumDmg = sumDmg + st.dmgFrac
    end
    return sumFit / n, arrivals / n, survives / n, sumDmg / n
end

-- Real DAgger warm-start for a locomotion brain (beta 0.9 -> 0.0, per-episode AdamW, weighted primary outs)
local function distillLocomotion(bundle, locoId, numEpochs)
    local spec = NNComponentBundle.SPECS[locoId]
    local layout = spec.layout
    local opt = NNEngine.newESOptimizer(bundle.brains[locoId], 4411, layout)
    local grad = ffi.new("double[?]", layout.totalParams)
    local targetBuf = ffi.new("float[?]", layout.nOut)
    local lw = ffi.new("float[?]", layout.nOut)
    for j = 0, layout.nOut - 1 do lw[j] = 1.0 end
    if locoId == "loco_walk" then
        lw[0] = 2.5; lw[1] = 2.0; lw[2] = 2.5
    else
        lw[0] = 2.5; lw[1] = 2.5; lw[2] = 1.5
    end
    local nParams = layout.totalParams
    local lr = 0.022
    local epsPerEpoch = 4
    for ep = 1, numEpochs do
        local beta = math.max(0.0, 0.9 * (1.0 - (ep - 1) / math.max(1, numEpochs - 1)))
        local epLR = lr / (1.0 + (ep - 1) * 0.04)
        for a = 1, epsPerEpoch do
            for i = 0, nParams - 1 do grad[i] = 0.0 end
            local samples = 0
            NNComponentTrainer.runLocoEpisode(opt.mean, locoId, ep * 197 + a * 41, {
                daggerBeta = beta,
                onTeacherStep = function(world, actor, ctx, goalInfo, intentBus, brain)
                    queryLocoTeacher(world, actor, ctx, goalInfo, intentBus, locoId, targetBuf)
                    NNEngine.backwardStep(brain, targetBuf, lw, grad, false)
                    samples = samples + 1
                    return targetBuf
                end,
            })
            if samples > 0 then
                NNEngine.applyAdamWGrad(opt, grad, epLR, samples, 0.0)
            end
        end
    end
    bundle.brains[locoId] = NNEngine.cloneWeights(opt.mean, layout)
    bundle.anchors[locoId] = NNEngine.cloneWeights(opt.mean, layout)
end

function NNComponentTrainer.trainLocomotion(bundle, locoId, opts)
    opts = opts or {}
    local spec = NNComponentBundle.SPECS[locoId]
    local layout = spec.layout
    local dEpochs = opts.daggerEpochs or Constants.NN_COMP_DAGGER_EPOCHS
    local esGens = opts.esGens or Constants.NN_COMP_PHASE1_GENS
    local pairsPerGen = opts.pairs or Constants.NN_COMP_ES_PAIRS
    local arenasPerEval = opts.arenas or 3

    local preW = NNEngine.cloneWeights(bundle.brains[locoId], layout)
    local bFit, bArr, bSurv, bDmg = NNComponentTrainer.evaluateLocoValidation(bundle.brains[locoId], locoId)
    print(string.format("[PHASE 1 | %s] BEFORE -> valFit=%+6.1f | arr=%3.0f%% | surv=%3.0f%% | dmg=%3.0f%%",
        locoId, bFit, bArr * 100, bSurv * 100, bDmg * 100))

    if dEpochs > 0 then
        distillLocomotion(bundle, locoId, dEpochs)
        local dFit, dArr, dSurv, dDmg = NNComponentTrainer.evaluateLocoValidation(bundle.brains[locoId], locoId)
        local kept = (dFit >= bFit)
        if kept then
            bFit, bArr, bSurv, bDmg = dFit, dArr, dSurv, dDmg
        else
            bundle.brains[locoId] = NNEngine.cloneWeights(preW, layout)
            bundle.anchors[locoId] = NNEngine.cloneWeights(preW, layout)
        end
        print(string.format("[PHASE 1 | %s] DAGGER(%d) -> valFit=%+6.1f | arr=%3.0f%% | surv=%3.0f%% | dmg=%3.0f%% (%s)",
            locoId, dEpochs, dFit, dArr * 100, dSurv * 100, dDmg * 100, kept and "KEPT" or "REVERTED"))
    end

    local opt = NNEngine.newESOptimizer(bundle.brains[locoId], 5501 + (locoId == "loco_fly" and 17 or 0), layout)
    opt.esSigma = opts.sigma or 0.035
    opt.esLR = opts.lr or 0.025
    opt.bestFitness = bFit
    local bestW = NNEngine.cloneWeights(bundle.brains[locoId], layout)

    for g = 1, esGens do
        local t0 = os.clock()
        local baseSeeds = {}
        for a = 1, arenasPerEval do baseSeeds[a] = NNEngine.nextSeed(opt) end
        local results = {}
        for p = 1, pairsPerGen do
            local pSeed = NNEngine.nextSeed(opt)
            local fPos, fNeg = 0, 0
            local wPos = NNEngine.sampleCandidate(opt, pSeed, 1.0)
            for a = 1, arenasPerEval do fPos = fPos + NNComponentTrainer.runLocoEpisode(wPos, locoId, baseSeeds[a]) end
            local wNeg = NNEngine.sampleCandidate(opt, pSeed, -1.0)
            for a = 1, arenasPerEval do fNeg = fNeg + NNComponentTrainer.runLocoEpisode(wNeg, locoId, baseSeeds[a]) end
            results[p] = { seed = pSeed, fitPos = fPos / arenasPerEval, fitNeg = fNeg / arenasPerEval }
        end
        local meanFit, genBest = NNEngine.applyESUpdate(opt, results)
        if g % 4 == 0 or g == esGens then
            local vFit, vArr, vSurv, vDmg = NNComponentTrainer.evaluateLocoValidation(opt.mean, locoId)
            if vFit >= opt.bestFitness then
                opt.bestFitness = vFit
                bestW = NNEngine.cloneWeights(opt.mean, layout)
                bArr, bSurv, bDmg = vArr, vSurv, vDmg
            end
            print(string.format("  [P1 %s GEN %02d] mean=%+6.1f | best=%+6.1f | valFit=%+6.1f | arr=%3.0f%% | surv=%3.0f%% | %.2fs",
                locoId, g, meanFit, genBest, vFit, vArr * 100, vSurv * 100, os.clock() - t0))
            io.flush()
        end
    end

    bundle.brains[locoId] = NNEngine.cloneWeights(bestW, layout)
    bundle.anchors[locoId] = NNEngine.cloneWeights(bestW, layout)
    bundle.meta.perBrain[locoId] = {
        phase = 1, gen = esGens, valFit = opt.bestFitness, valMetric = bArr,
    }
    print(string.format("[PHASE 1 | %s] BEST   -> valFit=%+6.1f | arr=%3.0f%% | surv=%3.0f%% | dmg=%3.0f%%",
        locoId, opt.bestFitness, bArr * 100, bSurv * 100, bDmg * 100))
    return opt.bestFitness, bArr, bSurv, bDmg
end

-- =============================================================================
-- JOINT COMPOSITE ARENA EPISODE (Used by Phase 2 Combat & Phase 3 Joint Rounds)
-- =============================================================================
local function computeRoleReward(agent, opponent, ally, elapsedSec, rewardProfile)
    local maxHP = math.max(1, agent.maxHP or 100)
    local oppMaxHP = math.max(1, (opponent and opponent.maxHP) or 100)
    local dealtFrac = (agent.damageDealt or 0) / oppMaxHP
    local takenFrac = (agent.damageTaken or 0) / maxHP
    local allyDmgFrac = (agent.allyDamageDealt or 0) / math.max(1, (ally and ally.maxHP) or 100)
    local killed = (opponent and (opponent.hp or 0) <= 0 and dealtFrac >= 0.05) and 1 or 0
    local died = (agent.hp or 0) <= 0 and 1 or 0
    local allyAlive = (ally and (ally.hp or 0) > 0) and 1 or 0

    if rewardProfile == "guard" then
        -- Guards: keep ally alive > stay alive > defeat enemies; zero friendly fire!
        return dealtFrac * 150.0 + killed * 240.0
            + (ally and (allyAlive * 180.0 - allyDmgFrac * 260.0) or 0.0)
            - takenFrac * 110.0 - died * 360.0 - elapsedSec * 1.0
    elseif rewardProfile == "bomber" then
        -- Bomber Probes: maximize enemy blast damage, minimize ally blast damage!
        return dealtFrac * 260.0 + killed * 260.0
            - allyDmgFrac * 300.0
            - elapsedSec * 1.2
    else
        return dealtFrac * 210.0 + killed * 300.0
            - takenFrac * 110.0 - died * 360.0 - elapsedSec * 1.0
    end
end

function NNComponentTrainer.runJointEpisode(bundle, baseId, epSeed, opts)
    opts = opts or {}
    local rng = Random.new(epSeed or 202)
    local archIdx = opts.archIdx or rng:int(1, #NNTrainer.ARENA_ARCHETYPES)
    local arch = NNTrainer.ARENA_ARCHETYPES[archIdx]
    local world = NNTrainer.buildArenaWorld(epSeed, nil, arch, opts.forceLevel, opts.forceGravMult)
    local ctx = { world = world, projectiles = {}, enemies = {}, guards = {}, allies = {} }

    local def = opts.def or Creatures.get(baseId or "humanoid")
    local rewardProfile = (def.brains and def.brains.rewardProfile) or "standard"
    local isBomber = (def.tags and def.tags.hasExplosiveCore) or false
    local isGuard = (rewardProfile == "guard")
    local sideLeft = (rng:next() < 0.5)
    local spawnA = sideLeft and world.spawnA or world.spawnB
    local spawnB = sideLeft and world.spawnB or world.spawnA

    local forceWpn = opts.forceWeaponSub
    if not forceWpn and (def.creatureClass == "geared") then
        forceWpn = ItemsData.RANGED_TYPES[((epSeed or 0) % #ItemsData.RANGED_TYPES) + 1].sub
    end

    local agent = NNComponentTrainer.spawnComponentFighter(world, spawnA.x, spawnA.y, Factions.ID.CORPORATE, epSeed + 17, def.id, {
        def = def, randomizeMults = (opts.randomizeMults ~= false), forceWeaponSub = forceWpn,
    })
    local comp = NNComponentBundle.newCompositeBrain(def, bundle, opts.weightOverrides)

    local isMelee = (def.aiBehavior == "melee_leap")
    -- Guarantee viewport engagement span at t=0 (eliminates blind zero-variance flatlines)
    local spawnBX, spawnBY = spawnB.x, spawnB.y
    local minSpan = (isMelee or isBomber) and 220 or 320
    local maxSpan = (isMelee or isBomber) and 460 or 760
    local curSpan = math.abs(spawnBX - spawnA.x)
    if curSpan > maxSpan or curSpan < minSpan then
        local dirSign = sideLeft and 1 or -1
        local wantSpan = rng:int(minSpan, maxSpan)
        local candTx = clamp(math.floor((spawnA.x + dirSign * wantSpan) / world.TILE), 4, world.W - 5)
        spawnBX = (candTx + 0.5) * world.TILE
        spawnBY = NNTrainer.ArenaSim.findSafeFloorY(world, candTx, spawnA.y)
    end

    local oppBase = opts.oppBaseId or (isBomber and "humanoid" or ((rng:next() < 0.25) and "stalker" or ((rng:next() < 0.25) and "drone" or "humanoid")))
    local opponent = NNComponentTrainer.spawnComponentFighter(world, spawnBX, spawnBY, Factions.ID.HOSTILE, epSeed + 53, oppBase, {
        randomizeMults = false,
    })
    local fighters = { agent, opponent }
    local ally = nil
    local extraEnemies = {}

    if isGuard or isBomber then
        local allyX = clamp(spawnA.x + (sideLeft and -115 or 115), 4 * world.TILE, (world.W - 5) * world.TILE)
        local allyY = NNTrainer.ArenaSim.findSafeFloorY(world, math.floor(allyX / world.TILE), spawnA.y)
        ally = NNComponentTrainer.spawnComponentFighter(world, allyX, allyY, Factions.ID.CORPORATE, epSeed + 71, "humanoid", {
            withGear = true,
        })
        fighters[#fighters + 1] = ally
        ctx.allies[#ctx.allies + 1] = ally
    end
    if isBomber then
        local e2X = clamp(spawnBX + (sideLeft and 48 or -48), 4 * world.TILE, (world.W - 5) * world.TILE)
        local e2Y = NNTrainer.ArenaSim.findSafeFloorY(world, math.floor(e2X / world.TILE), spawnBY)
        local e2 = NNComponentTrainer.spawnComponentFighter(world, e2X, e2Y, Factions.ID.HOSTILE, epSeed + 89, "humanoid", { withGear = false })
        fighters[#fighters + 1] = e2
        extraEnemies[#extraEnemies + 1] = e2
    end
    ctx.enemies = { opponent }
    for i = 1, #extraEnemies do ctx.enemies[#ctx.enemies + 1] = extraEnemies[i] end
    ctx.guards = { agent }

    local stepDt = Constants.NN_SIM_DT
    local epSecs = opts.episodeSeconds or 8.5
    local maxSteps = math.floor(epSecs / stepDt)
    local tNow = 0
    local startDist = math.max(100, math.sqrt((opponent.x - agent.x) ^ 2 + (opponent.y - agent.y) ^ 2))
    local bestDist = startDist
    local aimTrackScore = 0.0
    local armedSafeNearEnemy = false

    for s = 1, maxSteps do
        tNow = s * stepDt
        local dx = WorldGrid.shortestHorizontalDistance(opponent.x, agent.x, world)
        local dy = (opponent.y - opponent.h * 0.5) - (agent.y - agent.h * 0.5)
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist < bestDist then bestDist = dist end
        local hasLOS = AIPerception.hasLineOfSight(world, agent.x, agent.y - agent.h * 0.5, opponent.x, opponent.y - opponent.h * 0.5)
        local info = {
            target = opponent, visible = (opponent.hp > 0) and (math.abs(dx) <= Constants.NN_SIGHT_HALF_W and math.abs(dy) <= Constants.NN_SIGHT_HALF_H),
            hasLOS = hasLOS, dx = dx, dy = dy, dist = dist, ally = ally,
        }
        local prevDec = comp.decisionTimer
        local cmd = NNComponentSensors.stepCompositeCommand(world, agent, ctx, info, comp, stepDt)
        if opts.onTeacherStep and (prevDec - stepDt <= 0 or s == 1) and comp.combatBrain then
            local teacherOut = opts.onTeacherStep(world, agent, ctx, info, comp.combatId, comp.combatBrain)
            if teacherOut and opts.daggerBeta and (rng:next() < opts.daggerBeta) then
                NNComponentSensors.DECODERS[comp.combatId](agent, teacherOut, cmd, comp.intentBus)
            end
        end
        if hasLOS and (not isMelee) and (not isBomber) and dist > 20 and cmd.aimAngle then
            local ux, uy = dx / dist, dy / dist
            local cosA = ux * math.cos(cmd.aimAngle) + uy * math.sin(cmd.aimAngle)
            if cosA > 0 then
                local c2 = cosA * cosA
                aimTrackScore = aimTrackScore + (c2 * c2) * 4.5 * stepDt
            end
        end

        agent:tickTimers(stepDt)
        agent.aimAngle = cmd.aimAngle or agent.aimAngle
        NNTrainer.ArenaSim.stepNeuralStalkerPounce(agent, cmd, stepDt)

        local contact
        if agent.flying then
            contact = AIController.executeFlying(world, agent, cmd, stepDt, 1.0)
        else
            contact = AIController.executeGround(world, agent, cmd, stepDt, 1.0, Constants.CREATURE_GROUND_ACCEL)
        end
        NNTrainer.ArenaSim.applyArenaTileDamage(world, agent, contact)
        -- Bomber respects explicit neural fuse arm (detonateArenaBlast already attributes allyDamageDealt!)
        if isBomber then
            if cmd.fire and not agent.detonateTimer and not agent._detonated then
                agent.detonateTimer = Constants.BOMBER_PROBE_FUSE
                local allyNear = ally and ((ally.x - agent.x) ^ 2 + (ally.y - agent.y) ^ 2 <= Constants.BOMBER_PROBE_BLAST_RADIUS ^ 2)
                if dist <= Constants.BOMBER_PROBE_TRIGGER_DIST and not allyNear then
                    armedSafeNearEnemy = true
                end
            end
            if (agent.hp or 0) <= 0 and not agent._detonated then
                agent._detonated = true
                local payload = (agent.shotEnergy or Constants.WEAPON_RAW_DPS_BASE) * Constants.BOMBER_PROBE_BLAST_MULT
                NNTrainer.ArenaSim.detonateArenaBlast(world, ctx, fighters, agent.x, agent.y - agent.h * 0.5, payload, Constants.BOMBER_PROBE_BLAST_RADIUS, 1.0, agent.penetration, agent, true, agent, nil)
            elseif agent.detonateTimer and not agent._detonated then
                agent.detonateTimer = agent.detonateTimer - stepDt
                if agent.detonateTimer <= 0 then
                    agent._detonated = true; agent.hp = 0; agent.detonateTimer = nil
                    local payload = (agent.shotEnergy or Constants.WEAPON_RAW_DPS_BASE) * Constants.BOMBER_PROBE_BLAST_MULT
                    NNTrainer.ArenaSim.detonateArenaBlast(world, ctx, fighters, agent.x, agent.y - agent.h * 0.5, payload, Constants.BOMBER_PROBE_BLAST_RADIUS, 1.0, agent.penetration, agent, true, agent, nil)
                end
            end
        else
            NNTrainer.ArenaSim.stepArenaActorWeapons(world, ctx, fighters, agent, opponent, hasLOS, dist, cmd.fire, stepDt, true)
        end

        -- Opponent sparring bot
        if opponent.hp > 0 then
            local odx = WorldGrid.shortestHorizontalDistance(agent.x, opponent.x, world)
            local ody = (agent.y - agent.h * 0.5) - (opponent.y - opponent.h * 0.5)
            local od = math.sqrt(odx * odx + ody * ody)
            local oLOS = AIPerception.hasLineOfSight(world, opponent.x, opponent.y - opponent.h * 0.5, agent.x, agent.y - agent.h * 0.5)
            NNTrainer.ArenaSim.stepSparringBot(world, opponent, ctx, agent, oLOS, odx, ody, od, stepDt,
                opts.botFireMult or 1.25, opts.botSpeed or 0.72, opts.botJitter or 0.08)
            NNTrainer.ArenaSim.stepArenaActorWeapons(world, ctx, fighters, opponent, agent, oLOS, od, opponent._botFire, stepDt, false)
        end

        -- Ally & extra enemy simple bots
        if ally and ally.hp > 0 and opponent.hp > 0 then
            local adx = WorldGrid.shortestHorizontalDistance(opponent.x, ally.x, world)
            local ady = (opponent.y - opponent.h * 0.5) - (ally.y - ally.h * 0.5)
            local ad = math.sqrt(adx * adx + ady * ady)
            local aLOS = AIPerception.hasLineOfSight(world, ally.x, ally.y - ally.h * 0.5, opponent.x, opponent.y - opponent.h * 0.5)
            NNTrainer.ArenaSim.stepSparringBot(world, ally, ctx, opponent, aLOS, adx, ady, ad, stepDt, 1.5, 0.55, 0.12)
            NNTrainer.ArenaSim.stepArenaActorWeapons(world, ctx, fighters, ally, opponent, aLOS, ad, ally._botFire, stepDt, false)
        end
        for ei = 1, #extraEnemies do
            local ee = extraEnemies[ei]
            if ee.hp > 0 and agent.hp > 0 then
                local edx = WorldGrid.shortestHorizontalDistance(agent.x, ee.x, world)
                local edy = (agent.y - agent.h * 0.5) - (ee.y - ee.h * 0.5)
                local ed = math.sqrt(edx * edx + edy * edy)
                local eLOS = AIPerception.hasLineOfSight(world, ee.x, ee.y - ee.h * 0.5, agent.x, agent.y - agent.h * 0.5)
                NNTrainer.ArenaSim.stepSparringBot(world, ee, ctx, agent, eLOS, edx, edy, ed, stepDt, 1.5, 0.65, 0.10)
                NNTrainer.ArenaSim.stepArenaActorWeapons(world, ctx, fighters, ee, agent, eLOS, ed, ee._botFire, stepDt, false)
            end
        end

        NNTrainer.ArenaSim.stepArenaProjectiles(world, ctx, fighters, stepDt)

        for fi = 1, #fighters do
            for fj = fi + 1, #fighters do
                NNTrainer.ArenaSim.resolveArenaBodyContact(world, fighters[fi], fighters[fj])
            end
        end

        if (agent.hp or 0) <= 0 or (opponent.hp or 0) <= 0 then break end
    end

    local oppMax = math.max(1, opponent.maxHP or 100)
    local dmgFrac = clamp((agent.damageDealt or 0) / oppMax, 0.0, 2.5)
    local won = (opponent.hp or 0) <= 0 and ((agent.hp or 0) > 0 or isBomber)
    local allySafe = (not ally) or ((agent.allyDamageDealt or 0) < 5)
    local fit = computeRoleReward(agent, opponent, ally, tNow, rewardProfile)
    if opts.useShaping then
        local closeFrac = clamp((startDist - bestDist) / math.max(100, startDist), -0.3, 1.0)
        if isMelee then
            fit = fit + closeFrac * 55.0
        elseif isBomber then
            fit = fit + closeFrac * 65.0 + (armedSafeNearEnemy and 45.0 or 0.0)
        else
            fit = fit + math.max(0.0, closeFrac) * 25.0 + math.min(30.0, aimTrackScore)
        end
    end
    return fit, { dmgFrac = dmgFrac, won = won, alive = (agent.hp or 0) > 0, allySafe = allySafe }
end

local COMBAT_ROSTERS = {
    combat_ranged = { "humanoid", "guard", "drone" },
    combat_melee = { "stalker" },
    combat_bomber = { "bomber_probe" },
}

function NNComponentTrainer.evaluateCombatValidation(bundle, combatId, seedBase, weightOverrides)
    seedBase = seedBase or 95000
    local roster = COMBAT_ROSTERS[combatId]
    local n = #NNTrainer.ARENA_ARCHETYPES
    local sumFit, sumDmg, wins, allySafe = 0, 0, 0, 0
    for i = 1, n do
        local baseId = roster[((i - 1) % #roster) + 1]
        local fit, st = NNComponentTrainer.runJointEpisode(bundle, baseId, seedBase + i * 271, {
            archIdx = i, randomizeMults = false, weightOverrides = weightOverrides, useShaping = false,
        })
        sumFit = sumFit + fit
        sumDmg = sumDmg + math.min(1.0, st.dmgFrac)
        if st.won then wins = wins + 1 end
        if st.allySafe then allySafe = allySafe + 1 end
    end
    return sumFit / n, sumDmg / n, wins / n, allySafe / n
end

local function distillCombat(bundle, combatId, numEpochs)
    local spec = NNComponentBundle.SPECS[combatId]
    local layout = spec.layout
    local roster = COMBAT_ROSTERS[combatId]
    local opt = NNEngine.newESOptimizer(bundle.brains[combatId], 7711, layout)
    local grad = ffi.new("double[?]", layout.totalParams)
    local targetBuf = ffi.new("float[?]", layout.nOut)
    local lw = ffi.new("float[?]", layout.nOut)
    for j = 0, layout.nOut - 1 do lw[j] = 1.0 end
    lw[0] = 2.5; lw[1] = 2.5; lw[2] = 2.5 -- aim/dive + primary fire/pounce/fuse
    local lr = 0.022
    for ep = 1, numEpochs do
        local beta = math.max(0.0, 0.9 * (1.0 - (ep - 1) / math.max(1, numEpochs - 1)))
        local epLR = lr / (1.0 + (ep - 1) * 0.04)
        for a = 1, #roster do
            for i = 0, layout.totalParams - 1 do grad[i] = 0.0 end
            local samples = 0
            NNComponentTrainer.runJointEpisode(bundle, roster[a], ep * 223 + a * 53, {
                daggerBeta = beta,
                weightOverrides = { [combatId] = opt.mean },
                onTeacherStep = function(world, actor, ctx, info, cId, brain)
                    if cId == combatId then
                        queryCombatTeacher(world, actor, ctx, info, combatId, targetBuf)
                        NNEngine.backwardStep(brain, targetBuf, lw, grad, false)
                        samples = samples + 1
                        return targetBuf
                    end
                end,
            })
            if samples > 0 then
                NNEngine.applyAdamWGrad(opt, grad, epLR, samples, 0.0)
            end
        end
    end
    bundle.brains[combatId] = NNEngine.cloneWeights(opt.mean, layout)
    bundle.anchors[combatId] = NNEngine.cloneWeights(opt.mean, layout)
end

-- =============================================================================
-- PHASE 2: ISOLATED COMBAT PRE-TRAINING (Frozen Phase-1 Locomotion!)
-- =============================================================================
function NNComponentTrainer.trainCombat(bundle, combatId, opts)
    opts = opts or {}
    local spec = NNComponentBundle.SPECS[combatId]
    local layout = spec.layout
    local roster = COMBAT_ROSTERS[combatId]
    local dEpochs = opts.daggerEpochs or Constants.NN_COMP_DAGGER_EPOCHS
    local esGens = opts.esGens or Constants.NN_COMP_PHASE2_GENS
    local pairsPerGen = opts.pairs or Constants.NN_COMP_ES_PAIRS
    local arenasPerEval = opts.arenas or 3

    local locoSnapWalk = NNEngine.cloneWeights(bundle.brains.loco_walk, NNComponentBundle.SPECS.loco_walk.layout)
    local locoSnapFly = NNEngine.cloneWeights(bundle.brains.loco_fly, NNComponentBundle.SPECS.loco_fly.layout)

    local preW = NNEngine.cloneWeights(bundle.brains[combatId], layout)
    local bFit, bDmg, bWin, bAlly = NNComponentTrainer.evaluateCombatValidation(bundle, combatId)
    print(string.format("[PHASE 2 | %s] BEFORE -> valFit=%+6.1f | dmg=%3.0f%% | win=%3.0f%% | allySafe=%3.0f%%",
        combatId, bFit, bDmg * 100, bWin * 100, bAlly * 100))

    if dEpochs > 0 then
        distillCombat(bundle, combatId, dEpochs)
        local dFit, dDmg, dWin, dAlly = NNComponentTrainer.evaluateCombatValidation(bundle, combatId)
        local kept = (dFit >= bFit)
        if kept then
            bFit, bDmg, bWin, bAlly = dFit, dDmg, dWin, dAlly
        else
            bundle.brains[combatId] = NNEngine.cloneWeights(preW, layout)
            bundle.anchors[combatId] = NNEngine.cloneWeights(preW, layout)
        end
        print(string.format("[PHASE 2 | %s] DAGGER(%d) -> valFit=%+6.1f | dmg=%3.0f%% | win=%3.0f%% | allySafe=%3.0f%% (%s)",
            combatId, dEpochs, dFit, dDmg * 100, dWin * 100, dAlly * 100, kept and "KEPT" or "REVERTED"))
    end

    local opt = NNEngine.newESOptimizer(bundle.brains[combatId], 8801 + #combatId * 13, layout)
    opt.esSigma = opts.sigma or 0.035
    opt.esLR = opts.lr or 0.025
    opt.bestFitness = bFit
    local bestW = NNEngine.cloneWeights(bundle.brains[combatId], layout)

    for g = 1, esGens do
        local t0 = os.clock()
        local baseSeeds, baseIds = {}, {}
        for a = 1, arenasPerEval do
            baseSeeds[a] = NNEngine.nextSeed(opt)
            baseIds[a] = roster[((g + a) % #roster) + 1]
        end
        local results = {}
        for p = 1, pairsPerGen do
            local pSeed = NNEngine.nextSeed(opt)
            local fPos, fNeg = 0, 0
            local wPos = NNEngine.sampleCandidate(opt, pSeed, 1.0)
            for a = 1, arenasPerEval do
                fPos = fPos + NNComponentTrainer.runJointEpisode(bundle, baseIds[a], baseSeeds[a], { weightOverrides = { [combatId] = wPos }, useShaping = true })
            end
            local wNeg = NNEngine.sampleCandidate(opt, pSeed, -1.0)
            for a = 1, arenasPerEval do
                fNeg = fNeg + NNComponentTrainer.runJointEpisode(bundle, baseIds[a], baseSeeds[a], { weightOverrides = { [combatId] = wNeg }, useShaping = true })
            end
            results[p] = { seed = pSeed, fitPos = fPos / arenasPerEval, fitNeg = fNeg / arenasPerEval }
        end
        local meanFit, genBest = NNEngine.applyESUpdate(opt, results)
        -- Assert Locomotion brains remained strictly untouched!
        NNComponentBundle.assertFrozenUnchanged(locoSnapWalk, bundle.brains.loco_walk, NNComponentBundle.SPECS.loco_walk.layout, "loco_walk")
        NNComponentBundle.assertFrozenUnchanged(locoSnapFly, bundle.brains.loco_fly, NNComponentBundle.SPECS.loco_fly.layout, "loco_fly")

        if g % 4 == 0 or g == esGens then
            local vFit, vDmg, vWin, vAlly = NNComponentTrainer.evaluateCombatValidation(bundle, combatId, 95000, { [combatId] = opt.mean })
            if vFit >= opt.bestFitness then
                opt.bestFitness = vFit
                bestW = NNEngine.cloneWeights(opt.mean, layout)
                bDmg, bWin, bAlly = vDmg, vWin, vAlly
            end
            print(string.format("  [P2 %s GEN %02d] mean=%+6.1f | best=%+6.1f | valFit=%+6.1f | dmg=%3.0f%% | win=%3.0f%% | allySafe=%3.0f%% | %.2fs",
                combatId, g, meanFit, genBest, vFit, vDmg * 100, vWin * 100, vAlly * 100, os.clock() - t0))
            io.flush()
        end
    end

    bundle.brains[combatId] = NNEngine.cloneWeights(bestW, layout)
    bundle.anchors[combatId] = NNEngine.cloneWeights(bestW, layout)
    bundle.meta.perBrain[combatId] = {
        phase = 2, gen = esGens, valFit = opt.bestFitness, valMetric = bWin,
    }
    print(string.format("[PHASE 2 | %s] BEST   -> valFit=%+6.1f | dmg=%3.0f%% | win=%3.0f%% | allySafe=%3.0f%%",
        combatId, opt.bestFitness, bDmg * 100, bWin * 100, bAlly * 100))
    return opt.bestFitness, bDmg, bWin, bAlly
end

-- =============================================================================
-- PHASE 3: JOINT ALTERNATING-FREEZE CO-EVOLUTION
--   Half A: Combat Active, Locomotion strictly FROZEN (maxAbsDelta == 0.0)
--   Half B: Locomotion Active (85% Joint Combat + 15% Phase-1 A->B Retention
--           + Prior-Anchor Pull), Combat strictly FROZEN (maxAbsDelta == 0.0)
-- =============================================================================
local LOCO_ROSTERS = {
    loco_walk = { "humanoid", "guard", "stalker" },
    loco_fly = { "drone", "bomber_probe" },
}

-- Runs one alternating half-round for a single active brain while verifying all frozen partners stay bit-exact.
function NNComponentTrainer.runAlternatingRound(bundle, activeId, frozenIds, roundGens, opts)
    opts = opts or {}
    local spec = NNComponentBundle.SPECS[activeId]
    local layout = spec.layout
    local isLoco = (spec.kind == "loco")
    local roster = isLoco and LOCO_ROSTERS[activeId] or COMBAT_ROSTERS[activeId]
    local pairsPerGen = opts.pairs or Constants.NN_COMP_ES_PAIRS
    local arenasPerEval = opts.arenas or 3
    local retFrac = isLoco and (opts.retentionFrac or Constants.NN_JOINT_RETENTION_FRAC) or 0.0

    -- Snapshot every frozen brain for bit-exact immutability assertion
    local frozenSnaps = {}
    for _, fid in ipairs(frozenIds) do
        local fSpec = NNComponentBundle.SPECS[fid]
        frozenSnaps[fid] = NNEngine.cloneWeights(bundle.brains[fid], fSpec.layout)
    end

    local opt = NNEngine.newESOptimizer(bundle.brains[activeId], (opts.seed or 33001) + #activeId * 31, layout)
    opt.fineTune = true
    opt.esSigma = opts.sigma or 0.012
    opt.esLR = opts.lr or 0.006
    opt.anchorWeights = bundle.anchors[activeId] and NNEngine.cloneWeights(bundle.anchors[activeId], layout) or nil

    local function evalActive(w)
        local sum = 0
        local ov = { [activeId] = w }
        local nEval = 12
        for i = 1, nEval do
            sum = sum + NNComponentTrainer.runJointEpisode(bundle, roster[((i - 1) % #roster) + 1], 97000 + i * 191, {
                weightOverrides = ov, randomizeMults = false, useShaping = false,
            })
        end
        if isLoco then
            local lFit = NNComponentTrainer.evaluateLocoValidation(w, activeId, 91000)
            return sum / nEval, lFit
        end
        return sum / nEval, nil
    end

    local beforeJoint, beforeLoco = evalActive(bundle.brains[activeId])
    local bestW = NNEngine.cloneWeights(bundle.brains[activeId], layout)
    local bestJoint = beforeJoint
    local bestLoco = beforeLoco
    local promoted = false
    local midGen = math.max(1, math.floor(roundGens / 2))
    local maxFrozenDelta = 0.0

    for g = 1, roundGens do
        local baseSeeds, baseIds = {}, {}
        for a = 1, arenasPerEval do
            baseSeeds[a] = NNEngine.nextSeed(opt)
            baseIds[a] = roster[((g + a) % #roster) + 1]
        end
        local doRetention = isLoco and (retFrac > 0) and (g % 3 == 0)
        local retSeed = doRetention and NNEngine.nextSeed(opt) or nil

        local results = {}
        for p = 1, pairsPerGen do
            local pSeed = NNEngine.nextSeed(opt)
            local fPos, fNeg = 0, 0
            local wPos = NNEngine.sampleCandidate(opt, pSeed, 1.0)
            for a = 1, arenasPerEval do
                fPos = fPos + NNComponentTrainer.runJointEpisode(bundle, baseIds[a], baseSeeds[a], { weightOverrides = { [activeId] = wPos }, useShaping = true })
            end
            fPos = fPos / arenasPerEval
            if doRetention then
                local rPos = NNComponentTrainer.runLocoEpisode(wPos, activeId, retSeed)
                fPos = fPos * (1.0 - retFrac) + rPos * retFrac
            end

            local wNeg = NNEngine.sampleCandidate(opt, pSeed, -1.0)
            for a = 1, arenasPerEval do
                fNeg = fNeg + NNComponentTrainer.runJointEpisode(bundle, baseIds[a], baseSeeds[a], { weightOverrides = { [activeId] = wNeg }, useShaping = true })
            end
            fNeg = fNeg / arenasPerEval
            if doRetention then
                local rNeg = NNComponentTrainer.runLocoEpisode(wNeg, activeId, retSeed)
                fNeg = fNeg * (1.0 - retFrac) + rNeg * retFrac
            end
            results[p] = { seed = pSeed, fitPos = fPos, fitNeg = fNeg }
        end

        NNEngine.applyESUpdate(opt, results)
        -- Bit-exact verification that every frozen brain stayed untouched!
        for _, fid in ipairs(frozenIds) do
            local fSpec = NNComponentBundle.SPECS[fid]
            local d = NNComponentBundle.assertFrozenUnchanged(frozenSnaps[fid], bundle.brains[fid], fSpec.layout, fid)
            if d > maxFrozenDelta then maxFrozenDelta = d end
        end

        if g == midGen or g == roundGens then
            local candJoint, candLoco = evalActive(opt.mean)
            local locoOk = (not isLoco) or (candLoco >= beforeLoco - 20.0)
            if candJoint >= bestJoint and locoOk then
                bestW = NNEngine.cloneWeights(opt.mean, layout)
                bestJoint = candJoint
                bestLoco = candLoco
                promoted = true
            end
        end
    end

    local afterJoint, afterLoco = bestJoint, bestLoco
    bundle.brains[activeId] = bestW
    local prevGen = (bundle.meta.perBrain[activeId] and bundle.meta.perBrain[activeId].gen) or 0
    bundle.meta.perBrain[activeId] = {
        phase = 3, gen = prevGen + roundGens, valFit = bestJoint, valMetric = promoted and 1 or 0,
    }
    return beforeJoint, afterJoint, bestJoint, maxFrozenDelta, promoted, beforeLoco, afterLoco
end

function NNComponentTrainer.trainJointAlternating(bundle, opts)
    opts = opts or {}
    local cycles = opts.cycles or Constants.NN_JOINT_CYCLES
    local roundGens = opts.roundGens or Constants.NN_JOINT_ROUND_GENS
    local sigmas = { 0.020, 0.014, 0.008 }
    local lrs = { 0.012, 0.008, 0.004 }
    local locoIds = { "loco_walk", "loco_fly" }
    local combatIds = { "combat_ranged", "combat_melee", "combat_bomber" }

    for c = 1, cycles do
        local sig = sigmas[math.min(c, #sigmas)]
        local lr = lrs[math.min(c, #lrs)]
        print(string.format("\n[PHASE 3 | CYCLE %d/%d] sigma=%.3f lr=%.3f | roundGens=%d", c, cycles, sig, lr, roundGens))

        -- Half A: Evolve COMBAT while LOCOMOTION is strictly FROZEN
        for _, cid in ipairs(combatIds) do
            local bef, aft, best, maxD, prom = NNComponentTrainer.runAlternatingRound(bundle, cid, locoIds, roundGens, {
                sigma = sig, lr = lr, pairs = opts.pairs, arenas = opts.arenas, seed = 41000 + c * 1000,
            })
            print(string.format("  [HALF A | ACTIVE %-13s | FROZEN loco_* ] bef=%+6.1f -> aft=%+6.1f | best=%+6.1f | FROZEN maxDelta=%.6f | %s",
                cid, bef, aft, best, maxD, prom and "PROMOTED" or "HELD"))
            io.flush()
        end

        -- Half B: Evolve LOCOMOTION while COMBAT is strictly FROZEN (+ 15% A->B Retention!)
        for _, lid in ipairs(locoIds) do
            local bef, aft, best, maxD, prom, lBef, lAft = NNComponentTrainer.runAlternatingRound(bundle, lid, combatIds, roundGens, {
                sigma = sig, lr = lr, pairs = opts.pairs, arenas = opts.arenas, seed = 51000 + c * 1000,
            })
            print(string.format("  [HALF B | ACTIVE %-13s | FROZEN combat_*] bef=%+6.1f -> aft=%+6.1f | best=%+6.1f | A->B=%+5.1f->%+5.1f | FROZEN maxDelta=%.6f | %s",
                lid, bef, aft, best, lBef or 0, lAft or 0, maxD, prom and "PROMOTED" or "HELD"))
            io.flush()
        end

        bundle.meta.phase = 3
        bundle.meta.jointCyclesDone = (bundle.meta.jointCyclesDone or 0) + 1
        NNComponentBundle.save(bundle)
    end
end

-- =============================================================================
-- ZERO-SHOT VARIANT BENCHMARK (Unseen Component Combinations, 0 Extra Training!)
-- =============================================================================
function NNComponentTrainer.evaluateZeroShotVariants(bundle)
    local variants = {
        CreatureComponents.createVariant(Creatures.get("humanoid"), {
            id = "flying_raider", displayName = "Flying Raider",
            components = { movement = { mode = "fly", fuelMult = 1.0, walkSpeedMult = 0.95 } },
        }),
        CreatureComponents.createVariant(Creatures.get("stalker"), {
            id = "heavy_stalker", displayName = "Heavy Stalker",
            components = { body = { hpMult = 1.35, massMult = 1.35 }, movement = { walkSpeedMult = 0.85 } },
        }),
        CreatureComponents.createVariant(Creatures.get("guard"), {
            id = "fast_guard", displayName = "Fast Guard",
            components = { movement = { walkSpeedMult = 1.25, jumpSpeedMult = 1.20 } },
        }),
        CreatureComponents.createVariant(Creatures.get("humanoid"), {
            id = "crawler_raider", displayName = "Crawler Raider",
            components = { movement = { jumpSpeedMult = 0 } },
        }),
    }
    print("\n=== ZERO-SHOT COMPONENT VARIANT BENCHMARK (0 extra training) ===")
    local report = {}
    for _, vDef in ipairs(variants) do
        local sumFit, sumDmg, wins = 0, 0, 0
        for i = 1, 6 do
            local fit, st = NNComponentTrainer.runJointEpisode(bundle, vDef.id, 99100 + i * 173, {
                def = vDef, archIdx = ((i - 1) % #NNTrainer.ARENA_ARCHETYPES) + 1, randomizeMults = false,
            })
            sumFit = sumFit + fit
            sumDmg = sumDmg + math.min(1.0, st.dmgFrac)
            if st.won then wins = wins + 1 end
        end
        local row = {
            id = vDef.id,
            brains = tostring(vDef.brains.loco) .. " + " .. tostring(vDef.brains.combat),
            fit = sumFit / 6, dmg = sumDmg / 6, win = wins / 6,
        }
        report[#report + 1] = row
        print(string.format("  %-15s | %-28s | fit=%+6.1f | dmg=%3.0f%% | win=%3.0f%%",
            row.id, row.brains, row.fit, row.dmg * 100, row.win * 100))
    end
    return report
end

-- =============================================================================
-- FULL HEADLESS PIPELINE ENTRY POINTS
-- =============================================================================
function NNComponentTrainer.runFullPipeline(opts)
    opts = opts or {}
    local tStart = os.clock()
    local bundle = (not opts.fresh and NNComponentBundle.load()) or NNComponentBundle.newEmpty(os.time())
    print(string.format("[COMPONENT AI v3] 5 Modular Brains | Total Params: %d (~%.1f KB)",
        NNComponentBundle.TOTAL_PARAMS, (NNComponentBundle.TOTAL_PARAMS * 4) / 1024))
    print("  Brains: loco_walk(90->8), loco_fly(74->4), combat_ranged(52->8), combat_melee(40->7), combat_bomber(44->7)")

    if opts.phase1 ~= false then
        print("\n=== PHASE 1: ISOLATED LOCOMOTION PRE-TRAINING (4-DRILL A->B) ===")
        NNComponentTrainer.trainLocomotion(bundle, "loco_walk", { esGens = opts.locoGens, daggerEpochs = opts.daggerEpochs })
        NNComponentTrainer.trainLocomotion(bundle, "loco_fly", { esGens = opts.locoGens, daggerEpochs = opts.daggerEpochs })
        bundle.meta.phase = 1
        NNComponentBundle.save(bundle)
    end
    if opts.phase2 ~= false then
        print("\n=== PHASE 2: ISOLATED COMBAT PRE-TRAINING (FROZEN LOCO) ===")
        NNComponentTrainer.trainCombat(bundle, "combat_ranged", { esGens = opts.combatGens, daggerEpochs = opts.daggerEpochs })
        NNComponentTrainer.trainCombat(bundle, "combat_melee", { esGens = opts.combatGens, daggerEpochs = opts.daggerEpochs })
        NNComponentTrainer.trainCombat(bundle, "combat_bomber", { esGens = opts.combatGens, daggerEpochs = opts.daggerEpochs })
        bundle.meta.phase = 2
        NNComponentBundle.save(bundle)
    end
    if opts.phase3 ~= false then
        print("\n=== PHASE 3: JOINT ALTERNATING-FREEZE CO-EVOLUTION ===")
        NNComponentTrainer.trainJointAlternating(bundle, { cycles = opts.jointCycles, roundGens = opts.roundGens })
    end

    NNComponentBundle.save(bundle)
    NNComponentTrainer.evaluateZeroShotVariants(bundle)
    print(string.format("\n[COMPONENT AI v3] Saved %s (total elapsed %.1fs)",
        Constants.NN_COMP_CHECKPOINT_BIN, os.clock() - tStart))
    return bundle
end

function NNComponentTrainer.runEvalReport()
    local bundle = NNComponentBundle.load()
    if not bundle then
        print("[COMPONENT AI v3] No ai_components_v3.bin found yet. Run --train-components first.")
        return nil
    end
    print("=== COMPONENT AI v3 — OOD VALIDATION REPORT ===")
    for _, lid in ipairs({ "loco_walk", "loco_fly" }) do
        local fit, arr, surv, dmg = NNComponentTrainer.evaluateLocoValidation(bundle.brains[lid], lid)
        print(string.format("  [LOCO   %-13s] valFit=%+6.1f | arr=%3.0f%% | surv=%3.0f%% | dmg=%3.0f%%",
            lid, fit, arr * 100, surv * 100, dmg * 100))
    end
    for _, cid in ipairs({ "combat_ranged", "combat_melee", "combat_bomber" }) do
        local fit, dmg, win, ally = NNComponentTrainer.evaluateCombatValidation(bundle, cid)
        print(string.format("  [COMBAT %-13s] valFit=%+6.1f | dmg=%3.0f%% | win=%3.0f%% | allySafe=%3.0f%%",
            cid, fit, dmg * 100, win * 100, ally * 100))
    end
    NNComponentTrainer.evaluateZeroShotVariants(bundle)
    return bundle
end

-- =============================================================================
-- LIVE MODULAR COMPONENT WATCH LAB (`love . --watch-components`)
-- Shows live 2-brain creature duels + active component IDs + Intent Bus bars!
-- =============================================================================
function NNComponentTrainer.newWatchLab()
    local bundle = NNComponentBundle.load() or NNComponentBundle.newEmpty(os.time())
    local species = { "humanoid", "guard", "stalker", "drone", "bomber_probe" }
    local lab = {
        bundle = bundle,
        speciesIdx = 1,
        epSeed = 1001,
        epTimer = 0,
        accum = 0,
        world = nil, ctx = nil, agent = nil, opponent = nil, comp = nil, fighters = nil,
    }
    local function resetBout()
        lab.epSeed = lab.epSeed + 37
        lab.epTimer = 0
        lab.accum = 0
        local baseId = species[lab.speciesIdx]
        lab.world = NNTrainer.buildArenaWorld(lab.epSeed, nil, NNTrainer.ARENA_ARCHETYPES[(lab.epSeed % #NNTrainer.ARENA_ARCHETYPES) + 1])
        lab.ctx = { world = lab.world, projectiles = {}, enemies = {}, guards = {} }
        lab.agent = NNComponentTrainer.spawnComponentFighter(lab.world, lab.world.spawnA.x, lab.world.spawnA.y, Factions.ID.CORPORATE, lab.epSeed + 11, baseId)
        local span = math.abs(lab.world.spawnB.x - lab.world.spawnA.x)
        local oppX, oppY = lab.world.spawnB.x, lab.world.spawnB.y
        if span < 260 or span > 680 then
            local candTx = clamp(math.floor((lab.world.spawnA.x + 420) / lab.world.TILE), 4, lab.world.W - 5)
            oppX = (candTx + 0.5) * lab.world.TILE
            oppY = NNTrainer.ArenaSim.findSafeFloorY(lab.world, candTx, lab.world.spawnA.y)
        end
        lab.opponent = NNComponentTrainer.spawnComponentFighter(lab.world, oppX, oppY, Factions.ID.HOSTILE, lab.epSeed + 23, "humanoid")
        lab.comp = NNComponentBundle.newCompositeBrain(lab.agent.def, lab.bundle)
        lab.fighters = { lab.agent, lab.opponent }
    end
    resetBout()

    function lab:handleKey(key)
        if key == "tab" or key == "b" then
            self.speciesIdx = (self.speciesIdx % #species) + 1
            resetBout()
        elseif key == "r" then
            resetBout()
        end
    end

    function lab:update(dt)
        local stepDt = Constants.NN_SIM_DT
        self.accum = (self.accum or 0) + math.min(dt, 0.05)
        while self.accum >= stepDt do
            self.accum = self.accum - stepDt
            self.epTimer = self.epTimer + stepDt
            if self.epTimer >= 9.0 or self.agent.hp <= 0 or self.opponent.hp <= 0 then
                resetBout(); return
            end
            local a, o, w = self.agent, self.opponent, self.world
            local dx = WorldGrid.shortestHorizontalDistance(o.x, a.x, w)
            local dy = (o.y - o.h * 0.5) - (a.y - a.h * 0.5)
            local dist = math.sqrt(dx * dx + dy * dy)
            local los = AIPerception.hasLineOfSight(w, a.x, a.y - a.h * 0.5, o.x, o.y - o.h * 0.5)
            local cmd = NNComponentSensors.stepCompositeCommand(w, a, self.ctx, { target = o, visible = true, hasLOS = los, dx = dx, dy = dy, dist = dist }, self.comp, stepDt)
            a:tickTimers(stepDt)
            a.aimAngle = cmd.aimAngle or a.aimAngle
            NNTrainer.ArenaSim.stepNeuralStalkerPounce(a, cmd, stepDt)
            local ct = a.flying and AIController.executeFlying(w, a, cmd, stepDt, 1.0) or AIController.executeGround(w, a, cmd, stepDt, 1.0, Constants.CREATURE_GROUND_ACCEL)
            NNTrainer.ArenaSim.applyArenaTileDamage(w, a, ct)
            NNTrainer.ArenaSim.stepArenaActorWeapons(w, self.ctx, self.fighters, a, o, los, dist, cmd.fire, stepDt, true)
            NNTrainer.ArenaSim.stepSparringBot(w, o, self.ctx, a, los, -dx, -dy, dist, stepDt, 1.25, 0.72, 0.08)
            NNTrainer.ArenaSim.stepArenaActorWeapons(w, self.ctx, self.fighters, o, a, los, dist, o._botFire, stepDt, false)
            NNTrainer.ArenaSim.stepArenaProjectiles(w, self.ctx, self.fighters, stepDt)
            NNTrainer.ArenaSim.resolveArenaBodyContact(w, a, o)
        end
    end

    function lab:draw()
        local lg = love.graphics
        local sw, sh = lg.getDimensions()
        lg.clear(0.07, 0.09, 0.14)
        local w, tp = self.world, self.world.TILE
        local scale = math.min((sw - 40) / (w.W * tp), (sh - 110) / (w.H * tp))
        lg.push()
        lg.translate((sw - w.W * tp * scale) * 0.5, 76)
        lg.scale(scale, scale)
        for ty = 0, w.H - 1 do
            for tx = 0, w.W - 1 do
                local tid = WorldGrid.getTile(w, tx, ty)
                if tid ~= 0 then
                    local c = (Tiles.getDef(tid) and Tiles.getDef(tid).fallbackColor) or { 0.4, 0.4, 0.45 }
                    lg.setColor(c[1], c[2], c[3], 1)
                    lg.rectangle("fill", tx * tp, ty * tp, tp, tid == Tiles.ID.CATWALK and 7 or tp)
                end
            end
        end
        for _, f in ipairs({ { self.agent, 0.35, 0.95, 0.75 }, { self.opponent, 1.0, 0.38, 0.32 } }) do
            local e = f[1]
            if e.activeBeam then
                local b = e.activeBeam
                local bc = b.color or { 1.0, 0.35, 0.35 }
                lg.setLineWidth(b.charging and 1.5 or (b.width or 3))
                lg.setColor(bc[1], bc[2], bc[3], b.charging and 0.45 or 0.9)
                lg.line(b.x1, b.y1, b.x2, b.y2)
                lg.setLineWidth(1)
            end
            if e.detonateTimer and e.detonateTimer > 0 then
                local armFrac = math.max(0, math.min(1, 1.0 - (e.detonateTimer / math.max(0.05, Constants.BOMBER_PROBE_FUSE))))
                lg.setColor(1.0, 0.25, 0.16, 0.75)
                lg.setLineWidth(2)
                lg.circle("line", e.x, e.y - e.h * 0.5, Constants.BOMBER_PROBE_BLAST_RADIUS * armFrac)
                lg.setLineWidth(1)
            end
            lg.setColor(f[2], f[3], f[4], 1)
            if e.flying then lg.circle("fill", e.x, e.y - e.h * 0.5, e.w * 0.5)
            else lg.rectangle("fill", e.x - e.w * 0.5, e.y - e.h, e.w, e.h, 3, 3) end
        end
        for _, p in ipairs(self.ctx.projectiles) do
            lg.setColor(1, 0.9, 0.4, 1); lg.circle("fill", p.x, p.y, p.r or 4)
        end
        lg.pop()
        local ib = self.comp.intentBus or { 0, 0, 0, 0 }
        lg.setColor(0.05, 0.07, 0.11, 0.92); lg.rectangle("fill", 0, 0, sw, 68)
        lg.setColor(0.35, 0.95, 0.82, 1)
        lg.print(string.format("COMPONENT WATCH LAB v3 | %s | LOCO: %s | COMBAT: %s | [TAB] Next Species | [R] Reset | [ESC] Quit",
            string.upper(self.agent.kind), tostring(self.comp.locoId), tostring(self.comp.combatId)), 18, 12)
        lg.setColor(1.0, 0.86, 0.45, 1)
        lg.print(string.format("INTENT BUS -> want_range: %+.2f  |  want_brace: %+.2f  |  want_strafe: %+.2f  |  urgency: %.2f  |  HP: %.0f vs %.0f",
            ib[1], ib[2], ib[3], ib[4], math.max(0, self.agent.hp), math.max(0, self.opponent.hp)), 18, 36)
    end
    return lab
end

return NNComponentTrainer
