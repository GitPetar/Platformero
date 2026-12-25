-- =============================================================================
-- PLAYER COMBAT (v0.14.0)
-- Battery-scaled outgoing projectile/melee energy, Accuracy Critical Rating
-- (CritChance = CR/(CR+1), CritDamage = DMG*(CR+2)), Penetration vs Armor Quality
-- pure % mitigation (zero flat soak), symmetric 0.5*rate windup + 0.5*rate
-- recovery attack animation, and pure Newton's Third Law recoil impulses
-- across ALL ranged weapons & projectile abilities (zero hardcoded tables).
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local PlayerStats = require("src.player.player_stats")
local PlayerDeath = require("src.player.player_death")

local PlayerCombat = {}

local function shoulderOffsetY(player)
    return (player and player.crouching) and Constants.PLAYER_CROUCH_SHOULDER_Y or Constants.PLAYER_STANDING_SHOULDER_Y
end

-- Exact Newton's Third Law recoil momentum magnitude:
--   J = pellets * projMass * launchSpeed * RECOIL_MOMENTUM_SCALE
function PlayerCombat.computeRecoilImpulse(pellets, projMass, launchSpeed)
    return math.max(0, pellets or 0) * math.max(0, projMass or 0) * math.max(0, launchSpeed or 0) * Constants.RECOIL_MOMENTUM_SCALE
end

-- Applies full 2D Newtonian recoil impulse (symmetric X and Y, zero magic vertical hacks).
-- Grounded crouching braces horizontal recoil into the floor; mid-air firing preserves
-- full rocket-jump / recoil momentum. Sets recoilLockTimer scaled inversely by
-- sqrt(Strength) and crouch bracing so stronger/crouched shooters arrest slide faster.
function PlayerCombat.applyWeaponRecoil(ctx, player, aimAngle, impulseMag)
    if not player or (impulseMag or 0) <= 0 then return 0 end
    local jx = -math.cos(aimAngle) * impulseMag
    local jy = -math.sin(aimAngle) * impulseMag

    local bracingMult = (player.onGround and player.crouching) and Constants.PLAYER_CROUCH_BRACING_MULT or 1.0
    if player.onGround then
        jx = jx / math.sqrt(bracingMult)
        -- Floor normal force cancels downward recoil into solid ground; upward boost stays intact!
        if jy > 0 then jy = 0 end
    end

    Physics.applyImpulse(player, jx, jy)

    local strMult = player.strengthMult or 1.0
    local lockDuration = Constants.PLAYER_RECOIL_GROUND_LOCK / (math.sqrt(strMult) * bracingMult)
    if player.onGround then
        player.recoilLockTimer = math.max(player.recoilLockTimer or 0, lockDuration)
    end

    local deltaV = impulseMag / Physics.getMass(player)
    if ctx and ctx.onShake and deltaV > 12 then
        ctx.onShake(deltaV * 0.032, 0.09)
    end
    return deltaV
end

-- Decoupled pure percentage damage mitigation (zero flat soak):
--   DamageShare = (Pen / (Pen + TargetQuality)) * (BaseMass / TotalMass)
function PlayerCombat.calculateDamageTaken(rawDamage, targetQuality, incomingPenetration, totalMass, baseMass)
    local share = PlayerStats.damageShare(
        incomingPenetration or Constants.BASE_PENETRATION,
        targetQuality,
        totalMass,
        baseMass
    )
    return math.max(1, math.floor(rawDamage * share + 0.5))
end

-- Post-mitigation damage roll in [Constants.DAMAGE_ROLL_MIN, Constants.DAMAGE_ROLL_MAX] (50%..150%).
function PlayerCombat.rollPostMitigation(mitigatedDamage, forcedRoll)
    local roll = forcedRoll ~= nil and forcedRoll
        or (Constants.DAMAGE_ROLL_MIN + math.random() * (Constants.DAMAGE_ROLL_MAX - Constants.DAMAGE_ROLL_MIN))
    return math.max(1, math.floor(math.max(0, mitigatedDamage or 0) * roll + 0.5))
end

-- Rolls Accuracy Crit: CritChance = CR / (CR + 1), CritDamage = DMG * (CR + 2).
-- Keeps float precision so final rounding occurs ONCE inside rollPostMitigation.
function PlayerCombat.rollCrit(baseDamage, critRating)
    local cr = math.max(0, critRating or 0)
    if cr > 0 and math.random() < PlayerStats.critChance(cr) then
        return baseDamage * PlayerStats.critDamageMultiplier(cr), true
    end
    return baseDamage, false
end

function PlayerCombat.explode(ctx, gameState, player, x, y, radius, damage, element, color, assets, damageEnemyFn, penetration)
    Effects.spawnParticles(ctx, x, y, color or { 1, 0.5, 0.15 }, 22, radius * 2.4)
    Effects.spawnSpriteFx(ctx, "fxExplode", x, y, 0.40, math.max(1.5, radius / 42))
    if ctx.onShake then ctx.onShake(radius * 0.055, 0.20) end
    AssetLoader.playSound(assets, "explosion")

    local blastPen = penetration or Constants.BASE_PENETRATION
    for _, enemy in ipairs(ctx.enemies) do
        if enemy.hp > 0 then
            local dx = WorldGrid.shortestHorizontalDistance(enemy.x, x)
            local dy = (enemy.y - enemy.h * 0.5) - y
            local dist = math.sqrt(dx * dx + dy * dy)
            if dist <= radius + enemy.w * 0.5 then
                local invDist = dist > 1 and (1 / dist) or 1
                local falloff = math.max(0.35, 1 - dist / (radius * 1.35))
                local knockX = dx * invDist * 400 * falloff
                local knockY = (dy * invDist * 160 - 240) * falloff
                local hitDmg, isCrit = PlayerCombat.rollCrit(damage, player and player.critRating or 0)
                damageEnemyFn(ctx, gameState, player, enemy, hitDmg, knockX, knockY, element, assets, blastPen, 10, isCrit)
            end
        end
    end

    -- Apply a weighty shockwave push to the player if standing right next to a blast (no self-damage).
    if player then
        local pdx = WorldGrid.shortestHorizontalDistance(player.x, x)
        local pdy = (player.y - player.h * 0.5) - y
        local pDist = math.sqrt(pdx * pdx + pdy * pdy)
        if pDist > 4 and pDist < radius * 1.15 then
            local pFalloff = 1 - (pDist / (radius * 1.15))
            local pInv = 1 / pDist
            Physics.applyImpulse(player, pdx * pInv * 17000 * pFalloff, -12000 * pFalloff)
        end
    end
end

-- Starts symmetric pre-shot windup (0.5 * weapon.rate before shot, 0.5 * weapon.rate recovery after).
-- Total cycle time equals weapon.rate exactly so sustained DPS is invariant!
function PlayerCombat.beginPrimaryAttack(ctx, gameState, player, weapon, aimAngle, assets)
    if not weapon or (player.windupTimer or 0) > 0 or (player.attackCd or 0) > 0 then
        return false
    end
    if (weapon.energy or 0) > 0 and player.energy < weapon.energy then
        if ctx and ctx.onToast then ctx.onToast("Low Energy!") end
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

-- Advances active firearm/melee windup and releases the shot when windup completes.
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
    -- Every weapon outputs energy STRICTLY proportional to its Suit Energy cost:
    --   shotEnergy = weapon.energy * DAMAGE_PER_ENERGY
    -- Battery ONLY expands maxEnergy and energyRegen (never inflates bullet speed/damage).
    local pellets = math.max(1, weapon.pellets or 1)
    local energyCost = weapon.energy or 0
    local rate = weapon.rate or Constants.TARGET_HIT_INTERVAL
    local shotEnergy = energyCost > 0
        and (energyCost * Constants.DAMAGE_PER_ENERGY)
        or (weapon.energyPerShot or (Constants.BATTERY_BASE_POWER * rate))
    local projEnergy = shotEnergy / pellets
    local pen = weapon.penetration or Constants.BASE_PENETRATION
    local projMass = weapon.projMass or 2.0
    local sOffY = shoulderOffsetY(player)
    local muzzleX = player.x + math.cos(aimAngle) * 24
    local muzzleY = player.y + sOffY + math.sin(aimAngle) * 24

    local recovery = fromWindup and (rate * Constants.WEAPON_RECOVERY_FRACTION) or rate

    if energyCost > 0 and player.energy < energyCost then
        if ctx and ctx.onToast then ctx.onToast("Low Energy!") end
        player.attackCd = 0.2
        return
    end
    if energyCost > 0 then
        player.energy = player.energy - energyCost
        player.energyDelay = 0.65
    end
    player.attackCd = recovery
    player.recoveryTimer = recovery
    player.recoveryTotal = math.max(0.01, recovery)

    if weapon.kind == "ranged" then
        player.muzzleFlash = 0.08

        local isExplosive = (weapon.blast or 0) > 0
        local launchSpeed = Physics.projectileSpeedFromEnergy(projEnergy, projMass)

        for _ = 1, pellets do
            local shotAngle = aimAngle + (math.random() - 0.5) * weapon.spread
            local shotDmg, isCrit = PlayerCombat.rollCrit(projEnergy, player.critRating)
            local critMult = isCrit and PlayerStats.critDamageMultiplier(player.critRating) or 1.0
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = muzzleX,
                y = muzzleY,
                vx = math.cos(shotAngle) * launchSpeed + (player.vx or 0) * 0.35,
                vy = math.sin(shotAngle) * launchSpeed + (player.vy or 0) * 0.25,
                fromPlayer = true,
                dmg = shotDmg,
                isCrit = isCrit,
                critMult = critMult,
                kineticSpeedDamage = not isExplosive,
                pen = pen,
                projMass = projMass,
                elem = weapon.element,
                color = isCrit and { 1.0, 0.94, 0.35 } or weapon.elemColor,
                pierce = weapon.pierce,
                blast = weapon.blast or 0,
                grav = isExplosive and 360 or 0,
                life = 1.4,
                r = isExplosive and 7 or (isCrit and 5 or 4),
            }
        end

        -- Exact 1:1 Newton's Third Law recoil momentum: J = pellets * projMass * launchSpeed
        local recoil = PlayerCombat.computeRecoilImpulse(pellets, projMass, launchSpeed)
        PlayerCombat.applyWeaponRecoil(ctx, player, aimAngle, recoil)

        AssetLoader.playSound(assets, "shoot")
    else
        player.slashTimer = 0.16
        player.meleeAnimTimer = 0.32
        player.slashAngle = aimAngle
        player.slashReach = weapon.reach
        player.slashArc = weapon.arc
        player.slashCol = weapon.elemColor
        AssetLoader.playSound(assets, "melee")

        for _, enemy in ipairs(ctx.enemies) do
            if enemy.hp > 0 then
                local dx = WorldGrid.shortestHorizontalDistance(enemy.x, player.x)
                local dy = (enemy.y - enemy.h * 0.5) - (player.y + sOffY + 4)
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist <= weapon.reach + enemy.w * 0.5 then
                    local enemyAngle = math.atan2(dy, dx)
                    local angleDiff = math.abs(((enemyAngle - aimAngle + math.pi) % (math.pi * 2)) - math.pi)
                    if angleDiff <= weapon.arc * 0.55 then
                        local hitDmg, isCrit = PlayerCombat.rollCrit(projEnergy, player.critRating)
                        damageEnemyFn(ctx, gameState, player, enemy, hitDmg, math.cos(aimAngle) * (weapon.knock * 1.25), -145, weapon.element, assets, pen, projMass, isCrit)
                        if ctx and ctx.onShake then ctx.onShake(3.0, 0.08) end
                    end
                end
            end
        end
    end
end

function PlayerCombat.fireAltAbility(ctx, gameState, player, weapon, aimAngle, assets, damageEnemyFn)
    local altEnergy = weapon.altEnergy or 0
    if player.altCd > 0 or player.energy < altEnergy then
        return
    end
    player.energy = player.energy - altEnergy
    player.energyDelay = 0.75
    player.altCd = weapon.altCd
    -- Alt-ability output is strictly proportional to Suit Energy spent (no Battery damage inflation)
    local altShotEnergy = altEnergy * Constants.DAMAGE_PER_ENERGY
    local pen = weapon.penetration or Constants.BASE_PENETRATION
    local projMass = weapon.projMass or 4.0
    local sOffY = shoulderOffsetY(player)
    AssetLoader.playSound(assets, "alt")

    local altId = weapon.altId
    if altId == "grenade" then
        local grenMass = 8.0
        local grenSpeed = 440
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = player.x + math.cos(aimAngle) * 22,
            y = player.y + sOffY,
            vx = math.cos(aimAngle) * grenSpeed + (player.vx or 0) * 0.35,
            vy = math.sin(aimAngle) * grenSpeed - 150,
            fromPlayer = true,
            bouncy = true,
            mass = grenMass,
            projMass = grenMass,
            pen = pen,
            drag = Constants.PROJECTILE_AIR_DRAG,
            linearDrag = 0,
            gravityScale = 0.78,
            restitution = 0.62,
            dmg = altShotEnergy,
            elem = "plasma",
            color = { 1, 0.55, 0.15 },
            blast = 105,
            life = 1.6,
            r = 7,
        }
        local recoil = PlayerCombat.computeRecoilImpulse(1, grenMass, grenSpeed)
        PlayerCombat.applyWeaponRecoil(ctx, player, aimAngle, recoil)
    elseif altId == "burst" then
        player.muzzleFlash = 0.10
        local burstCount = 4
        local shotEnergy = altShotEnergy / burstCount
        local shotSpeed = Physics.projectileSpeedFromEnergy(shotEnergy, projMass)
        for i = 0, burstCount - 1 do
            local shotAngle = aimAngle + (i - 1.5) * 0.06
            local shotDmg, isCrit = PlayerCombat.rollCrit(shotEnergy, player.critRating)
            local critMult = isCrit and PlayerStats.critDamageMultiplier(player.critRating) or 1.0
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = player.x + math.cos(shotAngle) * 24,
                y = player.y + sOffY + math.sin(shotAngle) * 24,
                vx = math.cos(shotAngle) * shotSpeed,
                vy = math.sin(shotAngle) * shotSpeed,
                fromPlayer = true,
                dmg = shotDmg,
                isCrit = isCrit,
                critMult = critMult,
                kineticSpeedDamage = true,
                pen = pen,
                projMass = projMass,
                elem = weapon.element,
                color = isCrit and { 1.0, 0.94, 0.35 } or weapon.elemColor,
                life = 1.3,
                r = isCrit and 5 or 4,
            }
        end
        local recoil = PlayerCombat.computeRecoilImpulse(burstCount, projMass, shotSpeed)
        PlayerCombat.applyWeaponRecoil(ctx, player, aimAngle, recoil)
    elseif altId == "emp" then
        PlayerCombat.explode(ctx, gameState, player, player.x, player.y + sOffY + 8, 155, altShotEnergy, "cryo", { 0.35, 0.92, 1.0 }, assets, damageEnemyFn, pen)
    elseif altId == "recoil" then
        player.muzzleFlash = 0.12
        local slugMass = projMass * 3.0
        local slugEnergy = altShotEnergy
        local slugSpeed = Physics.projectileSpeedFromEnergy(slugEnergy, slugMass)
        local shotDmg, isCrit = PlayerCombat.rollCrit(slugEnergy, player.critRating)
        local critMult = isCrit and PlayerStats.critDamageMultiplier(player.critRating) or 1.0
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = player.x + math.cos(aimAngle) * 24,
            y = player.y + sOffY,
            vx = math.cos(aimAngle) * slugSpeed,
            vy = math.sin(aimAngle) * slugSpeed,
            fromPlayer = true,
            dmg = shotDmg,
            isCrit = isCrit,
            critMult = critMult,
            kineticSpeedDamage = true,
            pen = math.floor(pen * 1.35 + 0.5),
            projMass = slugMass,
            elem = weapon.element,
            color = { 1, 0.95, 0.3 },
            pierce = true,
            life = 1.1,
            r = 6,
        }
        local recoil = PlayerCombat.computeRecoilImpulse(1, slugMass, slugSpeed)
        PlayerCombat.applyWeaponRecoil(ctx, player, aimAngle, recoil)
        player.onGround = false
    elseif altId == "parry" then
        player.parryTimer = 0.65
        Effects.spawnText(ctx, player.x, player.y - 68, "AEGIS PARRY", { 0.35, 0.92, 1.0 })
    elseif altId == "blink" then
        -- Real collision-checked physics dash burst (zero wall teleportation!)
        player.invuln = 0.30
        local startX = player.x
        local dashSpeed = 680 * math.sqrt((player.strengthMult or 1.0) * Constants.PLAYER_MASS / Physics.getMass(player))
        local dashImpulse = dashSpeed * Physics.getMass(player)
        Physics.applyImpulse(player, math.cos(aimAngle) * dashImpulse, math.sin(aimAngle) * dashImpulse * 0.5 - 120 * Physics.getMass(player))
        player.knockbackTimer = 0.14
        for _, enemy in ipairs(ctx.enemies) do
            if enemy.hp > 0 then
                local dx = WorldGrid.shortestHorizontalDistance(enemy.x, startX)
                if math.abs(dx) < 170 and math.abs(enemy.y - player.y) < 68 then
                    local hitDmg, isCrit = PlayerCombat.rollCrit(altShotEnergy, player.critRating)
                    damageEnemyFn(ctx, gameState, player, enemy, hitDmg, math.cos(aimAngle) * 280, -120, weapon.element, assets, pen, projMass, isCrit)
                end
            end
        end
        Effects.spawnParticles(ctx, player.x, player.y + sOffY + 8, weapon.elemColor, 14, 180)
    elseif altId == "slam" then
        PlayerCombat.explode(ctx, gameState, player, player.x, player.y - 12, 145, altShotEnergy, weapon.element, weapon.elemColor, assets, damageEnemyFn, pen)
    elseif altId == "whirlwind" then
        local reach = (weapon.reach or 72) + 22
        player.slashTimer = 0.28
        player.meleeAnimTimer = 0.38
        player.slashAngle = aimAngle
        player.slashReach = reach
        player.slashArc = math.pi * 2
        player.slashCol = weapon.elemColor
        PlayerCombat.explode(ctx, gameState, player, player.x, player.y + sOffY + 8, reach, altShotEnergy, weapon.element, weapon.elemColor, assets, damageEnemyFn, pen)
    end
end

function PlayerCombat.damagePlayer(ctx, gameState, player, rawDamage, assets, knockDirX, knockStrength, incomingPenetration)
    if player.invuln > 0 then
        return
    end
    if player.parryTimer > 0 then
        player.parryTimer = 0
        Effects.spawnText(ctx, player.x, player.y - 66, "PARRIED!", { 0.35, 0.95, 1.0 })
        AssetLoader.playSound(assets, "alt")
        return
    end

    local targetQuality = player.armorQuality or Constants.BASE_ARMOR_QUALITY
    local effPen = incomingPenetration or Constants.BASE_PENETRATION
    local share = PlayerStats.damageShare(effPen, targetQuality, player.mass, player.baseMass or Constants.PLAYER_MASS)
    local finalDamage = PlayerCombat.rollPostMitigation(rawDamage * share)
    player.hp = player.hp - finalDamage
    player.invuln = 0.65

    if knockDirX and knockDirX ~= 0 then
        local impulse = knockStrength or 21000
        Physics.applyImpulse(player, knockDirX * impulse, -impulse * 0.68)
        player.knockbackTimer = Constants.PLAYER_KNOCKBACK_STUN
        player.onGround = false
    end
    if ctx and ctx.onShake then
        ctx.onShake(6.0, 0.16)
    end

    Effects.spawnText(ctx, player.x, player.y - 60, "-" .. finalDamage, { 1.0, 0.30, 0.28 })
    Effects.spawnParticles(ctx, player.x, player.y - 28, { 1.0, 0.25, 0.25 }, 10, 170)
    AssetLoader.playSound(assets, "hit")

    if player.hp <= 0 then
        PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets)
    end
end

-- Unified collision damage (fall, wall slam, ceiling slam, creature impact).
-- Zero safe speed: all speeds compute impact damage; scuffs below COLLISION_MIN_HP_RATIO
-- of maxHP are silently ignored.
function PlayerCombat.applyCollisionDamage(ctx, gameState, player, rawDamage, label, assets, incomingPenetration)
    if (rawDamage or 0) <= 0 or (player.collisionDamageCd or 0) > 0 then
        return 0
    end
    local targetMass = Physics.getMass(player)
    local targetQuality = player.armorQuality or Constants.BASE_ARMOR_QUALITY
    local effectivePen = incomingPenetration or Physics.collisionPenetrationFromMass(targetMass)
    local mitigated = rawDamage * PlayerStats.damageShare(effectivePen, targetQuality, targetMass, player.baseMass or Constants.PLAYER_MASS)
    if not Physics.shouldApplyCollisionDamage(mitigated, player.maxHP) then
        return 0
    end

    local finalDamage = math.max(1, math.floor(mitigated + 0.5))
    player.hp = player.hp - finalDamage
    player.collisionDamageCd = 0.16

    if ctx and ctx.onShake then
        ctx.onShake(3.0 + finalDamage * 0.12, 0.14)
    end
    Effects.spawnText(ctx, player.x, player.y - 64, (label or "IMPACT") .. " -" .. finalDamage, { 1.0, 0.52, 0.24 })
    Effects.spawnParticles(ctx, player.x, player.y - 24, { 1.0, 0.62, 0.28 }, 10, 175)
    AssetLoader.playSound(assets, "hit")

    if player.hp <= 0 then
        PlayerDeath.handleDeath(gameState, player, ctx and ctx.onDeath, assets)
    end
    return finalDamage
end

return PlayerCombat
