-- =============================================================================
-- MODULAR COMPONENT-BRAIN CHECKPOINT BUNDLE (src/ai/nn_component_bundle.lua — v0.31.1)
-- Stores all 5 reusable component brains in ONE versioned binary bundle:
--   ai_components_v3.bin       (packed float32 weight tensors)
--   ai_components_v3_meta.lua  (per-brain byte offsets, named schemas & stats)
-- Supports:
--   - Per-component Net2Net schema migration across future patches
--   - Composite 2-brain instantiation directly from CreatureComponents `def.brains`
--   - Bit-exact `assertFrozenUnchanged` verification for alternating-freeze Phase 3
-- =============================================================================

local ffi = require("ffi")
local Constants = require("src.config.constants")
local Creatures = require("src.config.creatures")
local NNEngine = require("src.ai.nn_engine")
local NNComponentSensors = require("src.ai.nn_component_sensors")

local NNComponentBundle = {}

NNComponentBundle.ORDER = {
    "loco_walk",
    "loco_fly",
    "combat_ranged",
    "combat_melee",
    "combat_bomber",
}

NNComponentBundle.SPECS = {
    loco_walk = {
        id = "loco_walk", kind = "loco",
        nIn = Constants.NN_LOCO_WALK_IN, nHid = Constants.NN_LOCO_WALK_HID,
        nGru = Constants.NN_LOCO_WALK_GRU, nOut = Constants.NN_LOCO_WALK_OUT,
        initBiases = { [2] = -0.05, [3] = -0.35, [4] = -0.45, [5] = -0.40 },
    },
    loco_fly = {
        id = "loco_fly", kind = "loco",
        nIn = Constants.NN_LOCO_FLY_IN, nHid = Constants.NN_LOCO_FLY_HID,
        nGru = Constants.NN_LOCO_FLY_GRU, nOut = Constants.NN_LOCO_FLY_OUT,
        initBiases = { [1] = -0.25, [3] = -0.40 },
    },
    combat_ranged = {
        id = "combat_ranged", kind = "combat",
        nIn = Constants.NN_COMBAT_RANGED_IN, nHid = Constants.NN_COMBAT_RANGED_HID,
        nGru = Constants.NN_COMBAT_RANGED_GRU, nOut = Constants.NN_COMBAT_RANGED_OUT,
        initBiases = { [2] = 0.15, [3] = -0.60 },
    },
    combat_melee = {
        id = "combat_melee", kind = "combat",
        nIn = Constants.NN_COMBAT_MELEE_IN, nHid = Constants.NN_COMBAT_MELEE_HID,
        nGru = Constants.NN_COMBAT_MELEE_GRU, nOut = Constants.NN_COMBAT_MELEE_OUT,
        initBiases = { [2] = -0.10 },
    },
    combat_bomber = {
        id = "combat_bomber", kind = "combat",
        nIn = Constants.NN_COMBAT_BOMBER_IN, nHid = Constants.NN_COMBAT_BOMBER_HID,
        nGru = Constants.NN_COMBAT_BOMBER_GRU, nOut = Constants.NN_COMBAT_BOMBER_OUT,
        initBiases = { [2] = -0.35 },
    },
}

local totalParamsAll = 0
for _, id in ipairs(NNComponentBundle.ORDER) do
    local spec = NNComponentBundle.SPECS[id]
    local sc = NNComponentSensors.SCHEMAS[id]
    spec.layout = NNEngine.buildLayoutFor(spec.nIn, spec.nHid, spec.nGru, spec.nOut)
    spec.inNames = sc.inNames
    spec.outNames = sc.outNames
    totalParamsAll = totalParamsAll + spec.layout.totalParams
end
NNComponentBundle.TOTAL_PARAMS = totalParamsAll

function NNComponentBundle.newEmpty(seed)
    local baseSeed = (seed and seed ~= 0) and seed or 31415926
    local bundle = {
        version = 3,
        brains = {},
        anchors = {},
        meta = {
            version = 3,
            phase = 0,
            jointCyclesDone = 0,
            perBrain = {},
        },
    }
    for idx, id in ipairs(NNComponentBundle.ORDER) do
        local spec = NNComponentBundle.SPECS[id]
        local w = NNEngine.newWeightsForLayout(spec.layout, baseSeed + idx * 7919, { outBiases = spec.initBiases })
        bundle.brains[id] = w
        bundle.anchors[id] = NNEngine.cloneWeights(w, spec.layout)
        bundle.meta.perBrain[id] = { phase = 0, gen = 0, valFit = -999, valMetric = 0 }
    end
    return bundle
end

local function isAbsPath(p)
    return type(p) == "string" and (p:match("^%a:[/\\]") ~= nil or p:sub(1, 1) == "/" or p:sub(1, 1) == "\\")
end

local function serializeStringArray(arr)
    if not arr or #arr == 0 then return "nil" end
    local parts = {}
    for i = 1, #arr do parts[i] = string.format("%q", tostring(arr[i])) end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function finiteOr(v, fb)
    if type(v) == "number" and v == v and math.abs(v) < 1e30 then return v end
    return fb
end

function NNComponentBundle.save(bundle, binPath, metaPath)
    local useDefault = (binPath == nil)
    binPath = binPath or Constants.NN_COMP_CHECKPOINT_BIN
    metaPath = metaPath or Constants.NN_COMP_CHECKPOINT_META

    local chunks = {}
    local entryLines = {}
    local offsetBytes = 0
    for _, id in ipairs(NNComponentBundle.ORDER) do
        local spec = NNComponentBundle.SPECS[id]
        local w = bundle.brains[id]
        assert(w ~= nil, "[NNComponentBundle] Missing weights for " .. id)
        local byteLen = spec.layout.totalParams * 4
        chunks[#chunks + 1] = ffi.string(w, byteLen)
        local bm = (bundle.meta and bundle.meta.perBrain and bundle.meta.perBrain[id]) or {}
        entryLines[#entryLines + 1] = string.format(
            "        %s = { offsetBytes = %d, byteLen = %d, params = %d, phase = %d, gen = %d, valFit = %.4f, valMetric = %.4f, schema = { nIn = %d, nHid = %d, nGru = %d, nOut = %d, inNames = %s, outNames = %s } },",
            id, offsetBytes, byteLen, spec.layout.totalParams,
            finiteOr(bm.phase, 0), finiteOr(bm.gen, 0), finiteOr(bm.valFit, -999), finiteOr(bm.valMetric, 0),
            spec.nIn, spec.nHid, spec.nGru, spec.nOut,
            serializeStringArray(spec.inNames), serializeStringArray(spec.outNames)
        )
        offsetBytes = offsetBytes + byteLen
    end

    local raw = table.concat(chunks)
    local metaStr = string.format(
        "return {\n    version = 3,\n    phase = %d,\n    jointCyclesDone = %d,\n    totalParams = %d,\n    perBrain = {\n%s\n    },\n}\n",
        finiteOr(bundle.meta and bundle.meta.phase, 0),
        finiteOr(bundle.meta and bundle.meta.jointCyclesDone, 0),
        NNComponentBundle.TOTAL_PARAMS,
        table.concat(entryLines, "\n")
    )

    local ok = false
    if useDefault and not isAbsPath(binPath) and love and love.filesystem and love.filesystem.write then
        ok = love.filesystem.write(binPath, raw) and true or false
        love.filesystem.write(metaPath, metaStr)
    end
    local f = io.open(binPath, "wb")
    if f then
        f:write(raw)
        f:close()
        local fm = io.open(metaPath, "w")
        if fm then fm:write(metaStr); fm:close() end
        ok = true
    end
    return ok
end

function NNComponentBundle.load(binPath, metaPath)
    local useDefault = (binPath == nil)
    binPath = binPath or Constants.NN_COMP_CHECKPOINT_BIN
    metaPath = metaPath or Constants.NN_COMP_CHECKPOINT_META

    local raw, metaStr = nil, nil
    if useDefault and not isAbsPath(binPath) and love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(binPath) then
        raw = love.filesystem.read(binPath)
        if love.filesystem.getInfo(metaPath) then
            metaStr = love.filesystem.read(metaPath)
        end
    end
    if not raw then
        local f = io.open(binPath, "rb")
        if f then
            raw = f:read("*a")
            f:close()
            local fm = io.open(metaPath, "r")
            if fm then metaStr = fm:read("*a"); fm:close() end
        end
    end
    if not raw or not metaStr then return nil, nil end

    local chunk = loadstring(metaStr)
    if not chunk then return nil, nil end
    local ok, meta = pcall(chunk)
    if not ok or type(meta) ~= "table" or type(meta.perBrain) ~= "table" then
        return nil, nil
    end

    local bundle = {
        version = meta.version or 3,
        brains = {},
        anchors = {},
        meta = meta,
    }
    for _, id in ipairs(NNComponentBundle.ORDER) do
        local spec = NNComponentBundle.SPECS[id]
        local entry = meta.perBrain[id]
        if entry and entry.offsetBytes ~= nil and entry.byteLen ~= nil
            and (entry.offsetBytes + entry.byteLen) <= #raw then
            local slice = raw:sub(entry.offsetBytes + 1, entry.offsetBytes + entry.byteLen)
            local es = entry.schema
            local expectedBytes = spec.layout.totalParams * 4
            local w
            if entry.byteLen == expectedBytes then
                w = ffi.new("float[?]", spec.layout.totalParams)
                ffi.copy(w, slice, expectedBytes)
                -- Remap if channel names reordered within same dims
                if es and es.inNames and #es.inNames == spec.nIn then
                    local sameOrder = true
                    for i = 1, spec.nIn do
                        if es.inNames[i] ~= spec.inNames[i] then sameOrder = false; break end
                    end
                    if sameOrder and es.outNames and #es.outNames == spec.nOut then
                        for j = 1, spec.nOut do
                            if es.outNames[j] ~= spec.outNames[j] then sameOrder = false; break end
                        end
                    end
                    if not sameOrder then
                        w = NNEngine.migrateWeights(w, spec.layout, es.inNames, es.outNames, spec.layout, spec.inNames, spec.outNames)
                        entry.migrated = true
                    end
                end
            elseif es and es.nIn and es.nHid and es.nGru and es.nOut then
                local oldLayout = NNEngine.buildLayoutFor(es.nIn, es.nHid, es.nGru, es.nOut)
                if entry.byteLen == oldLayout.totalParams * 4 then
                    local oldW = ffi.new("float[?]", oldLayout.totalParams)
                    ffi.copy(oldW, slice, entry.byteLen)
                    w = NNEngine.migrateWeights(oldW, oldLayout, es.inNames, es.outNames, spec.layout, spec.inNames, spec.outNames)
                    entry.migrated = true
                end
            end
            if not w then
                w = NNEngine.newWeightsForLayout(spec.layout, 4242, { outBiases = spec.initBiases })
            end
            bundle.brains[id] = w
            bundle.anchors[id] = NNEngine.cloneWeights(w, spec.layout)
        else
            local w = NNEngine.newWeightsForLayout(spec.layout, 4242, { outBiases = spec.initBiases })
            bundle.brains[id] = w
            bundle.anchors[id] = NNEngine.cloneWeights(w, spec.layout)
        end
    end
    return bundle, meta
end

-- Instantiates a 2-brain composite controller for any creature or resolved def.
function NNComponentBundle.newCompositeBrain(creatureDefOrActor, bundle, weightOverrides)
    local def = (creatureDefOrActor and creatureDefOrActor.brains) and creatureDefOrActor
        or (creatureDefOrActor and creatureDefOrActor.def)
        or (creatureDefOrActor and Creatures.get(creatureDefOrActor.kind))
        or Creatures.LIST[1]
    local br = def.brains or { loco = "loco_walk", combat = "combat_ranged", rewardProfile = "standard" }
    local locoId = br.loco
    local combatId = br.combat
    local locoSpec = locoId and NNComponentBundle.SPECS[locoId] or nil
    local combatSpec = combatId and NNComponentBundle.SPECS[combatId] or nil
    local locoW = locoId and ((weightOverrides and weightOverrides[locoId]) or bundle.brains[locoId]) or nil
    local combatW = combatId and ((weightOverrides and weightOverrides[combatId]) or bundle.brains[combatId]) or nil

    local comp = {
        locoId = locoId,
        combatId = combatId,
        rewardProfile = br.rewardProfile or "standard",
        bundle = bundle,
        locoW = locoW,
        combatW = combatW,
        locoBrain = (locoSpec and locoW) and NNEngine.newBrainForLayout(locoW, locoSpec.layout) or nil,
        combatBrain = (combatSpec and combatW) and NNEngine.newBrainForLayout(combatW, combatSpec.layout) or nil,
        intentBus = {},
        decisionTimer = 0,
    }
    for i = 1, Constants.NN_INTENT_BUS_SIZE do comp.intentBus[i] = 0.0 end
    if comp.locoBrain then NNEngine.resetBrain(comp.locoBrain) end
    if comp.combatBrain then NNEngine.resetBrain(comp.combatBrain) end
    return comp
end

function NNComponentBundle.resetComposite(comp)
    if not comp then return end
    if comp.locoBrain then NNEngine.resetBrain(comp.locoBrain) end
    if comp.combatBrain then NNEngine.resetBrain(comp.combatBrain) end
    if comp.intentBus then
        for i = 1, Constants.NN_INTENT_BUS_SIZE do comp.intentBus[i] = 0.0 end
    end
    comp.decisionTimer = 0
end

-- Verifies bit-exact immutability of a frozen component weight buffer.
function NNComponentBundle.assertFrozenUnchanged(snapshotW, currentW, layout, label)
    local maxDelta = 0.0
    local n = layout.totalParams
    for i = 0, n - 1 do
        local d = math.abs(currentW[i] - snapshotW[i])
        if d > maxDelta then maxDelta = d end
    end
    assert(maxDelta == 0.0, string.format("[FREEZE VIOLATION] Component '%s' mutated while frozen (maxAbsDelta=%.9f)!", tostring(label), maxDelta))
    return maxDelta
end

return NNComponentBundle
