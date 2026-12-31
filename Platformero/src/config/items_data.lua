-- Data tables for elements, 8 ranged weapon archetypes (gun, plasma, laser_beam,
-- ricochet, grenade, rocket, homing, mine), weight-classed armor (decoupled
-- ArmorQuality + Mass), force-limited grappling hooks, packs, and loaners.
-- NO discrete rarity tiers: gear is ranked strictly by continuous Power Rating.
local Constants = require("src.config.constants")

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
        return ItemsData.colorForPowerScale(math.sqrt(item.value / Constants.GEAR_BASE_VALUE))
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

-- Eight ranged physics weapon archetypes (zero melee, zero alt attacks; strict 1:1 Charge -> Joules):
--   1. Gun          (gun):        ballistic slug under gravity + drag.
--   2. Plasma       (plasma):     0G energy bolt, higher drag (renamed from legacy "laser").
--   3. Beam Laser   (laser_beam): continuous instant line, distance attenuation, 0 recoil/knockback.
--   4. Ricochet     (ricochet):   high-restitution disk bouncing off ALL solid walls.
--   5. Grenade      (grenade):    bouncing timed/impact explosive shell.
--   6. Rocket       (rocket):     low-recoil launch + onboard Newtonian thruster (~85% warhead).
--   7. Homing       (homing):     forward-cone lock + finite lateral thrust steering (~70% warhead).
--   8. Mine Layer   (mine):       sticky proximity explosive (max 4 active per owner, shootable).
ItemsData.RANGED_TYPES = {
    {
        sub = "gun",
        name = "Gun",
        projectileType = "ballistic",
        bulk = 2,
        pen = Constants.PENETRATION_BASE,
        projMass = Constants.BALLISTIC_MASS,
        rate = 1.0,
        pellets = 1,
        spread = 0.03,
        pierce = false,
        blast = 0,
        gravityScale = 1.0,
        drag = Constants.BALLISTIC_DRAG_COEFF,
        linearDrag = 0,
    },
    {
        sub = "plasma",
        name = "Plasma Blaster",
        projectileType = "energy",
        bulk = 2,
        pen = Constants.PENETRATION_BASE,
        projMass = Constants.LASER_MASS,
        rate = 1.0,
        pellets = 1,
        spread = 0.015,
        pierce = false,
        blast = 0,
        gravityScale = 0.0,
        drag = Constants.LASER_DRAG_COEFF,
        linearDrag = 0,
    },
    {
        sub = "laser_beam",
        name = "Beam Laser",
        projectileType = "beam",
        continuous = true,
        bulk = 2,
        pen = Constants.PENETRATION_BASE,
        projMass = 0,
        rate = 0,
        pellets = 1,
        spread = 0,
        pierce = false,
        blast = 0,
        gravityScale = 0.0,
        drag = 0,
        linearDrag = 0,
    },
    {
        sub = "ricochet",
        name = "Ricochet Launcher",
        projectileType = "ricochet",
        bouncesAllSolids = true,
        bulk = 2,
        pen = Constants.PENETRATION_BASE,
        projMass = Constants.RICOCHET_MASS,
        rate = 1.05,
        pellets = 1,
        spread = 0.02,
        pierce = false,
        blast = 0,
        gravityScale = 1.0,
        drag = Constants.RICOCHET_DRAG_COEFF,
        linearDrag = 0,
    },
    {
        sub = "grenade",
        name = "Grenade Launcher",
        projectileType = "grenade",
        explosive = true,
        bouncesAllSolids = true,
        bulk = 3,
        pen = Constants.PENETRATION_BASE,
        projMass = Constants.GRENADE_MASS,
        rate = 1.35,
        pellets = 1,
        spread = 0.03,
        pierce = false,
        blast = Constants.GRENADE_BASE_RADIUS,
        gravityScale = 1.0,
        drag = Constants.GRENADE_DRAG_COEFF,
        linearDrag = 0,
    },
    {
        sub = "rocket",
        name = "Rocket Launcher",
        projectileType = "rocket",
        explosive = true,
        bulk = 3,
        pen = Constants.PENETRATION_BASE,
        projMass = Constants.ROCKET_MASS,
        rate = 1.12,
        pellets = 1,
        spread = 0.02,
        pierce = false,
        blast = Constants.ROCKET_BASE_RADIUS,
        gravityScale = 1.0,
        drag = Constants.BALLISTIC_DRAG_COEFF,
        linearDrag = 0,
    },
    {
        sub = "homing",
        name = "Homing Launcher",
        projectileType = "homing",
        explosive = true,
        bulk = 3,
        pen = Constants.PENETRATION_BASE,
        projMass = Constants.HOMING_MASS,
        rate = 1.35,
        pellets = 1,
        spread = 0.03,
        pierce = false,
        blast = Constants.HOMING_BASE_RADIUS,
        gravityScale = 1.0,
        drag = Constants.BALLISTIC_DRAG_COEFF,
        linearDrag = 0,
    },
    {
        sub = "mine",
        name = "Mine Layer",
        projectileType = "mine",
        explosive = true,
        bulk = 2,
        pen = Constants.PENETRATION_BASE,
        projMass = Constants.MINE_MASS,
        rate = 1.12,
        pellets = 1,
        spread = 0.02,
        pierce = false,
        blast = Constants.MINE_BASE_RADIUS,
        gravityScale = 1.0,
        drag = Constants.GRENADE_DRAG_COEFF,
        linearDrag = 0,
    },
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
        mass = 15,
        bulk = 1,
        baseValue = 65,
        baseHP = 12,
        baseEnergy = 18,
    },
    {
        id = "medium",
        weightClass = "Medium",
        names = { "Vanguard Plate", "Nebula Exo-Suit" },
        mass = 35,
        bulk = 2,
        baseValue = 80,
        baseHP = 22,
        baseEnergy = 14,
    },
    {
        id = "heavy",
        weightClass = "Heavy",
        names = { "Aegis Carapace", "Titan Frame" },
        mass = 75,
        bulk = 3,
        baseValue = 95,
        baseHP = 34,
        baseEnergy = 10,
    },
}

-- Force-limited grappling hook archetypes (pullForce in Newtons -> a_winch = pullForce / body.mass).
-- For reference, a naked 75 kg player weighs 75 * 1140 = 85,500 N; a 150 kg armored player weighs 171,000 N.
ItemsData.GRAPPLE_TYPES = {
    {
        id = "cable",
        name = "Steel Cable Hook",
        bulk = 1,
        range = 260,
        pullSpeed = 460,
        pullForce = 250000,
        launchSpeed = 950,
        cooldown = 0.55,
        color = { 0.82, 0.88, 0.95 },
    },
    {
        id = "winch",
        name = "Heavy Winch Hook",
        bulk = 2,
        range = 240,
        pullSpeed = 520,
        pullForce = 360000,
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
        pullForce = 225000,
        launchSpeed = 1020,
        cooldown = 0.50,
        color = { 0.36, 0.94, 0.72 },
    },
    {
        id = "maggrapple",
        name = "Mag-Grapple Rig",
        bulk = 1,
        range = 310,
        pullSpeed = 500,
        pullForce = 300000,
        launchSpeed = 1140,
        cooldown = 0.38,
        color = { 0.34, 0.86, 1.00 },
    },
}

-- Traversal Backpacks: Jetpack (burns Ship Jump Fuel LY for clutch thrust) & Glider (real aerodynamic lift)
ItemsData.PACK_TYPES = {
    {
        id = "jetpack",
        sub = "jetpack",
        name = "Clutch Jetpack",
        bulk = 4,
        mass = 8,
        thrustForce = Constants.JETPACK_THRUST_FORCE,
        fuelPerSec = Constants.JETPACK_FUEL_LY_PER_SEC,
        color = { 1.00, 0.58, 0.22 },
    },
    {
        id = "glider",
        sub = "glider",
        name = "Aero Glider Wing",
        bulk = 2,
        mass = 4,
        liftCoeff = Constants.GLIDER_LIFT_COEFF,
        dragCoeff = Constants.GLIDER_INDUCED_DRAG_COEFF,
        color = { 0.34, 0.92, 0.98 },
    },
}

-- Loaner armory catalog (charged to Pixels or Debt; returned to armory on death)
ItemsData.LOANER_CATALOG = {
    { slotType = "weapon",  kind = "ranged", sub = "gun",     name = "Loaner Gun",        rent = 20 },
    { slotType = "weapon",  kind = "ranged", sub = "plasma",  name = "Loaner Plasma",     rent = 35 },
    { slotType = "grapple", kind = "cable",  sub = "cable",   name = "Loaner Cable Hook", rent = 25 },
    { slotType = "pack",    kind = "pack",   sub = "jetpack", name = "Loaner Jetpack",    rent = 40 },
    { slotType = "pack",    kind = "pack",   sub = "glider",  name = "Loaner Glider",     rent = 30 },
}

return ItemsData
