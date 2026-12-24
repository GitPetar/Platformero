-- Builds procedural weapons, weight-classed armor, tech, and grappling hooks
-- using exponent 0.5 (square-root) threat and rarity progression.
local Constants = require("src.config.constants")
local Random = require("src.core.random")
local ItemsData = require("src.config.items_data")
local ItemIds = require("src.items.item_ids")

local ItemFactory = {}

local function clampThreat(threat)
    return math.max(1, math.min(5, threat or 1))
end

function ItemFactory.threatMultiplier(threat)
    return math.pow(clampThreat(threat), Constants.PROGRESSION_EXPONENT)
end

function ItemFactory.rarityMultiplier(rarity)
    local clamped = math.max(1, math.min(#ItemsData.RARITIES, rarity or 1))
    return math.pow(clamped, Constants.PROGRESSION_EXPONENT)
end

local function rollRarity(rng, threat, forcedRarity)
    if forcedRarity then
        return math.max(1, math.min(5, forcedRarity))
    end
    local roll = rng:next() + (threat - 1) * 0.11
    if roll > 1.24 then return 5
    elseif roll > 1.00 then return 4
    elseif roll > 0.72 then return 3
    elseif roll > 0.36 then return 2
    else return 1 end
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

function ItemFactory.makeWeapon(seed, threat, forcedRarity, isLoaner, forcedKind, forcedSub)
    threat = clampThreat(threat)
    local rng = Random.new(seed)
    local rarity = isLoaner and 1 or rollRarity(rng, threat, forcedRarity)
    local rarityMult = ItemFactory.rarityMultiplier(rarity)
    local threatMult = ItemFactory.threatMultiplier(threat)
    local kind = forcedKind or (rng:next() < 0.55 and "ranged" or "melee")
    local element = rng:pick(ItemsData.ELEMENTS)
    local prefix = isLoaner and "Loaner" or rng:pick(ItemsData.PREFIXES)

    local weapon = {
        id = ItemIds.next(),
        slotType = "weapon",
        kind = kind,
        rarity = rarity,
        threat = threat,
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
        weapon.damage = math.max(4, math.floor(template.dmg * rarityMult * threatMult * (isLoaner and 0.85 or 1.0) + 0.5))
        weapon.rate = math.max(0.09, template.rate * (1 - (rarityMult - 1) * 0.12))
        weapon.energy = template.energy
        weapon.speed = template.speed
        weapon.pellets = template.pellets
        weapon.spread = template.spread
        weapon.pierce = template.pierce
        weapon.blast = template.blast
        weapon.altId = altAbility.id
        weapon.altName = altAbility.name
        weapon.altEnergy = altAbility.energy
        weapon.altCd = altAbility.cd
        weapon.altDesc = altAbility.desc
    else
        local template = findTemplateByField(ItemsData.MELEE_TYPES, "sub", forcedSub) or rng:pick(ItemsData.MELEE_TYPES)
        local altAbility = rng:pick(ItemsData.MELEE_ALTS)
        weapon.sub = template.sub
        weapon.name = prefix .. " " .. element.name .. " " .. template.name
        weapon.bulk = template.bulk
        weapon.damage = math.max(8, math.floor(template.dmg * rarityMult * threatMult * (isLoaner and 0.85 or 1.0) + 0.5))
        weapon.rate = math.max(0.18, template.rate * (1 - (rarityMult - 1) * 0.12))
        weapon.reach = math.floor(template.reach + (rarityMult - 1) * 12 + 0.5)
        weapon.arc = template.arc
        weapon.knock = template.knock
        weapon.energy = 0
        weapon.altId = altAbility.id
        weapon.altName = altAbility.name
        weapon.altEnergy = altAbility.energy
        weapon.altCd = altAbility.cd
        weapon.altDesc = altAbility.desc
    end

    weapon.value = isLoaner and 0 or math.floor(65 * threatMult * rarityMult * (0.85 + weapon.bulk * 0.15))
    return weapon
end

function ItemFactory.makeArmor(seed, threat, forcedRarity, forcedWeightId)
    threat = clampThreat(threat)
    local rng = Random.new(seed)
    local rarity = rollRarity(rng, threat, forcedRarity)
    local rarityMult = ItemFactory.rarityMultiplier(rarity)
    local threatMult = ItemFactory.threatMultiplier(threat)
    local profile = findTemplateByField(ItemsData.ARMOR_PROFILES, "id", forcedWeightId) or rng:pick(ItemsData.ARMOR_PROFILES)
    local armorName = rng:pick(profile.names)

    return {
        id = ItemIds.next(),
        slotType = "armor",
        weightId = profile.id,
        weightClass = profile.weightClass,
        name = ItemsData.RARITIES[rarity].name .. " " .. armorName,
        rarity = rarity,
        threat = threat,
        bulk = profile.bulk,
        mass = profile.mass,
        maxHP = math.floor(profile.baseHP * rarityMult * threatMult + 0.5),
        maxEnergy = math.floor(profile.baseEnergy * rarityMult * threatMult + 0.5),
        defense = math.floor(profile.baseDefense * rarityMult * threatMult + 0.5),
        value = math.floor(75 * threatMult * rarityMult),
    }
end

function ItemFactory.makeTech(seed, threat, forcedRarity)
    threat = clampThreat(threat)
    local rng = Random.new(seed)
    local rarity = rollRarity(rng, threat, forcedRarity)
    local template = rng:pick(ItemsData.TECH_LIST)
    local threatMult = ItemFactory.threatMultiplier(threat)
    local rarityMult = ItemFactory.rarityMultiplier(rarity)

    return {
        id = ItemIds.next(),
        slotType = "tech",
        techId = template.id,
        name = template.name .. " Mk." .. rarity,
        desc = template.desc,
        rarity = rarity,
        threat = threat,
        bulk = 1,
        value = math.floor(80 * threatMult * rarityMult),
    }
end

function ItemFactory.makeGrappleHook(seed, threat, forcedRarity, isLoaner, forcedId)
    threat = clampThreat(threat)
    local rng = Random.new(seed)
    local rarity = isLoaner and 1 or rollRarity(rng, threat, forcedRarity)
    local rarityMult = ItemFactory.rarityMultiplier(rarity)
    local threatMult = ItemFactory.threatMultiplier(threat)
    local template = findTemplateByField(ItemsData.GRAPPLE_TYPES, "id", forcedId) or rng:pick(ItemsData.GRAPPLE_TYPES)
    local prefix = isLoaner and "Loaner" or ItemsData.RARITIES[rarity].name
    local loanerScale = isLoaner and 0.90 or 1.0

    local range = math.floor((template.range + (rarityMult - 1) * 95 + (threatMult - 1) * 40) * loanerScale + 0.5)
    local pullSpeed = math.floor((template.pullSpeed + (rarityMult - 1) * 135 + (threatMult - 1) * 55) * loanerScale + 0.5)
    local launchSpeed = math.floor(template.launchSpeed + (rarityMult - 1) * 160 + 0.5)
    local cooldown = math.max(0.22, math.floor((template.cooldown * (1 - (rarityMult - 1) * 0.22)) * 100) / 100)

    return {
        id = ItemIds.next(),
        slotType = "grapple",
        grappleId = template.id,
        name = prefix .. " " .. template.name,
        rarity = rarity,
        threat = threat,
        bulk = template.bulk,
        range = range,
        pullSpeed = pullSpeed,
        launchSpeed = launchSpeed,
        cooldown = cooldown,
        color = template.color,
        isLoaner = isLoaner and true or false,
        value = isLoaner and 0 or math.floor(70 * threatMult * rarityMult),
    }
end

function ItemFactory.rollRandomGear(seed, threat, forcedRarity)
    local roll = math.random()
    if roll < 0.56 then
        return ItemFactory.makeWeapon(seed, threat, forcedRarity)
    elseif roll < 0.74 then
        return ItemFactory.makeArmor(seed, threat, forcedRarity)
    elseif roll < 0.88 then
        return ItemFactory.makeTech(seed, threat, forcedRarity)
    else
        return ItemFactory.makeGrappleHook(seed, threat, forcedRarity)
    end
end

function ItemFactory.describeItem(item)
    if not item then
        return ""
    end
    if item.slotType == "weapon" then
        local energyLabel = item.kind == "ranged" and ("E:" .. item.energy) or "Melee"
        return string.format("DMG %d | %s | RMB:%s | Bulk %d", item.damage, energyLabel, item.altName, item.bulk)
    elseif item.slotType == "armor" then
        local mass = item.mass or math.floor((item.defense or 0) * 2 + (item.bulk or 1) * 8)
        local enc = (Constants.PLAYER_MASS + mass) / Constants.PLAYER_MASS
        local effDef = (item.defense or 0) * enc
        local mitPct = math.floor((effDef / (Constants.ARMOR_MITIGATION_REF + effDef)) * 100 + 0.5)
        local spdPct = math.floor(math.max(Constants.ARMOR_MIN_SPEED_RATIO, 1 / enc) * 100 + 0.5)
        local classLabel = item.weightClass or "Standard"
        return string.format("%s +%dkg | -%d%% DMG | %d%% SPD | +%d HP", classLabel, mass, mitPct, spdPct, item.maxHP or 0)
    elseif item.slotType == "tech" then
        return string.format("%s | Bulk %d", item.desc, item.bulk)
    elseif item.slotType == "grapple" then
        return string.format("Range %dpx | Pull %d | CD %.2fs | Bulk %d", item.range, item.pullSpeed, item.cooldown, item.bulk)
    end
    return ""
end

return ItemFactory
