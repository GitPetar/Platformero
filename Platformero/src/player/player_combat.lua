-- =============================================================================
-- PLAYER COMBAT (UNIFIED OOP CREATURE COMBAT & CONTINUOUS BEAM LASER)
-- Delegates mitigation, crit rolling, energy spending, inelastic damage/knockback,
-- and collision damage directly to Creature methods (src/entities/creature.lua).
-- =============================================================================

local Constants = require("src.config.constants")
local WeaponComponents = require("src.config.weapon_components")
local Factions = require("src.config.factions")
local Formulas = require("src.config.formulas")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local CreatureMod = require("src.entities.creature")
local PlayerStats = require("src.player.player_stats")
local PlayerDeath = require("src.player.player_death")

local Creature = CreatureMod.Creature

local PlayerCombat = {}

local function shoulderOffsetY(player)
    return (player and player.crouching) and Constants.HUMANOID_CROUCH_SHOULDER_Y or Constants.HUMANOID_STANDING_SHOULDER_Y
end

-- Exact Newton's Third Law recoil momentum magnitude:
--   J = pellets * projMass * launchSpeed * RECOIL_MOMENTUM_SCALE
function PlayerCombat.computeRecoilImpulse(pellets, projMass, launchSpeed)
    return math.max(0, pellets or 0) * math.max(0, projMass or 0) * math.max(0, launchSpeed or 0) * Constants.RECOIL_MOMENTUM_SCALE
end

-- Delegates grounded horizontal bracing impulse directly to Creature:computeGroundBraceImpulse().
function PlayerCombat.computeGroundBraceImpulse(creature)
    if not creature then return 0 end
    if creature.computeGroundBraceImpulse then
        return creature:computeGroundBraceImpulse()
    end
    if not creature.onGround then return 0 end
    local mass = Physics.getMass(creature)
    local walkSpeed = creature.speed or Constants.WALK_SPEED_BASE
    local crouchMult = creature.crouching and Constants.HUMANOID_CROUCH_BRACING_MULT or 1.0
    return mass * walkSpeed * Constants.GROUND_RECOIL_BRACE_MULT * math.sqrt(crouchMult)
end

-- Applies 2D Newtonian recoil impulse + recoilLockTimer via Creature:applyRecoilImpulse() + optional camera shake.
function PlayerCombat.applyWeaponRecoil(ctx, creature, aimAngle, impulseMag, preSolvedJx, preSolvedJy)
    if not creature then return 0 end
    local jx, jy
    if preSolvedJx ~= nil and preSolvedJy ~= nil then
        jx, jy = preSolvedJx, preSolvedJy
    else
        if (impulseMag or 0) <= 0 then return 0 end
        jx = -math.cos(aimAngle) * impulseMag
        jy = -math.sin(aimAngle) * impulseMag
        if creature.onGround then
            local jBrace = PlayerCombat.computeGroundBraceImpulse(creature)
            if math.abs(jx) <= jBrace then
                jx = 0
            else
                jx = (jx > 0) and (jx - jBrace) or (jx + jBrace)
            end
            if jy > 0 then jy = 0 end
        end
    end

    local deltaV = creature.applyRecoilImpulse
        and creature:applyRecoilImpulse(jx, jy)
        or (math.sqrt(jx * jx + jy * jy) / Physics.getMass(creature))
    if not creature.applyRecoilImpulse and (jx ~= 0 or jy ~= 0) then
        Physics.applyImpulse(creature, jx, jy)
    end
    if ctx and ctx.onShake and creature.isPlayer and deltaV > 12 then
        ctx.onShake(deltaV * 0.032, 0.09)
    end
    return deltaV
end

-- Thin delegates to canonical Creature methods (zero duplicated combat formulas).
function PlayerCombat.calculateDamageTaken(rawDamage, targetQuality, incomingPenetration, nakedPlusArmorMass, baseMass)
    local share = Creature.damageShare(incomingPenetration, targetQuality, nakedPlusArmorMass, baseMass)
    return math.max(1, math.floor((rawDamage or 0) * share + 0.5))
end

PlayerCombat.rollPostMitigation = Creature.rollPostMitigation
PlayerCombat.rollCrit = Creature.rollCrit

-- Starts per-weapon pre-shot windup (0.5 * weapon.rate default; Beam Laser uses its own warm-up in updateContinuousBeam).
function PlayerCombat.beginPrimaryAttack(ctx, gameState, player, weapon, aimAngle, assets)
    if not weapon or (player.windupTimer or 0) > 0 or (player.attackCd or 0) > 0 then
        return false
    end
    if (weapon.energy or 0) > 0 and player.energy < weapon.energy then
        if ctx and ctx.onToast then ctx.onToast("Low Charge!") end
        player.attackCd = 0.2
        return false
    end
    local rate = weapon.rate or Constants.TARGET_HIT_INTERVAL
    local windupFrac = weapon.windupFraction or Constants.WEAPON_WINDUP_FRACTION
    local windup = rate * windupFrac
    player.windupTimer = windup
    player.windupTotal = windup
    player.pendingFireWeapon = weapon
    player.pendingAimAngle = aimAngle
    return true
end

-- Advances active firearm windup and releases the shot when windup completes.
function PlayerCombat.updateAttackAnimation(ctx, gameState, player, dt, aimAngle, assets, damageCreatureFn)
    if (player.windupTimer or 0) <= 0 then
        return false
    end
    player.pendingAimAngle = aimAngle
    player.windupTimer = player.windupTimer - dt
    if player.windupTimer <= 0 then
        local weapon = player.pendingFireWeapon
        player.windupTimer = 0
        player.windupTotal = 0
        player.pendingFireWeapon = nil
        if weapon and weapon == PlayerStats.activeWeapon(gameState, player) then
            PlayerCombat.firePrimary(ctx, gameState, player, weapon, aimAngle, assets, damageCreatureFn, true)
            return true
        end
    end
    return false
end

function PlayerCombat.clearContinuousBeam(shooter)
    if not shooter then return end
    if (shooter._beamWarmup or 0) > 0 and not shooter.pendingFireWeapon then
        shooter.windupTimer = 0
        shooter.windupTotal = 0
    end
    shooter.activeBeam = nil
    shooter._beamAccum = 0
    shooter._beamShownDmg = 0
    shooter._beamSpool = 0
    shooter._beamWarmup = 0
    shooter._beamIgnited = false
    shooter._beamCritPending = false
end

local function raycastBeamLine(world, ctx, gameState, shooter, aimAngle)
    local sOffY = shoulderOffsetY(shooter)
    local muzzleX = WorldGrid.wrapPixelX(shooter.x + math.cos(aimAngle) * 24, world)
    local muzzleY = shooter.y + sOffY + math.sin(aimAngle) * 24
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    local maxRange = Constants.LASER_BEAM_MAX_RANGE
    local stepPx = Constants.LASER_BEAM_STEP_PX
    local steps = math.max(1, math.floor(maxRange / stepPx))
    local endX, endY = WorldGrid.wrapPixelX(muzzleX + dirX * maxRange, world), muzzleY + dirY * maxRange
    local hitDist = maxRange
    local hitTarget, hitState, hitKind = nil, nil, nil
    local hitProj = nil

    for i = 1, steps do
        local dist = i * stepPx
        local px = WorldGrid.wrapPixelX(muzzleX + dirX * dist, world)
        local py = muzzleY + dirY * dist

        -- Solid tile stop
        if world and WorldGrid.isSolid(world, math.floor(px / Constants.TILE_SIZE), math.floor(py / Constants.TILE_SIZE)) then
            endX, endY, hitDist = px, py, dist
            break
        end

        -- Shootable warhead / mine interception
        if ctx and ctx.projectiles then
            for pi = 1, #ctx.projectiles do
                local pr = ctx.projectiles[pi]
                if pr and pr.shootable and not pr.forceDetonate then
                    local isHostileWarhead = Factions.canDamage(shooter, pr)
                    local isOwnArmedMine = (pr.owner == shooter) and pr.isMine and ((pr.armTimer or 0) <= 0)
                    if isHostileWarhead or isOwnArmedMine then
                        local pdx = WorldGrid.shortestHorizontalDistance(px, pr.x, world)
                        local pdy = py - pr.y
                        local prR = (pr.r or 5) + 6
                        if pdx * pdx + pdy * pdy <= prR * prR then
                            endX, endY, hitDist, hitProj = px, py, dist, pr
                            break
                        end
                    end
                end
            end
            if hitProj then break end
        end

        -- Hostile enemies
        if ctx and ctx.enemies then
            for ei = 1, #ctx.enemies do
                local en = ctx.enemies[ei]
                if en and en ~= shooter and (en.hp or 0) > 0 and Factions.canDamage(shooter, en) then
                    local edx = WorldGrid.shortestHorizontalDistance(px, en.x, world)
                    local edy = py - (en.y - (en.h or 32) * 0.5)
                    if math.abs(edx) <= (en.w or 24) * 0.5 and math.abs(edy) <= (en.h or 32) * 0.5 then
                        endX, endY, hitDist, hitTarget, hitKind = px, py, dist, en, "enemy"
                        break
                    end
                end
            end
            if hitTarget then break end
        end

        -- Hostile unallied players (full-loot PvP)
        if ctx and ctx.players and #ctx.players > 0 then
            for pi = 1, #ctx.players do
                local entry = ctx.players[pi]
                local other = entry and entry.player
                if other and other ~= shooter and (other.hp or 0) > 0 and Factions.canDamage(shooter, other) then
                    local odx = WorldGrid.shortestHorizontalDistance(px, other.x, world)
                    local ody = py - (other.y - (other.h or 52) * 0.5)
                    if math.abs(odx) <= (other.w or 24) * 0.5 and math.abs(ody) <= (other.h or 52) * 0.5 then
                        endX, endY, hitDist, hitTarget, hitState, hitKind = px, py, dist, other, entry.state, "player"
                        break
                    end
                end
            end
            if hitTarget then break end
        elseif ctx and ctx.localPlayer and ctx.localPlayer ~= shooter and (ctx.localPlayer.hp or 0) > 0 and Factions.canDamage(shooter, ctx.localPlayer) then
            local other = ctx.localPlayer
            local odx = WorldGrid.shortestHorizontalDistance(px, other.x, world)
            local ody = py - (other.y - (other.h or 52) * 0.5)
            if math.abs(odx) <= (other.w or 24) * 0.5 and math.abs(ody) <= (other.h or 52) * 0.5 then
                endX, endY, hitDist, hitTarget, hitState, hitKind = px, py, dist, other, gameState, "player"
                break
            end
        end

        -- Hostile guards
        if ctx and ctx.guards then
            for gi = 1, #ctx.guards do
                local g = ctx.guards[gi]
                if g and g ~= shooter and (g.hp or 0) > 0 and Factions.canDamage(shooter, g) then
                    local gdx = WorldGrid.shortestHorizontalDistance(px, g.x, world)
                    local gdy = py - (g.y - (g.h or 52) * 0.5)
                    if math.abs(gdx) <= (g.w or 24) * 0.5 and math.abs(gdy) <= (g.h or 52) * 0.5 then
                        endX, endY, hitDist, hitTarget, hitKind = px, py, dist, g, "guard"
                        break
                    end
                end
            end
            if hitTarget then break end
        end
    end

    return endX, endY, hitDist, hitTarget, hitState, hitKind, hitProj, muzzleX, muzzleY
end

-- Continuous Beam Laser: big pre-ignition warm-up telegraph (zero Charge / zero damage)
-- followed by a full-efficiency 1.8x Charge-burst instant raycast beam while held, with
-- Gun-parity distance attenuation, overheat lockout, zero recoil, and zero knockback.
-- Works identically for Players, Raiders, and Guards.
function PlayerCombat.updateContinuousBeam(ctx, gameState, shooter, weapon, dt, aimAngle, assets, damageCreatureFn)
    local world = ctx and ctx.world
    local stepDt = math.max(0, dt or 0)
    local maxEnergy = shooter.maxEnergy or Constants.CHARGE_BASE
    if shooter._beamOverheated then
        if (shooter.energy or 0) >= maxEnergy * Constants.LASER_BEAM_RESTART_CHARGE_RATIO then
            shooter._beamOverheated = false
        else
            PlayerCombat.clearContinuousBeam(shooter)
            return false
        end
    end

    local ratePerSec = weapon.chargePerSec or weapon.energy or ((Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * Constants.LASER_BEAM_CHARGE_MULT)
    local wantCharge = math.max(0, ratePerSec * stepDt)
    local avail = shooter.energy or 0
    if wantCharge <= 0 or avail <= 0.5 or (shooter._beamIgnited and avail < wantCharge * 0.5) then
        shooter._beamOverheated = true
        PlayerCombat.clearContinuousBeam(shooter)
        return false
    end

    local beamColor = weapon.elemColor or { 1.0, 0.35, 0.35 }
    local windupTotal = (weapon and weapon.beamWindup ~= nil) and weapon.beamWindup or Constants.LASER_BEAM_WINDUP
    if not shooter._beamIgnited and windupTotal > 0 then
        local prevWarmup = shooter._beamWarmup or 0
        local nextWarmup = prevWarmup + stepDt
        if prevWarmup == 0 and shooter.isPlayer then
            AssetLoader.playSound(assets, "beam_charge")
        end
        if nextWarmup < windupTotal then
            shooter._beamWarmup = nextWarmup
            shooter.windupTotal = windupTotal
            shooter.windupTimer = math.max(0, windupTotal - nextWarmup)
            local endX, endY, _, hitTarget, _, _, hitProj, muzzleX, muzzleY = raycastBeamLine(world, ctx, gameState, shooter, aimAngle)
            local cf = math.max(0, math.min(1, nextWarmup / windupTotal))
            shooter.activeBeam = {
                x1 = muzzleX, y1 = muzzleY,
                x2 = endX, y2 = endY,
                color = beamColor,
                width = 1.0 + 1.8 * cf,
                hit = (hitTarget ~= nil or hitProj ~= nil),
                charging = true,
                chargeFrac = cf,
            }
            return true
        else
            shooter._beamWarmup = windupTotal
            shooter._beamIgnited = true
            shooter.windupTimer = 0
            shooter.windupTotal = 0
            shooter.muzzleFlash = 0.14
            local _, _, _, _, _, _, _, mx, my = raycastBeamLine(world, ctx, gameState, shooter, aimAngle)
            if ctx and ctx.particles then
                Effects.spawnParticles(ctx, mx, my, beamColor, 10, 175)
            end
            AssetLoader.playSound(assets, "beam_ignite", 0.90)
        end
    end

    local spent = math.min(avail, wantCharge)
    if not shooter:spendEnergy(spent, 0) then
        shooter._beamOverheated = true
        PlayerCombat.clearContinuousBeam(shooter)
        return false
    end

    local spoolTime = Constants.LASER_BEAM_SPOOL_TIME or 0
    local spoolMult
    if spoolTime <= 0 then
        spoolMult = 1.0
    else
        shooter._beamSpool = math.min(spoolTime, (shooter._beamSpool or 0) + stepDt)
        local spoolFrac = shooter._beamSpool / spoolTime
        spoolMult = Constants.LASER_BEAM_SPOOL_MIN + (1.0 - Constants.LASER_BEAM_SPOOL_MIN) * spoolFrac
    end

    local endX, endY, hitDist, hitTarget, hitState, hitKind, hitProj, muzzleX, muzzleY = raycastBeamLine(world, ctx, gameState, shooter, aimAngle)
    local atten = 1.0 / (1.0 + (weapon.beamAtten or Constants.LASER_BEAM_ATTENUATION) * hitDist)
    local rawDmg = spent * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE) * Constants.LASER_BEAM_EFFICIENCY * spoolMult * atten
    local pen = Constants.PENETRATION_BASE + (weapon.penetration or 0)
    local didHit = (hitTarget ~= nil or hitProj ~= nil)

    if hitProj then
        hitProj.forceDetonate = true
        AssetLoader.playSound(assets, "beam", 0.55)
    elseif hitTarget then
        -- Expected-value crit multiplier + deterministic roll keeps continuous burn smooth (zero 60 Hz jitter)
        local finalDmg, isCrit = Creature.rollCrit(rawDmg, shooter.critRating)
        local silentOpts = { silent = true, noPopup = true, noShake = true, forcedRoll = 1.0 }
        local applied = 0

        if hitKind == "enemy" then
            local dmgFn = damageCreatureFn or require("src.entities.creature_ai").damageCreature
            if hitTarget.brain then hitTarget.brain:notifyDamagedBy(shooter) end
            -- Zero knockback: projMass = 0, knockX/Y = 0
            applied = dmgFn(ctx, gameState, (ctx and ctx.localPlayer) or shooter, hitTarget, finalDmg, 0, 0, weapon.element, assets, pen, 0, false, shooter, silentOpts) or 0
        elseif hitKind == "player" and hitState then
            applied = PlayerCombat.damagePlayer(ctx, hitState, hitTarget, finalDmg, assets, 0, 0, pen, 0, silentOpts) or 0
        elseif hitKind == "guard" then
            local GuardAI = require("src.entities.guard_ai")
            if hitTarget.brain then hitTarget.brain:notifyDamagedBy(shooter) end
            applied = GuardAI.damageGuard(ctx, hitTarget, finalDmg, 0, 0, assets, pen, 0, silentOpts) or 0
        end

        shooter._beamAccum = (shooter._beamAccum or 0) + stepDt
        shooter._beamShownDmg = (shooter._beamShownDmg or 0) + applied
        shooter._beamCritPending = (shooter._beamCritPending == true) or isCrit
        if shooter._beamAccum >= Constants.LASER_BEAM_TICK_INTERVAL or (hitTarget.hp or 0) <= 0 then
            local shown = math.max(1, math.floor((shooter._beamShownDmg or 0) + 0.5))
            if hitTarget.isTargetDummy then
                hitTarget._lastHitDmg = shown
            end
            local label = shooter._beamCritPending and (tostring(shown) .. " CRIT!") or tostring(shown)
            local labelColor = shooter._beamCritPending and { 1.0, 0.90, 0.22 } or beamColor
            if hitKind == "player" then
                label = "-" .. tostring(shown)
                labelColor = { 1.0, 0.30, 0.28 }
                if ctx and ctx.onShake then ctx.onShake(1.4, 0.06) end
            elseif hitKind == "guard" then
                label = "-" .. tostring(shown)
                labelColor = { 0.45, 0.92, 1.0 }
            end
            if (shooter._beamShownDmg or 0) > 0 then
                Effects.spawnText(ctx, hitTarget.x + (math.random() - 0.5) * 10, hitTarget.y - (hitTarget.h or 48) - 8, label, labelColor)
                Effects.spawnParticles(ctx, endX, endY, beamColor, 3, 120)
                AssetLoader.playSound(assets, hitTarget.isTargetDummy and "target_hit" or "beam", 0.7)
            end
            shooter._beamAccum = 0
            shooter._beamShownDmg = 0
            shooter._beamCritPending = false
        end
    else
        shooter._beamAccum = 0
        shooter._beamShownDmg = 0
        shooter._beamCritPending = false
        AssetLoader.playSound(assets, "beam", 0.45)
    end

    shooter.activeBeam = {
        x1 = muzzleX, y1 = muzzleY,
        x2 = endX, y2 = endY,
        color = beamColor,
        width = (2.8 + atten * 4.2) * (0.75 + 0.25 * spoolMult),
        hit = didHit,
        charging = false,
        chargeFrac = 1.0,
    }
    return true
end

-- Shared projectile & recoil spawner for ALL 7 discrete archetypes across Players, Raiders & Guards.
function PlayerCombat.fireWeaponForCreature(ctx, shooter, weapon, aimAngle, assets, opts)
    if not shooter or not weapon then return false end
    opts = opts or {}
    local pellets = math.max(1, opts.pellets or weapon.pellets or 1)
    local energyCost = weapon.energy or 0
    local rate = weapon.rate or Constants.TARGET_HIT_INTERVAL
    local shotEnergy = energyCost > 0
        and (energyCost * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE))
        or (weapon.energyPerShot or shooter.shotEnergy or (Constants.WEAPON_RAW_DPS_BASE * rate))
    local projEnergy = shotEnergy / pellets
    local pen = Constants.PENETRATION_BASE + (weapon.penetration or 0)
    local sub = weapon.sub or "gun"
    local isEnergy = WeaponComponents.hasComponent(weapon, "zero_g") or (weapon.projectileType == "energy" or sub == "plasma" or sub == "laser")
    local hasThruster = WeaponComponents.hasComponent(weapon, "thruster") or (sub == "rocket" or sub == "homing")
    local isHoming = WeaponComponents.hasComponent(weapon, "homing") or (sub == "homing")
    local isAccelRocket = (weapon.accelRocket == true) or (hasThruster and not isHoming and not WeaponComponents.hasComponent(weapon, "thruster"))
    local isExplosive = WeaponComponents.hasComponent(weapon, "explosive") or (weapon.explosive == true) or (sub == "rocket" or sub == "homing" or sub == "grenade" or sub == "mine")
    local hasBounce = WeaponComponents.hasComponent(weapon, "bounce") or (weapon.bouncesAllSolids == true) or (sub == "ricochet" or sub == "grenade")
    local hasFuse = WeaponComponents.hasComponent(weapon, "fuse") or (sub == "grenade")
    local isSticky = WeaponComponents.hasComponent(weapon, "sticky") or (sub == "mine")
    local isRocket = hasThruster
    local projMass = weapon.projMass or (isEnergy and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
    local sOffY = shooter.flying and -12 or shoulderOffsetY(shooter)
    local muzzleX = WorldGrid.wrapPixelX(shooter.x + math.cos(aimAngle) * 24, ctx and ctx.world)
    local muzzleY = shooter.y + sOffY + math.sin(aimAngle) * 24

    if opts.spendEnergy ~= false then
        if not shooter:spendEnergy(energyCost, 0) then
            return false
        end
    end

    -- Enforce MINE_MAX_ACTIVE_PER_OWNER by detonating oldest active sticky explosive
    if isSticky and ctx and ctx.projectiles then
        local maxMines = Constants.MINE_MAX_ACTIVE_PER_OWNER
        local owned = {}
        for pi = 1, #ctx.projectiles do
            local pr = ctx.projectiles[pi]
            if pr and pr.isMine and pr.owner == shooter and not pr.forceDetonate then
                owned[#owned + 1] = pr
            end
        end
        if #owned >= maxMines then
            owned[1].forceDetonate = true
        end
    end

    local totalShotKE = shotEnergy / Constants.DAMAGE_PER_JOULE
    local launchShare = hasThruster
        and (weapon.launchEnergyShare or (isHoming and Constants.HOMING_LAUNCH_ENERGY_SHARE or Constants.ROCKET_LAUNCH_ENERGY_SHARE))
        or 1.0
    local launchKE = hasThruster and (totalShotKE * launchShare) or totalShotKE
    local launchSpeed, recoilJx, recoilJy
    if opts.isRing then
        launchSpeed = Physics.projectileSpeedFromEnergy(launchKE * Constants.DAMAGE_PER_JOULE / pellets, projMass)
        recoilJx, recoilJy = 0, 0
    else
        local braceImpulse = shooter.computeGroundBraceImpulse
            and shooter:computeGroundBraceImpulse()
            or PlayerCombat.computeGroundBraceImpulse(shooter)
        launchSpeed, recoilJx, recoilJy = Formulas.solveShotRecoilAndSpeed(
            launchKE, pellets * projMass, Physics.getMass(shooter), aimAngle, shooter.onGround and not shooter.flying, braceImpulse
        )
    end
    local worldGrav = (ctx and ctx.world and ctx.world.gravity) or Constants.GRAVITY
    local gravScale = weapon.gravityScale ~= nil and weapon.gravityScale or (isEnergy and 0.0 or 1.0)
    local projGrav = worldGrav * gravScale
    local projDrag = (weapon.drag ~= nil) and weapon.drag or (isEnergy and Constants.LASER_DRAG_COEFF or Constants.BALLISTIC_DRAG_COEFF)
    local projLinearDrag = 0
    local inherit = Constants.PROJECTILE_INHERIT_VELOCITY
    local fromPlayer = (opts.fromPlayer ~= nil) and opts.fromPlayer or (shooter.isPlayer == true)
    local baseColor = opts.colorOverride or weapon.elemColor or (isEnergy and { 0.35, 0.96, 1.0 } or { 0.95, 0.88, 0.45 })
    local spread = opts.spread or weapon.spread or 0

    for k = 1, pellets do
        local shotAngle
        if opts.isRing then
            shotAngle = ((k - 1) / pellets) * math.pi * 2
        elseif opts.spread and pellets > 1 then
            shotAngle = aimAngle + (k - (pellets + 1) * 0.5) * opts.spread
        else
            shotAngle = aimAngle + (math.random() - 0.5) * spread
        end
        local shotDmg, isCrit, critMult = Creature.rollCrit(projEnergy, shooter.critRating)
        local vx = math.cos(shotAngle) * launchSpeed + (shooter.vx or 0) * inherit
        local vy = math.sin(shotAngle) * launchSpeed + (shooter.vy or 0) * inherit
        local proj = {
            x = muzzleX,
            y = muzzleY,
            vx = vx,
            vy = vy,
            launchSpeed = math.sqrt(vx * vx + vy * vy),
            fromPlayer = fromPlayer,
            fromGuard = opts.fromGuard or shooter.isGuard or false,
            owner = shooter,
            faction = Factions.get(shooter),
            projectileType = weapon.projectileType or (isEnergy and "energy" or "ballistic"),
            dmg = shotDmg,
            isCrit = isCrit,
            critMult = critMult,
            kineticSpeedDamage = not isExplosive,
            pen = pen,
            projMass = projMass,
            elem = weapon.element,
            color = isCrit and { 1.0, 0.94, 0.35 } or baseColor,
            pierce = weapon.pierce,
            hitIds = weapon.pierce and {} or nil,
            blast = weapon.blast or 0,
            grav = projGrav,
            drag = projDrag,
            linearDrag = projLinearDrag,
            minSpeed = Constants.PROJECTILE_MIN_SPEED,
            life = isSticky and Constants.MINE_LIFETIME or Constants.PROJECTILE_MAX_LIFE,
            r = hasBounce and 5 or (isEnergy and (isCrit and 5 or 3.5) or (isCrit and 5 or 4)),
        }

        -- Additive component attachment (arbitrary combos work identically with zero special cases!)
        if isExplosive then
            proj.explosive = true
            proj.shootable = (weapon.shootable ~= false)
            proj.detonateOnSolid = (weapon.detonateOnSolid ~= false) and (not hasBounce) and (not isSticky)
            proj.detonateOnCreature = (weapon.detonateOnCreature ~= false)
            proj.warheadEnergy = shotDmg * (weapon.warheadShare or weapon.payloadShare or 1.0)
            proj.blastRadius = weapon.blastRadius or weapon.blast or Constants.BLAST_BASE_RADIUS
            proj.blastRadiusScale = weapon.blastRadiusScale or 1.0
            proj.r = math.max(proj.r, 5.5)
        end
        if hasThruster then
            proj.rocketThrust = weapon.rocketAccel or (isHoming and Constants.HOMING_BASE_THRUST_ACCEL or Constants.ROCKET_BASE_THRUST_ACCEL)
            proj.rocketFuel = weapon.rocketFuel or (isHoming and Constants.HOMING_BASE_FUEL_SEC or Constants.ROCKET_BASE_FUEL_SEC)
            proj.stabilized = true
            proj.gyroLiftRatio = weapon.gyroLiftRatio or Constants.ROCKET_GYRO_LIFT_RATIO
            proj.thrustDirX = math.cos(shotAngle)
            proj.thrustDirY = math.sin(shotAngle)
            proj.accelRocket = isAccelRocket or nil
            proj.r = math.max(proj.r, 5.5)
        end
        if isHoming then
            proj.homing = true
            proj.turnAccel = weapon.turnAccel or Constants.HOMING_BASE_TURN_ACCEL
            proj.armTimer = weapon.homingArmDelay or Constants.HOMING_ARM_DELAY
            proj.r = math.max(proj.r, 5.0)
        end
        if hasBounce then
            proj.bouncesAllSolids = true
            proj.maxBounces = (not isExplosive or not hasFuse) and (weapon.maxBounces or Constants.RICOCHET_BASE_BOUNCES) or nil
            proj.restitution = weapon.restitution or (hasFuse and Constants.GRENADE_BASE_RESTITUTION or Constants.RICOCHET_RESTITUTION)
            proj.r = math.max(proj.r, 5.0)
        end
        if hasFuse then
            proj.fuse = weapon.fuseTime or Constants.GRENADE_BASE_FUSE
            proj.r = math.max(proj.r, 5.5)
        end
        if isSticky then
            proj.isMine = true
            proj.sticksToSolid = true
            proj.detonateOnCreature = true
            proj.shootable = true
            proj.armTimer = weapon.armDelay or Constants.MINE_BASE_ARM_DELAY
            proj.triggerRadius = weapon.triggerRadius or Constants.MINE_BASE_TRIGGER_RADIUS
            proj.r = math.max(proj.r, 6.0)
        end

        ctx.projectiles[#ctx.projectiles + 1] = proj
    end

    if recoilJx ~= 0 or recoilJy ~= 0 then
        PlayerCombat.applyWeaponRecoil(ctx, shooter, aimAngle, nil, recoilJx, recoilJy)
    end
    AssetLoader.playSound(assets, isEnergy and "laser" or "shoot")
    return true
end

function PlayerCombat.firePrimary(ctx, gameState, player, weapon, aimAngle, assets, damageCreatureFn, fromWindup)
    if weapon and weapon.continuous then
        return PlayerCombat.updateContinuousBeam(ctx, gameState, player, weapon, 0.05, aimAngle, assets, damageCreatureFn)
    end
    local rate = weapon.rate or Constants.TARGET_HIT_INTERVAL
    local recovFrac = weapon.recoveryFraction or Constants.WEAPON_RECOVERY_FRACTION
    local recovery = fromWindup and (rate * recovFrac) or rate

    if not PlayerCombat.fireWeaponForCreature(ctx, player, weapon, aimAngle, assets, { fromPlayer = true }) then
        if ctx and ctx.onToast then ctx.onToast("Low Charge!") end
        player.attackCd = 0.2
        return false
    end
    player.attackCd = recovery
    player.recoveryTimer = recovery
    player.recoveryTotal = math.max(0.01, recovery)
    player.muzzleFlash = 0.08
    return true
end

-- Routes player damage + inelastic knockback through Creature:takeDamage().
-- ZERO post-hit invulnerability frames: Player follows the exact same hit rules as every other creature.
function PlayerCombat.damagePlayer(ctx, gameState, player, rawDamage, assets, knockX, knockY, incomingPenetration, projMass, opts)
    local finalDamage = player:takeDamage(rawDamage, incomingPenetration, knockX, knockY, projMass, opts)
    if finalDamage <= 0 then
        return 0
    end

    if not (opts and opts.noShake) and ctx and ctx.onShake then
        ctx.onShake(6.0, 0.16)
    end
    if not (opts and opts.noPopup) then
        Effects.spawnText(ctx, player.x, player.y - 60, "-" .. math.floor(finalDamage + 0.5), { 1.0, 0.30, 0.28 })
        Effects.spawnParticles(ctx, player.x, player.y - 28, { 1.0, 0.25, 0.25 }, 10, 170)
    end
    if not (opts and opts.silent) then
        AssetLoader.playSound(assets, "hit")
    end

    if player.hp <= 0 then
        PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets, ctx)
    end
    return finalDamage
end

-- Routes kinetic collision damage through Creature:takeCollisionDamage().
function PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawDamage, label, assets, incomingPenetration)
    local finalDamage = player:takeCollisionDamage(rawDamage, incomingPenetration)
    if finalDamage <= 0 then
        return 0
    end

    if ctx and ctx.onShake then
        ctx.onShake(3.0 + finalDamage * 0.12, 0.14)
    end
    Effects.spawnText(ctx, player.x, player.y - 64, (label or "IMPACT") .. " -" .. math.floor(finalDamage + 0.5), { 1.0, 0.52, 0.24 })
    Effects.spawnParticles(ctx, player.x, player.y - 24, { 1.0, 0.62, 0.28 }, 10, 175)
    AssetLoader.playSound(assets, "hit")

    if player.hp <= 0 then
        PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets, ctx)
    end
    return finalDamage
end

return PlayerCombat
