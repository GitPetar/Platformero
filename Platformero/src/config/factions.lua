-- =============================================================================
-- FACTION SYSTEM (src/config/factions.lua — v0.23.6)
-- Central source of truth for creature & projectile allegiances.
-- Rules:
--   - Same-faction creatures NEVER collide with each other (Physics.resolvePairCollision
--     and creature-vs-creature contact checks both return 0 / pass through).
--   - Same-faction projectiles NEVER deal friendly-fire damage (pass cleanly through allies).
--   - NEUTRAL entities are non-hostile to all factions unless explicitly overridden.
-- =============================================================================

local Factions = {}

Factions.ID = {
    CORPORATE = "corporate", -- Player & Starstrider Landing-Pad Security Guards
    HOSTILE = "hostile",     -- Planet wildlife, Raiders, Drones, Vault Guardians, Omega Boss
    NEUTRAL = "neutral",     -- Non-combatant NPCs / neutral entities
}

-- Resolves an entity's or projectile's faction ID with graceful backward-compatible fallback
-- for legacy unit-test tables that only set `isPlayer`, `isGuard`, or `fromPlayer`.
function Factions.get(entity)
    if not entity then
        return nil
    end
    if entity.faction ~= nil then
        return entity.faction
    end
    if entity.isPlayer or entity.isGuard or entity.fromGuard or entity.fromPlayer == true then
        return Factions.ID.CORPORATE
    end
    if entity.fromPlayer == false then
        return Factions.ID.HOSTILE
    end
    return nil
end

function Factions.isSameFaction(entityA, entityB)
    local fa = Factions.get(entityA)
    local fb = Factions.get(entityB)
    return fa ~= nil and fb ~= nil and fa == fb
end

function Factions.isHostile(entityA, entityB)
    local fa = Factions.get(entityA)
    local fb = Factions.get(entityB)
    if fa == nil or fb == nil then
        return true
    end
    if fa == fb then
        return false
    end
    if fa == Factions.ID.NEUTRAL or fb == Factions.ID.NEUTRAL then
        return false
    end
    return true
end

-- Same-faction creatures pass through each other with zero collision impulse.
function Factions.canCollide(entityA, entityB)
    return not Factions.isSameFaction(entityA, entityB)
end

-- Same-faction projectiles and contact attacks deal zero friendly-fire damage.
function Factions.canDamage(attackerOrProj, target)
    return not Factions.isSameFaction(attackerOrProj, target)
end

return Factions
