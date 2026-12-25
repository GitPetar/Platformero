-- Data tables for elements, weapons (with mass & penetration), weight-classed armor
-- (decoupled ArmorQuality + Mass), tech, grappling hooks, and loaners.
-- NO discrete rarity tiers: gear is ranked strictly by continuous Power Rating,
-- with higher-power drops occurring naturally less often via a Pareto heavy tail.
local ItemsData = {}

local POWER_COLOR_STOPS = {
    { scale = 0.85, color = { 0.68, 0.72, 0.78 } }, -- Loaner / worn industrial steel
    { scale = 1.00, color = { 0.82, 0.86, 0.90 } }, -- Baseline standard issue
    { scale = 1.40, color = { 0.30, 0.88, 0.48 } }, -- Field-upgraded emerald
    { scale = 1.90, color = { 0.24, 0.76, 1.00 } }, -- High-output cyan
    { scale = 2.60, color = { 0.78, 0.42, 1.00 } }, -- Overclocked violet
    { scale = 3.50, color = { 1.00, 0.78, 0.20 } }, -- Radiant solar gold
}

-- Smooth continuous color readout derived from an item's Power scale (no discrete rarity tiers).
function ItemsData.colorForPowerScale(powerScale)
    local s = powerScale or 1.0
    if s <= POWER_COLOR_STOPS[1].scale then
        return POWER_COLOR_STOPS[1].color
    end
    for i = 1, #POWER_COLOR_STOPS - 1 do
        local a = POWER_COLOR_STOPS[i]
        local b = POWER_COLOR_STOPS[i + 1]
        if s <= b.scale then
            local t = (s - a.scale) / (b.scale - a.scale)
            return {
                a.color[1] + (b.color[1] - a.color[1]) * t,
                a.color[2] + (b.color[2] - a.color[2]) * t,
                a.color[3] + (b.color[3] - a.color[3]) * t,
            }
        end
    end
    return POWER_COLOR_STOPS[#POWER_COLOR_STOPS].color
end

-- Safe color helper that works on both new Power-ranked items and legacy saved items.
function ItemsData.itemColor(item)
    if not item then
        return { 0.55, 0.60, 0.68 }
    end
    if item.powerScale then
        return ItemsData.colorForPowerScale(item.powerScale)
    end
    if item.power then
        return ItemsData.colorForPowerScale(math.sqrt(math.max(0.1, item.power)))
    end
    if item.value and item.value > 0 then
        return ItemsData.colorForPowerScale(math.sqrt(item.value / 65))
    end
    return POWER_COLOR_STOPS[2].color
end

ItemsData.ELEMENTS = {
    { id = "kinetic", name = "Kinetic", color = { 0.88, 0.92, 0.96 } },
    { id = "plasma",  name = "Plasma",  color = { 1.00, 0.48, 0.18 } },
    { id = "cryo",    name = "Cryo",    color = { 0.35, 0.88, 1.00 } },
    { id = "volt",    name = "Volt",    color = { 0.95, 0.92, 0.25 } },
}

ItemsData.PREFIXES = {
    "Rusty", "Tactical", "Overclocked", "Nova", "Void-Forged",
    "Hyper", "Aegis", "Apex", "Solar", "Quantum",
}

-- Each weapon defines projectile mass (projMass) and Armor Penetration (pen).
-- Higher projMass increases knockback share M_p / (M_p + M_t); higher pen punches through high AR.
ItemsData.RANGED_TYPES = {
    { sub = "pistol",   name = "Pistol",          bulk = 1, dmg = 14, pen = 18, projMass = 1.5,  rate = 0.24, energy = 5,  speed = 760,  pellets = 1, spread = 0.04, pierce = false, blast = 0 },
    { sub = "rifle",    name = "Pulse Rifle",     bulk = 2, dmg = 18, pen = 22, projMass = 2.0,  rate = 0.15, energy = 7,  speed = 820,  pellets = 1, spread = 0.05, pierce = false, blast = 0 },
    { sub = "scatter",  name = "Scattergun",      bulk = 2, dmg = 11, pen = 14, projMass = 3.2,  rate = 0.58, energy = 16, speed = 640,  pellets = 5, spread = 0.24, pierce = false, blast = 0 },
    { sub = "railgun",  name = "Railgun",         bulk = 3, dmg = 52, pen = 42, projMass = 3.5,  rate = 0.82, energy = 24, speed = 1150, pellets = 1, spread = 0.01, pierce = true,  blast = 0 },
    { sub = "launcher", name = "Plasma Launcher", bulk = 3, dmg = 44, pen = 24, projMass = 14.0, rate = 0.76, energy = 22, speed = 500,  pellets = 1, spread = 0.03, pierce = false, blast = 68 },
}

ItemsData.RANGED_ALTS = {
    { id = "grenade", name = "Frag Lob",        energy = 26, cd = 2.6, desc = "Arcing explosive grenade" },
    { id = "burst",   name = "Overdrive Burst", energy = 24, cd = 2.2, desc = "Rapid 4-shot high-speed volley" },
    { id = "emp",     name = "EMP Nova",        energy = 28, cd = 3.2, desc = "Radial shock + cryo slow" },
    { id = "recoil",  name = "Phase Recoil",    energy = 20, cd = 1.9, desc = "Heavy slug + backward dash" },
}

ItemsData.MELEE_TYPES = {
    { sub = "blade",  name = "Vibro-Blade",    bulk = 1, dmg = 22, pen = 26, projMass = 4.0,  rate = 0.25, reach = 56, arc = 1.6,  knock = 150 },
    { sub = "sword",  name = "Broadsword",     bulk = 2, dmg = 36, pen = 24, projMass = 8.0,  rate = 0.44, reach = 74, arc = 2.3,  knock = 240 },
    { sub = "spear",  name = "Energy Spear",   bulk = 2, dmg = 32, pen = 34, projMass = 6.0,  rate = 0.36, reach = 96, arc = 0.75, knock = 190 },
    { sub = "hammer", name = "Gravity Hammer", bulk = 3, dmg = 58, pen = 18, projMass = 26.0, rate = 0.68, reach = 78, arc = 2.0,  knock = 380 },
}

ItemsData.MELEE_ALTS = {
    { id = "parry",     name = "Aegis Parry",    energy = 15, cd = 2.0, desc = "0.6s shield reflecting shots" },
    { id = "blink",     name = "Blink Strike",   energy = 22, cd = 2.4, desc = "Dash-cleave toward cursor" },
    { id = "slam",      name = "Shockwave Slam", energy = 24, cd = 2.8, desc = "Radial AoE blast + knockback" },
    { id = "whirlwind", name = "Whirlwind",      energy = 20, cd = 2.2, desc = "360-deg spinning double hit" },
}

-- Weight-classed armor profiles:
-- Armor Rating = TotalMass * ArmorQuality, where ArmorQuality scales with armor value.
-- Heavier armor increases TotalMass (slowing Energy-derived walk/jump speed unless Strength rises)
-- and directly multiplies Armor Rating and knockback resistance.
ItemsData.ARMOR_PROFILES = {
    {
        id = "light",
        weightClass = "Light",
        names = { "Recon Rig", "Scout Weave" },
        mass = 15,         -- Total 90 kg -> nimble, modest AR
        bulk = 1,
        baseValue = 65,
        baseHP = 12,
        baseEnergy = 18,
    },
    {
        id = "medium",
        weightClass = "Medium",
        names = { "Vanguard Plate", "Nebula Exo-Suit" },
        mass = 35,         -- Total 110 kg -> balanced mobility & AR
        bulk = 2,
        baseValue = 80,
        baseHP = 22,
        baseEnergy = 14,
    },
    {
        id = "heavy",
        weightClass = "Heavy",
        names = { "Aegis Carapace", "Titan Frame" },
        mass = 75,         -- Total 150 kg (2x base mass) -> fortress AR, rewards Strength!
        bulk = 3,
        baseValue = 95,
        baseHP = 34,
        baseEnergy = 10,
    },
}

ItemsData.TECH_LIST = {
    { id = "doublejump", name = "Thruster Pack",   desc = "Adds mid-air Double Jump [Space]" },
    { id = "dash",       name = "Blink Dash Unit", desc = "Invulnerable pulse dash [Shift]" },
    { id = "hover",      name = "Grav-Hover Jets", desc = "Hold [Space] in air to hover" },
    { id = "magboots",   name = "Mag-Boost Boots", desc = "+18% speed, jump boost & Dash [Shift]" },
}

-- Grappling hook archetypes (equip in the dedicated Grapple slot, fire with [F] or Middle Click)
ItemsData.GRAPPLE_TYPES = {
    {
        id = "cable",
        name = "Steel Cable Hook",
        bulk = 1,
        range = 260,
        pullSpeed = 460,
        launchSpeed = 950,
        cooldown = 0.55,
        color = { 0.82, 0.88, 0.95 },
    },
    {
        id = "winch",
        name = "Heavy Winch Hook",
        bulk = 2,
        range = 240,
        pullSpeed = 560,
        launchSpeed = 920,
        cooldown = 0.68,
        color = { 0.96, 0.72, 0.24 },
    },
    {
        id = "tether",
        name = "Longline Tether",
        bulk = 1,
        range = 350,
        pullSpeed = 430,
        launchSpeed = 1020,
        cooldown = 0.50,
        color = { 0.36, 0.94, 0.72 },
    },
    {
        id = "maggrapple",
        name = "Mag-Grapple Rig",
        bulk = 1,
        range = 310,
        pullSpeed = 520,
        launchSpeed = 1140,
        cooldown = 0.38,
        color = { 0.34, 0.86, 1.00 },
    },
}

-- Loaner armory catalog (charged to Pixels or Debt; returned to armory on death)
ItemsData.LOANER_CATALOG = {
    { slotType = "weapon",  kind = "ranged", sub = "pistol",  name = "Loaner Sidearm",    rent = 20 },
    { slotType = "weapon",  kind = "melee",  sub = "sword",   name = "Loaner Broadsword", rent = 35 },
    { slotType = "weapon",  kind = "ranged", sub = "scatter", name = "Loaner Scattergun", rent = 50 },
    { slotType = "grapple", kind = "cable",  sub = "cable",   name = "Loaner Cable Hook", rent = 25 },
}

return ItemsData
