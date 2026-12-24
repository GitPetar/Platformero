-- =============================================================================
-- SMOKE RENDER & AUTOMATED UNIT TEST SUITE
-- Supports:
--   --test           : Headless verification of unified Physics engine,
--                      grapple winch cancel momentum preservation, NaN/lag
--                      robustness, exponent 0.5 progression, armor mass trade-off,
--                      pure % mitigation, keybinds, galaxy, fuel, economy, hub.
--   --smoke-render   : Walks through Hub overlays, Cargo, and Omega planet.
--   --shot           : Captures Star Map zoom screenshots.
--   --preview-shots  : Captures Hub + Emerald Meadow Planet screenshots.
-- =============================================================================

local Constants = require("src.config.constants")
local Tiles = require("src.config.tiles")
local SaveGame = require("src.core.save_game")
local GameState = require("src.core.game_state")
local Keybinds = require("src.core.keybinds")
local ItemFactory = require("src.items.item_factory")
local Inventory = require("src.items.inventory")
local GalaxyMap = require("src.galaxy.galaxy_map")
local ShipFuel = require("src.galaxy.ship_fuel")
local WorldGrid = require("src.world.world_grid")
local PlanetGenerator = require("src.world.planet_generator")
local HubGenerator = require("src.world.hub_generator")
local HubMechanics = require("src.world.hub_mechanics")
local Physics = require("src.world.physics")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local PlayerMovement = require("src.player.player_movement")
local PlayerCombat = require("src.player.player_combat")
local PlayerDeath = require("src.player.player_death")
local EnemySpawner = require("src.entities.enemy_spawner")

local SmokeAndTests = {}

function SmokeAndTests.runUnitTests()
    print("=== RUNNING STARSTRIDER TEST SUITE ===")
    local state = GameState.new(1234)
    local player = PlayerStats.newPlayer(state)

    -- 1. Exponent 0.5 progression curve check
    assert(math.abs(ItemFactory.threatMultiplier(4) - 2.0) < 0.001, "Threat 4 must scale by 4^0.5 = 2.0x")
    assert(math.abs(ItemFactory.rarityMultiplier(4) - 2.0) < 0.001, "Rarity 4 must scale by 4^0.5 = 2.0x")
    local firstPointGain = PlayerStats.statCurve(1) - PlayerStats.statCurve(0)
    local fourthPointGain = PlayerStats.statCurve(4) - PlayerStats.statCurve(3)
    assert(firstPointGain > fourthPointGain, "Exponent 0.5 stat curve must yield diminishing marginal gains")

    -- 2. Armor Mass <-> Speed & Pure % Mitigation trade-off (zero flat soak)
    local savedArmor = state.equipped.armor
    state.equipped.armor = nil
    PlayerStats.recalculate(state, player)
    assert(math.abs(player.speed - Constants.PLAYER_BASE_WALK_SPEED) < 0.01, "Unarmored walk speed must equal base walk speed")
    assert(player.mass == Constants.PLAYER_MASS, "Unarmored mass must equal PLAYER_MASS")
    assert(player.mitigationPct == 0, "Unarmored 0-VIT mitigation must be 0%")

    local lightArmor = ItemFactory.makeArmor(101, 2, 2, "light")
    local mediumArmor = ItemFactory.makeArmor(102, 2, 2, "medium")
    local heavyArmor = ItemFactory.makeArmor(103, 2, 2, "heavy")

    state.equipped.armor = lightArmor
    PlayerStats.recalculate(state, player)
    local lightSpeed, lightMass, lightMit = player.speed, player.mass, player.mitigationPct

    state.equipped.armor = mediumArmor
    PlayerStats.recalculate(state, player)
    local medSpeed, medMass, medMit = player.speed, player.mass, player.mitigationPct

    state.equipped.armor = heavyArmor
    PlayerStats.recalculate(state, player)
    local heavySpeed, heavyMass, heavyMit = player.speed, player.mass, player.mitigationPct

    assert(lightMass < medMass and medMass < heavyMass, "Armor mass must rise from Light -> Medium -> Heavy")
    assert(lightSpeed > medSpeed and medSpeed > heavySpeed, "Heavier armor mass must slow movement speed")
    assert(lightMit < medMit and medMit < heavyMit, "Heavier armor mass must offer higher % protection")
    assert(heavySpeed >= Constants.PLAYER_BASE_WALK_SPEED * Constants.ARMOR_MIN_SPEED_RATIO - 0.01, "Heavy armor speed must respect playable floor")

    -- Pure % mitigation (no flat soak): equal defense halves any hit proportionally
    assert(PlayerCombat.calculateDamageTaken(100, Constants.ARMOR_MITIGATION_REF) == 50, "Ref defense must mitigate 100 DMG to 50")
    assert(PlayerCombat.calculateDamageTaken(10, Constants.ARMOR_MITIGATION_REF) == 5, "Ref defense must mitigate 10 DMG to 5 (no flat soak)")
    assert(PlayerCombat.calculateDamageTaken(100, Constants.ARMOR_MITIGATION_REF * 2) == 33, "2x Ref defense must mitigate 100 DMG to 33")

    state.equipped.armor = savedArmor
    PlayerStats.recalculate(state, player)
    assert(player.jumpVel == Constants.PLAYER_BASE_JUMP_SPEED, "Base jump speed should be tuned reduced value")

    -- 3. Unified Newtonian physics: mass-scaled impulse, drag, NaN/Inf resilience
    local lightDrone = { vx = 0, vy = 0, mass = 22, drag = 0.0012, linearDrag = 1.4 }
    local heavyBoss = { vx = 0, vy = 0, mass = 650, drag = 0.0003, linearDrag = 0.5 }
    Physics.applyImpulse(lightDrone, 7000, 0)
    Physics.applyImpulse(heavyBoss, 7000, 0)
    assert(lightDrone.vx > heavyBoss.vx * 20, "Light drone must accelerate far more than heavy boss under equal impulse")
    local speedBeforeDrag = lightDrone.vx
    Physics.integrateForces(lightDrone, 0.1, 0)
    assert(lightDrone.vx < speedBeforeDrag, "Aerodynamic drag must damp velocity over time")
    assert(player.mass > Constants.PLAYER_MASS, "Equipped starter armor must increase player mass above base")

    -- NaN / Inf / negative mass guard
    local corruptBody = { x = 0 / 0, y = math.huge, vx = 0 / 0, vy = -math.huge, mass = -5 }
    Physics.ensureBody(corruptBody)
    assert(corruptBody.x == 0 and corruptBody.y == 0 and corruptBody.vx == 0 and corruptBody.vy == 0 and corruptBody.mass > 0, "Physics.ensureBody must sanitize NaN/Inf/invalid mass")

    -- 4. Customizable keybinds (rebind, label, reset, save roundtrip)
    assert(Keybinds.getKey(state, "grapple") == "f", "Default grapple key must be 'f'")
    Keybinds.setKey(state, "grapple", "r")
    assert(Keybinds.isActionKey(state, "grapple", "r") and Keybinds.label(state, "grapple") == "R", "Rebound grapple key must resolve")
    Keybinds.resetToDefaults(state)
    assert(Keybinds.getKey(state, "grapple") == "f", "Reset must restore default grapple key")

    -- 5. Unified Pendulum Grappling Hook: winch pull + cancel mid-pull momentum preservation!
    assert(state.equipped.grapple ~= nil, "Starter grappling hook should be equipped")
    assert(state.equipped.grapple.slotType == "grapple", "Starter grapple slotType must be 'grapple'")

    local testHubNode = GalaxyMap.collapseCell(1234, 0, 0)
    local testHub = HubGenerator.generate(testHubNode, nil)
    local testCtx = { world = testHub, particles = {}, texts = {}, fx = {}, loot = {}, enemies = {}, projectiles = {} }
    player.x = testHub.dockSpawn.x
    player.y = testHub.dockSpawn.y
    player.vx = 0
    player.vy = 0

    local _, _, foundCeilingAnchor = GrapplingHook.findAimAnchor(testHub, player, state.equipped.grapple, -math.pi * 0.5)
    assert(foundCeilingAnchor == true, "Grapple aim raycast must detect solid ceiling anchor in range")

    GrapplingHook.update(testCtx, state, player, 0.016, { grapplePressed = true, aimAngle = -math.pi * 0.5 }, nil)
    assert(player.grapple.state == "shooting" or player.grapple.state == "latched", "Grapple should shoot and not self-cancel")
    for _ = 1, 30 do
        GrapplingHook.update(testCtx, state, player, 0.02, { up = false, down = false, left = false, right = false, jumpPressed = false }, nil)
        Physics.step(testHub, player, 0.02)
        if GrapplingHook.isLatched(player) then break end
    end
    assert(GrapplingHook.isLatched(player) and player.tether ~= nil, "Grapple hook must latch and attach unified Physics tether")
    assert(player.grapple.ropeLength > 0, "Latched pendulum grapple must lock a positive rope length")

    local ropeBefore = player.grapple.ropeLength
    for _ = 1, 8 do
        GrapplingHook.update(testCtx, state, player, 0.02, { up = true, right = true, down = false, left = false, jumpPressed = false }, nil)
        Physics.step(testHub, player, 0.02)
    end
    assert(player.tether.length < ropeBefore, "Holding Up while latched must reel in the rope")
    assert(player.vx > 0, "Holding Right while swinging must pump tangential momentum")
    assert(player.vy < -180, "Reeling up must impart real upward physical velocity (not teleportation)")

    -- CRITICAL REGRESSION TEST: Cancel grapple with F (no jump boost!) while reeling up -> momentum MUST continue!
    local yAtCancel = player.y
    GrapplingHook.release(player, false, nil)
    assert(not GrapplingHook.isLatched(player) and player.tether == nil, "Cancel must clear tether cleanly")
    assert(player.vy < -180, "Canceling grapple mid-pull must preserve upward momentum")
    for _ = 1, 4 do
        Physics.step(testHub, player, 0.016)
    end
    assert(player.y < yAtCancel - 10, "After canceling grapple mid-pull, player must continue rising from preserved momentum")

    -- Air momentum conservation above walk speed
    player.onGround = false
    player.vx = 420
    player.vy = 0
    PlayerMovement.updateVelocity(testCtx, state, player, 0.016, { right = true }, nil)
    Physics.step(testHub, player, 0.016)
    assert(player.vx > 380, "Air steering + unified Physics must preserve slingshot momentum above normal walk speed")

    -- Directional mass-scaled damage knockback
    player.invuln = 0
    player.vx = 0
    player.vy = 0
    PlayerCombat.damagePlayer(testCtx, state, player, 10, nil, -1, 20000)
    assert(player.vx < -100 and player.vy < -80, "Damage knockback must launch player away from hit")
    assert(player.knockbackTimer > 0, "Damage knockback must trigger brief stun window")
    player.knockbackTimer = 0
    player.invuln = 0

    -- 6. Equip/Unequip grappling hook through backpack
    local newHook = ItemFactory.makeGrappleHook(777, 3, 3, false, "maggrapple")
    assert(Inventory.tryAddToBackpack(state, { kind = "item", item = newHook }), "Should add new grapple to backpack")
    assert(Inventory.equipFromBackpack(state, player, #state.backpack, PlayerStats.recalculate), "Should equip grapple from backpack")
    assert(state.equipped.grapple.grappleId == "maggrapple", "Equipped grapple should now be Mag-Grapple Rig")

    -- 7. Superposition galaxy landmarks & nearestHub
    local hub0 = GalaxyMap.collapseCell(1234, 0, 0)
    assert(hub0.kind == "hub", "0,0 must be Central Hub")
    local omega = GalaxyMap.collapseCell(1234, 8, 6)
    assert(omega.isOmega and omega.threat == 5, "8,6 must be Omega Boss Threat 5")
    local nearHub, nearDist = GalaxyMap.nearestHub(1234, 68, 51)
    assert(nearHub and nearHub.kind == "hub" and nearDist > 0, "nearestHub must resolve")

    -- 8. 3 Fuel Types & Bulk Capacity
    state.ship.fuelBay = {}
    state.ship.maxFuelBulk = 6
    assert(ShipFuel.addToBay(state.ship, "crude"), "Crude (4 bulk) should fit in 6 bulk bay")
    local okSecondCrude = ShipFuel.addToBay(state.ship, "crude")
    assert(not okSecondCrude, "Second crude (8 bulk) should exceed 6 bulk bay")
    assert(ShipFuel.addToBay(state.ship, "refined"), "Refined (2 bulk) should fit in remaining 2 bulk")
    assert(ShipFuel.totalPower(state.ship) == 32, "Crude(10) + Refined(22) must equal 32 LY")
    assert(ShipFuel.consumeForJump(state.ship, 20), "Should jump 20 LY")
    assert(math.abs(ShipFuel.totalPower(state.ship) - 12) < 0.01, "Remaining fuel should be 12 LY")

    -- 9. Weapon slots (1 -> 3) & 1.5s swap
    assert(state.maxWeaponSlots == 1, "Start with 1 weapon slot")
    state.maxWeaponSlots = 3
    state.weaponSlots[2] = ItemFactory.makeWeapon(555, 2, 3, false, "melee", "katana")
    assert(PlayerStats.requestWeaponSwap(state, player, 2, nil), "Swap to slot 2 must succeed")
    assert(math.abs(player.swapTimer - Constants.WEAPON_SWAP_DURATION) < 0.001, "Swap timer must be 1.50s")

    -- 10. Wrapping planet, boss arena & Sovereign Architect
    local planet = PlanetGenerator.generate(omega, nil)
    assert(#planet.portals >= 6, "Planet must have 6 portals")
    assert(planet.bossSpawn and planet.bossSpawn.isOmega, "Omega planet must spawn Final Boss")
    assert(WorldGrid.shortestHorizontalDistance(10, Constants.WORLD_WIDTH_PIXELS - 10) == 20, "Horizontal wrapping seam must be shortest distance")
    local enemies = EnemySpawner.populatePlanet(planet, omega)
    local foundOmega = false
    for _, enemy in ipairs(enemies) do
        assert(enemy.mass and enemy.mass > 0, "Every spawned enemy must have positive physical mass")
        if enemy.isOmega then foundOmega = true end
    end
    assert(foundOmega, "Sovereign Architect boss must spawn")

    -- 11. Death -> Hospital -> Flat Fee -> Debt -> Impound (including grapple!) -> Loaners
    state.currentNodeKey = omega.key
    state.pixels = 20
    state.debt = 0
    local report = PlayerDeath.handleDeath(state, player, nil, nil)
    assert(state.location == "hub", "Death must teleport player to Hospital Hub")
    assert(state.debt >= 130, "Unpaid medical fee must become Debt")
    assert(state.equipped.grapple == nil, "Non-loaner grapple hook must be impounded on death")
    assert(report.impoundedCount >= 3, "Equipped weapons and grapple must be impounded")
    assert(state.impound[1].baseHalf > 0 and state.impound[1].deliveryFee > 0, "Impound cost must include 50% base + distance fee")
    local loanerWeapon = ItemFactory.makeWeapon(99, 1, 1, true, "ranged", "pistol")
    assert(loanerWeapon.isLoaner == true, "Loaner weapons must carry isLoaner flag")
    local loanerHook = ItemFactory.makeGrappleHook(100, 1, 1, true, "cable")
    assert(loanerHook.isLoaner == true and loanerHook.slotType == "grapple", "Loaner grapple must carry isLoaner flag")

    -- 12. Debt interest tick
    local debtBefore = state.debt
    state.gameTime = state.nextInterestTime + 1
    GameState.applyDebtInterest(state, nil, nil)
    assert(state.debt > debtBefore, "Corporate debt must accrue 5% interest")

    -- 13. XP & Level up
    PlayerStats.grantExperience(state, player, 250, nil, nil)
    assert(state.level >= 2 and state.statPoints >= 2, "XP gain must trigger level up")

    -- 14. Save / Load roundtrip (including custom keybinds)
    Keybinds.setKey(state, "grapple", "c")
    local serialized = SaveGame.serialize(state)
    local chunk = (loadstring or load)("return " .. serialized)
    local reloaded = chunk()
    assert(reloaded.level == state.level and reloaded.debt == state.debt and reloaded.seed == state.seed, "Save/Load roundtrip must match")
    assert(reloaded.keybinds and reloaded.keybinds.grapple == "c", "Custom keybinds must survive Save/Load roundtrip")

    -- 15. Walkable Hub interior doors, terminals, elevator, stairs
    local hubWorld = HubGenerator.generate(hub0, nil)
    assert(hubWorld.isHub and #hubWorld.doors == 7 and #hubWorld.terminals == 5 and hubWorld.elevator, "Hub interior must build 7 doors, 5 terminals, and elevator")
    local firstDoor = hubWorld.doors[1]
    assert(WorldGrid.isSolid(hubWorld, firstDoor.tx, firstDoor.tyTop), "Closed Hub door must be solid")
    HubMechanics.toggleDoor(hubWorld, firstDoor)
    assert(not WorldGrid.isSolid(hubWorld, firstDoor.tx, firstDoor.tyTop), "Opened Hub door must be passable")
    local stairTileY = nil
    for ty = 1, Constants.WORLD_HEIGHT_TILES do
        if WorldGrid.getTile(hubWorld, 51, ty) == Tiles.ID.STAIR_L then
            stairTileY = ty
            break
        end
    end
    assert(stairTileY ~= nil, "Hub interior must have STAIR_L ramp")
    local stairTester = { x = 51.9 * Constants.TILE_SIZE, y = (stairTileY + 1) * Constants.TILE_SIZE, vx = -140, vy = 0, w = 24, h = 54, onGround = true }
    local startY = stairTester.y
    for _ = 1, 15 do
        Physics.moveAndCollide(hubWorld, stairTester, 0.02, false)
    end
    assert(stairTester.y < startY - 12, "Walking onto STAIR_L must smoothly climb upward")

    print("ALL TESTS PASSED!")
end

function SmokeAndTests.updateSmokeFrame(session, smokeState)
    smokeState.frames = smokeState.frames + 1

    if smokeState.previewMode then
        if smokeState.frames == 2 then
            love.graphics.captureScreenshot("preview_hub.png")
        elseif smokeState.frames == 4 then
            local targetNode = nil
            local nearby = GalaxyMap.queryRegion(session.state.seed, -40, -40, 40, 40)
            for _, node in ipairs(nearby) do
                if node.kind == "planet" and node.biomeIdx == 1 then
                    targetNode = node
                    break
                end
            end
            targetNode = targetNode or GalaxyMap.collapseCell(session.state.seed, 1, 0)
            session.state.currentNodeKey = targetNode.key
            session:beamDown("surf_1")
        elseif smokeState.frames == 6 then
            love.graphics.captureScreenshot("preview_planet.png")
        elseif smokeState.frames >= 8 then
            print("PREVIEW SHOTS OK")
            love.event.quit(0)
        end
        return
    end

    if smokeState.shotMode then
        session.hubOverlay = "map"
        local zoomLevels = { 5.2, 8, 11 }
        local z = zoomLevels[smokeState.frames]
        if z then
            session.mapZoom = z
            love.graphics.captureScreenshot("map_" .. z .. ".png")
        elseif smokeState.frames > 5 then
            love.event.quit(0)
        end
        return
    end

    if smokeState.frames == 2 then session.hubOverlay = "map"
    elseif smokeState.frames == 3 then session.hubOverlay = "med"
    elseif smokeState.frames == 4 then session.hubOverlay = "depot"
    elseif smokeState.frames == 5 then session.hubOverlay = "qol"
    elseif smokeState.frames == 6 then session.hubOverlay = nil; session.invOpen = true
    elseif smokeState.frames == 7 then
        session.invOpen = false
        local omega = GalaxyMap.collapseCell(session.state.seed, 8, 6)
        session.state.currentNodeKey = omega.key
        session:beamDown("surf_1")
    elseif smokeState.frames >= 13 then
        print("SMOKE RENDER OK")
        love.event.quit(0)
    end
end

return SmokeAndTests
