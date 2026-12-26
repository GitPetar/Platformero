-- =============================================================================
-- UNIFIED OOP CREATURE HIERARCHY (src/entities/creature.lua — v0.21.0)
-- Single source of truth for ALL creatures (Player, Raiders, Stalkers, Drones,
-- Vault Guardians, and The Sovereign Architect):
--   - All stats (HP, Charge, Mass, Armor Quality, Penetration, Damage) are
--     exact Lua doubles (floats) internally and formatted cleanly on HUD.
--   - ChargeRegen = maxEnergy * CHARGE_REGEN_RATIO_PER_SEC (continuous;
--     never stops while shooting).
--   - AR = AR_BASE * (Total_Armor_Quality / (Penetration + Total_Armor_Quality))
--          * (Armor_Mass_For_AR / MASS_BASE)
--     where:
--       Total_Armor_Quality = ARMOR_QUALITY_BASE + equipped armorQuality
--       Armor_Mass_For_AR   = baseMass (naked) + equipped armorMass (EXCLUDES backpackMass!)
--   - Physics Mass (self.mass) = Armor_Mass_For_AR + backpackMass
--     (backpack encumbrance slows movement/jump/acceleration, increases knockback
--     inertia, recoil inertia, and collision KE, but NEVER increases AR).
--   - Damage(final) = Damage / AR
-- =============================================================================

local Constants = require("src.config.constants")
local Physics = require("src.world.physics")

local Creature = {}
Creature.__index = Creature

-- Exact exponential per-level attribute multiplier: 2^(points / 10).
function Creature.attributeMultiplier(points)
    return math.pow(Constants.ATTRIBUTE_STEP, math.max(0, points or 0))
end

-- Exact Armor Rating formula:
--   AR = AR_BASE * (Total_Armor_Quality / (Penetration + Total_Armor_Quality)) * (Armor_Mass_For_AR / MASS_BASE)
function Creature.armorRating(penetration, totalArmorQuality, totalArmorMass)
    local pen = math.max(0, penetration or Constants.PENETRATION_BASE)
    local quality = math.max(1e-9, totalArmorQuality or Constants.ARMOR_QUALITY_BASE)
    local mass = math.max(0.1, totalArmorMass or Constants.MASS_BASE)
    return Constants.AR_BASE * (quality / (pen + quality)) * (mass / Constants.MASS_BASE)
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
        baseMass = spec.baseMass or Constants.MASS_BASE,
        baseHP = spec.baseHP or Constants.HP_BASE,
        baseEnergy = spec.baseEnergy or Constants.CHARGE_BASE,
        baseWalkSpeed = spec.baseWalkSpeed or Constants.WALK_SPEED_BASE,
        baseJumpSpeed = spec.baseJumpSpeed or Constants.JUMP_SPEED_BASE,
        baseAttackEnergy = spec.baseAttackEnergy or (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION),
        baseAttackInterval = spec.baseAttackInterval or Constants.TARGET_HIT_INTERVAL,

        -- Physical body defaults
        mass = spec.baseMass or Constants.MASS_BASE,
        armorMassForAR = spec.baseMass or Constants.MASS_BASE,
        backpackMass = 0,
        drag = spec.drag ~= nil and spec.drag or Constants.BODY_QUADRATIC_DRAG,
        linearDrag = spec.linearDrag ~= nil and spec.linearDrag or Constants.BODY_STOKES_DRAG,
        gravityScale = spec.gravityScale ~= nil and spec.gravityScale or 1.0,
        restitution = spec.restitution or 0.0,
        onGround = false,

        -- Combat & Charge state (exact floats internally)
        hp = spec.baseHP or Constants.HP_BASE,
        maxHP = spec.baseHP or Constants.HP_BASE,
        energy = spec.baseEnergy or Constants.CHARGE_BASE,
        maxEnergy = spec.baseEnergy or Constants.CHARGE_BASE,
        energyRegen = (spec.baseEnergy or Constants.CHARGE_BASE) * Constants.CHARGE_REGEN_RATIO_PER_SEC,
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
        armorQuality = Constants.ARMOR_QUALITY_BASE,
        penetration = Constants.PENETRATION_BASE,
        bonusHP = 0,
        bonusEnergy = 0,
        attackInterval = self.baseAttackInterval,
        attackEnergyCost = self.baseAttackEnergy,
        shotEnergy = self.baseAttackEnergy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE),
    }
end

-- Unified stat recalculation for EVERY creature (Player, Geared Enemies, Gearless Creatures).
-- Optional `backpackMass` adds physical encumbrance to `self.mass` (movement, jump, knockback,
-- recoil, collision KE, grapple), while strictly excluding it from `self.armorMassForAR` and AR.
function Creature:recalculateStats(weapon, armor, backpackMass)
    local stats = self.stats or { vit = 0, str = 0, bat = 0, acc = 0 }
    local vitMult = Creature.attributeMultiplier(stats.vit)
    local strMult = Creature.attributeMultiplier(stats.str)
    local batMult = Creature.attributeMultiplier(stats.bat)
    local accMult = Creature.attributeMultiplier(stats.acc)

    local profile = self:computeGearOrInnateStats(weapon, armor, batMult)

    local baseMass = math.max(0.1, self.baseMass or Constants.MASS_BASE)
    local bodyMass = math.max(baseMass, profile.mass or baseMass) -- nakedMass + equippedArmorMass
    local carryMass = math.max(0, backpackMass or 0)
    local totalMass = bodyMass + carryMass -- full physics mass including backpack encumbrance
    local armorQuality = math.max(1e-9, profile.armorQuality or Constants.ARMOR_QUALITY_BASE)
    local penetration = math.max(1e-9, profile.penetration or Constants.PENETRATION_BASE)

    -- 1. Energy-derived movement & jump velocity (v = sqrt(2 * Energy / TotalMass), zero floors)
    local baseMoveEnergy = 0.5 * baseMass * self.baseWalkSpeed * self.baseWalkSpeed
    local baseJumpEnergy = 0.5 * baseMass * self.baseJumpSpeed * self.baseJumpSpeed
    local walkSpeed = math.sqrt((2 * baseMoveEnergy * strMult) / totalMass)
    local jumpSpeed = math.sqrt((2 * baseJumpEnergy * strMult) / totalMass)
    local motorMassRatio = (baseMass * math.sqrt(strMult)) / totalMass

    -- 2. Vitals, Charge & Continuous ChargeRegen = maxEnergy * CHARGE_REGEN_RATIO_PER_SEC
    local maxHP = (self.baseHP + (profile.bonusHP or 0)) * vitMult
    local maxEnergy = (self.baseEnergy + (profile.bonusEnergy or 0)) * batMult
    local energyRegen = maxEnergy * Constants.CHARGE_REGEN_RATIO_PER_SEC
    local critRating = math.max(0, accMult - 1.0)
    local critChance = Creature.critChance(critRating)
    local critMult = Creature.critDamageMultiplier(critRating)

    -- 3. Exact Armor Rating, EHP & Normalized Power (uses bodyMass ONLY, never backpackMass)
    local refPen = math.pow(2, (self.level or 1) / 10) * Constants.PENETRATION_BASE
    local ar = Creature.armorRating(refPen, armorQuality, bodyMass)
    local baseShare = 1.0 / math.max(1e-9, ar)
    local ehp = maxHP * ar

    local attackInterval = math.max(0.10, profile.attackInterval or Constants.TARGET_HIT_INTERVAL)
    local attackEnergyCost = math.max(1e-6, profile.attackEnergyCost or self.baseAttackEnergy)
    local shotEnergy = math.max(1e-6, profile.shotEnergy or (attackEnergyCost * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)))

    local expectedCritMult = 1.0 + critRating
    local dps = (shotEnergy / attackInterval) * expectedCritMult
    local rawPower = dps * ehp
    local normalizedPower = Constants.LEVEL1_COMBAT_RATING_ANCHOR * (rawPower / Constants.RAW_LEVEL1_COMBAT_RATING)

    self.vitMult = vitMult
    self.strengthMult = strMult
    self.batteryMult = batMult
    self.accMult = accMult
    self.dmgMult = 1.0
    self.mass = totalMass
    self.armorMassForAR = bodyMass
    self.backpackMass = carryMass
    self.massCushion = baseMass / totalMass
    self.armorQuality = armorQuality
    self.armorRating = ar
    self.defense = ar
    self.penetration = penetration
    self.damageShare = baseShare
    self.mitigationPct = (1.0 - math.min(1.0, baseShare)) * 100

    self.speed = walkSpeed
    self.speedRatio = walkSpeed / Constants.WALK_SPEED_BASE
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

-- Continuous Charge regeneration (NEVER stops while shooting).
function Creature:tickEnergy(dt)
    local regen = self.energyRegen or (self.maxEnergy * Constants.CHARGE_REGEN_RATIO_PER_SEC)
    self.energy = math.min(self.maxEnergy or Constants.CHARGE_BASE, (self.energy or 0) + regen * dt)
end

-- Spends Charge without pausing regeneration. Returns true if creature had enough Charge.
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

    local targetMass = Physics.getMass(self) -- full physical mass (body + backpack)
    local arMass = self.armorMassForAR or targetMass -- body + equipped armor ONLY (no backpack)
    local impactMass = math.max(0, projMass or 0)
    local damageFraction = impactMass > 0 and (targetMass / (impactMass + targetMass)) or 1.0
    local knockbackFraction = 1.0 - damageFraction
    local knockbackEnergy = math.max(0, rawDamage or 0) * knockbackFraction

    local ar = Creature.armorRating(
        incomingPenetration or Constants.PENETRATION_BASE,
        self.armorQuality or Constants.ARMOR_QUALITY_BASE,
        arMass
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
    local targetMass = Physics.getMass(self) -- full physical mass for collision Pen
    local arMass = self.armorMassForAR or targetMass -- body + equipped armor ONLY (no backpack)
    local effectivePen = incomingPenetration or Physics.collisionPenetrationFromMass(targetMass)
    local ar = Creature.armorRating(effectivePen, self.armorQuality or Constants.ARMOR_QUALITY_BASE, arMass)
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
    local shotEnergy = attackEnergy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)

    return {
        mass = self.baseMass + armorMass,
        armorQuality = Constants.ARMOR_QUALITY_BASE + armorQualityBonus,
        penetration = Constants.PENETRATION_BASE + weaponPenBonus,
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
--   - Naked ArmorQuality scales with level: ARMOR_QUALITY_BASE * 2^(level/10)
--   - Natural Penetration scales with level: PENETRATION_BASE * 2^(level/10)
--   - Shooting / Attack power scales directly with Battery: baseAttackEnergy * J/C * D/J * 2^(bat/10)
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
    local nakedQuality = Constants.ARMOR_QUALITY_BASE * levelScale
    local naturalPen = Constants.PENETRATION_BASE * levelScale
    local attackEnergy = self.baseAttackEnergy
    local shotEnergy = attackEnergy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE) * (batMult or 1.0)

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
