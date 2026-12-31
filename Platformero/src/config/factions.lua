-- =============================================================================
-- FACTION SYSTEM (src/config/factions.lua — v0.29.0)
-- Central source of truth for creature, player & projectile allegiances.
-- Rules:
--   - Full-Loot PvP by default everywhere: distinct players are mutually hostile
--     (can damage, collide, and grapple) UNLESS allied via Party, Guild, or Friends.
--   - Allied players (Party / Guild / Friends) have ZERO friendly fire and ZERO
--     body collision (pass cleanly through each other).
--   - Players and Corporate Guards remain allied unless overridden later by Wanted.
--   - NEUTRAL entities are non-hostile to all factions unless explicitly overridden.
-- =============================================================================

local Factions = {}

Factions.ID = {
    CORPORATE = "corporate", -- Corporate citizens & Starstrider Landing-Pad Security Guards
    HOSTILE = "hostile",     -- Planet wildlife, Raiders, Drones, Vault Guardians, Omega Boss
    NEUTRAL = "neutral",     -- Non-combatant NPCs / neutral entities
}

-- Resolves a projectile's owner actor (or returns the entity itself).
function Factions.resolveActor(entity)
    if not entity then
        return nil
    end
    if entity.owner then
        return entity.owner
    end
    return entity
end

-- Returns true iff both resolved actors are players who share an alliance
-- (same player, Party, Guild, or Friends list).
function Factions.arePlayersAllied(entityA, entityB)
    local a = Factions.resolveActor(entityA)
    local b = Factions.resolveActor(entityB)
    if not a or not b or not a.isPlayer or not b.isPlayer then
        return false
    end
    if a == b then
        return true
    end
    if a.playerId and b.playerId and a.playerId == b.playerId then
        return true
    end
    if a.partyId and b.partyId and a.partyId == b.partyId then
        return true
    end
    if a.guildId and b.guildId and a.guildId == b.guildId then
        return true
    end
    if a.friends and b.playerId and a.friends[b.playerId] then
        return true
    end
    if b.friends and a.playerId and b.friends[a.playerId] then
        return true
    end
    return false
end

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
    local a = Factions.resolveActor(entityA)
    local b = Factions.resolveActor(entityB)
    if a and b and a.isPlayer and b.isPlayer then
        return Factions.arePlayersAllied(a, b)
    end
    local fa = Factions.get(entityA)
    local fb = Factions.get(entityB)
    return fa ~= nil and fb ~= nil and fa == fb
end

function Factions.isHostile(entityA, entityB)
    local a = Factions.resolveActor(entityA)
    local b = Factions.resolveActor(entityB)
    if a and b and a.isPlayer and b.isPlayer then
        return not Factions.arePlayersAllied(a, b)
    end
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

-- Same-faction / allied creatures pass through each other with zero collision impulse.
function Factions.canCollide(entityA, entityB)
    return not Factions.isSameFaction(entityA, entityB)
end

-- Same-faction / allied projectiles and contact attacks deal zero friendly-fire damage.
function Factions.canDamage(attackerOrProj, target)
    return not Factions.isSameFaction(attackerOrProj, target)
end

-- Grapple targeting mode hook ("hostile" default, future toggle for "allies" or "any").
function Factions.canGrappleTarget(shooter, target)
    if not shooter or not target or shooter == target then
        return false
    end
    local mode = shooter.grappleTargetMode or "hostile"
    if mode == "any" then
        return true
    elseif mode == "allies" then
        return Factions.isSameFaction(shooter, target)
    end
    return Factions.canDamage(shooter, target)
end

return Factions
