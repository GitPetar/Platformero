-- =============================================================================
-- ITEM FACTORY (2^(1/10) GEAR LEVELS, EVERY ITEM HAS PHYSICAL MASS)
-- Every item carries an explicit integer `level` obeying:
--   P_item(L) = 2^((L - 1) / 10)
--   StickerValue(L) = BaseSticker * P_item(L)^2 = BaseSticker * 2^((L - 1) / 5)
-- Every item carries physical `.mass` (kg):
--   Armor:   (2^(L/10) - 1) * MASS_BASE
--   Weapon:  template.bulk * ITEM_MASS_PER_BULK
--   Grapple: template.bulk * ITEM_MASS_PER_BULK
-- =============================================================================

local Constants = require("src.config.constants")
local Formulas = require("src.config.formulas")
local Random = require("src.core.random")
local ItemsData = require("src.config.items_data")
local WeaponComponents = require("src.config.weapon_components")
local ItemIds = require("src.items.item_ids")

local ItemFactory = {}

local LOG2 = math.log(2)

local SLOT_BASE_STICKER = {
    weapon  = Constants.GEAR_BASE_VALUE,
    armor   = Constants.GEAR_BASE_VALUE,
    grapple = 70,
    pack    = 70,
}

function ItemFactory.baseStickerForSlot(slotType)
    return SLOT_BASE_STICKER[slotType or "weapon"] or Constants.GEAR_BASE_VALUE
end

-- Exact 2^(1/10) Gear Level -> Item Power conversion: P_item(L) = 2^((L - 1) / 10) (supports negative levels).
function ItemFactory.powerFromLevel(level)
    return math.pow(Constants.ATTRIBUTE_STEP, (level or 1) - 1)
end

-- Inverse Power -> Gear Level (floored so budget-capped drops never overshoot).
function ItemFactory.levelFromPower(itemPower)
    local p = math.max(1.0, itemPower or 1.0)
    return math.max(1, math.floor(1 + 10 * (math.log(p) / LOG2) + 1e-9))
end

-- Returns P_item^0.25 used by Grapple PullForce.
function ItemFactory.statScaleFromPower(itemPower)
    return math.pow(math.max(0.1, itemPower or 1.0), Constants.GEAR_STAT_EXPONENT)
end

-- Returns Power^0.5 (compatibility alias & continuous color indicator helper).
function ItemFactory.powerScaleFromPower(power)
    return math.pow(math.max(0.1, power or 1.0), Constants.PROGRESSION_EXPONENT)
end

-- Exact sticker value for a given item level & slot base sticker.
function ItemFactory.stickerValueForLevel(level, baseSticker)
    local p = ItemFactory.powerFromLevel(level)
    local base = baseSticker or Constants.GEAR_BASE_VALUE
    return math.floor(base * (p * p) + 0.5)
end

-- Closed-form highest Gear Level affordable for a given max sticker value (nil if < Lv.1).
function ItemFactory.highestLevelForBudget(maxStickerValue, baseSticker)
    local base = baseSticker or Constants.GEAR_BASE_VALUE
    local budget = maxStickerValue or 0
    if budget < base then
        return nil
    end
    local pMax = math.sqrt(budget / base)
    local level = ItemFactory.levelFromPower(pMax)
    while level > 1 and ItemFactory.stickerValueForLevel(level, base) > budget do
        level = level - 1
    end
    while ItemFactory.stickerValueForLevel(level + 1, base) <= budget do
        level = level + 1
    end
    return level
end

-- Continuous unbounded Pareto heavy-tail power bonus roll:
--   u ~ (0, 1] -> bonus = max(minBonus, u^(-1 / alpha))
function ItemFactory.rollPowerBonus(rng, minBonus)
    local floorBonus = math.max(0.1, minBonus or 1.0)
    local u = math.max(1e-6, rng:next())
    local tailBonus = math.pow(u, -1.0 / Constants.GEAR_DROP_TAIL_EXPONENT)
    return math.max(floorBonus, tailBonus)
end

-- Armor Quality from market sticker value.
function ItemFactory.armorQualityFromValue(value)
    local val = math.max(0, value or 0)
    if val <= 0 then
        return 0
    end
    return Formulas.armorQuality(ItemFactory.highestLevelForBudget(val, Constants.GEAR_BASE_VALUE) or 1)
end

local function findTemplateByField(list, fieldName, wantedValue)
    if not wantedValue then
        return nil
    end
    for _, entry in ipairs(list) do
        if entry[fieldName] == wantedValue then
            return entry
        end
    end
    return nil
end

local function resolveLevelAndPower(rng, basePower, minPowerBonus, isLoaner, forcedLevel)
    if isLoaner then
        return 1, 0.7225
    end
    if forcedLevel ~= nil then
        local lvl = math.floor(forcedLevel)
        return lvl, ItemFactory.powerFromLevel(lvl)
    end
    local bp = math.max(1.0, basePower or 1.0)
    local bonus = ItemFactory.rollPowerBonus(rng, minPowerBonus or 1.0)
    local lvl = ItemFactory.levelFromPower(bp * bonus)
    return lvl, ItemFactory.powerFromLevel(lvl)
end

local function rollUniform1To5(rng)
    return Constants.GEAR_RANDOM_ROLL_MIN + rng:next() * (Constants.GEAR_RANDOM_ROLL_MAX - Constants.GEAR_RANDOM_ROLL_MIN)
end

-- Generates a ranged weapon across all 8 physics-native archetypes with tradeoff randomization.
-- Legacy forcedSub == "laser" maps cleanly to "plasma" (Plasma Blaster).
function ItemFactory.makeWeapon(seed, basePower, minPowerBonus, isLoaner, forcedKind, forcedSub, forcedLevel, forcedDrawRoll)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, isLoaner, forcedLevel)
    local meanRoll = Constants.GEAR_RANDOM_ROLL_MEAN
    local deterministic = isLoaner or (forcedDrawRoll ~= nil)
    local drawRoll = forcedDrawRoll or (isLoaner and meanRoll or rollUniform1To5(rng))
    local rateRoll = deterministic and meanRoll or rollUniform1To5(rng)
    local projMassRoll = deterministic and meanRoll or rollUniform1To5(rng)
    local massRoll = deterministic and meanRoll or rollUniform1To5(rng)

    local mappedSub = (type(forcedSub) == "string" and forcedSub == "laser") and "plasma" or forcedSub
    local element = rng:pick(ItemsData.ELEMENTS)
    local prefix = isLoaner and "Loaner" or rng:pick(ItemsData.PREFIXES)
    local template = (type(forcedSub) == "table" and forcedSub.components) and forcedSub
        or (mappedSub and ItemsData.RANGED_BY_SUB and ItemsData.RANGED_BY_SUB[mappedSub])
        or findTemplateByField(ItemsData.RANGED_TYPES, "sub", mappedSub)
        or rng:pick(ItemsData.RANGED_TYPES)
    local sub = template.sub
    local comps = template.components or {}

    local pellets = math.max(1, template.pellets or 1)
    local rateMult = rateRoll / meanRoll
    local isContinuous = (template.continuous == true)
    local shotRate = isContinuous and 0 or (template.rate * rateMult)
    local firingRate = isContinuous and 0 or (1.0 / math.max(0.05, shotRate))

    local levelScale = math.pow(2, level / 10)
    local weaponPen = levelScale * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE
    local baseMassKg = (template.bulk or 2) * Constants.ITEM_MASS_PER_BULK * levelScale * (massRoll / meanRoll) * (template.tradeoffMassMult or 1.0)
    local energyCost, energyPerShot, energyPerProj, scaledProjMass, itemMass
    local chargePerSec, beamAtten, focusRoll
    local bounceRoll, maxBounces, restitution
    local fuseRoll, fuseTime, blastRadiusRoll, blastRadiusScale, blastRadius
    local propellantRoll, propellantShare, warheadShare, rocketAccel, rocketFuel, turnAccel, homingArmDelay
    local triggerRoll, triggerRadius, armDelay
    local launchEnergyShare, gyroLiftRatio, accelRocket

    if isContinuous then
        focusRoll = deterministic and meanRoll or rollUniform1To5(rng)
        local focusMult = focusRoll / meanRoll
        beamAtten = (template.beamAttenBase or Constants.LASER_BEAM_ATTENUATION) / focusMult
        itemMass = baseMassKg * focusMult -- Heavy precision optics = longer reach!
        chargePerSec = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * (template.beamChargeMult or Constants.LASER_BEAM_CHARGE_MULT) * levelScale * (drawRoll / meanRoll)
        energyCost = chargePerSec
        energyPerShot = chargePerSec * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE) * (template.beamEfficiency or Constants.LASER_BEAM_EFFICIENCY)
        energyPerProj = energyPerShot
        scaledProjMass = 0
    else
        energyCost = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * shotRate * levelScale * (drawRoll / meanRoll)
        energyPerShot = energyCost * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
        energyPerProj = energyPerShot / pellets
        scaledProjMass = (template.projMass or Constants.BALLISTIC_MASS) * levelScale * (projMassRoll / meanRoll)
        itemMass = baseMassKg
    end

    if comps.bounce then
        local bn = comps.bounce
        bounceRoll = deterministic and meanRoll or rollUniform1To5(rng)
        maxBounces = math.max(2, math.min(6, math.floor((bounceRoll + 1.5) * (bn.bouncesMult or 1.0))))
        restitution = (bn.restitutionBase or 0.70) + (bounceRoll - (bn.rollMassScale and 0 or 1)) * (bn.restitutionStep or 0.03)
        if bn.rollMassScale then
            itemMass = itemMass * (0.75 + 0.25 * (bounceRoll / meanRoll))
        end
    end
    if comps.fuse then
        fuseRoll = deterministic and meanRoll or rollUniform1To5(rng)
        fuseTime = Constants.GRENADE_BASE_FUSE * (fuseRoll / meanRoll) * (comps.fuse.fuseMult or 1.0)
    end
    if comps.explosive then
        blastRadiusRoll = deterministic and meanRoll or rollUniform1To5(rng)
        blastRadiusScale = blastRadiusRoll / meanRoll
        blastRadius = (template.blast or Constants.BLAST_BASE_RADIUS) * blastRadiusScale
    end
    if comps.thruster then
        local th = comps.thruster
        propellantRoll = deterministic and meanRoll or rollUniform1To5(rng)
        local hm = comps.homing
        local rollStep = (hm and hm.propellantRollStep) or th.propellantRollStep or 0.02
        local baseTax = (th.propellantTax or Constants.ROCKET_BASE_PROPELLANT_SHARE) + (hm and (hm.guidanceTax or 0) or 0)
        propellantShare = math.max(0.04, math.min(0.60, baseTax + (propellantRoll - 3) * rollStep))
        warheadShare = 1.0 - propellantShare
        local baseAccel = (hm and Constants.HOMING_BASE_THRUST_ACCEL or Constants.ROCKET_BASE_THRUST_ACCEL)
        local baseFuel = (hm and Constants.HOMING_BASE_FUEL_SEC or Constants.ROCKET_BASE_FUEL_SEC)
        if hm then
            rocketAccel = baseAccel * (0.75 + 0.25 * (propellantRoll / meanRoll))
        else
            rocketAccel = Constants.ROCKET_BASE_THRUST_ACCEL * (th.accelMult or 1.0) * (propellantRoll / meanRoll)
        end
        rocketFuel = (hm and baseFuel or (Constants.ROCKET_BASE_FUEL_SEC * (th.fuelMult or 1.0))) * (propellantRoll / meanRoll)
        launchEnergyShare = th.launchShare or Constants.ROCKET_LAUNCH_ENERGY_SHARE
        gyroLiftRatio = th.gyroLiftRatio or Constants.ROCKET_GYRO_LIFT_RATIO
        accelRocket = (th.accelSpeedScaling == true)
    end
    if comps.homing then
        local hm = comps.homing
        turnAccel = Constants.HOMING_BASE_TURN_ACCEL * (hm.turnAccelMult or 1.0) * ((propellantRoll or meanRoll) / meanRoll)
        homingArmDelay = Constants.HOMING_ARM_DELAY * (hm.armDelayMult or 1.0)
    end
    if comps.sticky then
        local st = comps.sticky
        triggerRoll = deterministic and meanRoll or rollUniform1To5(rng)
        triggerRadius = Constants.MINE_BASE_TRIGGER_RADIUS * (st.triggerRadiusMult or 1.0) * (triggerRoll / meanRoll)
        armDelay = Constants.MINE_BASE_ARM_DELAY * (st.armDelayMult or 1.0) * (0.60 + 0.40 * (triggerRoll / meanRoll))
    end

    return {
        id = ItemIds.next(),
        slotType = "weapon",
        kind = "ranged",
        sub = sub,
        projectileType = template.projectileType,
        components = WeaponComponents.cloneComponents(comps),
        weaponTags = WeaponComponents.cloneTags(template.weaponTags),
        tradeoffMassMult = template.tradeoffMassMult or 1.0,
        continuous = isContinuous or nil,
        explosive = template.explosive or nil,
        bouncesAllSolids = template.bouncesAllSolids or nil,
        detonateOnSolid = template.detonateOnSolid,
        detonateOnCreature = template.detonateOnCreature,
        shootable = template.shootable,
        accelRocket = accelRocket or nil,
        launchEnergyShare = launchEnergyShare,
        gyroLiftRatio = gyroLiftRatio,
        homingArmDelay = homingArmDelay,
        payloadShare = warheadShare or 1.0,
        name = prefix .. " " .. element.name .. " " .. template.name,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        drawRoll = drawRoll,
        projMassRoll = projMassRoll,
        threat = math.max(1, math.floor(basePower or 1)),
        element = element.id,
        elemName = element.name,
        elemColor = element.color,
        bulk = template.bulk,
        mass = itemMass,
        firingRate = firingRate,
        shotsPerSec = firingRate,
        rate = shotRate,
        shotCooldownSec = shotRate,
        beamWindup = isContinuous and (template.beamWindup or Constants.LASER_BEAM_WINDUP) or nil,
        windupFraction = template.windupFraction or Constants.WEAPON_WINDUP_FRACTION,
        recoveryFraction = template.recoveryFraction or Constants.WEAPON_RECOVERY_FRACTION,
        energy = energyCost,
        chargeCost = energyCost,
        chargePerSec = chargePerSec,
        energyPerShot = energyPerShot,
        muzzleDamage = energyPerShot,
        energyPerProj = energyPerProj,
        damage = energyPerProj,
        penetration = weaponPen,
        bonusPenetration = weaponPen,
        projMass = scaledProjMass,
        gravityScale = template.gravityScale,
        drag = template.drag,
        linearDrag = template.linearDrag or 0,
        pellets = pellets,
        spread = template.spread,
        pierce = template.pierce,
        blast = blastRadius or template.blast or 0,
        blastRadius = blastRadius,
        blastRadiusScale = blastRadiusScale,
        blastRadiusRoll = blastRadiusRoll,
        focusRoll = focusRoll,
        beamAtten = beamAtten,
        bounceRoll = bounceRoll,
        maxBounces = maxBounces,
        restitution = restitution,
        fuseRoll = fuseRoll,
        fuseTime = fuseTime,
        propellantRoll = propellantRoll,
        propellantShare = propellantShare,
        warheadShare = warheadShare,
        rocketAccel = rocketAccel,
        rocketFuel = rocketFuel,
        turnAccel = turnAccel,
        triggerRoll = triggerRoll,
        triggerRadius = triggerRadius,
        armDelay = armDelay,
        isLoaner = isLoaner and true or false,
        value = isLoaner and 0 or ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("weapon")),
    }
end

function ItemFactory.makeArmor(seed, basePower, minPowerBonus, forcedWeightId, forcedLevel, forcedWeightRoll)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, false, forcedLevel)

    local weightRoll
    if forcedWeightRoll then
        weightRoll = forcedWeightRoll
    elseif forcedWeightId == "light" then
        weightRoll = 1.4
    elseif forcedWeightId == "medium" then
        weightRoll = 3.0
    elseif forcedWeightId == "heavy" then
        weightRoll = 4.6
    else
        weightRoll = rollUniform1To5(rng)
    end

    local weightId = weightRoll < 2.33 and "light" or (weightRoll < 3.67 and "medium" or "heavy")
    local profile = findTemplateByField(ItemsData.ARMOR_PROFILES, "id", weightId) or ItemsData.ARMOR_PROFILES[1]
    local armorName = rng:pick(profile.names)

    -- Exact user formulas:
    --   Armor_Quality = 2^(level/10) * ARMOR_QUALITY_BASE - ARMOR_QUALITY_BASE
    --   Armor_Mass    = 2^(level/10) * MASS_BASE - MASS_BASE
    -- Fixed with level: Armor Quality
    -- Grows with level AND randomized: Armor Mass (weightRoll / GEAR_RANDOM_ROLL_MEAN)
    local levelScale = math.pow(2, level / 10)
    local armorMass = math.max(0, (levelScale * Constants.MASS_BASE - Constants.MASS_BASE) * (weightRoll / Constants.GEAR_RANDOM_ROLL_MEAN))
    local armorQuality = levelScale * Constants.ARMOR_QUALITY_BASE - Constants.ARMOR_QUALITY_BASE
    local value = ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("armor"))

    return {
        id = ItemIds.next(),
        slotType = "armor",
        weightId = profile.id,
        weightClass = profile.weightClass,
        weightRoll = weightRoll,
        name = profile.weightClass .. " " .. armorName,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        threat = math.max(1, math.floor(basePower or 1)),
        bulk = profile.bulk,
        mass = armorMass,
        armorQuality = armorQuality,
        bonusArmorQuality = armorQuality,  -- clear alias: BONUS quality added to ARMOR_QUALITY_BASE
        maxHP = 0,
        maxEnergy = 0,
        value = value,
    }
end

function ItemFactory.makeGrappleHook(seed, basePower, minPowerBonus, isLoaner, forcedId, forcedLevel, forcedLengthRoll)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, isLoaner, forcedLevel)
    local template = findTemplateByField(ItemsData.GRAPPLE_TYPES, "id", forcedId) or rng:pick(ItemsData.GRAPPLE_TYPES)
    local prefix = isLoaner and "Loaner " or ""

    -- Length does NOT scale with level; strictly randomized around template.range.
    -- Pull scales with level AND is inversely proportional to length (short = explosive pull, long = reach).
    -- Swing force scales with level (2^(level/10)) so heavy high-level armor still swings crisply.
    local meanRoll = Constants.GEAR_RANDOM_ROLL_MEAN
    local lengthRoll = forcedLengthRoll or (isLoaner and meanRoll or rollUniform1To5(rng))
    local lengthMult = lengthRoll / meanRoll
    local range = math.max(Constants.GRAPPLE_MIN_RANGE, math.floor(template.range * lengthMult + 0.5))
    local effectiveLenRatio = range / math.max(1, template.range)

    local levelScale = math.pow(2, level / 10)
    local pullForce = math.floor(((template.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE) * levelScale / effectiveLenRatio) + 0.5)
    local pullSpeed = math.floor((template.pullSpeed * math.sqrt(levelScale) / math.sqrt(effectiveLenRatio)) + 0.5)
    local swingForce = math.floor((Constants.GRAPPLE_SWING_FORCE * levelScale) + 0.5)
    local launchSpeed = math.floor(template.launchSpeed * math.pow(itemPower, 0.20) + 0.5)
    local cooldown = math.floor((template.cooldown / math.sqrt(itemPower)) * 100 + 0.5) / 100
    local massMult = isLoaner and 1.0 or (rollUniform1To5(rng) / meanRoll)
    local itemMass = (template.bulk or 2) * Constants.ITEM_MASS_PER_BULK * levelScale * massMult
    local hookMass = math.max(Constants.GRAPPLE_HOOK_MIN_MASS, itemMass * Constants.GRAPPLE_HOOK_MASS_RATIO)

    return {
        id = ItemIds.next(),
        slotType = "grapple",
        grappleId = template.id,
        name = prefix .. template.name,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        lengthRoll = lengthRoll,
        threat = math.max(1, math.floor(basePower or 1)),
        bulk = template.bulk,
        mass = itemMass,
        hookMass = hookMass,
        range = range,
        pullSpeed = pullSpeed,
        pullForce = pullForce,
        swingForce = swingForce,
        launchSpeed = launchSpeed,
        cooldown = cooldown,
        color = template.color,
        isLoaner = isLoaner and true or false,
        value = isLoaner and 0 or ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("grapple")),
    }
end


function ItemFactory.makePack(seed, basePower, minPowerBonus, isLoaner, forcedId, forcedLevel)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, isLoaner, forcedLevel)
    local template = findTemplateByField(ItemsData.PACK_TYPES, "id", forcedId) or rng:pick(ItemsData.PACK_TYPES)
    local prefix = isLoaner and "Loaner " or ""
    -- Pack thrust, wing lift/drag, and physical mass all scale with 2^(level/10)
    -- so a level-matched Jetpack or Glider can always lift level-matched armor!
    local levelScale = math.pow(2, level / 10)
    local massMult = isLoaner and 1.0 or (rollUniform1To5(rng) / Constants.GEAR_RANDOM_ROLL_MEAN)
    local itemMass = (template.mass or ((template.bulk or 3) * Constants.ITEM_MASS_PER_BULK)) * levelScale * massMult

    return {
        id = ItemIds.next(),
        slotType = "pack",
        packId = template.id,
        sub = template.sub,
        name = prefix .. template.name,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        threat = math.max(1, math.floor(basePower or 1)),
        bulk = template.bulk,
        mass = itemMass,
        thrustForce = template.thrustForce and math.floor(template.thrustForce * levelScale + 0.5) or nil,
        fuelPerSec = template.fuelPerSec,
        liftCoeff = template.liftCoeff and (template.liftCoeff * levelScale) or nil,
        dragCoeff = template.dragCoeff and (template.dragCoeff * levelScale) or nil,
        color = template.color,
        isLoaner = isLoaner and true or false,
        value = isLoaner and 0 or ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("pack")),
    }
end

function ItemFactory.makeGearAtMaxBudget(seed, category, maxStickerValue)
    local slot = category or "weapon"
    local baseSticker = ItemFactory.baseStickerForSlot(slot)
    local level = ItemFactory.highestLevelForBudget(maxStickerValue, baseSticker)
    if not level then
        return nil
    end
    if slot == "weapon" then
        return ItemFactory.makeWeapon(seed, 1, 1.0, false, "ranged", nil, level)
    elseif slot == "armor" then
        return ItemFactory.makeArmor(seed, 1, 1.0, nil, level)
    elseif slot == "pack" then
        return ItemFactory.makePack(seed, 1, 1.0, false, nil, level)
    else
        return ItemFactory.makeGrappleHook(seed, 1, 1.0, false, nil, level)
    end
end

function ItemFactory.rollRandomGear(seed, basePower, minPowerBonus)
    local roll = math.random()
    if roll < 0.50 then
        return ItemFactory.makeWeapon(seed, basePower, minPowerBonus)
    elseif roll < 0.76 then
        return ItemFactory.makeArmor(seed, basePower, minPowerBonus)
    elseif roll < 0.90 then
        return ItemFactory.makeGrappleHook(seed, basePower, minPowerBonus)
    else
        return ItemFactory.makePack(seed, basePower, minPowerBonus)
    end
end

function ItemFactory.formatName(item)
    if not item then return "NONE" end
    local level = math.max(0, math.floor(item.level or ItemFactory.levelFromPower(item.power or 1.0)))
    return string.format("[Lv.%d] %s", level, item.name or "Unknown")
end

function ItemFactory.describeItem(item)
    if not item then
        return ""
    end
    local level = math.max(0, math.floor(item.level or ItemFactory.levelFromPower(item.power or 1.0)))
    local lvlLabel = "LV " .. level
    local massKg = item.mass or ((item.bulk or 2) * Constants.ITEM_MASS_PER_BULK)
    if item.slotType == "weapon" then
        local totalPen = Constants.PENETRATION_BASE + (item.penetration or 0)
        local modeTag = "BALLISTIC"
        if item.sub == "laser_beam" or item.continuous then
            return string.format("%s | BEAM | WU %.1fs | DPS %.0f | CHG %.0f/s | PEN %.1f | %.1fkg", lvlLabel, item.beamWindup or Constants.LASER_BEAM_WINDUP, item.damage or 0, item.chargePerSec or item.energy or 0, totalPen, massKg)
        elseif item.sub == "plasma" or item.sub == "laser" or item.projectileType == "energy" then
            modeTag = "PLASMA (0G)"
        elseif item.sub == "ricochet" then
            return string.format("%s | RICOCHET (%db) | DMG %.0f | %.1f/s | PEN %.1f | %.1fkg", lvlLabel, item.maxBounces or 4, item.damage or 0, item.firingRate or 1, totalPen, massKg)
        elseif item.sub == "grenade" then
            return string.format("%s | GRENADE %.1fs | R%.0f | DMG %.0f | %.1f/s | %.1fkg", lvlLabel, item.fuseTime or 2.2, item.blastRadius or 112, item.damage or 0, item.firingRate or 1, massKg)
        elseif item.sub == "rocket" then
            return string.format("%s | ROCKET (ACCEL %.0f) | R%.0f | DMG %.0f | %.1f/s | %.1fkg", lvlLabel, item.rocketAccel or Constants.ROCKET_BASE_THRUST_ACCEL, item.blastRadius or Constants.ROCKET_BASE_RADIUS, item.damage or 0, item.firingRate or 1, massKg)
        elseif item.sub == "homing" then
            return string.format("%s | HOMING %.0f%% WH | R%.0f | DMG %.0f | %.1f/s | %.1fkg", lvlLabel, (item.warheadShare or 0.70) * 100, item.blastRadius or 96, item.damage or 0, item.firingRate or 1, massKg)
        elseif item.sub == "mine" then
            return string.format("%s | MINE R%.0f | TRG %.0f | DMG %.0f | %.1f/s | %.1fkg", lvlLabel, item.blastRadius or 116, item.triggerRadius or 48, item.damage or 0, item.firingRate or 1, massKg)
        elseif item.sub ~= "gun" and item.sub ~= "plasma" and item.sub ~= "laser" and item.components then
            local parts = {}
            if item.components.zero_g then parts[#parts + 1] = "0G" end
            if item.components.bounce then parts[#parts + 1] = "BOUNCE" end
            if item.components.thruster then parts[#parts + 1] = item.accelRocket and "ACCEL" or "THRUST" end
            if item.components.homing then parts[#parts + 1] = "HOMING" end
            if item.components.fuse then parts[#parts + 1] = "FUSE" end
            if item.components.sticky then parts[#parts + 1] = "STICKY" end
            if item.components.explosive then parts[#parts + 1] = "BLAST" end
            if #parts > 0 then
                modeTag = table.concat(parts, "+")
            end
        end
        return string.format("%s | %s | DMG %.0f | %.1f/s | CHG %.0f | PEN %.1f | %.1fkg", lvlLabel, modeTag, item.damage or 0, item.firingRate or 1, item.energy or 0, totalPen, massKg)
    elseif item.slotType == "armor" then
        local pieceQuality = item.armorQuality or ItemFactory.armorQualityFromValue(item.value or Constants.GEAR_BASE_VALUE)
        local nakedPlusArmorMass = Constants.MASS_BASE + massKg
        local totalQuality = Constants.ARMOR_QUALITY_BASE + pieceQuality
        local ar = Constants.AR_BASE * (totalQuality / (Constants.PENETRATION_BASE + totalQuality)) * (nakedPlusArmorMass / Constants.MASS_BASE)
        local mitPct = math.floor((1.0 - (1.0 / math.max(1e-9, ar))) * 100 + 0.5)
        local spdPct = math.floor(math.sqrt(Constants.MASS_BASE / nakedPlusArmorMass) * 100 + 0.5)
        local classLabel = item.weightClass or "Standard"
        return string.format("%s | %s +%.1fkg | +Q %.2f | MIT %d%% | %d%% SPD", lvlLabel, classLabel, massKg, pieceQuality, mitPct, spdPct)
    elseif item.slotType == "grapple" then
        local forceKN = math.floor(((item.pullForce or Constants.GRAPPLE_BASE_PULL_FORCE) / 1000) + 0.5)
        local swingKN = math.floor(((item.swingForce or Constants.GRAPPLE_SWING_FORCE) / 1000) + 0.5)
        return string.format("%s | Len %dpx | Pull %dkN | Swing %dkN | %.1fkg", lvlLabel, item.range, forceKN, swingKN, massKg)
    elseif item.slotType == "pack" then
        if item.sub == "jetpack" then
            local kN = math.floor(((item.thrustForce or Constants.JETPACK_THRUST_FORCE) / 1000) + 0.5)
            return string.format("%s | Thrust %dkN | %.1f LY/s | %.0fkg", lvlLabel, kN, item.fuelPerSec or Constants.JETPACK_FUEL_LY_PER_SEC, massKg)
        else
            return string.format("%s | Aero Lift %.4f | Zero Fuel | %.0fkg", lvlLabel, item.liftCoeff or Constants.GLIDER_LIFT_COEFF, massKg)
        end
    end
    return ""
end

return ItemFactory
