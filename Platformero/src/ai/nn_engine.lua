-- =============================================================================
-- SIMPLE GUIDE TO THIS FILE (src/ai/nn_engine.lua):
--   Think of this file as the creature's BRAIN + TEACHER.
--   1. BRAIN (forward): Reads 116 numbers (fair 1920x1080 vision, local footing/
--      overhang feelers, biological drives & multi-entity sensors), stabilizes
--      them with RMSNorm, runs a recurrent GRU + direct reflex Skip, and outputs
--      12 actions (moveX/Y, jump, crouch, drop, aimX/Y, fire, grapple, gAim, utility).
--   2. CROSS-PATCH RETENTION (migrateWeights): Checkpoints store named input &
--      output schemas. When future updates add sensors, gadgets, or wider layers,
--      Net2Net surgery preserves prior intelligence with < 1e-5 output diff!
--   3. ANCHORED CONTINUAL LEARNING: Prior-anchored ES + variance floor + online
--      replay adapt quickly to new updates without catastrophic forgetting.
--   4. NEURO-GENETIC BREEDING (breedWeights / breedGenome): Neuron-aligned BLX-alpha
--      crossover & sparse mutation for evolving ecosystem offspring.
-- =============================================================================
-- PURE LUAJIT FFI UNIVERSAL CONTINUAL NEURAL ENGINE (src/ai/nn_engine.lua — v0.27.0)
-- Input (116) -> Dense(44) -> RMSNorm -> Tanh -> GRU(32) + Skip(116->12) -> Output+Tanh(12)
-- Total parameters: 14,372 float32s (~57.5 KB binary checkpoint).
-- =============================================================================

local ffi = require("ffi")
local Constants = require("src.config.constants")

local NNEngine = {}

local _cachedLayout = nil

local function sigmoid(x)
    if x >= 0 then
        local z = math.exp(-x)
        return 1.0 / (1.0 + z)
    else
        local z = math.exp(x)
        return z / (1.0 + z)
    end
end

function NNEngine.buildLayoutFor(nIn, nHid, nGru, nOut)
    local gruIn = nHid + nGru
    local off = 0
    local w1 = off; off = off + nIn * nHid
    local b1 = off; off = off + nHid
    local lnGain = off; off = off + nHid
    local wz = off; off = off + gruIn * nGru
    local bz = off; off = off + nGru
    local wr = off; off = off + gruIn * nGru
    local br = off; off = off + nGru
    local wh = off; off = off + gruIn * nGru
    local bh = off; off = off + nGru
    local wOut = off; off = off + nGru * nOut
    local wSkip = off; off = off + nIn * nOut
    local bOut = off; off = off + nOut
    return {
        nIn = nIn, nHid = nHid, nGru = nGru, nOut = nOut, gruIn = gruIn,
        w1 = w1, b1 = b1, lnGain = lnGain,
        wz = wz, bz = bz,
        wr = wr, br = br,
        wh = wh, bh = bh,
        wOut = wOut, wSkip = wSkip, bOut = bOut,
        totalParams = off,
    }
end

function NNEngine.getLayout()
    local nIn = Constants.NN_INPUT_SIZE
    local nHid = Constants.NN_HIDDEN_SIZE
    local nGru = Constants.NN_GRU_SIZE
    local nOut = Constants.NN_OUTPUT_SIZE
    if _cachedLayout and _cachedLayout.nIn == nIn and _cachedLayout.nHid == nHid
        and _cachedLayout.nGru == nGru and _cachedLayout.nOut == nOut then
        return _cachedLayout
    end
    _cachedLayout = NNEngine.buildLayoutFor(nIn, nHid, nGru, nOut)
    return _cachedLayout
end

-- Simple deterministic xorshift32 PRNG for reproducible antithetic ES noise
local function nextRand(state)
    local x = state[1]
    x = bit.bxor(x, bit.lshift(x, 13))
    x = bit.bxor(x, bit.rshift(x, 17))
    x = bit.bxor(x, bit.lshift(x, 5))
    state[1] = x
    local u = (x < 0 and (x + 4294967296) or x) / 4294967296
    return u < 1e-7 and 1e-7 or (u > 0.9999999 and 0.9999999 or u)
end

local function nextGaussian(state)
    local u1 = nextRand(state)
    local u2 = nextRand(state)
    return math.sqrt(-2.0 * math.log(u1)) * math.cos(6.283185307179586 * u2)
end

function NNEngine.newWeightsForLayout(layout, seed, initOpts)
    layout = layout or NNEngine.getLayout()
    local w = ffi.new("float[?]", layout.totalParams)
    local rng = { (seed and seed ~= 0) and seed or 2463534242 }

    local function initBlock(offset, rows, cols, scale)
        for i = 0, rows * cols - 1 do
            w[offset + i] = nextGaussian(rng) * scale
        end
    end

    initBlock(layout.w1, layout.nIn, layout.nHid, math.sqrt(2.0 / (layout.nIn + layout.nHid)))
    initBlock(layout.wz, layout.gruIn, layout.nGru, math.sqrt(2.0 / (layout.gruIn + layout.nGru)))
    initBlock(layout.wr, layout.gruIn, layout.nGru, math.sqrt(2.0 / (layout.gruIn + layout.nGru)))
    initBlock(layout.wh, layout.gruIn, layout.nGru, math.sqrt(2.0 / (layout.gruIn + layout.nGru)))
    -- Tiny wOut init (0.03 * xavier) lets gradients flow through the GRU on step 1 while keeping
    -- initial output logits near zero. wSkip starts at zero for clean unbiased residual learning.
    initBlock(layout.wOut, layout.nGru, layout.nOut, 0.03 * math.sqrt(2.0 / (layout.nGru + layout.nOut)))
    for i = 0, layout.nIn * layout.nOut - 1 do
        w[layout.wSkip + i] = 0.0
    end
    if initOpts and initOpts.outBiases then
        for j, b in pairs(initOpts.outBiases) do
            if j >= 0 and j < layout.nOut then
                w[layout.bOut + j] = b
            end
        end
    elseif layout == NNEngine.getLayout() then
        -- Legacy monolithic defaults: fire (out[7]), jump (out[2]), safe off-state for utility/gadgets (out[11+])
        if layout.nOut > 7 then w[layout.bOut + 7] = 0.20 end
        if layout.nOut > 2 then w[layout.bOut + 2] = -0.05 end
        for j = 11, layout.nOut - 1 do
            w[layout.bOut + j] = -0.65
        end
    end
    -- RMSNorm learned gain initialized to 1.0
    for j = 0, layout.nHid - 1 do
        w[layout.lnGain + j] = 1.0
    end
    -- Negative update-gate bias (-1.0) gives smoother multi-tick GRU memory from Generation 0
    for j = 0, layout.nGru - 1 do
        w[layout.bz + j] = -1.0
    end
    return w, layout
end

function NNEngine.newWeights(seed)
    return NNEngine.newWeightsForLayout(NNEngine.getLayout(), seed)
end

function NNEngine.cloneWeights(src, layout)
    layout = layout or NNEngine.getLayout()
    local dst = ffi.new("float[?]", layout.totalParams)
    ffi.copy(dst, src, layout.totalParams * 4)
    return dst
end

-- Creates a per-creature recurrent neural brain instance for an explicit layout (supports cross-patch testing).
function NNEngine.newBrainForLayout(weights, layout)
    return {
        layout = layout,
        weights = weights,
        inp = ffi.new("float[?]", layout.nIn),
        z1 = ffi.new("float[?]", layout.nHid),
        invRms = 1.0,
        h1 = ffi.new("float[?]", layout.nHid),
        h = ffi.new("float[?]", layout.nGru),
        hPrev = ffi.new("float[?]", layout.nGru),
        hNext = ffi.new("float[?]", layout.nGru),
        zGate = ffi.new("float[?]", layout.nGru),
        rGate = ffi.new("float[?]", layout.nGru),
        cand = ffi.new("float[?]", layout.nGru),
        rh = ffi.new("float[?]", layout.nGru),
        out = ffi.new("float[?]", layout.nOut),
        decisionTimer = 0,
    }
end

-- Creates a per-creature recurrent neural brain instance with reusable zero-GC scratch buffers.
function NNEngine.newBrain(weights)
    return NNEngine.newBrainForLayout(weights, NNEngine.getLayout())
end

-- =============================================================================
-- FUNCTION-PRESERVING CROSS-PATCH SURGERY (Net2Net Schema Migration)
-- Maps surviving input/output channels by name, keeps newly added units silent
-- at t=0, and rescales RMSNorm gains by sqrt(oldHid / newHid) so prior skills
-- transfer with near-zero output drift (< 1e-5) on Frame 0 of a new patch!
-- =============================================================================
function NNEngine.migrateWeights(oldW, oldLayout, oldInNames, oldOutNames, newLayout, newInNames, newOutNames)
    local newW = ffi.new("float[?]", newLayout.totalParams)
    local oldIn, oldHid, oldGru, oldOut = oldLayout.nIn, oldLayout.nHid, oldLayout.nGru, oldLayout.nOut
    local newIn, newHid, newGru, newOut = newLayout.nIn, newLayout.nHid, newLayout.nGru, newLayout.nOut
    local hCopy = math.min(oldHid, newHid)
    local gCopy = math.min(oldGru, newGru)

    -- Safe defaults for newly added hidden/GRU/output units
    for j = oldGru, newGru - 1 do
        newW[newLayout.bz + j] = -1.0
    end
    for j = 0, newOut - 1 do
        newW[newLayout.bOut + j] = -0.65
    end

    -- Build name -> 0-based index lookup tables (fallback to positional if names omitted)
    local oldInMap = {}
    if oldInNames and #oldInNames == oldIn and newInNames and #newInNames == newIn then
        for i = 1, oldIn do oldInMap[oldInNames[i]] = i - 1 end
    else
        for i = 0, math.min(oldIn, newIn) - 1 do oldInMap[i] = i end
    end
    local function mappedIn(newIdx)
        if oldInNames and #oldInNames == oldIn and newInNames and #newInNames == newIn then
            return oldInMap[newInNames[newIdx + 1]]
        end
        return oldInMap[newIdx]
    end

    local oldOutMap = {}
    if oldOutNames and #oldOutNames == oldOut and newOutNames and #newOutNames == newOut then
        for j = 1, oldOut do oldOutMap[oldOutNames[j]] = j - 1 end
    else
        for j = 0, math.min(oldOut, newOut) - 1 do oldOutMap[j] = j end
    end
    local function mappedOut(newIdx)
        if oldOutNames and #oldOutNames == oldOut and newOutNames and #newOutNames == newOut then
            return oldOutMap[newOutNames[newIdx + 1]]
        end
        return oldOutMap[newIdx]
    end

    -- 1. Layer 1 (w1, b1) + exact RMSNorm gain rescaling sqrt(oldHid / newHid)
    local rmsGainScale = math.sqrt(oldHid / math.max(1, newHid))
    for j = 0, hCopy - 1 do
        newW[newLayout.b1 + j] = oldW[oldLayout.b1 + j]
        newW[newLayout.lnGain + j] = oldW[oldLayout.lnGain + j] * rmsGainScale
        local oldRow = oldLayout.w1 + j * oldIn
        local newRow = newLayout.w1 + j * newIn
        for newI = 0, newIn - 1 do
            local oldI = mappedIn(newI)
            if oldI ~= nil then
                newW[newRow + newI] = oldW[oldRow + oldI]
            end
        end
    end

    -- 2. GRU weights & biases (wz, bz, wr, br, wh, bh)
    local oldGruIn, newGruIn = oldLayout.gruIn, newLayout.gruIn
    local gatePairs = {
        { oldLayout.wz, oldLayout.bz, newLayout.wz, newLayout.bz },
        { oldLayout.wr, oldLayout.br, newLayout.wr, newLayout.br },
        { oldLayout.wh, oldLayout.bh, newLayout.wh, newLayout.bh },
    }
    for _, gp in ipairs(gatePairs) do
        local owOff, obOff, nwOff, nbOff = gp[1], gp[2], gp[3], gp[4]
        for j = 0, gCopy - 1 do
            newW[nbOff + j] = oldW[obOff + j]
            local oRow = owOff + j * oldGruIn
            local nRow = nwOff + j * newGruIn
            for i = 0, hCopy - 1 do
                newW[nRow + i] = oldW[oRow + i]
            end
            for i = 0, gCopy - 1 do
                newW[nRow + newHid + i] = oldW[oRow + oldHid + i]
            end
        end
    end

    -- 3. Output Dense (wOut), Direct Residual Skip (wSkip) & Bias (bOut)
    for newJ = 0, newOut - 1 do
        local oldJ = mappedOut(newJ)
        if oldJ ~= nil then
            newW[newLayout.bOut + newJ] = oldW[oldLayout.bOut + oldJ]
            local oRow = oldLayout.wOut + oldJ * oldGru
            local nRow = newLayout.wOut + newJ * newGru
            for i = 0, gCopy - 1 do
                newW[nRow + i] = oldW[oRow + i]
            end
            local oSkip = oldLayout.wSkip + oldJ * oldIn
            local nSkip = newLayout.wSkip + newJ * newIn
            for newI = 0, newIn - 1 do
                local oldI = mappedIn(newI)
                if oldI ~= nil then
                    newW[nSkip + newI] = oldW[oSkip + oldI]
                end
            end
        end
    end

    return newW
end

-- Breaks symmetry on newly added hidden/GRU/output units after a patch migration so training wakes them immediately.
function NNEngine.wakeExpandedUnits(weights, oldLayout, newLayout, seed)
    if not weights or not oldLayout or not newLayout then return weights end
    local rng = { (seed and seed ~= 0) and seed or 91827364 }
    local newIn, newHid, newGru, newOut = newLayout.nIn, newLayout.nHid, newLayout.nGru, newLayout.nOut
    for j = oldLayout.nHid, newHid - 1 do
        weights[newLayout.lnGain + j] = 0.05
        local rowOff = newLayout.w1 + j * newIn
        for i = 0, newIn - 1 do
            weights[rowOff + i] = nextGaussian(rng) * 0.02
        end
    end
    local newGruIn = newLayout.gruIn
    for j = oldLayout.nGru, newGru - 1 do
        for _, gOff in ipairs({ newLayout.wz, newLayout.wr, newLayout.wh }) do
            local rowOff = gOff + j * newGruIn
            for i = 0, newGruIn - 1 do
                weights[rowOff + i] = nextGaussian(rng) * 0.02
            end
        end
    end
    for j = 0, newOut - 1 do
        local rowOff = newLayout.wOut + j * newGru
        for i = oldLayout.nGru, newGru - 1 do
            weights[rowOff + i] = nextGaussian(rng) * 1e-3
        end
    end
    return weights
end

-- =============================================================================
-- COHERENT NEURO-GENETIC BREEDING (Offspring Weight & Trait Crossover)
-- =============================================================================
-- Neuron-aligned BLX-alpha row crossover + sparse Gaussian mutation so offspring
-- inherit intact functional circuits (detectors, gates, motor channels) from both parents.
function NNEngine.breedWeights(parentA, parentB, seed, opts, layout)
    opts = opts or {}
    layout = layout or NNEngine.getLayout()
    local n = layout.totalParams
    local child = ffi.new("float[?]", n)
    local rng = { (seed and seed ~= 0) and seed or 5551234 }
    local mutRate = opts.mutationRate or 0.08
    local mutSigma = opts.mutationSigma or 0.02
    local alpha = opts.blendAlpha or 0.25

    local function crossRow(off, len, t)
        local invT = 1.0 - t
        for i = 0, len - 1 do
            local v = parentA[off + i] * t + parentB[off + i] * invT
            if nextRand(rng) < mutRate then
                v = v + nextGaussian(rng) * mutSigma
            end
            child[off + i] = v
        end
    end

    local function sampleT()
        local u = nextRand(rng)
        local t = -alpha + u * (1.0 + 2.0 * alpha)
        if t < 0.0 then return 0.0 elseif t > 1.0 then return 1.0 else return t end
    end

    -- Hidden layer neurons (w1 + b1 + lnGain share one coherent unit blend factor)
    for j = 0, layout.nHid - 1 do
        local t = sampleT()
        crossRow(layout.w1 + j * layout.nIn, layout.nIn, t)
        crossRow(layout.b1 + j, 1, t)
        crossRow(layout.lnGain + j, 1, t)
    end
    -- GRU units (z/r/h gates + biases share one coherent memory unit blend factor)
    for j = 0, layout.nGru - 1 do
        local t = sampleT()
        crossRow(layout.wz + j * layout.gruIn, layout.gruIn, t)
        crossRow(layout.bz + j, 1, t)
        crossRow(layout.wr + j * layout.gruIn, layout.gruIn, t)
        crossRow(layout.br + j, 1, t)
        crossRow(layout.wh + j * layout.gruIn, layout.gruIn, t)
        crossRow(layout.bh + j, 1, t)
    end
    -- Output channels (wOut + wSkip + bOut share one coherent motor/reflex blend factor)
    for j = 0, layout.nOut - 1 do
        local t = sampleT()
        crossRow(layout.wOut + j * layout.nGru, layout.nGru, t)
        crossRow(layout.wSkip + j * layout.nIn, layout.nIn, t)
        crossRow(layout.bOut + j, 1, t)
    end
    return child
end

-- Crosses over & mutates arbitrary numeric trait/genome tables for future ecosystem breeding.
function NNEngine.breedGenome(genomeA, genomeB, seed, opts)
    opts = opts or {}
    local rng = { (seed and seed ~= 0) and seed or 7772345 }
    local mutSigma = opts.mutationSigma or 0.06
    local alpha = opts.blendAlpha or 0.25
    local child = {}
    local seen = {}
    local keys = {}
    for k in pairs(genomeA or {}) do seen[k] = true; keys[#keys + 1] = k end
    for k in pairs(genomeB or {}) do if not seen[k] then keys[#keys + 1] = k end end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local va = genomeA and genomeA[k]
        local vb = genomeB and genomeB[k]
        if type(va) == "number" and type(vb) == "number" then
            local t = -alpha + nextRand(rng) * (1.0 + 2.0 * alpha)
            if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
            local v = va * t + vb * (1.0 - t) + nextGaussian(rng) * mutSigma
            if k:find("Drive") or k == "aggression" or k == "caution" then
                if v < 0.0 then v = 0.0 elseif v > 1.0 then v = 1.0 end
            elseif k:find("Mult") then
                if v < 0.35 then v = 0.35 elseif v > 2.50 then v = 2.50 end
            end
            child[k] = v
        else
            child[k] = (nextRand(rng) < 0.5) and (va ~= nil and va or vb) or (vb ~= nil and vb or va)
        end
    end
    return child
end

function NNEngine.resetBrain(brain)
    if not brain then return end
    local nGru = brain.layout.nGru
    for i = 0, nGru - 1 do
        brain.h[i] = 0
    end
    brain.decisionTimer = 0
end

-- Executes 1 full recurrent forward pass: inp -> Dense -> RMSNorm -> Tanh -> GRU(h) + Skip -> out.
function NNEngine.forward(brain)
    local L = brain.layout
    local w = brain.weights
    local inp = brain.inp
    local h1 = brain.h1
    local h = brain.h
    local hNext = brain.hNext
    local zGate = brain.zGate
    local rGate = brain.rGate
    local out = brain.out
    local nIn, nHid, nGru, nOut, gruIn = L.nIn, L.nHid, L.nGru, L.nOut, L.gruIn
    local tanh, sqrt = math.tanh, math.sqrt

    -- 1. Dense Layer 1 + RMSNorm + Tanh: inp (nIn) -> z1 -> h1 (nHid)
    local z1 = brain.z1
    local w1Off, b1Off, gOff = L.w1, L.b1, L.lnGain
    local sumSq = 0.0
    for j = 0, nHid - 1 do
        local sum = w[b1Off + j]
        local rowOff = w1Off + j * nIn
        for i = 0, nIn - 1 do
            sum = sum + w[rowOff + i] * inp[i]
        end
        z1[j] = sum
        sumSq = sumSq + sum * sum
    end
    local invRms = 1.0 / sqrt((sumSq / nHid) + 1e-5)
    brain.invRms = invRms
    for j = 0, nHid - 1 do
        h1[j] = tanh(z1[j] * invRms * w[gOff + j])
    end

    -- Save previous recurrent state for exact analytical backpropagation
    local hPrev = brain.hPrev
    for j = 0, nGru - 1 do
        hPrev[j] = h[j]
    end

    -- 2. GRU Update (z) & Reset (r) gates
    local wzOff, bzOff = L.wz, L.bz
    local wrOff, brOff = L.wr, L.br
    for j = 0, nGru - 1 do
        local sumZ = w[bzOff + j]
        local sumR = w[brOff + j]
        local rOffZ = wzOff + j * gruIn
        local rOffR = wrOff + j * gruIn
        for i = 0, nHid - 1 do
            local v = h1[i]
            sumZ = sumZ + w[rOffZ + i] * v
            sumR = sumR + w[rOffR + i] * v
        end
        for i = 0, nGru - 1 do
            local v = h[i]
            sumZ = sumZ + w[rOffZ + nHid + i] * v
            sumR = sumR + w[rOffR + nHid + i] * v
        end
        zGate[j] = sigmoid(sumZ)
        rGate[j] = sigmoid(sumR)
    end

    -- 3. GRU Candidate state & Recurrent update (precompute rh = rGate * h once per tick)
    local rh = brain.rh
    local candArr = brain.cand
    for i = 0, nGru - 1 do
        rh[i] = rGate[i] * h[i]
    end
    local whOff, bhOff = L.wh, L.bh
    for j = 0, nGru - 1 do
        local sumH = w[bhOff + j]
        local rOffH = whOff + j * gruIn
        for i = 0, nHid - 1 do
            sumH = sumH + w[rOffH + i] * h1[i]
        end
        for i = 0, nGru - 1 do
            sumH = sumH + w[rOffH + nHid + i] * rh[i]
        end
        local c = tanh(sumH)
        candArr[j] = c
        local z = zGate[j]
        hNext[j] = (1.0 - z) * h[j] + z * c
    end
    for j = 0, nGru - 1 do
        h[j] = hNext[j]
    end

    -- 4. Output Dense Layer + Direct Residual Sensor Skip: (GRU h + Direct inp) -> out (nOut)
    local wOutOff, wSkipOff, bOutOff = L.wOut, L.wSkip, L.bOut
    for j = 0, nOut - 1 do
        local sum = w[bOutOff + j]
        local rowOff = wOutOff + j * nGru
        for i = 0, nGru - 1 do
            sum = sum + w[rowOff + i] * h[i]
        end
        local skipOff = wSkipOff + j * nIn
        for i = 0, nIn - 1 do
            sum = sum + w[skipOff + i] * inp[i]
        end
        out[j] = tanh(sum)
    end

    return out
end

-- =============================================================================
-- BINARY CHECKPOINT PERSISTENCE (v2 — love.filesystem + CLI io fallback)
-- =============================================================================
local CHECKPOINT_BIN = "ai_brain_v2.bin"
local CHECKPOINT_META = "ai_brain_v2_meta.lua"

local function finiteOr(v, fallback)
    if type(v) == "number" and v == v and math.abs(v) < 1e30 then
        return v
    end
    return fallback
end

local function serializeStringArray(arr)
    if not arr or #arr == 0 then return "nil" end
    local parts = {}
    for i = 1, #arr do
        parts[i] = string.format("%q", tostring(arr[i]))
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

function NNEngine.saveCheckpoint(weights, meta)
    local layout = NNEngine.getLayout()
    local raw = ffi.string(weights, layout.totalParams * 4)
    local schema = meta and meta.schema
    local schemaStr = string.format(
        "{ nIn = %d, nHid = %d, nGru = %d, nOut = %d, inNames = %s, outNames = %s }",
        layout.nIn, layout.nHid, layout.nGru, layout.nOut,
        serializeStringArray(schema and schema.inNames or nil),
        serializeStringArray(schema and schema.outNames or nil)
    )
    local metaStr = string.format(
        "return { version = 2, gen = %d, step = %d, stage = %d, stageGens = %d, emaFit = %.4f, emaDmgFrac = %.4f, emaWinRate = %.4f, valFit = %.4f, valDmg = %.4f, valWin = %.4f, bestFitness = %.4f, meanFitness = %.4f, params = %d, schema = %s }\n",
        finiteOr(meta.gen, 0), finiteOr(meta.step, 0), finiteOr(meta.stage, 1), finiteOr(meta.stageGens, 0),
        finiteOr(meta.emaFit, 0), finiteOr(meta.emaDmgFrac, 0), finiteOr(meta.emaWinRate, 0),
        finiteOr(meta.valFit, -999), finiteOr(meta.valDmg, 0), finiteOr(meta.valWin, 0),
        finiteOr(meta.bestFitness, -999), finiteOr(meta.meanFitness, -999), layout.totalParams, schemaStr
    )
    local ok = false
    if love and love.filesystem and love.filesystem.write then
        ok = love.filesystem.write(CHECKPOINT_BIN, raw) and true or false
        love.filesystem.write(CHECKPOINT_META, metaStr)
    end
    local f = io.open(CHECKPOINT_BIN, "wb")
    if f then
        f:write(raw)
        f:close()
        local fm = io.open(CHECKPOINT_META, "w")
        if fm then fm:write(metaStr); fm:close() end
        ok = true
    end
    return ok
end

function NNEngine.loadCheckpoint(expectedInNames, expectedOutNames)
    local layout = NNEngine.getLayout()
    local expectedBytes = layout.totalParams * 4
    local raw, metaStr = nil, nil

    if love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(CHECKPOINT_BIN) then
        raw = love.filesystem.read(CHECKPOINT_BIN)
        if love.filesystem.getInfo(CHECKPOINT_META) then
            metaStr = love.filesystem.read(CHECKPOINT_META)
        end
    end
    if not raw then
        local f = io.open(CHECKPOINT_BIN, "rb")
        if f then
            raw = f:read("*a")
            f:close()
            local fm = io.open(CHECKPOINT_META, "r")
            if fm then metaStr = fm:read("*a"); fm:close() end
        end
    end
    if not raw then
        return nil, nil
    end

    local meta = { version = 2, gen = 0, stage = 1, bestFitness = -999, meanFitness = -999 }
    if metaStr then
        local chunk = loadstring(metaStr)
        if chunk then
            local ok, parsed = pcall(chunk)
            if ok and type(parsed) == "table" then
                meta = parsed
            end
        end
    end

    -- Exact schema match fast path
    if #raw == expectedBytes then
        local weights = ffi.new("float[?]", layout.totalParams)
        ffi.copy(weights, raw, expectedBytes)
        -- Still remap if channel order changed within the exact same tensor dimensions!
        if meta.schema and meta.schema.inNames and expectedInNames and #meta.schema.inNames == layout.nIn then
            local sameOrder = true
            for i = 1, layout.nIn do
                if meta.schema.inNames[i] ~= expectedInNames[i] then sameOrder = false; break end
            end
            if sameOrder and meta.schema.outNames and expectedOutNames and #meta.schema.outNames == layout.nOut then
                for j = 1, layout.nOut do
                    if meta.schema.outNames[j] ~= expectedOutNames[j] then sameOrder = false; break end
                end
            end
            if not sameOrder then
                weights = NNEngine.migrateWeights(weights, layout, meta.schema.inNames, meta.schema.outNames, layout, expectedInNames, expectedOutNames)
                meta.migratedFromParams = layout.totalParams
                meta.oldLayout = layout
            end
        end
        return weights, meta
    end

    -- Cross-patch Net2Net migration path: old checkpoint dimensions differ from current patch!
    if meta.schema and meta.schema.nIn and meta.schema.nHid and meta.schema.nGru and meta.schema.nOut then
        local oldLayout = NNEngine.buildLayoutFor(meta.schema.nIn, meta.schema.nHid, meta.schema.nGru, meta.schema.nOut)
        if #raw == oldLayout.totalParams * 4 then
            local oldW = ffi.new("float[?]", oldLayout.totalParams)
            ffi.copy(oldW, raw, oldLayout.totalParams * 4)
            local migratedW = NNEngine.migrateWeights(
                oldW, oldLayout, meta.schema.inNames, meta.schema.outNames,
                layout, expectedInNames, expectedOutNames
            )
            meta.migratedFromParams = oldLayout.totalParams
            meta.oldLayout = oldLayout
            return migratedW, meta
        end
    end

    return nil, nil
end

-- =============================================================================
-- OPENAI EVOLUTION STRATEGIES (ES) + ADAMW + GRADIENT CLIP + PFSP LEAGUE
-- =============================================================================
function NNEngine.newESOptimizer(initWeights, seed, layout)
    layout = layout or NNEngine.getLayout()
    local n = layout.totalParams
    local mean = initWeights and NNEngine.cloneWeights(initWeights, layout) or NNEngine.newWeightsForLayout(layout, seed)
    return {
        layout = layout,
        n = n,
        mean = mean,
        best = NNEngine.cloneWeights(mean, layout),
        anchorWeights = initWeights and NNEngine.cloneWeights(initWeights, layout) or nil,
        bestFitness = -math.huge,
        bestScore = -math.huge,
        m = ffi.new("float[?]", n),
        v = ffi.new("float[?]", n),
        grad = ffi.new("float[?]", n),
        work = ffi.new("float[?]", n),
        step = 0,
        gen = 0,
        stage = 1,
        stageGens = 0,
        emaFit = nil,
        emaDmgFrac = 0,
        emaWinRate = 0,
        rng = { (seed and seed ~= 0) and seed or 133791 },
        hallOfFame = { NNEngine.cloneWeights(mean, layout) },
        hofStats = { { wins = 1, games = 2 } }, -- Prior 50% win rate for PFSP
    }
end

-- Picks a Hall-of-Fame snapshot index using Prioritized Fictitious Self-Play (PFSP):
--   weight_i = p_i * (1 - p_i) + NN_PFSP_EPS
-- Opponents near 50% win rate receive highest probability so training focuses on worthy rivals.
function NNEngine.selectPFSPIndex(opt, seed)
    local hof = opt.hallOfFame
    local stats = opt.hofStats
    if not hof or #hof == 0 then return 1 end
    if #hof == 1 then return 1 end
    local eps = Constants.NN_PFSP_EPS or 0.10
    local totalW = 0.0
    local weights = {}
    for i = 1, #hof do
        local st = stats and stats[i]
        local p = (st and st.games > 0) and (st.wins / st.games) or 0.5
        local w = p * (1.0 - p) + eps
        weights[i] = w
        totalW = totalW + w
    end
    local rState = { (seed and seed ~= 0) and seed or (opt.gen * 313 + 7) }
    local pick = nextRand(rState) * totalW
    local acc = 0.0
    for i = 1, #hof do
        acc = acc + weights[i]
        if pick <= acc then
            return i
        end
    end
    return #hof
end

function NNEngine.recordHofResult(opt, hofIdx, won)
    if not hofIdx or not opt.hofStats or not opt.hofStats[hofIdx] then return end
    local st = opt.hofStats[hofIdx]
    -- Exponential smoothing keeps PFSP responsive as the policy improves
    st.games = st.games * 0.92 + 1.0
    st.wins = st.wins * 0.92 + (won and 1.0 or 0.0)
end

-- Generates a candidate weight buffer `opt.work = opt.mean + sign * sigma * noise(pairSeed)`
-- Uses paired Box-Muller (2 Gaussians per log/sqrt) for ~2x faster ES sampling.
function NNEngine.sampleCandidate(opt, pairSeed, sign)
    local n = opt.n
    local mean = opt.mean
    local work = opt.work
    local sigma = opt.esSigma or Constants.NN_ES_SIGMA
    local rng = { pairSeed }
    local scale = sign * sigma
    local log, sqrt, cos, sin = math.log, math.sqrt, math.cos, math.sin
    local i = 0
    while i + 1 < n do
        local u1 = nextRand(rng)
        local u2 = nextRand(rng)
        local r = sqrt(-2.0 * log(u1)) * scale
        local th = 6.283185307179586 * u2
        work[i]     = mean[i]     + r * cos(th)
        work[i + 1] = mean[i + 1] + r * sin(th)
        i = i + 2
    end
    if i < n then
        work[i] = mean[i] + scale * nextGaussian(rng)
    end
    return work
end

function NNEngine.nextSeed(opt)
    local r = nextRand(opt.rng)
    return math.max(1, math.floor(r * 2147483640))
end

-- Centered rank-shaping in [-0.5, +0.5] (invariant to reward scale & outliers)
local function computeCenteredRanks(fitnesses)
    local count = #fitnesses
    local idx = {}
    for i = 1, count do idx[i] = i end
    table.sort(idx, function(a, b) return fitnesses[a] < fitnesses[b] end)
    local ranks = {}
    local denom = math.max(1, count - 1)
    for r = 1, count do
        ranks[idx[r]] = ((r - 1) / denom) - 0.5
    end
    return ranks
end

-- Updates `opt.mean` via OpenAI ES gradient estimate + L2 norm clip + AdamW decoupled decay.
function NNEngine.applyESUpdate(opt, results)
    local numPairs = #results
    if numPairs == 0 then return 0, opt.bestFitness end

    local allFits = {}
    local sumFit = 0
    local genBestFit = -math.huge

    for i = 1, numPairs do
        local r = results[i]
        allFits[#allFits + 1] = r.fitPos
        allFits[#allFits + 1] = r.fitNeg
        sumFit = sumFit + r.fitPos + r.fitNeg
        if r.fitPos > genBestFit then genBestFit = r.fitPos end
        if r.fitNeg > genBestFit then genBestFit = r.fitNeg end
    end

    local minFit = allFits[1]
    for i = 2, #allFits do
        if allFits[i] < minFit then minFit = allFits[i] end
    end
    local meanFit = sumFit / (2 * numPairs)
    if (genBestFit - minFit) < 1e-6 then
        opt.gen = opt.gen + 1
        return meanFit, genBestFit
    end

    local ranks = computeCenteredRanks(allFits)
    local n = opt.n
    local grad = opt.grad
    for i = 0, n - 1 do grad[i] = 0 end

    local sigma = opt.esSigma or Constants.NN_ES_SIGMA
    local normScale = 1.0 / (2.0 * numPairs * sigma)
    local log, sqrt, cos, sin = math.log, math.sqrt, math.cos, math.sin
    for i = 1, numPairs do
        local weight = (ranks[2 * i - 1] - ranks[2 * i]) * normScale
        if math.abs(weight) > 1e-8 then
            local rng = { results[i].seed }
            local k = 0
            while k + 1 < n do
                local u1 = nextRand(rng)
                local u2 = nextRand(rng)
                local r = sqrt(-2.0 * log(u1)) * weight
                local th = 6.283185307179586 * u2
                grad[k]     = grad[k]     + r * cos(th)
                grad[k + 1] = grad[k + 1] + r * sin(th)
                k = k + 2
            end
            if k < n then
                grad[k] = grad[k] + weight * nextGaussian(rng)
            end
        end
    end

    -- Gradient L2 norm clipping protects AdamW against extreme anomalous rollouts
    local gradSq = 0.0
    for i = 0, n - 1 do
        local gi = grad[i]
        gradSq = gradSq + gi * gi
    end
    local maxNorm = Constants.NN_ES_GRAD_CLIP or 5.0
    if gradSq > maxNorm * maxNorm then
        local clipScale = maxNorm / sqrt(gradSq)
        for i = 0, n - 1 do
            grad[i] = grad[i] * clipScale
        end
    end

    -- AdamW ascent step + smooth inverse-time LR decay + prior-anchored continual retention
    opt.step = opt.step + 1
    local baseLR = opt.esLR or Constants.NN_ES_LR
    local lr = baseLR / (1.0 + (opt.gen or 0) * Constants.NN_ES_LR_DECAY)
    local b1, b2 = 0.9, 0.999
    local eps = opt.fineTune and 0.025 or 1e-8 -- Variance floor stops noise amplification on converged weights
    local decay = Constants.NN_WEIGHT_DECAY
    local anchor = opt.anchorWeights
    local anchorDecay = Constants.NN_ANCHOR_DECAY or 0.004
    local bc1 = 1.0 - (b1 ^ opt.step)
    local bc2 = 1.0 - (b2 ^ opt.step)
    local mean, m, v = opt.mean, opt.m, opt.v

    if anchor then
        local pull = lr * anchorDecay
        for i = 0, n - 1 do
            local g = grad[i]
            local mi = b1 * m[i] + (1.0 - b1) * g
            local vi = b2 * v[i] + (1.0 - b2) * g * g
            m[i] = mi
            v[i] = vi
            local wCur = mean[i]
            mean[i] = wCur - pull * (wCur - anchor[i]) + lr * (mi / bc1) / (sqrt(vi / bc2) + eps)
        end
    else
        local decayKeep = 1.0 - lr * decay
        for i = 0, n - 1 do
            local g = grad[i]
            local mi = b1 * m[i] + (1.0 - b1) * g
            local vi = b2 * v[i] + (1.0 - b2) * g * g
            m[i] = mi
            v[i] = vi
            mean[i] = mean[i] * decayKeep + lr * (mi / bc1) / (sqrt(vi / bc2) + eps)
        end
    end

    opt.gen = opt.gen + 1
    if opt.gen % Constants.NN_HOF_SAVE_INTERVAL == 0 then
        opt.hallOfFame[#opt.hallOfFame + 1] = NNEngine.cloneWeights(opt.mean, opt.layout)
        opt.hofStats = opt.hofStats or {}
        opt.hofStats[#opt.hofStats + 1] = { wins = 1, games = 2 }
        if #opt.hallOfFame > Constants.NN_HOF_MAX_SIZE then
            table.remove(opt.hallOfFame, 1)
            table.remove(opt.hofStats, 1)
        end
    end

    return meanFit, genBestFit
end

-- =============================================================================
-- EXACT ANALYTICAL BACKPROPAGATION (SINGLE-STEP RECURRENT / DAgger DISTILLATION)
-- Accumulates exact dL/dw into `grad` for weighted MSE loss:
--   L = 0.5 * sum_j lossWeight[j] * (out[j] - targetOut[j])^2
-- =============================================================================
function NNEngine.backwardStep(brain, targetOut, lossWeight, grad, useExactTanhGrad)
    local L = brain.layout
    local w = brain.weights
    local inp = brain.inp
    local z1 = brain.z1
    local invRms = brain.invRms or 1.0
    local h1 = brain.h1
    local h = brain.h
    local hPrev = brain.hPrev
    local zGate = brain.zGate
    local rGate = brain.rGate
    local cand = brain.cand
    local rh = brain.rh
    local out = brain.out
    local nIn, nHid, nGru, nOut, gruIn = L.nIn, L.nHid, L.nGru, L.nOut, L.gruIn

    -- Scratch buffers (allocated once per brain)
    if not brain._dh then
        brain._dh = ffi.new("double[?]", nGru)
        brain._dRh = ffi.new("double[?]", nGru)
        brain._dh1 = ffi.new("double[?]", nHid)
        brain._ds = ffi.new("double[?]", nHid)
    end
    local dh, dRh, dh1, ds = brain._dh, brain._dRh, brain._dh1, brain._ds
    for i = 0, nGru - 1 do dh[i] = 0.0; dRh[i] = 0.0 end
    for i = 0, nHid - 1 do dh1[i] = 0.0 end

    local loss = 0.0
    local wOutOff, wSkipOff, bOutOff = L.wOut, L.wSkip, L.bOut
    for j = 0, nOut - 1 do
        local lw = lossWeight and lossWeight[j] or 1.0
        local diff = out[j] - targetOut[j]
        loss = loss + 0.5 * lw * diff * diff
        local dtanh = 1.0 - out[j] * out[j]
        if not useExactTanhGrad and dtanh < 0.15 then dtanh = 0.15 end
        local dPre = lw * diff * dtanh
        grad[bOutOff + j] = grad[bOutOff + j] + dPre

        local skipOff = wSkipOff + j * nIn
        for i = 0, nIn - 1 do
            grad[skipOff + i] = grad[skipOff + i] + dPre * inp[i]
        end
        local rowOff = wOutOff + j * nGru
        for i = 0, nGru - 1 do
            grad[rowOff + i] = grad[rowOff + i] + dPre * h[i]
            dh[i] = dh[i] + w[rowOff + i] * dPre
        end
    end

    -- Backprop through GRU candidate (h = (1-z)*hPrev + z*cand)
    local wzOff, bzOff = L.wz, L.bz
    local wrOff, brOff = L.wr, L.br
    local whOff, bhOff = L.wh, L.bh
    for j = 0, nGru - 1 do
        local z = zGate[j]
        local c = cand[j]
        local dCand = dh[j] * z * (1.0 - c * c)
        grad[bhOff + j] = grad[bhOff + j] + dCand
        local rOffH = whOff + j * gruIn
        for i = 0, nHid - 1 do
            grad[rOffH + i] = grad[rOffH + i] + dCand * h1[i]
            dh1[i] = dh1[i] + w[rOffH + i] * dCand
        end
        for i = 0, nGru - 1 do
            grad[rOffH + nHid + i] = grad[rOffH + nHid + i] + dCand * rh[i]
            dRh[i] = dRh[i] + w[rOffH + nHid + i] * dCand
        end
    end

    -- Backprop through GRU update (z) & reset (r) gates
    for j = 0, nGru - 1 do
        local z = zGate[j]
        local r = rGate[j]
        local dz = dh[j] * (cand[j] - hPrev[j]) * z * (1.0 - z)
        local dr = dRh[j] * hPrev[j] * r * (1.0 - r)
        grad[bzOff + j] = grad[bzOff + j] + dz
        grad[brOff + j] = grad[brOff + j] + dr
        local rOffZ = wzOff + j * gruIn
        local rOffR = wrOff + j * gruIn
        for i = 0, nHid - 1 do
            local v = h1[i]
            grad[rOffZ + i] = grad[rOffZ + i] + dz * v
            grad[rOffR + i] = grad[rOffR + i] + dr * v
            dh1[i] = dh1[i] + w[rOffZ + i] * dz + w[rOffR + i] * dr
        end
        for i = 0, nGru - 1 do
            local hp = hPrev[i]
            grad[rOffZ + nHid + i] = grad[rOffZ + nHid + i] + dz * hp
            grad[rOffR + nHid + i] = grad[rOffR + nHid + i] + dr * hp
        end
    end

    -- Backprop through Layer 1 tanh + exact RMSNorm Jacobian
    local gOff, w1Off, b1Off = L.lnGain, L.w1, L.b1
    local dotSum = 0.0
    for j = 0, nHid - 1 do
        local du = dh1[j] * (1.0 - h1[j] * h1[j])
        grad[gOff + j] = grad[gOff + j] + du * z1[j] * invRms
        local dsv = du * w[gOff + j]
        ds[j] = dsv
        dotSum = dotSum + dsv * z1[j]
    end
    local rmsScale = (invRms * invRms) * (dotSum / nHid)
    for j = 0, nHid - 1 do
        local dz1 = invRms * (ds[j] - z1[j] * rmsScale)
        grad[b1Off + j] = grad[b1Off + j] + dz1
        local rowOff = w1Off + j * nIn
        for i = 0, nIn - 1 do
            grad[rowOff + i] = grad[rowOff + i] + dz1 * inp[i]
        end
    end

    return loss
end

-- Applies one AdamW *descent* step using accumulated gradient `grad / sampleCount`.
-- When `anchorPull > 0` and `opt.anchorWeights` is set, pulls elastically toward the prior checkpoint instead of 0.
function NNEngine.applyAdamWGrad(opt, grad, lr, sampleCount, anchorPull)
    local n = opt.n
    local invCount = 1.0 / math.max(1, sampleCount or 1)
    local gradSq = 0.0
    for i = 0, n - 1 do
        local gi = grad[i] * invCount
        grad[i] = gi
        gradSq = gradSq + gi * gi
    end
    local maxNorm = Constants.NN_ES_GRAD_CLIP or 5.0
    if gradSq > maxNorm * maxNorm then
        local scale = maxNorm / math.sqrt(gradSq)
        for i = 0, n - 1 do
            grad[i] = grad[i] * scale
        end
    end
    opt.step = (opt.step or 0) + 1
    local b1, b2, eps = 0.9, 0.999, 1e-8
    local bc1 = 1.0 - (b1 ^ opt.step)
    local bc2 = 1.0 - (b2 ^ opt.step)
    local anchor = (anchorPull and anchorPull > 0) and opt.anchorWeights or nil
    local mean, m, v = opt.mean, opt.m, opt.v
    local sqrt = math.sqrt
    if anchor then
        local pull = lr * anchorPull
        for i = 0, n - 1 do
            local g = grad[i]
            local mi = b1 * m[i] + (1.0 - b1) * g
            local vi = b2 * v[i] + (1.0 - b2) * g * g
            m[i] = mi
            v[i] = vi
            local wCur = mean[i]
            mean[i] = wCur - pull * (wCur - anchor[i]) - lr * (mi / bc1) / (sqrt(vi / bc2) + eps)
        end
    else
        local decayKeep = 1.0 - lr * (Constants.NN_WEIGHT_DECAY or 0.0005)
        for i = 0, n - 1 do
            local g = grad[i]
            local mi = b1 * m[i] + (1.0 - b1) * g
            local vi = b2 * v[i] + (1.0 - b2) * g * g
            m[i] = mi
            v[i] = vi
            mean[i] = mean[i] * decayKeep - lr * (mi / bc1) / (sqrt(vi / bc2) + eps)
        end
    end
end

return NNEngine
