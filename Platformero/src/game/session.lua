-- =============================================================================
-- GAME SESSION
-- Holds runtime session state (active save, player, world context, UI flags,
-- controls modal state, camera screen shake) and high-level transitions.
-- =============================================================================

local Constants = require("src.config.constants")
local BuildFlags = require("src.config.build_flags")
local SaveGame = require("src.core.save_game")
local GameState = require("src.core.game_state")
local AssetLoader = require("src.assets.asset_loader")
local GalaxyMap = require("src.galaxy.galaxy_map")
local ShipFuel = require("src.galaxy.ship_fuel")
local HubGenerator = require("src.world.hub_generator")
local PlanetGenerator = require("src.world.planet_generator")
local TestArenaGenerator = require("src.world.test_arena_generator")
local TutorialMissionGenerator = require("src.world.tutorial_mission_generator")
local ItemFactory = require("src.items.item_factory")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local EnemySpawner = require("src.entities.enemy_spawner")
local Tutorial = require("src.game.tutorial")

local Session = {}
Session.__index = Session

function Session.new(assets)
    return setmetatable({
        assets = assets,
        state = nil,
        player = nil,
        ctx = nil,
        savedPreview = nil,

        -- UI state flags
        uiTab = "map",
        hubOverlay = nil,
        invOpen = false,
        pauseOpen = false,
        controlsOpen = false,
        helpOpen = false,
        rebindingAction = nil,
        titleOpen = true,
        deathModal = false,
        tutorial = nil,
        _arenaRackUsed = false,

        -- Camera screen shake & RMB cursor look-ahead offset
        shakeTimer = 0,
        shakeDuration = 0.01,
        shakeIntensity = 0,
        camOffsetX = 0,
        camOffsetY = 0,

        -- Star Map camera state
        mapCX = 0,
        mapCY = 0,
        mapZoom = 5.2,
        mapDragging = false,
        dragLastX = 0,
        dragLastY = 0,
        selectedNode = nil,

        -- Notifications & autosave
        toastMsg = "",
        toastTimer = 0,
        saveTimer = 0,
        smokeMode = false,
        isTestArena = false,
        isTutorialMission = false,
        suppressFireUntilRelease = false,
    }, Session)
end

function Session:toast(message)
    self.toastMsg = message
    self.toastTimer = 3.2
end

function Session:shake(intensity, duration)
    intensity = intensity or 4
    duration = duration or 0.14
    if intensity >= self.shakeIntensity or self.shakeTimer <= 0 then
        self.shakeIntensity = intensity
        self.shakeDuration = math.max(0.01, duration)
        self.shakeTimer = duration
    end
end

function Session:updateShake(dt)
    if self.shakeTimer > 0 then
        self.shakeTimer = math.max(0, self.shakeTimer - dt)
        if self.shakeTimer <= 0 then
            self.shakeIntensity = 0
        end
    end
end

function Session:getShakeOffset()
    if self.shakeTimer <= 0 or self.shakeIntensity <= 0 then
        return 0, 0
    end
    local falloff = self.shakeTimer / self.shakeDuration
    local mag = self.shakeIntensity * falloff
    return (math.random() * 2 - 1) * mag, (math.random() * 2 - 1) * mag
end

function Session:updateCameraLook(dt, sw, sh, isHoldingRMB, mx, my)
    local targetX, targetY = 0, 0
    if isHoldingRMB and mx and my and sw and sh then
        local maxX = Constants.CAMERA_LOOK_MAX_X
        local maxY = Constants.CAMERA_LOOK_MAX_Y
        targetX = math.max(-maxX, math.min(maxX, mx - sw * 0.5))
        targetY = math.max(-maxY, math.min(maxY, my - sh * 0.5))
    end
    local rate = isHoldingRMB and Constants.CAMERA_LOOK_SPEED or Constants.CAMERA_RETURN_SPEED
    local alpha = 1 - math.exp(-rate * math.max(0, dt or 0))
    self.camOffsetX = (self.camOffsetX or 0) + (targetX - (self.camOffsetX or 0)) * alpha
    self.camOffsetY = (self.camOffsetY or 0) + (targetY - (self.camOffsetY or 0)) * alpha
    if not isHoldingRMB then
        if math.abs(self.camOffsetX) < 0.5 then self.camOffsetX = 0 end
        if math.abs(self.camOffsetY) < 0.5 then self.camOffsetY = 0 end
    end
end

function Session:save()
    if self.isTestArena or self.isTutorialMission then return end
    SaveGame.write(self.state, not self.smokeMode)
end

function Session:inWalkableWorld()
    if self.ctx == nil or self.state == nil then return false end
    if self.state.location == "planet" then return true end
    if self.state.location == "hub" and self.hubOverlay == nil then return true end
    return false
end

function Session:isMapActive()
    if not self.state then return false end
    return (self.state.location == "ship" and self.uiTab == "map")
        or (self.state.location == "hub" and self.hubOverlay == "map")
end

function Session:enterHub(spawnTag)
    local node = GalaxyMap.getNodeByKey(self.state.seed, self.state.currentNodeKey)
    if node.kind ~= "hub" then
        self.state.location = "ship"
        self.ctx = nil
        return
    end

    local world = HubGenerator.generate(node, self.assets)
    local spawn = (spawnTag == "med" and world.medSpawn) or world.dockSpawn
    self.player.x = spawn.x
    self.player.y = spawn.y
    self.player.vx = 0
    self.player.vy = 0
    self.player.hp = self.player.maxHP
    self.player.energy = self.player.maxEnergy
    self.camOffsetX = 0
    self.camOffsetY = 0
    GrapplingHook.reset(self.player)

    self.ctx = {
        world = world,
        players = { { player = self.player, state = self.state } },
        localPlayer = self.player,
        enemies = {},
        guards = {},
        projectiles = {},
        particles = {},
        texts = {},
        loot = {},
        unlocked = {},
        respawnQueue = {},
        tileDeltas = {},
        zoneTime = 0,
        onToast = function(msg) self:toast(msg) end,
        onAutoSave = function() self:save() end,
        onShake = function(power, dur) self:shake(power, dur) end,
    }
    self.state.location = "hub"
    self.hubOverlay = nil
    self.invOpen = false
    self.suppressFireUntilRelease = true
    self:save()
end

function Session:beamDown(portalId)
    local node = GalaxyMap.getNodeByKey(self.state.seed, self.state.currentNodeKey)
    if node.kind ~= "planet" then
        self:toast("Dock at a Planet to beam down!")
        return
    end

    local world = PlanetGenerator.generate(node, self.assets)
    self.state.unlockedPortals[node.key] = self.state.unlockedPortals[node.key] or { surf_1 = true }

    local targetPortal = world.portals[1]
    for _, portal in ipairs(world.portals) do
        if portal.id == portalId then
            targetPortal = portal
            break
        end
    end

    self.player.x = targetPortal.x
    self.player.y = targetPortal.y
    self.player.vx = 0
    self.player.vy = 0
    self.player.hp = self.player.maxHP
    self.player.energy = self.player.maxEnergy
    self.camOffsetX = 0
    self.camOffsetY = 0
    GrapplingHook.reset(self.player)

    self.ctx = {
        world = world,
        players = { { player = self.player, state = self.state } },
        localPlayer = self.player,
        enemies = EnemySpawner.populatePlanet(world, node),
        guards = EnemySpawner.spawnLandingGuards(world, node),
        projectiles = {},
        particles = {},
        texts = {},
        loot = {},
        unlocked = self.state.unlockedPortals[node.key],
        respawnQueue = {},
        tileDeltas = {},
        zoneTime = 0,
        onToast = function(msg) self:toast(msg) end,
        onAutoSave = function() self:save() end,
        onShake = function(power, dur) self:shake(power, dur) end,
        onDeath = function(report)
            self.deathModal = true
            self:enterHub("med")
            self:toast("Resuscitated at " .. report.hubName .. "! Items dropped; starter gear issued.")
            self:save()
        end,
    }

    self.state.location = "planet"
    self.hubOverlay = nil
    self.invOpen = false
    self.suppressFireUntilRelease = true
    AssetLoader.playSound(self.assets, "portal")
    self:save()
end

function Session:beamUp()
    self.state.location = "ship"
    self.ctx = nil
    self.invOpen = false
    self.uiTab = "map"
    GrapplingHook.reset(self.player)
    AssetLoader.playSound(self.assets, "portal")
    self:save()
end

function Session:warpToNode(targetNode)
    local currentNode = GalaxyMap.getNodeByKey(self.state.seed, self.state.currentNodeKey)
    local distLY = GalaxyMap.distanceBetween(currentNode.x, currentNode.y, targetNode.x, targetNode.y)
    if distLY <= 0.01 then return end

    local ok, err = ShipFuel.consumeForJump(self.state.ship, distLY)
    if not ok then
        self:toast(err)
        return
    end

    self.state.currentNodeKey = targetNode.key
    self.state.visited = self.state.visited or {}
    self.state.visited[targetNode.key] = true
    self.selectedNode = targetNode
    self.mapCX = targetNode.x
    self.mapCY = targetNode.y
    self.hubOverlay = nil
    AssetLoader.playSound(self.assets, "warp")

    if targetNode.kind == "hub" then
        self:enterHub("dock")
        self:toast(string.format("Docked at %s! (-%.1f LY fuel)", targetNode.name, distLY))
    else
        self.state.location = "ship"
        self.ctx = nil
        self.uiTab = "map"
        self:toast(string.format("Warped to %s! (-%.1f LY fuel)", targetNode.name, distLY))
        self:save()
    end
end

function Session:emergencyTow()
    local currentNode = GalaxyMap.getNodeByKey(self.state.seed, self.state.currentNodeKey)
    local hub, distLY = GalaxyMap.nearestHub(self.state.seed, currentNode.x, currentNode.y)
    local towFee = math.floor(Constants.TOW_BASE_FEE + distLY * Constants.TOW_FEE_PER_LY)
    self.state.debt = self.state.debt + towFee
    self.state.currentNodeKey = hub.key
    self.selectedNode = hub
    self.mapCX = hub.x
    self.mapCY = hub.y
    self:enterHub("dock")
    self:toast(string.format("Emergency Tow to %s! +%d px Corporate Debt.", hub.name, towFee))
    AssetLoader.playSound(self.assets, "warp")
end

function Session:activateState(newState, shouldSave)
    self.isTestArena = false
    self.isTutorialMission = false
    self.state = GameState.normalizeLoaded(newState)
    self.player = PlayerStats.newPlayer(self.state)
    local currentNode = GalaxyMap.getNodeByKey(self.state.seed, self.state.currentNodeKey)
    self.selectedNode = currentNode
    self.mapCX = currentNode.x
    self.mapCY = currentNode.y
    self.titleOpen = false
    self.pauseOpen = false
    self.controlsOpen = false
    self.helpOpen = false
    self.rebindingAction = nil
    self.deathModal = false
    self.invOpen = false
    self.hubOverlay = nil
    self.tutorial = nil
    self._arenaRackUsed = false
    self.camOffsetX = 0
    self.camOffsetY = 0

    if currentNode.kind == "hub" then
        self:enterHub("dock")
    else
        self.state.location = "ship"
        self.ctx = nil
        self.uiTab = "map"
        if shouldSave then self:save() end
    end
end


function Session:enterTutorialMission()
    local tutorialState = GameState.new(202607)
    tutorialState.isTutorialMission = true
    tutorialState.pixels = 0
    tutorialState.stims = 0
    tutorialState.maxWeaponSlots = 1
    tutorialState.weaponSlots = {}
    tutorialState.equipped = {}
    tutorialState.backpack = {}
    tutorialState.ship = { fuel = 5, maxFuel = Constants.SHIP_MAX_FUEL_BASE }
    tutorialState.campaignGuideStep = 0

    self.isTestArena = false
    self.isTutorialMission = true
    self._arenaWeaponIdx = 2
    self._arenaRackUsed = false
    self.helpOpen = false
    self.state = tutorialState
    self.player = PlayerStats.newPlayer(tutorialState)

    local world = TutorialMissionGenerator.generate(self.assets)
    self.player.x = world.spawn.x
    self.player.y = world.spawn.y
    self.player.vx = 0
    self.player.vy = 0
    self.player.hp = self.player.maxHP
    self.player.energy = self.player.maxEnergy
    self.camOffsetX = 0
    self.camOffsetY = 0
    GrapplingHook.reset(self.player)

    self.tutorial = Tutorial.newMissionState(world)

    self.ctx = {
        world = world,
        players = { { player = self.player, state = self.state } },
        localPlayer = self.player,
        enemies = EnemySpawner.populatePlanet(world, world.node),
        guards = {},
        projectiles = {},
        particles = {},
        texts = {},
        loot = {},
        unlocked = {},
        respawnQueue = {},
        tileDeltas = {},
        zoneTime = 0,
        onToast = function(msg) self:toast(msg) end,
        onAutoSave = function() end,
        onShake = function(power, dur) self:shake(power, dur) end,
        onDeath = function()
            self:restartTutorialCheckpoint()
            self:toast("Respawned at last checkpoint (no gear lost).")
        end,
    }

    self.state.location = "planet"
    self.titleOpen = false
    self.pauseOpen = false
    self.controlsOpen = false
    self.rebindingAction = nil
    self.deathModal = false
    self.invOpen = false
    self.hubOverlay = nil
    self.suppressFireUntilRelease = true
    AssetLoader.playSound(self.assets, "portal")
    return true
end

function Session:restartTutorialCheckpoint()
    if not self.player or not self.ctx or not self.ctx.world then return end
    local cp = (self.tutorial and self.tutorial.checkpoint) or self.ctx.world.spawn
    self.player.x = cp.x
    self.player.y = cp.y
    self.player.vx = 0
    self.player.vy = 0
    self.player.hp = self.player.maxHP
    self.player.energy = self.player.maxEnergy
    self.camOffsetX = 0
    self.camOffsetY = 0
    GrapplingHook.reset(self.player)
end

function Session:completeTutorialMission()
    if SaveGame.hasSaveFile and SaveGame.hasSaveFile() then
        local loaded = SaveGame.read()
        if loaded then
            self:activateState(loaded, false)
            self:toast("Proving Grounds complete! Returned to your saved campaign.")
            return true
        end
    end
    local fresh = GameState.new()
    fresh.pixels = (fresh.pixels or 0) + 150
    fresh.stims = (fresh.stims or 0) + 1
    self:activateState(fresh, true)
    self.savedPreview = self.state
    self:toast("Frontier Graduate! +150 px & +1 Health Stim bonus awarded!")
    AssetLoader.playSound(self.assets, "levelup")
    return true
end

function Session:launchCampaignFromTutorial()
    return self:completeTutorialMission()
end

function Session:enterTestArena()
    if not BuildFlags.ENABLE_TEST_ARENA then
        return false
    end

    local arenaState = GameState.new(9999)
    arenaState.isTestArena = true
    arenaState.pixels = 9999
    arenaState.stims = 5
    arenaState.ship.maxFuel = 999
    arenaState.ship.fuel = 999
    arenaState.maxWeaponSlots = 2
    arenaState.weaponSlots[1] = ItemFactory.makeWeapon(9901, 1, 1.0, false, "ranged", "gun", 3, Constants.GEAR_RANDOM_ROLL_MEAN)
    arenaState.weaponSlots[2] = ItemFactory.makeWeapon(9902, 1, 1.0, false, "ranged", "plasma", 3, Constants.GEAR_RANDOM_ROLL_MEAN)
    arenaState.equipped.armor = ItemFactory.makeArmor(9903, 1, 1.0, "medium", 3)
    arenaState.equipped.grapple = ItemFactory.makeGrappleHook(9904, 1, 1.0, false, "tether", 3, Constants.GEAR_RANDOM_ROLL_MEAN)
    arenaState.equipped.pack = ItemFactory.makePack(9905, 1, 1.0, false, "jetpack", 3)
    arenaState.backpack = {
        { kind = "item", item = ItemFactory.makePack(9906, 1, 1.0, false, "glider", 3) },
    }

    self.isTestArena = true
    self.isTutorialMission = false
    self._arenaWeaponIdx = 2
    self._arenaRackUsed = false
    self.tutorial = nil
    self.helpOpen = false
    self.state = arenaState
    self.player = PlayerStats.newPlayer(arenaState)

    local world = TestArenaGenerator.generate(self.assets)
    self.player.x = world.spawn.x
    self.player.y = world.spawn.y
    self.player.vx = 0
    self.player.vy = 0
    self.player.hp = self.player.maxHP
    self.player.energy = self.player.maxEnergy
    self.camOffsetX = 0
    self.camOffsetY = 0
    GrapplingHook.reset(self.player)

    self.ctx = {
        world = world,
        players = { { player = self.player, state = self.state } },
        localPlayer = self.player,
        enemies = EnemySpawner.populatePlanet(world, world.node),
        guards = {},
        projectiles = {},
        particles = {},
        texts = {},
        loot = {},
        unlocked = { arena_reset = true, arena_exit = true },
        respawnQueue = {},
        tileDeltas = {},
        zoneTime = 0,
        onToast = function(msg) self:toast(msg) end,
        onAutoSave = function() end,
        onShake = function(power, dur) self:shake(power, dur) end,
        onDeath = function()
            self.player.x = world.spawn.x
            self.player.y = world.spawn.y
            self.player.vx = 0
            self.player.vy = 0
            self.camOffsetX = 0
            self.camOffsetY = 0
            self.state.ship.fuel = self.state.ship.maxFuel
            self:toast("Respawned in Tutorial Playground (no penalty).")
        end,
    }

    self.state.location = "planet"
    self.titleOpen = false
    self.pauseOpen = false
    self.controlsOpen = false
    self.rebindingAction = nil
    self.deathModal = false
    self.invOpen = false
    self.hubOverlay = nil
    self.suppressFireUntilRelease = true
    AssetLoader.playSound(self.assets, "portal")
    self:toast("Physics Sandbox & Shooting Range loaded! [E] Weapon Rack (8 weapons), [TAB] Jetpack/Glider.")
    return true
end

return Session
