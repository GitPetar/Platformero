-- =============================================================================
-- PLAYER COMBAT (v0.18.0 — UNIFIED OOP CREATURE COMBAT)
-- Delegates mitigation, crit rolling, energy spending, inelastic damage/knockback,
-- and collision damage directly to Creature methods (src/entities/creature.lua).
-- =============================================================================

local Constants = require("src.config.constants")
local Formulas = require("src.config.formulas")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local CreatureMod = require("src.entities.creature")
local PlayerStats = require("src.player.player_stats")
local PlayerDeath = require("src.player.player_death")

local Creature = CreatureMod.Creature

local PlayerCombat = {}

local function shoulderOffsetY(player)
    return (player and player.crouching) and Constants.PLAYER_CROUCH_SHOULDER_Y or Constants.PLAYER_STANDING_SHOULDER_Y
end

-- Exact Newton's Third Law recoil momentum magnitude:
--   J = pellets * projMass * launchSpeed * RECOIL_MOMENTUM_SCALE
function PlayerCombat.computeRecoilImpulse(pellets, projMass, launchSpeed)
    return math.max(0, pellets or 0) * math.max(0, projMass or 0) * math.max(0, launchSpeed or 0) * Constants.RECOIL_MOMENTUM_SCALE
end

-- Computes the player's horizontal ground-bracing impulse from walking momentum (M * walkSpeed).
function PlayerCombat.computeGroundBraceImpulse(player)
    if not player or not player.onGround then return 0 end
    local mass = Physics.getMass(player)
    local walkSpeed = player.speed or Constants.WALK_SPEED_BASE
    local crouchMult = player.crouching and Constants.PLAYER_CROUCH_BRACING_MULT or 1.0
    return mass * walkSpeed * Constants.GROUND_RECOIL_BRACE_MULT * math.sqrt(crouchMult)
end

-- Applies 2D Newtonian recoil impulse (mid-air untouched; grounded braced by walking momentum).
function PlayerCombat.applyWeaponRecoil(ctx, player, aimAngle, impulseMag, preSolvedJx, preSolvedJy)
    if not player then return 0 end
    local jx, jy
    local bracingMult = (player.onGround and player.crouching) and Constants.PLAYER_CROUCH_BRACING_MULT or 1.0

    if preSolvedJx ~= nil and preSolvedJy ~= nil then
        jx, jy = preSolvedJx, preSolvedJy
    else
        if (impulseMag or 0) <= 0 then return 0 end
        jx = -math.cos(aimAngle) * impulseMag
        jy = -math.sin(aimAngle) * impulseMag
        if player.onGround then
            local jBrace = PlayerCombat.computeGroundBraceImpulse(player)
            if math.abs(jx) <= jBrace then
                jx = 0
            else
                jx = (jx > 0) and (jx - jBrace) or (jx + jBrace)
            end
            if jy > 0 then jy = 0 end
        end
    end

    local netMag = math.sqrt(jx * jx + jy * jy)
    if netMag > 0 then
        Physics.applyImpulse(player, jx, jy)
    end

    local strMult = player.strengthMult or 1.0
    local lockDuration = Constants.PLAYER_RECOIL_GROUND_LOCK / (math.sqrt(strMult) * bracingMult)
    if player.onGround and math.abs(jx) > 0 then
        player.recoilLockTimer = math.max(player.recoilLockTimer or 0, lockDuration)
    end

    local deltaV = netMag / Physics.getMass(player)
    if ctx and ctx.onShake and deltaV > 12 then
        ctx.onShake(deltaV * 0.032, 0.09)
    end
    return deltaV
end

-- Thin delegates to canonical Creature methods (zero duplicated combat formulas).
function PlayerCombat.calculateDamageTaken(rawDamage, targetQuality, incomingPenetration, totalMass, baseMass)
    local share = Creature.damageShare(incomingPenetration, targetQuality, totalMass, baseMass)
    return math.max(1, math.floor((rawDamage or 0) * share + 0.5))
end

PlayerCombat.rollPostMitigation = Creature.rollPostMitigation
PlayerCombat.rollCrit = Creature.rollCrit

-- Starts symmetric pre-shot windup (0.5 * weapon.rate before shot, 0.5 * weapon.rate recovery after).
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
    local windup = rate * Constants.WEAPON_WINDUP_FRACTION
    player.windupTimer = windup
    player.windupTotal = windup
    player.pendingFireWeapon = weapon
    player.pendingAimAngle = aimAngle
    return true
end

-- Advances active firearm windup and releases the shot when windup completes.
function PlayerCombat.updateAttackAnimation(ctx, gameState, player, dt, aimAngle, assets, damageEnemyFn)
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
            PlayerCombat.firePrimary(ctx, gameState, player, weapon, aimAngle, assets, damageEnemyFn, true)
            return true
        end
    end
    return false
end

function PlayerCombat.firePrimary(ctx, gameState, player, weapon, aimAngle, assets, damageEnemyFn, fromWindup)
    local pellets = math.max(1, weapon.pellets or 1)
    local energyCost = weapon.energy or 0
    local rate = weapon.rate or Constants.TARGET_HIT_INTERVAL
    local shotEnergy = energyCost > 0
        and (energyCost * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE))
        or (weapon.energyPerShot or (Constants.WEAPON_RAW_DPS_BASE * rate))
    local projEnergy = shotEnergy / pellets
    local pen = Constants.PENETRATION_BASE + (weapon.penetration or 0)
    local isEnergy = (weapon.projectileType == "energy" or weapon.sub == "laser")
    local projMass = weapon.projMass or (isEnergy and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
    local sOffY = shoulderOffsetY(player)
    local muzzleX = player.x + math.cos(aimAngle) * 24
    local muzzleY = player.y + sOffY + math.sin(aimAngle) * 24

    local recovery = fromWindup and (rate * Constants.WEAPON_RECOVERY_FRACTION) or rate

    if not player:spendEnergy(energyCost, 0) then
        if ctx and ctx.onToast then ctx.onToast("Low Charge!") end
        player.attackCd = 0.2
        return
    end
    player.attackCd = recovery
    player.recoveryTimer = recovery
    player.recoveryTotal = math.max(0.01, recovery)
    player.muzzleFlash = 0.08

    local totalShotKE = shotEnergy / Constants.DAMAGE_PER_JOULE
    local braceImpulse = PlayerCombat.computeGroundBraceImpulse(player)
    local launchSpeed, recoilJx, recoilJy = Formulas.solveShotRecoilAndSpeed(
        totalShotKE, pellets * projMass, Physics.getMass(player), aimAngle, player.onGround, braceImpulse
    )
    local gravScale = weapon.gravityScale ~= nil and weapon.gravityScale or (isEnergy and 0.0 or 1.0)
    local projGrav = Constants.GRAVITY * gravScale
    local projDrag = weapon.drag or (isEnergy and Constants.LASER_DRAG_COEFF or Constants.BALLISTIC_DRAG_COEFF)
    local projLinearDrag = 0
    local inherit = Constants.PROJECTILE_INHERIT_VELOCITY

    for _ = 1, pellets do
        local shotAngle = aimAngle + (math.random() - 0.5) * (weapon.spread or 0)
        local shotDmg, isCrit, critMult = Creature.rollCrit(projEnergy, player.critRating)
        local vx = math.cos(shotAngle) * launchSpeed + (player.vx or 0) * inherit
        local vy = math.sin(shotAngle) * launchSpeed + (player.vy or 0) * inherit
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = muzzleX,
            y = muzzleY,
            vx = vx,
            vy = vy,
            launchSpeed = math.sqrt(vx * vx + vy * vy),
            fromPlayer = true,
            projectileType = isEnergy and "energy" or "ballistic",
            dmg = shotDmg,
            isCrit = isCrit,
            critMult = critMult,
            kineticSpeedDamage = true,
            pen = pen,
            projMass = projMass,
            elem = weapon.element,
            color = isCrit and { 1.0, 0.94, 0.35 } or weapon.elemColor,
            pierce = weapon.pierce,
            blast = weapon.blast or 0,
            grav = projGrav,
            drag = projDrag,
            linearDrag = projLinearDrag,
            minSpeed = Constants.PROJECTILE_MIN_SPEED,
            life = Constants.PROJECTILE_MAX_LIFE,
            r = isEnergy and (isCrit and 5 or 3.5) or (isCrit and 5 or 4),
        }
    end

    PlayerCombat.applyWeaponRecoil(ctx, player, aimAngle, nil, recoilJx, recoilJy)

    AssetLoader.playSound(assets, "shoot")
end

-- Routes player damage + inelastic knockback through Creature:takeDamage().
function PlayerCombat.damagePlayer(ctx, gameState, player, rawDamage, assets, knockX, knockY, incomingPenetration, projMass)
    local finalDamage = player:takeDamage(rawDamage, incomingPenetration, knockX, knockY, projMass, { respectInvuln = true })
    if finalDamage <= 0 then
        return
    end
    player.invuln = 0.65

    if ctx and ctx.onShake then
        ctx.onShake(6.0, 0.16)
    end
    Effects.spawnText(ctx, player.x, player.y - 60, "-" .. math.floor(finalDamage + 0.5), { 1.0, 0.30, 0.28 })
    Effects.spawnParticles(ctx, player.x, player.y - 28, { 1.0, 0.25, 0.25 }, 10, 170)
    AssetLoader.playSound(assets, "hit")

    if player.hp <= 0 then
        PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets)
    end
end

-- Routes kinetic collision damage through Creature:takeCollisionDamage().
function PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawDamage, label, assets, incomingPenetration)
    if (player.collisionDamageCd or 0) > 0 then
        return 0
    end
    local finalDamage = player:takeCollisionDamage(rawDamage, incomingPenetration)
    if finalDamage <= 0 then
        return 0
    end
    player.collisionDamageCd = 0.16

    if ctx and ctx.onShake then
        ctx.onShake(3.0 + finalDamage * 0.12, 0.14)
    end
    Effects.spawnText(ctx, player.x, player.y - 64, (label or "IMPACT") .. " -" .. math.floor(finalDamage + 0.5), { 1.0, 0.52, 0.24 })
    Effects.spawnParticles(ctx, player.x, player.y - 24, { 1.0, 0.62, 0.28 }, 10, 175)
    AssetLoader.playSound(assets, "hit")

    if player.hp <= 0 then
        PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets)
    end
    return finalDamage
end

return PlayerCombat
