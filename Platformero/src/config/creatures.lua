-- =============================================================================
-- PLATFORMERO — CREATURES REGISTRY (src/config/creatures.lua)
-- Single source of truth for all enemies & bosses (zero build step).
--
-- EQUAL-POWER CREATURE RULE:
--   1. All same-level creatures draw from identical base constants in
--      src/config/constants.lua (HP_BASE, MASS_BASE, CHARGE_BASE,
--      WEAPON_CHARGE_PER_SEC, WALK_SPEED_BASE, JUMP_SPEED_BASE).
--   2. Any multiplier ~= 1.0 MUST include a clear `justification` string.
--   3. To add a brand-new creature to the game, copy any entry in
--      Creatures.LIST, change id/displayName/multipliers/tint, and run play.bat.
-- =============================================================================

local Creatures = {}
Creatures.LIST = {
    {
        id = "raider",
        displayName = "Raider",
        role = "standard",
        creatureClass = "geared",
        visualRig = "raider",
        aiBehavior = "ranged_kite",
        weaponPref = "mixed",
        spawnWeight = 1,
        hpMult = 1,
        massMult = 1,
        chargeMult = 1,
        attackMult = 1,
        walkSpeedMult = 1.0,
        jumpSpeedMult = 1,
        groundAccelMult = 1.0,
        w = 24,
        h = 52,
        pellets = 1,
        shootCd = 1.35,
        tint = { 1.0000, 1.0000, 1.0000 },
        justification = "Raider: 1:1 humanoid peer to the Player (1.0x HP, mass, charge, gear, walk speed, jump speed, and ground acceleration).",
    },
    {
        id = "stalker",
        displayName = "Stalker",
        role = "standard",
        creatureClass = "gearless",
        visualRig = "stalker",
        aiBehavior = "melee_leap",
        weaponPref = "none",
        spawnWeight = 1,
        hpMult = 1,
        massMult = 0.8,
        chargeMult = 1,
        attackMult = 1,
        walkSpeedMult = 1.15,
        jumpSpeedMult = 1.1,
        groundAccelMult = 1.15,
        w = 34,
        h = 28,
        pellets = 1,
        shootCd = 0,
        tint = { 1.0000, 1.0000, 1.0000 },
        justification = "Stalker: Lean agile melee predator, so Mass_Mult = 0.80. Must close distance without guns, so Walk_Speed_Mult = 1.15 and Jump_Speed_Mult = 1.10. Equal 1.0x HP and Attack.",
    },
    {
        id = "drone",
        displayName = "Probe",
        role = "standard",
        creatureClass = "gearless",
        visualRig = "drone",
        aiBehavior = "flying_ranged",
        weaponPref = "laser",
        spawnWeight = 1,
        hpMult = 0.8,
        massMult = 0.7,
        chargeMult = 1,
        attackMult = 1,
        walkSpeedMult = 0.85,
        jumpSpeedMult = 0,
        groundAccelMult = 1.0,
        w = 30,
        h = 24,
        pellets = 1,
        shootCd = 1.35,
        tint = { 1.0000, 1.0000, 1.0000 },
        justification = "Probe: Legless Newtonian thruster flyer under full gravity with an independent fixed fuel tank and zero jump collision cushioning (Jump_Speed_Mult = 0). Fragile airborne chassis (HP_Mult = 0.80, Mass_Mult = 0.70, Walk_Speed_Mult = 0.85). Equal 1.0x Attack.",
    },
    {
        id = "bomber_probe",
        displayName = "Bomber Probe",
        role = "standard",
        creatureClass = "gearless",
        visualRig = "bomber_probe",
        aiBehavior = "flying_bomber",
        weaponPref = "none",
        spawnWeight = 0.55,
        hpMult = 0.65,
        massMult = 0.65,
        chargeMult = 1,
        attackMult = 1,
        walkSpeedMult = 1.05,
        jumpSpeedMult = 0,
        groundAccelMult = 1.0,
        w = 28,
        h = 24,
        pellets = 1,
        shootCd = 0,
        tint = { 1.0000, 0.3800, 0.1800 },
        justification = "Bomber Probe: Legless Newtonian thruster flyer under full gravity with independent fixed fuel tank and zero jump collision cushioning (Jump_Speed_Mult = 0). Volatile explosive chassis trades durability and mass (HP_Mult = 0.65, Mass_Mult = 0.65) for dive thrust (Walk_Speed_Mult = 1.05) and detonates via physical blast wave on death or proximity fuse.",
    },
    {
        id = "guardian",
        displayName = "Vault Guardian",
        role = "guardian",
        creatureClass = "geared",
        visualRig = "guardian",
        aiBehavior = "boss_guardian",
        weaponPref = "gun",
        spawnWeight = 0,
        hpMult = 1.25,
        massMult = 1.15,
        chargeMult = 1,
        attackMult = 1,
        walkSpeedMult = 0.85,
        jumpSpeedMult = 1,
        groundAccelMult = 0.85,
        w = 34,
        h = 58,
        pellets = 3,
        shootCd = 1.25,
        tint = { 1.0000, 1.0000, 1.0000 },
        justification = "Vault Guardian: Armored planet mini-boss built for a longer duel (HP_Mult = 1.25). Heavy armored frame resists knockback (Mass_Mult = 1.15) and moves more deliberately (Walk_Speed_Mult = 0.85).",
    },
    {
        id = "boss",
        displayName = "The Sovereign Architect",
        role = "omega",
        creatureClass = "geared",
        visualRig = "boss",
        aiBehavior = "boss_omega",
        weaponPref = "laser",
        spawnWeight = 0,
        hpMult = 1.8,
        massMult = 1.4,
        chargeMult = 1.5,
        attackMult = 1,
        walkSpeedMult = 0.9,
        jumpSpeedMult = 1,
        groundAccelMult = 0.65,
        w = 68,
        h = 112,
        pellets = 3,
        shootCd = 1.2,
        tint = { 1.0000, 1.0000, 1.0000 },
        justification = "Sovereign Architect: Final multi-phase Omega boss (HP_Mult = 1.80). Massive frame resists knockback (Mass_Mult = 1.40), oversized core sustains volleys (Charge_Mult = 1.50), slower stride (Walk_Speed_Mult = 0.90).",
    },
}

Creatures.BY_ID = {}
for _, def in ipairs(Creatures.LIST) do
    Creatures.BY_ID[def.id] = def
end

function Creatures.get(id)
    return Creatures.BY_ID[id] or Creatures.LIST[1]
end

function Creatures.getSpawnPool(allowFlying)
    local pool = {}
    for _, def in ipairs(Creatures.LIST) do
        if def.role == 'standard' and (def.spawnWeight or 0) > 0 then
            local isFlying = (def.aiBehavior == 'flying_ranged' or def.aiBehavior == 'flying_bomber')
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
    if #pool == 0 then return 'raider' end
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
    local targetRole = isOmega and 'omega' or 'guardian'
    for _, def in ipairs(Creatures.LIST) do
        if def.role == targetRole then return def end
    end
    return Creatures.BY_ID[isOmega and 'boss' or 'guardian'] or Creatures.LIST[1]
end

return Creatures
