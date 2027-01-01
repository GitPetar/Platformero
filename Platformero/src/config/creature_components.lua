-- =============================================================================
-- PLATFORMERO — COMPOSABLE CREATURE COMPONENT & BUCKET ENGINE (v0.31.0)
-- Pure-Lua Minecraft-Bedrock-style building blocks for ALL creatures:
--   - Components live in named schemas with shared defaults and optional
--     mutually-exclusive `slot` tags (e.g. `equipment` vs `natural_attack`).
--   - Creatures can inherit from any other creature bucket via `extends`
--     (arbitrary depth), strip inherited components via `remove = { ... }`,
--     and add/tune components via `components = { ... }`.
--   - BUILD-TIME VALIDATION on startup:
--       1. Circular inheritance detection (A -> B -> A fails loudly).
--       2. Unknown parent or unknown component name detection.
--       3. Mutually-exclusive slot conflict detection.
--       4. Multiplier-only numeric override guard (preserves Equal-Power rule).
--   - Auto-derives capability `tags` (canWalk, canJump, canFly, canCrouch, ...)
--     and backward-compatible flat fields so Physics, AI, and Neural Lab adapt
--     automatically to brand-new component combinations.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")

local CreatureComponents = {}

-- Canonical component schemas.
-- `slot` ~= nil means at most ONE component with that slot may exist on a creature.
-- Numeric overrides in creature definitions MUST end with "Mult" (multiplier-only rule).
CreatureComponents.SCHEMAS = {
    body = {
        slot = "body",
        defaults = {
            hpMult = 1.0,
            massMult = 1.0,
            chargeMult = 1.0,
            sizeMult = 1.0,
            baseW = 24,
            baseH = 52,
        },
        structuralKeys = { baseW = true, baseH = true },
    },
    movement = {
        slot = "movement",
        defaults = {
            mode = "walk", -- "walk" | "fly"
            walkSpeedMult = 1.0,
            jumpSpeedMult = 1.0,
            groundAccelMult = 1.0,
            fuelMult = 1.0,
            canCrouch = true,
            brainId = false, -- optional override; false = auto ("loco_walk" | "loco_fly")
        },
        structuralKeys = { mode = true, canCrouch = true, brainId = true },
    },
    equipment = {
        slot = "loadout",
        defaults = {
            weaponPref = "mixed",
            allowArmor = true,
            allowGrapple = false,
            allowPack = false,
            pellets = 1,
            shootCdMult = 1.0,
            brainId = false, -- optional override; false = auto ("combat_ranged")
        },
        structuralKeys = { weaponPref = true, allowArmor = true, allowGrapple = true, allowPack = true, pellets = true, brainId = true },
    },
    natural_attack = {
        slot = "loadout",
        defaults = {
            style = "melee", -- "melee" | "ranged" | "none"
            weaponPref = "none",
            attackMult = 1.0,
            pellets = 1,
            shootCdMult = 1.0,
            brainId = false, -- optional override; false = auto by style
        },
        structuralKeys = { style = true, weaponPref = true, pellets = true, brainId = true },
    },
    explosive_core = {
        slot = nil, -- additive
        defaults = {
            blastRadiusMult = 1.0,
            blastDamageMult = 1.0,
            proximityFuse = true,
            brainId = false, -- optional override; false = auto ("combat_bomber")
        },
        structuralKeys = { proximityFuse = true, brainId = true },
    },
    post_regeneration = {
        slot = nil, -- additive
        defaults = {
            hpPerSecMult = 1.0,
            outOfCombatDelayMult = 1.0,
            postRadiusMult = 1.0,
        },
        structuralKeys = {},
    },
    ai_profile = {
        slot = "controller",
        defaults = {
            profile = "raider",
            behavior = "ranged_kite",
            faction = Factions.ID.HOSTILE,
            leashRangeMult = 1.0,
            rewardProfile = "standard", -- "standard" | "guard" | "bomber"
            brainOverrides = false, -- optional { loco = "...", combat = "..." }
        },
        structuralKeys = { profile = true, behavior = true, faction = true, rewardProfile = true, brainOverrides = true },
    },
    boss_aura = {
        slot = nil, -- additive
        defaults = {
            tier = "guardian", -- "guardian" | "omega"
            phaseCount = 1,
        },
        structuralKeys = { tier = true, phaseCount = true },
    },
}

local function shallowCopy(tbl)
    local out = {}
    for k, v in pairs(tbl) do
        if type(v) == "table" then
            local sub = {}
            for sk, sv in pairs(v) do sub[sk] = sv end
            out[k] = sub
        else
            out[k] = v
        end
    end
    return out
end

local function isMultKey(key)
    return type(key) == "string" and key:sub(-4) == "Mult"
end

-- Validates a single component override table against its schema:
-- rejects unknown fields and rejects flat numeric overrides on non-*Mult keys.
local function validateComponentPatch(creatureId, compName, patch)
    local schema = CreatureComponents.SCHEMAS[compName]
    assert(schema ~= nil, string.format("[CreatureComponents] Creature '%s' references unknown component '%s'", tostring(creatureId), tostring(compName)))
    if patch == true then return end
    assert(type(patch) == "table", string.format("[CreatureComponents] Component '%s' on '%s' must be a table or true", compName, tostring(creatureId)))

    for k, v in pairs(patch) do
        assert(schema.defaults[k] ~= nil,
            string.format("[CreatureComponents] Unknown field '%s.%s' on creature '%s'", compName, tostring(k), tostring(creatureId)))
        if type(v) == "number" and not isMultKey(k) and not schema.structuralKeys[k] then
            error(string.format("[CreatureComponents] Flat numeric override '%s.%s' on '%s' is forbidden; use a *Mult multiplier instead",
                compName, tostring(k), tostring(creatureId)))
        end
    end
end

-- Validates that no two components on the resolved creature occupy the same exclusive slot.
local function validateExclusiveSlots(creatureId, comps)
    local seenSlots = {}
    for compName, _ in pairs(comps) do
        local schema = CreatureComponents.SCHEMAS[compName]
        if schema and schema.slot then
            if seenSlots[schema.slot] then
                error(string.format("[CreatureComponents] Mutually exclusive slot '%s' conflict on creature '%s': '%s' vs '%s' (use `remove = { '%s' }` when inheriting)",
                    schema.slot, tostring(creatureId), seenSlots[schema.slot], compName, seenSlots[schema.slot]))
            end
            seenSlots[schema.slot] = compName
        end
    end
end

-- Derives capability tags and flat compatibility fields from the resolved component map.
local function deriveCreatureFields(def)
    local c = def.components
    local body = c.body or CreatureComponents.SCHEMAS.body.defaults
    local move = c.movement or CreatureComponents.SCHEMAS.movement.defaults
    local equip = c.equipment
    local nat = c.natural_attack
    local ai = c.ai_profile or CreatureComponents.SCHEMAS.ai_profile.defaults
    local boss = c.boss_aura

    local isFlying = (move.mode == "fly")
    local isGeared = (equip ~= nil)
    local isBoss = (boss ~= nil)
    local isOmega = (boss ~= nil and boss.tier == "omega")

    local sizeMult = body.sizeMult or 1.0
    def.w = math.floor((body.baseW or 24) * sizeMult + 0.5)
    def.h = math.floor((body.baseH or 52) * sizeMult + 0.5)

    def.hpMult = body.hpMult or 1.0
    def.massMult = body.massMult or 1.0
    def.chargeMult = body.chargeMult or 1.0
    def.walkSpeedMult = move.walkSpeedMult or 1.0
    def.jumpSpeedMult = isFlying and 0 or (move.jumpSpeedMult or 1.0)
    def.groundAccelMult = move.groundAccelMult or 1.0
    def.fuelMult = move.fuelMult or 1.0

    def.creatureClass = isGeared and "geared" or "gearless"
    def.attackMult = (nat and nat.attackMult) or 1.0
    def.weaponPref = (equip and equip.weaponPref) or (nat and nat.weaponPref) or "none"
    def.pellets = (equip and equip.pellets) or (nat and nat.pellets) or 1

    local baseShootCd = 0
    if isGeared then
        baseShootCd = 1.35 * (equip.shootCdMult or 1.0)
    elseif nat and nat.style == "ranged" then
        baseShootCd = 1.35 * (nat.shootCdMult or 1.0)
    end
    def.shootCd = def.shootCd ~= nil and def.shootCd or baseShootCd

    def.aiProfile = ai.profile or def.id
    def.aiBehavior = ai.behavior or (isFlying and "flying_ranged" or "ranged_kite")
    def.faction = def.faction or ai.faction or Factions.ID.HOSTILE
    def.leashRangeMult = ai.leashRangeMult or 1.0

    local canJump = (not isFlying) and ((move.jumpSpeedMult or 1.0) > 0)
    local overrides = (type(ai.brainOverrides) == "table") and ai.brainOverrides or nil
    local locoId = (overrides and overrides.loco)
        or (move.brainId and move.brainId ~= false and move.brainId)
        or (isFlying and "loco_fly" or "loco_walk")
    local combatId = nil
    if overrides and overrides.combat ~= nil then
        combatId = overrides.combat or nil
    elseif c.explosive_core then
        combatId = (c.explosive_core.brainId and c.explosive_core.brainId ~= false and c.explosive_core.brainId) or "combat_bomber"
    elseif equip then
        combatId = (equip.brainId and equip.brainId ~= false and equip.brainId) or "combat_ranged"
    elseif nat and nat.style == "melee" then
        combatId = (nat.brainId and nat.brainId ~= false and nat.brainId) or "combat_melee"
    elseif nat and nat.style == "ranged" then
        combatId = (nat.brainId and nat.brainId ~= false and nat.brainId) or "combat_ranged"
    end
    def.brains = {
        loco = locoId,
        combat = combatId,
        rewardProfile = ai.rewardProfile or "standard",
    }

    def.tags = {
        humanoid = isGeared,
        canWalk = not isFlying,
        canJump = canJump,
        canFly = isFlying,
        canCrouch = (not isFlying) and (move.canCrouch == true) and (not isBoss),
        isBoss = isBoss,
        isOmega = isOmega,
        hasExplosiveCore = (c.explosive_core ~= nil),
        hasPostRegen = (c.post_regeneration ~= nil),
        hasCombatBrain = (combatId ~= nil),
    }

    return def
end

-- Resolves an entire creature list with multi-level `extends`, `remove`, and multiplier overrides.
function CreatureComponents.resolveAll(rawList)
    local rawById = {}
    for _, raw in ipairs(rawList) do
        assert(raw.id ~= nil, "[CreatureComponents] Every creature definition must have an `id`")
        assert(rawById[raw.id] == nil, "[CreatureComponents] Duplicate creature id: " .. tostring(raw.id))
        rawById[raw.id] = raw
    end

    local resolvedById = {}
    local visiting = {}

    local function resolveOne(id)
        if resolvedById[id] then return resolvedById[id] end
        assert(not visiting[id], "[CreatureComponents] Circular bucket inheritance detected involving '" .. tostring(id) .. "'")
        local raw = rawById[id]
        assert(raw ~= nil, "[CreatureComponents] Unknown parent bucket in `extends`: '" .. tostring(id) .. "'")

        visiting[id] = true

        local comps = {}
        local parentDef = nil
        if raw.extends then
            parentDef = resolveOne(raw.extends)
            for compName, compData in pairs(parentDef.components) do
                comps[compName] = shallowCopy(compData)
            end
        end

        -- 1. Strip explicitly removed components
        if raw.remove then
            for _, compName in ipairs(raw.remove) do
                comps[compName] = nil
            end
        end

        -- 2. Apply added / overridden components (merging onto inherited or schema defaults)
        for compName, patch in pairs(raw.components or {}) do
            validateComponentPatch(id, compName, patch)
            local schema = CreatureComponents.SCHEMAS[compName]
            local base = comps[compName] or shallowCopy(schema.defaults)
            if type(patch) == "table" then
                for k, v in pairs(patch) do
                    base[k] = v
                end
            end
            comps[compName] = base
        end

        -- 3. Validate mutually exclusive slots at build/load time
        validateExclusiveSlots(id, comps)

        -- 4. Assemble resolved creature definition
        local def = {}
        if parentDef then
            def.visualRig = parentDef.visualRig
            def.tint = parentDef.tint and shallowCopy(parentDef.tint) or { 1, 1, 1 }
            def.role = parentDef.role
        end
        for k, v in pairs(raw) do
            if k ~= "components" and k ~= "remove" then
                def[k] = v
            end
        end
        def.components = comps
        def.visualRig = raw.visualRig or def.visualRig or def.id
        def.tint = raw.tint or def.tint or { 1, 1, 1 }
        def.role = raw.role or def.role or "standard"
        def.spawnWeight = (raw.spawnWeight ~= nil) and raw.spawnWeight or 0
        deriveCreatureFields(def)

        visiting[id] = nil
        resolvedById[id] = def
        return def
    end

    local resolvedList = {}
    for _, raw in ipairs(rawList) do
        resolvedList[#resolvedList + 1] = resolveOne(raw.id)
    end
    return resolvedList, resolvedById
end

-- Runtime helper: builds a validated one-off variant from any resolved base definition.
function CreatureComponents.createVariant(baseDef, spec)
    assert(baseDef and baseDef.components, "[CreatureComponents] createVariant requires a resolved baseDef")
    spec = spec or {}
    local id = spec.id or (baseDef.id .. "_variant")
    local comps = {}
    for compName, compData in pairs(baseDef.components) do
        comps[compName] = shallowCopy(compData)
    end
    if spec.remove then
        for _, compName in ipairs(spec.remove) do
            comps[compName] = nil
        end
    end
    for compName, patch in pairs(spec.components or {}) do
        validateComponentPatch(id, compName, patch)
        local schema = CreatureComponents.SCHEMAS[compName]
        local base = comps[compName] or shallowCopy(schema.defaults)
        if type(patch) == "table" then
            for k, v in pairs(patch) do base[k] = v end
        end
        comps[compName] = base
    end
    validateExclusiveSlots(id, comps)

    local def = shallowCopy(baseDef)
    for k, v in pairs(spec) do
        if k ~= "components" and k ~= "remove" then
            def[k] = v
        end
    end
    def.id = id
    def.components = comps
    return deriveCreatureFields(def)
end

-- Runtime per-frame component tick (called from Creature:tickTimers).
function CreatureComponents.tick(creature, dt)
    local comps = creature and creature.components
    if not comps or dt <= 0 or (creature.hp or 0) <= 0 then
        if creature then creature._isPostRegenerating = false end
        return
    end

    -- 1. post_regeneration: heals over time when standing near designated leashPost and out of combat.
    local postRegen = comps.post_regeneration
    if postRegen and creature.leashPost and (creature.hp or 0) < (creature.maxHP or 0) then
        local delay = Constants.POST_REGEN_COMBAT_DELAY * (postRegen.outOfCombatDelayMult or 1.0)
        local radius = Constants.POST_REGEN_RADIUS * (postRegen.postRadiusMult or 1.0)
        local dx = (creature.x or 0) - (creature.leashPost.x or 0)
        local dy = (creature.y or 0) - (creature.leashPost.y or 0)
        local nearPost = (dx * dx + dy * dy) <= (radius * radius)
        local outOfCombat = (creature._sinceDamageTimer or 999) >= delay

        if nearPost and outOfCombat then
            local rate = (creature.maxHP or Constants.HP_BASE) * Constants.POST_REGEN_HP_FRAC_PER_SEC * (postRegen.hpPerSecMult or 1.0)
            creature.hp = math.min(creature.maxHP, creature.hp + rate * dt)
            creature._isPostRegenerating = true
        else
            creature._isPostRegenerating = false
        end
    else
        creature._isPostRegenerating = false
    end
end

return CreatureComponents
