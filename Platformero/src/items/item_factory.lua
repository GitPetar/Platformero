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

-- Exact 2^(1/10) Gear Level -> Item Power conversion: P_item(L) = 2^((L - 1) / 10).
function ItemFactory.powerFromLevel(level)
    return math.pow(Constants.ATTRIBUTE_STEP, math.max(0, (level or 1) - 1))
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
    if forcedLevel then
        local lvl = math.max(1, math.floor(forcedLevel))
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

-- Generates a ranged weapon (Gun or Laser Gun). No melee weapons or alt attacks.
function ItemFactory.makeWeapon(seed, basePower, minPowerBonus, isLoaner, forcedKind, forcedSub, forcedLevel, forcedDrawRoll)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, isLoaner, forcedLevel)
    local meanRoll = Constants.GEAR_RANDOM_ROLL_MEAN
    local deterministic = isLoaner or (forcedDrawRoll ~= nil)
    local drawRoll = forcedDrawRoll or (isLoaner and meanRoll or rollUniform1To5(rng))
    local rateRoll = deterministic and meanRoll or rollUniform1To5(rng)
    local projMassRoll = deterministic and meanRoll or rollUniform1To5(rng)
    local massRoll = deterministic and meanRoll or rollUniform1To5(rng)

    local element = rng:pick(ItemsData.ELEMENTS)
    local prefix = isLoaner and "Loaner" or rng:pick(ItemsData.PREFIXES)
    local template = findTemplateByField(ItemsData.RANGED_TYPES, "sub", forcedSub) or rng:pick(ItemsData.RANGED_TYPES)

    local pellets = math.max(1, template.pellets or 1)
    local rateMult = rateRoll / meanRoll
    local shotRate = template.rate * rateMult
    local firingRate = 1.0 / shotRate

    -- Fixed with level: Weapon Penetration = 2^(level/10) * PENETRATION_BASE - PENETRATION_BASE
    -- Grows with level AND randomized: Charge Cost, Projectile Mass, Weapon Mass
    -- Randomized (independent of level): Firing Rate
    local levelScale = math.pow(2, level / 10)
    local energyCost = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * shotRate * levelScale * (drawRoll / meanRoll)
    local energyPerShot = energyCost * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
    local energyPerProj = energyPerShot / pellets
    local weaponPen = levelScale * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE
    local scaledProjMass = template.projMass * levelScale * (projMassRoll / meanRoll)
    local itemMass = (template.bulk or 2) * Constants.ITEM_MASS_PER_BULK * levelScale * (massRoll / meanRoll)

    return {
        id = ItemIds.next(),
        slotType = "weapon",
        kind = "ranged",
        sub = template.sub,
        projectileType = template.projectileType,
        name = prefix .. " " .. element.name .. " " .. template.name,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        drawRoll = drawRoll,
        threat = math.max(1, math.floor(basePower or 1)),
        element = element.id,
        elemName = element.name,
        elemColor = element.color,
        bulk = template.bulk,
        mass = itemMass,
        firingRate = firingRate,
        shotsPerSec = firingRate,          -- clear alias: shots per second
        rate = shotRate,
        shotCooldownSec = shotRate,        -- clear alias: seconds between shots (1 / shotsPerSec)
        energy = energyCost,
        chargeCost = energyCost,           -- clear alias: suit Charge spent per shot
        energyPerShot = energyPerShot,
        muzzleDamage = energyPerShot,      -- clear alias: total raw damage at muzzle
        energyPerProj = energyPerProj,
        damage = energyPerProj,
        penetration = weaponPen,
        bonusPenetration = weaponPen,      -- clear alias: BONUS pen added to PENETRATION_BASE
        projMass = scaledProjMass,
        gravityScale = template.gravityScale,
        drag = template.drag,
        linearDrag = template.linearDrag or 0,
        pellets = pellets,
        spread = template.spread,
        pierce = template.pierce,
        blast = template.blast or 0,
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
    local armorMass = (levelScale * Constants.MASS_BASE - Constants.MASS_BASE) * (weightRoll / Constants.GEAR_RANDOM_ROLL_MEAN)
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
    local level = item.level or ItemFactory.levelFromPower(item.power or 1.0)
    return string.format("[Lv.%d] %s", level, item.name or "Unknown")
end

function ItemFactory.describeItem(item)
    if not item then
        return ""
    end
    local level = item.level or ItemFactory.levelFromPower(item.power or 1.0)
    local lvlLabel = "LV " .. level
    local massKg = item.mass or ((item.bulk or 2) * Constants.ITEM_MASS_PER_BULK)
    if item.slotType == "weapon" then
        local totalPen = Constants.PENETRATION_BASE + (item.penetration or 0)
        local modeTag = (item.projectileType == "energy" or item.sub == "laser") and "LASER (0G)" or "BALLISTIC"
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
