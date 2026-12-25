-- =============================================================================
-- SMOKE RENDER & AUTOMATED UNIT TEST SUITE
-- Supports:
--   --test           : Headless verification of v0.8.0 Power = DPS * EHP,
--                      2^(1/10) attribute scaling, AR = TotalMass * Quality,
--                      Pen/(Pen+AR) pure % mitigation, Accuracy Crit identity,
--                      unified Physics engine, grapple cancel momentum, NaN/lag
--                      robustness, keybinds, galaxy, fuel, economy, hub.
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
local LootBudget = require("src.items.loot_budget")
local VendorStock = require("src.items.vendor_stock")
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
    print("=== RUNNING STARSTRIDER TEST SUITE (v0.13.0) ===")
    local state = GameState.new(1234)
    local player = PlayerStats.newPlayer(state)

    -- 1. Exponential 2^(1/10) per-level attribute scaling & exact Accuracy Crit identity
    assert(math.abs(PlayerStats.attributeMultiplier(10) - 2.0) < 0.0001, "10 attribute points must cleanly double (2.0x)")
    assert(math.abs(PlayerStats.attributeMultiplier(1) - Constants.LEVEL_POWER_STEP) < 0.0001, "1 attribute point must equal 2^(1/10)")
    assert(math.abs(ItemFactory.threatMultiplier(4) - 2.0) < 0.001, "Threat 4 must scale by 4^0.5 = 2.0x")
    assert(math.abs(ItemFactory.rarityMultiplier(4) - 2.0) < 0.001, "Rarity 4 must scale by 4^0.5 = 2.0x")

    for _, accPts in ipairs({ 0, 5, 10, 20 }) do
        local cr = PlayerStats.attributeMultiplier(accPts) - 1.0
        local p = PlayerStats.critChance(cr)
        local mult = PlayerStats.critDamageMultiplier(cr)
        local expectedAvg = (1.0 - p) * 1.0 + p * mult
        assert(math.abs(expectedAvg - (cr + 1.0)) < 1e-6, "Crit expected multiplier must equal CR + 1 exactly")
    end

    -- 2. Armor Rating = TotalMass * ArmorQuality, Energy-derived Speed, Strength & Penetration
    local savedArmor = state.equipped.armor
    state.equipped.armor = nil
    PlayerStats.recalculate(state, player)
    assert(player.mass == Constants.PLAYER_MASS, "Unarmored mass must equal PLAYER_MASS")
    assert(math.abs(player.armorQuality - Constants.BASE_ARMOR_QUALITY) < 1e-6, "Naked creature must have BASE_ARMOR_QUALITY")
    assert(math.abs(player.damageShare - 0.5) < 1e-6, "Naked equal-tier DamageShare must equal 0.50")
    assert(math.abs(player.speed - Constants.PLAYER_BASE_WALK_SPEED) < 0.05, "Unarmored 0-STR walk speed must equal base walk speed")
    assert(math.abs(player.jumpVel - Constants.PLAYER_BASE_JUMP_SPEED) < 0.05, "Unarmored 0-STR jump speed must equal base jump speed")

    local lightArmor = ItemFactory.makeArmor(101, 2, 2, "light")
    local mediumArmor = ItemFactory.makeArmor(102, 2, 2, "medium")
    local heavyArmor = ItemFactory.makeArmor(103, 2, 2, "heavy")
    assert(ItemFactory.armorQualityFromValue(300) > ItemFactory.armorQualityFromValue(65), "Higher-value armor must yield higher ArmorQuality")

    state.equipped.armor = lightArmor
    PlayerStats.recalculate(state, player)
    local lightSpeed, lightMass, lightAR = player.speed, player.mass, player.armorRating

    state.equipped.armor = mediumArmor
    PlayerStats.recalculate(state, player)
    local medSpeed, medMass, medAR = player.speed, player.mass, player.armorRating

    state.equipped.armor = heavyArmor
    PlayerStats.recalculate(state, player)
    local heavySpeed, heavyMass, heavyAR = player.speed, player.mass, player.armorRating

    assert(lightMass < medMass and medMass < heavyMass, "Armor mass must rise from Light -> Medium -> Heavy")
    assert(lightSpeed > medSpeed and medSpeed > heavySpeed, "Heavier armor mass must slow movement speed via sqrt(2E/M)")
    assert(lightAR < medAR and medAR < heavyAR, "Heavier armor mass must increase Armor Rating (TotalMass * Quality)")

    -- Strength increases Move/Jump Energy, letting player move faster in heavy armor
    state.stats.str = 10
    PlayerStats.recalculate(state, player)
    assert(player.speed > heavySpeed * 1.35, "10 STR (2x Move Energy) must boost heavy-armor speed by ~sqrt(2)")
    state.stats.str = 0

    -- Decoupled Pure % Mitigation: DamageShare = (Pen / (Pen + Quality)) * (BaseMass / TotalMass)
    assert(PlayerCombat.calculateDamageTaken(100, 20, 20) == 50, "Equal Pen and Quality at BaseMass must mitigate 100 DMG to 50")
    assert(PlayerCombat.calculateDamageTaken(10, 20, 20) == 5, "Equal Pen and Quality must mitigate 10 DMG to 5 (no flat soak)")
    assert(PlayerCombat.calculateDamageTaken(100, 40, 20) == 33, "2x Quality vs Pen must mitigate 100 DMG to 33")
    assert(PlayerCombat.calculateDamageTaken(100, 20, 20, 150, 75) == 25, "2x TotalMass must independently halve damage (50 -> 25)")

    -- Algebraic Mass-Independence of Penetration: doubling Pen gives identical % DPS gain at 1x and 4x mass
    local gainLight = PlayerStats.damageShare(40, 20, 75, 75) / PlayerStats.damageShare(20, 20, 75, 75)
    local gainHeavy = PlayerStats.damageShare(40, 20, 300, 75) / PlayerStats.damageShare(20, 20, 300, 75)
    assert(math.abs(gainLight - gainHeavy) < 1e-6, "Penetration scaling must be strictly independent of Armor Mass")

    state.equipped.armor = savedArmor
    PlayerStats.recalculate(state, player)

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

    -- Unified Collision Damage (Tile Mass = 1,000,000 kg, Fall/Wall/Creature, <1% maxHP ignored)
    assert(Constants.TILE_WALL_MASS >= 1000000, "Solid tiles must have massive TILE_WALL_MASS")
    assert(Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 390, Constants.COLLISION_SAFE_FALL_SPEED) == 0, "Normal jump landing must deal 0 fall damage")
    local fallRaw = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 800, Constants.COLLISION_SAFE_FALL_SPEED)
    assert(fallRaw > 20, "High-speed fall against TILE_WALL_MASS must generate significant kinetic impact damage")
    local lightVsHeavy = Physics.computeImpactDamage(22, 90, 520, Constants.COLLISION_SAFE_WALL_SPEED)
    local heavyVsLight = Physics.computeImpactDamage(90, 22, 520, Constants.COLLISION_SAFE_WALL_SPEED)
    assert(math.abs(lightVsHeavy - heavyVsLight) < 0.001, "Reduced-mass collision energy must be symmetric between two colliding creatures")
    assert(Physics.shouldApplyCollisionDamage(0.99, 100) == false, "Collision damage below 1% maxHP must be ignored")
    assert(Physics.shouldApplyCollisionDamage(1.00, 100) == true, "Collision damage at or above 1% maxHP must apply")

    local hpBeforeScuff = player.hp
    player.collisionDamageCd = 0
    local scuffApplied = PlayerCombat.applyCollisionDamage(nil, state, player, 0.5, "FALL", nil)
    assert(scuffApplied == 0 and player.hp == hpBeforeScuff, "Sub-1% maxHP scuff must deal 0 damage to player")

    -- Per-tile restitution (e) & Conservation of Energy: rebound (e^2) + damage (1 - e^2) = 1.0
    assert(Tiles.getRestitution(Tiles.ID.DIRT) < Tiles.getRestitution(Tiles.ID.ROCK), "Rock must be bouncier than Dirt")
    assert(Tiles.getRestitution(Tiles.ID.ROCK) < Tiles.getRestitution(Tiles.ID.METAL), "Metal must be bouncier than Rock")
    local dmgInelastic = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 700, Constants.COLLISION_SAFE_WALL_SPEED, 0.0)
    local dmgHalfBounce = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 700, Constants.COLLISION_SAFE_WALL_SPEED, 0.5)
    local dmgPerfectElastic = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 700, Constants.COLLISION_SAFE_WALL_SPEED, 1.0)
    assert(math.abs((dmgHalfBounce / dmgInelastic) - 0.75) < 1e-6, "At e=0.5, damage share must equal 1 - e^2 = 0.75")
    assert(dmgPerfectElastic == 0, "Perfectly elastic collision (e=1.0) must deal 0 collision damage")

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
    PlayerCombat.damagePlayer(testCtx, state, player, 10, nil, -1, 20000, Constants.BASE_PENETRATION)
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

    -- 10. Wrapping planet, boss arena, Enemy Power = DPS * EHP & linear XP
    local planet = PlanetGenerator.generate(omega, nil)
    assert(#planet.portals >= 6, "Planet must have 6 portals")
    assert(planet.bossSpawn and planet.bossSpawn.isOmega, "Omega planet must spawn Final Boss")
    assert(WorldGrid.shortestHorizontalDistance(10, Constants.WORLD_WIDTH_PIXELS - 10) == 20, "Horizontal wrapping seam must be shortest distance")
    local enemies = EnemySpawner.populatePlanet(planet, omega)
    local foundOmega = false
    for _, enemy in ipairs(enemies) do
        assert(enemy.mass and enemy.mass > 0, "Every spawned enemy must have positive physical mass")
        assert(enemy.armorRating and enemy.armorRating > 0, "Every spawned enemy must have positive Armor Rating")
        assert(enemy.penetration and enemy.penetration >= Constants.BASE_PENETRATION, "Every spawned enemy must have baseline Penetration")
        assert(enemy.power and math.abs(enemy.power - (enemy.dps * enemy.ehp)) < 0.1, "Enemy Power must equal DPS * EHP")
        assert(enemy.xp and enemy.xp >= 5, "Enemy XP must scale linearly from Power")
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

    -- 13. XP & Level up (+1 Stat Pt per level, xpNext = 100 * 2^((level-1)/5))
    local levelBefore = state.level
    local ptsBefore = state.statPoints
    PlayerStats.grantExperience(state, player, 100, nil, nil)
    assert(state.level == levelBefore + 1 and state.statPoints == ptsBefore + 1, "Level up must grant +1 Stat Pt")
    local expectedNext = math.floor(100 * math.pow(2, (state.level - 1) / 5) + 0.5)
    assert(state.xpNext == expectedNext, "XP threshold must follow 100 * 2^((level - 1) / 5)")

    -- 14. Save / Load roundtrip & legacy save migration (cap/pwr -> bat, agi -> str)
    Keybinds.setKey(state, "grapple", "c")
    local serialized = SaveGame.serialize(state)
    local chunk = (loadstring or load)("return " .. serialized)
    local reloaded = chunk()
    assert(reloaded.level == state.level and reloaded.debt == state.debt and reloaded.seed == state.seed, "Save/Load roundtrip must match")
    assert(reloaded.keybinds and reloaded.keybinds.grapple == "c", "Custom keybinds must survive Save/Load roundtrip")

    local legacySave = GameState.normalizeLoaded({
        stats = { vit = 2, cap = 1, pwr = 3, agi = 2 },
    })
    assert(legacySave.stats.vit == 2 and legacySave.stats.str == 2 and legacySave.stats.bat == 4 and legacySave.stats.acc == 0,
        "Legacy saves must seamlessly migrate cap/pwr -> bat and agi -> str")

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

    -- 16. Decoupled ArmorQuality + ArmorMass & Collision Penetration Scaling
    local checkArmor = ItemFactory.makeArmor(303, 2, 2, "heavy")
    state.equipped.armor = checkArmor
    PlayerStats.recalculate(state, player)
    local expectedQ = Constants.BASE_ARMOR_QUALITY + checkArmor.armorQuality
    local expectedM = Constants.PLAYER_MASS + checkArmor.mass
    local expectedShare = (Constants.BASE_PENETRATION / (Constants.BASE_PENETRATION + expectedQ)) * (Constants.PLAYER_MASS / expectedM)
    assert(math.abs(player.damageShare - expectedShare) < 1e-6,
        "Player DamageShare must equal (Pen/(Pen+Quality)) * (BaseMass/TotalMass)")
    -- Mass-scaled Collision Penetration (Square-Cube Law) & High-Quality Protection
    assert(math.abs(Physics.collisionPenetrationFromMass(Constants.PLAYER_MASS) - Constants.BASE_PENETRATION) < 1e-6,
        "Base-mass creature wall collision Pen must equal BASE_PENETRATION")
    assert(math.abs(Physics.collisionPenetrationFromMass(150) - 40) < 1e-6, "150kg heavy armor must yield collision Pen 40")
    assert(Physics.collisionPenetrationFromMass(150) > Physics.collisionPenetrationFromMass(25) * 5.9,
        "Heavy rammer must have proportionally higher collision Pen than lightweight drone")

    player.armorQuality = 100000
    player.mass = Constants.PLAYER_MASS
    player.hp = player.maxHP
    player.collisionDamageCd = 0
    local ultraArmorWallDmg = PlayerCombat.applyCollisionDamage(nil, state, player, 40, "WALL SLAM", nil)
    assert(ultraArmorWallDmg == 0, "100,000 ArmorQuality must never be bypassed by a wall slam")
    PlayerStats.recalculate(state, player)

    -- Energy-conserving Knockback (y * E) -> Wall Slam roundtrip: zero energy created or destroyed
    local totalE, mProj, mTarget = 60, 25, 75
    local kbEnergy = totalE * (mProj / (mProj + mTarget)) -- y * E = 15
    local kbSpeed = Physics.knockbackSpeedFromEnergy(kbEnergy, mTarget)
    local wallRaw = Physics.computeImpactDamage(mTarget, Constants.TILE_WALL_MASS, kbSpeed, 0, 0.0)
    assert(math.abs(wallRaw - kbEnergy) < 0.05, "Knockback energy y*E must roundtrip cleanly into wall-slam raw damage")

    -- 17. Power-Driven Loot Budget (50% item deduction, zero loot debt, EncounterPower)
    assert(math.abs(LootBudget.computeEncounterPower({ 1, 4 }) - 9.0) < 1e-6, "Encounter power (sqrt(1)+sqrt(4))^2 must equal 9")
    local dummyEnemy = { power = 2000, goldPct = 0.50 }
    local dryKill = LootBudget.settleKill(dummyEnemy, 1, 1.0, {})
    local itemKill = LootBudget.settleKill(dummyEnemy, 1, 1.0, { { payload = { kind = "stim", amount = 1 }, value = 40 } })
    local hugeDropKill = LootBudget.settleKill(dummyEnemy, 1, 1.0, { { payload = { kind = "stim", amount = 1 }, value = 9999 } })
    assert(dryKill.pixelsNow - itemKill.pixelsNow == 20, "Dropped item worth 40 must deduct exactly 50% (20 px) from pixel payout")
    assert(hugeDropKill.pixelsNow == 0 and hugeDropKill.overage > 0, "Loot overage must floor pixelsNow at 0 with zero loot debt")

    -- 18. 100/50/25 Economy & Persisted Budget-Stocked Hub Vendor
    assert(Constants.LOOT_CHARGE_RATIO == 0.50 and Constants.ITEM_SALVAGE_RATIO == 0.25 and Constants.FUEL_SELL_RATIO == 0.25,
        "Economy must enforce 100% buy / 50% loot-charge / 25% salvage")
    local stockA = VendorStock.getOrCreateStock(state, "0,0", 1)
    local stockB = VendorStock.getOrCreateStock(state, "0,0", 1)
    assert(stockA == stockB and #stockA.items > 0, "Opening Hub Vendor must persist stock without rerolling")
    local totalSticker = 0
    for _, it in ipairs(stockA.items) do totalSticker = totalSticker + (it.value or 0) end
    assert(totalSticker <= stockA.budget, "Vendor stock total sticker value must never exceed vendor budget")
    state.pixels = 5000
    state.backpack = {}
    local firstPrice = stockA.items[1].value
    local boughtOk = VendorStock.buyItem(state, "0,0", 1)
    assert(boughtOk and state.pixels == 5000 - firstPrice, "Buying from Hub Vendor must charge 100% sticker")

    -- 19. Post-mitigation 50%..150% damage roll bounds
    assert(PlayerCombat.rollPostMitigation(100, Constants.DAMAGE_ROLL_MIN) == 50, "Min roll must be 50% post-mitigation")
    assert(PlayerCombat.rollPostMitigation(100, Constants.DAMAGE_ROLL_MAX) == 150, "Max roll must be 150% post-mitigation")

    -- 20. Equal Battery DPS across weapon rates & Kinetic Impact Speed <-> Energy roundtrip
    local fastPistol = ItemFactory.makeWeapon(901, 1, 1, false, "ranged", "pistol")
    local slowRail = ItemFactory.makeWeapon(902, 1, 1, false, "ranged", "railgun")
    local pistolDps = fastPistol.energyPerShot / fastPistol.rate
    local railDps = slowRail.energyPerShot / slowRail.rate
    assert(math.abs(pistolDps - railDps) < 0.01, "Different fire-rate weapons must output identical Battery DPS")
    assert(math.abs(pistolDps - Constants.BATTERY_BASE_POWER) < 0.01, "Tier-1 weapon DPS must equal BATTERY_BASE_POWER")

    local testSpeed = Physics.projectileSpeedFromEnergy(25, 2.0)
    local recoveredEnergy = Physics.projectileEnergyFromSpeed(testSpeed, 2.0)
    assert(math.abs(recoveredEnergy - 25) < 0.01, "Kinetic energy at launch speed must roundtrip cleanly")
    assert(Physics.projectileEnergyFromSpeed(testSpeed * 0.5, 2.0) < recoveredEnergy * 0.3, "Slower impact speed must deal proportionally less kinetic damage")

    -- 21. Hub-distance Enemy Power scaling & 3-hit / 1.0s equal-stat pacing
    local nearScale = EnemySpawner.hubDistanceScale({ x = 2, y = 2 })
    local farScale = EnemySpawner.hubDistanceScale({ x = 50, y = 50 })
    assert(farScale > nearScale * 2.0, "Planets further from Central Hub must scale enemy Power significantly higher")
    local expectedPostMitPerHit = Constants.BATTERY_BASE_POWER * Constants.TARGET_HIT_INTERVAL * 0.5
    local expectedHits = Constants.PLAYER_BASE_HP / expectedPostMitPerHit
    assert(math.abs(expectedHits - Constants.TARGET_HITS_TO_KILL) < 0.001, "Equal-stat baseline fight must average TARGET_HITS_TO_KILL (3) hits")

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
