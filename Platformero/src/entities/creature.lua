-- =============================================================================
-- UNIFIED OOP CREATURE HIERARCHY (src/entities/creature.lua — v0.21.0)
-- Single source of truth for ALL creatures (Player, Raiders, Stalkers, Drones,
-- Vault Guardians, and The Sovereign Architect):
--   - All stats (HP, Charge, Mass, Armor Quality, Penetration, Damage) are
--     exact Lua doubles (floats) internally and formatted cleanly on HUD.
--   - ChargeRegen = maxEnergy * CHARGE_REGEN_RATIO_PER_SEC (continuous;
--     never stops while shooting).
--   - AR = AR_BASE * (Total_Armor_Quality / (Penetration + Total_Armor_Quality))
--          * (nakedPlusArmorMass / MASS_BASE)
--     where:
--       Total_Armor_Quality = ARMOR_QUALITY_BASE + equipped armorQuality
--       nakedPlusArmorMass  = baseMass (naked) + equippedArmorMass ONLY
--                             (NEVER weapon, grapple, pack, or backpack mass!)
--   - Physics Mass (self.mass / totalPhysicsMass)
--       = nakedPlusArmorMass + nonArmorEquipmentMass + backpackMass
--     (weapon, grapple, pack, and backpack encumbrance slow movement/jump/accel
--      and add knockback/recoil/collision inertia, but NEVER increase AR).
--   - Damage(final) = Damage / AR
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local CreatureComponents = require("src.config.creature_components")
local Physics = require("src.world.physics")

local Creature = {}
Creature.__index = Creature

-- Exact exponential per-level attribute multiplier: 2^(points / 10) (negative points scale smoothly < 1).
function Creature.attributeMultiplier(points)
    return math.pow(Constants.ATTRIBUTE_STEP, points or 0)
end

-- Display-safe tooltip/nameplate level: true negative levels show as Lv.0.
function Creature.displayLevel(level)
    return math.max(0, math.floor(level or 1))
end

-- Exact Armor Rating formula (naked + equipped armor mass ONLY; NEVER non-armor gear or backpack):
--   AR = AR_BASE * (Total_Armor_Quality / (Penetration + Total_Armor_Quality)) * (nakedPlusArmorMass / MASS_BASE)
function Creature.armorRating(penetration, totalArmorQuality, nakedPlusArmorMass)
    local pen = math.max(0, penetration or Constants.PENETRATION_BASE)
    local quality = math.max(1e-9, totalArmorQuality or Constants.ARMOR_QUALITY_BASE)
    local arMass = math.max(0.1, nakedPlusArmorMass or Constants.MASS_BASE)
    return Constants.AR_BASE * (quality / (pen + quality)) * (arMass / Constants.MASS_BASE)
end

-- Exact DamageShare = 1 / AR, so Damage(final) = Damage / AR.
function Creature.damageShare(penetration, totalArmorQuality, nakedPlusArmorMass, _baseMass)
    local ar = Creature.armorRating(penetration, totalArmorQuality, nakedPlusArmorMass)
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
        h = spec.h or Constants.HUMANOID_STANDING_HEIGHT,
        facing = spec.facing or 1,

        level = (spec.level ~= nil) and math.floor(spec.level) or 1,
        stats = spec.stats or { vit = 0, str = 0, bat = 0, acc = 0 },
        isPlayer = spec.isPlayer and true or false,
        hasGear = spec.hasGear and true or false,
        faction = spec.faction or (spec.isPlayer and Factions.ID.CORPORATE or Factions.ID.HOSTILE),
        tags = spec.tags or {},
        components = spec.components or {},
        _sinceDamageTimer = 999,
        _isPostRegenerating = false,
        brain = spec.brain,

        -- Species baseline properties (floats)
        baseMass = spec.baseMass or Constants.MASS_BASE,
        baseHP = spec.baseHP or Constants.HP_BASE,
        baseEnergy = spec.baseEnergy or Constants.CHARGE_BASE,
        baseWalkSpeed = spec.baseWalkSpeed or Constants.WALK_SPEED_BASE,
        baseJumpSpeed = (spec.baseJumpSpeed ~= nil) and spec.baseJumpSpeed or Constants.JUMP_SPEED_BASE,
        groundAccelMult = spec.groundAccelMult or 1.0,
        baseAttackEnergy = spec.baseAttackEnergy or (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION),
        baseAttackInterval = spec.baseAttackInterval or Constants.TARGET_HIT_INTERVAL,

        -- Physical body defaults
        mass = spec.baseMass or Constants.MASS_BASE, -- totalPhysicsMass (naked + armor + non-armor gear + backpack)
        nakedPlusArmorMass = spec.baseMass or Constants.MASS_BASE, -- ONLY naked + equipped armor (strictly for AR)
        armorMassForAR = spec.baseMass or Constants.MASS_BASE, -- alias of nakedPlusArmorMass
        nonArmorEquipmentMass = 0, -- equipped weapon + grapple + pack (physics only, NEVER AR)
        backpackMass = 0, -- unequipped backpack cargo (physics only, NEVER AR)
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
        hazardCooldown = 0,     -- Throttles repeated spike/lava ticks ONLY (never blocks bullets!)
        hitFlash = 0,
        attackCd = 0,           -- Cooldown (s) between attacks (melee bites, weapon shots) for ALL creatures
        recoilLockTimer = 0,    -- Brief grounded motor-yield window after firing so heavy recoil visibly slides
        shootAnimTimer = 0,
        burnTimer = 0,
        burnDps = 0,
        slowTimer = 0,
    }, mt or Creature)
    return self
end

-- Default hook overridden by GearedCreature and GearlessCreature.
function Creature:computeGearOrInnateStats(_weapon, _armor, _batMult)
    return {
        nakedPlusArmorMass = self.baseMass,
        nonArmorEquipmentMass = 0,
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
-- STRICT MASS SEPARATION:
--   nakedPlusArmorMass    = nakedMass + equippedArmorMass ONLY (used for AR)
--   nonArmorEquipmentMass = equipped weapon + grapple + pack mass (physics ONLY, NEVER AR)
--   carryBackpackMass     = unequipped backpack cargo mass (physics ONLY, NEVER AR)
--   totalPhysicsMass      = nakedPlusArmorMass + nonArmorEquipmentMass + carryBackpackMass (self.mass)
function Creature:recalculateStats(weapon, armor, backpackMass, extraNonArmorEquipmentMass)
    local stats = self.stats or { vit = 0, str = 0, bat = 0, acc = 0 }
    local vitMult = Creature.attributeMultiplier(stats.vit)
    local strMult = Creature.attributeMultiplier(stats.str)
    local batMult = Creature.attributeMultiplier(stats.bat)
    local accMult = Creature.attributeMultiplier(stats.acc)

    local profile = self:computeGearOrInnateStats(weapon, armor, batMult)

    local nakedMass = math.max(0.1, self.baseMass or Constants.MASS_BASE)
    local nakedPlusArmorMass = math.max(0.1, profile.nakedPlusArmorMass or profile.mass or nakedMass)
    local effectiveNakedMass = math.min(nakedMass, nakedPlusArmorMass)
    local nonArmorEquipmentMass = math.max(0, profile.nonArmorEquipmentMass or 0) + math.max(0, extraNonArmorEquipmentMass or 0)
    local carryBackpackMass = math.max(0, backpackMass or 0)
    local totalPhysicsMass = nakedPlusArmorMass + nonArmorEquipmentMass + carryBackpackMass
    local armorQuality = math.max(1e-9, profile.armorQuality or Constants.ARMOR_QUALITY_BASE)
    local penetration = math.max(1e-9, profile.penetration or Constants.PENETRATION_BASE)

    -- 1. Energy-derived movement & jump velocity (v = sqrt(2 * Energy / totalPhysicsMass), zero floors)
    -- Using effectiveNakedMass keeps negative-level creatures from accelerating as their biological mass shrinks.
    local baseMoveEnergy = 0.5 * effectiveNakedMass * self.baseWalkSpeed * self.baseWalkSpeed
    local baseJumpEnergy = 0.5 * effectiveNakedMass * self.baseJumpSpeed * self.baseJumpSpeed
    local walkSpeed = math.sqrt((2 * baseMoveEnergy * strMult) / totalPhysicsMass)
    local jumpSpeed = math.sqrt((2 * baseJumpEnergy * strMult) / totalPhysicsMass)
    local motorMassRatio = (effectiveNakedMass * math.sqrt(strMult)) / totalPhysicsMass

    -- 2. Vitals, Charge & Continuous ChargeRegen = maxEnergy * CHARGE_REGEN_RATIO_PER_SEC
    local maxHP = (self.baseHP + (profile.bonusHP or 0)) * vitMult
    local maxEnergy = (self.baseEnergy + (profile.bonusEnergy or 0)) * batMult
    local energyRegen = maxEnergy * Constants.CHARGE_REGEN_RATIO_PER_SEC
    local critRating = math.max(0, accMult - 1.0)
    local critChance = Creature.critChance(critRating)
    local critMult = Creature.critDamageMultiplier(critRating)

    -- 3. Exact Armor Rating, EHP & Normalized Power (uses nakedPlusArmorMass ONLY; NEVER non-armor gear or backpack)
    local refPen = math.pow(2, (self.level or 1) / 10) * Constants.PENETRATION_BASE
    local ar = Creature.armorRating(refPen, armorQuality, nakedPlusArmorMass)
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
    self.mass = totalPhysicsMass
    self.nakedPlusArmorMass = nakedPlusArmorMass
    self.armorMassForAR = nakedPlusArmorMass
    self.nonArmorEquipmentMass = nonArmorEquipmentMass
    self.backpackMass = carryBackpackMass
    self.massCushion = effectiveNakedMass / totalPhysicsMass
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

function Creature:hasComponent(name)
    return self.components ~= nil and self.components[name] ~= nil
end

function Creature:getComponent(name)
    return self.components and self.components[name] or nil
end

-- Unified per-frame timer tick shared by EVERY creature (Player, Enemies, Guards, Neural Lab fighters).
-- Keeps Charge regen, damage flash, hazard tick cooldown, recoil slide lock, slow timers, and attached components 100% symmetric.
function Creature:tickTimers(dt)
    self.hitFlash = math.max(0, (self.hitFlash or 0) - dt)
    self.attackCd = math.max(0, (self.attackCd or 0) - dt)
    self.hazardCooldown = math.max(0, (self.hazardCooldown or 0) - dt)
    self.recoilLockTimer = math.max(0, (self.recoilLockTimer or 0) - dt)
    self.slowTimer = math.max(0, (self.slowTimer or 0) - dt)
    self.shootAnimTimer = math.max(0, (self.shootAnimTimer or 0) - dt)
    self._sinceDamageTimer = (self._sinceDamageTimer or 999) + dt
    self:tickEnergy(dt)
    CreatureComponents.tick(self, dt)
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
-- Computes grounded horizontal leg-bracing impulse (mass * walkSpeed * crouch brace) for ANY creature.
function Creature:computeGroundBraceImpulse()
    if not self.onGround then return 0 end
    local totalMass = Physics.getMass(self)
    local walkSpeed = self.speed or Constants.WALK_SPEED_BASE
    local crouchMult = self.crouching and Constants.HUMANOID_CROUCH_BRACING_MULT or 1.0
    return totalMass * walkSpeed * Constants.GROUND_RECOIL_BRACE_MULT * math.sqrt(crouchMult)
end

-- Applies pre-solved 2D Newtonian weapon recoil impulse + grounded recoilLockTimer for ANY creature.
-- Returns deltaV (px/s) imparted to the creature.
function Creature:applyRecoilImpulse(recoilJx, recoilJy)
    local jx = recoilJx or 0
    local jy = recoilJy or 0
    local netMag = math.sqrt(jx * jx + jy * jy)
    if netMag > 0 then
        Physics.applyImpulse(self, jx, jy)
    end
    local strMult = self.strengthMult or 1.0
    local bracingMult = (self.onGround and self.crouching) and Constants.HUMANOID_CROUCH_BRACING_MULT or 1.0
    if self.onGround and math.abs(jx) > 0 then
        local lockDuration = Constants.CREATURE_RECOIL_GROUND_LOCK / (math.sqrt(strMult) * bracingMult)
        self.recoilLockTimer = math.max(self.recoilLockTimer or 0, lockDuration)
    end
    return netMag / Physics.getMass(self)
end

-- Applies direct hit damage + inelastic knockback. ZERO invulnerability frames for ANY creature.
function Creature:takeDamage(rawDamage, incomingPenetration, knockX, knockY, projMass, opts)
    opts = opts or {}
    if self.hp <= 0 then return 0, 0 end

    local totalPhysicsMass = Physics.getMass(self) -- full physical mass (naked + armor + non-armor gear + backpack)
    local nakedPlusArmorMass = self.nakedPlusArmorMass or self.armorMassForAR or totalPhysicsMass -- ONLY naked + equipped armor
    local impactMass = math.max(0, projMass or 0)
    local damageFraction = impactMass > 0 and (totalPhysicsMass / (impactMass + totalPhysicsMass)) or 1.0
    local knockbackFraction = 1.0 - damageFraction
    local knockbackEnergy = math.max(0, rawDamage or 0) * knockbackFraction

    local ar = Creature.armorRating(
        incomingPenetration or Constants.PENETRATION_BASE,
        self.armorQuality or Constants.ARMOR_QUALITY_BASE,
        nakedPlusArmorMass
    )
    local postArDamage = ((rawDamage or 0) * damageFraction) / math.max(1e-9, ar)
    local finalDamage = Creature.rollPostMitigation(postArDamage, opts.forcedRoll)
    self.hp = self.hp - finalDamage
    if finalDamage > 0 then
        self._sinceDamageTimer = 0
        self._isPostRegenerating = false
    end
    self.hitFlash = Constants.HIT_FLASH_DURATION

    local kbSpeed = 0
    if ((knockX and knockX ~= 0) or (knockY and knockY ~= 0)) and knockbackEnergy > 0 then
        local kx, ky = knockX or 0, knockY or 0
        local kLen = math.sqrt(kx * kx + ky * ky)
        if kLen > 0 then
            kbSpeed = Physics.knockbackSpeedFromEnergy(knockbackEnergy, totalPhysicsMass)
            Physics.applyImpulse(self, (kx / kLen) * kbSpeed * totalPhysicsMass, (ky / kLen) * kbSpeed * totalPhysicsMass)
            if (ky / kLen) < -0.1 then
                self.onGround = false
            end
        end
    end

    return finalDamage, kbSpeed
end

-- Non-overhead collision bracing cushion speed (px/s): legged creatures brace with legs/arms
-- against floors, walls, and side rams up to jumpVel * SAFE_LANDING_JUMP_MULT.
-- Flying/non-jumping creatures (e.g. Probes) have ZERO jump collision cushioning.
-- Overhead impacts (ceilings and being stomped on the head) pass safeSpeed = 0 (un-cushioned).
function Creature:getCollisionCushionSpeed()
    if self.flying or (self.tags and self.tags.canJump == false) then
        return 0
    end
    local jv = (self.jumpVel ~= nil) and self.jumpVel or Constants.JUMP_SPEED_BASE
    return math.max(0, jv) * Constants.SAFE_LANDING_JUMP_MULT
end

-- Unified kinetic collision damage mitigation using Damage(final) = Damage / AR.
-- Pure Newtonian physics: zero artificial collision cooldown — every real high-speed impact pays its KE.
function Creature:takeCollisionDamage(rawDamage, incomingPenetration)
    if self.hp <= 0 or (rawDamage or 0) <= 0 then
        return 0
    end
    local totalPhysicsMass = Physics.getMass(self) -- full physical mass for collision Pen
    local nakedPlusArmorMass = self.nakedPlusArmorMass or self.armorMassForAR or totalPhysicsMass -- ONLY naked + equipped armor
    local effectivePen = incomingPenetration or Physics.collisionPenetrationFromMass(totalPhysicsMass)
    local ar = Creature.armorRating(effectivePen, self.armorQuality or Constants.ARMOR_QUALITY_BASE, nakedPlusArmorMass)
    local mitigated = rawDamage / math.max(1e-9, ar)
    if not Physics.shouldApplyCollisionDamage(mitigated, self.maxHP) then
        return 0
    end
    self.hp = self.hp - mitigated
    self.hitFlash = Constants.HIT_FLASH_DURATION
    return mitigated
end

-- Universal hazard tile damage + repulsion for EVERY creature (Player, Enemies, Guards, NN Fighters).
-- Policy: Player is no different from any other creature in any regard except human piloting.
--   - Scales damage, penetration, and knock-up work exponentially by planet level (2^((L-1)/10)).
--   - Uses self.hazardCooldown (HAZARD_TICK_COOLDOWN) to throttle spike ticks ONLY (never blocks bullets!).
--   - Applies energy-conserving upward repulsion impulse (v = sqrt(2 * Work / totalPhysicsMass)).
function Creature:applyHazardContact(world, contact)
    if not contact or not contact.touchedHazard or (self.hp or 0) <= 0 then
        return 0
    end
    if (self.hazardCooldown or 0) > 0 then
        return 0
    end
    local worldScale = Physics.getWorldLevelScale(world)
    local hazardRawDamage = Constants.HAZARD_BASE_DAMAGE * worldScale
    local hazardPenetration = Constants.PENETRATION_BASE * worldScale
    local finalDamage = self:takeDamage(hazardRawDamage, hazardPenetration, 0, 0, 0)
    if finalDamage <= 0 then
        return 0
    end
    self.hazardCooldown = Constants.HAZARD_TICK_COOLDOWN

    local totalPhysicsMass = Physics.getMass(self)
    local repulseSpeed = Physics.knockbackSpeedFromEnergy(Constants.HAZARD_REPULSION_WORK * worldScale, totalPhysicsMass)
    local facingDir = self.facing or 1
    Physics.applyImpulse(self, -facingDir * repulseSpeed * Constants.HAZARD_REPULSION_X_RATIO * totalPhysicsMass, -repulseSpeed * totalPhysicsMass)
    self.onGround = false
    return finalDamage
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
    self.grapple = spec.grapple
    self.pack = spec.pack
    return self
end

function GearedCreature:computeGearOrInnateStats(weapon, armor, _batMult)
    local activeWpn = weapon ~= nil and weapon or self.weapon
    local activeArm = armor ~= nil and armor or self.armor
    local activePack = self.pack
    local activeGrapple = self.grapple

    local equippedArmorMass = activeArm and (activeArm.mass or 0) or 0
    local equippedWeaponMass = activeWpn and (activeWpn.mass or 0) or 0
    local equippedPackMass = (type(activePack) == "table" and activePack.mass) or 0
    -- For NPCs, self.grapple is the grapple item (with .mass); for Player, player.grapple is rope runtime state (no .mass).
    local equippedGrappleMass = (type(activeGrapple) == "table" and activeGrapple.mass) or 0
    local nonArmorEquipmentMass = equippedWeaponMass + equippedPackMass + equippedGrappleMass

    local armorQualityBonus = activeArm and (activeArm.armorQuality or 0) or 0
    local weaponPenBonus = activeWpn and (activeWpn.penetration or 0) or 0
    local attackInterval = activeWpn and (activeWpn.rate or Constants.TARGET_HIT_INTERVAL) or Constants.TARGET_HIT_INTERVAL
    local attackEnergy = activeWpn and (activeWpn.energy or self.baseAttackEnergy) or self.baseAttackEnergy
    local shotEnergy = attackEnergy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)

    local innateScale = ((self.level or 1) < 0) and math.pow(2, self.level / 10) or 1.0
    local nakedPlusArmorMass = activeArm and (self.baseMass + equippedArmorMass) or (self.baseMass * innateScale)
    local armorQuality = activeArm and math.max(1e-6, Constants.ARMOR_QUALITY_BASE + armorQualityBonus) or (Constants.ARMOR_QUALITY_BASE * innateScale)
    local penetration = activeWpn and math.max(1e-6, Constants.PENETRATION_BASE + weaponPenBonus) or (Constants.PENETRATION_BASE * innateScale)

    return {
        nakedPlusArmorMass = nakedPlusArmorMass,
        nonArmorEquipmentMass = nonArmorEquipmentMass,
        armorQuality = armorQuality,
        penetration = penetration,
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
        nakedPlusArmorMass = nakedMass,
        nonArmorEquipmentMass = 0,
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
