-- Synthesizes tiny retro sci-fi sound effects (including grapple hook!) and streams music.
local Constants = require("src.config.constants")

local Sounds = {}

local function makeSynthSound(durationSeconds, sampleFn, gain, envelopeFn)
    local sampleRate = 16000
    local sampleCount = math.floor(sampleRate * durationSeconds)
    local soundData = love.sound.newSoundData(sampleCount, sampleRate, 16, 1)
    local scale = 0.18 * (gain or 1.0)
    for i = 0, sampleCount - 1 do
        local timeSec = i / sampleRate
        local progress = i / sampleCount
        local env = envelopeFn and envelopeFn(progress) or (1 - progress)
        local value = sampleFn(timeSec, progress) * env * scale
        soundData:setSample(i, math.max(-1, math.min(1, value)))
    end
    local source = love.audio.newSource(soundData, "static")
    source:setVolume(Constants.SFX_VOLUME)
    return source
end

function Sounds.loadAll(assets)
    if not love.sound or not love.audio then
        return
    end

    local sfx = assets.sfx
    sfx.shoot         = makeSynthSound(0.11, function(t, p) return math.sin(2 * math.pi * (880 - 520 * p) * t) end, 0.80)
    sfx.laser         = makeSynthSound(0.10, function(t, p) return math.sin(2 * math.pi * (1050 - 630 * p) * t) end, 0.60)
    sfx.beam_charge   = makeSynthSound(0.68, function(t, p)
        local freq = 150 + 540 * math.pow(p, 1.6)
        return math.sin(2 * math.pi * freq * t) * 0.68 + math.sin(4 * math.pi * freq * t) * 0.32
    end, 0.50, function(p)
        return (0.14 + 0.86 * p * p) * math.min(1, p * 8) * math.min(1, (1 - p) * 14)
    end)
    sfx.beam_ignite   = makeSynthSound(0.16, function(t, p) return math.sin(2 * math.pi * (960 - 780 * p) * t) * 0.65 + math.sin(2 * math.pi * 115 * t) * 0.35 end, 0.68)
    sfx.beam          = makeSynthSound(0.11, function(t, p) return math.sin(2 * math.pi * 260 * t) * math.sin(math.pi * p) end, 0.32)
    sfx.target_hit    = makeSynthSound(0.14, function(t) return math.sin(2 * math.pi * 1040 * t) * 0.7 + math.sin(2 * math.pi * 1560 * t) * 0.3 end, 0.58)
    sfx.warp          = makeSynthSound(0.26, function(t, p) return math.sin(2 * math.pi * (260 + 520 * p) * t) end, 0.65)
    sfx.death         = makeSynthSound(0.22, function(t, p) return math.sin(2 * math.pi * (220 - 150 * p) * t) end, 0.65)
    sfx.melee         = makeSynthSound(0.14, function(t, p) return (math.random() * 2 - 1) * 0.6 + math.sin(2 * math.pi * (240 - 140 * p) * t) * 0.4 end)
    sfx.alt           = makeSynthSound(0.20, function(t, p) return math.sin(2 * math.pi * (320 + 480 * p) * t) end)
    sfx.hit           = makeSynthSound(0.08, function() return (math.random() * 2 - 1) * 0.8 end, 0.65)
    sfx.jump          = makeSynthSound(0.12, function(t, p) return math.sin(2 * math.pi * (180 + 260 * p) * t) end)
    sfx.portal        = makeSynthSound(0.32, function(t, p) return math.sin(2 * math.pi * (220 + 660 * p) * t) * 0.8 end)
    sfx.cash          = makeSynthSound(0.16, function(t, p) return math.sin(2 * math.pi * (p < 0.5 and 660 or 990) * t) end)
    sfx.explosion     = makeSynthSound(0.28, function(t, p) return (math.random() * 2 - 1) * (1 - p) + math.sin(2 * math.pi * 65 * t) * 0.5 end, 0.75)
    sfx.levelup       = makeSynthSound(0.35, function(t, p) local f = p < 0.33 and 440 or (p < 0.66 and 554 or 659); return math.sin(2 * math.pi * f * t) end)
    sfx.swap          = makeSynthSound(0.09, function(t, p) return math.sin(2 * math.pi * (400 - 120 * p) * t) * 0.5 end)
    sfx.grapple_fire  = makeSynthSound(0.10, function(t, p) return (math.random() * 2 - 1) * 0.35 + math.sin(2 * math.pi * (520 + 380 * p) * t) * 0.65 end)
    sfx.grapple_latch = makeSynthSound(0.09, function(t, p) return math.sin(2 * math.pi * (p < 0.4 and 920 or 1240) * t) * 0.8 end)

    if love.filesystem.getInfo("assets/music/hub_theme.ogg") then
        assets.music.hub = love.audio.newSource("assets/music/hub_theme.ogg", "stream")
        assets.music.hub:setLooping(true)
        assets.music.hub:setVolume(Constants.MUSIC_VOLUME)
    end
    if love.filesystem.getInfo("assets/music/world_theme.ogg") then
        assets.music.world = love.audio.newSource("assets/music/world_theme.ogg", "stream")
        assets.music.world:setLooping(true)
        assets.music.world:setVolume(Constants.MUSIC_VOLUME)
    end
end

return Sounds
