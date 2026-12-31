-- Renders the underground darkness lightmap, suit flashlight cone, crystals, portals, glows, and subtle screen vignette.
local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")

local LightingRenderer = {}

local function drawSoftVignette(screenWidth, screenHeight, strength)
    local edge = 48
    love.graphics.setColor(0.02, 0.04, 0.08, strength)
    love.graphics.rectangle("fill", 0, 0, screenWidth, edge)
    love.graphics.rectangle("fill", 0, screenHeight - edge, screenWidth, edge)
    love.graphics.setColor(0.02, 0.04, 0.08, strength * 0.65)
    love.graphics.rectangle("fill", 0, edge, edge * 0.8, screenHeight - edge * 2)
    love.graphics.rectangle("fill", screenWidth - edge * 0.8, edge, edge * 0.8, screenHeight - edge * 2)
    love.graphics.setColor(1, 1, 1, 1)
end

function LightingRenderer.draw(world, assets, cameraX, cameraY, screenWidth, screenHeight, player, aimAngle, projectiles)
    if not world.lightCanvas or not assets.lightGrad then
        return
    end

    local darkness
    if world.isHub then
        darkness = Constants.HUB_AMBIENT_DARKNESS
    else
        local playerTileX = WorldGrid.wrapTileX(math.floor(player.x / world.TILE), world)
        local surfacePixelY = ((world.surfaceY and world.surfaceY[playerTileX]) or 35) * world.TILE
        darkness = math.max(0, math.min(0.84, (player.y - surfacePixelY) / (10 * world.TILE)))
    end

    if darkness <= 0.04 then
        drawSoftVignette(screenWidth, screenHeight, 0.14)
        return
    end

    local canvas = world.lightCanvas
    local canvasW, canvasH = canvas:getWidth(), canvas:getHeight()
    local scaleX, scaleY = canvasW / screenWidth, canvasH / screenHeight

    love.graphics.setCanvas(canvas)
    love.graphics.clear(1 - darkness, 1 - darkness, 1 - darkness * 0.92, 1)
    love.graphics.setBlendMode("add")

    local function addGlow(worldX, worldY, radius, color, alpha)
        local screenX = WorldGrid.shortestHorizontalDistance(worldX, cameraX + screenWidth * 0.5, world) + screenWidth * 0.5
        local screenY = worldY - cameraY
        if screenX < -radius or screenX > screenWidth + radius or screenY < -radius or screenY > screenHeight + radius then
            return
        end
        local drawScale = (radius * 2 * scaleX) / 64
        love.graphics.setColor(color[1], color[2], color[3], alpha or 0.9)
        love.graphics.draw(assets.lightGrad, screenX * scaleX, screenY * scaleY, 0, drawScale, drawScale, 32, 32)
    end

    -- Player suit ambient glow
    addGlow(player.x, player.y - 26, 130, { 0.95, 0.98, 1.0 }, 0.95)

    -- Directional Suit Flashlight Cone on planets
    if not world.isHub then
        local playerScreenX = (WorldGrid.shortestHorizontalDistance(player.x, cameraX + screenWidth * 0.5, world) + screenWidth * 0.5) * scaleX
        local shoulderOffY = player.crouching and Constants.HUMANOID_CROUCH_SHOULDER_Y or Constants.HUMANOID_STANDING_SHOULDER_Y
        local playerScreenY = (player.y + shoulderOffY - cameraY) * scaleY
        local coneLength = 370 * scaleX
        local spread = 0.34
        love.graphics.setColor(1.0, 0.98, 0.85, 0.85)
        love.graphics.polygon("fill",
            playerScreenX, playerScreenY,
            playerScreenX + math.cos(aimAngle - spread) * coneLength,         playerScreenY + math.sin(aimAngle - spread) * coneLength,
            playerScreenX + math.cos(aimAngle - spread * 0.5) * coneLength * 1.08, playerScreenY + math.sin(aimAngle - spread * 0.5) * coneLength * 1.08,
            playerScreenX + math.cos(aimAngle) * coneLength * 1.12,           playerScreenY + math.sin(aimAngle) * coneLength * 1.12,
            playerScreenX + math.cos(aimAngle + spread * 0.5) * coneLength * 1.08, playerScreenY + math.sin(aimAngle + spread * 0.5) * coneLength * 1.08,
            playerScreenX + math.cos(aimAngle + spread) * coneLength,         playerScreenY + math.sin(aimAngle + spread) * coneLength
        )
    end

    for _, light in ipairs(world.lights) do
        addGlow(light.x, light.y, light.r, light.col, 0.72)
    end
    for _, portal in ipairs(world.portals) do
        addGlow(portal.x, portal.y - 36, 175, { 0.30, 0.90, 1.0 }, 0.95)
    end
    for _, proj in ipairs(projectiles or {}) do
        local radius = (proj.blast and proj.blast > 0) and 95 or 55
        addGlow(proj.x, proj.y, radius, proj.color or { 1, 0.8, 0.4 }, 0.85)
    end

    love.graphics.setBlendMode("alpha")
    love.graphics.setCanvas()

    love.graphics.setBlendMode("multiply", "premultiplied")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(canvas, 0, 0, 0, screenWidth / canvasW, screenHeight / canvasH)
    love.graphics.setBlendMode("alpha")

    drawSoftVignette(screenWidth, screenHeight, 0.22)
end

return LightingRenderer
