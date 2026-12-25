-- Loads external sprite strips/backgrounds/props and builds procedural humanoid & boss fallbacks.
local Sprites = {}

local function putPixel(img, x, y, r, g, b, a)
    if x >= 0 and y >= 0 and x < img:getWidth() and y < img:getHeight() then
        img:setPixel(x, y, r, g, b, a or 1)
    end
end

local function fillRect(img, startX, startY, width, height, r, g, b, a)
    for y = startY, startY + height - 1 do
        for x = startX, startX + width - 1 do
            putPixel(img, x, y, r, g, b, a or 1)
        end
    end
end

local function loadImage(path)
    if love.filesystem.getInfo(path) then
        return love.graphics.newImage(path)
    end
    return nil
end

local function loadSpriteStrip(path, frameWidth, frameHeight)
    local image = loadImage(path)
    if not image then
        return nil
    end
    local imageWidth, imageHeight = image:getDimensions()
    local frameCount = math.max(1, math.floor(imageWidth / frameWidth))
    local quads = {}
    for i = 1, frameCount do
        quads[i] = love.graphics.newQuad((i - 1) * frameWidth, 0, frameWidth, frameHeight, imageWidth, imageHeight)
    end
    return { img = image, quads = quads, n = frameCount, fw = frameWidth, fh = frameHeight }
end

local function makeHumanoidFrame(suitR, suitG, suitB, trimR, trimG, trimB, visorR, visorG, visorB, frame)
    local imageData = love.image.newImageData(64, 64)
    local leftLegOffset = frame == 1 and -4 or (frame == 2 and 4 or 0)
    local rightLegOffset = -leftLegOffset
    if frame == 3 then
        leftLegOffset = -3
        rightLegOffset = 5
    end
    local crouchDrop = (frame == 4) and 14 or 0

    -- Backpack, legs, torso, belt, helmet, visor, shoulder pad
    fillRect(imageData, 18, 24 + crouchDrop, 8, 18 - math.floor(crouchDrop * 0.4), suitR * 0.65, suitG * 0.65, suitB * 0.65, 1)
    fillRect(imageData, 20, 26 + crouchDrop, 4, 5, visorR, visorG, visorB, 0.9)
    fillRect(imageData, 27 + rightLegOffset, 42 + math.floor(crouchDrop * 0.5), 7, 15 - math.floor(crouchDrop * 0.5), suitR * 0.62, suitG * 0.62, suitB * 0.62, 1)
    fillRect(imageData, 27 + rightLegOffset, 55, 9, 5, 0.22, 0.24, 0.28, 1)
    fillRect(imageData, 29 + leftLegOffset, 42 + math.floor(crouchDrop * 0.5), 7, 15 - math.floor(crouchDrop * 0.5), suitR * 0.85, suitG * 0.85, suitB * 0.85, 1)
    fillRect(imageData, 29 + leftLegOffset, 55, 9, 5, 0.28, 0.30, 0.36, 1)
    fillRect(imageData, 24, 24 + crouchDrop, 16, 20 - math.floor(crouchDrop * 0.4), suitR, suitG, suitB, 1)
    fillRect(imageData, 26, 26 + crouchDrop, 12, 8, trimR, trimG, trimB, 1)
    fillRect(imageData, 24, 38 + math.floor(crouchDrop * 0.6), 16, 4, 0.22, 0.24, 0.28, 1)
    fillRect(imageData, 22, 6 + crouchDrop, 20, 18, suitR * 1.05, suitG * 1.05, suitB * 1.05, 1)
    fillRect(imageData, 24, 4 + crouchDrop, 16, 2, trimR, trimG, trimB, 1)
    fillRect(imageData, 28, 11 + crouchDrop, 14, 7, visorR, visorG, visorB, 1)
    fillRect(imageData, 32, 12 + crouchDrop, 6, 2, 1, 1, 1, 0.75)
    fillRect(imageData, 25, 24 + crouchDrop, 8, 6, trimR, trimG, trimB, 1)

    return love.graphics.newImage(imageData)
end

local function makeBossSprite()
    local bossData = love.image.newImageData(128, 128)
    fillRect(bossData, 30, 22, 68, 66, 0.22, 0.16, 0.30, 1)
    fillRect(bossData, 14, 24, 22, 42, 0.42, 0.24, 0.58, 1)
    fillRect(bossData, 92, 24, 22, 42, 0.42, 0.24, 0.58, 1)
    fillRect(bossData, 38, 30, 52, 46, 0.32, 0.22, 0.44, 1)
    fillRect(bossData, 50, 40, 28, 24, 0.98, 0.28, 0.88, 1)
    fillRect(bossData, 58, 48, 12, 8, 1.0, 0.92, 1.0, 1)
    fillRect(bossData, 44, 6, 40, 20, 0.46, 0.34, 0.62, 1)
    fillRect(bossData, 48, 12, 32, 7, 1.0, 0.82, 0.18, 1)
    fillRect(bossData, 32, 88, 22, 34, 0.24, 0.20, 0.34, 1)
    fillRect(bossData, 74, 88, 22, 34, 0.24, 0.20, 0.34, 1)
    return love.graphics.newImage(bossData)
end

local function makeRadialLightGradient()
    local lightData = love.image.newImageData(64, 64)
    for y = 0, 63 do
        for x = 0, 63 do
            local dx = (x - 31.5) / 31.5
            local dy = (y - 31.5) / 31.5
            local dist = math.sqrt(dx * dx + dy * dy)
            local alpha = math.max(0, 1 - dist)
            lightData:setPixel(x, y, 1, 1, 1, alpha * alpha)
        end
    end
    return love.graphics.newImage(lightData)
end

function Sprites.loadAll(assets)
    assets.bg = {
        sunnyBack  = loadImage("assets/bg/sunny_back.png"),
        clouds     = loadImage("assets/bg/clouds.png"),
        farGrounds = loadImage("assets/bg/far_grounds.png"),
        pineBg     = loadImage("assets/bg/pine_bg.png"),
    }

    assets.props = {
        treeOak  = loadImage("assets/props/tree_oak.png"),
        treePine = loadImage("assets/props/tree_pine.png"),
        treePalm = loadImage("assets/props/tree_palm.png"),
        bush     = loadImage("assets/props/bush.png"),
        rock1    = loadImage("assets/props/rock1.png"),
        rock2    = loadImage("assets/props/rock2.png"),
        shrooms  = loadImage("assets/props/shrooms.png"),
        locker   = loadImage("assets/props/locker.png"),
        barrel1  = loadImage("assets/props/barrel1.png"),
        barrel2  = loadImage("assets/props/barrel2.png"),
        box1     = loadImage("assets/props/box1.png"),
        box2     = loadImage("assets/props/box2.png"),
        bench    = loadImage("assets/props/bench.png"),
        door     = loadSpriteStrip("assets/props/door_entry.png", 32, 64),
        chest    = loadSpriteStrip("assets/props/chest_anim.png", 32, 32),
        screen   = loadSpriteStrip("assets/props/screen_anim.png", 32, 42),
        platform = loadSpriteStrip("assets/props/platform_anim.png", 32, 32),
    }

    assets.anims = {
        playerIdle         = loadSpriteStrip("assets/chars/p_idle.png", 128, 96),
        playerRun          = loadSpriteStrip("assets/chars/p_run.png", 128, 96),
        playerJump         = loadSpriteStrip("assets/chars/p_jump.png", 128, 96),
        playerFall         = loadSpriteStrip("assets/chars/p_fall.png", 128, 96),
        playerHurt         = loadSpriteStrip("assets/chars/p_hurt.png", 128, 96),
        playerAttack       = loadSpriteStrip("assets/chars/p_attack.png", 128, 96),
        playerCrouch       = loadSpriteStrip("assets/chars/p_crouch.png", 128, 96),
        playerCrouchAttack = loadSpriteStrip("assets/chars/p_crouch_attack.png", 128, 96),
        hfIdle       = loadSpriteStrip("assets/chars/hf_idle.png", 64, 80),
        hfRun        = loadSpriteStrip("assets/chars/hf_run.png", 80, 80),
        hfAttack     = loadSpriteStrip("assets/chars/hf_attack.png", 96, 80),
        raider       = loadSpriteStrip("assets/chars/e_raider.png", 80, 64),
        fox          = loadSpriteStrip("assets/chars/e_fox.png", 80, 48),
        boarIdle     = loadSpriteStrip("assets/chars/e_boar_idle.png", 48, 32),
        boarRun      = loadSpriteStrip("assets/chars/e_boar_run.png", 48, 32),
        beeFly       = loadSpriteStrip("assets/chars/e_bee_fly.png", 64, 64),
        fxExplode    = loadSpriteStrip("assets/fx/fx_explode.png", 40, 41),
        fxPickup     = loadSpriteStrip("assets/fx/fx_pickup.png", 32, 32),
    }

    assets.humanoid.player = {
        [0] = makeHumanoidFrame(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 0),
        [1] = makeHumanoidFrame(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 1),
        [2] = makeHumanoidFrame(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 2),
        [3] = makeHumanoidFrame(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 3),
        [4] = makeHumanoidFrame(0.28, 0.44, 0.62, 0.90, 0.68, 0.22, 0.30, 0.96, 1.00, 4),
    }
    assets.humanoid.raider = {
        [0] = makeHumanoidFrame(0.46, 0.18, 0.22, 0.72, 0.28, 0.22, 1.00, 0.24, 0.18, 0),
        [1] = makeHumanoidFrame(0.46, 0.18, 0.22, 0.72, 0.28, 0.22, 1.00, 0.24, 0.18, 1),
        [2] = makeHumanoidFrame(0.46, 0.18, 0.22, 0.72, 0.28, 0.22, 1.00, 0.24, 0.18, 2),
    }
    assets.humanoid.guardian = {
        [0] = makeHumanoidFrame(0.24, 0.22, 0.32, 0.88, 0.32, 0.96, 1.00, 0.74, 0.18, 0),
        [1] = makeHumanoidFrame(0.24, 0.22, 0.32, 0.88, 0.32, 0.96, 1.00, 0.74, 0.18, 1),
    }
    assets.humanoid.med   = { [0] = makeHumanoidFrame(0.84, 0.89, 0.95, 0.20, 0.78, 0.90, 0.32, 0.98, 1.00, 0) }
    assets.humanoid.depot = { [0] = makeHumanoidFrame(0.46, 0.38, 0.24, 0.92, 0.64, 0.18, 0.98, 0.82, 0.28, 0) }
    assets.humanoid.qol   = { [0] = makeHumanoidFrame(0.32, 0.26, 0.52, 0.95, 0.76, 0.22, 0.55, 0.92, 1.00, 0) }

    assets.bossImg = makeBossSprite()
    assets.lightGrad = makeRadialLightGradient()
end

return Sprites
