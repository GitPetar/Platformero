-- Data tables for rarities, elements, weapons, armor, tech, grappling hooks, and loaners.
local ItemsData = {}

ItemsData.RARITIES = {
    { name = "Common",    color = { 0.78, 0.82, 0.86 }, mult = 1.00 },
    { name = "Uncommon",  color = { 0.30, 0.88, 0.48 }, mult = 1.25 },
    { name = "Rare",      color = { 0.24, 0.72, 1.00 }, mult = 1.55 },
    { name = "Epic",      color = { 0.76, 0.42, 1.00 }, mult = 1.95 },
    { name = "Legendary", color = { 1.00, 0.76, 0.18 }, mult = 2.45 },
}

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

ItemsData.RANGED_TYPES = {
    { sub = "pistol",   name = "Pistol",          bulk = 1, dmg = 11, rate = 0.24, energy = 5,  speed = 760,  pellets = 1, spread = 0.04, pierce = false, blast = 0 },
    { sub = "rifle",    name = "Pulse Rifle",     bulk = 2, dmg = 14, rate = 0.15, energy = 7,  speed = 820,  pellets = 1, spread = 0.05, pierce = false, blast = 0 },
    { sub = "scatter",  name = "Scattergun",      bulk = 2, dmg = 8,  rate = 0.58, energy = 16, speed = 640,  pellets = 5, spread = 0.24, pierce = false, blast = 0 },
    { sub = "railgun",  name = "Railgun",         bulk = 3, dmg = 42, rate = 0.82, energy = 24, speed = 1150, pellets = 1, spread = 0.01, pierce = true,  blast = 0 },
    { sub = "launcher", name = "Plasma Launcher", bulk = 3, dmg = 34, rate = 0.76, energy = 22, speed = 500,  pellets = 1, spread = 0.03, pierce = false, blast = 68 },
}

ItemsData.RANGED_ALTS = {
    { id = "grenade", name = "Frag Lob",        energy = 26, cd = 2.6, desc = "Arcing explosive grenade" },
    { id = "burst",   name = "Overdrive Burst", energy = 24, cd = 2.2, desc = "Rapid 4-shot high-speed volley" },
    { id = "emp",     name = "EMP Nova",        energy = 28, cd = 3.2, desc = "Radial shock + cryo slow" },
    { id = "recoil",  name = "Phase Recoil",    energy = 20, cd = 1.9, desc = "Heavy slug + backward dash" },
}

ItemsData.MELEE_TYPES = {
    { sub = "blade",  name = "Vibro-Blade",    bulk = 1, dmg = 18, rate = 0.25, reach = 56, arc = 1.6,  knock = 150 },
    { sub = "sword",  name = "Broadsword",     bulk = 2, dmg = 30, rate = 0.44, reach = 74, arc = 2.3,  knock = 240 },
    { sub = "spear",  name = "Energy Spear",   bulk = 2, dmg = 26, rate = 0.36, reach = 96, arc = 0.75, knock = 190 },
    { sub = "hammer", name = "Gravity Hammer", bulk = 3, dmg = 48, rate = 0.68, reach = 78, arc = 2.0,  knock = 380 },
}

ItemsData.MELEE_ALTS = {
    { id = "parry",     name = "Aegis Parry",    energy = 15, cd = 2.0, desc = "0.6s shield reflecting shots" },
    { id = "blink",     name = "Blink Strike",   energy = 22, cd = 2.4, desc = "Dash-cleave toward cursor" },
    { id = "slam",      name = "Shockwave Slam", energy = 24, cd = 2.8, desc = "Radial AoE blast + knockback" },
    { id = "whirlwind", name = "Whirlwind",      energy = 20, cd = 2.2, desc = "360-deg spinning double hit" },
}

ItemsData.ARMOR_NAMES = {
    "Recon Rig", "Vanguard Plate", "Aegis Carapace", "Nebula Exo-Suit", "Titan Frame",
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
