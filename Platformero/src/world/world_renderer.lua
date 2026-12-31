-- Renders the sky gradient, parallax backgrounds, surface flora/props, and autotiled SpriteBatch.
local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")

local WorldRenderer = {}

local TILE_ID = Tiles.ID

local function fallbackTileColor(biome, tileId)
    if tileId == TILE_ID.TURF then return biome.turf
    elseif tileId == TILE_ID.DIRT then return biome.dirt
    elseif tileId == TILE_ID.ROCK then return biome.rock
    elseif tileId == TILE_ID.RUIN then return biome.ruin
    elseif tileId == TILE_ID.METAL or tileId == TILE_ID.CATWALK then return biome.metal
    elseif tileId == TILE_ID.HAZARD then return biome.hazard
    elseif tileId == TILE_ID.CRYSTAL then return biome.crystal
    elseif tileId == TILE_ID.PILLAR then return biome.ruin
    elseif tileId == TILE_ID.BG_WALL then return biome.rock
    elseif tileId == TILE_ID.STAIR_R or tileId == TILE_ID.STAIR_L then return biome.metal
    elseif tileId == TILE_ID.WINDOW then return biome.window or biome.crystal
    elseif tileId == TILE_ID.DOOR_CLOSED or tileId == TILE_ID.DOOR_OPEN then return biome.door or biome.metal
    else
        local def = Tiles.getDef(tileId)
        if def and def.fallbackColor then return def.fallbackColor end
    end
    return { 1, 1, 1 }
end

local function drawTiledParallaxLayer(image, cameraX, scrollSpeed, timeSpeed, time, yPosition, scale, screenWidth)
    local imageWidth = image:getWidth()
    local stepWidth = imageWidth * scale
    local offsetX = -((cameraX * scrollSpeed + time * timeSpeed) % stepWidth)
    local drawX = offsetX
    while drawX < screenWidth do
        love.graphics.draw(image, drawX, yPosition, 0, scale, scale)
        drawX = drawX + stepWidth
    end
end

function WorldRenderer.drawSkyAndParallax(world, cameraX, cameraY, screenWidth, screenHeight, time, assets)
    local biome = world.biome
    local bands = 8
    local bandHeight = screenHeight / bands

    for i = 0, bands - 1 do
        local blend = i / (bands - 1)
        love.graphics.setColor(
            biome.skyTop[1] + (biome.skyBot[1] - biome.skyTop[1]) * blend,
            biome.skyTop[2] + (biome.skyBot[2] - biome.skyTop[2]) * blend,
            biome.skyTop[3] + (biome.skyBot[3] - biome.skyTop[3]) * blend,
            1
        )
        love.graphics.rectangle("fill", 0, i * bandHeight, screenWidth, bandHeight + 1)
    end

    local centerTileX = WorldGrid.wrapTileX(math.floor((cameraX + screenWidth * 0.5) / world.TILE), world)
    local localSurfY = (world.surfaceY and world.surfaceY[centerTileX]) or 40
    local depthFade = world.isHub and 0 or math.max(0, math.min(1, (cameraY + screenHeight * 0.5 - localSurfY * world.TILE) / (16 * world.TILE)))

    if world.isHub then
        for _, star in ipairs(world.stars) do
            local sx = (star.x * screenWidth - cameraX * 0.04) % screenWidth
            local twinkle = 0.75 + 0.25 * math.sin(time * 2 + star.x * 50)
            love.graphics.setColor(0.92, 0.96, 1.0, star.a * twinkle)
            love.graphics.rectangle("fill", sx, star.y * screenHeight, star.s, star.s)
        end
        local planetX = (screenWidth * 0.72 - cameraX * 0.015) % (screenWidth + 240) - 120
        love.graphics.setColor(biome.planetCol[1], biome.planetCol[2], biome.planetCol[3], 0.55)
        love.graphics.circle("fill", planetX, screenHeight * 0.30, 74)
        love.graphics.setColor(1, 1, 1, 0.24)
        love.graphics.ellipse("line", planetX, screenHeight * 0.30, 118, 18)
    elseif depthFade < 0.95 then
        local bg = assets and assets.bg
        local visibility = 1 - depthFade
        local mul = biome.tileMul or { 1, 1, 1 }

        if bg and bg.sunnyBack and biome.id ~= "sanctuary" then
            local scale = math.max(screenHeight / bg.sunnyBack:getHeight(), 2.2)
            love.graphics.setColor(mul[1], mul[2], mul[3], visibility * 0.85)
            drawTiledParallaxLayer(bg.sunnyBack, cameraX, 0.03, 4, time, screenHeight * 0.5 - bg.sunnyBack:getHeight() * scale * 0.5, scale, screenWidth)
        elseif bg and bg.sunnyBack then
            for _, star in ipairs(world.stars) do
                local sx = (star.x * screenWidth - cameraX * 0.04) % screenWidth
                local twinkle = 0.7 + 0.3 * math.sin(time * 2.2 + star.x * 50)
                love.graphics.setColor(0.92, 0.96, 1.0, star.a * twinkle * visibility)
                love.graphics.rectangle("fill", sx, star.y * screenHeight, star.s, star.s)
            end
        end

        if bg and bg.clouds then
            love.graphics.setColor(1, 1, 1, visibility * (biome.id == "sanctuary" and 0.25 or 0.72))
            drawTiledParallaxLayer(bg.clouds, cameraX, 0.06, 8, time, screenHeight * 0.16, 1.65, screenWidth)
        end

        local planetX = (screenWidth * 0.76 - cameraX * 0.015) % (screenWidth + 220) - 110
        love.graphics.setColor(biome.planetCol[1], biome.planetCol[2], biome.planetCol[3], (biome.id == "sanctuary" and 0.58 or 0.24) * visibility)
        love.graphics.circle("fill", planetX, screenHeight * 0.22, 56)
        love.graphics.setColor(1, 1, 1, 0.18 * visibility)
        love.graphics.ellipse("line", planetX, screenHeight * 0.22, 92, 14)

        if bg and bg.farGrounds then
            local scale = 1.55
            love.graphics.setColor(mul[1], mul[2], mul[3], visibility * 0.95)
            drawTiledParallaxLayer(bg.farGrounds, cameraX, 0.24, 0, time, screenHeight - bg.farGrounds:getHeight() * scale + 16, scale, screenWidth)
        end
    end

    if depthFade > 0 then
        love.graphics.setColor(0.05, 0.06, 0.10, depthFade * 0.92)
        love.graphics.rectangle("fill", 0, 0, screenWidth, screenHeight)
    end
end

function WorldRenderer.drawSurfaceDecor(world, assets, cameraX, cameraY, screenWidth, screenHeight, time)
    if not world.decor or not assets or not assets.props then
        return
    end
    local viewCenterX = cameraX + screenWidth * 0.5
    local halfWidth = screenWidth * 0.5
    local tint = (not world.isHub and world.biome.tileMul) or { 1, 1, 1 }

    for _, prop in ipairs(world.decor) do
        local image = assets.props[prop.kind]
        if image then
            local screenX = WorldGrid.shortestHorizontalDistance(prop.x, viewCenterX, world) + halfWidth
            local screenY = prop.y - cameraY
            local imgW, imgH = image:getDimensions()
            local drawW = imgW * prop.scale
            if screenX > -drawW and screenX < screenWidth + drawW and screenY > -64 and screenY < screenHeight + imgH * prop.scale + 48 then
                local sway = 0
                if prop.kind == "treeOak" or prop.kind == "treePine" or prop.kind == "treePalm" then
                    sway = math.sin(time * 1.4 + (prop.phase or 0)) * 0.025
                end
                love.graphics.setColor(tint[1], tint[2], tint[3], 1)
                love.graphics.draw(image, screenX, screenY, sway, prop.scale * (prop.flip or 1), prop.scale, imgW * 0.5, imgH)
            end
        end
    end
end

local function pickAutotileSlotAndTint(world, auto, tileId, tileX, tileY, biomeMul, pulse)
    local solidUp = WorldGrid.isSolid(world, tileX, tileY - 1)
    local solidDown = WorldGrid.isSolid(world, tileX, tileY + 1)
    local solidLeft = WorldGrid.isSolid(world, tileX - 1, tileY)
    local solidRight = WorldGrid.isSolid(world, tileX + 1, tileY)
    local var3 = ((tileX * 7 + tileY * 13) % 3) + 1
    local var6 = ((tileX * 11 + tileY * 17) % 6) + 1

    if tileId == TILE_ID.TURF then
        local slot = (not solidLeft) and auto.turfTL or ((not solidRight) and auto.turfTR or auto.turfM[var3])
        return slot, biomeMul, solidUp, solidLeft, solidRight, var3
    elseif tileId == TILE_ID.DIRT then
        if not solidDown then
            return (not solidLeft) and auto.earthBL or ((not solidRight) and auto.earthBR or auto.earthB[var3]), biomeMul
        elseif not solidLeft then
            return auto.earthL[(tileY % 2) + 1], biomeMul
        elseif not solidRight then
            return auto.earthR[(tileY % 2) + 1], biomeMul
        end
        return auto.earthC[var6], biomeMul
    elseif tileId == TILE_ID.ROCK then
        if not solidUp then
            return (not solidLeft) and auto.rockTL or ((not solidRight) and auto.rockTR or auto.rockT[var3]), biomeMul
        elseif not solidDown then
            return (not solidLeft) and auto.rockBL or ((not solidRight) and auto.rockBR or auto.rockB[var3]), biomeMul
        elseif not solidLeft then
            return auto.rockL[(tileY % 2) + 1], biomeMul
        elseif not solidRight then
            return auto.rockR[(tileY % 2) + 1], biomeMul
        end
        return auto.rockC[var6], biomeMul
    elseif tileId == TILE_ID.RUIN then
        return auto.ruinC[var6], biomeMul
    elseif tileId == TILE_ID.PILLAR then
        if world.isHub then
            return auto.indPillar, { 1, 1, 1 }
        end
        local pillarUp = WorldGrid.getTile(world, tileX, tileY - 1) == TILE_ID.PILLAR
        local pillarDown = WorldGrid.getTile(world, tileX, tileY + 1) == TILE_ID.PILLAR
        local slot = (not pillarUp) and auto.pillar[1] or ((not pillarDown) and auto.pillar[3] or auto.pillar[2])
        return slot, biomeMul
    elseif tileId == TILE_ID.METAL then
        local white = { 1, 1, 1 }
        if not solidUp then
            return (not solidLeft) and auto.metalTL or ((not solidRight) and auto.metalTR or auto.metalT[var3]), white
        elseif not solidDown then
            return (not solidLeft) and auto.metalBL or ((not solidRight) and auto.metalBR or auto.metalB), white
        elseif not solidLeft then
            return auto.metalL, white
        elseif not solidRight then
            return auto.metalR, white
        end
        return auto.metalC[var3], white
    elseif tileId == TILE_ID.CATWALK then
        local leftCat = WorldGrid.getTile(world, tileX - 1, tileY) == TILE_ID.CATWALK
        local rightCat = WorldGrid.getTile(world, tileX + 1, tileY) == TILE_ID.CATWALK
        local useIndustrial = world.isHub or WorldGrid.getTile(world, tileX - 1, tileY) == TILE_ID.METAL or WorldGrid.getTile(world, tileX + 1, tileY) == TILE_ID.METAL
        local platSet = useIndustrial and auto.indPlat or auto.woodPlat
        local tint = useIndustrial and { 1, 1, 1 } or biomeMul
        local slot = (not leftCat and rightCat) and platSet.l or ((leftCat and not rightCat) and platSet.r or platSet.m)
        return slot, tint
    elseif tileId == TILE_ID.HAZARD then
        return auto.hazard, { pulse, pulse, pulse }
    elseif tileId == TILE_ID.CRYSTAL then
        local c = world.biome.crystal
        return tileId, { c[1] * pulse, c[2] * pulse, c[3] * pulse }
    elseif tileId == TILE_ID.STAIR_R or tileId == TILE_ID.STAIR_L or tileId == TILE_ID.WINDOW then
        local tint = tileId == TILE_ID.WINDOW and fallbackTileColor(world.biome, tileId) or { 1, 1, 1 }
        return tileId, tint
    elseif Tiles.ATLAS_SLOT[tileId] then
        local slot = Tiles.ATLAS_SLOT[tileId]
        if tileId == TILE_ID.GRAV_PULL_BG or tileId == TILE_ID.GRAV_PUSH_BG
            or tileId == TILE_ID.GRAV_PULL_WALL or tileId == TILE_ID.GRAV_PUSH_WALL
            or tileId == TILE_ID.UPDRAFT or tileId == TILE_ID.MAG_RAIL then
            return slot, { pulse, pulse, pulse }
        end
        return slot, { 1, 1, 1 }
    end

    return tileId, biomeMul
end

function WorldRenderer.drawTileMap(world, assets, cameraX, cameraY, screenWidth, screenHeight, time)
    local batch = world.spriteBatch
    if not batch then
        return
    end

    local tilePx = Constants.TILE_SIZE
    batch:clear()

    local startTileX = math.floor(cameraX / tilePx) - 1
    local endTileX = math.floor((cameraX + screenWidth) / tilePx) + 1
    local startTileY = math.max(0, math.floor(cameraY / tilePx) - 1)
    local endTileY = math.min(world.H - 1, math.floor((cameraY + screenHeight) / tilePx) + 1)
    local pulse = 0.85 + 0.15 * math.sin(time * 5)
    local auto = assets.auto and assets.auto.turfM and assets.auto or nil
    local biomeMul = (not world.isHub and world.biome.tileMul) or { 1, 1, 1 }

    -- Pass 1: Background walls
    for tileY = startTileY, endTileY do
        for tileX = startTileX, endTileX do
            local bgKind = WorldGrid.getBackground(world, tileX, tileY)
            if bgKind > 0 and not Tiles.IS_SOLID[WorldGrid.getTile(world, tileX, tileY)] then
                local drawX = tileX * tilePx - cameraX
                local drawY = tileY * tilePx - cameraY
                if auto then
                    if world.isHub then
                        local slot = auto.indBg[((tileX + tileY) % #auto.indBg) + 1]
                        batch:setColor(0.62, 0.68, 0.78, 0.95)
                        batch:add(assets.tileQuads[slot], drawX, drawY)
                    elseif bgKind == 3 then
                        local slot = auto.ruinC[((tileX * 7 + tileY * 13) % #auto.ruinC) + 1]
                        batch:setColor(0.50 * biomeMul[1], 0.50 * biomeMul[2], 0.50 * biomeMul[3], 0.95)
                        batch:add(assets.tileQuads[slot], drawX, drawY)
                    else
                        local slot = auto.earthC[((tileX * 5 + tileY * 9) % #auto.earthC) + 1]
                        batch:setColor(0.55 * biomeMul[1], 0.55 * biomeMul[2], 0.55 * biomeMul[3], 0.92)
                        batch:add(assets.tileQuads[slot], drawX, drawY)
                    end
                else
                    local col = bgKind == 3 and world.biome.ruin or world.biome.rock
                    batch:setColor(col[1] * 0.44, col[2] * 0.44, col[3] * 0.44, 0.92)
                    batch:add(assets.tileQuads[TILE_ID.BG_WALL], drawX, drawY)
                end
            end
        end
    end

    -- Pass 2: Foreground terrain & structures
    for tileY = startTileY, endTileY do
        for tileX = startTileX, endTileX do
            local tileId = WorldGrid.getTile(world, tileX, tileY)
            local skipHubDoor = (world.isHub or world.isTutorialMission) and (tileId == TILE_ID.DOOR_CLOSED or tileId == TILE_ID.DOOR_OPEN)
            if tileId > 0 and not skipHubDoor then
                local drawX = tileX * tilePx - cameraX
                local drawY = tileY * tilePx - cameraY
                if auto then
                    local slot, tint, solidUp, solidLeft, solidRight, var3 = pickAutotileSlotAndTint(world, auto, tileId, tileX, tileY, biomeMul, pulse)
                    if tileId == TILE_ID.TURF and not solidUp and WorldGrid.getTile(world, tileX, tileY - 1) == TILE_ID.EMPTY then
                        local capSlot = (not solidLeft) and auto.grassCapL or ((not solidRight) and auto.grassCapR or auto.grassCapM[var3])
                        batch:setColor(tint[1], tint[2], tint[3], 1)
                        batch:add(assets.tileQuads[capSlot], drawX, drawY - tilePx)
                    end
                    batch:setColor(tint[1], tint[2], tint[3], 1)
                    batch:add(assets.tileQuads[slot], drawX, drawY)
                else
                    local col = fallbackTileColor(world.biome, tileId)
                    if tileId == TILE_ID.HAZARD or tileId == TILE_ID.CRYSTAL then
                        batch:setColor(col[1] * pulse, col[2] * pulse, col[3] * pulse, 1)
                    else
                        batch:setColor(col[1], col[2], col[3], 1)
                    end
                    batch:add(assets.tileQuads[tileId], drawX, drawY)
                end
            end
        end
    end

    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(batch)
end

return WorldRenderer
