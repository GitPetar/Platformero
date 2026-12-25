-- =============================================================================
-- ITEM FACTORY (2^(1/10) GEAR LEVELS, Random(1,5) MASS & ENERGY COST)
-- Every item carries an explicit integer `level` obeying:
--   P_item(L) = 2^((L - 1) / 10)
--   StickerValue(L) = BaseSticker * P_item(L)^2 = BaseSticker * 2^((L - 1) / 5)
-- Single-axis stat formulas:
--   ArmorMass = ARMOR_SLOT_MASS * Random(1, 5) * P_item^0.25
--   EnergyCostPerShot = WEAPON_BASE_ENERGY_DRAW * P_item^0.25 * Random(1, 5) / FiringRate
--   ShotEnergy = EnergyCostPerShot * DAMAGE_PER_ENERGY
--   ArmorQuality = ARMOR_BASE_QUALITY_BONUS * (StickerValue / GEAR_BASE_VALUE)^0.5
--   WeaponPenetration = template.pen * P_item
-- =============================================================================

local Constants = require("src.config.constants")
local Random = require("src.core.random")
local ItemsData = require("src.config.items_data")
local ItemIds = require("src.items.item_ids")

local ItemFactory = {}

local LOG2 = math.log(2)

local SLOT_BASE_STICKER = {
    weapon  = Constants.GEAR_BASE_VALUE,
    armor   = Constants.GEAR_BASE_VALUE,
    grapple = 70,
    tech    = 80,
}

function ItemFactory.baseStickerForSlot(slotType)
    return SLOT_BASE_STICKER[slotType or "weapon"] or Constants.GEAR_BASE_VALUE
end

-- Exact 2^(1/10) Gear Level -> Item Power conversion: P_item(L) = 2^((L - 1) / 10).
function ItemFactory.powerFromLevel(level)
    return math.pow(Constants.GEAR_LEVEL_POWER_STEP, math.max(0, (level or 1) - 1))
end

-- Inverse Power -> Gear Level (floored so budget-capped drops never overshoot).
function ItemFactory.levelFromPower(itemPower)
    local p = math.max(1.0, itemPower or 1.0)
    return math.max(1, math.floor(1 + 10 * (math.log(p) / LOG2) + 1e-9))
end

-- Returns P_item^0.25 used by ArmorMass and Weapon EnergyCost/Damage.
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
    -- Verify exact rounded sticker fits strictly within maxStickerValue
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

-- Nonlinear Armor Quality from market sticker value (4x price -> 2x PieceQuality):
--   PieceQuality = ARMOR_BASE_QUALITY_BONUS * (Value / GEAR_BASE_VALUE)^0.5
function ItemFactory.armorQualityFromValue(value)
    local val = math.max(0, value or 0)
    if val <= 0 then
        return 0
    end
    return Constants.ARMOR_BASE_QUALITY_BONUS * math.pow(val / Constants.GEAR_BASE_VALUE, Constants.PROGRESSION_EXPONENT)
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

function ItemFactory.makeWeapon(seed, basePower, minPowerBonus, isLoaner, forcedKind, forcedSub, forcedLevel, forcedDrawRoll)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, isLoaner, forcedLevel)
    local pQuarter = ItemFactory.statScaleFromPower(itemPower)
    local drawRoll = forcedDrawRoll or (isLoaner and 2.5 or rollUniform1To5(rng))
    local kind = forcedKind or (rng:next() < 0.55 and "ranged" or "melee")
    local element = rng:pick(ItemsData.ELEMENTS)
    local prefix = isLoaner and "Loaner" or rng:pick(ItemsData.PREFIXES)

    local weapon = {
        id = ItemIds.next(),
        slotType = "weapon",
        kind = kind,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        drawRoll = drawRoll,
        threat = math.max(1, math.floor(basePower or 1)),
        element = element.id,
        elemName = element.name,
        elemColor = element.color,
        isLoaner = isLoaner and true or false,
    }

    if kind == "ranged" then
        local template = findTemplateByField(ItemsData.RANGED_TYPES, "sub", forcedSub) or rng:pick(ItemsData.RANGED_TYPES)
        local altAbility = rng:pick(ItemsData.RANGED_ALTS)
        weapon.sub = template.sub
        weapon.name = prefix .. " " .. element.name .. " " .. template.name
        weapon.bulk = template.bulk
        local pellets = math.max(1, template.pellets or 1)
        local firingRate = 1.0 / template.rate
        -- EnergyCostPerShot = WEAPON_BASE_ENERGY_DRAW * P_item^0.25 * Random(1, 5) / FiringRate
        weapon.firingRate = firingRate
        weapon.rate = template.rate
        weapon.energy = math.max(1, math.floor((Constants.WEAPON_BASE_ENERGY_DRAW * pQuarter * drawRoll) / firingRate + 0.5))
        weapon.energyPerShot = weapon.energy * Constants.DAMAGE_PER_ENERGY
        weapon.energyPerProj = weapon.energyPerShot / pellets
        weapon.damage = math.max(1, math.floor(weapon.energyPerProj + 0.5))
        weapon.penetration = math.max(1, math.floor(template.pen * itemPower * (isLoaner and 0.90 or 1.0) + 0.5))
        weapon.projMass = template.projMass
        weapon.speed = template.speed
        weapon.pellets = template.pellets
        weapon.spread = template.spread
        weapon.pierce = template.pierce
        weapon.blast = template.blast
        weapon.altId = altAbility.id
        weapon.altName = altAbility.name
        weapon.altEnergy = math.max(1, math.floor(altAbility.energy * pQuarter * (drawRoll / Constants.GEAR_RANDOM_ROLL_MEAN) + 0.5))
        weapon.altCd = altAbility.cd
        weapon.altDesc = altAbility.desc
    else
        local template = findTemplateByField(ItemsData.MELEE_TYPES, "sub", forcedSub) or rng:pick(ItemsData.MELEE_TYPES)
        local altAbility = rng:pick(ItemsData.MELEE_ALTS)
        weapon.sub = template.sub
        weapon.name = prefix .. " " .. element.name .. " " .. template.name
        weapon.bulk = template.bulk
        local firingRate = 1.0 / template.rate
        weapon.firingRate = firingRate
        weapon.rate = template.rate
        weapon.energy = math.max(1, math.floor((Constants.WEAPON_BASE_ENERGY_DRAW * pQuarter * drawRoll) / firingRate + 0.5))
        weapon.energyPerShot = weapon.energy * Constants.DAMAGE_PER_ENERGY
        weapon.energyPerProj = weapon.energyPerShot
        weapon.damage = math.max(1, math.floor(weapon.energyPerShot + 0.5))
        weapon.penetration = math.max(1, math.floor(template.pen * itemPower * (isLoaner and 0.90 or 1.0) + 0.5))
        weapon.projMass = template.projMass
        weapon.reach = math.floor(template.reach * math.pow(itemPower, 0.25) + 0.5)
        weapon.arc = template.arc
        weapon.knock = template.knock
        weapon.altId = altAbility.id
        weapon.altName = altAbility.name
        weapon.altEnergy = math.max(1, math.floor(altAbility.energy * pQuarter * (drawRoll / Constants.GEAR_RANDOM_ROLL_MEAN) + 0.5))
        weapon.altCd = altAbility.cd
        weapon.altDesc = altAbility.desc
    end

    weapon.value = isLoaner and 0 or ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("weapon"))
    return weapon
end

function ItemFactory.makeArmor(seed, basePower, minPowerBonus, forcedWeightId, forcedLevel, forcedWeightRoll)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, false, forcedLevel)
    local pQuarter = ItemFactory.statScaleFromPower(itemPower)

    -- ArmorMass = ARMOR_SLOT_MASS * Random(1, 5) * P_item^0.25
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

    local armorMass = math.max(1, math.floor(Constants.ARMOR_SLOT_MASS * weightRoll * pQuarter + 0.5))
    local value = ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("armor"))
    local armorQuality = ItemFactory.armorQualityFromValue(value)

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
        maxHP = math.floor((12 + weightRoll * 4.5) * pQuarter + 0.5),
        maxEnergy = math.floor((22 - weightRoll * 2.2) * pQuarter + 0.5),
        value = value,
    }
end

function ItemFactory.makeTech(seed, basePower, minPowerBonus, forcedLevel)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, false, forcedLevel)
    local template = rng:pick(ItemsData.TECH_LIST)

    return {
        id = ItemIds.next(),
        slotType = "tech",
        techId = template.id,
        name = template.name,
        desc = template.desc,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        threat = math.max(1, math.floor(basePower or 1)),
        bulk = 1,
        value = ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("tech")),
    }
end

function ItemFactory.makeGrappleHook(seed, basePower, minPowerBonus, isLoaner, forcedId, forcedLevel)
    local rng = Random.new(seed)
    local level, itemPower = resolveLevelAndPower(rng, basePower, minPowerBonus, isLoaner, forcedLevel)
    local template = findTemplateByField(ItemsData.GRAPPLE_TYPES, "id", forcedId) or rng:pick(ItemsData.GRAPPLE_TYPES)
    local prefix = isLoaner and "Loaner " or ""

    -- Smooth uncapped power-law scaling (cooldown approaches 0 asymptotically, never capped/negative).
    local range = math.floor(template.range * math.pow(itemPower, 0.35) + 0.5)
    local pullSpeed = math.floor(template.pullSpeed * math.pow(itemPower, 0.40) + 0.5)
    local launchSpeed = math.floor(template.launchSpeed * math.pow(itemPower, 0.35) + 0.5)
    local cooldown = math.floor((template.cooldown / math.sqrt(itemPower)) * 100 + 0.5) / 100

    return {
        id = ItemIds.next(),
        slotType = "grapple",
        grappleId = template.id,
        name = prefix .. template.name,
        level = level,
        power = itemPower,
        powerScale = itemPower,
        threat = math.max(1, math.floor(basePower or 1)),
        bulk = template.bulk,
        range = range,
        pullSpeed = pullSpeed,
        launchSpeed = launchSpeed,
        cooldown = cooldown,
        color = template.color,
        isLoaner = isLoaner and true or false,
        value = isLoaner and 0 or ItemFactory.stickerValueForLevel(level, ItemFactory.baseStickerForSlot("grapple")),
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
        return ItemFactory.makeWeapon(seed, 1, 1.0, false, nil, nil, level)
    elseif slot == "armor" then
        return ItemFactory.makeArmor(seed, 1, 1.0, nil, level)
    elseif slot == "tech" then
        return ItemFactory.makeTech(seed, 1, 1.0, level)
    else
        return ItemFactory.makeGrappleHook(seed, 1, 1.0, false, nil, level)
    end
end

function ItemFactory.rollRandomGear(seed, basePower, minPowerBonus)
    local roll = math.random()
    if roll < 0.56 then
        return ItemFactory.makeWeapon(seed, basePower, minPowerBonus)
    elseif roll < 0.74 then
        return ItemFactory.makeArmor(seed, basePower, minPowerBonus)
    elseif roll < 0.88 then
        return ItemFactory.makeTech(seed, basePower, minPowerBonus)
    else
        return ItemFactory.makeGrappleHook(seed, basePower, minPowerBonus)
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
    if item.slotType == "weapon" then
        local pen = item.penetration or Constants.BASE_PENETRATION
        local energyLabel = "EN:" .. tostring(item.energy or 0)
        return string.format("%s | DMG %d | PEN %d | %s | RMB:%s", lvlLabel, item.damage, pen, energyLabel, item.altName)
    elseif item.slotType == "armor" then
        local mass = item.mass or 25
        local pieceQuality = ItemFactory.armorQualityFromValue(item.value or Constants.GEAR_BASE_VALUE)
        local totalMass = Constants.PLAYER_MASS + mass
        local totalQuality = Constants.BASE_ARMOR_QUALITY + pieceQuality
        local baseShare = (Constants.BASE_PENETRATION / (Constants.BASE_PENETRATION + totalQuality)) * (Constants.PLAYER_MASS / totalMass)
        local mitPct = math.floor((1.0 - baseShare) * 100 + 0.5)
        local spdPct = math.floor(math.sqrt(Constants.PLAYER_MASS / totalMass) * 100 + 0.5)
        local classLabel = item.weightClass or "Standard"
        return string.format("%s | %s +%dkg | +Q %.1f | MIT %d%% | %d%% SPD", lvlLabel, classLabel, mass, pieceQuality, mitPct, spdPct)
    elseif item.slotType == "tech" then
        return string.format("%s | %s | Bulk %d", lvlLabel, item.desc, item.bulk)
    elseif item.slotType == "grapple" then
        return string.format("%s | Range %dpx | Pull %d | CD %.2fs", lvlLabel, item.range, item.pullSpeed, item.cooldown)
    end
    return ""
end

return ItemFactory
