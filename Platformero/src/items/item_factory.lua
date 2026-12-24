-- Builds procedural weapons, armor, tech, and grappling hooks, plus readable descriptions.
local Random = require("src.core.random")
local ItemsData = require("src.config.items_data")
local ItemIds = require("src.items.item_ids")

local ItemFactory = {}

local function clampThreat(threat)
    return math.max(1, math.min(5, threat or 1))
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
    local rarityMult = ItemsData.RARITIES[rarity].mult
    local threatMult = 1 + (threat - 1) * 0.42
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
        weapon.damage = math.max(4, math.floor(template.dmg * rarityMult * threatMult * (isLoaner and 0.85 or 1.0)))
        weapon.rate = math.max(0.09, template.rate * (1 - (rarity - 1) * 0.04))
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
        weapon.damage = math.max(8, math.floor(template.dmg * rarityMult * threatMult * (isLoaner and 0.85 or 1.0)))
        weapon.rate = math.max(0.18, template.rate * (1 - (rarity - 1) * 0.04))
        weapon.reach = template.reach + (rarity - 1) * 4
        weapon.arc = template.arc
        weapon.knock = template.knock
        weapon.energy = 0
        weapon.altId = altAbility.id
        weapon.altName = altAbility.name
        weapon.altEnergy = altAbility.energy
        weapon.altCd = altAbility.cd
        weapon.altDesc = altAbility.desc
    end

    weapon.value = isLoaner and 0 or math.floor((45 + threat * 35) * rarityMult * (0.85 + weapon.bulk * 0.15))
    return weapon
end

function ItemFactory.makeArmor(seed, threat, forcedRarity)
    threat = clampThreat(threat)
    local rng = Random.new(seed)
    local rarity = rollRarity(rng, threat, forcedRarity)
    local rarityMult = ItemsData.RARITIES[rarity].mult
    local threatMult = 1 + (threat - 1) * 0.35

    return {
        id = ItemIds.next(),
        slotType = "armor",
        name = ItemsData.RARITIES[rarity].name .. " " .. rng:pick(ItemsData.ARMOR_NAMES),
        rarity = rarity,
        threat = threat,
        bulk = 2,
        maxHP = math.floor(20 * rarityMult * threatMult),
        maxEnergy = math.floor(15 * rarityMult * threatMult),
        defense = math.floor(3 * rarityMult * threatMult),
        value = math.floor((55 + threat * 40) * rarityMult),
    }
end

function ItemFactory.makeTech(seed, threat, forcedRarity)
    threat = clampThreat(threat)
    local rng = Random.new(seed)
    local rarity = rollRarity(rng, threat, forcedRarity)
    local template = rng:pick(ItemsData.TECH_LIST)

    return {
        id = ItemIds.next(),
        slotType = "tech",
        techId = template.id,
        name = template.name .. " Mk." .. rarity,
        desc = template.desc,
        rarity = rarity,
        threat = threat,
        bulk = 1,
        value = math.floor((60 + threat * 30) * ItemsData.RARITIES[rarity].mult),
    }
end

function ItemFactory.makeGrappleHook(seed, threat, forcedRarity, isLoaner, forcedId)
    threat = clampThreat(threat)
    local rng = Random.new(seed)
    local rarity = isLoaner and 1 or rollRarity(rng, threat, forcedRarity)
    local rarityMult = ItemsData.RARITIES[rarity].mult
    local template = findTemplateByField(ItemsData.GRAPPLE_TYPES, "id", forcedId) or rng:pick(ItemsData.GRAPPLE_TYPES)
    local prefix = isLoaner and "Loaner" or ItemsData.RARITIES[rarity].name
    local loanerScale = isLoaner and 0.90 or 1.0

    local range = math.floor((template.range + (rarity - 1) * 32 + (threat - 1) * 14) * loanerScale)
    local pullSpeed = math.floor((template.pullSpeed + (rarity - 1) * 45 + (threat - 1) * 18) * loanerScale)
    local launchSpeed = math.floor(template.launchSpeed + (rarity - 1) * 55)
    local cooldown = math.max(0.22, math.floor((template.cooldown * (1 - (rarity - 1) * 0.08)) * 100) / 100)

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
        value = isLoaner and 0 or math.floor((50 + threat * 32) * rarityMult),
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
        return string.format("+%d HP | +%d EN | +%d DEF | Bulk %d", item.maxHP, item.maxEnergy, item.defense, item.bulk)
    elseif item.slotType == "tech" then
        return string.format("%s | Bulk %d", item.desc, item.bulk)
    elseif item.slotType == "grapple" then
        return string.format("Range %dpx | Pull %d | CD %.2fs | Bulk %d", item.range, item.pullSpeed, item.cooldown, item.bulk)
    end
    return ""
end

return ItemFactory
