-- =============================================================================
-- SIMPLE GUIDE TO THIS FILE (src/ai/nn_engine.lua):
--   Think of this file as the creature's BRAIN + TEACHER.
--   1. BRAIN (forward): Reads 72 numbers (what the creature sees on screen),
--      runs them through a small memory loop (GRU) + a fast reflex shortcut
--      (Skip), and outputs 9 button presses (walk, jump, crouch, aim, shoot, grapple).
--   2. TEACHER (OpenAI ES): Every generation, makes 24 slightly different twin
--      copies of the brain (+noise and -noise), tests them in the arena, and
--      nudges the brain toward whichever twins scored higher.
-- =============================================================================
-- PURE LUAJIT FFI DEEP RECURRENT NEURAL ENGINE + OPENAI ES (src/ai/nn_engine.lua)
-- Zero-allocation flat float32 FFI forward pass:
--   Input (72) -> Dense+Tanh (48) -> GRU (32) + Residual Skip (72->9) -> Output+Tanh (9)
-- Total parameters: 12,225 floats (~49 KB binary checkpoint).
-- Optimizer: OpenAI Evolution Strategies (antithetic mirrored Gaussian pairs,
-- centered rank fitness shaping, AdamW decoupled weight decay).
-- =============================================================================

local ffi = require("ffi")
local Constants = require("src.config.constants")

local NNEngine = {}

local function sigmoid(x)
    if x >= 0 then
        local z = math.exp(-x)
        return 1.0 / (1.0 + z)
    else
        local z = math.exp(x)
        return z / (1.0 + z)
    end
end

function NNEngine.getLayout()
    local nIn = Constants.NN_INPUT_SIZE
    local nHid = Constants.NN_HIDDEN_SIZE
    local nGru = Constants.NN_GRU_SIZE
    local nOut = Constants.NN_OUTPUT_SIZE
    local gruIn = nHid + nGru

    local off = 0
    local w1 = off; off = off + nIn * nHid
    local b1 = off; off = off + nHid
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
        w1 = w1, b1 = b1,
        wz = wz, bz = bz,
        wr = wr, br = br,
        wh = wh, bh = bh,
        wOut = wOut, wSkip = wSkip, bOut = bOut,
        totalParams = off,
    }
end

-- Simple deterministic xorshift32 PRNG for reproducible antithetic ES noise
local function nextRand(state)
    local x = state[1]
    x = bit.bxor(x, bit.lshift(x, 13))
    x = bit.bxor(x, bit.rshift(x, 17))
    x = bit.bxor(x, bit.lshift(x, 5))
    state[1] = x
    -- Map unsigned 32-bit int to (0, 1)
    local u = (x < 0 and (x + 4294967296) or x) / 4294967296
    return u < 1e-7 and 1e-7 or (u > 0.9999999 and 0.9999999 or u)
end

local function nextGaussian(state)
    local u1 = nextRand(state)
    local u2 = nextRand(state)
    return math.sqrt(-2.0 * math.log(u1)) * math.cos(6.283185307179586 * u2)
end

function NNEngine.newWeights(seed)
    local layout = NNEngine.getLayout()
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
    initBlock(layout.wOut, layout.nGru, layout.nOut, 0.25 * math.sqrt(2.0 / (layout.nGru + layout.nOut)))
    initBlock(layout.wSkip, layout.nIn, layout.nOut, 0.10 * math.sqrt(2.0 / (layout.nIn + layout.nOut)))
    -- Negative update-gate bias (-1.0) gives smoother multi-tick GRU memory from Generation 0
    for j = 0, layout.nGru - 1 do
        w[layout.bz + j] = -1.0
    end
    return w, layout
end

function NNEngine.cloneWeights(src)
    local layout = NNEngine.getLayout()
    local dst = ffi.new("float[?]", layout.totalParams)
    ffi.copy(dst, src, layout.totalParams * 4)
    return dst
end

-- Creates a per-creature recurrent neural brain instance with reusable zero-GC scratch buffers.
function NNEngine.newBrain(weights)
    local layout = NNEngine.getLayout()
    return {
        layout = layout,
        weights = weights,
        inp = ffi.new("float[?]", layout.nIn),
        h1 = ffi.new("float[?]", layout.nHid),
        h = ffi.new("float[?]", layout.nGru),
        hNext = ffi.new("float[?]", layout.nGru),
        zGate = ffi.new("float[?]", layout.nGru),
        rGate = ffi.new("float[?]", layout.nGru),
        rh = ffi.new("float[?]", layout.nGru),
        out = ffi.new("float[?]", layout.nOut),
        decisionTimer = 0,
    }
end

function NNEngine.resetBrain(brain)
    if not brain then return end
    local nGru = brain.layout.nGru
    for i = 0, nGru - 1 do
        brain.h[i] = 0
    end
    brain.decisionTimer = 0
end

-- Executes 1 full recurrent forward pass: inp -> h1 -> GRU(h) -> out.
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
    local tanh = math.tanh

    -- 1. Dense Layer 1: inp (nIn) -> h1 (nHid)
    local w1Off, b1Off = L.w1, L.b1
    for j = 0, nHid - 1 do
        local sum = w[b1Off + j]
        local rowOff = w1Off + j * nIn
        for i = 0, nIn - 1 do
            sum = sum + w[rowOff + i] * inp[i]
        end
        h1[j] = tanh(sum)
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
        local cand = tanh(sumH)
        local z = zGate[j]
        hNext[j] = (1.0 - z) * h[j] + z * cand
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
-- BINARY CHECKPOINT PERSISTENCE (love.filesystem + CLI io fallback)
-- =============================================================================
local CHECKPOINT_BIN = "ai_brain_v1.bin"
local CHECKPOINT_META = "ai_brain_v1_meta.lua"

local function finiteOr(v, fallback)
    if type(v) == "number" and v == v and math.abs(v) < 1e30 then
        return v
    end
    return fallback
end

function NNEngine.saveCheckpoint(weights, meta)
    local layout = NNEngine.getLayout()
    local raw = ffi.string(weights, layout.totalParams * 4)
    local metaStr = string.format(
        "return { gen = %d, step = %d, stage = %d, stageGens = %d, emaFit = %.4f, emaDmgFrac = %.4f, emaWinRate = %.4f, valFit = %.4f, bestFitness = %.4f, meanFitness = %.4f, params = %d }\n",
        finiteOr(meta.gen, 0), finiteOr(meta.step, 0), finiteOr(meta.stage, 1), finiteOr(meta.stageGens, 0),
        finiteOr(meta.emaFit, 0), finiteOr(meta.emaDmgFrac, 0), finiteOr(meta.emaWinRate, 0),
        finiteOr(meta.valFit, -999), finiteOr(meta.bestFitness, -999), finiteOr(meta.meanFitness, -999), layout.totalParams
    )
    local ok = false
    if love and love.filesystem and love.filesystem.write then
        ok = love.filesystem.write(CHECKPOINT_BIN, raw) and true or false
        love.filesystem.write(CHECKPOINT_META, metaStr)
    end
    -- Also write to local project folder when running via CLI luajit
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

function NNEngine.loadCheckpoint()
    local layout = NNEngine.getLayout()
    local expectedBytes = layout.totalParams * 4
    local raw, metaStr = nil, nil

    if love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(CHECKPOINT_BIN) then
        raw = love.filesystem.read(CHECKPOINT_BIN)
        if love.filesystem.getInfo(CHECKPOINT_META) then
            metaStr = love.filesystem.read(CHECKPOINT_META)
        end
    end
    if (not raw or #raw ~= expectedBytes) then
        local f = io.open(CHECKPOINT_BIN, "rb")
        if f then
            raw = f:read("*a")
            f:close()
            local fm = io.open(CHECKPOINT_META, "r")
            if fm then metaStr = fm:read("*a"); fm:close() end
        end
    end
    if not raw or #raw ~= expectedBytes then
        return nil, nil
    end

    local weights = ffi.new("float[?]", layout.totalParams)
    ffi.copy(weights, raw, expectedBytes)
    local meta = { gen = 0, stage = 1, bestFitness = -999, meanFitness = -999 }
    if metaStr then
        local chunk = loadstring(metaStr)
        if chunk then
            local ok, parsed = pcall(chunk)
            if ok and type(parsed) == "table" then
                meta = parsed
            end
        end
    end
    return weights, meta
end

-- =============================================================================
-- OPENAI EVOLUTION STRATEGIES (ES) + ADAM OPTIMIZER
-- =============================================================================
function NNEngine.newESOptimizer(initWeights, seed)
    local layout = NNEngine.getLayout()
    local n = layout.totalParams
    local mean = initWeights and NNEngine.cloneWeights(initWeights) or NNEngine.newWeights(seed)
    return {
        n = n,
        mean = mean,
        best = NNEngine.cloneWeights(mean),
        bestFitness = -math.huge,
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
        hallOfFame = { NNEngine.cloneWeights(mean) },
    }
end

-- Generates a candidate weight buffer `opt.work = opt.mean + sign * sigma * noise(pairSeed)`
-- Uses paired Box-Muller (2 Gaussians per log/sqrt) for ~2x faster ES sampling.
function NNEngine.sampleCandidate(opt, pairSeed, sign)
    local n = opt.n
    local mean = opt.mean
    local work = opt.work
    local sigma = Constants.NN_ES_SIGMA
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

-- Updates `opt.mean` via OpenAI ES gradient estimate + Adam momentum + L2 decay.
-- `results` is an array of `{ seed = int, fitPos = num, fitNeg = num }`.
function NNEngine.applyESUpdate(opt, results)
    local numPairs = #results
    if numPairs == 0 then return 0, opt.bestFitness end

    local allFits = {}
    local sumFit = 0
    local genBestFit = -math.huge
    local genBestSeed, genBestSign = nil, 1

    for i = 1, numPairs do
        local r = results[i]
        allFits[#allFits + 1] = r.fitPos
        allFits[#allFits + 1] = r.fitNeg
        sumFit = sumFit + r.fitPos + r.fitNeg
        if r.fitPos > genBestFit then
            genBestFit = r.fitPos; genBestSeed = r.seed; genBestSign = 1
        end
        if r.fitNeg > genBestFit then
            genBestFit = r.fitNeg; genBestSeed = r.seed; genBestSign = -1
        end
    end

    local minFit = allFits[1]
    for i = 2, #allFits do
        if allFits[i] < minFit then minFit = allFits[i] end
    end
    local meanFit = sumFit / (2 * numPairs)
    if (genBestFit - minFit) < 1e-6 then
        -- All candidates tied: skip AdamW step so tie-break order never injects noise
        opt.gen = opt.gen + 1
        return meanFit, genBestFit
    end

    local ranks = computeCenteredRanks(allFits)
    local n = opt.n
    local grad = opt.grad
    for i = 0, n - 1 do grad[i] = 0 end

    local normScale = 1.0 / (2.0 * numPairs * Constants.NN_ES_SIGMA)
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

    -- Adam ascent step + gentle L2 weight decay
    opt.step = opt.step + 1
    -- Smooth inverse-time LR decay: fast early takeoff (0.02), rock-solid convergence over 1000s of gens
    local lr = Constants.NN_ES_LR / (1.0 + (opt.gen or 0) * Constants.NN_ES_LR_DECAY)
    local b1, b2, eps = 0.9, 0.999, 1e-8
    local decay = Constants.NN_WEIGHT_DECAY
    local bc1 = 1.0 - (b1 ^ opt.step)
    local bc2 = 1.0 - (b2 ^ opt.step)
    local mean, m, v = opt.mean, opt.m, opt.v

    local decayKeep = 1.0 - lr * decay
    for i = 0, n - 1 do
        local g = grad[i]
        local mi = b1 * m[i] + (1.0 - b1) * g
        local vi = b2 * v[i] + (1.0 - b2) * g * g
        m[i] = mi
        v[i] = vi
        -- AdamW decoupled weight decay prevents drift over 10,000+ generations
        mean[i] = mean[i] * decayKeep + lr * (mi / bc1) / (math.sqrt(vi / bc2) + eps)
    end

    opt.gen = opt.gen + 1
    -- In OpenAI ES, `opt.mean` IS the learned policy (averaging out noise across all pairs).
    -- `opt.best` is updated by NNTrainer via smooth multi-gen EMA so a single easy arena cannot hijack it.
    if opt.gen % Constants.NN_HOF_SAVE_INTERVAL == 0 then
        opt.hallOfFame[#opt.hallOfFame + 1] = NNEngine.cloneWeights(opt.mean)
        if #opt.hallOfFame > Constants.NN_HOF_MAX_SIZE then
            table.remove(opt.hallOfFame, 1)
        end
    end

    return meanFit, genBestFit
end

return NNEngine
