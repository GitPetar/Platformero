-- Top-level asset loader combining tile atlas, sprites, and sounds.
local Constants = require("src.config.constants")
local TileAtlas = require("src.assets.tile_atlas")
local Sprites = require("src.assets.sprites")
local Sounds = require("src.assets.sounds")

local AssetLoader = {}

local SFX_MIN_INTERVAL = {
    hit = 0.06,
    beam = 0.11,
    explosion = 0.08,
    target_hit = 0.05,
    beam_charge = 0.25,
    beam_ignite = 0.20,
}

function AssetLoader.buildAll()
    local assets = {
        sfx = {},
        _sfxLastPlayed = {},
        tiles = nil,
        tileQuads = {},
        auto = {},
        bg = {},
        props = {},
        anims = {},
        music = {},
        humanoid = {},
        bossImg = nil,
        lightGrad = nil,
    }

    if not love.graphics then
        return assets
    end

    love.graphics.setDefaultFilter("nearest", "nearest")
    assets.tiles, assets.tileQuads, assets.auto = TileAtlas.build()
    Sprites.loadAll(assets)
    Sounds.loadAll(assets)

    return assets
end

function AssetLoader.playSound(assets, soundName, volumeMult)
    if not assets or not assets.sfx or not assets.sfx[soundName] then
        return false
    end
    local minGap = SFX_MIN_INTERVAL[soundName]
    local now = (love and love.timer and love.timer.getTime) and love.timer.getTime() or nil
    if minGap and now then
        assets._sfxLastPlayed = assets._sfxLastPlayed or {}
        local last = assets._sfxLastPlayed[soundName]
        if last and (now - last) < minGap then
            return false
        end
        assets._sfxLastPlayed[soundName] = now
    end
    local source = assets.sfx[soundName]
    if source.setVolume then
        source:setVolume((Constants.SFX_VOLUME or 0.35) * (volumeMult or 1.0))
    end
    source:stop()
    source:play()
    return true
end

return AssetLoader
