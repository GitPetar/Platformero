-- =============================================================================
-- STARSTRIDER // CORPORATE FRONTIER
-- Clean LÖVE 2D Entry Point
--
-- Everything is organized into small, focused modules under src/:
--   src/config/    -> Tunable constants, tile IDs, biomes, fuels, item catalogs
--   src/core/      -> RNG, pure-Lua save/load, keybinds, music, game state
--   src/items/     -> Item IDs, procedural gear factory, backpack & equip logic
--   src/galaxy/    -> Superposition star map & unified LY ship fuel bay
--   src/assets/    -> Tile atlas, sprites, procedural SFX, asset loader
--   src/world/     -> Wrapping grid, planet/hub generators, physics, renderers
--   src/player/    -> Stats, pendulum grapple, movement, death, combat, renderer
--   src/entities/  -> Effects, enemy spawner/AI, projectiles, loot, simulator
--   src/ui/        -> Buttons, shared panels, keybinds modal, physics HUD
--   src/game/      -> Session state, [E] interactions, tests & smoke runner
-- =============================================================================

local Constants = require("src.config.constants")
local SaveGame = require("src.core.save_game")
local GameState = require("src.core.game_state")
local Keybinds = require("src.core.keybinds")
local Music = require("src.core.music")
local AssetLoader = require("src.assets.asset_loader")
local WorldRenderer = require("src.world.world_renderer")
local LightingRenderer = require("src.world.lighting_renderer")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local PlayerRenderer = require("src.player.player_renderer")
local WorldObjectsRenderer = require("src.entities.world_objects_renderer")
local WorldSimulator = require("src.entities.world_simulator")
local UIButtons = require("src.ui.ui_buttons")
local UIStarMap = require("src.ui.ui_star_map")
local UICargoPanel = require("src.ui.ui_cargo_panel")
local UIPlanetHud = require("src.ui.ui_planet_hud")
local UIKeybindsPanel = require("src.ui.ui_keybinds_panel")
local UIScreens = require("src.ui.ui_screens")
local Session = require("src.game.session")
local Interactions = require("src.game.interactions")
local Tutorial = require("src.game.tutorial")
local SmokeAndTests = require("src.game.smoke_and_tests")
local NNTrainer = require("src.ai.nn_trainer")

local session = nil
local watchLab = nil
local smokeState = { active = false, shotMode = false, previewMode = false, frames = 0 }

-- =============================================================================
-- LÖVE LIFECYCLE: LOAD
-- =============================================================================
function love.load(args)
    math.randomseed(os.time())

    local runTests = false
    local runTrain = false
    local trainGens = 0
    local runDistill = false
    local distillEpochs = 45
    local runPatchTrain = false
    local patchGens = 25
    local runWatch = false
    local runTrainComp = false
    local compLocoGens, compCombatGens, compJointCycles = nil, nil, nil
    local runEvalComp = false
    local runWatchComp = false
    local compFresh = false
    for idx, arg in ipairs(args or {}) do
        if arg == "--test" then runTests = true end
        if arg == "--train" then
            runTrain = true
            local nextVal = tonumber(args[idx + 1])
            if nextVal and nextVal > 0 then trainGens = math.floor(nextVal) end
        end
        local eqGens = type(arg) == "string" and arg:match("^%-%-train%-gens=(%d+)$")
        if eqGens then
            runTrain = true
            trainGens = math.floor(tonumber(eqGens) or 0)
        end
        if arg == "--distill" then
            runDistill = true
            local nextVal = tonumber(args[idx + 1])
            if nextVal and nextVal > 0 then distillEpochs = math.floor(nextVal) end
        end
        local eqEp = type(arg) == "string" and arg:match("^%-%-distill%-epochs=(%d+)$")
        if eqEp then
            runDistill = true
            distillEpochs = math.floor(tonumber(eqEp) or 45)
        end
        if arg == "--patch-train" then
            runPatchTrain = true
            local nextVal = tonumber(args[idx + 1])
            if nextVal and nextVal > 0 then patchGens = math.floor(nextVal) end
        end
        local eqPatch = type(arg) == "string" and arg:match("^%-%-patch%-train=(%d+)$")
        if eqPatch then
            runPatchTrain = true
            patchGens = math.floor(tonumber(eqPatch) or 25)
        end
        if arg == "--watch" then runWatch = true end
        if arg == "--train-components" then runTrainComp = true end
        local eqLoco = type(arg) == "string" and arg:match("^%-%-train%-loco=(%d+)$")
        if eqLoco then runTrainComp = true; compLocoGens = math.floor(tonumber(eqLoco) or 16) end
        local eqCombat = type(arg) == "string" and arg:match("^%-%-train%-combat=(%d+)$")
        if eqCombat then runTrainComp = true; compCombatGens = math.floor(tonumber(eqCombat) or 16) end
        local eqJoint = type(arg) == "string" and arg:match("^%-%-train%-joint=(%d+)$")
        if eqJoint then runTrainComp = true; compJointCycles = math.floor(tonumber(eqJoint) or 3) end
        if arg == "--eval-components" then runEvalComp = true end
        if arg == "--watch-components" then runWatchComp = true end
        if arg == "--fresh-components" then compFresh = true end
        if arg == "--neural" then NNTrainer.campaignEnabled = true end
        if arg == "--smoke-render" then smokeState.active = true end
        if arg == "--shot" then smokeState.active = true; smokeState.shotMode = true end
        if arg == "--preview-shots" then smokeState.active = true; smokeState.previewMode = true end
    end

    if runTests then
        SmokeAndTests.runUnitTests()
        love.event.quit(0)
        return
    end
    if runEvalComp then
        local NNComponentTrainer = require("src.ai.nn_component_trainer")
        NNComponentTrainer.runEvalReport()
        love.event.quit(0)
        return
    end
    if runTrainComp then
        local NNComponentTrainer = require("src.ai.nn_component_trainer")
        local onlyFlag = (compLocoGens ~= nil or compCombatGens ~= nil or compJointCycles ~= nil)
        NNComponentTrainer.runFullPipeline({
            fresh = compFresh,
            phase1 = (not onlyFlag) or (compLocoGens ~= nil),
            phase2 = (not onlyFlag) or (compCombatGens ~= nil),
            phase3 = (not onlyFlag) or (compJointCycles ~= nil),
            locoGens = compLocoGens,
            combatGens = compCombatGens,
            jointCycles = compJointCycles,
        })
        love.event.quit(0)
        return
    end
    if runWatchComp then
        local NNComponentTrainer = require("src.ai.nn_component_trainer")
        love.graphics.setDefaultFilter("nearest", "nearest")
        watchLab = NNComponentTrainer.newWatchLab()
        return
    end
    if runPatchTrain then
        NNTrainer.runPatchAdaptation(patchGens)
        love.event.quit(0)
        return
    end
    if runDistill then
        NNTrainer.runDistillation(distillEpochs)
        love.event.quit(0)
        return
    end
    if runTrain then
        NNTrainer.runHeadless(trainGens)
        love.event.quit(0)
        return
    end
    if runWatch then
        love.graphics.setDefaultFilter("nearest", "nearest")
        watchLab = NNTrainer.newWatchLab()
        return
    end
    NNTrainer.reloadCampaignPolicy()

    love.graphics.setDefaultFilter("nearest", "nearest")
    local assets = AssetLoader.buildAll()
    session = Session.new(assets)
    session.smokeMode = smokeState.active

    if smokeState.active then
        session:activateState(GameState.new(1234), false)
        return
    end

    session.savedPreview = SaveGame.read()
    session.titleOpen = true
end

-- =============================================================================
-- INPUT: KEYBOARD
-- =============================================================================
local function handleHubTurboliftKey(key)
    local world = session.ctx.world
    if not world.isHub or not world.elevator then return false end

    local lift = world.elevator
    local player = session.player
    local onLift = math.abs(player.x - lift.x) <= lift.w * 0.5
        and math.abs(player.y - lift.y) <= Constants.HUB_LIFT_STAND_TOLERANCE
    if not onLift then return false end

    if Keybinds.isActionKey(session.state, "up", key) then
        if lift.stopIdx > 1 then
            lift.stopIdx = lift.stopIdx - 1
            AssetLoader.playSound(session.assets, "swap")
            session:toast("Turbolift -> " .. lift.names[lift.stopIdx])
        end
        return true
    elseif Keybinds.isActionKey(session.state, "down", key) then
        if lift.stopIdx < #lift.stops then
            lift.stopIdx = lift.stopIdx + 1
            AssetLoader.playSound(session.assets, "swap")
            session:toast("Turbolift -> " .. lift.names[lift.stopIdx])
        end
        return true
    end
    return false
end

function love.keypressed(key)
    if watchLab then
        if key == "escape" then love.event.quit(0); return end
        if watchLab.handleKey then watchLab:handleKey(key) else NNTrainer.handleWatchKey(watchLab, key) end
        return
    end
    if not session then return end

    -- Controls / Keybinds modal captures keys first when open.
    if session.pauseOpen and session.controlsOpen then
        if UIKeybindsPanel.handleKeyPress(session, key) then
            return
        end
    end

    if Keybinds.isActionKey(session.state, "mute", key) then
        local musicEnabled = Music.toggleMute(session.assets, session.state, session.titleOpen)
        local muteLabel = Keybinds.label(session.state, "mute")
        session:toast(musicEnabled and ("Music Enabled [" .. muteLabel .. "]") or ("Music Muted [" .. muteLabel .. "]"))
        return
    end

    if session.titleOpen then
        if key == "escape" and session.state ~= nil then session.titleOpen = false end
        return
    end
    if not session.state then return end

    if key == "f1" then
        session.helpOpen = not session.helpOpen
        return
    end
    if key == "f5" then
        if session.isTestArena or session.isTutorialMission then
            session:toast("Saving is disabled in Tutorial / Sandbox.")
        else
            session:save()
            session:toast("Game Saved!")
        end
        return
    end
    if key == "f8" then
        local ok, meta = NNTrainer.reloadCampaignPolicy()
        if not ok then
            session:toast("No trained AI weights yet — run `love . --train-components` or `--watch-components`!")
        else
            NNTrainer.campaignEnabled = not NNTrainer.campaignEnabled
            local label
            if not NNTrainer.campaignEnabled then
                label = "AI Brain: UTILITY (Rule-Based)"
            elseif NNTrainer.campaignBundle then
                label = string.format("AI Brain: MODULAR v3 (5 Brains, Phase %d, Cycles %d)", meta.phase or 0, meta.jointCyclesDone or 0)
            else
                label = string.format("AI Brain: UNIVERSAL v2 (Gen %d, Stage %d)", meta.gen or 0, meta.stage or 1)
            end
            session:toast(label)
        end
        return
    end

    if key == "escape" then
        if session.helpOpen then session.helpOpen = false
        elseif session.deathModal then session.deathModal = false
        elseif session.invOpen then session.invOpen = false
        elseif session.hubOverlay ~= nil then session.hubOverlay = nil
        else
            session.pauseOpen = not session.pauseOpen
            session.controlsOpen = false
            session.rebindingAction = nil
        end
        return
    end
    if session.pauseOpen or session.helpOpen then return end

    if Keybinds.isActionKey(session.state, "inventory", key) then
        if session.state.location == "planet" or session.state.location == "hub" then
            if not session.invOpen then session.hubOverlay = nil end
            session.invOpen = not session.invOpen
        else
            session.uiTab = session.uiTab == "cargo" and "map" or "cargo"
        end
        return
    end

    if session:inWalkableWorld() and not session.invOpen then
        if handleHubTurboliftKey(key) then return end

        local player = session.player
        local state = session.state
        if session.suppressFireUntilRelease and not love.mouse.isDown(1) then
            session.suppressFireUntilRelease = false
        end
        if Keybinds.isActionKey(state, "interact", key) then
            Interactions.handleInteractKey(session)
        elseif Keybinds.isActionKey(state, "grapple", key) then
            player._grappleQueued = true
        elseif Keybinds.isActionKey(state, "heal", key) then
            if state.stims > 0 and player.hp < player.maxHP then
                state.stims = state.stims - 1
                PlayerStats.recalculate(state, player) -- drinking a stim immediately sheds its weight!
                player.hp = math.min(player.maxHP, player.hp + math.floor(player.maxHP * Constants.STIM_HEAL_FRACTION))
                session:toast("Used Health Stim!")
                AssetLoader.playSound(session.assets, "cash")
            end
        elseif key == "1" then
            PlayerStats.requestWeaponSwap(state, player, 1, session.assets)
        elseif key == "2" then
            PlayerStats.requestWeaponSwap(state, player, 2, session.assets)
        elseif key == "3" then
            PlayerStats.requestWeaponSwap(state, player, 3, session.assets)
        elseif Keybinds.isActionKey(state, "swap", key) and state.maxWeaponSlots > 1 then
            local nextSlot = (player.pendingSlot or player.activeSlot) % state.maxWeaponSlots + 1
            PlayerStats.requestWeaponSwap(state, player, nextSlot, session.assets)
        elseif Keybinds.isActionKey(state, "jump", key) then
            player._jumpQueued = true
        end
    end
end

-- =============================================================================
-- INPUT: MOUSE
-- =============================================================================
function love.mousepressed(x, y, button)
    if not session then return end

    -- Middle mouse button also fires/releases the grappling hook!
    if button == 3 and not session.titleOpen and session:inWalkableWorld() and not session.invOpen and not session.pauseOpen and not session.deathModal then
        session.player._grappleQueued = true
        return
    end

    if button == 1 then
        if UIButtons.handleClick(x, y) then
            session.suppressFireUntilRelease = true
            return
        end
        if session.titleOpen or not session.state then return end

        if session:isMapActive() and not session.pauseOpen and not session.deathModal and not session.invOpen then
            local sw, sh = love.graphics.getDimensions()
            local topY = (session.state.location == "hub") and 72 or 118
            UIStarMap.handleMouseClick(session, x, y, sw, sh, topY)
        end
    end
end

function love.mousereleased(x, y, button)
    if session and button == 1 then
        session.mapDragging = false
        session.suppressFireUntilRelease = false
    end
end

function love.mousemoved(x, y)
    if session and session.mapDragging then
        session.mapCX = session.mapCX - (x - session.dragLastX) / session.mapZoom
        session.mapCY = session.mapCY - (y - session.dragLastY) / session.mapZoom
        session.dragLastX = x
        session.dragLastY = y
    end
end

function love.wheelmoved(wx, wy)
    if not session or session.titleOpen or not session.state then return end
    if session.invOpen or (session.state.location == "ship" and session.uiTab == "cargo") then
        local maxScroll = math.max(0, #(session.state.backpack or {}) - Constants.BACKPACK_VISIBLE_ROWS)
        session.backpackScroll = math.max(0, math.min(maxScroll, (session.backpackScroll or 0) - (wy > 0 and 1 or -1)))
        return
    end
    if session:isMapActive() and not session.pauseOpen and not session.deathModal and not session.invOpen then
        session.mapZoom = math.max(1.8, math.min(14, session.mapZoom * (wy > 0 and 1.15 or 0.87)))
    end
end

-- =============================================================================
-- LÖVE LIFECYCLE: UPDATE
-- =============================================================================
local function computeAimAngle(player, sw, sh, camOffX, camOffY)
    local shoulderOffY = (player and player.crouching) and Constants.HUMANOID_CROUCH_SHOULDER_Y or Constants.HUMANOID_STANDING_SHOULDER_Y
    local shoulderScreenX = sw * 0.5 - (camOffX or 0)
    local shoulderScreenY = sh * 0.5 + (shoulderOffY - Constants.HUMANOID_STANDING_SHOULDER_Y) - (camOffY or 0)
    local mx, my = love.mouse.getPosition()
    return math.atan2(my - shoulderScreenY, mx - shoulderScreenX)
end

function love.update(dt)
    if watchLab then
        if watchLab.update then watchLab:update(math.min(dt, 0.05)) else NNTrainer.updateWatchLab(watchLab, math.min(dt, 0.05)) end
        return
    end
    if not session then return end
    dt = math.min(0.05, dt)

    if session.toastTimer > 0 then
        session.toastTimer = session.toastTimer - dt
    end
    session:updateShake(dt)

    if not smokeState.active then
        Music.update(session.assets, session.state, session.titleOpen)
    end
    if session.titleOpen or not session.state then return end

    -- Game clock, debt interest, and periodic autosave
    if not session.pauseOpen and not session.deathModal then
        session.state.gameTime = session.state.gameTime + dt
        GameState.applyDebtInterest(
            session.state,
            function(msg) session:toast(msg) end,
            function(sfx) AssetLoader.playSound(session.assets, sfx) end
        )
        session.saveTimer = session.saveTimer + dt
        if session.saveTimer >= Constants.AUTOSAVE_INTERVAL then
            session.saveTimer = 0
            session:save()
        end
    end

    -- Walkable gameplay simulation (Planet or Hub Station interior)
    local sw, sh = love.graphics.getDimensions()
    if session:inWalkableWorld() and not session.invOpen and not session.pauseOpen and not session.helpOpen and not session.deathModal then
        local mx, my = love.mouse.getPosition()
        session:updateCameraLook(dt, sw, sh, love.mouse.isDown(2), mx, my)
        local aimAngle = computeAimAngle(session.player, sw, sh, session.camOffsetX, session.camOffsetY)
        local isHub = session.ctx.world.isHub
        local state = session.state

        local input = {
            left = Keybinds.isActionDown(state, "left"),
            right = Keybinds.isActionDown(state, "right"),
            up = Keybinds.isActionDown(state, "up"),
            down = Keybinds.isActionDown(state, "down"),
            jumpPressed = session.player._jumpQueued,
            jumpHeld = Keybinds.isActionDown(state, "jump"),
            grapplePressed = session.player._grappleQueued,
            grappleDown = Keybinds.isActionDown(state, "grapple") or love.mouse.isDown(3),
            dash = Keybinds.isActionDown(state, "dash"),
            fire = (not isHub) and (not session.suppressFireUntilRelease) and love.mouse.isDown(1),
            aimAngle = aimAngle,
        }
        session.player._jumpQueued = false
        session.player._grappleQueued = false

        WorldSimulator.update(session.ctx, session.state, session.player, dt, input, session.assets)
    else
        session:updateCameraLook(dt, sw, sh, false)
    end
    if not session.helpOpen then
        Tutorial.update(session, dt)
    end

    if smokeState.active then
        SmokeAndTests.updateSmokeFrame(session, smokeState)
    end
end

-- =============================================================================
-- LÖVE LIFECYCLE: DRAW
-- =============================================================================
function love.draw()
    if watchLab then
        if watchLab.draw then watchLab:draw() else NNTrainer.drawWatchLab(watchLab) end
        return
    end
    if not session then return end
    UIButtons.clear()
    local sw, sh = love.graphics.getDimensions()

    if session.titleOpen or not session.state then
        UIScreens.drawTitleScreen(session, sw, sh)
        UIScreens.drawToast(session, sw)
        return
    end

    if session.ctx ~= nil and (session.state.location == "planet" or session.state.location == "hub") then
        local player = session.player
        local shakeX, shakeY = session:getShakeOffset()
        local camOffX = session.camOffsetX or 0
        local camOffY = session.camOffsetY or 0
        local camX = player.x - sw * 0.5 + camOffX + shakeX
        local camY = player.y + Constants.HUMANOID_STANDING_SHOULDER_Y - sh * 0.5 + camOffY + shakeY
        local aimAngle = computeAimAngle(player, sw, sh, camOffX, camOffY)
        local time = session.state.gameTime

        WorldRenderer.drawSkyAndParallax(session.ctx.world, camX, camY, sw, sh, time, session.assets)
        WorldRenderer.drawSurfaceDecor(session.ctx.world, session.assets, camX, camY, sw, sh, time)
        WorldRenderer.drawTileMap(session.ctx.world, session.assets, camX, camY, sw, sh, time)
        WorldObjectsRenderer.drawAll(session.ctx, session.assets, camX, camY, sw, sh, time)
        if not session.invOpen and not session.pauseOpen and session.hubOverlay == nil then
            GrapplingHook.drawAimIndicator(session.ctx.world, player, session.state, camX, camY, sw, aimAngle, time)
        end
        GrapplingHook.draw(player, session.state, camX, camY, sw, session.ctx.world)
        PlayerRenderer.draw(player, session.state, session.assets, sw * 0.5 - camOffX - shakeX, sh * 0.5 - Constants.HUMANOID_STANDING_SHOULDER_Y - camOffY - shakeY, aimAngle, session.ctx.world)
        LightingRenderer.draw(session.ctx.world, session.assets, camX, camY, sw, sh, player, aimAngle, session.ctx.projectiles)
        if not session.invOpen and not session.pauseOpen and session.hubOverlay == nil then
            Tutorial.drawWorldCues(session, camX, camY, sw, sh, time)
        end
        UIPlanetHud.draw(session, sw, sh)
        Tutorial.drawHud(session, sw, sh)

        if session.invOpen then
            love.graphics.setColor(0, 0, 0, 0.65)
            love.graphics.rectangle("fill", 0, 0, sw, sh)
            UICargoPanel.draw(session, 60, 48, sw - 120, sh - 96)
            UIButtons.draw("close_inv", sw - 160, 56, 86, 26, "Close", function()
                session.invOpen = false
            end)
        elseif session.state.location == "hub" and session.hubOverlay ~= nil then
            UIScreens.drawHubOverlay(session, sw, sh)
        end

        UIScreens.drawDeathModal(session, sw, sh, true)
    else
        UIScreens.drawBridgeUI(session, sw, sh)
    end

    Tutorial.drawQuickHelpModal(session, sw, sh)
    UIScreens.drawPauseMenu(session, sw, sh)
    UIScreens.drawToast(session, sw)
end
