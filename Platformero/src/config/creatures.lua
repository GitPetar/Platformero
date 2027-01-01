-- =============================================================================
-- PLATFORMERO — CREATURES REGISTRY (src/config/creatures.lua — v0.31.0)
-- Composable component & bucket definitions resolved by CreatureComponents.
--
-- HOW TO ADD A NEW CREATURE OR VARIANT:
--   1. Copy any entry or set `extends = "<parent_id>"` (arbitrary bucket depth!).
--   2. Use `remove = { "comp" }` to strip inherited components.
--   3. Use `components = { ... }` with multiplier-only (*Mult) overrides.
--   4. Startup validation automatically catches circular inheritance, mutually
--      exclusive slot conflicts, and flat numeric overrides.
-- =============================================================================

local Factions = require("src.config.factions")
local CreatureComponents = require("src.config.creature_components")

local RAW_CREATURES = {
    -- Base Humanoid bucket (shared by Player, Hostile Humanoids, Guards, and Bosses)
    {
        id = "humanoid",
        displayName = "Humanoid",
        role = "standard",
        visualRig = "humanoid",
        spawnWeight = 1,
        tint = { 1.0000, 1.0000, 1.0000 },
        components = {
            body = { hpMult = 1.0, massMult = 1.0, chargeMult = 1.0, baseW = 24, baseH = 52 },
            movement = { mode = "walk", walkSpeedMult = 1.0, jumpSpeedMult = 1.0, groundAccelMult = 1.0, canCrouch = true },
            equipment = { weaponPref = "mixed", allowArmor = true, allowGrapple = false, allowPack = false, pellets = 1, shootCdMult = 1.0 },
            ai_profile = { profile = "raider", behavior = "ranged_kite", faction = Factions.ID.HOSTILE },
        },
        justification = "Humanoid: Canonical 1:1 bipedal base bucket shared by Player, Guards, and Hostile Humanoids (1.0x HP, mass, charge, gear, walk speed, jump speed, and ground acceleration).",
    },
    -- Corporate Security Guard: inherits ALL Humanoid components + adds post_regeneration!
    {
        id = "guard",
        displayName = "Security Guard",
        extends = "humanoid",
        role = "guard",
        spawnWeight = 0,
        tint = { 0.3800, 0.8800, 1.0000 },
        components = {
            equipment = { allowGrapple = true, allowPack = true },
            post_regeneration = { hpPerSecMult = 1.0, outOfCombatDelayMult = 1.0, postRadiusMult = 1.0 },
            ai_profile = { profile = "guard", behavior = "ranged_kite", faction = Factions.ID.CORPORATE, leashRangeMult = 1.0, rewardProfile = "guard" },
        },
        justification = "Security Guard: Inherits 1:1 Humanoid bucket + adds post_regeneration (heals over time when standing on designated post out of combat) and Corporate Guard AI.",
    },
    -- Agile Quadruped Melee Predator
    {
        id = "stalker",
        displayName = "Stalker",
        role = "standard",
        visualRig = "stalker",
        spawnWeight = 1,
        tint = { 1.0000, 1.0000, 1.0000 },
        components = {
            body = { hpMult = 1.0, massMult = 0.8, chargeMult = 1.0, baseW = 34, baseH = 28 },
            movement = { mode = "walk", walkSpeedMult = 1.15, jumpSpeedMult = 1.1, groundAccelMult = 1.15, canCrouch = false },
            natural_attack = { style = "melee", weaponPref = "none", attackMult = 1.0, pellets = 1 },
            ai_profile = { profile = "stalker", behavior = "melee_leap", faction = Factions.ID.HOSTILE },
        },
        justification = "Stalker: Lean agile melee predator (massMult = 0.80). Must close distance without guns (walkSpeedMult = 1.15, jumpSpeedMult = 1.10, groundAccelMult = 1.15). Equal 1.0x HP and Attack.",
    },
    -- Newtonian Thruster Flyer
    {
        id = "drone",
        displayName = "Probe",
        role = "standard",
        visualRig = "drone",
        spawnWeight = 1,
        tint = { 1.0000, 1.0000, 1.0000 },
        components = {
            body = { hpMult = 0.8, massMult = 0.7, chargeMult = 1.0, baseW = 30, baseH = 24 },
            movement = { mode = "fly", walkSpeedMult = 0.85, groundAccelMult = 1.0, fuelMult = 1.0, canCrouch = false },
            natural_attack = { style = "ranged", weaponPref = "laser", attackMult = 1.0, pellets = 1, shootCdMult = 1.0 },
            ai_profile = { profile = "drone", behavior = "flying_ranged", faction = Factions.ID.HOSTILE },
        },
        justification = "Probe: Legless Newtonian thruster flyer under full gravity with fixed fuel tank and zero jump collision cushioning. Fragile airborne chassis (hpMult = 0.80, massMult = 0.70, walkSpeedMult = 0.85). Equal 1.0x Attack.",
    },
    -- Volatile Explosive Flyer: inherits Probe (`drone`) + adds `explosive_core`!
    {
        id = "bomber_probe",
        displayName = "Bomber Probe",
        extends = "drone",
        role = "standard",
        visualRig = "bomber_probe",
        spawnWeight = 0.55,
        tint = { 1.0000, 0.3800, 0.1800 },
        components = {
            body = { hpMult = 0.65, massMult = 0.65, baseW = 28, baseH = 24 },
            movement = { walkSpeedMult = 1.05 },
            natural_attack = { style = "none", weaponPref = "none" },
            explosive_core = { blastRadiusMult = 1.0, blastDamageMult = 1.0, proximityFuse = true },
            ai_profile = { profile = "bomber_probe", behavior = "flying_bomber", rewardProfile = "bomber" },
        },
        justification = "Bomber Probe: Inherits Probe thruster bucket + adds explosive_core. Volatile chassis trades durability and mass (hpMult = 0.65, massMult = 0.65) for dive thrust (walkSpeedMult = 1.05).",
    },
    -- Armored Planet Mini-Boss: inherits Humanoid!
    {
        id = "guardian",
        displayName = "Vault Guardian",
        extends = "humanoid",
        role = "guardian",
        visualRig = "guardian",
        spawnWeight = 0,
        tint = { 1.0000, 1.0000, 1.0000 },
        components = {
            body = { hpMult = 1.25, massMult = 1.15, baseW = 34, baseH = 58 },
            movement = { walkSpeedMult = 0.85, groundAccelMult = 0.85, canCrouch = false },
            equipment = { weaponPref = "gun", pellets = 3, shootCdMult = 1.25 / 1.35 },
            boss_aura = { tier = "guardian", phaseCount = 1 },
            ai_profile = { profile = "guardian", behavior = "boss_guardian" },
        },
        justification = "Vault Guardian: Inherits Humanoid bucket + boss_aura. Armored mini-boss built for a longer duel (hpMult = 1.25, massMult = 1.15, walkSpeedMult = 0.85, groundAccelMult = 0.85).",
    },
    -- Final Omega Boss: multi-level inheritance (humanoid -> guardian -> boss)!
    {
        id = "boss",
        displayName = "The Sovereign Architect",
        extends = "guardian",
        role = "omega",
        visualRig = "boss",
        spawnWeight = 0,
        tint = { 1.0000, 1.0000, 1.0000 },
        components = {
            body = { hpMult = 1.8, massMult = 1.4, chargeMult = 1.5, baseW = 68, baseH = 112 },
            movement = { walkSpeedMult = 0.9, groundAccelMult = 0.65 },
            equipment = { weaponPref = "laser", pellets = 3, shootCdMult = 1.2 / 1.35 },
            boss_aura = { tier = "omega", phaseCount = 3 },
            ai_profile = { profile = "boss", behavior = "boss_omega" },
        },
        justification = "Sovereign Architect: Inherits Vault Guardian (humanoid -> guardian -> boss). Massive Omega boss frame (hpMult = 1.80, massMult = 1.40, chargeMult = 1.50, walkSpeedMult = 0.90, groundAccelMult = 0.65).",
    },
}

local Creatures = {}
Creatures.RAW_LIST = RAW_CREATURES
Creatures.LIST, Creatures.BY_ID = CreatureComponents.resolveAll(RAW_CREATURES)

function Creatures.get(id)
    if id == "raider" then id = "humanoid" end
    return Creatures.BY_ID[id] or Creatures.LIST[1]
end

function Creatures.getSpawnPool(allowFlying)
    local pool = {}
    for _, def in ipairs(Creatures.LIST) do
        if def.role == "standard" and (def.spawnWeight or 0) > 0 then
            local isFlying = def.tags and def.tags.canFly
            if allowFlying or (not isFlying) then
                pool[#pool + 1] = def
            end
        end
    end
    return pool
end

function Creatures.pickStandard(rng, allowFlying)
    local pool = Creatures.getSpawnPool(allowFlying)
    if #pool == 0 then pool = Creatures.getSpawnPool(true) end
    if #pool == 0 then return "humanoid" end
    local total = 0
    for _, def in ipairs(pool) do total = total + (def.spawnWeight or 1) end
    local roll = rng:next() * total
    local acc = 0
    for _, def in ipairs(pool) do
        acc = acc + (def.spawnWeight or 1)
        if roll <= acc then return def.id end
    end
    return pool[#pool].id
end

function Creatures.getBoss(isOmega)
    local targetRole = isOmega and "omega" or "guardian"
    for _, def in ipairs(Creatures.LIST) do
        if def.role == targetRole then return def end
    end
    return Creatures.BY_ID[isOmega and "boss" or "guardian"] or Creatures.LIST[1]
end

return Creatures
