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
    print("=== RUNNING STARSTRIDER TEST SUITE (v0.22.0) ===")
    local state = GameState.new(1234)
    local player = PlayerStats.newPlayer(state)

    -- 1. Exponential 2^(1/10) per-level attribute scaling & exact Accuracy Crit identity
    assert(math.abs(PlayerStats.attributeMultiplier(10) - 2.0) < 0.0001, "10 attribute points must cleanly double (2.0x)")
    assert(math.abs(PlayerStats.attributeMultiplier(1) - Constants.ATTRIBUTE_STEP) < 0.0001, "1 attribute point must equal 2^(1/10)")
    assert(math.abs(ItemFactory.powerScaleFromPower(4) - 2.0) < 0.001, "Power 4 must scale stats by 4^0.5 = 2.0x")

    -- Continuous unbounded Pareto gear power distribution (zero discrete rarity tiers)
    local Random = require("src.core.random")
    local tailRng = Random.new(42)
    local sawAboveTwo = false
    for _ = 1, 80 do
        local b = ItemFactory.rollPowerBonus(tailRng, 1.0)
        assert(b >= 1.0, "Pareto power bonus must be >= 1.0")
        if b >= 2.0 then sawAboveTwo = true end
    end
    assert(sawAboveTwo, "Pareto heavy tail must naturally generate >2.0x power items without rarity tiers")
    local testWpn = ItemFactory.makeWeapon(123, 1, 1.0, false, "ranged", "gun")
    assert(testWpn.rarity == nil and testWpn.power and testWpn.power >= 1.0, "Generated gear must use continuous power with no rarity field")

    for _, accPts in ipairs({ 0, 5, 10, 20 }) do
        local cr = PlayerStats.attributeMultiplier(accPts) - 1.0
        local p = PlayerStats.critChance(cr)
        local mult = PlayerStats.critDamageMultiplier(cr)
        local expectedAvg = (1.0 - p) * 1.0 + p * mult
        assert(math.abs(expectedAvg - (cr + 1.0)) < 1e-6, "Crit expected multiplier must equal CR + 1 exactly")
    end

    -- 2. Nonlinear Armor Quality (Value^0.5), Decoupled Mass, Energy-derived Speed (zero floors)
    local savedArmor = state.equipped.armor
    local savedBackpack = state.backpack
    state.equipped.armor = nil
    state.backpack = {}
    PlayerStats.recalculate(state, player)
    assert(player.mass == Constants.MASS_BASE, "Unarmored empty-backpack mass must equal MASS_BASE")
    assert(math.abs(player.armorQuality - Constants.ARMOR_QUALITY_BASE) < 1e-6, "Naked creature must have BASE_ARMOR_QUALITY")
    local refPen = math.pow(2, (player.level or 1) / 10) * Constants.PENETRATION_BASE
    local expectedNakedAR = Constants.AR_BASE * (Constants.ARMOR_QUALITY_BASE / (refPen + Constants.ARMOR_QUALITY_BASE)) * (Constants.MASS_BASE / Constants.MASS_BASE)
    assert(math.abs(player.damageShare - (1.0 / expectedNakedAR)) < 1e-6, "Naked DamageShare must equal 1 / AR")
    assert(math.abs(player.speed - Constants.WALK_SPEED_BASE) < 0.05, "Unarmored 0-STR walk speed must equal base walk speed")
    assert(math.abs(player.jumpVel - Constants.JUMP_SPEED_BASE) < 0.05, "Unarmored 0-STR jump speed must equal base jump speed")

    -- Exact 2^(level/10) - 1 Armor Quality check (Lv.10 armor adds 1.0x ARMOR_QUALITY_BASE -> 2x total!)
    local Formulas = require("src.config.formulas")
    assert(math.abs(Formulas.armorQuality(10) - Constants.ARMOR_QUALITY_BASE) < 1e-6, "Lv.10 armor must add exactly 1x ARMOR_QUALITY_BASE")
    assert(math.abs(Formulas.armorMass(10) - Constants.MASS_BASE) < 1e-6, "Lv.10 armor must add exactly 1x MASS_BASE")

    local lightArmor = ItemFactory.makeArmor(101, 1, 1.0, "light", 1)
    local mediumArmor = ItemFactory.makeArmor(102, 1, 1.0, "medium", 5)
    local heavyArmor = ItemFactory.makeArmor(103, 1, 1.0, "heavy", 10)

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
    -- Zero jump speed floor: heavy armor jumpVel must equal exact sqrt(2 * jumpEnergy / totalMass)
    local expectedHeavyJump = math.sqrt((2 * Constants.JUMP_WORK_BASE) / heavyMass)
    assert(math.abs(player.jumpVel - expectedHeavyJump) < 0.05,
        "Heavy armor jump speed must follow exact sqrt(2E/M) with zero artificial floor")

    -- Higher-level armor weighs more (ArmorMass = ARMOR_SLOT_MASS * weightRoll * P_item^0.25)
    local lv1Armor = ItemFactory.makeArmor(202, 1, 1.0, nil, 1, 3.0)
    local lv41Armor = ItemFactory.makeArmor(202, 1, 1.0, nil, 41, 3.0)
    assert(lv41Armor.mass > lv1Armor.mass * 1.9, "Lv.41 armor (P=16, P^0.25=2) must weigh ~2x Lv.1 armor at equal weightRoll")

    -- Strength increases Move/Jump Energy, letting player move faster in heavy armor
    state.stats.str = 10
    PlayerStats.recalculate(state, player)
    assert(player.speed > heavySpeed * 1.35, "10 STR (2x Move Energy) must boost heavy-armor speed by ~sqrt(2)")
    state.stats.str = 0

    -- Exact v0.20.0 AR = AR_BASE * (Q / (Pen + Q)) * (TotalMass / MASS_BASE); Damage(final) = Damage / AR
    assert(math.abs(PlayerCombat.calculateDamageTaken(100, 1, 1, 100) - 100) < 1e-6, "Equal Pen=Q=1 at 100kg -> AR=1.00 -> 100/1.00 = 100")
    assert(math.abs(PlayerCombat.calculateDamageTaken(100, 1, 1, 200) - 50) < 1e-6, "Equal Pen=Q=1 at 200kg -> AR=2.00 -> 100/2.00 = 50")
    assert(math.abs(PlayerCombat.calculateDamageTaken(100, 2, 1, 150) - 50) < 1e-6, "Q=2, Pen=1, Mass=150 -> AR=2*(2/3)*1.5=2.00 -> 100/2.00 = 50")

    -- Algebraic Mass-Independence of Penetration: doubling Pen gives identical % DPS gain at 1x and 4x mass
    local gainLight = PlayerStats.damageShare(40, 20, 75, 75) / PlayerStats.damageShare(20, 20, 75, 75)
    local gainHeavy = PlayerStats.damageShare(40, 20, 300, 75) / PlayerStats.damageShare(20, 20, 300, 75)
    assert(math.abs(gainLight - gainHeavy) < 1e-6, "Penetration scaling must be strictly independent of Armor Mass")

    state.equipped.armor = savedArmor
    state.backpack = savedBackpack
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
    assert(player.mass > Constants.MASS_BASE, "Equipped starter armor must increase player mass above base")

    -- Unified Zero-Safe-Speed Collision Damage (Tile Mass = 1,000,000 kg, cushioned by <5% maxHP)
    assert(Constants.TILE_WALL_MASS >= 1000000, "Solid tiles must have massive TILE_WALL_MASS")
    local safeLand = Constants.JUMP_SPEED_BASE * 1.15
    local walkRaw = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 175, safeLand)
    assert(walkRaw == 0, "Normal walk/hop landing below jumpVel * 1.15 must deal 0 fall damage")
    local jumpRaw = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, Constants.JUMP_SPEED_BASE, safeLand, Tiles.getRestitution(Tiles.ID.GRASS))
    assert(jumpRaw == 0, "Normal jump landing (<= safeLand) must deal 0 fall damage")
    local fallRaw = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 850, 0)
    assert(Physics.shouldApplyCollisionDamage(fallRaw * 0.50, 100), "High-speed deep fall (850 px/s) must exceed 5% maxHP cushion and hurt")
    local lightVsHeavy = Physics.computeImpactDamage(22, 90, 520, 0)
    local heavyVsLight = Physics.computeImpactDamage(90, 22, 520, 0)
    assert(math.abs(lightVsHeavy - heavyVsLight) < 0.001, "Reduced-mass collision energy must be symmetric between two colliding creatures")
    assert(Physics.shouldApplyCollisionDamage(4.99, 100) == false, "Collision damage below 5% maxHP must be ignored")
    assert(Physics.shouldApplyCollisionDamage(5.00, 100) == true, "Collision damage at or above 5% maxHP must apply")

    local hpBeforeScuff = player.hp
    player.collisionDamageCd = 0
    local scuffApplied = PlayerCombat.applyCollisionDamage(nil, state, player, 2.0, "FALL", nil)
    assert(scuffApplied == 0 and player.hp == hpBeforeScuff, "Sub-5% maxHP scuff must deal 0 damage to player")

    -- Per-tile restitution (e) & Conservation of Energy: rebound (e^2) + damage (1 - e^2) = 1.0
    assert(Tiles.getRestitution(Tiles.ID.DIRT) < Tiles.getRestitution(Tiles.ID.ROCK) and Tiles.getRestitution(Tiles.ID.ROCK) < Tiles.getRestitution(Tiles.ID.METAL), "Material restitution must follow Dirt < Rock < Metal")
    local dmgInelastic = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 700, 0, 0.0)
    local dmgHalfBounce = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 700, 0, 0.5)
    local dmgPerfectElastic = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, 700, 0, 1.0)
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
    for _ = 1, 10 do
        GrapplingHook.update(testCtx, state, player, 0.02, { up = true, right = true, down = false, left = false, jumpPressed = false }, nil)
        Physics.step(testHub, player, 0.02)
    end
    assert(player.tether.length < ropeBefore, "Holding Up while latched must reel in the rope")
    assert(player.vx > 0, "Holding Right while swinging must pump tangential momentum")
    assert(player.vy < -100, "Force-limited reeling up must impart real upward physical velocity")

    -- CRITICAL REGRESSION TEST: Cancel grapple with F (no jump boost!) while reeling up -> momentum MUST continue!
    local yAtCancel = player.y
    GrapplingHook.release(player, false, nil)
    assert(not GrapplingHook.isLatched(player) and player.tether == nil, "Cancel must clear tether cleanly")
    assert(player.vy < -100, "Canceling grapple mid-pull must preserve upward momentum")
    for _ = 1, 4 do
        Physics.step(testHub, player, 0.016)
    end
    assert(player.y < yAtCancel - 3, "After canceling grapple mid-pull, player must continue rising from preserved momentum")

    -- Air momentum conservation above walk speed
    player.onGround = false
    player.vx = 420
    player.vy = 0
    PlayerMovement.updateVelocity(testCtx, state, player, 0.016, { right = true }, nil)
    Physics.step(testHub, player, 0.016)
    assert(player.vx > 380, "Air steering + unified Physics must preserve slingshot momentum above normal walk speed")

    -- Symmetric inelastic mass-scaled damage knockback along incoming vector
    player.invuln = 0
    player.vx = 0
    player.vy = 0
    PlayerCombat.damagePlayer(testCtx, state, player, 40, nil, -1, -0.5, Constants.PENETRATION_BASE, 10)
    assert(player.vx < -50 and player.vy < -25, "Inelastic damage knockback must launch player along incoming vector")
    player.invuln = 0

    -- 6. Equip/Unequip grappling hook through backpack
    local newHook = ItemFactory.makeGrappleHook(777, 3, 1.0, false, "maggrapple")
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

    -- 8. Unified LY Ship Fuel Tank (no tiers, capped at maxFuel)
    state.ship.fuel = 0
    state.ship.maxFuel = 40
    local added1 = ShipFuel.addFuel(state.ship, 32)
    assert(math.abs(added1 - 32) < 1e-6 and math.abs(ShipFuel.totalPower(state.ship) - 32) < 1e-6, "Should add 32 LY fuel")
    local added2 = ShipFuel.addFuel(state.ship, 20)
    assert(math.abs(added2 - 8) < 1e-6 and math.abs(ShipFuel.totalPower(state.ship) - 40) < 1e-6, "Tank must clamp at maxFuel (40 LY)")
    assert(ShipFuel.consumeForJump(state.ship, 20), "Should jump 20 LY")
    assert(math.abs(ShipFuel.totalPower(state.ship) - 20) < 0.01, "Remaining fuel should be 20 LY")

    -- 9. Weapon slots (1 -> 3) & 1.5s swap
    assert(state.maxWeaponSlots == 1, "Start with 1 weapon slot")
    state.maxWeaponSlots = 3
    state.weaponSlots[2] = ItemFactory.makeWeapon(555, 2, 1.0, false, "ranged", "laser")
    assert(PlayerStats.requestWeaponSwap(state, player, 2, nil), "Swap to slot 2 must succeed")
    assert(math.abs(player.swapTimer - Constants.WEAPON_SWAP_DURATION) < 0.001, "Swap timer must be 1.50s")

    -- 10. Wrapping planet, boss arena, Token-Leveled Enemies & Normalized Enemy Power = RewardBudget
    local planet = PlanetGenerator.generate(omega, nil)
    assert(#planet.portals >= 6, "Planet must have 6 portals")
    assert(planet.bossSpawn and planet.bossSpawn.isOmega, "Omega planet must spawn Final Boss")
    assert(WorldGrid.shortestHorizontalDistance(10, Constants.WORLD_WIDTH_PIXELS - 10) == 20, "Horizontal wrapping seam must be shortest distance")
    local enemies = EnemySpawner.populatePlanet(planet, omega)
    local foundOmega = false
    for _, enemy in ipairs(enemies) do
        assert(enemy.mass and enemy.mass > 0, "Every spawned enemy must have positive physical mass")
        assert(enemy.armorRating and enemy.armorRating > 0, "Every spawned enemy must have positive Armor Rating")
        assert(enemy.penetration and enemy.penetration >= Constants.PENETRATION_BASE, "Every spawned enemy must have baseline Penetration")
        assert(enemy.level and enemy.level >= 1 and enemy.stats, "Every spawned enemy must have level & token stats")
        local tokenSum = enemy.stats.vit + enemy.stats.str + enemy.stats.bat + enemy.stats.acc
        assert(tokenSum == enemy.level - 1, "Enemy stat tokens must equal enemy.level - 1")
        local expectedNorm = Constants.LEVEL1_COMBAT_RATING_ANCHOR * (enemy.dps * enemy.ehp) / Constants.RAW_LEVEL1_COMBAT_RATING
        assert(math.abs(enemy.power - expectedNorm) < 0.05, "Enemy Power must match normalized (DPS * EHP)")
        assert(math.abs(enemy.rewardUnits - enemy.power) < 1e-6, "Enemy RewardBudget must equal EnemyPower (1:1)")
        assert(enemy.xp and enemy.xp >= 1, "Enemy XP must scale linearly from Power")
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
    local loanerWeapon = ItemFactory.makeWeapon(99, 1, 1, true, "ranged", "gun")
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
    local stairTx = Constants.HUB_UPPER_STAIR_START_X
    local stairTileY = nil
    for ty = 1, Constants.WORLD_HEIGHT_TILES do
        if WorldGrid.getTile(hubWorld, stairTx, ty) == Tiles.ID.STAIR_L then
            stairTileY = ty
            break
        end
    end
    assert(stairTileY ~= nil, "Hub interior must have STAIR_L ramp")
    local stairTester = { x = (stairTx + 0.9) * Constants.TILE_SIZE, y = (stairTileY + 1) * Constants.TILE_SIZE, vx = -140, vy = 0, w = 24, h = 54, onGround = true }
    local startY = stairTester.y
    for _ = 1, 15 do
        Physics.moveAndCollide(hubWorld, stairTester, 0.02, false)
    end
    assert(stairTester.y < startY - 12, "Walking onto STAIR_L must smoothly climb upward")

    -- 16. Decoupled ArmorQuality + ArmorMass & Collision Penetration Scaling
    local checkArmor = ItemFactory.makeArmor(303, 2, 1.0, "heavy")
    state.equipped.armor = checkArmor
    state.backpack = {}
    PlayerStats.recalculate(state, player)
    local expectedQ = Constants.ARMOR_QUALITY_BASE + checkArmor.armorQuality
    local expectedM = Constants.MASS_BASE + checkArmor.mass
    local checkRefPen = math.pow(2, (player.level or 1) / 10) * Constants.PENETRATION_BASE
    local expectedAR = Constants.AR_BASE * (expectedQ / (checkRefPen + expectedQ)) * (expectedM / Constants.MASS_BASE)
    assert(math.abs(player.damageShare - (1.0 / expectedAR)) < 1e-6,
        "Player DamageShare must equal 1 / AR")
    assert(math.abs(Physics.collisionPenetrationFromMass(Constants.MASS_BASE) - Constants.PENETRATION_BASE) < 1e-6,
        "Base-mass creature wall collision Pen must equal BASE_NAKED_PENETRATION")
    assert(math.abs(Physics.collisionPenetrationFromMass(200) - 2 * Constants.PENETRATION_BASE) < 1e-6,
        "200kg heavy armor must yield 2x BASE_NAKED_PENETRATION collision Pen")
    assert(Physics.collisionPenetrationFromMass(150) > Physics.collisionPenetrationFromMass(25) * 5.9,
        "Heavy rammer must have proportionally higher collision Pen than lightweight drone")
    PlayerStats.recalculate(state, player)

    -- Uncapped Energy-conserving Knockback (y * E) -> Wall Slam roundtrip at BOTH normal and extreme energy
    local totalE, mProj, mTarget = 60, 25, 75
    local kbEnergy = totalE * (mProj / (mProj + mTarget)) -- y * E = 15
    local kbSpeed = Physics.knockbackSpeedFromEnergy(kbEnergy, mTarget)
    local wallRaw = Physics.computeImpactDamage(mTarget, Constants.TILE_WALL_MASS, kbSpeed, 0, 0.0)
    assert(math.abs(wallRaw - kbEnergy) < 0.05, "Knockback energy y*E must roundtrip cleanly into wall-slam raw damage")
    local hugeKbEnergy = 5000
    local hugeKbSpeed = Physics.knockbackSpeedFromEnergy(hugeKbEnergy, 75)
    assert(hugeKbSpeed > 2000, "High-energy knockback speed must NOT be hard-capped")
    local hugeWallRaw = Physics.computeImpactDamage(75, Constants.TILE_WALL_MASS, hugeKbSpeed, 0, 0.0)
    assert(math.abs(hugeWallRaw - hugeKbEnergy) < 1.0, "Extreme knockback energy must still roundtrip cleanly with zero cap")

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

    -- 20. 2^(1/10) Gear Levels, Random(1,5) Energy Draw, Equal Base DPS & Uncapped Kinetic Speed
    assert(math.abs(ItemFactory.powerFromLevel(1) - 1.0) < 1e-6, "Gear Lv.1 power must equal 1.0")
    assert(math.abs(ItemFactory.powerFromLevel(11) - 2.0) < 1e-4, "Gear Lv.11 power must equal 2.0 (2^(1/10) per level)")
    assert(ItemFactory.levelFromPower(2.0) == 11, "Power 2.0 must map cleanly to Gear Lv.11")

    local maxLvlForBudget = ItemFactory.highestLevelForBudget(260, Constants.GEAR_BASE_VALUE)
    assert(maxLvlForBudget >= 10, "260 px sticker budget (4x base) must afford Lv.11 gear")
    assert(ItemFactory.stickerValueForLevel(maxLvlForBudget, Constants.GEAR_BASE_VALUE) <= 260, "Highest affordable level must fit within budget")
    assert(ItemFactory.stickerValueForLevel(maxLvlForBudget + 1, Constants.GEAR_BASE_VALUE) > 260, "Next level above highest affordable must exceed budget")

    local fastPistol = ItemFactory.makeWeapon(901, 1, 1.0, false, "ranged", "laser", 1, 3.0)
    local slowRail = ItemFactory.makeWeapon(902, 1, 1.0, false, "ranged", "gun", 1, 3.0)
    local pistolDps = fastPistol.energyPerShot / fastPistol.rate
    local railDps = slowRail.energyPerShot / slowRail.rate
    assert(math.abs(pistolDps - railDps) < 6.0, "Different fire-rate weapons must output matching Battery DPS within integer EN rounding")
    assert(math.abs(pistolDps - Constants.WEAPON_RAW_DPS_BASE) < 6.0, "Lv.1 draw-3 weapon DPS must match BATTERY_BASE_POWER within integer EN rounding")
    assert(math.abs(fastPistol.energyPerShot - fastPistol.energy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)) < 1e-6,
        "Weapon output energy must be strictly proportional to weapon energy cost")
    assert(math.abs(slowRail.energyPerShot - slowRail.energy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)) < 1e-6,
        "Heavy weapon output energy must be strictly proportional to weapon energy cost")

    -- 5-Step Pareto Loot Pipeline: empirical mean of U(0, 2/AVG_PARETO) * Pareto(alpha=2) converges near 1.0 with tail spikes > 5x
    local pSum, pMax = 0, 0
    local pCount = 25000
    for _ = 1, pCount do
        local m = LootBudget.rollParetoMultiplier()
        pSum = pSum + m
        if m > pMax then pMax = m end
    end
    local pMean = pSum / pCount
    assert(pMean > 0.78 and pMean < 1.30, "5-Step Pareto multiplier mean must stay centered near 1.0 (got " .. string.format("%.3f", pMean) .. ")")
    assert(pMax > 5.0, "5-Step Pareto multiplier must produce rare jackpot spikes > 5x")

    -- Chest uses 100% Loot Budget (0 XP) scaled strictly to Planet Power
    local chestPayout = LootBudget.settleChest({ kind = "vault" }, EnemySpawner.planetRewardPower(omega), omega.threat, 2.0)
    assert(chestPayout.xp == 0, "Chests must allocate 100% of RewardBudget to LootBudget (0 XP)")
    assert(chestPayout.rewardBudget > Constants.LEVEL1_COMBAT_RATING_ANCHOR * 3.0, "Omega Vault chest must scale above Hub baseline")

    -- Procedural SkeletonRig finite-joint checks (zero creature PNG dependencies)
    local SkeletonRig = require("src.assets.skeleton_rig")
    local function assertFiniteJoint(pt, label)
        assert(pt and pt.x == pt.x and pt.y == pt.y and math.abs(pt.x) < 1e6 and math.abs(pt.y) < 1e6, label .. " must be finite")
    end
    local standPose = SkeletonRig.solveHumanoid({ x = 100, y = 200, facing = 1, vx = 0, vy = 0, onGround = true, crouching = false, aimAngle = 0, hasWeapon = true, weapon = fastPistol })
    local crouchPose = SkeletonRig.solveHumanoid({ x = 100, y = 200, facing = 1, vx = 0, vy = 0, onGround = true, crouching = true, aimAngle = 0, hasWeapon = true, weapon = fastPistol })
    assertFiniteJoint(standPose.head, "Standing head")
    assertFiniteJoint(crouchPose.head, "Crouch head")
    assert(crouchPose.head.y > standPose.head.y + 8, "Crouching skeleton head must sit significantly lower than standing head")
    assertFiniteJoint(SkeletonRig.solveWeaponBones(fastPistol, standPose.weaponSocket, 1.0).muzzle, "Weapon muzzle bone")
    assertFiniteJoint(SkeletonRig.solveQuadruped({ x = 0, y = 0, facing = 1, vx = 80, onGround = true, animTime = 1.2 }).head, "Quadruped head")
    assertFiniteJoint(SkeletonRig.solveDrone({ x = 0, y = 0, facing = -1, vx = 40, animTime = 0.8 }).core, "Drone core")
    assertFiniteJoint(SkeletonRig.solveArchitectBoss({ x = 0, y = 0, facing = -1, phase = 2, animTime = 1.5 }, 1.5).core, "Boss core")

    -- Battery ONLY boosts maxEnergy & energyRegen — NEVER per-shot damage or launch speed!
    state.stats.bat = 0
    PlayerStats.recalculate(state, player)
    local en0, regen0 = player.maxEnergy, player.energyRegen
    local batCtx = { world = testHub, enemies = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
    player.energy = player.maxEnergy
    player.vx, player.vy = 0, 0
    PlayerCombat.firePrimary(batCtx, state, player, fastPistol, 0, nil, nil, true)
    local shot0 = batCtx.projectiles[1]
    local speed0 = math.sqrt(shot0.vx * shot0.vx + shot0.vy * shot0.vy)

    state.stats.bat = 10
    PlayerStats.recalculate(state, player)
    assert(player.maxEnergy > en0 * 1.9, "10 Battery must double maxEnergy")
    assert(math.abs((player.energyRegen / regen0) - 2.0) < 0.001, "10 Battery must double energyRegen")
    assert(player.dmgMult == 1.0, "Battery must NOT multiply weapon damage")
    batCtx.projectiles = {}
    player.energy = player.maxEnergy
    player.vx, player.vy = 0, 0
    PlayerCombat.firePrimary(batCtx, state, player, fastPistol, 0, nil, nil, true)
    local shot10 = batCtx.projectiles[1]
    local speed10 = math.sqrt(shot10.vx * shot10.vx + shot10.vy * shot10.vy)
    assert(math.abs(speed10 - speed0) < 0.01, "Battery must NOT change projectile launch speed")
    assert(math.abs(shot10.dmg - shot0.dmg) < 0.01, "Battery must NOT change per-shot damage")
    state.stats.bat = 0
    PlayerStats.recalculate(state, player)

    -- Projectile quadratic drag visibly slows shots over 0.5s
    local Projectiles = require("src.entities.projectiles")
    local dragTestProj = { x = 200, y = 200, vx = 900, vy = 0, fromPlayer = true, dmg = 40, pen = 20, projMass = 2.0, elem = "kinetic", color = { 1, 1, 1 }, life = 2.0, r = 4 }
    local dragCtx = { world = testHub, enemies = {}, projectiles = { dragTestProj }, particles = {}, texts = {}, fx = {}, loot = {} }
    for _ = 1, 30 do
        Projectiles.updateAll(dragCtx, state, player, 1 / 60, nil)
    end
    assert(dragTestProj.vx < 900 * 0.72, "Projectile quadratic air drag must visibly decelerate shots over 0.5s")

    -- 1:1 momentum conservation in mid-air weapon recoil AND two-body collision
    local shooter = { x = 0, y = 0, vx = 0, vy = 0, mass = 75, onGround = false, crouching = false, strengthMult = 1.0 }
    local recoilImpulse = PlayerCombat.computeRecoilImpulse(1, 3.0, 600)
    assert(math.abs(recoilImpulse - 1800) < 1e-6, "Recoil must obey exact 1:1 momentum (RECOIL_MOMENTUM_SCALE = 1.0)")
    PlayerCombat.applyWeaponRecoil(nil, shooter, 0, recoilImpulse)
    assert(math.abs((shooter.vx * shooter.mass) + 1800) < 1e-4, "Mid-air shooter momentum must equal exact -projMomentum")

    local ramA = { vx = 500, vy = 0, mass = 75 }
    local ramB = { vx = 0, vy = 0, mass = 25 }
    local pBefore = ramA.mass * ramA.vx + ramB.mass * ramB.vx
    local jRam = Physics.resolvePairCollision(ramA, ramB, 1, 0, 0.3)
    local pAfter = ramA.mass * ramA.vx + ramB.mass * ramB.vx
    assert(jRam > 0 and math.abs(pAfter - pBefore) < 1e-4, "Two-body collision must conserve total linear momentum")
    assert(ramB.vx > 450, "Ramming a lightweight 25kg body at 500 px/s must launch it rapidly")

    -- Post-mitigation 50%..150% statistical mean check (1000 samples)
    local rollSum, minSeen, maxSeen = 0, math.huge, 0
    for _ = 1, 1000 do
        local r = PlayerCombat.rollPostMitigation(100)
        rollSum = rollSum + r
        if r < minSeen then minSeen = r end
        if r > maxSeen then maxSeen = r end
    end
    local rollMean = rollSum / 1000
    assert(minSeen >= 50 and maxSeen <= 150, "Damage roll must stay strictly within 50%..150%")
    assert(rollMean > 92 and rollMean < 108, "Mean post-mitigation damage roll must stay centered near 100%")

    local testSpeed = Physics.projectileSpeedFromEnergy(25, 2.0)
    local recoveredEnergy = Physics.projectileEnergyFromSpeed(testSpeed, 2.0)
    assert(math.abs(recoveredEnergy - 25) < 0.01, "Kinetic energy at launch speed must roundtrip cleanly")
    assert(Physics.projectileEnergyFromSpeed(testSpeed * 0.5, 2.0) < recoveredEnergy * 0.3, "Slower impact speed must deal proportionally less kinetic damage")
    local hyperSpeed = Physics.projectileSpeedFromEnergy(1000, 1.0)
    assert(hyperSpeed > 5000, "Projectile launch speed must NOT be hard-capped")

    -- Swept ray anti-tunneling: 12,000 px/s bullet must hit a 24px-wide enemy in a single 0.03s frame (360px step)
    local sweepTarget = require("src.entities.creature").Creature.new({ x = 500, y = 200, w = 24, h = 52, baseHP = 500, baseMass = 75 }); sweepTarget.hp = 500; sweepTarget.maxHP = 500; sweepTarget.armorQuality = 20
    local sweepCtx = { world = testHub, enemies = { sweepTarget }, projectiles = {
        { x = 350, y = 175, vx = 12000, vy = 0, fromPlayer = true, dmg = 50, pen = 20, projMass = 2.0, elem = "kinetic", color = { 1, 1, 1 }, life = 1.0, r = 4 }
    }, particles = {}, texts = {}, fx = {}, loot = {} }
    Projectiles.updateAll(sweepCtx, state, player, 0.03, nil)
    assert(sweepTarget.hp < sweepTarget.maxHP, "Swept ray stepping must hit 24px enemy even at 12,000 px/s (zero tunneling)")

    -- 21. Hub-distance Enemy Power scaling & 3-hit / 1.0s equal-stat pacing
    local nearScale = EnemySpawner.hubDistanceScale({ x = 2, y = 2 })
    local farScale = EnemySpawner.hubDistanceScale({ x = 50, y = 50 })
    assert(farScale > nearScale * 2.0, "Planets further from Central Hub must scale enemy Power significantly higher")
    local nakedAR = Constants.AR_BASE * (Constants.ARMOR_QUALITY_BASE / (Constants.PENETRATION_BASE + Constants.ARMOR_QUALITY_BASE)) * (Constants.MASS_BASE / Constants.MASS_BASE)
    local expectedPostMitPerHit = (Constants.WEAPON_RAW_DPS_BASE * Constants.TARGET_HIT_INTERVAL) / nakedAR
    local expectedHits = Constants.HP_BASE / expectedPostMitPerHit
    assert(math.abs(expectedHits - Constants.AVERAGE_FIGHT_DURATION) < 0.001, "Equal-stat baseline fight must average AVERAGE_FIGHT_DURATION (3) hits")

    -- 22. Symmetric 0.5 * rate windup + 0.5 * rate recovery attack animation
    state.weaponSlots[1] = fastPistol
    player.activeSlot = 1
    player.swapTimer = 0
    player.energy = player.maxEnergy
    player.attackCd = 0
    player.windupTimer = 0
    player.vx, player.vy = 0, 0
    local animCtx = { world = testHub, enemies = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
    assert(PlayerCombat.beginPrimaryAttack(animCtx, state, player, fastPistol, 0, nil), "beginPrimaryAttack must start windup")
    assert(math.abs(player.windupTimer - fastPistol.rate * 0.5) < 1e-6, "Pre-shot windup must equal 0.5 * weapon.rate")
    assert(#animCtx.projectiles == 0, "Shot must NOT fire before windup finishes")
    PlayerCombat.updateAttackAnimation(animCtx, state, player, fastPistol.rate * 0.5 + 0.001, 0, nil, nil)
    assert(#animCtx.projectiles == 1, "Shot must fire immediately when windup completes")
    assert(math.abs(player.attackCd - fastPistol.rate * 0.5) < 1e-6, "Post-shot recovery must equal 0.5 * weapon.rate")
    assert(player.vx < -1, "Laser shot must impart real (low-mass) 1:1 Newtonian recoil velocity")

    -- 23. Gun (Ballistic) vs Laser Gun (Energy) + Universal Newtonian Physics (v0.19.0)
    -- 23a. Zero melee, zero alt attacks, zero tech generated
    for sIdx = 1, 30 do
        local w = ItemFactory.makeWeapon(7000 + sIdx, 2, 1.0, false)
        assert(w.kind == "ranged" and (w.sub == "gun" or w.sub == "laser"), "Only Gun and Laser Gun may spawn")
        assert(w.altId == nil and w.altName == nil, "Special/alt weapon attacks must be removed")
    end
    local stockCheck = VendorStock.generateStock(9090, 2)
    for _, vItem in ipairs(stockCheck.items) do
        assert(vItem.slotType ~= "tech", "Vendor must never stock removed thruster/tech items")
    end

    -- 23b. Ballistic Gun (gravity + lower drag) vs Laser Gun (zero gravity + higher drag + 50 px/s despawn)
    local gunWpn = ItemFactory.makeWeapon(8101, 1, 1.0, false, "ranged", "gun", 1, 3.0)
    local laserWpn = ItemFactory.makeWeapon(8102, 1, 1.0, false, "ranged", "laser", 1, 3.0)
    local ballCtx = { world = testHub, enemies = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
    player.energy = player.maxEnergy
    player.vx, player.vy = 100, 0
    player.onGround = false
    PlayerCombat.firePrimary(ballCtx, state, player, gunWpn, 0, nil, nil, true)
    local gunProj = ballCtx.projectiles[1]
    assert(gunProj.grav == Constants.GRAVITY, "Gun bullets must be affected by gravity")
    assert(gunProj.drag == Constants.BALLISTIC_DRAG_COEFF, "Gun bullets must use PROJECTILE_AIR_DRAG")
    -- Verify 1.0 Galilean velocity inheritance
    local gunLaunch = Physics.projectileSpeedFromEnergy(gunWpn.energy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE), gunWpn.projMass)
    assert(math.abs(gunProj.vx - (gunLaunch + 100)) < 25, "Bullet must inherit 1.0x shooter velocity")

    player.energy = player.maxEnergy
    player.vx, player.vy = 0, 0
    PlayerCombat.firePrimary(ballCtx, state, player, laserWpn, 0, nil, nil, true)
    local laserProj = ballCtx.projectiles[2]
    assert(laserProj.grav == 0, "Laser Gun bullets must be unaffected by gravity")
    assert(laserProj.drag == Constants.LASER_DRAG_COEFF and laserProj.drag > Constants.BALLISTIC_DRAG_COEFF, "Energy bullets must have higher drag than regular bullets")
    assert(laserProj.minSpeed == Constants.PROJECTILE_MIN_SPEED, "Energy bullets must despawn at PROJECTILE_MIN_SPEED (50 px/s)")

    -- Step laser bolt in open air under PURE quadratic drag until it slows to <= 50 px/s
    local openCtx = { world = testHub, enemies = {}, projectiles = {
        { x = testHub.dockSpawn.x, y = testHub.dockSpawn.y - 60, vx = 800, vy = 0, launchSpeed = 800,
          fromPlayer = true, projectileType = "energy", dmg = 20, pen = 20, projMass = Constants.LASER_MASS,
          grav = 0, drag = Constants.LASER_DRAG_COEFF, linearDrag = 0,
          minSpeed = Constants.PROJECTILE_MIN_SPEED, life = Constants.PROJECTILE_MAX_LIFE, r = 3.5 }
    }, particles = {}, texts = {}, fx = {}, loot = {} }
    local ticks = 0
    while #openCtx.projectiles > 0 and ticks < 400 do
        openCtx.projectiles[1].x = testHub.dockSpawn.x
        Projectiles.updateAll(openCtx, state, player, 0.02, nil)
        ticks = ticks + 1
    end
    assert(#openCtx.projectiles == 0 and ticks < 350, "Energy bullet must slow to <= 50 px/s via pure quadratic drag")

    -- 23c. Force-limited grappling hook winch MUST obey mass (heavy body cannot be hoisted when m*g > pullForce)
    local lightBody = { x = 500, y = 400, vx = 0, vy = 0, w = 24, h = 52, mass = 75, drag = 0, linearDrag = 0, gravityScale = 1.0,
        tether = { anchorX = 500, anchorY = 200, offsetY = -34, length = 200, minLength = 28, maxLength = 350, reelSpeed = 460, pullForce = 140000, tangentialForce = 0, damping = 0.1 } }
    local heavyBody = { x = 500, y = 400, vx = 0, vy = 0, w = 24, h = 52, mass = 200, drag = 0, linearDrag = 0, gravityScale = 1.0,
        tether = { anchorX = 500, anchorY = 200, offsetY = -34, length = 200, minLength = 28, maxLength = 350, reelSpeed = 460, pullForce = 140000, tangentialForce = 0, damping = 0.1 } }
    for _ = 1, 10 do
        Physics.step(testHub, lightBody, 0.02)
        Physics.step(testHub, heavyBody, 0.02)
    end
    assert(lightBody.vy < -50, "75 kg body (85.5 kN) must hoist upward under 140 kN winch")
    assert(heavyBody.vy >= -1, "200 kg body (228 kN > 140 kN) must NOT hoist upward against gravity under 140 kN winch")

    -- 23d. Mass-scaled aerodynamic drag: heavier body loses less velocity to drag
    local dragLight = { x = 0, y = 0, vx = 600, vy = 0, mass = 75, drag = Constants.BODY_QUADRATIC_DRAG, linearDrag = Constants.BODY_STOKES_DRAG, gravityScale = 0 }
    local dragHeavy = { x = 0, y = 0, vx = 600, vy = 0, mass = 225, drag = Constants.BODY_QUADRATIC_DRAG, linearDrag = Constants.BODY_STOKES_DRAG, gravityScale = 0 }
    Physics.integrateForces(dragLight, 0.05, 0)
    Physics.integrateForces(dragHeavy, 0.05, 0)
    assert(dragHeavy.vx > dragLight.vx, "Heavier body must lose less speed to aerodynamic drag (a_drag ~ 1/m)")

    -- 23e. Enemy jump velocity & motor ratio scale with mass
    local testPlanet = PlanetGenerator.generate({ key = "1,0", x = 1, y = 0, name = "Testia", biomeId = "meadow", threat = 2, planetSeed = 1234 }, nil)
    local spawnedEnemies = EnemySpawner.populatePlanet(testPlanet, testPlanet.node)
    assert(#spawnedEnemies > 0 and spawnedEnemies[1].jumpVel > 0 and spawnedEnemies[1].motorMassRatio > 0, "Enemies must have mass-derived jumpVel and motorMassRatio")

    -- Crouch hitbox dodges horizontal enemy bolt aimed at standing chest (y - 38)
    player.x, player.y = testHub.dockSpawn.x, testHub.dockSpawn.y
    player.onGround = true
    player.invuln = 0
    player.hp = player.maxHP
    PlayerMovement.updateCrouch(testHub, player, { down = true })
    assert(player.crouching and player.h == Constants.PLAYER_CROUCH_HEIGHT, "Crouching must lower hitbox height to PLAYER_CROUCH_HEIGHT (30)")
    local dodgeCtx = { world = testHub, enemies = {}, projectiles = {
        { x = player.x - 40, y = player.y - 38, vx = 600, vy = 0, fromPlayer = false, dmg = 30, pen = 20, projMass = 2.0, color = { 1, 0.2, 0.2 }, life = 1.0, r = 4 }
    }, particles = {}, texts = {}, fx = {}, loot = {} }
    Projectiles.updateAll(dodgeCtx, state, player, 0.15, nil)
    assert(player.hp == player.maxHP, "Crouching player must cleanly dodge horizontal bolt at standing chest height (y - 38)")

    -- Crouch braces horizontal recoil significantly vs standing
    local testImpulse = (player.mass or Constants.MASS_BASE) * (player.speed or Constants.WALK_SPEED_BASE) * 2.5
    player.vx, player.vy = 0, 0
    player.crouching = true
    PlayerCombat.applyWeaponRecoil(animCtx, player, 0, testImpulse)
    local crouchedKick = math.abs(player.vx)
    player.vx, player.vy = 0, 0
    player.crouching = false
    PlayerCombat.applyWeaponRecoil(animCtx, player, 0, testImpulse)
    local standingKick = math.abs(player.vx)
    assert(crouchedKick < standingKick * 0.70, "Crouching must significantly reduce grounded horizontal recoil kick")

    -- Ceiling-blocked uncrouch keeps player crouched, then clear ceiling lets player stand up
    player.crouching = true
    player.h = Constants.PLAYER_CROUCH_HEIGHT
    local savedPx, savedPy = player.x, player.y
    player.x, player.y = Constants.HUB_LIFT_WALL_WEST_X * Constants.TILE_SIZE + 16, Constants.HUB_UPPER_DECK_Y * Constants.TILE_SIZE
    PlayerMovement.updateCrouch(testHub, player, { down = false })
    assert(player.crouching and player.h == Constants.PLAYER_CROUCH_HEIGHT, "Player must stay crouched when ceiling blocks standing")

    player.x, player.y = savedPx, savedPy
    PlayerMovement.updateCrouch(testHub, player, { down = false })
    assert(not player.crouching and player.h == Constants.PLAYER_STANDING_HEIGHT, "Player must stand back up when ceiling is clear")

    -- 24. v0.19.0 Unified Kinetic Energy & OOP Creature Hierarchy Tests
    local CreatureMod = require("src.entities.creature")
    assert(getmetatable(player) == CreatureMod.GearedCreature, "Player must be an instance of GearedCreature")

    -- 24a. Exact 1:1 Joule-for-Joule equality: Bullet KE damage == Wall Collision KE damage
    local eqMass, eqSpeed = 50, 650
    local bulletEqDmg = Physics.projectileEnergyFromSpeed(eqSpeed, eqMass)
    local wallEqDmg = Physics.computeImpactDamage(eqMass, Constants.TILE_WALL_MASS, eqSpeed, 0, 0)
    assert(math.abs(bulletEqDmg - wallEqDmg) / bulletEqDmg < 0.001, "Bullet damage and wall collision damage must use identical KINETIC_ENERGY_TO_DAMAGE")

    -- 24b. GearlessCreature scales naked mass/quality/pen with level and attack power directly with Battery
    local gl1 = CreatureMod.GearlessCreature.new({ level = 1, stats = { vit = 0, str = 0, bat = 0, acc = 0 }, baseMass = 50, baseAttackEnergy = 7 })
    gl1:recalculateStats()
    local gl10 = CreatureMod.GearlessCreature.new({ level = 10, stats = { vit = 0, str = 0, bat = 10, acc = 0 }, baseMass = 50, baseAttackEnergy = 7 })
    gl10:recalculateStats()
    assert(gl10.mass > gl1.mass and gl10.armorQuality > gl1.armorQuality and gl10.penetration > gl1.penetration, "GearlessCreature naked mass, armorQuality, and penetration must scale with level")
    assert(math.abs(gl10.shotEnergy - gl1.shotEnergy * 2.0) < 0.01, "GearlessCreature shotEnergy must double with +10 Battery")

    -- 24c. GearedCreature Battery scales maxEnergy/regen ONLY (never inflates gun damage)
    local gc0 = CreatureMod.GearedCreature.new({ level = 1, stats = { vit = 0, str = 0, bat = 0, acc = 0 }, weapon = gunWpn })
    gc0:recalculateStats()
    local gc10 = CreatureMod.GearedCreature.new({ level = 1, stats = { vit = 0, str = 0, bat = 10, acc = 0 }, weapon = gunWpn })
    gc10:recalculateStats()
    assert(math.abs(gc10.shotEnergy - gc0.shotEnergy) < 0.01, "GearedCreature gun shotEnergy must NOT scale with Battery")
    assert(gc10.maxEnergy > gc0.maxEnergy and gc10.energyRegen > gc0.energyRegen, "GearedCreature Battery must scale maxEnergy and energyRegen")

    -- 24d. Normalized Lv.1 Raider vs Lv.1 Player parity (no 4x damage inflation)
    local hubWorld = { spawnMarkers = { { x = 100, y = 100, kind = "raider" }, { x = 200, y = 100, kind = "stalker" }, { x = 300, y = 100, kind = "drone" } } }
    local hubEnemies = EnemySpawner.populatePlanet(hubWorld, { x = 0, y = 0, threat = 1, planetSeed = 42 })
    local lv1Raider = hubEnemies[1]
    assert(getmetatable(lv1Raider) == CreatureMod.GearedCreature and lv1Raider.weapon ~= nil, "Raider must be a GearedCreature with real weapon")
    assert(getmetatable(hubEnemies[2]) == CreatureMod.GearlessCreature and getmetatable(hubEnemies[3]) == CreatureMod.GearlessCreature, "Stalker and Drone must be GearlessCreatures")
    assert(lv1Raider.dmg <= 40, "Lv.1 Raider shot damage must be normalized to player weapon scale (got " .. tostring(lv1Raider.dmg) .. ")")

    -- 25. v0.19.0 Playtest Tuning: No gun burn DoT, playable bullet speeds, equal Lv.1 Power & 3s TTK
    local burnTestEnemy = CreatureMod.GearlessCreature.new({ level = 1, baseHP = 100, baseMass = 50 })
    burnTestEnemy:recalculateStats()
    burnTestEnemy.hp = burnTestEnemy.maxHP
    require("src.entities.enemy_ai").damageEnemy({ world = testHub, enemies = { burnTestEnemy }, particles = {}, texts = {}, fx = {}, loot = {} }, state, player, burnTestEnemy, 10, 0, 0, "plasma", nil, 20, 0, false)
    assert((burnTestEnemy.burnTimer or 0) == 0 and (burnTestEnemy.burnDps or 0) == 0, "Guns must NOT apply burn DoT")

    local lv1GunSpd = Physics.projectileSpeedFromEnergy(Constants.WEAPON_RAW_DPS_BASE, Constants.BALLISTIC_MASS)
    assert(lv1GunSpd >= 800 and lv1GunSpd <= 1400, "Lv.1 Gun bullet speed must be playable (~1000 px/s), got " .. tostring(lv1GunSpd))

    -- 26. v0.19.0 Exact User-Defined Formulas Verification
    local s1 = math.pow(2, 1 / 10)
    local a1 = ItemFactory.makeArmor(901, 1, 1.0, nil, 1)
    local w1 = ItemFactory.makeWeapon(902, 1, 1.0, false, "ranged", "gun", 1)
    assert(math.abs(a1.armorQuality - (s1 * Constants.ARMOR_QUALITY_BASE - Constants.ARMOR_QUALITY_BASE)) < 1e-6, "Lv.1 Armor_Quality formula mismatch")
    assert(math.abs(a1.mass - (s1 * Constants.MASS_BASE - Constants.MASS_BASE)) < 1e-6, "Lv.1 Armor_Mass formula mismatch")
    assert(math.abs(w1.penetration - (s1 * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE)) < 1e-6, "Lv.1 Gun Penetration formula mismatch")
    assert(math.abs(w1.energy - (Constants.CHARGE_BASE / 3) * s1) < 1e-6 and w1.rate == 1.0, "Starter Gun must spend (100/3)*2^(1/10) charge at 1.0s rate")
    assert(math.abs(w1.projMass - Constants.BALLISTIC_MASS * s1) < 1e-6, "Starter Gun projMass must scale by 2^(1/10)")
    local ar1 = CreatureMod.Creature.armorRating(s1, s1, 100 * s1)
    assert(math.abs(ar1 - (Constants.AR_BASE * 0.5 * s1)) < 1e-6, "AR formula must equal AR_BASE * (Q/(Pen+Q)) * (TotalMass / MASS_BASE)")
    -- Continuous battery regen must never pause while shooting
    local batTest = CreatureMod.GearedCreature.new({ level = 1, weapon = w1, armor = a1 })
    batTest:recalculateStats()
    batTest.energy = batTest.maxEnergy
    assert(batTest:spendEnergy(w1.energy, 0), "spendEnergy must succeed")
    local afterShot = batTest.energy
    batTest:tickEnergy(1.0)
    assert(math.abs((batTest.energy - afterShot) - (batTest.maxEnergy * Constants.CHARGE_REGEN_RATIO_PER_SEC)) < 1e-6, "Battery regen must continue immediately while shooting")


    -- 27. v0.20.0 Energy-Conserving Recoil Bracing & Save Migration Verification
    do
    local Formulas = require("src.config.formulas")
    local shotKE = w1.energyPerShot / Constants.DAMAGE_PER_JOULE
    local vAir, jxAir, jyAir = Formulas.solveShotRecoilAndSpeed(shotKE, w1.projMass, 107.18, 0, false, 0)
    local vBraced, jxBraced, jyBraced = Formulas.solveShotRecoilAndSpeed(shotKE, w1.projMass, 107.18, 0, true, 107.18 * 169)
    assert(vBraced > vAir and math.abs(jxBraced) < math.abs(jxAir), "Grounded bracing must reduce recoil and increase bullet speed")
    local eCheck = 0.5 * w1.projMass * vBraced * vBraced + (jxBraced * jxBraced + jyBraced * jyBraced) / (2 * 107.18)
    assert(math.abs(eCheck - shotKE) / shotKE < 1e-9, "Grounded braced shot must strictly conserve kinetic energy")

    -- Old save weapon migration must upgrade stale projMass=4 to level-scaled BALLISTIC_MASS
    local legacySave = GameState.new(777)
    legacySave.weaponSlots[1].projMass = 4
    legacySave.weaponSlots[1].level = 10
    GameState.normalizeLoaded(legacySave)
    assert(math.abs(legacySave.weaponSlots[1].projMass - Constants.BALLISTIC_MASS * 2.0) < 1e-6, "Save migration must update stale weapon projMass to 2^(level/10) scaling")

    end

    -- 28. v0.21.0 Backpack Encumbrance Mass (No AR Inflation), Every Item Has Mass & Instant Auto-Fuel
    do
    local testGun = ItemFactory.makeWeapon(9101, 1, 1.0, false, "ranged", "gun", 1)
    local testArm = ItemFactory.makeArmor(9102, 1, 1.0, "heavy", 10)
    local testGrp = ItemFactory.makeGrappleHook(9103, 1, 1.0, false, "cable", 1)
    assert(testGun.mass and testGun.mass > 0, "Weapons must have positive physical mass")
    assert(testArm.mass and testArm.mass > 0, "Armor must have positive physical mass")
    assert(testGrp.mass and testGrp.mass > 0, "Grapples must have positive physical mass")

    -- Verify AR includes naked + equipped armor mass & quality, and EXCLUDES backpack mass
    state.equipped.armor = testArm
    state.backpack = {}
    PlayerStats.recalculate(state, player)
    local emptyPackMass = player.mass
    local emptyPackSpeed = player.speed
    local emptyPackJump = player.jumpVel
    local emptyPackAR = player.armorRating
    assert(math.abs(player.armorMassForAR - (Constants.MASS_BASE + testArm.mass)) < 1e-6, "AR mass must equal naked + equipped armor mass")
    assert(math.abs(player.armorQuality - (Constants.ARMOR_QUALITY_BASE + testArm.armorQuality)) < 1e-6, "AR quality must equal naked + equipped armor quality")

    -- Stuff heavy items into unlimited backpack -> physics mass increases, speed/jump slow, AR stays identical!
    Inventory.tryAddToBackpack(state, { kind = "item", item = testArm }, player, PlayerStats.recalculate)
    Inventory.tryAddToBackpack(state, { kind = "item", item = testGun }, player, PlayerStats.recalculate)
    Inventory.tryAddToBackpack(state, { kind = "item", item = testGrp }, player, PlayerStats.recalculate)
    local expectedPackMass = testArm.mass + testGun.mass + testGrp.mass
    assert(math.abs(player.backpackMass - expectedPackMass) < 1e-6, "player.backpackMass must equal sum of backpack item masses")
    assert(math.abs(player.mass - (emptyPackMass + expectedPackMass)) < 1e-6, "player.mass must include backpack encumbrance mass")
    assert(player.speed < emptyPackSpeed and player.jumpVel < emptyPackJump, "Backpack encumbrance must slow walk and jump speed")
    assert(math.abs(player.armorRating - emptyPackAR) < 1e-9, "Backpack encumbrance MUST NOT increase Armor Rating")

    -- Verify actual takeDamage mitigation uses armorMassForAR (not backpack mass)
    player.hp = player.maxHP
    player.invuln = 0
    local dmgEncumbered = player:takeDamage(100, Constants.PENETRATION_BASE, 0, 0, 0, { forcedRoll = 1.0 })
    state.backpack = {}
    PlayerStats.recalculate(state, player)
    player.hp = player.maxHP
    local dmgUnencumbered = player:takeDamage(100, Constants.PENETRATION_BASE, 0, 0, 0, { forcedRoll = 1.0 })
    assert(math.abs(dmgEncumbered - dmgUnencumbered) < 1e-6, "Backpack mass must NOT reduce incoming HP damage via AR")

    -- Verify instant auto-pickup fuel drops into ship tank on walk-over
    local LootAndChests = require("src.entities.loot_and_chests")
    state.ship.fuel = 35
    state.ship.maxFuel = 40
    local fuelCtx = {
        world = testHub, particles = {}, texts = {}, fx = {},
        loot = { { x = player.x, y = player.y - 10, vx = 0, vy = 0, payload = { kind = "fuel", amount = 8 } } }
    }
    LootAndChests.updateLootDrops(fuelCtx, state, player, 0.016, nil)
    assert(math.abs(state.ship.fuel - 40) < 1e-6, "Walking over fuel drop must instantly top up ship tank to maxFuel")
    assert(#fuelCtx.loot == 1 and math.abs(fuelCtx.loot[1].payload.amount - 3) < 0.05, "Excess fuel beyond tank capacity must remain on ground")

    end

    -- 29. Realistic Creature Restitution (BODY_RESTITUTION = 0.20), Zero MIN_BOUNCE_SPEED & Zero Knockback Stun
    do
        assert(Constants.BODY_RESTITUTION == 0.20, "Base creature restitution must be 0.20")
        assert(player.restitution == 0.20, "Player must carry BODY_RESTITUTION permanently")
        -- Low-speed wall bounce (20 px/s, below old MIN_BOUNCE_SPEED=45) must STILL bounce cleanly
        local wallBody = {
            x = (Constants.HUB_LEFT_X + 1.5) * Constants.TILE_SIZE,
            y = Constants.HUB_MAIN_DECK_Y * Constants.TILE_SIZE,
            vx = -20, vy = 0, w = 24, h = 52, mass = 100,
            restitution = Constants.BODY_RESTITUTION, gravityScale = 0, drag = 0, linearDrag = 0,
        }
        for _ = 1, 40 do
            local c = Physics.step(testHub, wallBody, 0.02)
            if c.hitWall then break end
        end
        assert(wallBody.vx > 5, "Wall collision must bounce even at slow speed (zero MIN_BOUNCE_SPEED cutoff)")

        -- Normal floor landing (<= jumpVel * SAFE_LANDING_JUMP_MULT) is absorbed by legs; hard fall (> safeLand) bounces
        local landBody = {
            x = testHub.dockSpawn.x, y = testHub.dockSpawn.y - 4,
            vx = 0, vy = 300, w = 24, h = 52, mass = 100,
            jumpVel = Constants.JUMP_SPEED_BASE, restitution = Constants.BODY_RESTITUTION,
            gravityScale = 0, drag = 0, linearDrag = 0,
        }
        Physics.step(testHub, landBody, 0.02)
        assert(landBody.onGround and landBody.vy == 0, "Normal jump landing must be absorbed by legs without pogo-bouncing")

        local slamBody = {
            x = testHub.dockSpawn.x, y = testHub.dockSpawn.y - 4,
            vx = 0, vy = 700, w = 24, h = 52, mass = 100,
            jumpVel = Constants.JUMP_SPEED_BASE, restitution = Constants.BODY_RESTITUTION,
            gravityScale = 0, drag = 0, linearDrag = 0,
        }
        Physics.step(testHub, slamBody, 0.02)
        assert(slamBody.vy < -200, "Hard floor slam above safe landing speed must bounce with material restitution")
    end

    -- 30. Relative-velocity 2D knockback direction (relVx, relVy)
    do
        local relTarget = CreatureMod.GearlessCreature.new({ x = 300, y = 200, vx = 0, vy = -400, w = 24, h = 52, baseHP = 500, baseMass = 100 })
        relTarget:recalculateStats()
        relTarget.hp = relTarget.maxHP
        local relCtx = { world = testHub, enemies = { relTarget }, projectiles = {
            { x = 295, y = 175, vx = 400, vy = 0, fromPlayer = true, kineticSpeedDamage = true, dmg = 50, pen = 1, projMass = 20, elem = "kinetic", color = { 1, 1, 1 }, life = 1.0, r = 6 }
        }, particles = {}, texts = {}, fx = {}, loot = {} }
        -- relVx = 400, relVy = +400 -> knockback must push target both +X and +Y (slowing its upward vy)
        Projectiles.updateAll(relCtx, state, player, 0.016, nil)
        assert(relTarget.vx > 0 and relTarget.vy > -400, "Projectile knockback must act along relative velocity (relVx, relVy)")
    end

    -- 31. Energy-based horizontal floor-bounce damping (subtracts Jump Work E_jump = 0.5 * m * jumpVel^2)
    do
        local bounceBody = {
            x = testHub.dockSpawn.x, y = testHub.dockSpawn.y - 4,
            vx = 800, vy = 700, w = 24, h = 52, mass = 100,
            jumpVel = Constants.JUMP_SPEED_BASE, restitution = Constants.BODY_RESTITUTION,
            gravityScale = 0, drag = 0, linearDrag = 0,
        }
        Physics.step(testHub, bounceBody, 0.02)
        local expectedVx = math.sqrt(800 * 800 - Constants.JUMP_SPEED_BASE * Constants.JUMP_SPEED_BASE)
        assert(math.abs(bounceBody.vx - expectedVx) < 1e-4, "Hard floor bounce must subtract exact Jump Work from horizontal KE")

        -- Legless object (jumpVel = nil) must have zero hardcoded floor-bounce damping
        local leglessBody = {
            x = testHub.dockSpawn.x, y = testHub.dockSpawn.y - 4,
            vx = 300, vy = 500, w = 14, h = 14, mass = 10,
            restitution = 1.0, gravityScale = 0, drag = 0, linearDrag = 0,
        }
        Physics.step(testHub, leglessBody, 0.02)
        assert(math.abs(leglessBody.vx - 300) < 1e-4, "Legless object must not lose horizontal speed to hardcoded floor damping")
    end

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
