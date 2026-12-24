-- Top-level asset loader combining tile atlas, sprites, and sounds.
local TileAtlas = require("src.assets.tile_atlas")
local Sprites = require("src.assets.sprites")
local Sounds = require("src.assets.sounds")

local AssetLoader = {}

function AssetLoader.buildAll()
    local assets = {
        sfx = {},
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

function AssetLoader.playSound(assets, soundName)
    if assets and assets.sfx and assets.sfx[soundName] then
        local source = assets.sfx[soundName]
        source:stop()
        source:play()
    end
end

return AssetLoader
