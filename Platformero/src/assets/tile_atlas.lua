-- Builds the master 512x512 tile atlas (procedural Row 0 + external autotiles in Rows 1+).
local Constants = require("src.config.constants")
local Random = require("src.core.random")

local TileAtlas = {}

local function putPixel(imageData, x, y, r, g, b, a)
    if x >= 0 and y >= 0 and x < imageData:getWidth() and y < imageData:getHeight() then
        imageData:setPixel(x, y, r, g, b, a or 1)
    end
end

local function fillRect(imageData, startX, startY, width, height, r, g, b, a)
    for y = startY, startY + height - 1 do
        for x = startX, startX + width - 1 do
            putPixel(imageData, x, y, r, g, b, a or 1)
        end
    end
end

local function drawProceduralRow(atlas)
    local tilePx = Constants.TILE_SIZE
    local cols = Constants.ATLAS_COLUMNS

    local function drawSlot(slotIndex, drawFn)
        local originX = (slotIndex % cols) * tilePx
        drawFn(originX)
    end

    -- 1: Turf top
    drawSlot(1, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.72, 0.72, 0.72, 1)
        fillRect(atlas, ox, 0, 32, 10, 1.0, 1.0, 1.0, 1)
        for x = 0, 31, 2 do
            local drop = Random.makeHash(9, x, 1) % 5
            fillRect(atlas, ox + x, 10, 2, drop, 0.92, 0.92, 0.92, 1)
        end
        for y = 14, 31, 4 do
            for x = 0, 31, 4 do
                local shade = 0.62 + (Random.makeHash(11, x, y) % 3) * 0.08
                fillRect(atlas, ox + x, y, 4, 4, shade, shade, shade, 1)
            end
        end
    end)

    -- 2: Dirt
    drawSlot(2, function(ox)
        for y = 0, 31, 4 do
            for x = 0, 31, 4 do
                local shade = 0.72 + (Random.makeHash(22, x, y) % 4) * 0.06
                fillRect(atlas, ox + x, y, 4, 4, shade, shade, shade, 1)
            end
        end
        fillRect(atlas, ox + 4, 8, 6, 4, 0.56, 0.56, 0.56, 1)
        fillRect(atlas, ox + 18, 20, 6, 4, 0.56, 0.56, 0.56, 1)
    end)

    -- 3: Rock
    drawSlot(3, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.68, 0.68, 0.68, 1)
        for y = 0, 31, 8 do
            local shift = ((y / 8) % 2) * 8
            for x = 0, 31, 16 do
                local shade = 0.62 + (Random.makeHash(33, x, y) % 4) * 0.07
                fillRect(atlas, ox + ((x + shift) % 32), y, 15, 7, shade, shade, shade, 1)
            end
        end
        fillRect(atlas, ox, 0, 32, 1, 0.45, 0.45, 0.45, 1)
    end)

    -- 4: Ruin brick
    drawSlot(4, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.44, 0.44, 0.44, 1)
        fillRect(atlas, ox + 1, 1, 14, 14, 0.88, 0.88, 0.88, 1)
        fillRect(atlas, ox + 17, 1, 14, 14, 0.78, 0.78, 0.78, 1)
        fillRect(atlas, ox + 1, 17, 7, 14, 0.80, 0.80, 0.80, 1)
        fillRect(atlas, ox + 10, 17, 14, 14, 0.90, 0.90, 0.90, 1)
        fillRect(atlas, ox + 26, 17, 5, 14, 0.78, 0.78, 0.78, 1)
    end)

    -- 5: Metal hull
    drawSlot(5, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.82, 0.82, 0.82, 1)
        fillRect(atlas, ox, 0, 32, 2, 0.98, 0.98, 0.98, 1)
        fillRect(atlas, ox, 30, 32, 2, 0.45, 0.45, 0.45, 1)
        fillRect(atlas, ox + 2, 2, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 28, 2, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 2, 28, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 28, 28, 2, 2, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 4, 15, 24, 2, 0.58, 0.58, 0.58, 1)
    end)

    -- 6: One-way catwalk
    drawSlot(6, function(ox)
        fillRect(atlas, ox, 0, 32, 6, 0.96, 0.96, 0.96, 1)
        fillRect(atlas, ox, 6, 32, 2, 0.50, 0.50, 0.50, 1)
        for x = 0, 28, 8 do
            fillRect(atlas, ox + x + 1, 2, 4, 2, 0.40, 0.40, 0.40, 1)
        end
        fillRect(atlas, ox + 2, 8, 2, 5, 0.55, 0.55, 0.55, 1)
        fillRect(atlas, ox + 28, 8, 2, 5, 0.55, 0.55, 0.55, 1)
    end)

    -- 7: Hazard pool
    drawSlot(7, function(ox)
        fillRect(atlas, ox, 6, 32, 26, 0.95, 0.95, 0.95, 0.92)
        fillRect(atlas, ox, 4, 32, 4, 1.0, 1.0, 1.0, 1)
        fillRect(atlas, ox + 5, 12, 6, 4, 0.72, 0.72, 0.72, 1)
        fillRect(atlas, ox + 19, 18, 7, 4, 0.72, 0.72, 0.72, 1)
    end)

    -- 8: Glowing crystal
    drawSlot(8, function(ox)
        fillRect(atlas, ox + 12, 8, 8, 24, 1.0, 1.0, 1.0, 0.95)
        fillRect(atlas, ox + 14, 4, 4, 6, 1.0, 1.0, 1.0, 1)
        fillRect(atlas, ox + 5, 16, 6, 16, 0.85, 0.85, 0.85, 0.92)
        fillRect(atlas, ox + 21, 14, 6, 18, 0.85, 0.85, 0.85, 0.92)
    end)

    -- 9: Ruin pillar
    drawSlot(9, function(ox)
        fillRect(atlas, ox + 10, 0, 12, 32, 0.65, 0.65, 0.65, 0.72)
        fillRect(atlas, ox + 12, 0, 2, 32, 0.85, 0.85, 0.85, 0.72)
        fillRect(atlas, ox + 18, 0, 2, 32, 0.45, 0.45, 0.45, 0.72)
    end)

    -- 10: Background vault wall
    drawSlot(10, function(ox)
        fillRect(atlas, ox, 0, 32, 32, 0.36, 0.36, 0.36, 0.9)
        fillRect(atlas, ox + 2, 2, 28, 28, 0.44, 0.44, 0.44, 0.9)
        fillRect(atlas, ox + 15, 0, 2, 32, 0.28, 0.28, 0.28, 0.9)
        fillRect(atlas, ox, 15, 32, 2, 0.28, 0.28, 0.28, 0.9)
    end)

    -- 11: Diagonal stair up-right
    drawSlot(11, function(ox)
        for step = 0, 3 do
            local sy = (3 - step) * 8
            fillRect(atlas, ox + step * 8, sy, 8, 5, 0.82, 0.90, 0.98, 1)
            fillRect(atlas, ox + step * 8, sy + 5, 8, 3, 0.34, 0.42, 0.56, 1)
            fillRect(atlas, ox + step * 8, sy + 8, 8, 6, 0.52, 0.62, 0.76, 1)
        end
    end)

    -- 12: Diagonal stair up-left
    drawSlot(12, function(ox)
        for step = 0, 3 do
            local sy = step * 8
            fillRect(atlas, ox + step * 8, sy, 8, 5, 0.82, 0.90, 0.98, 1)
            fillRect(atlas, ox + step * 8, sy + 5, 8, 3, 0.34, 0.42, 0.56, 1)
            fillRect(atlas, ox + step * 8, sy + 8, 8, 6, 0.52, 0.62, 0.76, 1)
        end
    end)

    -- 13: Station viewport window
    drawSlot(13, function(ox)
        fillRect(atlas, ox, 0, 32, 2, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox, 30, 32, 2, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox, 0, 2, 32, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox + 30, 0, 2, 32, 0.68, 0.68, 0.68, 1)
        fillRect(atlas, ox + 2, 2, 28, 28, 0.75, 0.90, 1.0, 0.26)
        fillRect(atlas, ox + 15, 2, 2, 28, 0.62, 0.66, 0.72, 0.85)
        for d = 4, 18 do
            putPixel(atlas, ox + d, d + 4, 1.0, 1.0, 1.0, 0.35)
            putPixel(atlas, ox + d + 1, d + 4, 1.0, 1.0, 1.0, 0.22)
        end
    end)

    -- 14: Closed bulkhead door
    drawSlot(14, function(ox)
        fillRect(atlas, ox + 6, 0, 20, 32, 0.78, 0.78, 0.78, 1)
        fillRect(atlas, ox + 6, 0, 2, 32, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 24, 0, 2, 32, 0.38, 0.38, 0.38, 1)
        fillRect(atlas, ox + 15, 0, 2, 32, 1.0, 1.0, 1.0, 1)
        fillRect(atlas, ox + 8, 14, 5, 4, 0.96, 0.96, 0.96, 1)
        fillRect(atlas, ox + 19, 14, 5, 4, 0.96, 0.96, 0.96, 1)
    end)

    -- 15: Open bulkhead door frame
    drawSlot(15, function(ox)
        fillRect(atlas, ox + 5, 0, 22, 5, 0.75, 0.75, 0.75, 1)
        fillRect(atlas, ox + 5, 29, 22, 3, 0.65, 0.65, 0.65, 1)
        fillRect(atlas, ox + 15, 5, 2, 24, 0.72, 0.72, 0.72, 0.18)
    end)
end

local function blitExternalAutotiles(atlas)
    if not love.filesystem.getInfo("assets/tiles/hf_tiles.png") then
        return {}
    end

    local tilePx = Constants.TILE_SIZE
    local cols = Constants.ATLAS_COLUMNS
    local nextSlot = 16
    local hfData = love.image.newImageData("assets/tiles/hf_tiles.png")

    local function blitHighForest(cellX, cellY)
        local slot = nextSlot
        nextSlot = nextSlot + 1
        local destX0 = (slot % cols) * tilePx
        local destY0 = math.floor(slot / cols) * tilePx
        local srcX0 = cellX * 16
        local srcY0 = cellY * 16
        for py = 0, 15 do
            for px = 0, 15 do
                local r, g, b, a = hfData:getPixel(srcX0 + px, srcY0 + py)
                local dx, dy = destX0 + px * 2, destY0 + py * 2
                atlas:setPixel(dx,     dy,     r, g, b, a)
                atlas:setPixel(dx + 1, dy,     r, g, b, a)
                atlas:setPixel(dx,     dy + 1, r, g, b, a)
                atlas:setPixel(dx + 1, dy + 1, r, g, b, a)
            end
        end
        return slot
    end

    local function blitIndustrial(filename)
        local path = "assets/tiles/" .. filename
        if not love.filesystem.getInfo(path) then
            return 5
        end
        local imgData = love.image.newImageData(path)
        local slot = nextSlot
        nextSlot = nextSlot + 1
        local destX0 = (slot % cols) * tilePx
        local destY0 = math.floor(slot / cols) * tilePx
        for py = 0, tilePx - 1 do
            for px = 0, tilePx - 1 do
                local r, g, b, a = imgData:getPixel(px, py)
                atlas:setPixel(destX0 + px, destY0 + py, r, g, b, a)
            end
        end
        return slot
    end

    return {
        grassCapL = blitHighForest(0, 0),
        grassCapM = { blitHighForest(1, 0), blitHighForest(2, 0), blitHighForest(3, 0) },
        grassCapR = blitHighForest(4, 0),
        turfTL = blitHighForest(0, 1),
        turfM  = { blitHighForest(1, 1), blitHighForest(2, 1), blitHighForest(3, 1) },
        turfTR = blitHighForest(4, 1),
        earthL  = { blitHighForest(0, 2), blitHighForest(0, 3) },
        earthC  = { blitHighForest(1, 2), blitHighForest(2, 2), blitHighForest(3, 2), blitHighForest(1, 3), blitHighForest(2, 3), blitHighForest(3, 3) },
        earthR  = { blitHighForest(4, 2), blitHighForest(4, 3) },
        earthBL = blitHighForest(0, 4),
        earthB  = { blitHighForest(1, 4), blitHighForest(2, 4), blitHighForest(3, 4) },
        earthBR = blitHighForest(4, 4),
        rockTL = blitHighForest(0, 6),
        rockT  = { blitHighForest(1, 6), blitHighForest(2, 6), blitHighForest(3, 6) },
        rockTR = blitHighForest(4, 6),
        rockL  = { blitHighForest(0, 7), blitHighForest(0, 8) },
        rockC  = { blitHighForest(1, 7), blitHighForest(2, 7), blitHighForest(3, 7), blitHighForest(1, 8), blitHighForest(2, 8), blitHighForest(3, 8) },
        rockR  = { blitHighForest(4, 7), blitHighForest(4, 8) },
        rockBL = blitHighForest(0, 9),
        rockB  = { blitHighForest(1, 9), blitHighForest(2, 9), blitHighForest(3, 9) },
        rockBR = blitHighForest(4, 9),
        ruinC  = { blitHighForest(10, 12), blitHighForest(11, 12), blitHighForest(12, 12), blitHighForest(10, 13), blitHighForest(11, 13), blitHighForest(12, 13) },
        pillar = { blitHighForest(10, 14), blitHighForest(10, 15), blitHighForest(10, 16) },
        woodPlat = { l = blitHighForest(5, 6), m = blitHighForest(6, 6), r = blitHighForest(7, 6) },
        metalTL = blitIndustrial("ind_04.png"),
        metalT  = { blitIndustrial("ind_05.png"), blitIndustrial("ind_07.png"), blitIndustrial("ind_08.png") },
        metalTR = blitIndustrial("ind_06.png"),
        metalL  = blitIndustrial("ind_13.png"),
        metalC  = { blitIndustrial("ind_14.png"), blitIndustrial("ind_16.png"), blitIndustrial("ind_17.png") },
        metalR  = blitIndustrial("ind_15.png"),
        metalBL = blitIndustrial("ind_22.png"),
        metalB  = blitIndustrial("ind_23.png"),
        metalBR = blitIndustrial("ind_24.png"),
        indPlat = { l = blitIndustrial("ind_74.png"), m = blitIndustrial("ind_75.png"), r = blitIndustrial("ind_76.png") },
        indBg   = { blitIndustrial("ind_14.png"), blitIndustrial("ind_16.png") },
        indPillar = blitIndustrial("ind_61.png"),
        hazard  = blitIndustrial("ind_54.png"),
    }
end


local function drawCustomPhysicsTiles(atlas)
    local tilePx = Constants.TILE_SIZE
    local cols = Constants.ATLAS_COLUMNS

    local function drawCustomSlot(slotIndex, drawFn)
        local ox = (slotIndex % cols) * tilePx
        local oy = math.floor(slotIndex / cols) * tilePx
        drawFn(ox, oy)
    end

    -- 128: BOUNCY_WALL (e = 1.0 elastic emerald/cyan bumper pad)
    drawCustomSlot(128, function(ox, oy)
        fillRect(atlas, ox, oy, 32, 32, 0.14, 0.72, 0.56, 1)
        fillRect(atlas, ox + 2, oy + 2, 28, 28, 0.24, 0.96, 0.74, 1)
        fillRect(atlas, ox + 6, oy + 6, 20, 20, 0.10, 0.45, 0.38, 1)
        fillRect(atlas, ox + 10, oy + 10, 12, 12, 0.55, 1.0, 0.88, 1)
        fillRect(atlas, ox, oy, 32, 2, 0.85, 1.0, 0.95, 1)
        fillRect(atlas, ox, oy + 30, 32, 2, 0.08, 0.36, 0.28, 1)
    end)

    -- 129: ICE (slippery translucent crystalline block)
    drawCustomSlot(129, function(ox, oy)
        fillRect(atlas, ox, oy, 32, 32, 0.58, 0.88, 0.98, 0.94)
        fillRect(atlas, ox, oy, 32, 4, 0.90, 0.98, 1.0, 1)
        fillRect(atlas, ox + 4, oy + 8, 10, 3, 0.92, 0.98, 1.0, 0.85)
        fillRect(atlas, ox + 16, oy + 18, 11, 3, 0.88, 0.96, 1.0, 0.80)
        fillRect(atlas, ox + 6, oy + 24, 8, 2, 0.40, 0.72, 0.90, 0.85)
        fillRect(atlas, ox, oy + 30, 32, 2, 0.36, 0.68, 0.86, 1)
    end)

    -- 130: GRAPPLE_BG (non-solid yellow/gold anchor girder ring)
    drawCustomSlot(130, function(ox, oy)
        fillRect(atlas, ox + 14, oy, 4, 32, 0.42, 0.46, 0.54, 0.75)
        fillRect(atlas, ox, oy + 14, 32, 4, 0.42, 0.46, 0.54, 0.75)
        fillRect(atlas, ox + 8, oy + 8, 16, 16, 0.96, 0.78, 0.22, 0.95)
        fillRect(atlas, ox + 11, oy + 11, 10, 10, 0.14, 0.16, 0.22, 0.95)
        fillRect(atlas, ox + 14, oy + 14, 4, 4, 1.0, 0.92, 0.45, 1)
    end)

    -- 131: GRAV_PULL_BG (violet concentric attractor ring)
    drawCustomSlot(131, function(ox, oy)
        fillRect(atlas, ox + 4, oy + 4, 24, 24, 0.46, 0.22, 0.92, 0.24)
        fillRect(atlas, ox + 8, oy + 8, 16, 16, 0.62, 0.36, 1.0, 0.45)
        fillRect(atlas, ox + 12, oy + 12, 8, 8, 0.86, 0.66, 1.0, 0.85)
        fillRect(atlas, ox + 15, oy + 15, 2, 2, 1.0, 1.0, 1.0, 1)
    end)

    -- 132: GRAV_PUSH_BG (orange/red outward repulsor field)
    drawCustomSlot(132, function(ox, oy)
        fillRect(atlas, ox + 4, oy + 4, 24, 24, 0.98, 0.38, 0.18, 0.24)
        fillRect(atlas, ox + 8, oy + 8, 16, 16, 1.0, 0.52, 0.26, 0.45)
        fillRect(atlas, ox + 13, oy + 6, 6, 20, 1.0, 0.78, 0.44, 0.75)
        fillRect(atlas, ox + 6, oy + 13, 20, 6, 1.0, 0.78, 0.44, 0.75)
    end)

    -- 133: GRAV_PULL_WALL (solid dark violet gravity core block)
    drawCustomSlot(133, function(ox, oy)
        fillRect(atlas, ox, oy, 32, 32, 0.24, 0.16, 0.42, 1)
        fillRect(atlas, ox + 2, oy + 2, 28, 28, 0.34, 0.20, 0.62, 1)
        fillRect(atlas, ox + 8, oy + 8, 16, 16, 0.66, 0.38, 1.0, 1)
        fillRect(atlas, ox + 12, oy + 12, 8, 8, 0.12, 0.06, 0.22, 1)
    end)

    -- 134: GRAV_PUSH_WALL (solid orange repulsor bumper block)
    drawCustomSlot(134, function(ox, oy)
        fillRect(atlas, ox, oy, 32, 32, 0.42, 0.18, 0.12, 1)
        fillRect(atlas, ox + 2, oy + 2, 28, 28, 0.78, 0.30, 0.16, 1)
        fillRect(atlas, ox + 8, oy + 8, 16, 16, 1.0, 0.62, 0.24, 1)
        fillRect(atlas, ox + 13, oy + 13, 6, 6, 1.0, 0.95, 0.75, 1)
    end)

    -- 135: UPDRAFT (rising vertical wind streaks)
    drawCustomSlot(135, function(ox, oy)
        fillRect(atlas, ox + 5, oy + 4, 2, 14, 0.75, 0.95, 1.0, 0.55)
        fillRect(atlas, ox + 15, oy + 10, 2, 16, 0.85, 0.98, 1.0, 0.65)
        fillRect(atlas, ox + 24, oy + 2, 2, 15, 0.75, 0.95, 1.0, 0.50)
        fillRect(atlas, ox + 13, oy + 6, 6, 2, 0.92, 1.0, 1.0, 0.70)
    end)

    -- 136: BRITTLE_ROCK (cracked sandstone/shale rock)
    drawCustomSlot(136, function(ox, oy)
        fillRect(atlas, ox, oy, 32, 32, 0.56, 0.48, 0.40, 1)
        fillRect(atlas, ox + 2, oy + 2, 13, 12, 0.66, 0.56, 0.46, 1)
        fillRect(atlas, ox + 17, oy + 2, 13, 13, 0.60, 0.52, 0.42, 1)
        fillRect(atlas, ox + 2, oy + 16, 14, 14, 0.62, 0.52, 0.44, 1)
        fillRect(atlas, ox + 18, oy + 17, 12, 13, 0.54, 0.46, 0.38, 1)
        -- Dark fracture lines
        fillRect(atlas, ox + 14, oy, 2, 32, 0.20, 0.16, 0.14, 1)
        fillRect(atlas, ox, oy + 14, 32, 2, 0.20, 0.16, 0.14, 1)
        fillRect(atlas, ox + 6, oy + 6, 6, 2, 0.24, 0.20, 0.18, 1)
    end)

    -- 137: MAG_RAIL (solid glowing cyan electromagnetic strip)
    drawCustomSlot(137, function(ox, oy)
        fillRect(atlas, ox, oy, 32, 32, 0.22, 0.28, 0.38, 1)
        fillRect(atlas, ox, oy, 32, 6, 0.20, 0.88, 1.0, 1)
        fillRect(atlas, ox, oy + 6, 32, 2, 0.75, 0.98, 1.0, 1)
        for x = 2, 26, 8 do
            fillRect(atlas, ox + x, oy + 14, 5, 4, 0.24, 0.82, 1.0, 0.9)
        end
        fillRect(atlas, ox, oy + 28, 32, 4, 0.14, 0.18, 0.26, 1)
    end)

    -- 138: TAR (dark viscous sticky goo)
    drawCustomSlot(138, function(ox, oy)
        fillRect(atlas, ox, oy + 6, 32, 26, 0.14, 0.10, 0.18, 0.94)
        fillRect(atlas, ox, oy + 4, 32, 4, 0.26, 0.20, 0.34, 0.96)
        fillRect(atlas, ox + 6, oy + 10, 6, 4, 0.32, 0.24, 0.42, 0.9)
        fillRect(atlas, ox + 20, oy + 18, 7, 4, 0.28, 0.22, 0.38, 0.9)
    end)

    -- 139: TREE_TRUNK (rich vertical bark for giant climbable/hookable trees)
    drawCustomSlot(139, function(ox, oy)
        fillRect(atlas, ox + 2, oy, 28, 32, 0.44, 0.28, 0.16, 0.94)
        fillRect(atlas, ox + 6, oy, 4, 32, 0.56, 0.38, 0.22, 0.95)
        fillRect(atlas, ox + 14, oy, 3, 32, 0.32, 0.20, 0.11, 0.95)
        fillRect(atlas, ox + 22, oy, 4, 32, 0.52, 0.34, 0.20, 0.95)
        fillRect(atlas, ox + 8, oy + 10, 6, 3, 0.64, 0.44, 0.26, 0.95)
        fillRect(atlas, ox + 18, oy + 22, 6, 3, 0.30, 0.18, 0.10, 0.95)
    end)
end

function TileAtlas.build()
    local size = Constants.ATLAS_SIZE
    local cols = Constants.ATLAS_COLUMNS
    local tilePx = Constants.TILE_SIZE

    local atlasData = love.image.newImageData(size, size)
    drawProceduralRow(atlasData)
    drawCustomPhysicsTiles(atlasData)
    local autoMap = blitExternalAutotiles(atlasData)

    local tilesImage = love.graphics.newImage(atlasData)
    local tileQuads = {}
    for index = 0, (cols * cols) - 1 do
        local quadX = (index % cols) * tilePx
        local quadY = math.floor(index / cols) * tilePx
        tileQuads[index] = love.graphics.newQuad(quadX, quadY, tilePx, tilePx, size, size)
    end

    return tilesImage, tileQuads, autoMap
end

return TileAtlas
