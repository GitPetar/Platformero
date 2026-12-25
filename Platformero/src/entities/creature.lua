-- =============================================================================
-- UNIFIED OOP CREATURE HIERARCHY (src/entities/creature.lua — v0.19.0)
-- Single source of truth for ALL creatures (Player, Raiders, Stalkers, Drones,
-- Vault Guardians, and The Sovereign Architect):
--   - All stats (HP, Battery, Mass, Armor Quality, Penetration, Damage) are
--     exact Lua doubles (floats) internally and formatted as integers on HUD.
--   - BatteryRegen = maxBattery * BASE_BATTERY_REGEN_PER_SEC (continuous;
--     never stops while shooting).
--   - AR = (Total_Armor_Quality / (Penetration + Total_Armor_Quality))
--          * Total_Armor_Mass * ARMOR_RATING_PER_KG_MULTIPLIER
--   - Damage(final) = Damage / AR
--   - GearedCreature: equips ItemFactory weapon & armor; Battery scales
--     maxEnergy & energyRegen.
--   - GearlessCreature: naked mass, Armor Quality, and Penetration scale by
--     2^(level/10); natural attack power scales directly with Battery 2^(bat/10).
-- =============================================================================

local Constants = require("src.config.constants")
local Physics = require("src.world.physics")

local Creature = {}
Creature.__index = Creature

-- Exact exponential per-level attribute multiplier: 2^(points / 10).
function Creature.attributeMultiplier(points)
    return math.pow(Constants.LEVEL_POWER_STEP, math.max(0, points or 0))
end

-- Exact Armor Rating formula:
--   AR = (Total_Armor_Quality / (Penetration + Total_Armor_Quality))
--        * Total_Armor_Mass * ARMOR_RATING_PER_KG_MULTIPLIER
function Creature.armorRating(penetration, totalArmorQuality, totalArmorMass)
    local pen = math.max(0, penetration or Constants.BASE_NAKED_PENETRATION)
    local quality = math.max(1e-9, totalArmorQuality or Constants.BASE_NAKED_ARMOR)
    local mass = math.max(0.1, totalArmorMass or Constants.BASE_CREATURE_MASS)
    return (quality / (pen + quality)) * mass * Constants.ARMOR_RATING_PER_KG_MULTIPLIER
end

-- Exact DamageShare = 1 / AR, so Damage(final) = Damage / AR.
function Creature.damageShare(penetration, totalArmorQuality, totalArmorMass, _baseMass)
    local ar = Creature.armorRating(penetration, totalArmorQuality, totalArmorMass)
    return 1.0 / math.max(1e-9, ar)
end

-- Exact Accuracy Crit formulas:
--   CritChance = CR / (CR + 1), CritMult = CR + 2, Expected Avg Mult = CR + 1 = 2^(acc / 10)
function Creature.critChance(critRating)
    local cr = math.max(0, critRating or 0)
    return cr / (cr + 1)
end

function Creature.critDamageMultiplier(critRating)
    local cr = math.max(0, critRating or 0)
    return cr + 2
end

-- Post-mitigation damage roll in [DAMAGE_ROLL_MIN, DAMAGE_ROLL_MAX] (50%..150%), float precision preserved.
function Creature.rollPostMitigation(mitigatedDamage, forcedRoll)
    local roll = forcedRoll ~= nil and forcedRoll
        or (Constants.DAMAGE_ROLL_MIN + math.random() * (Constants.DAMAGE_ROLL_MAX - Constants.DAMAGE_ROLL_MIN))
    return math.max(0, (mitigatedDamage or 0) * roll)
end

-- Rolls Accuracy Crit on outgoing energy/damage while preserving float precision.
function Creature.rollCrit(baseDamage, critRating)
    local cr = math.max(0, critRating or 0)
    if cr > 0 and math.random() < Creature.critChance(cr) then
        local mult = Creature.critDamageMultiplier(cr)
        return baseDamage * mult, true, mult
    end
    return baseDamage, false, 1.0
end

-- Base constructor shared by all creatures.
function Creature.new(spec, mt)
    spec = spec or {}
    local self = setmetatable({
        x = spec.x or 0,
        y = spec.y or 0,
        vx = spec.vx or 0,
        vy = spec.vy or 0,
        w = spec.w or 24,
        h = spec.h or Constants.PLAYER_STANDING_HEIGHT,
        facing = spec.facing or 1,

        level = math.max(1, spec.level or 1),
        stats = spec.stats or { vit = 0, str = 0, bat = 0, acc = 0 },
        isPlayer = spec.isPlayer and true or false,
        hasGear = spec.hasGear and true or false,

        -- Species baseline properties (floats)
        baseMass = spec.baseMass or Constants.BASE_CREATURE_MASS,
        baseHP = spec.baseHP or Constants.BASE_HP,
        baseEnergy = spec.baseEnergy or Constants.BASE_BATTERY,
        baseWalkSpeed = spec.baseWalkSpeed or Constants.PLAYER_BASE_WALK_SPEED,
        baseJumpSpeed = spec.baseJumpSpeed or Constants.PLAYER_BASE_JUMP_SPEED,
        baseAttackEnergy = spec.baseAttackEnergy or (Constants.BASE_BATTERY / Constants.AVERAGE_FIGHT_DURATION),
        baseAttackInterval = spec.baseAttackInterval or Constants.TARGET_HIT_INTERVAL,

        -- Physical body defaults
        mass = spec.baseMass or Constants.BASE_CREATURE_MASS,
        drag = spec.drag ~= nil and spec.drag or Constants.PLAYER_AIR_DRAG,
        linearDrag = spec.linearDrag ~= nil and spec.linearDrag or Constants.PLAYER_LINEAR_DRAG,
        gravityScale = spec.gravityScale ~= nil and spec.gravityScale or 1.0,
        restitution = spec.restitution or 0.0,
        knockbackTimer = 0,
        onGround = false,

        -- Combat & Battery state (exact floats internally)
        hp = spec.baseHP or Constants.BASE_HP,
        maxHP = spec.baseHP or Constants.BASE_HP,
        energy = spec.baseEnergy or Constants.BASE_BATTERY,
        maxEnergy = spec.baseEnergy or Constants.BASE_BATTERY,
        energyRegen = (spec.baseEnergy or Constants.BASE_BATTERY) * Constants.BASE_BATTERY_REGEN_PER_SEC,
        energyDelay = 0,
        invuln = 0,
        hitFlash = 0,
        burnTimer = 0,
        burnDps = 0,
        slowTimer = 0,
    }, mt or Creature)
    return self
end

-- Default hook overridden by GearedCreature and GearlessCreature.
function Creature:computeGearOrInnateStats(_weapon, _armor, _batMult)
    return {
        mass = self.baseMass,
        armorQuality = Constants.BASE_NAKED_ARMOR,
        penetration = Constants.BASE_NAKED_PENETRATION,
        bonusHP = 0,
        bonusEnergy = 0,
        attackInterval = self.baseAttackInterval,
        attackEnergyCost = self.baseAttackEnergy,
        shotEnergy = self.baseAttackEnergy * Constants.DAMAGE_PER_ENERGY,
    }
end

-- Unified stat recalculation for EVERY creature (Player, Geared Enemies, Gearless Creatures).
function Creature:recalculateStats(weapon, armor)
    local stats = self.stats or { vit = 0, str = 0, bat = 0, acc = 0 }
    local vitMult = Creature.attributeMultiplier(stats.vit)
    local strMult = Creature.attributeMultiplier(stats.str)
    local batMult = Creature.attributeMultiplier(stats.bat)
    local accMult = Creature.attributeMultiplier(stats.acc)

    local profile = self:computeGearOrInnateStats(weapon, armor, batMult)

    local baseMass = math.max(0.1, self.baseMass or Constants.BASE_CREATURE_MASS)
    local totalMass = math.max(baseMass, profile.mass or baseMass)
    local armorQuality = math.max(1e-9, profile.armorQuality or Constants.BASE_NAKED_ARMOR)
    local penetration = math.max(1e-9, profile.penetration or Constants.BASE_NAKED_PENETRATION)

    -- 1. Energy-derived movement & jump velocity (v = sqrt(2 * Energy / TotalMass), zero floors)
    local baseMoveEnergy = 0.5 * baseMass * self.baseWalkSpeed * self.baseWalkSpeed
    local baseJumpEnergy = 0.5 * baseMass * self.baseJumpSpeed * self.baseJumpSpeed
    local walkSpeed = math.sqrt((2 * baseMoveEnergy * strMult) / totalMass)
    local jumpSpeed = math.sqrt((2 * baseJumpEnergy * strMult) / totalMass)
    local motorMassRatio = (baseMass * math.sqrt(strMult)) / totalMass

    -- 2. Vitals, Battery & Continuous BatteryRegen = maxEnergy * BASE_BATTERY_REGEN_PER_SEC
    local maxHP = (self.baseHP + (profile.bonusHP or 0)) * vitMult
    local maxEnergy = (self.baseEnergy + (profile.bonusEnergy or 0)) * batMult
    local energyRegen = maxEnergy * Constants.BASE_BATTERY_REGEN_PER_SEC
    local critRating = math.max(0, accMult - 1.0)
    local critChance = Creature.critChance(critRating)
    local critMult = Creature.critDamageMultiplier(critRating)

    -- 3. Exact Armor Rating, EHP & Normalized Power
    local refPen = math.pow(2, (self.level or 1) / 10) * Constants.BASE_NAKED_PENETRATION
    local ar = Creature.armorRating(refPen, armorQuality, totalMass)
    local baseShare = 1.0 / math.max(1e-9, ar)
    local ehp = maxHP * ar

    local attackInterval = math.max(0.10, profile.attackInterval or Constants.TARGET_HIT_INTERVAL)
    local attackEnergyCost = math.max(1e-6, profile.attackEnergyCost or self.baseAttackEnergy)
    local shotEnergy = math.max(1e-6, profile.shotEnergy or (attackEnergyCost * Constants.DAMAGE_PER_ENERGY))

    local expectedCritMult = 1.0 + critRating
    local dps = (shotEnergy / attackInterval) * expectedCritMult
    local rawPower = dps * ehp
    local normalizedPower = Constants.LEVEL1_POWER_ANCHOR * (rawPower / Constants.RAW_LEVEL1_POWER)

    self.vitMult = vitMult
    self.strengthMult = strMult
    self.batteryMult = batMult
    self.accMult = accMult
    self.dmgMult = 1.0
    self.mass = totalMass
    self.massCushion = baseMass / totalMass
    self.armorQuality = armorQuality
    self.armorRating = ar
    self.defense = ar
    self.penetration = penetration
    self.damageShare = baseShare
    self.mitigationPct = (1.0 - math.min(1.0, baseShare)) * 100

    self.speed = walkSpeed
    self.speedRatio = walkSpeed / Constants.PLAYER_BASE_WALK_SPEED
    self.jumpVel = jumpSpeed
    self.motorMassRatio = motorMassRatio

    self.maxHP = maxHP
    self.maxEnergy = maxEnergy
    self.energyRegen = energyRegen
    self.critRating = critRating
    self.critChance = critChance
    self.critMult = critMult

    self.attackInterval = attackInterval
    self.attackEnergyCost = attackEnergyCost
    self.dmg = shotEnergy
    self.shotEnergy = shotEnergy
    self.ehp = ehp
    self.dps = dps
    self.rawPower = rawPower
    self.power = normalizedPower

    if self.hp > maxHP then self.hp = maxHP end
    if self.energy > maxEnergy then self.energy = maxEnergy end
    return self
end

-- Continuous Battery regeneration (NEVER stops while shooting).
function Creature:tickEnergy(dt)
    local regen = self.energyRegen or (self.maxEnergy * Constants.BASE_BATTERY_REGEN_PER_SEC)
    self.energy = math.min(self.maxEnergy or Constants.BASE_BATTERY, (self.energy or 0) + regen * dt)
end

-- Spends Battery without pausing regeneration. Returns true if creature had enough battery.
function Creature:spendEnergy(cost, _delay)
    local req = math.max(0, cost or 0)
    if req > 0 and (self.energy or 0) < req then
        return false
    end
    if req > 0 then
        self.energy = (self.energy or 0) - req
    end
    return true
end

-- Unified inelastic mass-ratio damage + knockback solver (x + y = 1) using Damage(final) = Damage / AR.
function Creature:takeDamage(rawDamage, incomingPenetration, knockX, knockY, projMass, opts)
    opts = opts or {}
    if self.hp <= 0 then return 0, 0 end
    if opts.respectInvuln and (self.invuln or 0) > 0 then return 0, 0 end

    local targetMass = Physics.getMass(self)
    local impactMass = math.max(0, projMass or 0)
    local damageFraction = impactMass > 0 and (targetMass / (impactMass + targetMass)) or 1.0
    local knockbackFraction = 1.0 - damageFraction
    local knockbackEnergy = math.max(0, rawDamage or 0) * knockbackFraction

    local ar = Creature.armorRating(
        incomingPenetration or Constants.BASE_NAKED_PENETRATION,
        self.armorQuality or Constants.BASE_NAKED_ARMOR,
        targetMass
    )
    local postArDamage = ((rawDamage or 0) * damageFraction) / math.max(1e-9, ar)
    local finalDamage = Creature.rollPostMitigation(postArDamage, opts.forcedRoll)
    self.hp = self.hp - finalDamage
    self.hitFlash = 0.12

    local kbSpeed = 0
    if ((knockX and knockX ~= 0) or (knockY and knockY ~= 0)) and knockbackEnergy > 0 then
        local kx, ky = knockX or 0, knockY or 0
        local kLen = math.sqrt(kx * kx + ky * ky)
        if kLen > 0 then
            kbSpeed = Physics.knockbackSpeedFromEnergy(knockbackEnergy, targetMass)
            Physics.applyImpulse(self, (kx / kLen) * kbSpeed * targetMass, (ky / kLen) * kbSpeed * targetMass)
            if not self.isOmega then
                local stun = opts.knockbackStun or (self.isPlayer and Constants.PLAYER_KNOCKBACK_STUN or Constants.ENEMY_KNOCKBACK_STUN)
                self.knockbackTimer = math.max(self.knockbackTimer or 0, stun)
            end
            if (ky / kLen) < -0.1 then
                self.onGround = false
            end
        end
    end

    return finalDamage, kbSpeed
end

-- Unified kinetic collision damage mitigation using Damage(final) = Damage / AR.
function Creature:takeCollisionDamage(rawDamage, incomingPenetration)
    if self.hp <= 0 or (rawDamage or 0) <= 0 then
        return 0
    end
    local targetMass = Physics.getMass(self)
    local effectivePen = incomingPenetration or Physics.collisionPenetrationFromMass(targetMass)
    local ar = Creature.armorRating(effectivePen, self.armorQuality or Constants.BASE_NAKED_ARMOR, targetMass)
    local mitigated = rawDamage / math.max(1e-9, ar)
    if not Physics.shouldApplyCollisionDamage(mitigated, self.maxHP) then
        return 0
    end
    self.hp = self.hp - mitigated
    self.hitFlash = 0.12
    return mitigated
end

-- =============================================================================
-- SUBCLASS 1: GearedCreature (Player, Raider, Vault Guardian, Sovereign Architect)
-- Equips real ItemFactory weapons & armor. Battery scales maxEnergy & energyRegen.
-- =============================================================================
local GearedCreature = setmetatable({}, { __index = Creature })
GearedCreature.__index = GearedCreature

function GearedCreature.new(spec)
    spec = spec or {}
    spec.hasGear = true
    local self = Creature.new(spec, GearedCreature)
    self.weapon = spec.weapon
    self.armor = spec.armor
    return self
end

function GearedCreature:computeGearOrInnateStats(weapon, armor, _batMult)
    local activeWpn = weapon ~= nil and weapon or self.weapon
    local activeArm = armor ~= nil and armor or self.armor

    local armorMass = activeArm and (activeArm.mass or 0) or 0
    local armorQualityBonus = activeArm and (activeArm.armorQuality or 0) or 0
    local weaponPenBonus = activeWpn and (activeWpn.penetration or 0) or 0
    local attackInterval = activeWpn and (activeWpn.rate or Constants.TARGET_HIT_INTERVAL) or Constants.TARGET_HIT_INTERVAL
    local attackEnergy = activeWpn and (activeWpn.energy or self.baseAttackEnergy) or self.baseAttackEnergy
    local shotEnergy = attackEnergy * Constants.DAMAGE_PER_ENERGY

    return {
        mass = self.baseMass + armorMass,
        armorQuality = Constants.BASE_NAKED_ARMOR + armorQualityBonus,
        penetration = Constants.BASE_NAKED_PENETRATION + weaponPenBonus,
        bonusHP = activeArm and (activeArm.maxHP or 0) or 0,
        bonusEnergy = activeArm and (activeArm.maxEnergy or 0) or 0,
        attackInterval = attackInterval,
        attackEnergyCost = attackEnergy,
        shotEnergy = shotEnergy,
    }
end

-- =============================================================================
-- SUBCLASS 2: GearlessCreature (Stalker, Drone)
-- Carries no gun or armor:
--   - Naked mass scales with level: baseMass * 2^(level/10)
--   - Naked ArmorQuality scales with level: BASE_NAKED_ARMOR * 2^(level/10)
--   - Natural Penetration scales with level: BASE_NAKED_PENETRATION * 2^(level/10)
--   - Shooting / Attack power scales directly with Battery: baseAttackEnergy * DAMAGE_PER_ENERGY * 2^(bat/10)
-- =============================================================================
local GearlessCreature = setmetatable({}, { __index = Creature })
GearlessCreature.__index = GearlessCreature

function GearlessCreature.new(spec)
    spec = spec or {}
    spec.hasGear = false
    return Creature.new(spec, GearlessCreature)
end

function GearlessCreature:computeGearOrInnateStats(_weapon, _armor, batMult)
    local levelScale = math.pow(2, (self.level or 1) / 10)
    local nakedMass = self.baseMass * levelScale
    local nakedQuality = Constants.BASE_NAKED_ARMOR * levelScale
    local naturalPen = Constants.BASE_NAKED_PENETRATION * levelScale
    local attackEnergy = self.baseAttackEnergy
    local shotEnergy = attackEnergy * Constants.DAMAGE_PER_ENERGY * (batMult or 1.0)

    return {
        mass = nakedMass,
        armorQuality = nakedQuality,
        penetration = naturalPen,
        bonusHP = 0,
        bonusEnergy = 0,
        attackInterval = self.baseAttackInterval,
        attackEnergyCost = attackEnergy,
        shotEnergy = shotEnergy,
    }
end

return {
    Creature = Creature,
    GearedCreature = GearedCreature,
    GearlessCreature = GearlessCreature,
}
