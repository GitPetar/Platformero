-- Manages ambient background music switching between Hub and Planet tracks.
local Music = {}

Music.muted = false
Music.activeTrack = nil

function Music.toggleMute(assets, gameState, titleOpen)
    Music.muted = not Music.muted
    Music.update(assets, gameState, titleOpen)
    return not Music.muted
end

function Music.update(assets, gameState, titleOpen)
    if not assets or not assets.music or not love.audio then
        return
    end

    local desiredTrack = nil
    if not Music.muted then
        if gameState and gameState.location == "planet" and not titleOpen then
            desiredTrack = "world"
        else
            desiredTrack = "hub"
        end
    end

    if desiredTrack == Music.activeTrack then
        return
    end

    if Music.activeTrack and assets.music[Music.activeTrack] then
        assets.music[Music.activeTrack]:stop()
    end

    Music.activeTrack = desiredTrack

    if desiredTrack and assets.music[desiredTrack] then
        assets.music[desiredTrack]:play()
    end
end

return Music
