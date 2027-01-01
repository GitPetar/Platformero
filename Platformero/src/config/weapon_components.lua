-- =============================================================================
-- PLATFORMERO — COMPOSABLE WEAPON COMPONENT & BUCKET ENGINE (v0.32.0)
-- Mirrors src/config/creature_components.lua for the ranged weapon arsenal:
--   - 12 orthogonal components across exclusive slots (`delivery`, `trigger`,
--     `payload`) plus stackable flight/utility modifiers (`zero_g`, `bounce`,
--     `fuse`, `thruster`, `homing`, `sticky`).
--   - Regular Gun (`gun` = projectile + cyclic + kinetic_impact) is the 1.0x
--     baseline; every utility component declares explicit stacked tradeoffs
--     (`weaponMassMult`, `rateMult`, `windupDelta`, `dragMult`, `projMassMult`,
--     `propellantTax`, `guidanceTax`, `bulkDelta`, `blastRadiusMult`).
--   - Multi-level bucket inheritance (`extends` / `remove` / `components`),
--     *Mult multiplier-only numeric override validation, dependency & conflict
--     guards, and runtime `createVariant` support.
-- =============================================================================

local Constants = require("src.config.constants")

local WeaponComponents = {}

-- Canonical component schemas.
-- Numeric overrides in weapon definitions MUST end with "Mult" unless listed in `structuralKeys`.
WeaponComponents.SCHEMAS = {
    -- ---- Delivery (mutually exclusive) ----
    projectile = {
        slot = "delivery",
        requires = nil,
        conflicts = nil,
        defaults = {
            projMassMult = 1.0,
            dragMult = 1.0,
            spreadMult = 1.0,
            gravityScale = 1.0,
            pellets = 1,
            pierce = false,
            projectileType = "ballistic",
        },
        structuralKeys = { gravityScale = true, pellets = true, pierce = true, projectileType = true },
    },
    beam = {
        slot = "delivery",
        requires = nil,
        conflicts = { "thruster", "homing", "bounce", "sticky", "fuse", "explosive", "zero_g", "kinetic_impact" },
        defaults = {
            attenMult = 1.0,
            efficiencyMult = 1.0,
            chargeMult = Constants.LASER_BEAM_CHARGE_MULT,
            windupMult = 1.0,
            maxRangeMult = 1.0,
            projectileType = "beam",
        },
        structuralKeys = { projectileType = true },
    },

    -- ---- Trigger / Fire Cycle (mutually exclusive) ----
    cyclic = {
        slot = "trigger",
        requires = { "projectile" },
        conflicts = nil,
        defaults = {
            rateMult = 1.0,
            windupFraction = Constants.WEAPON_WINDUP_FRACTION,
            recoveryFraction = Constants.WEAPON_RECOVERY_FRACTION,
        },
        structuralKeys = { windupFraction = true, recoveryFraction = true },
    },
    warmup_continuous = {
        slot = "trigger",
        requires = { "beam" },
        conflicts = nil,
        defaults = {
            windupMult = 1.0,
            restartChargeRatio = Constants.LASER_BEAM_RESTART_CHARGE_RATIO,
        },
        structuralKeys = { restartChargeRatio = true },
    },

    -- ---- Payload (mutually exclusive) ----
    kinetic_impact = {
        slot = "payload",
        requires = { "projectile" },
        conflicts = nil,
        defaults = {
            damageMult = 1.0,
        },
        structuralKeys = {},
    },
    explosive = {
        slot = "payload",
        requires = { "projectile" },
        conflicts = nil,
        defaults = {
            radiusMult = 1.0,
            detonateOnSolid = true,
            detonateOnCreature = true,
            shootable = true,
            rateMult = 1.25,
            projMassMult = 1.26,
            bulkDelta = 1,
            weaponMassMult = 1.0,
        },
        structuralKeys = { detonateOnSolid = true, detonateOnCreature = true, shootable = true, bulkDelta = true },
    },

    -- ---- Stackable Flight & Utility Modifiers ----
    zero_g = {
        slot = nil,
        requires = { "projectile" },
        conflicts = { "sticky" },
        defaults = {
            dragMult = Constants.LASER_DRAG_COEFF / Constants.BALLISTIC_DRAG_COEFF,
            projMassMult = Constants.LASER_MASS / Constants.BALLISTIC_MASS,
            spreadMult = 0.50,
            weaponMassMult = 1.05,
            projectileType = "energy",
        },
        structuralKeys = { projectileType = true },
    },
    bounce = {
        slot = nil,
        requires = { "projectile" },
        conflicts = { "sticky" },
        defaults = {
            bouncesMult = 1.0,
            restitutionBase = 0.70,
            restitutionStep = 0.03,
            dragMult = Constants.RICOCHET_DRAG_COEFF / Constants.BALLISTIC_DRAG_COEFF,
            projMassMult = Constants.RICOCHET_MASS / Constants.BALLISTIC_MASS,
            spreadMult = 2 / 3,
            rateMult = 1.05,
            weaponMassMult = 1.08,
            rollMassScale = true,
        },
        structuralKeys = { restitutionBase = true, restitutionStep = true, rollMassScale = true },
    },
    fuse = {
        slot = nil,
        requires = { "projectile", "explosive" },
        conflicts = { "sticky" },
        defaults = {
            fuseMult = 1.0,
            rateMult = 1.08,
            weaponMassMult = 1.05,
        },
        structuralKeys = {},
    },
    thruster = {
        slot = nil,
        requires = { "projectile" },
        conflicts = { "sticky" },
        defaults = {
            accelMult = 1.0,
            fuelMult = 1.0,
            launchShare = Constants.ROCKET_LAUNCH_ENERGY_SHARE,
            gyroLiftRatio = Constants.ROCKET_GYRO_LIFT_RATIO,
            propellantTax = Constants.ROCKET_BASE_PROPELLANT_SHARE,
            propellantRollStep = 0.02,
            accelSpeedScaling = true,
            zeroG = true,
            zeroDrag = true,
            spreadMult = 0.008 / 0.03,
            rateMult = 1.20,
            windupDelta = 0.05,
            weaponMassMult = 1.12,
        },
        structuralKeys = {
            launchShare = true,
            gyroLiftRatio = true,
            propellantTax = true,
            propellantRollStep = true,
            accelSpeedScaling = true,
            zeroG = true,
            zeroDrag = true,
            windupDelta = true,
        },
    },
    homing = {
        slot = nil,
        requires = { "projectile", "thruster" },
        conflicts = { "sticky" },
        defaults = {
            turnAccelMult = 1.0,
            armDelayMult = 1.0,
            lockRangeMult = 1.0,
            guidanceTax = 0.08,
            propellantRollStep = 0.03,
            rateMult = 1.08,
            windupDelta = 0.08,
            blastRadiusMult = 0.85,
            weaponMassMult = 1.10,
        },
        structuralKeys = { guidanceTax = true, propellantRollStep = true, windupDelta = true },
    },
    sticky = {
        slot = nil,
        requires = { "projectile", "explosive" },
        conflicts = { "bounce", "thruster", "homing", "fuse", "zero_g" },
        defaults = {
            armDelayMult = 1.0,
            triggerRadiusMult = 1.0,
            maxActive = Constants.MINE_MAX_ACTIVE_PER_OWNER,
            lifetimeMult = 1.0,
            dragMult = Constants.GRENADE_DRAG_COEFF / Constants.BALLISTIC_DRAG_COEFF,
            projMassMult = Constants.MINE_MASS / Constants.BALLISTIC_MASS,
            spreadMult = 2 / 3,
            rateMult = 1.12,
            weaponMassMult = 1.06,
        },
        structuralKeys = { maxActive = true },
    },
}

local function shallowCopy(tbl)
    if type(tbl) ~= "table" then return tbl end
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

function WeaponComponents.cloneComponents(comps)
    if type(comps) ~= "table" then return nil end
    local out = {}
    for name, data in pairs(comps) do
        out[name] = shallowCopy(data)
    end
    return out
end

function WeaponComponents.cloneTags(tags)
    if type(tags) ~= "table" then return nil end
    return shallowCopy(tags)
end

local function validateComponentPatch(weaponSub, compName, patch)
    local schema = WeaponComponents.SCHEMAS[compName]
    assert(schema ~= nil, string.format("[WeaponComponents] Weapon '%s' references unknown component '%s'", tostring(weaponSub), tostring(compName)))
    if patch == true then return end
    assert(type(patch) == "table", string.format("[WeaponComponents] Component '%s' on '%s' must be a table or true", compName, tostring(weaponSub)))

    for k, v in pairs(patch) do
        assert(schema.defaults[k] ~= nil,
            string.format("[WeaponComponents] Unknown field '%s.%s' on weapon '%s'", compName, tostring(k), tostring(weaponSub)))
        if type(v) == "number" and not isMultKey(k) and not schema.structuralKeys[k] then
            error(string.format("[WeaponComponents] Flat numeric override '%s.%s' on '%s' is forbidden; use a *Mult multiplier instead",
                compName, tostring(k), tostring(weaponSub)))
        end
    end
end

local function validateExclusiveSlots(weaponSub, comps)
    local seenSlots = {}
    for compName, _ in pairs(comps) do
        local schema = WeaponComponents.SCHEMAS[compName]
        if schema and schema.slot then
            if seenSlots[schema.slot] then
                error(string.format("[WeaponComponents] Mutually exclusive slot '%s' conflict on weapon '%s': '%s' vs '%s' (use `remove = { '%s' }` when inheriting)",
                    schema.slot, tostring(weaponSub), seenSlots[schema.slot], compName, seenSlots[schema.slot]))
            end
            seenSlots[schema.slot] = compName
        end
    end
    assert(seenSlots.delivery ~= nil, string.format("[WeaponComponents] Weapon '%s' must have a 'delivery' component ('projectile' or 'beam')", tostring(weaponSub)))
    assert(seenSlots.trigger ~= nil, string.format("[WeaponComponents] Weapon '%s' must have a 'trigger' component ('cyclic' or 'warmup_continuous')", tostring(weaponSub)))
end

local function validateDependenciesAndConflicts(weaponSub, comps)
    for compName, _ in pairs(comps) do
        local schema = WeaponComponents.SCHEMAS[compName]
        if schema then
            if schema.requires then
                for _, reqName in ipairs(schema.requires) do
                    assert(comps[reqName] ~= nil,
                        string.format("[WeaponComponents] Component '%s' on weapon '%s' requires '%s'", compName, tostring(weaponSub), reqName))
                end
            end
            if schema.conflicts then
                for _, badName in ipairs(schema.conflicts) do
                    assert(comps[badName] == nil,
                        string.format("[WeaponComponents] Component '%s' conflicts with '%s' on weapon '%s'", compName, badName, tostring(weaponSub)))
                end
            end
        end
    end
end

-- Computes stacked physical tradeoffs and flat compatibility fields from the resolved component map.
local function deriveWeaponFields(def)
    local c = def.components
    local isBeam = (c.beam ~= nil)

    def.pen = def.pen or Constants.PENETRATION_BASE
    def.linearDrag = 0

    if isBeam then
        local bm = c.beam
        local tr = c.warmup_continuous or WeaponComponents.SCHEMAS.warmup_continuous.defaults
        def.continuous = true
        def.explosive = false
        def.bouncesAllSolids = false
        def.projectileType = def.projectileType or bm.projectileType or "beam"
        def.bulk = 2
        def.projMass = 0
        def.rate = 0
        def.pellets = 1
        def.spread = 0
        def.pierce = false
        def.blast = 0
        def.gravityScale = 0.0
        def.drag = 0
        def.beamWindup = Constants.LASER_BEAM_WINDUP * (tr.windupMult or 1.0)
        def.beamAttenBase = Constants.LASER_BEAM_ATTENUATION * (bm.attenMult or 1.0)
        def.beamChargeMult = bm.chargeMult or Constants.LASER_BEAM_CHARGE_MULT
        def.beamEfficiency = Constants.LASER_BEAM_EFFICIENCY * (bm.efficiencyMult or 1.0)
        def.beamMaxRange = Constants.LASER_BEAM_MAX_RANGE * (bm.maxRangeMult or 1.0)
        def.restartChargeRatio = tr.restartChargeRatio or Constants.LASER_BEAM_RESTART_CHARGE_RATIO
        def.windupFraction = Constants.WEAPON_WINDUP_FRACTION
        def.recoveryFraction = Constants.WEAPON_RECOVERY_FRACTION
        def.tradeoffMassMult = 1.0
        def.propellantBaseTax = 0
        def.payloadShareBase = 1.0
        def.detonateOnSolid = false
        def.detonateOnCreature = false
        def.shootable = false
        def.accelRocket = false
        def.weaponTags = {
            isBeam = true,
            isContinuous = true,
            isZeroG = true,
            isExplosive = false,
            hasThruster = false,
            isAccelRocket = false,
            isHoming = false,
            hasBounce = false,
            hasFuse = false,
            isSticky = false,
            isKinetic = false,
        }
        return def
    end

    local pr = c.projectile
    local cy = c.cyclic
    local ex = c.explosive
    local zg = c.zero_g
    local bn = c.bounce
    local fu = c.fuse
    local th = c.thruster
    local hm = c.homing
    local st = c.sticky

    def.continuous = false
    def.explosive = (ex ~= nil)
    def.bouncesAllSolids = (bn ~= nil)
    def.pellets = math.max(1, pr.pellets or 1)
    def.pierce = (pr.pierce == true)

    -- Bulk & carry mass tradeoff (Gun = bulk 2, 1.0x)
    def.bulk = 2 + (ex and (ex.bulkDelta or 1) or 0)
    def.tradeoffMassMult =
        (ex and (ex.weaponMassMult or 1.0) or 1.0)
        * (zg and (zg.weaponMassMult or 1.0) or 1.0)
        * (bn and (bn.weaponMassMult or 1.0) or 1.0)
        * (fu and (fu.weaponMassMult or 1.0) or 1.0)
        * (th and (th.weaponMassMult or 1.0) or 1.0)
        * (hm and (hm.weaponMassMult or 1.0) or 1.0)
        * (st and (st.weaponMassMult or 1.0) or 1.0)

    -- Cycle rate tradeoff (Gun = 1.0s)
    def.rate = Constants.TARGET_HIT_INTERVAL
        * (cy.rateMult or 1.0)
        * (ex and (ex.rateMult or 1.0) or 1.0)
        * (bn and (bn.rateMult or 1.0) or 1.0)
        * (fu and (fu.rateMult or 1.0) or 1.0)
        * (th and (th.rateMult or 1.0) or 1.0)
        * (hm and (hm.rateMult or 1.0) or 1.0)
        * (st and (st.rateMult or 1.0) or 1.0)

    -- Pre-shot windup tradeoff (Gun = 0.50; thruster +0.05, homing +0.08)
    local windupDelta = (th and (th.windupDelta or 0) or 0) + (hm and (hm.windupDelta or 0) or 0)
    local wuFrac = math.max(0.10, math.min(0.85, (cy.windupFraction or Constants.WEAPON_WINDUP_FRACTION) + windupDelta))
    def.windupFraction = wuFrac
    def.recoveryFraction = 1.0 - wuFrac

    -- Gravity & Drag
    local isZeroG = (zg ~= nil) or (th ~= nil and th.zeroG == true)
    def.gravityScale = isZeroG and 0.0 or (pr.gravityScale or 1.0)
    if th and th.zeroDrag then
        def.drag = 0
    else
        def.drag = Constants.BALLISTIC_DRAG_COEFF
            * (pr.dragMult or 1.0)
            * (zg and (zg.dragMult or 1.0) or 1.0)
            * (bn and (bn.dragMult or 1.0) or 1.0)
            * (st and (st.dragMult or 1.0) or 1.0)
    end

    -- Projectile mass
    def.projMass = Constants.BALLISTIC_MASS
        * (pr.projMassMult or 1.0)
        * (ex and (ex.projMassMult or 1.0) or 1.0)
        * (zg and (zg.projMassMult or 1.0) or 1.0)
        * (bn and (bn.projMassMult or 1.0) or 1.0)
        * (st and (st.projMassMult or 1.0) or 1.0)

    -- Spread
    def.spread = 0.03
        * (pr.spreadMult or 1.0)
        * (zg and (zg.spreadMult or 1.0) or 1.0)
        * (bn and (bn.spreadMult or 1.0) or 1.0)
        * (th and (th.spreadMult or 1.0) or 1.0)
        * (st and (st.spreadMult or 1.0) or 1.0)

    -- Energy share tax (propellant + guidance)
    local rawTax = (th and (th.propellantTax or 0) or 0) + (hm and (hm.guidanceTax or 0) or 0)
    def.propellantBaseTax = math.max(0, math.min(0.60, rawTax))
    def.payloadShareBase = 1.0 - def.propellantBaseTax

    -- Explosive payload defaults
    if ex then
        def.blast = Constants.BLAST_BASE_RADIUS
            * (ex.radiusMult or 1.0)
            * (hm and (hm.blastRadiusMult or 1.0) or 1.0)
        def.detonateOnSolid = (ex.detonateOnSolid ~= false)
        def.detonateOnCreature = (ex.detonateOnCreature ~= false)
        def.shootable = (ex.shootable ~= false)
    else
        def.blast = 0
        def.detonateOnSolid = false
        def.detonateOnCreature = false
        def.shootable = false
    end

    def.accelRocket = (th ~= nil and th.accelSpeedScaling == true)

    -- Infer projectileType cleanly when not explicitly pinned
    if not def.projectileType then
        if st then def.projectileType = "mine"
        elseif hm then def.projectileType = "homing"
        elseif th then def.projectileType = "rocket"
        elseif fu then def.projectileType = "grenade"
        elseif bn then def.projectileType = "ricochet"
        elseif zg then def.projectileType = zg.projectileType or "energy"
        else def.projectileType = pr.projectileType or "ballistic"
        end
    end

    def.weaponTags = {
        isBeam = false,
        isContinuous = false,
        isZeroG = isZeroG,
        isExplosive = (ex ~= nil),
        hasThruster = (th ~= nil),
        isAccelRocket = def.accelRocket,
        isHoming = (hm ~= nil),
        hasBounce = (bn ~= nil),
        hasFuse = (fu ~= nil),
        isSticky = (st ~= nil),
        isKinetic = (c.kinetic_impact ~= nil),
    }

    return def
end

local function buildResolvedWeapon(subId, raw, parentDef)
    local comps = {}
    if parentDef and parentDef.components then
        for compName, compData in pairs(parentDef.components) do
            comps[compName] = shallowCopy(compData)
        end
    end

    if raw.remove then
        for _, compName in ipairs(raw.remove) do
            comps[compName] = nil
        end
    end

    for compName, patch in pairs(raw.components or {}) do
        validateComponentPatch(subId, compName, patch)
        local schema = WeaponComponents.SCHEMAS[compName]
        local base = comps[compName] or shallowCopy(schema.defaults)
        if type(patch) == "table" then
            for k, v in pairs(patch) do
                base[k] = v
            end
        end
        comps[compName] = base
    end

    validateExclusiveSlots(subId, comps)
    validateDependenciesAndConflicts(subId, comps)

    local def = {
        sub = subId,
        name = raw.name or (parentDef and parentDef.name) or subId,
        projectileType = raw.projectileType,
        pen = raw.pen or (parentDef and parentDef.pen) or Constants.PENETRATION_BASE,
        components = comps,
        extends = raw.extends,
    }
    return deriveWeaponFields(def)
end

-- Resolves an ordered list of raw weapon definitions with multi-level `extends`, `remove`, and *Mult validation.
function WeaponComponents.resolveAll(rawList)
    local rawBySub = {}
    for _, raw in ipairs(rawList) do
        assert(raw.sub ~= nil, "[WeaponComponents] Every weapon definition must have a `sub` id")
        assert(rawBySub[raw.sub] == nil, "[WeaponComponents] Duplicate weapon sub: " .. tostring(raw.sub))
        rawBySub[raw.sub] = raw
    end

    local resolvedBySub = {}
    local visiting = {}

    local function resolveOne(subId)
        if resolvedBySub[subId] then return resolvedBySub[subId] end
        assert(not visiting[subId], "[WeaponComponents] Circular bucket inheritance detected involving '" .. tostring(subId) .. "'")
        local raw = rawBySub[subId]
        assert(raw ~= nil, "[WeaponComponents] Unknown parent bucket in `extends`: '" .. tostring(subId) .. "'")

        visiting[subId] = true
        local parentDef = raw.extends and resolveOne(raw.extends) or nil
        local def = buildResolvedWeapon(subId, raw, parentDef)
        visiting[subId] = nil
        resolvedBySub[subId] = def
        return def
    end

    local resolvedList = {}
    for _, raw in ipairs(rawList) do
        resolvedList[#resolvedList + 1] = resolveOne(raw.sub)
    end
    return resolvedList, resolvedBySub
end

-- Creates and validates a runtime weapon variant inheriting from any resolved weapon bucket.
function WeaponComponents.createVariant(baseDef, spec)
    assert(baseDef and baseDef.components, "[WeaponComponents] createVariant requires a resolved base weapon definition")
    spec = spec or {}
    local subId = spec.sub or (baseDef.sub .. "_variant")
    return buildResolvedWeapon(subId, spec, baseDef)
end

function WeaponComponents.hasComponent(weapon, name)
    return weapon ~= nil and weapon.components ~= nil and weapon.components[name] ~= nil
end

function WeaponComponents.getComponent(weapon, name)
    return weapon and weapon.components and weapon.components[name] or nil
end

function WeaponComponents.listComponentIds(weapon)
    local ids = {}
    if not weapon or not weapon.components then return ids end
    for name, _ in pairs(weapon.components) do
        ids[#ids + 1] = name
    end
    table.sort(ids)
    return ids
end

return WeaponComponents
