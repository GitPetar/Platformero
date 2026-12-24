local bit = require("bit")
local bxor, band, rshift, lshift = bit.bxor, bit.band, bit.rshift, bit.lshift

local Data = {}

-- Deterministic 32-bit coordinate/seed hash returning unsigned integer
function Data.hash(seed, a, b, c)
    local h = bxor(tonumber(seed) or 1337, 0x9e3779b9)
    h = bxor(h, (tonumber(a) or 0) * 374761393)
    h = bxor(h, (tonumber(b) or 0) * 668265263)
    h = bxor(h, (tonumber(c) or 0) * 2147483647)
    h = bxor(h, rshift(h, 13))
    h = h * 1274126177
    h = bxor(h, rshift(h, 16))
    return band(h, 0x7fffffff)
end

-- Seeded RNG instance (zero external deps, ultra-fast)
function Data.newRng(seed)
    local s = band(tonumber(seed) or 12345, 0x7fffffff)
    if s == 0 then s = 12345 end
    local r = { s = s }
    function r:next()
        local x = self.s
        x = bxor(x, lshift(x, 13))
        x = bxor(x, rshift(x, 17))
        x = bxor(x, lshift(x, 5))
        x = band(x, 0x7fffffff)
        self.s = x
        return x / 0x7fffffff
    end
    function r:int(a, b)
        return a + math.floor(self:next() * (b - a + 1))
    end
    function r:pick(t)
        return t[self:int(1, #t)]
    end
    return r
end

-- Tile IDs (32x32 each in a 512x32 atlas)
Data.TILE = {
    EMPTY       = 0,
    TURF        = 1,
    DIRT        = 2,
    ROCK        = 3,
    RUIN        = 4,
    METAL       = 5,
    CATWALK     = 6,  -- one-way jump-through
    HAZARD      = 7,  -- magma/acid pool
    CRYSTAL     = 8,  -- glowing decorative/light source (non-solid)
    PILLAR      = 9,  -- background ruin pillar (non-solid)
    BG_WALL     = 10, -- dark background vault wall (non-solid)
    STAIR_R     = 11, -- one-way diagonal stair ascending right
    STAIR_L     = 12, -- one-way diagonal stair ascending left
    WINDOW      = 13, -- station viewport glass (non-solid)
    DOOR_CLOSED = 14, -- sliding bulkhead door (solid)
    DOOR_OPEN   = 15, -- open bulkhead door frame (non-solid)
}

Data.SOLID_TILES = {
    [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [14] = true,
}

-- Atlas & Audio constants (zero magic numbers)
local ATLAS_SIZE = 512
local ATLAS_COLS = 16
local TILE_PX = 32
local MUSIC_VOL = 0.22

Data.BIOMES = {
    {
        id = "verdant", name = "Emerald Meadow",
        skyTop = {0.32, 0.76, 0.98}, skyBot = {0.72, 0.94, 1.00},
        tileMul = {1.00, 1.00, 1.00}, treeSet = "oak_pine",
        turf = {0.34, 0.82, 0.44}, dirt = {0.56, 0.40, 0.26},
        rock = {0.42, 0.46, 0.48}, ruin = {0.52, 0.58, 0.50},
        metal = {0.58, 0.66, 0.76}, hazard = {0.36, 0.94, 0.26},
        crystal = {0.32, 0.96, 0.80}, mtn = {0.22, 0.48, 0.42},
        planetCol = {0.28, 0.84, 0.48},
    },
    {
        id = "golden", name = "Sunlit Golden Grove",
        skyTop = {0.38, 0.68, 0.96}, skyBot = {0.98, 0.88, 0.68},
        tileMul = {1.08, 0.96, 0.78}, treeSet = "oak_palm",
        turf = {0.82, 0.72, 0.30}, dirt = {0.58, 0.40, 0.24},
        rock = {0.48, 0.42, 0.38}, ruin = {0.64, 0.52, 0.38},
        metal = {0.66, 0.62, 0.56}, hazard = {1.00, 0.52, 0.14},
        crystal = {1.00, 0.76, 0.28}, mtn = {0.42, 0.34, 0.22},
        planetCol = {0.96, 0.72, 0.24},
    },
    {
        id = "oasis", name = "Azure Oasis Coast",
        skyTop = {0.22, 0.66, 0.98}, skyBot = {0.66, 0.96, 0.98},
        tileMul = {0.88, 1.03, 1.02}, treeSet = "palm_oak",
        turf = {0.34, 0.84, 0.74}, dirt = {0.56, 0.48, 0.36},
        rock = {0.38, 0.52, 0.62}, ruin = {0.52, 0.66, 0.72},
        metal = {0.56, 0.70, 0.82}, hazard = {0.24, 0.84, 1.00},
        crystal = {0.34, 0.96, 1.00}, mtn = {0.20, 0.46, 0.58},
        planetCol = {0.38, 0.86, 0.98},
    },
    {
        id = "spring", name = "Spring Blossom Wilds",
        skyTop = {0.36, 0.72, 0.96}, skyBot = {0.88, 0.94, 0.86},
        tileMul = {0.96, 1.05, 0.88}, treeSet = "pine_oak",
        turf = {0.56, 0.88, 0.36}, dirt = {0.50, 0.38, 0.26},
        rock = {0.40, 0.48, 0.42}, ruin = {0.50, 0.60, 0.46},
        metal = {0.58, 0.66, 0.60}, hazard = {0.72, 0.98, 0.24},
        crystal = {0.84, 1.00, 0.38}, mtn = {0.26, 0.46, 0.30},
        planetCol = {0.62, 0.90, 0.34},
    },
    {
        id = "sanctuary", name = "Starlit Sanctuary",
        skyTop = {0.10, 0.16, 0.38}, skyBot = {0.28, 0.46, 0.72},
        tileMul = {0.82, 0.88, 1.06}, treeSet = "pine_oak",
        turf = {0.46, 0.58, 0.86}, dirt = {0.28, 0.32, 0.48},
        rock = {0.24, 0.28, 0.44}, ruin = {0.42, 0.46, 0.68},
        metal = {0.50, 0.56, 0.74}, hazard = {0.86, 0.34, 0.96},
        crystal = {0.78, 0.54, 1.00}, mtn = {0.14, 0.20, 0.38},
        planetCol = {0.68, 0.44, 0.98},
    },
}

Data.HUB_PALETTE = {
    id = "hub", name = "Orbital Hub Station",
    skyTop = {0.02, 0.03, 0.07}, skyBot = {0.05, 0.09, 0.16},
    turf = {0.34, 0.42, 0.52}, dirt = {0.26, 0.32, 0.40},
    rock = {0.20, 0.25, 0.34}, ruin = {0.32, 0.40, 0.52},
    metal = {0.48, 0.56, 0.68}, hazard = {0.24, 0.80, 0.98},
    crystal = {0.35, 0.92, 1.00}, mtn = {0.08, 0.12, 0.20},
    planetCol = {0.28, 0.72, 0.92},
    door = {0.88, 0.62, 0.22}, window = {0.42, 0.82, 1.00},
}

-- Economy constants (zero magic numbers for fuel/cash scaling)
Data.GLOBAL_CASH_MULTIPLIER = 1
Data.BASE_FUEL_COST = 2
Data.FUEL_SELL_RATIO = 0.25

-- 3 Fuel Versions: varying bulk space, jump power, power/space density, and cost
Data.FUELS = {
    {
        id = "crude", name = "Crude Slurry Drum", short = "Crude Drum",
        bulk = 4, power = 14,
        color = {0.78, 0.58, 0.24}, desc = "Bulky low-grade fuel (3.5 LY/bulk)",
    },
    {
        id = "refined", name = "Refined Erchius Rod", short = "Refined Rod",
        bulk = 2, power = 18,
        color = {0.26, 0.88, 0.98}, desc = "Balanced ship fuel (9.0 LY/bulk)",
    },
    {
        id = "antimatter", name = "Antimatter Micro-Core", short = "Antimatter Core",
        bulk = 1, power = 26,
        color = {0.92, 0.36, 1.00}, desc = "Ultra-dense fuel (26.0 LY/bulk)",
    },
}

Data.FUEL_BY_ID = {}
for _, f in ipairs(Data.FUELS) do
    f.cost = math.floor(f.power * Data.BASE_FUEL_COST * Data.GLOBAL_CASH_MULTIPLIER / math.sqrt(f.bulk) + 0.5)
    f.sellValue = math.floor(f.cost * Data.FUEL_SELL_RATIO)
    Data.FUEL_BY_ID[f.id] = f
end

Data.RARITIES = {
    { name = "Common",    color = {0.78, 0.82, 0.86}, mult = 1.00 },
    { name = "Uncommon",  color = {0.30, 0.88, 0.48}, mult = 1.25 },
    { name = "Rare",      color = {0.24, 0.72, 1.00}, mult = 1.55 },
    { name = "Epic",      color = {0.76, 0.42, 1.00}, mult = 1.95 },
    { name = "Legendary", color = {1.00, 0.76, 0.18}, mult = 2.45 },
}

Data.ELEMENTS = {
    { id = "kinetic", name = "Kinetic", color = {0.88, 0.92, 0.96} },
    { id = "plasma",  name = "Plasma",  color = {1.00, 0.48, 0.18} },
    { id = "cryo",    name = "Cryo",    color = {0.35, 0.88, 1.00} },
    { id = "volt",    name = "Volt",    color = {0.95, 0.92, 0.25} },
}

local RANGED_TYPES = {
    { sub = "pistol",   name = "Pistol",          bulk = 1, dmg = 11, rate = 0.24, energy = 5,  speed = 760, pellets = 1, spread = 0.04, pierce = false, blast = 0 },
    { sub = "rifle",    name = "Pulse Rifle",     bulk = 2, dmg = 14, rate = 0.15, energy = 7,  speed = 820, pellets = 1, spread = 0.05, pierce = false, blast = 0 },
    { sub = "scatter",  name = "Scattergun",      bulk = 2, dmg = 8,  rate = 0.58, energy = 16, speed = 640, pellets = 5, spread = 0.24, pierce = false, blast = 0 },
    { sub = "railgun",  name = "Railgun",         bulk = 3, dmg = 42, rate = 0.82, energy = 24, speed = 1150,pellets = 1, spread = 0.01, pierce = true,  blast = 0 },
    { sub = "launcher", name = "Plasma Launcher", bulk = 3, dmg = 34, rate = 0.76, energy = 22, speed = 500, pellets = 1, spread = 0.03, pierce = false, blast = 68 },
}

local RANGED_ALTS = {
    { id = "grenade",  name = "Frag Lob",       energy = 26, cd = 2.6, desc = "Arcing explosive grenade" },
    { id = "burst",    name = "Overdrive Burst",energy = 24, cd = 2.2, desc = "Rapid 4-shot high-speed volley" },
    { id = "emp",      name = "EMP Nova",       energy = 28, cd = 3.2, desc = "Radial shock + cryo slow" },
    { id = "recoil",   name = "Phase Recoil",   energy = 20, cd = 1.9, desc = "Heavy slug + backward dash" },
}

local MELEE_TYPES = {
    { sub = "blade",   name = "Vibro-Blade",    bulk = 1, dmg = 18, rate = 0.25, reach = 56, arc = 1.6, knock = 150 },
    { sub = "sword",   name = "Broadsword",     bulk = 2, dmg = 30, rate = 0.44, reach = 74, arc = 2.3, knock = 240 },
    { sub = "spear",   name = "Energy Spear",   bulk = 2, dmg = 26, rate = 0.36, reach = 96, arc = 0.75, knock = 190 },
    { sub = "hammer",  name = "Gravity Hammer", bulk = 3, dmg = 48, rate = 0.68, reach = 78, arc = 2.0, knock = 380 },
}

local MELEE_ALTS = {
    { id = "parry",     name = "Aegis Parry",    energy = 15, cd = 2.0, desc = "0.6s shield reflecting shots" },
    { id = "blink",     name = "Blink Strike",   energy = 22, cd = 2.4, desc = "Dash-cleave toward cursor" },
    { id = "slam",      name = "Shockwave Slam", energy = 24, cd = 2.8, desc = "Radial AoE blast + knockback" },
    { id = "whirlwind", name = "Whirlwind",      energy = 20, cd = 2.2, desc = "360-deg spinning double hit" },
}

local PREFIXES = { "Rusty", "Tactical", "Overclocked", "Nova", "Void-Forged", "Hyper", "Aegis", "Apex", "Solar", "Quantum" }

local nextItemId = 1
function Data.genId()
    nextItemId = nextItemId + 1
    return nextItemId
end
function Data.syncNextId(n)
    if n and n > nextItemId then nextItemId = n end
end

local function rollRarity(rng, threat, forceRarity)
    if forceRarity then return math.max(1, math.min(5, forceRarity)) end
    local r = rng:next() + (threat - 1) * 0.11
    if r > 1.24 then return 5
    elseif r > 1.00 then return 4
    elseif r > 0.72 then return 3
    elseif r > 0.36 then return 2
    else return 1 end
end

function Data.makeWeapon(seed, threat, forceRarity, isLoaner, forceKind, forceSub)
    threat = math.max(1, math.min(5, threat or 1))
    local rng = Data.newRng(seed)
    local rarity = isLoaner and 1 or rollRarity(rng, threat, forceRarity)
    local rm = Data.RARITIES[rarity].mult
    local tm = 1 + (threat - 1) * 0.42
    local kind = forceKind or (rng:next() < 0.55 and "ranged" or "melee")
    local elem = rng:pick(Data.ELEMENTS)
    local prefix = isLoaner and "Loaner" or rng:pick(PREFIXES)

    local w = {
        id = Data.genId(),
        slotType = "weapon",
        kind = kind,
        rarity = rarity,
        threat = threat,
        element = elem.id,
        elemName = elem.name,
        elemColor = elem.color,
        isLoaner = isLoaner and true or false,
    }

    if kind == "ranged" then
        local tpl = nil
        if forceSub then
            for _, t in ipairs(RANGED_TYPES) do if t.sub == forceSub then tpl = t break end end
        end
        tpl = tpl or rng:pick(RANGED_TYPES)
        local alt = rng:pick(RANGED_ALTS)
        w.sub = tpl.sub
        w.name = prefix .. " " .. elem.name .. " " .. tpl.name
        w.bulk = tpl.bulk
        w.damage = math.max(4, math.floor(tpl.dmg * rm * tm * (isLoaner and 0.85 or 1.0)))
        w.rate = math.max(0.09, tpl.rate * (1 - (rarity - 1) * 0.04))
        w.energy = tpl.energy
        w.speed = tpl.speed
        w.pellets = tpl.pellets
        w.spread = tpl.spread
        w.pierce = tpl.pierce
        w.blast = tpl.blast
        w.altId = alt.id
        w.altName = alt.name
        w.altEnergy = alt.energy
        w.altCd = alt.cd
        w.altDesc = alt.desc
    else
        local tpl = nil
        if forceSub then
            for _, t in ipairs(MELEE_TYPES) do if t.sub == forceSub then tpl = t break end end
        end
        tpl = tpl or rng:pick(MELEE_TYPES)
        local alt = rng:pick(MELEE_ALTS)
        w.sub = tpl.sub
        w.name = prefix .. " " .. elem.name .. " " .. tpl.name
        w.bulk = tpl.bulk
        w.damage = math.max(8, math.floor(tpl.dmg * rm * tm * (isLoaner and 0.85 or 1.0)))
        w.rate = math.max(0.18, tpl.rate * (1 - (rarity - 1) * 0.04))
        w.reach = tpl.reach + (rarity - 1) * 4
        w.arc = tpl.arc
        w.knock = tpl.knock
        w.energy = 0
        w.altId = alt.id
        w.altName = alt.name
        w.altEnergy = alt.energy
        w.altCd = alt.cd
        w.altDesc = alt.desc
    end

    w.value = isLoaner and 0 or math.floor((45 + threat * 35) * rm * (0.85 + w.bulk * 0.15))
    return w
end

function Data.makeArmor(seed, threat, forceRarity)
    threat = math.max(1, math.min(5, threat or 1))
    local rng = Data.newRng(seed)
    local rarity = rollRarity(rng, threat, forceRarity)
    local rm = Data.RARITIES[rarity].mult
    local tm = 1 + (threat - 1) * 0.35
    local names = { "Recon Rig", "Vanguard Plate", "Aegis Carapace", "Nebula Exo-Suit", "Titan Frame" }
    return {
        id = Data.genId(),
        slotType = "armor",
        name = Data.RARITIES[rarity].name .. " " .. rng:pick(names),
        rarity = rarity,
        threat = threat,
        bulk = 2,
        maxHP = math.floor(20 * rm * tm),
        maxEnergy = math.floor(15 * rm * tm),
        defense = math.floor(3 * rm * tm),
        value = math.floor((55 + threat * 40) * rm),
    }
end

local TECH_LIST = {
    { id = "doublejump", name = "Thruster Pack",    desc = "Adds mid-air Double Jump [Space]" },
    { id = "dash",       name = "Blink Dash Unit",  desc = "Invulnerable pulse dash [Shift]" },
    { id = "hover",      name = "Grav-Hover Jets",  desc = "Hold [Space] in air to hover" },
    { id = "magboots",   name = "Mag-Boost Boots",  desc = "+22% speed, jump boost & Dash [Shift]" },
}

function Data.makeTech(seed, threat, forceRarity)
    threat = math.max(1, math.min(5, threat or 1))
    local rng = Data.newRng(seed)
    local rarity = rollRarity(rng, threat, forceRarity)
    local tpl = rng:pick(TECH_LIST)
    return {
        id = Data.genId(),
        slotType = "tech",
        techId = tpl.id,
        name = tpl.name .. " Mk." .. rarity,
        desc = tpl.desc,
        rarity = rarity,
        threat = threat,
        bulk = 1,
        value = math.floor((60 + threat * 30) * Data.RARITIES[rarity].mult),
    }
end

-- Loaner armory catalog (rented into Pixels or Corporate Debt; never soft-locked)
Data.LOANER_CATALOG = {
    { kind = "ranged", sub = "pistol",  name = "Loaner Sidearm",    rent = 20 },
    { kind = "melee",  sub = "sword",   name = "Loaner Broadsword", rent = 35 },
    { kind = "ranged", sub = "scatter", name = "Loaner Scattergun", rent = 50 },
}

function Data.describeItem(item)
    if not item then return "" end
    if item.slotType == "weapon" then
        local e = item.kind == "ranged" and ("E:" .. item.energy) or "Melee"
        return string.format("DMG %d | %s | RMB:%s | Bulk %d", item.damage, e, item.altName, item.bulk)
    elseif item.slotType == "armor" then
        return string.format("+%d HP | +%d EN | +%d DEF | Bulk %d", item.maxHP, item.maxEnergy, item.defense, item.bulk)
    elseif item.slotType == "tech" then
        return string.format("%s | Bulk %d", item.desc, item.bulk)
    end
    return ""
end

-- Procedural 32x32 Tile Atlas (512x32) and 64x64 Humanoid Sprite Textures
local function putPx(img, x, y, r, g, b, a)
    if x >= 0 and y >= 0 and x < img:getWidth() and y < img:getHeight() then
        img:setPixel(x, y, r, g, b, a or 1)
    end
end

local function fillRect(img, x0, y0, w, h, r, g, b, a)
    for y = y0, y0 + h - 1 do
        for x = x0, x0 + w - 1 do
            putPx(img, x, y, r, g, b, a or 1)
        end
    end
end

function Data.buildAssets()
    local assets = { sfx = {}, tiles = nil, tileQuads = {}, auto = {}, bg = {}, props = {}, anims = {}, music = {}, humanoid = {}, bossImg = nil, lightGrad = nil }
    if not love.graphics then return assets end

    love.graphics.setDefaultFilter("nearest", "nearest")

    -- Master 512x512 Tile Atlas (16x16 = 256 slots of 32x32)
    -- Row 0 (slots 0..15): procedural fallbacks + STAIR_R/L + WINDOW + DOOR
    -- Rows 1+ (slots 16..255): blitted external pixel-art autotiles (High Forest 2.3 + Industrial Zone)
    local atlas = love.image.newImageData(ATLAS_SIZE, ATLAS_SIZE)
    local function tileBase(slot, fn)
        local ox = (slot % ATLAS_COLS) * TILE_PX
        fn(ox)
    end

    -- 1: Turf top (bright grass cap over subsoil)
    tileBase(1, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.72, 0.72, 0.72, 1)
        fillRect(atlas, ox, 0, 32, 10, 1.0, 1.0, 1.0, 1)
        for x = 0, 31, 2 do
            local d = (Data.hash(9, x, 1) % 5)
            fillRect(atlas, ox + x, 10, 2, d, 0.92, 0.92, 0.92, 1)
        end
        for y = 14, 31, 4 do
            for x = 0, 31, 4 do
                local n = (Data.hash(11, x, y) % 3) * 0.08
                fillRect(atlas, ox + x, y, 4, 4, 0.62 + n, 0.62 + n, 0.62 + n, 1)
            end
        end
    end)

    -- 2: Dirt / subsoil
    tileBase(2, function(ox)
        for y = 0, 31, 4 do
            for x = 0, 31, 4 do
                local n = (Data.hash(22, x, y) % 4) * 0.06
                fillRect(atlas, ox + x, y, 4, 4, 0.72 + n, 0.72 + n, 0.72 + n, 1)
            end
        end
        fillRect(atlas, ox + 4, 8, 6, 4, 0.56, 0.56, 0.56, 1)
        fillRect(atlas, ox + 18, 20, 6, 4, 0.56, 0.56, 0.56, 1)
    end)

    -- 3: Deep Rock
    tileBase(3, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.68, 0.68, 0.68, 1)
        for y = 0, 31, 8 do
            local shift = ((y / 8) % 2) * 8
            for x = 0, 31, 16 do
                local n = (Data.hash(33, x, y) % 4) * 0.07
                fillRect(atlas, ox + ((x + shift) % 32), y, 15, 7, 0.62 + n, 0.62 + n, 0.62 + n, 1)
            end
        end
        fillRect(atlas, ox, 0, 32, 1, 0.45, 0.45, 0.45, 1)
    end)

    -- 4: Ruin Brick
    tileBase(4, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.44, 0.44, 0.44, 1)
        fillRect(atlas, ox + 1, 1, 14, 14, 0.88, 0.88, 0.88, 1)
        fillRect(atlas, ox + 17, 1, 14, 14, 0.78, 0.78, 0.78, 1)
        fillRect(atlas, ox + 1, 17, 7, 14, 0.80, 0.80, 0.80, 1)
        fillRect(atlas, ox + 10, 17, 14, 14, 0.90, 0.90, 0.90, 1)
        fillRect(atlas, ox + 26, 17, 5, 14, 0.78, 0.78, 0.78, 1)
    end)

    -- 5: Metal Hull
    tileBase(5, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.82, 0.82, 0.82, 1)
        fillRect(atlas, ox, 0, 32, 2, 0.98, 0.98, 0.98, 1)
        fillRect(atlas, ox, 30, 32, 2, 0.45, 0.45, 0.45, 1)
        fillRect(atlas, ox + 2, 2, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 28, 2, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 2, 28, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 28, 28, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 4, 15, 24, 2, 0.58, 0.58, 0.58, 1)
    end)

    -- 6: One-Way Catwalk Platform
    tileBase(6, function(ox)
        fillRect(atlas, ox, 0, 32, 6, 0.96, 0.96, 0.96, 1)
        fillRect(atlas, ox, 6, 32, 2, 0.50, 0.50, 0.50, 1)
        for x = 0, 28, 8 do
            fillRect(atlas, ox + x + 1, 2, 4, 2, 0.40, 0.40, 0.40, 1)
        end
        fillRect(atlas, ox + 2, 8, 2, 5, 0.55, 0.55, 0.55, 1)
        fillRect(atlas, ox + 28, 8, 2, 5, 0.55, 0.55, 0.55, 1)
    end)

    -- 7: Hazard Pool (animated pulse at draw time)
    tileBase(7, function(ox)
        fillRect(atlas, ox, 6, 32, 26, 0.95, 0.95, 0.95, 0.92)
        fillRect(atlas, ox, 4, 32, 4, 1.0, 1.0, 1.0, 1)
        fillRect(atlas, ox + 5, 12, 6, 4, 0.72, 0.72, 0.72, 1)
        fillRect(atlas, ox + 19, 18, 7, 4, 0.72, 0.72, 0.72, 1)
    end)

    -- 8: Glowing Crystal Cluster
    tileBase(8, function(ox)
        fillRect(atlas, ox + 12, 8, 8, 24, 1.0, 1.0, 1.0, 0.95)
        fillRect(atlas, ox + 14, 4, 4, 6, 1.0, 1.0, 1.0, 1)
        fillRect(atlas, ox + 5, 16, 6, 16, 0.85, 0.85, 0.85, 0.92)
        fillRect(atlas, ox + 21, 14, 6, 18, 0.85, 0.85, 0.85, 0.92)
    end)

    -- 9: Ruin Support Pillar
    tileBase(9, function(ox)
        fillRect(atlas, ox + 10, 0, 12, 32, 0.65, 0.65, 0.65, 0.72)
        fillRect(atlas, ox + 12, 0, 2, 32, 0.85, 0.85, 0.85, 0.72)
        fillRect(atlas, ox + 18, 0, 2, 32, 0.45, 0.45, 0.45, 0.72)
    end)

    -- 10: Background Vault Wall
    tileBase(10, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.36, 0.36, 0.36, 0.9)
        fillRect(atlas, ox + 2, 2, 28, 28, 0.44, 0.44, 0.44, 0.9)
        fillRect(atlas, ox + 15, 0, 2, 32, 0.28, 0.28, 0.28, 0.9)
        fillRect(atlas, ox, 15, 32, 2, 0.28, 0.28, 0.28, 0.9)
    end)

    -- 11: One-way diagonal stair ascending right (industrial steel tread styling)
    tileBase(11, function(ox)
        for step = 0, 3 do
            local sy = (3 - step) * 8
            fillRect(atlas, ox + step * 8, sy, 8, 5, 0.82, 0.90, 0.98, 1)
            fillRect(atlas, ox + step * 8, sy + 5, 8, 3, 0.34, 0.42, 0.56, 1)
            fillRect(atlas, ox + step * 8, sy + 8, 8, 6, 0.52, 0.62, 0.76, 1)
        end
    end)

    -- 12: One-way diagonal stair ascending left (industrial steel tread styling)
    tileBase(12, function(ox)
        for step = 0, 3 do
            local sy = step * 8
            fillRect(atlas, ox + step * 8, sy, 8, 5, 0.82, 0.90, 0.98, 1)
            fillRect(atlas, ox + step * 8, sy + 5, 8, 3, 0.34, 0.42, 0.56, 1)
            fillRect(atlas, ox + step * 8, sy + 8, 8, 6, 0.52, 0.62, 0.76, 1)
        end
    end)

    -- 13: Station Viewport Window (non-solid glass with mullions & reflection)
    tileBase(13, function(ox)
        fillRect(atlas, ox, 0, 32, 2, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox, 30, 32, 2, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox, 0, 2, 32, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox + 30, 0, 2, 32, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox + 2, 2, 28, 28, 0.75, 0.90, 1.0, 0.26)
        fillRect(atlas, ox + 15, 2, 2, 28, 0.62, 0.66, 0.72, 0.85)
        for d = 4, 18 do
            putPx(atlas, ox + d, d + 4, 1.0, 1.0, 1.0, 0.35)
            putPx(atlas, ox + d + 1, d + 4, 1.0, 1.0, 1.0, 0.22)
        end
    end)

    -- 14: Sliding Bulkhead Door (closed, solid)
    tileBase(14, function(ox)
        fillRect(atlas, ox + 6, 0, 20, 32, 0.78, 0.78, 0.78, 1)
        fillRect(atlas, ox + 6, 0, 2, 32, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 24, 0, 2, 32, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 15, 0, 2, 32, 1.0, 1.0, 1.0, 1)
        fillRect(atlas, ox + 8, 14, 5, 4, 0.96, 0.96, 0.96, 1)
        fillRect(atlas, ox + 19, 14, 5, 4, 0.96, 0.96, 0.96, 1)
    end)

    -- 15: Sliding Bulkhead Door Frame (open, non-solid)
    tileBase(15, function(ox)
        fillRect(atlas, ox + 5, 0, 22, 5, 0.75, 0.75, 0.75, 1)
        fillRect(atlas, ox + 5, 29, 22, 3, 0.65, 0.65, 0.65, 1)
        fillRect(atlas, ox + 15, 5, 2, 24, 0.72, 0.72, 0.72, 0.18)
    end)

    -- Blit High Forest 16x16 autotiles (2x nearest-neighbor) and Industrial 32x32 tiles into atlas slots 16+
    local nextSlot = 16
    local hfData = nil
    if love.filesystem.getInfo("assets/tiles/hf_tiles.png") then
        hfData = love.image.newImageData("assets/tiles/hf_tiles.png")
    end
    local function blitHF(hfx, hfy)
        if not hfData then return 1 end
        local slot = nextSlot
        nextSlot = nextSlot + 1
        local dx0 = (slot % ATLAS_COLS) * TILE_PX
        local dy0 = math.floor(slot / ATLAS_COLS) * TILE_PX
        local sx0, sy0 = hfx * 16, hfy * 16
        for py = 0, 15 do
            for px = 0, 15 do
                local r, g, b, a = hfData:getPixel(sx0 + px, sy0 + py)
                local ox, oy = dx0 + px * 2, dy0 + py * 2
                atlas:setPixel(ox,     oy,     r, g, b, a)
                atlas:setPixel(ox + 1, oy,     r, g, b, a)
                atlas:setPixel(ox,     oy + 1, r, g, b, a)
                atlas:setPixel(ox + 1, oy + 1, r, g, b, a)
            end
        end
        return slot
    end
    local function blitInd(filename)
        local path = "assets/tiles/" .. filename
        if not love.filesystem.getInfo(path) then return 5 end
        local id = love.image.newImageData(path)
        local slot = nextSlot
        nextSlot = nextSlot + 1
        local dx0 = (slot % ATLAS_COLS) * TILE_PX
        local dy0 = math.floor(slot / ATLAS_COLS) * TILE_PX
        for py = 0, TILE_PX - 1 do
            for px = 0, TILE_PX - 1 do
                local r, g, b, a = id:getPixel(px, py)
                atlas:setPixel(dx0 + px, dy0 + py, r, g, b, a)
            end
        end
        return slot
    end

    if hfData then
        assets.auto = {
            -- Lush overhanging grass blade caps (hf row 0)
            grassCapL = blitHF(0, 0),
            grassCapM = { blitHF(1, 0), blitHF(2, 0), blitHF(3, 0) },
            grassCapR = blitHF(4, 0),
            -- Turf top row (hf row 1)
            turfTL = blitHF(0, 1),
            turfM  = { blitHF(1, 1), blitHF(2, 1), blitHF(3, 1) },
            turfTR = blitHF(4, 1),
            -- Earth / subsoil 9-slice (hf rows 2..4)
            earthL  = { blitHF(0, 2), blitHF(0, 3) },
            earthC  = { blitHF(1, 2), blitHF(2, 2), blitHF(3, 2), blitHF(1, 3), blitHF(2, 3), blitHF(3, 3) },
            earthR  = { blitHF(4, 2), blitHF(4, 3) },
            earthBL = blitHF(0, 4),
            earthB  = { blitHF(1, 4), blitHF(2, 4), blitHF(3, 4) },
            earthBR = blitHF(4, 4),
            -- Deep rock / cavern 9-slice (hf rows 6..9)
            rockTL = blitHF(0, 6),
            rockT  = { blitHF(1, 6), blitHF(2, 6), blitHF(3, 6) },
            rockTR = blitHF(4, 6),
            rockL  = { blitHF(0, 7), blitHF(0, 8) },
            rockC  = { blitHF(1, 7), blitHF(2, 7), blitHF(3, 7), blitHF(1, 8), blitHF(2, 8), blitHF(3, 8) },
            rockR  = { blitHF(4, 7), blitHF(4, 8) },
            rockBL = blitHF(0, 9),
            rockB  = { blitHF(1, 9), blitHF(2, 9), blitHF(3, 9) },
            rockBR = blitHF(4, 9),
            -- Ancient ruin bricks & pillars
            ruinC  = { blitHF(10, 12), blitHF(11, 12), blitHF(12, 12), blitHF(10, 13), blitHF(11, 13), blitHF(12, 13) },
            pillar = { blitHF(10, 14), blitHF(10, 15), blitHF(10, 16) },
            -- Planet wooden/stone catwalk
            woodPlat = { l = blitHF(5, 6), m = blitHF(6, 6), r = blitHF(7, 6) },
            -- Industrial steel hull 9-slice, catwalk, hazard, pillar & bg wall
            metalTL = blitInd("ind_04.png"),
            metalT  = { blitInd("ind_05.png"), blitInd("ind_07.png"), blitInd("ind_08.png") },
            metalTR = blitInd("ind_06.png"),
            metalL  = blitInd("ind_13.png"),
            metalC  = { blitInd("ind_14.png"), blitInd("ind_16.png"), blitInd("ind_17.png") },
            metalR  = blitInd("ind_15.png"),
            metalBL = blitInd("ind_22.png"),
            metalB  = blitInd("ind_23.png"),
            metalBR = blitInd("ind_24.png"),
            indPlat = { l = blitInd("ind_74.png"), m = blitInd("ind_75.png"), r = blitInd("ind_76.png") },
            indBg   = { blitInd("ind_14.png"), blitInd("ind_16.png") },
            indPillar = blitInd("ind_61.png"),
            hazard  = blitInd("ind_54.png"),
        }
    end

    assets.tiles = love.graphics.newImage(atlas)
    for i = 0, (ATLAS_COLS * ATLAS_COLS) - 1 do
        local qx = (i % ATLAS_COLS) * TILE_PX
        local qy = math.floor(i / ATLAS_COLS) * TILE_PX
        assets.tileQuads[i] = love.graphics.newQuad(qx, qy, TILE_PX, TILE_PX, ATLAS_SIZE, ATLAS_SIZE)
    end

    -- External asset loaders (parallax backgrounds, props, multi-frame sprite strips & music)
    local function loadImg(path)
        if love.filesystem.getInfo(path) then return love.graphics.newImage(path) end
        return nil
    end
    local function loadStrip(path, fw, fh)
        local img = loadImg(path)
        if not img then return nil end
        local iw, ih = img:getDimensions()
        local n = math.max(1, math.floor(iw / fw))
        local quads = {}
        for i = 1, n do
            quads[i] = love.graphics.newQuad((i - 1) * fw, 0, fw, fh, iw, ih)
        end
        return { img = img, quads = quads, n = n, fw = fw, fh = fh }
    end

    assets.bg = {
        sunnyBack  = loadImg("assets/bg/sunny_back.png"),
        clouds     = loadImg("assets/bg/clouds.png"),
        farGrounds = loadImg("assets/bg/far_grounds.png"),
        pineBg     = loadImg("assets/bg/pine_bg.png"),
    }
    assets.props = {
        treeOak  = loadImg("assets/props/tree_oak.png"),
        treePine = loadImg("assets/props/tree_pine.png"),
        treePalm = loadImg("assets/props/tree_palm.png"),
        bush     = loadImg("assets/props/bush.png"),
        rock1    = loadImg("assets/props/rock1.png"),
        rock2    = loadImg("assets/props/rock2.png"),
        shrooms  = loadImg("assets/props/shrooms.png"),
        locker   = loadImg("assets/props/locker.png"),
        barrel1  = loadImg("assets/props/barrel1.png"),
        barrel2  = loadImg("assets/props/barrel2.png"),
        box1     = loadImg("assets/props/box1.png"),
        box2     = loadImg("assets/props/box2.png"),
        bench    = loadImg("assets/props/bench.png"),
        door     = loadStrip("assets/props/door_entry.png", 32, 64),
        chest    = loadStrip("assets/props/chest_anim.png", 32, 32),
        screen   = loadStrip("assets/props/screen_anim.png", 32, 42),
        platform = loadStrip("assets/props/platform_anim.png", 32, 32),
    }
    assets.anims = {
        playerIdle   = loadStrip("assets/chars/p_idle.png", 128, 96),
        playerRun    = loadStrip("assets/chars/p_run.png", 128, 96),
        playerJump   = loadStrip("assets/chars/p_jump.png", 128, 96),
        playerFall   = loadStrip("assets/chars/p_fall.png", 128, 96),
        playerHurt   = loadStrip("assets/chars/p_hurt.png", 128, 96),
        playerAttack = loadStrip("assets/chars/p_attack.png", 128, 96),
        hfIdle       = loadStrip("assets/chars/hf_idle.png", 64, 80),
        hfRun        = loadStrip("assets/chars/hf_run.png", 80, 80),
        hfAttack     = loadStrip("assets/chars/hf_attack.png", 96, 80),
        raider       = loadStrip("assets/chars/e_raider.png", 80, 64),
        fox          = loadStrip("assets/chars/e_fox.png", 80, 48),
        boarIdle     = loadStrip("assets/chars/e_boar_idle.png", 48, 32),
        boarRun      = loadStrip("assets/chars/e_boar_run.png", 48, 32),
        beeFly       = loadStrip("assets/chars/e_bee_fly.png", 64, 64),
        fxExplode    = loadStrip("assets/fx/fx_explode.png", 40, 41),
        fxPickup     = loadStrip("assets/fx/fx_pickup.png", 32, 32),
    }

    -- 64x64 Humanoid Sprite Frames (Player + Raider base rig)
    local function makeHumanoid(suitR, suitG, suitB, trimR, trimG, trimB, visorR, visorG, visorB, frame)
        local im = love.image.newImageData(64, 64)
        -- Backpack (behind torso)
        fillRect(im, 18, 24, 8, 18, suitR * 0.65, suitG * 0.65, suitB * 0.65, 1)
        fillRect(im, 20, 26, 4, 5, visorR, visorG, visorB, 0.9)
        -- Legs (64x64 frame: feet rest at y = 60)
        local lOff = frame == 1 and -4 or (frame == 2 and 4 or 0)
        local rOff = -lOff
        if frame == 3 then lOff = -3; rOff = 5 end
        -- Back leg
        fillRect(im, 27 + rOff, 42, 7, 15, suitR * 0.62, suitG * 0.62, suitB * 0.62, 1)
        fillRect(im, 27 + rOff, 55, 9, 5, 0.22, 0.24, 0.28, 1)
        -- Front leg
        fillRect(im, 29 + lOff, 42, 7, 15, suitR * 0.85, suitG * 0.85, suitB * 0.85, 1)
        fillRect(im, 29 + lOff, 55, 9, 5, 0.28, 0.30, 0.36, 1)
        -- Torso & chest armor
        fillRect(im, 24, 24, 16, 20, suitR, suitG, suitB, 1)
        fillRect(im, 26, 26, 12, 8, trimR, trimG, trimB, 1)
        fillRect(im, 24, 38, 16, 4, 0.22, 0.24, 0.28, 1) -- belt
        -- Helmet (oversized Starbound-inspired readability inside 64x64)
        fillRect(im, 22, 6, 20, 18, suitR * 1.05, suitG * 1.05, suitB * 1.05, 1)
        fillRect(im, 24, 4, 16, 2, trimR, trimG, trimB, 1)
        fillRect(im, 28, 11, 14, 7, visorR, visorG, visorB, 1) -- glowing visor facing right
        fillRect(im, 32, 12, 6, 2, 1, 1, 1, 0.75) -- specular highlight
        -- Shoulder pad
        fillRect(im, 25, 24, 8, 6, trimR, trimG, trimB, 1)
        return love.graphics.newImage(im)
    end

    assets.humanoid.player = {
        [0] = makeHumanoid(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 0),
        [1] = makeHumanoid(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 1),
        [2] = makeHumanoid(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 2),
        [3] = makeHumanoid(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 3),
    }
    assets.humanoid.raider = {
        [0] = makeHumanoid(0.46, 0.18, 0.22, 0.72, 0.28, 0.22, 1.00, 0.24, 0.18, 0),
        [1] = makeHumanoid(0.46, 0.18, 0.22, 0.72, 0.28, 0.22, 1.00, 0.24, 0.18, 1),
        [2] = makeHumanoid(0.46, 0.18, 0.22, 0.72, 0.28, 0.22, 1.00, 0.24, 0.18, 2),
    }
    assets.humanoid.guardian = {
        [0] = makeHumanoid(0.24, 0.22, 0.32, 0.88, 0.32, 0.96, 1.00, 0.74, 0.18, 0),
        [1] = makeHumanoid(0.24, 0.22, 0.32, 0.88, 0.32, 0.96, 1.00, 0.74, 0.18, 1),
    }
    -- Friendly Hub Station NPCs
    assets.humanoid.med   = { [0] = makeHumanoid(0.84, 0.89, 0.95, 0.20, 0.78, 0.90, 0.32, 0.98, 1.00, 0) }
    assets.humanoid.depot = { [0] = makeHumanoid(0.46, 0.38, 0.24, 0.92, 0.64, 0.18, 0.98, 0.82, 0.28, 0) }
    assets.humanoid.qol   = { [0] = makeHumanoid(0.32, 0.26, 0.52, 0.95, 0.76, 0.22, 0.55, 0.92, 1.00, 0) }

    -- 128x128 Final Boss: The Sovereign Architect (Mech-Titan)
    local b = love.image.newImageData(128, 128)
    fillRect(b, 30, 22, 68, 66, 0.22, 0.16, 0.30, 1)
    fillRect(b, 14, 24, 22, 42, 0.42, 0.24, 0.58, 1) -- L shoulder
    fillRect(b, 92, 24, 22, 42, 0.42, 0.24, 0.58, 1) -- R shoulder
    fillRect(b, 38, 30, 52, 46, 0.32, 0.22, 0.44, 1)
    fillRect(b, 50, 40, 28, 24, 0.98, 0.28, 0.88, 1) -- singularity core
    fillRect(b, 58, 48, 12, 8, 1.0, 0.92, 1.0, 1)
    fillRect(b, 44, 6, 40, 20, 0.46, 0.34, 0.62, 1) -- head crown
    fillRect(b, 48, 12, 32, 7, 1.0, 0.82, 0.18, 1)  -- visor
    fillRect(b, 32, 88, 22, 34, 0.24, 0.20, 0.34, 1)
    fillRect(b, 74, 88, 22, 34, 0.24, 0.20, 0.34, 1)
    assets.bossImg = love.graphics.newImage(b)

    -- Soft radial light sprite (64x64) for underground flashlight lighting
    local lg = love.image.newImageData(64, 64)
    for y = 0, 63 do
        for x = 0, 63 do
            local dx, dy = (x - 31.5) / 31.5, (y - 31.5) / 31.5
            local d = math.sqrt(dx * dx + dy * dy)
            local a = math.max(0, 1 - d)
            a = a * a
            lg:setPixel(x, y, 1, 1, 1, a)
        end
    end
    assets.lightGrad = love.graphics.newImage(lg)

    -- Tiny synthesized retro sci-fi SFX (< 120 KB total RAM)
    if love.sound and love.audio then
        local function makeSfx(dur, fn)
            local sr = 16000
            local n = math.floor(sr * dur)
            local sd = love.sound.newSoundData(n, sr, 16, 1)
            for i = 0, n - 1 do
                local t = i / sr
                local p = i / n
                local v = fn(t, p) * (1 - p) * 0.25
                sd:setSample(i, math.max(-1, math.min(1, v)))
            end
            return love.audio.newSource(sd, "static")
        end
        assets.sfx.shoot     = makeSfx(0.11, function(t, p) return math.sin(2 * math.pi * (880 - 520 * p) * t) end)
        assets.sfx.melee     = makeSfx(0.14, function(t, p) return (math.random() * 2 - 1) * 0.6 + math.sin(2 * math.pi * (240 - 140 * p) * t) * 0.4 end)
        assets.sfx.alt       = makeSfx(0.20, function(t, p) return math.sin(2 * math.pi * (320 + 480 * p) * t) end)
        assets.sfx.hit       = makeSfx(0.08, function(t, p) return (math.random() * 2 - 1) * 0.8 end)
        assets.sfx.jump      = makeSfx(0.12, function(t, p) return math.sin(2 * math.pi * (180 + 260 * p) * t) end)
        assets.sfx.portal    = makeSfx(0.32, function(t, p) return math.sin(2 * math.pi * (220 + 660 * p) * t) * 0.8 end)
        assets.sfx.cash      = makeSfx(0.16, function(t, p) return math.sin(2 * math.pi * (p < 0.5 and 660 or 990) * t) end)
        assets.sfx.explosion = makeSfx(0.28, function(t, p) return (math.random() * 2 - 1) * (1 - p) + math.sin(2 * math.pi * 65 * t) * 0.5 end)
        assets.sfx.levelup   = makeSfx(0.35, function(t, p) local f = p < 0.33 and 440 or (p < 0.66 and 554 or 659); return math.sin(2 * math.pi * f * t) end)
        assets.sfx.swap      = makeSfx(0.09, function(t, p) return math.sin(2 * math.pi * (400 - 120 * p) * t) * 0.5 end)

        -- Streaming ambient music themes
        if love.filesystem.getInfo("assets/music/hub_theme.ogg") then
            assets.music.hub = love.audio.newSource("assets/music/hub_theme.ogg", "stream")
            assets.music.hub:setLooping(true)
            assets.music.hub:setVolume(MUSIC_VOL)
        end
        if love.filesystem.getInfo("assets/music/world_theme.ogg") then
            assets.music.world = love.audio.newSource("assets/music/world_theme.ogg", "stream")
            assets.music.world:setLooping(true)
            assets.music.world:setVolume(MUSIC_VOL)
        end
    end

    return assets
end

function Data.playSfx(assets, name)
    if assets and assets.sfx and assets.sfx[name] then
        local src = assets.sfx[name]
        src:stop()
        src:play()
    end
end

return Data
