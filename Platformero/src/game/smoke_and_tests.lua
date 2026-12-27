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
local FloatingPlatforms = require("src.world.floating_platforms")
local PlayerStats = require("src.player.player_stats")
local GrapplingHook = require("src.player.grappling_hook")
local PlayerMovement = require("src.player.player_movement")
local PlayerCombat = require("src.player.player_combat")
local PlayerDeath = require("src.player.player_death")
local EnemySpawner = require("src.entities.enemy_spawner")

local SmokeAndTests = {}

local function runV23Tests(testHub, testPlanet)
    local CreatureMod = require("src.entities.creature")
    local CreatureAI = require("src.entities.creature_ai")
    local PlayerMovement = require("src.player.player_movement")

    -- 32. v0.23.0 OOP TileDef Registry & Physics Tiles (Bouncy, Ice, Gravity Fields, Updraft, Tar, Mag-Rail, Brittle Rock)
    do
        assert(Tiles.getDef(Tiles.ID.BOUNCY_WALL):isSolid() and Tiles.getRestitution(Tiles.ID.BOUNCY_WALL) == 1.0, "Bouncy Wall must be solid with restitution 1.0")
        assert(Tiles.getFriction(Tiles.ID.ICE) < 0.2, "Ice tile must have low friction")
        assert(Tiles.getGrappleMode(Tiles.ID.ROCK) == "impact", "Solid tiles must latch grapple on impact")
        assert(Tiles.getGrappleMode(Tiles.ID.CATWALK) == "retract" and Tiles.getGrappleMode(Tiles.ID.GRAPPLE_BG) == "retract" and Tiles.getGrappleMode(Tiles.ID.TREE_TRUNK) == "retract", "Platforms, GRAPPLE_BG, and TREE_TRUNK must latch grapple on retraction")

        -- Mini test world for isolated field & shatter verification
        local fw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, node = { threat = 1 }, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        WorldGrid.setTile(fw, 12, 10, Tiles.ID.GRAV_PULL_BG)
        local pullBody = { x = 10.5 * 32, y = 10.5 * 32 + 16, vx = 0, vy = 0, w = 24, h = 32, mass = 100, gravityScale = 0, drag = 0, linearDrag = 0 }
        Physics.step(fw, pullBody, 0.05)
        assert(pullBody.vx > 5, "GRAV_PULL_BG must accelerate nearby body toward tile center")

        WorldGrid.setTile(fw, 12, 10, Tiles.ID.GRAV_PUSH_WALL)
        local pushBody = { x = 10.5 * 32, y = 10.5 * 32 + 16, vx = 0, vy = 0, w = 24, h = 32, mass = 100, gravityScale = 0, drag = 0, linearDrag = 0 }
        Physics.step(fw, pushBody, 0.05)
        assert(pushBody.vx < -5, "GRAV_PUSH_WALL must repel nearby body away from wall")

        WorldGrid.setTile(fw, 12, 10, Tiles.ID.EMPTY)
        WorldGrid.setTile(fw, 20, 20, Tiles.ID.UPDRAFT)
        local upBody = { x = 20.5 * 32, y = 20.5 * 32 + 16, vx = 0, vy = 0, w = 24, h = 32, mass = 100, gravityScale = 0, drag = 0, linearDrag = 0 }
        Physics.step(fw, upBody, 0.05)
        assert(upBody.vy < -10, "UPDRAFT must push overlapping body upward")

        WorldGrid.setTile(fw, 20, 20, Tiles.ID.TAR)
        local tarBody = { x = 20.5 * 32, y = 20.5 * 32 + 16, vx = 300, vy = 0, w = 24, h = 32, mass = 100, gravityScale = 0, drag = 0, linearDrag = 0 }
        Physics.step(fw, tarBody, 0.05)
        assert(tarBody.vx < 250, "TAR must strongly damp velocity via viscous drag")

        WorldGrid.setTile(fw, 25, 20, Tiles.ID.BRITTLE_ROCK)
        local fastBody = { x = 24.5 * 32, y = 20.5 * 32 + 16, vx = 500, vy = 0, w = 24, h = 32, mass = 100, restitution = 0.2, gravityScale = 0, drag = 0, linearDrag = 0 }
        local bContact = Physics.step(fw, fastBody, 0.05)
        assert(WorldGrid.getTile(fw, 25, 20) == Tiles.ID.EMPTY and bContact.shatteredTiles and #bContact.shatteredTiles == 1, "BRITTLE_ROCK must shatter on high-KE impact")
    end

    -- 33. v0.23.0 Grappling Hook Overhaul (Release-to-Retract, Solid Impact vs Platform/BG Retract Latch)
    do
        local gw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        WorldGrid.setTile(gw, 14, 10, Tiles.ID.GRAPPLE_BG)
        local gState = GameState.new(42)
        local gPlayer = PlayerStats.newPlayer(gState)
        gPlayer.x = 10.5 * 32
        gPlayer.y = 10.5 * 32 + 34
        local gCtx = { world = gw, enemies = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        -- Fire rightward while holding button: must pass straight through GRAPPLE_BG during shooting!
        GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = 0 }, nil)
        for _ = 1, 10 do
            GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = 0 }, nil)
        end
        assert(gPlayer.grapple.state == "shooting" and gPlayer.grapple.tipX > 15 * 32, "Grapple must pass through GRAPPLE_BG during extension")
        -- Release button -> retract -> must snag GRAPPLE_BG on the way back!
        for _ = 1, 20 do
            GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = false, aimAngle = 0 }, nil)
            if gPlayer.grapple.state == "latched" then break end
        end
        assert(gPlayer.grapple.state == "latched" and gPlayer.tether ~= nil, "Grapple must latch onto GRAPPLE_BG during retraction after button release")
    end

    -- 34. v0.23.0 Hold-Jump Active Bounce (Jump Work KE), Wall-Kick & Leg-Damped Enemy Stomp
    do
        local bw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        for tx = 8, 16 do WorldGrid.setTile(bw, tx, 20, Tiles.ID.BOUNCY_WALL) end
        local bBody = {
            x = 12 * 32, y = 20 * 32 - 4, vx = 0, vy = 300, w = 24, h = 52, mass = 100,
            jumpVel = Constants.JUMP_SPEED_BASE, restitution = 1.0, gravityScale = 0, drag = 0, linearDrag = 0,
        }
        local bc = Physics.step(bw, bBody, 0.02, { jumpHeld = true })
        local expectedVy = -math.sqrt(300 * 300 + Constants.JUMP_SPEED_BASE * Constants.JUMP_SPEED_BASE)
        assert(bc.activeBounced and math.abs(bBody.vy - expectedVy) < 1e-3, "Holding Jump on bounce must inject exact Jump Work KE into rebound")

        -- Leg-damped enemy stomp: downward landing on enemy below safeLand deals 0 damage to player, >0 to enemy
        local sState = GameState.new(77)
        local sPlayer = PlayerStats.newPlayer(sState)
        sPlayer.x = 300; sPlayer.y = 190; sPlayer.vx = 0; sPlayer.vy = 320; sPlayer._jumpHeld = true
        local sEnemy = CreatureMod.GearlessCreature.new({ x = 300, y = 228, vx = 0, vy = 0, w = 24, h = 52, baseHP = 500, baseMass = 100 })
        sEnemy:recalculateStats(); sEnemy.hp = sEnemy.maxHP; sEnemy.animTime = 0; sEnemy.hitFlash = 0; sEnemy.slowTimer = 0; sEnemy.attackCd = 1; sEnemy.patrolDir = 1; sEnemy.shotCd = 1; sEnemy.facing = 1
        local sCtx = { world = testHub, enemies = { sEnemy }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        local hpBefore = sPlayer.hp
        CreatureAI.updateAll(sCtx, sState, sPlayer, 0.016, nil)
        assert(sPlayer.hp == hpBefore, "Leg-damped enemy stomp below safeLand must deal 0 impact damage to player")
        assert(sPlayer.vy < -Constants.JUMP_SPEED_BASE * 0.9, "Holding Jump during enemy stomp must vault player upward")
        assert(sEnemy.vy > 100, "Newton's 3rd Law stomp vault must drive enemy downward")
    end

    -- 35. v0.23.0 Floating Platforms, Jetpack Fuel Thrust, Aerodynamic Glider & Vertical Planet Gen
    do
        local pw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40), floatingPlatforms = {} }
        local plat = FloatingPlatforms.new({ x = 400, y = 300, w = 96, h = 16, mass = 200 })
        pw.floatingPlatforms[1] = plat
        local rider = { x = 400, y = 301, vx = 0, vy = 100, w = 24, h = 52, mass = 100, jumpVel = 390 }
        local landedOnPlat = FloatingPlatforms.resolveBody(pw, rider, 0.02, false, false)
        assert(landedOnPlat and plat.vy > 20, "Landing on floating platform must transfer downward momentum to platform")
        FloatingPlatforms.updateAll(pw, 0.05)
        assert(plat.y > plat.homeY, "Floating platform must physically compress downward under load")

        -- Jetpack burns ship fuel and applies upward force F/m
        local jState = GameState.new(99)
        jState.equipped.pack = ItemFactory.makePack(10, 1, 1.0, false, "jetpack", 1)
        local jPlayer = PlayerStats.newPlayer(jState)
        jPlayer.onGround = false; jPlayer.vy = 0
        local fuelBefore = jState.ship.fuel
        PlayerMovement.updateTraversalPack(nil, jState, jPlayer, 0.1, { dash = true }, nil)
        assert(jPlayer.jetpacking and jState.ship.fuel < fuelBefore and jPlayer.fy < -100000, "Jetpack must burn ship fuel and apply real upward thrust")

        -- Glider applies upward aerodynamic lift with zero fuel burn
        jState.equipped.pack = ItemFactory.makePack(11, 1, 1.0, false, "glider", 1)
        jPlayer.fy = 0; jPlayer.fx = 0; jPlayer.vx = 250; jPlayer.vy = 200
        local fuelBeforeGlide = jState.ship.fuel
        PlayerMovement.updateTraversalPack(nil, jState, jPlayer, 0.1, { dash = true }, nil)
        assert(jPlayer.gliding and jState.ship.fuel == fuelBeforeGlide and jPlayer.fy < 0, "Glider must generate real upward aerodynamic lift with zero fuel cost")

        -- Verify planet generator populates real-physics floating platforms & Giant Trees
        local hasTrees = false
        for ty = 0, testPlanet.H - 1 do
            for tx = 0, testPlanet.W - 1 do
                if WorldGrid.getTile(testPlanet, tx, ty) == Tiles.ID.TREE_TRUNK then hasTrees = true break end
            end
            if hasTrees then break end
        end
        assert(hasTrees, "Generated planet must contain Giant Trees (TREE_TRUNK)")
        assert(testPlanet.floatingPlatforms and #testPlanet.floatingPlatforms >= 4, "Generated planet must contain real-physics floating platforms")
    end

end


local function runV231Tests(testHub)
    local CreatureMod = require("src.entities.creature")
    local CreatureAI = require("src.entities.creature_ai")
    local Projectiles = require("src.entities.projectiles")
    local WorldSimulator = require("src.entities.world_simulator")

    -- 36. v0.23.2 Elastic BOUNCY_WALL (e = 1.0) vs Normal Restitution Combination
    do
        assert(Physics.combineRestitution(Constants.BODY_RESTITUTION, 1.0) == 1.0,
            "BOUNCY_WALL (e=1.0) must combine to 1.0 even for 0.20-restitution creatures")
        local normComb = Physics.combineRestitution(Constants.BODY_RESTITUTION, 0.52)
        assert(math.abs(normComb - math.sqrt(Constants.BODY_RESTITUTION * 0.52)) < 1e-6,
            "Normal surfaces must still combine via sqrt(e1 * e2)")

        local bw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        for tx = 8, 16 do WorldGrid.setTile(bw, tx, 20, Tiles.ID.BOUNCY_WALL) end
        local bCreature = {
            x = 12 * 32, y = 20 * 32 - 4, vx = 0, vy = 500, w = 24, h = 52, mass = 100,
            jumpVel = Constants.JUMP_SPEED_BASE, restitution = Constants.BODY_RESTITUTION,
            gravityScale = 0, drag = 0, linearDrag = 0,
        }
        local c = Physics.step(bw, bCreature, 0.02)
        assert(math.abs(bCreature.vy + 500) < 1e-3, "Creature slamming BOUNCY_WALL must rebound at full 1.0x speed")
        assert(Physics.computeImpactDamage(100, Constants.TILE_WALL_MASS, 500, 0, c.floorRestitution) == 0,
            "BOUNCY_WALL (e=1.0) impact must deal 0 impact damage")
    end

    -- 37. v0.23.1 Hard Floor Bounce Still Deals Fall Damage (contact.impactVy > 0 even when landed == false)
    do
        local fw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, isHub = false, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        for tx = 8, 16 do WorldGrid.setTile(fw, tx, 20, Tiles.ID.ROCK) end
        local fallState = GameState.new(501)
        local fallPlayer = PlayerStats.newPlayer(fallState)
        fallPlayer.x = 12 * 32
        fallPlayer.y = 20 * 32 - 6
        fallPlayer.vx = 0
        fallPlayer.vy = 1100
        fallPlayer.onGround = false
        fallPlayer.invuln = 0
        fallPlayer.hp = fallPlayer.maxHP
        local fallCtx = {
            world = fw,
            enemies = {},
            projectiles = {},
            particles = {},
            texts = {},
            fx = {},
            loot = {},
        }
        WorldSimulator.update(fallCtx, fallState, fallPlayer, 0.02, { left = false, right = false, up = false, down = false, jumpPressed = false, jumpHeld = false, grapplePressed = false, grappleDown = false, aimAngle = 0 }, nil)
        assert(fallPlayer.hp < fallPlayer.maxHP, "Hard floor bounce above safeLand must still deal fall damage even though it bounces instead of settling")
    end

    -- 38. v0.23.1 Death Impound & Loaner Return for equipped.pack + Pack in Vendor/Loot
    do
        local dState = GameState.new(602)
        dState.currentNodeKey = "1,0"
        dState.equipped.pack = ItemFactory.makePack(10, 2, 1.0, false, "jetpack", 2)
        local dPlayer = PlayerStats.newPlayer(dState)
        PlayerDeath.handleDeath(dState, dPlayer, nil, nil)
        assert(dState.equipped.pack == nil, "Non-loaner equipped.pack must be stripped on death")
        local foundPackInImpound = false
        for _, entry in ipairs(dState.impound or {}) do
            if entry.item and entry.item.slotType == "pack" then foundPackInImpound = true break end
        end
        assert(foundPackInImpound, "Non-loaner equipped.pack must be moved into impound lot on death")

        -- Loaner pack must return cleanly without impounding
        local lState = GameState.new(603)
        lState.currentNodeKey = "1,0"
        lState.weaponSlots = { nil, nil, nil }
        lState.equipped.armor = nil
        lState.equipped.grapple = nil
        lState.backpack = {}
        lState.equipped.pack = ItemFactory.makePack(11, 1, 1.0, true, "glider", 1)
        local lPlayer = PlayerStats.newPlayer(lState)
        PlayerDeath.handleDeath(lState, lPlayer, nil, nil)
        assert(lState.equipped.pack == nil and #(lState.impound or {}) == 0, "Loaner equipped.pack must return to Depot, not impound")

        local packGear = ItemFactory.makeGearAtMaxBudget(707, "pack", 250)
        assert(packGear and packGear.slotType == "pack", "makeGearAtMaxBudget must support 'pack' slotType")
    end

    -- 39. v0.23.1 Ballistic Projectiles Curve Under Gravity Push/Pull Fields
    do
        local gw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        WorldGrid.setTile(gw, 12, 12, Tiles.ID.GRAV_PULL_BG)
        local proj = {
            x = 12.5 * 32, y = 10.5 * 32, vx = 200, vy = 0, launchSpeed = 200,
            fromPlayer = true, projectileType = "ballistic", dmg = 20, pen = 1, projMass = 2.0,
            grav = Constants.GRAVITY, drag = 0, linearDrag = 0, life = 2.0, r = 3,
        }
        local pState = GameState.new(708)
        local pPlayer = PlayerStats.newPlayer(pState)
        local pCtx = { world = gw, enemies = {}, projectiles = { proj }, particles = {}, texts = {}, fx = {}, loot = {} }
        local _, fieldAy = Physics.sampleGravityFieldAccel(gw, proj.x, proj.y)
        assert(fieldAy > 50, "GRAV_PULL_BG below projectile must produce downward gravity field acceleration")
        Projectiles.updateAll(pCtx, pState, pPlayer, 0.05, nil)
        local expectedPlainVy = Constants.GRAVITY * 0.05
        assert(proj.vy > expectedPlainVy + 5, "Ballistic projectile must curve under GRAV_PULL_BG field acceleration")
    end

    -- 40. v0.23.1 Two-Body Passive Taut Cable Constraint & Enemy Floating Platform Support
    do
        local targetBody = { x = 500, y = 200, vx = 0, vy = 0, w = 24, h = 52, mass = 100 }
        local playerBody = {
            x = 500, y = 400, vx = 0, vy = 200, w = 24, h = 52, mass = 100,
            drag = 0, linearDrag = 0, gravityScale = 0,
            tether = {
                anchorX = 500, anchorY = 200, offsetY = -34,
                length = 140, minLength = 28, maxLength = 400,
                reelSpeed = 0, pullForce = 0, tangentialForce = 0, damping = 0,
                targetBody = targetBody,
            },
        }
        Physics.step(testHub, playerBody, 0.02)
        assert(targetBody.vy > 50 and playerBody.vy < 150,
            "Passive taut cable on enemy tether must split tension impulse across both bodies by Newton's 3rd Law")

        local pw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40), floatingPlatforms = {} }
        local plat = FloatingPlatforms.new({ x = 400, y = 300, w = 96, h = 16, mass = 200 })
        pw.floatingPlatforms[1] = plat
        local eState = GameState.new(709)
        local ePlayer = PlayerStats.newPlayer(eState)
        ePlayer.x = 100; ePlayer.y = 100
        local platEnemy = CreatureMod.GearlessCreature.new({ x = 400, y = 299, vx = 0, vy = 120, w = 24, h = 52, baseHP = 200, baseMass = 100 })
        platEnemy:recalculateStats(); platEnemy.hp = platEnemy.maxHP; platEnemy.animTime = 0; platEnemy.hitFlash = 0; platEnemy.slowTimer = 0; platEnemy.attackCd = 1; platEnemy.patrolDir = 1; platEnemy.shotCd = 1; platEnemy.facing = 1
        local eCtx = { world = pw, enemies = { platEnemy }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        CreatureAI.updateAll(eCtx, eState, ePlayer, 0.02, nil)
        assert(platEnemy.onGround and plat.vy > 10, "Ground enemies must land on and transfer momentum to floating platforms")
    end

    -- 41. v0.23.2 Projectile Ricochet off BOUNCY_WALL (no undefined dx/dy crash)
    do
        local rw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        WorldGrid.setTile(rw, 12, 10, Tiles.ID.BOUNCY_WALL)
        local rProj = {
            x = 11.8 * 32, y = 10.5 * 32, vx = 600, vy = 0, launchSpeed = 600,
            fromPlayer = true, projectileType = "ballistic", dmg = 20, pen = 1, projMass = 2.0,
            grav = 0, drag = 0, linearDrag = 0, life = 2.0, r = 3,
        }
        local rState = GameState.new(710)
        local rPlayer = PlayerStats.newPlayer(rState)
        local rCtx = { world = rw, enemies = {}, projectiles = { rProj }, particles = {}, texts = {}, fx = {}, loot = {} }
        Projectiles.updateAll(rCtx, rState, rPlayer, 0.02, nil)
        assert(#rCtx.projectiles == 1 and rProj.vx == -600 and rProj.bounces == 1,
            "Projectile hitting BOUNCY_WALL must ricochet cleanly without crashing")
    end

    -- 42. v0.23.3 Build-Time Toggleable Physics Test Arena
    do
        local BuildFlags = require("src.config.build_flags")
        local Session = require("src.game.session")
        local savedFlag = BuildFlags.ENABLE_TEST_ARENA

        BuildFlags.ENABLE_TEST_ARENA = false
        local blockedSess = Session.new(nil)
        assert(blockedSess:enterTestArena() == false, "enterTestArena must refuse entry when BuildFlags.ENABLE_TEST_ARENA is false")

        BuildFlags.ENABLE_TEST_ARENA = true
        local arenaSess = Session.new(nil)
        assert(arenaSess:enterTestArena() == true and arenaSess.isTestArena == true, "enterTestArena must load Test Arena when flag is true")
        assert(arenaSess.ctx.world.isTestArena == true, "Test Arena world must be marked isTestArena")
        assert(#(arenaSess.ctx.world.floatingPlatforms or {}) >= 4, "Test Arena must include floating platforms")
        assert(#(arenaSess.ctx.world.signs or {}) >= 7, "Test Arena must include labeled zone signs")
        assert(arenaSess.state.equipped.pack and arenaSess.state.equipped.pack.sub == "jetpack", "Test Arena must equip Jetpack by default")
        assert(arenaSess.state.backpack[1] and arenaSess.state.backpack[1].item.sub == "glider", "Test Arena must place Glider in backpack for instant swap")

        -- Verify zero-penalty death respawn in Test Arena (no impound, keeps pack/weapons)
        local rep = PlayerDeath.handleDeath(arenaSess.state, arenaSess.player, arenaSess.ctx.onDeath, nil)
        assert(rep.isTestArena == true and arenaSess.state.equipped.pack ~= nil and #(arenaSess.state.impound or {}) == 0,
            "Death in Test Arena must respawn with zero impound or gear loss")

        BuildFlags.ENABLE_TEST_ARENA = savedFlag
    end

    -- 43. v0.23.4 Grapple Physics Fixes (No Ground Speed Exploit, No Slack/Horizontal Thruster, Real Pendulum Swing)
    do
        local gw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, isHub = false, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        for tx = 4, 30 do WorldGrid.setTile(gw, tx, 20, Tiles.ID.TURF) end
        local gState = GameState.new(711)
        local gPlayer = PlayerStats.newPlayer(gState)
        gPlayer.x = 12 * 32; gPlayer.y = 20 * 32; gPlayer.vx = 0; gPlayer.vy = 0; gPlayer.onGround = true
        -- Hook to an anchor ahead & slightly above while standing on the ground
        gPlayer.grapple.state = "latched"
        gPlayer.tether = {
            anchorX = 18 * 32, anchorY = 17 * 32, offsetY = -34,
            length = 280, minLength = 28, maxLength = 360,
            reelSpeed = 0, pullForce = 250000, tangentialForce = 0, damping = 0.1, isTaut = false,
        }
        local gCtx = { world = gw, enemies = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        for _ = 1, 30 do
            WorldSimulator.update(gCtx, gState, gPlayer, 0.02, { right = true, aimAngle = 0 }, nil)
        end
        assert(gPlayer.vx <= gPlayer.speed + 5,
            "Running on the ground while hooked must NOT exceed normal walk speed (got " .. string.format("%.1f", gPlayer.vx) .. " vs " .. string.format("%.1f", gPlayer.speed) .. ")")

        -- Horizontal rope (ny == 0) in mid-air must NOT apply vertical thruster when pressing Right
        local horizBody = {
            x = 10 * 32, y = 10 * 32, vx = 0, vy = 0, w = 24, h = 52, mass = 100,
            onGround = false, gravityScale = 0, drag = 0, linearDrag = 0,
            tether = {
                anchorX = 14 * 32, anchorY = 10 * 32 - 34, offsetY = -34,
                length = 128, minLength = 28, maxLength = 300,
                reelSpeed = 0, pullForce = 0, tangentialForce = Constants.GRAPPLE_SWING_FORCE, damping = 0, isTaut = true,
            },
        }
        Physics.step(gw, horizBody, 0.05)
        assert(math.abs(horizBody.vy) < 1e-3, "Horizontal rope must NOT fire vertical thruster on A/D press")

        -- Hanging airborne below anchor on a taut pendulum (ny == 1.0) MUST pump rightward cleanly
        local pendBody = {
            x = 12 * 32, y = 14 * 32, vx = 0, vy = 0, w = 24, h = 52, mass = 100,
            onGround = false, gravityScale = 0, drag = 0, linearDrag = 0,
            tether = {
                anchorX = 12 * 32, anchorY = 10 * 32 - 34, offsetY = -34,
                length = 128, minLength = 28, maxLength = 300,
                reelSpeed = 0, pullForce = 0, tangentialForce = Constants.GRAPPLE_SWING_FORCE, damping = 0, isTaut = true,
            },
        }
        Physics.step(gw, pendBody, 0.05)
        assert(pendBody.vx > 20, "Airborne taut pendulum hanging below anchor must pump smoothly rightward")
    end

    -- 44. v0.23.5 Portal Click Fire-Suppression & 2 Level+10 Full-Gear Landing-Pad Guards
    do
        local Session = require("src.game.session")
        local GuardAI = require("src.entities.guard_ai")
        local pState = GameState.new(712)
        local pNode = GalaxyMap.collapseCell(pState.seed, 1, 0)
        pState.currentNodeKey = pNode.key
        local sess = Session.new(nil)
        sess:activateState(pState, false)
        sess:beamDown("surf_1")
        assert(sess.suppressFireUntilRelease == true, "Beaming down through portal must suppress accidental auto-fire until mouse button release")
        assert(sess.ctx.guards and #sess.ctx.guards == Constants.GUARD_COUNT, "Planet landing pad must spawn 2 humanoid guards")

        local g1, g2 = sess.ctx.guards[1], sess.ctx.guards[2]
        local baseLvl = math.max(1, math.floor(1 + 5 * (math.log(EnemySpawner.hubDistanceScale(pNode)) / math.log(2)) + 0.5))
        assert(g1.level == baseLvl + Constants.GUARD_LEVEL_BONUS and g2.level == baseLvl + Constants.GUARD_LEVEL_BONUS,
            "Guards must be exactly planetLevel + GUARD_LEVEL_BONUS (+10)")
        assert(g1.weapon and g1.weapon.level == g1.level and g1.armor and g1.armor.level == g1.level
            and g1.grapple and g1.grapple.level == g1.level and g1.pack and g1.pack.level == g1.level,
            "Guards must have full randomized level-matched gear (weapon, armor, grapple, pack)")

        -- Place an approaching enemy within detect range -> guards must engage and fire real projectiles
        local threat = CreatureMod.GearlessCreature.new({ x = g2.x + 140, y = g2.y, w = 24, h = 52, baseHP = 500, baseMass = 100 })
        threat:recalculateStats(); threat.hp = threat.maxHP
        sess.ctx.enemies = { threat }
        sess.ctx.projectiles = {}
        g2.shootCd = 0
        for _ = 1, 35 do
            GuardAI.updateAll(sess.ctx, 0.02, nil)
            if #sess.ctx.projectiles >= 1 then break end
        end
        assert(#sess.ctx.projectiles >= 1 and sess.ctx.projectiles[1].fromGuard == true,
            "Landing-pad guard must engage approaching enemy with real weapon fire after readable windup")
    end

    -- 45. v0.23.6 Factions: No Friendly Fire & No Same-Faction Creature Collision
    do
        local Factions = require("src.config.factions")
        local fState = GameState.new(713)
        local fPlayer = PlayerStats.newPlayer(fState)
        fPlayer.x, fPlayer.y = 400, 300
        fPlayer.vx, fPlayer.vy = 220, 0
        fPlayer.hp = fPlayer.maxHP
        fPlayer.invuln = 0

        local allyGuard = CreatureMod.GearedCreature.new({
            x = 410, y = 300, vx = -180, vy = 0, w = 24, h = 52,
            faction = Factions.ID.CORPORATE, baseHP = 300, baseMass = 100,
        })
        allyGuard:recalculateStats(); allyGuard.hp = allyGuard.maxHP; allyGuard.isGuard = true

        local enemyA = CreatureMod.GearlessCreature.new({
            x = 410, y = 300, vx = -180, vy = 0, w = 24, h = 52,
            faction = Factions.ID.HOSTILE, baseHP = 300, baseMass = 100,
        })
        enemyA:recalculateStats(); enemyA.hp = enemyA.maxHP

        local enemyB = CreatureMod.GearlessCreature.new({
            x = 420, y = 300, vx = 180, vy = 0, w = 24, h = 52,
            faction = Factions.ID.HOSTILE, baseHP = 300, baseMass = 100,
        })
        enemyB:recalculateStats(); enemyB.hp = enemyB.maxHP

        assert(fPlayer.faction == Factions.ID.CORPORATE and allyGuard.faction == Factions.ID.CORPORATE,
            "Player and landing guards must belong to CORPORATE faction")
        assert(enemyA.faction == Factions.ID.HOSTILE and enemyB.faction == Factions.ID.HOSTILE,
            "Standard enemies must belong to HOSTILE faction")
        assert(Factions.isSameFaction(fPlayer, allyGuard) and not Factions.canCollide(fPlayer, allyGuard) and not Factions.canDamage(fPlayer, allyGuard),
            "Same-faction CORPORATE creatures must not collide or damage each other")
        assert(Factions.isSameFaction(enemyA, enemyB) and not Factions.canCollide(enemyA, enemyB) and not Factions.canDamage(enemyA, enemyB),
            "Same-faction HOSTILE creatures must not collide or damage each other")

        -- Same-faction Physics.resolvePairCollision must return 0, 0 with zero velocity change
        local jAlly, csAlly = Physics.resolvePairCollision(fPlayer, allyGuard, 1, 0, 0.5)
        assert(jAlly == 0 and csAlly == 0 and fPlayer.vx == 220 and allyGuard.vx == -180,
            "Same-faction pair collision must impart zero impulse and zero velocity change")
        local jEnemies, csEnemies = Physics.resolvePairCollision(enemyB, enemyA, 1, 0, 0.5)
        assert(jEnemies == 0 and csEnemies == 0 and enemyA.vx == -180 and enemyB.vx == 180,
            "Same-faction HOSTILE pair collision must impart zero impulse")

        -- Cross-faction Physics.resolvePairCollision MUST transfer momentum normally
        local jCross, csCross = Physics.resolvePairCollision(fPlayer, enemyA, 1, 0, 0.5)
        assert(jCross > 0 and csCross > 0 and fPlayer.vx < 220 and enemyA.vx > -180,
            "Cross-faction pair collision must transfer real Newtonian momentum")

        -- Same-faction projectiles pass straight through allies (zero friendly fire)
        local fw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        local guardShot = {
            x = fPlayer.x - 16, y = fPlayer.y - 24, vx = 600, vy = 0,
            fromPlayer = true, fromGuard = true, faction = Factions.ID.CORPORATE,
            dmg = 80, pen = 10, projMass = 2.0, grav = 0, drag = 0, life = 1.0, r = 4,
        }
        local playerShot = {
            x = allyGuard.x - 16, y = allyGuard.y - 24, vx = 600, vy = 0,
            fromPlayer = true, faction = Factions.ID.CORPORATE,
            dmg = 80, pen = 10, projMass = 2.0, grav = 0, drag = 0, life = 1.0, r = 4,
        }
        local enemyShot = {
            x = enemyA.x - 16, y = enemyA.y - 24, vx = 600, vy = 0,
            fromPlayer = false, faction = Factions.ID.HOSTILE,
            dmg = 80, pen = 10, projMass = 2.0, grav = 0, drag = 0, life = 1.0, r = 4,
        }
        local ffCtx = {
            world = fw, enemies = { enemyA }, guards = { allyGuard },
            projectiles = { guardShot, playerShot }, particles = {}, texts = {}, fx = {}, loot = {},
        }
        fPlayer.hp = fPlayer.maxHP
        allyGuard.hp = allyGuard.maxHP
        -- Move enemyA out of the way for pure ally-pass-through check
        enemyA.x = 900
        Projectiles.updateAll(ffCtx, fState, fPlayer, 0.05, nil)
        assert(fPlayer.hp == fPlayer.maxHP and allyGuard.hp == allyGuard.maxHP and #ffCtx.projectiles == 2,
            "Same-faction CORPORATE projectiles must pass cleanly through player and guards with zero damage")

        -- HOSTILE projectile passes cleanly through HOSTILE enemy
        enemyA.x = 410; enemyA.hp = enemyA.maxHP
        fPlayer.x = 900; allyGuard.x = 900
        local efCtx = {
            world = fw, enemies = { enemyA }, guards = { allyGuard },
            projectiles = { enemyShot }, particles = {}, texts = {}, fx = {}, loot = {},
        }
        Projectiles.updateAll(efCtx, fState, fPlayer, 0.05, nil)
        assert(enemyA.hp == enemyA.maxHP and #efCtx.projectiles == 1,
            "HOSTILE projectile must pass cleanly through same-faction HOSTILE enemy")

        -- Cross-faction CORPORATE projectile hits HOSTILE enemy cleanly
        local hitShot = {
            x = enemyA.x - 16, y = enemyA.y - 24, vx = 600, vy = 0,
            fromPlayer = true, faction = Factions.ID.CORPORATE,
            dmg = 80, pen = 10, projMass = 2.0, grav = 0, drag = 0, life = 1.0, r = 4,
        }
        local cfCtx = {
            world = fw, enemies = { enemyA }, guards = { allyGuard },
            projectiles = { hitShot }, particles = {}, texts = {}, fx = {}, loot = {},
        }
        Projectiles.updateAll(cfCtx, fState, fPlayer, 0.05, nil)
        assert(enemyA.hp < enemyA.maxHP and #cfCtx.projectiles == 0,
            "Cross-faction CORPORATE projectile must hit and damage HOSTILE enemy")
    end

    -- 46. v0.24.0 AI Chunk 1: Tags/Brain, LOS Raycast, Faction Mutual Targeting, Ballistic Lead, Feelers & Separation
    do
        local AIPerception = require("src.entities.ai_perception")
        local AIBrain = require("src.entities.ai_brain")
        local Factions = require("src.config.factions")

        local aw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, node = { threat = 1 }, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        for tx = 2, 35 do WorldGrid.setTile(aw, tx, 20, Tiles.ID.TURF) end

        -- 46a. LOS raycast: open air -> true, solid wall in between -> false
        assert(AIPerception.hasLineOfSight(aw, 10 * 32, 18 * 32, 16 * 32, 18 * 32) == true, "Open air LOS must return true")
        WorldGrid.setTile(aw, 13, 18, Tiles.ID.ROCK)
        assert(AIPerception.hasLineOfSight(aw, 10 * 32, 18 * 32, 16 * 32, 18 * 32) == false, "Solid wall must block LOS raycast")
        WorldGrid.setTile(aw, 13, 18, Tiles.ID.EMPTY)

        -- 46b. Ballistic aim elevates above zero-g laser aim and leads moving target
        local movingTarget = { x = 600, y = 400, h = 52, vx = 0, vy = -200 }
        local laserAngle = AIPerception.solveAimAngle(200, 374, movingTarget, 800, 0)
        local ballisticAngle = AIPerception.solveAimAngle(200, 374, movingTarget, 800, Constants.GRAVITY)
        assert(laserAngle < -0.05, "Zero-g velocity lead must aim ahead of upward-moving target")
        assert(ballisticAngle < laserAngle - 0.05, "Ballistic gravity aim must elevate higher than zero-g laser aim")

        -- 46c. Ground terrain feelers: clearable 1-tile wall, hazard, cliff, catwalk
        WorldGrid.setTile(aw, 15, 19, Tiles.ID.ROCK)
        local probeBody = { x = 14 * 32 + 12, y = 20 * 32, w = 24, h = 52, jumpVel = Constants.JUMP_SPEED_BASE }
        local wallSense = AIPerception.senseGroundTerrain(aw, probeBody, 1)
        assert(wallSense.wallAhead and wallSense.wallClearable, "1-tile wall must be sensed as wallAhead & wallClearable")
        WorldGrid.setTile(aw, 15, 19, Tiles.ID.EMPTY)
        WorldGrid.setTile(aw, 15, 20, Tiles.ID.HAZARD)
        local hazSense = AIPerception.senseGroundTerrain(aw, probeBody, 1)
        assert(hazSense.hazardAhead, "HAZARD tile ahead must be detected by ground feeler")

        -- 46d. Unified faction target acquisition: enemy sees & shoots nearby Guard even when player is far away
        local aiState = GameState.new(714)
        local farPlayer = PlayerStats.newPlayer(aiState)
        farPlayer.x, farPlayer.y = 32 * 32, 20 * 32
        assert(farPlayer.tags and farPlayer.tags.humanoid and farPlayer.tags.canWalk, "Player must carry capability tags")

        local guard = CreatureMod.GearedCreature.new({
            x = 12 * 32, y = 20 * 32, w = 24, h = 52, faction = Factions.ID.CORPORATE,
            tags = { humanoid = true, canWalk = true, canJump = true }, brain = AIBrain.new("guard"),
            baseHP = 400, baseMass = 100,
        })
        guard:recalculateStats(); guard.hp = guard.maxHP; guard.isGuard = true

        local raider = CreatureMod.GearedCreature.new({
            x = 16 * 32, y = 20 * 32, w = 24, h = 52, faction = Factions.ID.HOSTILE,
            tags = { humanoid = true, canWalk = true, canJump = true }, brain = AIBrain.new("raider"),
            baseHP = 300, baseMass = 100,
        })
        raider:recalculateStats(); raider.hp = raider.maxHP; raider.aiBehavior = "ranged_kite"; raider.shootCd = 0; raider.animTime = 0; raider.hitFlash = 0; raider.slowTimer = 0; raider.facing = -1

        local aiCtx = { world = aw, enemies = { raider }, guards = { guard }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        for _ = 1, 40 do
            CreatureAI.updateAll(aiCtx, aiState, farPlayer, 0.02, nil)
            if #aiCtx.projectiles >= 1 then break end
        end
        assert(raider.brain.target == guard and #aiCtx.projectiles >= 1,
            "Enemy AI must detect and fire at nearby hostile Guard even when player is out of range")

        -- 46e. Soft ally separation pushes stacked same-faction creatures apart
        local raider2 = CreatureMod.GearedCreature.new({ x = raider.x + 4, y = raider.y, w = 24, h = 52, faction = Factions.ID.HOSTILE, baseHP = 300, baseMass = 100 })
        raider2:recalculateStats(); raider2.hp = raider2.maxHP
        local sep1 = AIBrain.computeAllySeparationX(raider, { raider, raider2 })
        local sep2 = AIBrain.computeAllySeparationX(raider2, { raider, raider2 })
        assert(sep1 < -5 and sep2 > 5, "Stacked same-faction allies must receive opposite soft separation velocities")
    end

    -- 47. v0.24.1 AI Chunk 2: Utility Decision Maker (ENGAGE, RECHARGE_COVER, REPOSITION_FOR_LOS, INVESTIGATE, HOLD_POST)
    do
        local AIBrain = require("src.entities.ai_brain")
        local Factions = require("src.config.factions")
        local G = AIBrain.GOALS

        local uw = { W = 80, H = 40, TILE = Constants.TILE_SIZE, node = { threat = 1 }, tiles = WorldGrid.newByteGrid(80, 40), bg = WorldGrid.newByteGrid(80, 40) }
        for tx = 2, 75 do WorldGrid.setTile(uw, tx, 20, Tiles.ID.TURF) end

        local uState = GameState.new(715)
        local uPlayer = PlayerStats.newPlayer(uState)
        uPlayer.x, uPlayer.y = 12 * 32, 20 * 32

        local raider = CreatureMod.GearedCreature.new({
            x = 18 * 32, y = 20 * 32, w = 24, h = 52, faction = Factions.ID.HOSTILE,
            weapon = ItemFactory.makeWeapon(991, 1, 1.0, false, "ranged", "gun", 1),
            brain = AIBrain.new("raider"), baseHP = 300, baseMass = 100,
        })
        raider:recalculateStats(); raider.hp = raider.maxHP; raider.energy = raider.maxEnergy
        raider.aiBehavior = "ranged_kite"; raider.shootCd = 0; raider.animTime = 0; raider.hitFlash = 0; raider.slowTimer = 0; raider.facing = -1

        local uCtx = { world = uw, enemies = { raider }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }

        -- 47a. Open LOS + full Charge -> ENGAGE
        raider.brain:updatePerception(raider, uCtx, uPlayer, 0.02)
        assert(raider.brain:decide(raider) == G.ENGAGE, "Full-charge Raider with clear LOS must choose ENGAGE")

        -- 47b. Low Charge -> RECHARGE_COVER (holds fire and backs away from player)
        raider.energy = raider.maxEnergy * 0.10
        raider.vx = 0
        uCtx.projectiles = {}
        CreatureAI.updateAll(uCtx, uState, uPlayer, 0.02, nil)
        assert(raider.brain.state == G.RECHARGE_COVER and #uCtx.projectiles == 0 and raider.vx > 0,
            "Low-charge Raider must switch to RECHARGE_COVER, hold fire, and retreat away from target")

        -- 47c. Hysteresis: recovering to 40% (< 55%) keeps RECHARGE_COVER; 60% resumes ENGAGE
        raider.energy = raider.maxEnergy * 0.40
        raider.brain:updatePerception(raider, uCtx, uPlayer, 0.02)
        assert(raider.brain:decide(raider) == G.RECHARGE_COVER, "Charge hysteresis must keep RECHARGE_COVER until AI_RECHARGE_RESUME_RATIO")
        raider.energy = raider.maxEnergy * 0.65
        assert(raider.brain:decide(raider) == G.ENGAGE, "Recovering Charge above AI_RECHARGE_RESUME_RATIO must resume ENGAGE")

        -- 47d. Wall blocks LOS -> REPOSITION_FOR_LOS (does not fire blindly into rock)
        for ty = 17, 19 do WorldGrid.setTile(uw, 15, ty, Tiles.ID.ROCK) end
        uCtx.projectiles = {}
        CreatureAI.updateAll(uCtx, uState, uPlayer, 0.02, nil)
        assert(raider.brain.state == G.REPOSITION_FOR_LOS and #uCtx.projectiles == 0,
            "Blocked LOS must choose REPOSITION_FOR_LOS and never fire blindly into solid rock")

        -- 47e. Target leaves range after being seen -> INVESTIGATE_LAST_SEEN
        uPlayer.x = 58 * 32
        raider.brain:updatePerception(raider, uCtx, uPlayer, 0.02)
        assert(raider.brain:decide(raider) == G.INVESTIGATE_LAST_SEEN,
            "When a previously seen target leaves range, creature must enter INVESTIGATE_LAST_SEEN")

        -- 47f. Guard beyond leashPost.range -> HOLD_POST wins over ENGAGE
        local guard = CreatureMod.GearedCreature.new({
            x = 28 * 32, y = 20 * 32, w = 24, h = 52, faction = Factions.ID.CORPORATE,
            brain = AIBrain.new("guard"), baseHP = 400, baseMass = 100,
        })
        guard:recalculateStats(); guard.hp = guard.maxHP; guard.energy = guard.maxEnergy
        guard.leashPost = { x = 10 * 32, y = 20 * 32, range = Constants.GUARD_LEASH_RANGE }
        guard.brain:updatePerception(guard, uCtx, nil, 0.02)
        assert(guard.brain:decide(guard) == G.HOLD_POST,
            "Guard pulled beyond leashPost.range must prioritize HOLD_POST to return to landing pad")
    end

    -- 48. v0.24.2 AI Chunk 3: Unified Virtual Controller, Readable Windup Telegraph & Tactical Crouch-Dodge
    do
        local AIBrain = require("src.entities.ai_brain")
        local AIController = require("src.entities.ai_controller")
        local Factions = require("src.config.factions")

        local cw = { W = 80, H = 40, TILE = Constants.TILE_SIZE, node = { threat = 1 }, tiles = WorldGrid.newByteGrid(80, 40), bg = WorldGrid.newByteGrid(80, 40) }
        for tx = 2, 75 do WorldGrid.setTile(cw, tx, 20, Tiles.ID.TURF) end

        local cState = GameState.new(716)
        local cPlayer = PlayerStats.newPlayer(cState)
        cPlayer.x, cPlayer.y = 12 * 32, 20 * 32

        local raider = CreatureMod.GearedCreature.new({
            x = 18 * 32, y = 20 * 32, w = 24, h = Constants.HUMANOID_STANDING_HEIGHT,
            faction = Factions.ID.HOSTILE,
            tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
            weapon = ItemFactory.makeWeapon(992, 1, 1.0, false, "ranged", "gun", 1),
            brain = AIBrain.new("raider"), baseHP = 300, baseMass = 100,
        })
        raider:recalculateStats(); raider.hp = raider.maxHP; raider.energy = raider.maxEnergy
        raider.onGround = true; raider.aiBehavior = "ranged_kite"; raider.shootCd = 0; raider.animTime = 0; raider.hitFlash = 0; raider.slowTimer = 0; raider.facing = -1

        local cCtx = { world = cw, enemies = { raider }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }

        -- 48a. Readable pre-shot windup: first frame enters windupTimer > 0 without firing prematurely
        CreatureAI.updateAll(cCtx, cState, cPlayer, 0.02, nil)
        assert((raider.windupTimer or 0) > 0 and #cCtx.projectiles == 0,
            "AI ranged attack must start a readable windup telegraph before firing")

        -- Completing windup fires the shot cleanly
        local fired = false
        for _ = 1, 45 do
            CreatureAI.updateAll(cCtx, cState, cPlayer, 0.02, nil)
            if #cCtx.projectiles >= 1 then fired = true break end
        end
        assert(fired, "AI ranged attack must fire immediately once windup completes")

        -- 48b. Tactical crouch-dodge: incoming head-level hostile shot causes humanoid AI to crouch to 30px and dodge it!
        raider.x = 20 * 32; raider.y = 20 * 32; raider.vx = 0; raider.vy = 0; raider.onGround = true
        raider.crouching = false; raider.h = Constants.HUMANOID_STANDING_HEIGHT; raider.hp = raider.maxHP
        raider.windupTimer = 0; raider.shootCd = 5.0
        local headShot = {
            x = raider.x - 140, y = raider.y - 40, vx = 650, vy = 0,
            fromPlayer = true, faction = Factions.ID.CORPORATE,
            dmg = 40, pen = 10, projMass = 2.0, grav = 0, drag = 0, life = 1.0, r = 4,
        }
        local dodgeCtx = { world = cw, enemies = { raider }, guards = {}, projectiles = { headShot }, particles = {}, texts = {}, fx = {}, loot = {} }
        assert(AIController.hasIncomingHeadShot(raider, dodgeCtx) == true, "AIController must detect incoming head-level hostile projectile")
        for _ = 1, 18 do
            CreatureAI.updateAll(dodgeCtx, cState, cPlayer, 0.02, nil)
            Projectiles.updateAll(dodgeCtx, cState, cPlayer, 0.02, nil)
        end
        assert(raider.hp == raider.maxHP, "Crouch-capable Raider must duck under incoming head-level shot and take zero damage")
        -- Once threat has passed, Raider stands back up cleanly
        dodgeCtx.projectiles = {}
        CreatureAI.updateAll(dodgeCtx, cState, cPlayer, 0.02, nil)
        assert(not raider.crouching and raider.h == Constants.HUMANOID_STANDING_HEIGHT,
            "Humanoid AI must uncrouch back to standing height once incoming shot has passed")
    end

    -- 49. v0.24.3 AI Chunk 4: Gear-Using AI (Jetpack, Glider, Grapple) & Archetype Signatures (Stalker Pounce, Probe Dodge)
    do
        local AIBrain = require("src.entities.ai_brain")
        local AIController = require("src.entities.ai_controller")
        local Factions = require("src.config.factions")

        local gw = { W = 80, H = 40, TILE = Constants.TILE_SIZE, node = { threat = 1 }, tiles = WorldGrid.newByteGrid(80, 40), bg = WorldGrid.newByteGrid(80, 40) }
        for tx = 2, 75 do WorldGrid.setTile(gw, tx, 20, Tiles.ID.TURF) end
        for tx = 14, 22 do WorldGrid.setTile(gw, tx, 14, Tiles.ID.ROCK) end -- overhead ledge for grapple

        -- 49a. Jetpack-equipped Guard fires real upward thrust to recover from a hard fall
        local jpGuard = CreatureMod.GearedCreature.new({
            x = 16 * 32, y = 16 * 32, vx = 0, vy = 700, w = 24, h = 52,
            faction = Factions.ID.CORPORATE, baseHP = 400, baseMass = 100,
        })
        jpGuard:recalculateStats(); jpGuard.onGround = false
        jpGuard.pack = ItemFactory.makePack(501, 1, 1.0, false, "jetpack", 5)
        jpGuard.fx, jpGuard.fy = 0, 0
        AIController.updateTraversalPack(gw, jpGuard, AIController.newCommand(), 0.05)
        assert(jpGuard.jetpacking == true and jpGuard.fy < -100000 and jpGuard.aiPackFuel < Constants.AI_PACK_MAX_FUEL,
            "Jetpack-equipped AI falling fast must fire Clutch Jetpack upward thrust")

        -- 49a2. Glider-equipped Guard deploys real 2D aerodynamic lift & induced drag on hard descent
        local glGuard = CreatureMod.GearedCreature.new({
            x = 16 * 32, y = 16 * 32, vx = 120, vy = 520, w = 24, h = 52,
            faction = Factions.ID.CORPORATE, baseHP = 400, baseMass = 100,
        })
        glGuard:recalculateStats(); glGuard.onGround = false
        glGuard.pack = ItemFactory.makePack(503, 1, 1.0, false, "glider", 5)
        glGuard.fx, glGuard.fy = 0, 0
        AIController.updateTraversalPack(gw, glGuard, AIController.newCommand(), 0.05)
        assert(glGuard.gliding == true and glGuard.fy < 0,
            "Glider-equipped AI descending fast must deploy aerodynamic lift & induced drag without error")

        -- 49b. Grapple-equipped Guard latches onto overhead ledge when climbing toward a high target
        local grGuard = CreatureMod.GearedCreature.new({
            x = 16 * 32, y = 20 * 32, vx = 0, vy = 0, w = 24, h = 52,
            faction = Factions.ID.CORPORATE, baseHP = 400, baseMass = 100,
        })
        grGuard:recalculateStats(); grGuard.onGround = true; grGuard.facing = 1
        grGuard.grapple = ItemFactory.makeGrappleHook(502, 1, 1.0, false, "cable", 5)
        local climbCmd = AIController.newCommand()
        climbCmd.wantClimb = true; climbCmd.climbTargetX = 18 * 32; climbCmd.climbTargetY = 13 * 32
        AIController.updateGrapple(gw, grGuard, climbCmd, 0.02)
        assert(grGuard.tether ~= nil and grGuard.tether.reelSpeed > 0,
            "Grapple-equipped AI must attach real Newtonian tether winch to climb toward high targets")

        -- 49c. Stalker coiled ballistic pounce: first enters readable windup, then launches toward target
        local pState = GameState.new(717)
        local pPlayer = PlayerStats.newPlayer(pState)
        pPlayer.x, pPlayer.y = 12 * 32, 20 * 32
        local stalker = CreatureMod.GearlessCreature.new({
            x = 17 * 32, y = 20 * 32, w = 34, h = 28, faction = Factions.ID.HOSTILE,
            brain = AIBrain.new("stalker"), baseHP = 250, baseMass = 80,
        })
        stalker:recalculateStats(); stalker.hp = stalker.maxHP; stalker.onGround = true
        stalker.kind = "stalker"; stalker.aiBehavior = "melee_leap"; stalker.animTime = 0; stalker.hitFlash = 0; stalker.slowTimer = 0
        local pCtx = { world = gw, enemies = { stalker }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        CreatureAI.updateAll(pCtx, pState, pPlayer, 0.02, nil)
        assert((stalker.pounceWindup or 0) > 0, "Stalker in pounce range must enter readable coiled pounce windup")
        for _ = 1, 20 do
            CreatureAI.updateAll(pCtx, pState, pPlayer, 0.02, nil)
            if not stalker.onGround and stalker.vy < -100 then break end
        end
        assert(not stalker.onGround and stalker.vy < -100 and stalker.vx < -50,
            "Stalker must launch along a ballistic intercept arc toward target after pounce windup")

        -- 49d. Probe detects incoming altitude-matched shot and returns vertical dodge direction
        local probe = { x = 500, y = 300, h = 24, faction = Factions.ID.HOSTILE }
        local probeCtx = { projectiles = { { x = 360, y = 288, vx = 600, vy = 0, grav = 0, faction = Factions.ID.CORPORATE } } }
        assert(AIController.senseFlyingThreatDodge(probe, probeCtx) ~= 0,
            "Flying Probe must detect approaching altitude-matched hostile shot and jink vertically")
    end

    -- 50. v0.24.4 AI Chunk 5: Pre-baked Platform Navigation Graph (Vertical Hunting)
    do
        local NavGraph = require("src.world.nav_graph")
        local AIBrain = require("src.entities.ai_brain")
        local AIController = require("src.entities.ai_controller")
        local FloatingPlatforms = require("src.world.floating_platforms")
        local Factions = require("src.config.factions")

        -- 50a. Multi-tier synthetic vertical world: ground -> catwalk -> floating platform -> high tree canopy
        local nw = {
            W = 80, H = 40, TILE = Constants.TILE_SIZE,
            node = { threat = 1 },
            tiles = WorldGrid.newByteGrid(80, 40),
            bg = WorldGrid.newByteGrid(80, 40),
            floatingPlatforms = {},
        }
        for tx = 4, 30 do WorldGrid.setTile(nw, tx, 24, Tiles.ID.TURF) end          -- Ground (y=768)
        for tx = 10, 22 do WorldGrid.setTile(nw, tx, 21, Tiles.ID.CATWALK) end      -- Mid Catwalk (y=672, dy=-96)
        for ty = 12, 23 do WorldGrid.setTile(nw, 16, ty, Tiles.ID.TREE_TRUNK) end   -- Hookable Giant Tree trunk
        for tx = 13, 21 do WorldGrid.setTile(nw, tx, 13, Tiles.ID.TURF) end         -- High Canopy ledge (y=416, dy=-256 from catwalk -> grapple!)
        nw.floatingPlatforms[1] = FloatingPlatforms.new({ x = 25 * 32, y = 18 * 32, w = 96, h = 16 }) -- Floating platform (y=576)

        local graph = NavGraph.build(nw)
        nw.navGraph = graph
        assert(#graph.nodes >= 4 and graph.edgeCount >= 4,
            "NavGraph.build must extract ground, catwalk, canopy, and floating platform nodes with edges")

        -- 50b. Ground -> Catwalk -> Floating Platform jump path works without grapple
        local pathFloat = NavGraph.findPath(graph, 8 * 32, 24 * 32, 25 * 32, 18 * 32, { canJump = true, canDrop = true, canGrapple = false })
        assert(pathFloat ~= nil and #pathFloat.edges >= 2,
            "NavGraph A* must route ground -> catwalk -> floating platform via jump edges")

        -- 50c. High Canopy requires grapple/jetpack capability (blocked when canGrapple=false, solved when canGrapple=true)
        local pathBlocked = NavGraph.findPath(graph, 15 * 32, 21 * 32, 17 * 32, 13 * 32, { canJump = true, canDrop = true, canGrapple = false })
        assert(pathBlocked == nil,
            "NavGraph must block grapple-only vertical climbs for creatures without grapple/jetpack gear")
        local pathGrapple = NavGraph.findPath(graph, 15 * 32, 21 * 32, 17 * 32, 13 * 32, { canJump = true, canDrop = true, canGrapple = true })
        assert(pathGrapple ~= nil and #pathGrapple.edges >= 1,
            "NavGraph must route grapple/jetpack-equipped creatures up Giant Tree canopies via grapple edges")
        local sawGrappleEdge = false
        for _, e in ipairs(pathGrapple.edges) do
            if e.kind == "grapple" then sawGrappleEdge = true end
        end
        assert(sawGrappleEdge, "Canopy climb path must include a typed 'grapple' traversal edge")

        -- 50d. Downward path from Catwalk -> Ground uses 'drop_through' edge & AIController sets cmd.dropThrough
        local pathDown = NavGraph.findPath(graph, 16 * 32, 21 * 32, 16 * 32, 24 * 32, { canJump = true, canDrop = true, canGrapple = false })
        assert(pathDown ~= nil and pathDown.edges[1].kind == "drop_through",
            "NavGraph must emit 'drop_through' edge from Catwalk to Ground beneath it")
        local hunter = CreatureMod.GearedCreature.new({
            x = 16 * 32, y = 21 * 32, vx = 0, vy = 0, w = 24, h = 52,
            faction = Factions.ID.HOSTILE, baseHP = 250, baseMass = 90,
            brain = AIBrain.new("raider"),
        })
        hunter:recalculateStats(); hunter.onGround = true
        local navCmd = AIController.newCommand()
        local active, edgeKind = AIController.followNavPath(nw, hunter, hunter.brain, 16 * 32, 24 * 32, 0.02, navCmd)
        assert(active == true and edgeKind == "drop_through" and navCmd.dropThrough == true,
            "AIController.followNavPath must translate 'drop_through' edge into virtual cmd.dropThrough")

        -- 50e. Real generated planet automatically pre-bakes world.navGraph with nodes & edges
        local pNode = GalaxyMap.collapseCell(1234, 2, 1)
        local realPlanet = PlanetGenerator.generate(pNode, nil)
        assert(realPlanet.navGraph ~= nil and #realPlanet.navGraph.nodes > 50 and realPlanet.navGraph.edgeCount > 100,
            "PlanetGenerator.generate must pre-bake a populated world.navGraph")
    end

    -- 51. v0.25.0 Anti-Stuck & Smart Flying Probe Navigation
    do
        local AIPerception = require("src.entities.ai_perception")
        local AIBrain = require("src.entities.ai_brain")
        local AIController = require("src.entities.ai_controller")
        local Factions = require("src.config.factions")

        -- 51a. Flying Probe detects blocking wall ahead and chooses vertical climbDirY to fly over it
        local fw = { W = 40, H = 30, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30) }
        for ty = 12, 22 do WorldGrid.setTile(fw, 14, ty, Tiles.ID.ROCK) end
        local probe = { x = 12.5 * 32, y = 14 * 32, h = 24, w = 24 }
        local _, _, blocked, climbDir = AIPerception.senseFlyingAvoidance(fw, probe, 1)
        assert(blocked == true and climbDir == -1,
            "Flying Probe blocked by wall with open top must return blockedAhead=true and climbDirY=-1")

        -- 51b. Ground AI recognizes a 2-tile jumpable gap instead of freezing at cliffAhead
        local gw = { W = 40, H = 30, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30) }
        for tx = 4, 12 do WorldGrid.setTile(gw, tx, 20, Tiles.ID.TURF) end
        for tx = 15, 24 do WorldGrid.setTile(gw, tx, 20, Tiles.ID.TURF) end
        local runner = { x = 12 * 32, y = 20 * 32, w = 24, h = 52, speed = 260, jumpVel = Constants.JUMP_SPEED_BASE, tags = { canCrouch = true } }
        local t = AIPerception.senseGroundTerrain(gw, runner, 1)
        assert(t.cliffAhead == true and t.gapJumpable == true,
            "Ground AI must recognize jumpable 2-tile gap (gapJumpable=true) instead of freezing")

        -- 51c. Stuck recovery triggers jump & invalidates stale navPath after AI_STUCK_TIME without progress
        local brain = AIBrain.new("raider")
        brain.navPath = { { to = 1 } }
        local stuckActor = { x = 200, y = 400, onGround = true, facing = 1 }
        local cmd = AIController.newCommand(); cmd.moveDir = 1
        local unstuck = false
        for _ = 1, 15 do
            cmd = AIController.newCommand(); cmd.moveDir = 1
            if AIController.updateStuckRecovery(stuckActor, brain, cmd, 0.05) then
                unstuck = true; break
            end
        end
        assert(unstuck and cmd.jump == true and brain.navPath == nil,
            "Stuck ground AI must trigger jump unstick reflex and clear stale navPath")
    end

    -- 52. v0.27.0 Universal Continual Neural Engine (116->44 RMSNorm->GRU32+Skip->12) & 8-Biome Trainer
    do
        local NNEngine = require("src.ai.nn_engine")
        local NNTrainer = require("src.ai.nn_trainer")
        local NNSensors = require("src.ai.nn_sensors")
        local AIController = require("src.entities.ai_controller")
        local ffi = require("ffi")

        local w, layout = NNEngine.newWeights(4242)
        assert(layout.totalParams == 14372, "Universal 116->44(RMSNorm)->GRU32+Skip->12 network must have exact 14372 parameters, got " .. tostring(layout.totalParams))
        assert(#NNSensors.INPUT_CHANNELS == 116 and #NNSensors.OUTPUT_CHANNELS == 12,
            "Named input/output channel manifests must match NN_INPUT_SIZE/NN_OUTPUT_SIZE exactly")

        -- 52a. All 8 procedural arena archetypes + bounded WorldGrid wrapping + variable gravity
        assert(#NNTrainer.ARENA_ARCHETYPES == 8, "Must support 8 distinct procedural arena archetypes")
        local sawCustomGrav = false
        for idx, arch in ipairs(NNTrainer.ARENA_ARCHETYPES) do
            local aw = NNTrainer.buildArenaWorld(700 + idx * 31, (idx % 2 == 1) and 1 or -1, arch)
            assert(aw.archetype == arch and aw.noWrap == true and aw.navGraph ~= nil and #aw.navGraph.nodes > 0,
                "Arena archetype '" .. arch .. "' must build with bounded noWrap and pre-baked NavGraph")
            assert((idx % 2 == 1 and aw.spawnA.x < aw.spawnB.x) or (idx % 2 == 0 and aw.spawnA.x > aw.spawnB.x),
                "Arena '" .. arch .. "' must enforce strict L/R spawn parity")
            assert(math.abs(aw.spawnB.x - aw.spawnA.x) <= Constants.NN_SIGHT_HALF_W,
                "Arena '" .. arch .. "' must spawn fighters visibly inside +/-960px screen sightline (got " .. tostring(math.abs(aw.spawnB.x - aw.spawnA.x)) .. ")")
            if math.abs((aw.gravityMult or 1.0) - 1.0) > 0.01 then sawCustomGrav = true end
        end
        assert(sawCustomGrav, "Randomized arenas must include non-1.0G gravity worlds")
        -- World-aware wrapping: bounded arena never wraps across outer wall; wrapping planet still wraps
        local bWorld = { W = 58, H = 28, TILE = 32, noWrap = true }
        assert(WorldGrid.wrapPixelX(-20, bWorld) == 0 and WorldGrid.wrapPixelX(5000, bWorld) == 58 * 32,
            "Bounded arena WorldGrid.wrapPixelX must clamp safely inside arena bounds")
        assert(WorldGrid.shortestHorizontalDistance(100, 1700, bWorld) == -1600,
            "Bounded arena shortestHorizontalDistance must NOT wrap across outer solid walls")

        -- 52b. 116-input fair viewport, aspect-ratio-true unit direction, local physics & FloatingPlatform raycasts
        local vWorld = NNTrainer.buildArenaWorld(777, 1, "sky_archipelago", 11, 0.55)
        local testBrain = NNEngine.newBrain(w)
        local dummyA = { x = 300, y = 300, h = 52, hp = 100, maxHP = 100, energy = 100, maxEnergy = 100, mass = 100, onGround = true, groundFriction = 0.10, _localWindY = -280 }
        local farB = { x = 1400, y = 300, h = 52, hp = 100, maxHP = 100, onGround = true }
        NNSensors.encode(vWorld, dummyA, { projectiles = {} }, farB, true, 1100, 0, 1100, testBrain)
        assert(testBrain.inp[46] == -1.0 and testBrain.inp[48] == 0.0,
            "Target outside 1920x1080 (+/-960x540) viewport must be strictly invisible to NN")
        assert(testBrain.inp[24] < -0.4, "Low-G world (0.55G) must be reflected in local gravity sensor [24]")
        assert(testBrain.inp[27] < -0.4, "Updraft wind must be reflected in local wind sensor [27]")
        assert(testBrain.inp[28] < -0.5, "Low-friction Ice must be reflected in underfoot friction sensor [28]")
        assert(testBrain.inp[29] > 0.2, "Lv.11 world scale must be reflected in level sensor [29]")

        local nearB = { x = 600, y = 0, h = 52, hp = 100, maxHP = 100, onGround = true }
        NNSensors.encode(vWorld, dummyA, { projectiles = {} }, nearB, true, 300, -300, math.sqrt(300*300 + 300*300), testBrain)
        assert(math.abs(testBrain.inp[48] - 0.70710678) < 1e-4 and math.abs(testBrain.inp[49] - (-0.70710678)) < 1e-4,
            "Visible target direction must be exact aspect-ratio-true unit vector (dx/dist, dy/dist)")
        -- FloatingPlatform proximity sensor [100..103] must detect on-screen platform
        assert(testBrain.inp[103] == 1.0, "On-screen FloatingPlatform must populate proximity sensor [100..103]")
        -- Threat-ranked projectiles: closer fast incoming shot must outrank receding shot
        local incoming = { x = 560, y = 274, vx = -1000, vy = 0, faction = "corporate" }
        local receding = { x = 350, y = 274, vx = 900, vy = 0, faction = "corporate" }
        NNSensors.encode(vWorld, dummyA, { projectiles = { receding, incoming } }, nearB, true, 300, -300, 424, testBrain)
        assert(testBrain.inp[106] < -0.5 and math.abs(testBrain.inp[104] - (260 / 960)) < 0.02,
            "Fast incoming projectile must be ranked ahead of receding shot in slot 1 [104..107]")

        -- 52c. 12-output universal actuator decoding (2D grapple aim, tether reel/pump, wall-kick, flying 0G, utility)
        local cmd = AIController.newCommand()
        local outVec = ffi.new("float[12]")
        outVec[0] = 0.8; outVec[1] = -0.9; outVec[2] = 0.5; outVec[8] = 0.8; outVec[9] = 1.0; outVec[10] = 0.0; outVec[11] = 0.7
        NNSensors.decodeToCommand(dummyA, outVec, cmd)
        assert(cmd.moveDir == 1 and cmd.jumpHeld == true and cmd.allowHorizontalGrapple == true and cmd.climbTargetX > dummyA.x + 150 and cmd.utility == true,
            "12-output decoder must support hold-Jump, 360-degree 2D grapple aiming, and utility action")
        local flyBot = CreatureMod.GearlessCreature.new({
            x = 200, y = 200, vx = 0, vy = 0, w = 30, h = 24,
            tags = { canFly = true }, gravityScale = 0, baseMass = 70, baseHP = 80,
        })
        flyBot.flying = true; flyBot:recalculateStats()
        AIController.executeFlying(vWorld, flyBot, cmd, 0.05, 1.0)
        assert(flyBot.vx > 0 and flyBot.vy < 0, "executeFlying must thrust Probe in both X and Y under 0G")

        -- 52d. S-tier reward architecture: combat core + caps + auto-annealing + adaptive death + PBRS hunting
        assert(math.abs(NNTrainer.getShapingScale(0.0) - 1.0) < 1e-6, "Shaping scale must be 1.0 at 0% avg damage")
        assert(math.abs(NNTrainer.getShapingScale(0.75) - 0.0) < 1e-6, "Shaping scale must auto-anneal to 0.0 at 75% avg damage")
        assert(math.abs(NNTrainer.getAdaptiveDeathPenalty(0.10) - (-400)) < 1e-6, "Early death penalty must be -400 for positive-EV learning")
        assert(math.abs(NNTrainer.getAdaptiveDeathPenalty(0.65) - (-800)) < 1e-6, "Late death penalty must ramp to full -800 at 65% win rate")
        local rKillCapped = NNTrainer.computeEpisodeReward({
            hp = 80, maxHP = 100, damageTaken = 20, damageDealt = 100,
            tilesVisitedCount = 100, effectiveGrapples = 20, closeMissRaw = 99,
            aimTrackRaw = 0,
            huntStartDist = 800, huntEndDist = 500,
        }, { hp = 0, maxHP = 100 }, 5, { shapingScale = 1.0, deathPenalty = -400 })
        assert(math.abs(rKillCapped - 633) < 1e-6, "Capped shaping + PBRS hunt must equal exact 633, got " .. tostring(rKillCapped))
        local rAimCapped = NNTrainer.computeEpisodeReward({
            hp = 80, maxHP = 100, damageTaken = 20, damageDealt = 100,
            tilesVisitedCount = 100, effectiveGrapples = 20, closeMissRaw = 99,
            aimTrackRaw = 999,
            huntStartDist = 800, huntEndDist = 500,
        }, { hp = 0, maxHP = 100 }, 5, { shapingScale = 1.0, deathPenalty = -400 })
        assert(math.abs(rAimCapped - 665) < 1e-6, "Capped aimTrackRaw (+32) must raise capped shaping reward to exact 665, got " .. tostring(rAimCapped))
        -- Verify arena simulation parity: bouncy wall ricochet, brittle rock shatter, gravity-field curve
        local parityWorld = NNTrainer.buildArenaWorld(42, 1, "ricochet_pinball", 1, 1.0)
        local bounceProj = { x = 18 * 32 - 6, y = 17 * 32 + 16, vx = 600, vy = 0, owner = nil, faction = "hostile", projectileType = "ballistic", dmg = 10, pen = 1, projMass = Constants.BALLISTIC_MASS, grav = 0, drag = 0, bounces = 0, r = 4, life = 5 }
        local pCtx = { world = parityWorld, projectiles = { bounceProj }, enemies = {}, guards = {} }
        local pDummy = CreatureMod.GearedCreature.new({ x = 50, y = 50, level = 1, baseHP = 100, baseMass = 100, faction = "corporate" })
        pDummy:recalculateStats(); pDummy.hp = 100
        local pNN = NNEngine.newBrain(w)
        NNTrainer.stepBoutTick(parityWorld, pCtx, { pDummy, pDummy }, pDummy, pDummy, pNN, nil, 1, {}, 1 / 30)
        assert(bounceProj.bounces >= 1 and bounceProj.vx < 0, "Arena projectile must elastically ricochet off BOUNCY_WALL")

        local brittleWorld = NNTrainer.buildArenaWorld(42, 1, "subterranean_cavern", 1, 1.0)
        WorldGrid.setTile(brittleWorld, 20, 18, Tiles.ID.BRITTLE_ROCK)
        local shatterProj = { x = 20 * 32 - 6, y = 18 * 32 + 16, vx = 900, vy = 0, owner = nil, faction = "hostile", projectileType = "ballistic", dmg = 100, pen = 1, projMass = 30, grav = 0, drag = 0, bounces = 0, r = 4, life = 5 }
        local bCtx = { world = brittleWorld, projectiles = { shatterProj }, enemies = {}, guards = {} }
        NNTrainer.stepBoutTick(brittleWorld, bCtx, { pDummy, pDummy }, pDummy, pDummy, pNN, nil, 1, {}, 1 / 30)
        assert(WorldGrid.getTile(brittleWorld, 20, 18) == Tiles.ID.EMPTY, "High-KE arena projectile must shatter BRITTLE_ROCK")
        local rPure = NNTrainer.computeEpisodeReward({
            hp = 80, maxHP = 100, damageTaken = 20, damageDealt = 100,
            tilesVisitedCount = 100, effectiveGrapples = 20, closeMissRaw = 99,
            huntStartDist = 800, huntEndDist = 500,
        }, { hp = 0, maxHP = 100 }, 5, { shapingScale = 0.0, deathPenalty = -800 })
        assert(math.abs(rPure - 575) < 1e-6, "At shapingScale=0, reward must be 100% pure combat core (575)")
        local rDeadLate = NNTrainer.computeEpisodeReward({ hp = 0, maxHP = 100, damageTaken = 100, damageDealt = 50 }, { hp = 50, maxHP = 100 }, 4, { shapingScale = 0.0, deathPenalty = -800 })
        assert(math.abs(rDeadLate - (-100 + 100 - 800 - 4)) < 1e-6, "Late death reward must equal exact -804")

        -- 52e. Forward pass finiteness + PFSP selection
        local brain = NNEngine.newBrain(w)
        NNEngine.resetBrain(brain)
        for i = 0, layout.nIn - 1 do brain.inp[i] = (i % 2 == 0) and 0.5 or -0.5 end
        local out = NNEngine.forward(brain)
        for j = 0, layout.nOut - 1 do
            assert(out[j] == out[j] and out[j] >= -1.0 and out[j] <= 1.0,
                "RMSNorm Residual GRU forward pass must produce finite tanh outputs in [-1, 1]")
        end

        local opt = NNEngine.newESOptimizer(w, 777)
        opt.hallOfFame[2] = NNEngine.cloneWeights(w)
        opt.hofStats[2] = { wins = 5, games = 10 }
        local pIdx = NNEngine.selectPFSPIndex(opt, 12345)
        assert(pIdx >= 1 and pIdx <= 2, "PFSP selector must return valid Hall-of-Fame index")

        -- 52e2. Exact finite-difference gradient check for NNEngine.backwardStep (verifies RMSNorm, GRU, Skip & Output Jacobians!)
        local gBrain = NNEngine.newBrain(NNEngine.newWeights(31415))
        for i = 0, layout.nIn - 1 do gBrain.inp[i] = math.sin(i * 0.37) * 0.6 end
        for i = 0, layout.nGru - 1 do gBrain.h[i] = math.cos(i * 0.51) * 0.3 end
        local gTarget = ffi.new("float[12]")
        local gLW = ffi.new("float[12]")
        for j = 0, 11 do gTarget[j] = math.sin(j * 0.8 + 0.2) * 0.7; gLW[j] = 1.0 end
        local gBuf = ffi.new("float[?]", layout.totalParams)
        NNEngine.forward(gBrain)
        NNEngine.backwardStep(gBrain, gTarget, gLW, gBuf, true)
        local checkIndices = {
            { "w1", layout.w1 + 17 }, { "lnGain", layout.lnGain + 5 },
            { "wz", layout.wz + 23 }, { "wr", layout.wr + 41 },
            { "wh", layout.wh + 61 }, { "wOut", layout.wOut + 11 },
            { "wSkip", layout.wSkip + 36 }, { "bOut", layout.bOut + 7 },
        }
        local epsFD = 1e-3
        local hInit = ffi.new("float[?]", layout.nGru)
        for i = 0, layout.nGru - 1 do hInit[i] = math.cos(i * 0.51) * 0.3 end
        local function evalLossAt(idx, delta)
            local saved = gBrain.weights[idx]
            gBrain.weights[idx] = saved + delta
            for i = 0, layout.nGru - 1 do gBrain.h[i] = hInit[i] end
            local o = NNEngine.forward(gBrain)
            local Lsum = 0.0
            for j = 0, 11 do local d = o[j] - gTarget[j]; Lsum = Lsum + 0.5 * d * d end
            gBrain.weights[idx] = saved
            return Lsum
        end
        for _, entry in ipairs(checkIndices) do
            local name, idx = entry[1], entry[2]
            local fd = (evalLossAt(idx, epsFD) - evalLossAt(idx, -epsFD)) / (2 * epsFD)
            local an = gBuf[idx]
            local err = math.abs(fd - an)
            local tol = math.max(1e-3, math.abs(fd) * 0.05)
            assert(err <= tol, string.format("Analytical gradient mismatch on %s (idx=%d): an=%.6f fd=%.6f err=%.6f", name, idx, an, fd, err))
        end

        -- 52f. Run 1 fast ES generation & verify checkpoint v2 roundtrip (temporarily backing up any existing checkpoint)
        local origLoveBin = (love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo("ai_brain_v2.bin")) and love.filesystem.read("ai_brain_v2.bin") or nil
        local origLoveMeta = (love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo("ai_brain_v2_meta.lua")) and love.filesystem.read("ai_brain_v2_meta.lua") or nil
        local origBin = io.open("ai_brain_v2.bin", "rb")
        local origBinBytes = origBin and origBin:read("*a") or nil
        if origBin then origBin:close() end
        local origMeta = io.open("ai_brain_v2_meta.lua", "r")
        local origMetaStr = origMeta and origMeta:read("*a") or nil
        if origMeta then origMeta:close() end

        local origPairs = Constants.NN_ES_PAIRS
        local origSecs = Constants.NN_EPISODE_SECONDS
        Constants.NN_ES_PAIRS = 2
        Constants.NN_EPISODE_SECONDS = 1.5
        local meanFit, genBest = NNTrainer.runGeneration(opt)
        Constants.NN_ES_PAIRS = origPairs
        Constants.NN_EPISODE_SECONDS = origSecs
        assert(opt.gen == 1 and meanFit == meanFit and genBest == genBest,
            "OpenAI ES trainer must complete a full generation on real 8-biome physics")

        local loadedW, meta = NNEngine.loadCheckpoint()
        assert(loadedW ~= nil and meta ~= nil and meta.gen == 1 and meta.version == 2,
            "Binary FFI v2 checkpoint must save and reload cleanly")

        -- 52g. Watch Lab reset, biome cycling [B], crouch tag & 1.0x Charge regen regression checks
        local wLab = NNTrainer.newWatchLab()
        NNTrainer.handleWatchKey(wLab, "r")
        wLab.opt.gen = 42
        wLab.resetDemoEpisode()
        assert(wLab.agentNN.weights == wLab.opt.mean, "WatchLab resetDemoEpisode must bind live lab.opt.mean after pressing R")
        NNTrainer.handleWatchKey(wLab, "b")
        assert(wLab.biomeLockIdx == 1 and wLab.world.archetype == NNTrainer.ARENA_ARCHETYPES[1],
            "WatchLab [B] key must cycle and lock preview biome")
        local testHumanoid = NNTrainer.buildArenaWorld(99, 1, "frontier_hills")
        local rFighter = CreatureMod.GearedCreature.new({
            x = testHumanoid.spawnA.x, y = testHumanoid.spawnA.y, w = 24, h = 52,
            tags = { canCrouch = true }, level = 1, baseHP = 100, baseMass = 100,
            faction = "hostile",
        })
        rFighter:recalculateStats(); rFighter.hp = 100; rFighter.energy = 10
        local expectedRegen = rFighter.energyRegen * (1 / 30)
        local rOpp = CreatureMod.GearedCreature.new({
            x = testHumanoid.spawnB.x, y = testHumanoid.spawnB.y, w = 24, h = 52,
            tags = { canCrouch = true }, level = 1, baseHP = 100, baseMass = 100,
            faction = "corporate",
        })
        rOpp:recalculateStats(); rOpp.hp = 100; rOpp.energy = 100
        local rNN = NNEngine.newBrain(w)
        NNTrainer.stepBoutTick(testHumanoid, { world = testHumanoid, projectiles = {}, enemies = {}, guards = {} }, { rFighter, rOpp }, rFighter, rOpp, rNN, nil, 1, {}, 1 / 30)
        assert(math.abs((rFighter.energy - 10) - expectedRegen) < 1e-4, "Neural Lab stepBoutTick must regen Charge at exact 1.0x (not 2x)")

        -- 52h. Future-Proofing: Pit/Overhang Feelers, Ecological Drives/Multi-Entity, Net2Net Migration & Breeding
        local fWorld = NNTrainer.buildArenaWorld(123, 1, "subterranean_cavern", 1, 1.0)
        for tx = 4, 14 do WorldGrid.setTile(fWorld, tx, 20, Tiles.ID.ROCK) end
        for tx = 4, 14 do
            WorldGrid.setTile(fWorld, tx, 19, Tiles.ID.EMPTY)
            WorldGrid.setTile(fWorld, tx, 18, Tiles.ID.EMPTY)
        end
        WorldGrid.setTile(fWorld, 10, 18, Tiles.ID.ROCK) -- 1-tile-high crouch overhang right at head height!
        local fActor = {
            x = 9 * 32 + 12, y = 20 * 32, w = 24, h = 52, standingHeight = 52, facing = 1,
            hp = 80, maxHP = 100, energy = 50, maxEnergy = 100, mass = 100, faction = "hostile",
            tags = { canCrouch = true },
            drives = { hunt = 0.1, survive = 0.9, forage = 0.8, social = 0.5 },
            ecoWaypoint = { x = 12 * 32, y = 19 * 32, kind = "forage" },
        }
        local apex = { x = 15 * 32, y = 20 * 32, h = 52, hp = 100, maxHP = 100, vx = -100, vy = 0, faction = "corporate" }
        local fBrain = NNEngine.newBrain(w)
        NNSensors.encode(fWorld, fActor, { enemies = { apex }, guards = {}, projectiles = {} }, nil, false, 0, 0, 0, fBrain)
        assert(fBrain.inp[37] == 1.0, "Low head overhang must trigger feeler_head_overhang_fwd [37] == +1.0")
        assert(math.abs(fBrain.inp[40] - (-0.8)) < 1e-4 and math.abs(fBrain.inp[41] - 0.8) < 1e-4,
            "Ecological drives (hunt/survive) must encode cleanly into [40..41]")
        assert(fBrain.inp[63] == 1.0, "Visible secondary hostile threat must populate [60..63]")
        assert(fBrain.inp[67] == 1.0 and fBrain.inp[66] == -1.0, "Forage waypoint must populate [64..67] with role -1.0")
        -- Pit hazard feeler check
        WorldGrid.setTile(fWorld, 10, 20, Tiles.ID.HAZARD)
        NNSensors.encode(fWorld, fActor, { projectiles = {} }, nil, false, 0, 0, 0, fBrain)
        assert(fBrain.inp[34] == -1.0, "Hazard pit ahead must trigger feeler_floor_near_fwd [34] == -1.0")

        -- Exact Function-Preserving Net2Net Patch Migration into an expanded future schema (132 -> 56 -> GRU40 -> 15)
        local oldW, oldL = NNEngine.newWeights(9001)
        local newL = NNEngine.buildLayoutFor(132, 56, 40, 15)
        local newInNames, newOutNames = {}, {}
        for i = 1, 8 do newInNames[i] = "future_sensor_pre_" .. i end
        for i = 1, #NNSensors.INPUT_CHANNELS do newInNames[#newInNames + 1] = NNSensors.INPUT_CHANNELS[i] end
        for i = 1, 8 do newInNames[#newInNames + 1] = "future_sensor_post_" .. i end
        for j = 1, #NNSensors.OUTPUT_CHANNELS do newOutNames[j] = NNSensors.OUTPUT_CHANNELS[j] end
        newOutNames[13] = "gadget_shield"; newOutNames[14] = "gadget_blink"; newOutNames[15] = "eco_mate"
        local migW = NNEngine.migrateWeights(oldW, oldL, NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS, newL, newInNames, newOutNames)
        local bOld = NNEngine.newBrainForLayout(oldW, oldL)
        local bNew = NNEngine.newBrainForLayout(migW, newL)
        for i = 0, oldL.nIn - 1 do
            local val = math.sin(i * 0.43 + 0.1) * 0.75
            bOld.inp[i] = val
            bNew.inp[8 + i] = val -- shifted by 8 inserted pre-channels!
        end
        for i = 0, 7 do bNew.inp[i] = 0.9; bNew.inp[8 + oldL.nIn + i] = -0.9 end
        for j = 0, oldL.nGru - 1 do bOld.h[j] = math.cos(j * 0.3) * 0.25; bNew.h[j] = bOld.h[j] end
        local oOld = NNEngine.forward(bOld)
        local oNew = NNEngine.forward(bNew)
        local maxDiff = 0.0
        for j = 0, oldL.nOut - 1 do
            local d = math.abs(oOld[j] - oNew[j])
            if d > maxDiff then maxDiff = d end
        end
        assert(maxDiff < 1e-5, string.format("Net2Net cross-patch migration must preserve all prior outputs (<1e-5), got %.7f", maxDiff))
        assert(oNew[12] < 0 and oNew[13] < 0 and oNew[14] < 0, "Brand-new gadget outputs must default safely off (< 0)")

        -- Coherent Neuro-Genetic Breeding (brain weights + trait genome)
        local parentB = NNEngine.newWeights(7777)
        local childW = NNEngine.breedWeights(oldW, parentB, 2026)
        local diffCount = 0
        for i = 0, oldL.totalParams - 1 do
            assert(childW[i] == childW[i] and math.abs(childW[i]) < 1e4, "Bred child weights must be finite")
            if math.abs(childW[i] - oldW[i]) > 1e-6 then diffCount = diffCount + 1 end
        end
        assert(diffCount > 1000, "Bred offspring brain must inherit variation from both parents")
        local childG = NNEngine.breedGenome(
            { massMult = 0.8, walkSpeedMult = 1.2, forageDrive = 0.9, socialDrive = 0.2 },
            { massMult = 1.4, walkSpeedMult = 0.9, forageDrive = 0.3, socialDrive = 0.8 },
            2027
        )
        assert(childG.massMult >= 0.35 and childG.massMult <= 2.50 and childG.forageDrive >= 0 and childG.forageDrive <= 1,
            "Bred genome traits must remain bounded inside valid ecological/physical ranges")

        -- 52i. v0.27.1 Edge-of-Screen & Long-Range Retaliation + Test Arena Zone 7 Exit Regression
        do
            local Factions = require("src.config.factions")
            local AIBrain = require("src.entities.ai_brain")
            local EnemySpawner = require("src.entities.enemy_spawner")
            local TestArenaGenerator = require("src.world.test_arena_generator")
            local flatW = {
                W = 120, H = 40, TILE = Constants.TILE_SIZE,
                tiles = WorldGrid.newByteGrid(120, 40),
                bg = WorldGrid.newByteGrid(120, 40),
                floatingPlatforms = {},
            }
            for tx = 0, flatW.W - 1 do WorldGrid.setTile(flatW, tx, 24, Tiles.ID.TURF) end
            local eState = GameState.new(271)
            local ePlayer = PlayerStats.newPlayer(eState)
            ePlayer.x, ePlayer.y = 600, 24 * 32
            for _, distPx in ipairs({ 750, 920 }) do
                local raider = CreatureMod.GearedCreature.new({
                    x = 600 + distPx, y = 24 * 32, w = 24, h = 52, standingHeight = 52,
                    tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                    level = 1, baseHP = 100, baseMass = 100, faction = Factions.ID.HOSTILE,
                    brain = AIBrain.new("raider"),
                })
                raider:recalculateStats(); raider.hp = 100; raider.energy = 100; raider.onGround = true
                raider.kind = "raider"; raider.aiBehavior = "ranged_kite"; raider.baseShootCd = 1.0
                raider.animTime = 0; raider.hitFlash = 0; raider.slowTimer = 0
                local rCtx = { world = flatW, enemies = { raider }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
                local startX = raider.x
                for _ = 1, 60 do CreatureAI.updateAll(rCtx, eState, ePlayer, 1 / 30, nil) end
                assert(raider.brain.state == AIBrain.GOALS.ENGAGE and #rCtx.projectiles >= 1 and raider.x < startX,
                    "Edge-of-screen raider at " .. distPx .. "px must wake, engage, advance, and fire back")
            end
            -- Long-range attacker beyond screen corner (1050px) triggers immediate retaliation via notifyDamagedBy
            local sniperTarget = CreatureMod.GearedCreature.new({
                x = 600 + 1050, y = 24 * 32, w = 24, h = 52, standingHeight = 52,
                tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                level = 1, baseHP = 100, baseMass = 100, faction = Factions.ID.HOSTILE,
                brain = AIBrain.new("raider"),
            })
            sniperTarget:recalculateStats(); sniperTarget.hp = 100; sniperTarget.energy = 100; sniperTarget.onGround = true
            sniperTarget.kind = "raider"; sniperTarget.aiBehavior = "ranged_kite"; sniperTarget.baseShootCd = 1.0
            sniperTarget.animTime = 0; sniperTarget.hitFlash = 0; sniperTarget.slowTimer = 0
            sniperTarget.brain:notifyDamagedBy(ePlayer)
            assert(sniperTarget.brain.lastSeenX == ePlayer.x and sniperTarget.brain.memoryTimer > 0,
                "notifyDamagedBy must immediately record attacker position and wake memory")
            local sCtx = { world = flatW, enemies = { sniperTarget }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            local sStartX = sniperTarget.x
            for _ = 1, 45 do CreatureAI.updateAll(sCtx, eState, ePlayer, 1 / 30, nil) end
            assert(sniperTarget.brain.target == ePlayer and #sCtx.projectiles >= 1 and sniperTarget.x < sStartX,
                "Enemy shot from 1050px must wake, target attacker, advance, and fire back")

            -- Test Arena Zone 7 enemies must clear x=148 divider curb and retaliate when shot from Zone 6
            local savedNN = NNTrainer.campaignEnabled
            NNTrainer.campaignEnabled = false
            local taWorld = TestArenaGenerator.generate(nil)
            local taEnemies = EnemySpawner.populatePlanet(taWorld, taWorld.node)
            local taPlayer = PlayerStats.newPlayer(eState)
            taPlayer.x, taPlayer.y = 135 * 32, 48 * 32
            for _, en in ipairs(taEnemies) do if en.brain then en.brain:notifyDamagedBy(taPlayer) end end
            local taCtx = { world = taWorld, enemies = taEnemies, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            for _ = 1, 120 do CreatureAI.updateAll(taCtx, eState, taPlayer, 1 / 30, nil) end
            local anyCrossed = false
            for _, en in ipairs(taEnemies) do
                if en.x < 148 * 32 then anyCrossed = true end
            end
            assert(anyCrossed and #taCtx.projectiles >= 1,
                "Test Arena Zone 7 enemies must cross x=148 divider curb and shoot back when engaged from Zone 6")
            NNTrainer.campaignEnabled = savedNN
        end

        -- Restore original trained checkpoint in BOTH local dir and love.filesystem
        if origLoveBin then
            love.filesystem.write("ai_brain_v2.bin", origLoveBin)
            love.filesystem.write("ai_brain_v2_meta.lua", origLoveMeta or "")
        elseif love and love.filesystem and love.filesystem.remove then
            love.filesystem.remove("ai_brain_v2.bin")
            love.filesystem.remove("ai_brain_v2_meta.lua")
        end
        if origBinBytes then
            local f = io.open("ai_brain_v2.bin", "wb"); if f then f:write(origBinBytes); f:close() end
            local fm = io.open("ai_brain_v2_meta.lua", "w"); if fm then fm:write(origMetaStr or ""); fm:close() end
        else
            os.remove("ai_brain_v2.bin")
            os.remove("ai_brain_v2_meta.lua")
        end
    end

    -- 53. v0.25.2 Gear Randomization Rules:
    --     Fixed with level: Armor Quality & Weapon Penetration
    --     Grows with level AND randomized: Mass, Charge Cost, Projectile Mass
    --     Randomized: Firing Rate
    do
        local armA = ItemFactory.makeArmor(1101, 1, 1.0, nil, 10)
        local armB = ItemFactory.makeArmor(1102, 1, 1.0, nil, 10)
        assert(math.abs(armA.armorQuality - armB.armorQuality) < 1e-6,
            "Same-level armors must have identical fixed Armor Quality")
        assert(math.abs(armA.mass - armB.mass) > 1e-3,
            "Same-level armors must have randomized Mass")

        local wpnA = ItemFactory.makeWeapon(2201, 1, 1.0, false, "ranged", "gun", 10)
        local wpnB = ItemFactory.makeWeapon(2202, 1, 1.0, false, "ranged", "gun", 10)
        assert(math.abs(wpnA.penetration - wpnB.penetration) < 1e-6,
            "Same-level weapons must have identical fixed Penetration")
        assert(math.abs(wpnA.rate - wpnB.rate) > 1e-4, "Weapon firing rate must be randomized")
        assert(math.abs(wpnA.energy - wpnB.energy) > 1e-3, "Weapon charge cost must be randomized")
        assert(math.abs(wpnA.projMass - wpnB.projMass) > 1e-4, "Weapon projectile mass must be randomized")
        assert(math.abs(wpnA.mass - wpnB.mass) > 1e-3, "Weapon physical mass must be randomized")

        local wpnLow = ItemFactory.makeWeapon(3301, 1, 1.0, false, "ranged", "gun", 1, 3.0)
        local wpnHigh = ItemFactory.makeWeapon(3301, 1, 1.0, false, "ranged", "gun", 21, 3.0)
        assert(wpnHigh.energy > wpnLow.energy * 3.5 and wpnHigh.projMass > wpnLow.projMass * 3.5 and wpnHigh.mass > wpnLow.mass * 3.5,
            "Weapon charge cost, projectile mass, and item mass must grow with level")
    end

    -- 54. v0.25.3 AI Recovery Animation Scaling & Grapple Length-vs-Pull Tradeoff
    do
        local AIController = require("src.entities.ai_controller")

        -- 54a. AI post-shot recovery duration scales with weapon.rate
        local fastBot = { windupTimer = 0.01, windupTotal = 0.20, shootCd = 0 }
        local slowBot = { windupTimer = 0.01, windupTotal = 0.70, shootCd = 0 }
        AIController.updateWeaponWindup(fastBot, true, 0.02, 0.45, function() return true end)
        AIController.updateWeaponWindup(slowBot, true, 0.02, 1.60, function() return true end)
        assert((slowBot.shootAnimTotal or 0) > (fastBot.shootAnimTotal or 0) * 2.5,
            "AI post-shot recovery animation must scale proportionally with weapon.rate")

        -- 54b. Grapple length does NOT scale with level, pull scales with level / length, swing scales with level
        local gLv1 = ItemFactory.makeGrappleHook(4401, 1, 1.0, false, "cable", 1, 3.0)
        local gLv21 = ItemFactory.makeGrappleHook(4401, 1, 1.0, false, "cable", 21, 3.0)
        assert(gLv1.range == gLv21.range, "Grapple length must NOT scale with level")
        assert(gLv21.pullForce > gLv1.pullForce * 3.5 and gLv21.swingForce > gLv1.swingForce * 3.5,
            "Grapple pullForce and swingForce must scale with level (2^(level/10))")

        local gShort = ItemFactory.makeGrappleHook(4402, 1, 1.0, false, "cable", 10, 1.5)
        local gLong = ItemFactory.makeGrappleHook(4402, 1, 1.0, false, "cable", 10, 4.5)
        assert(gLong.range > gShort.range * 2.0 and gShort.pullForce > gLong.pullForce * 2.0,
            "Shorter grapple must have proportionally higher pullForce (pull / length tradeoff)")
    end
end

local function runV256AuditTests(state, player, testHub)
    local Projectiles = require("src.entities.projectiles")
    -- 57. v0.25.6 Pack 2^(L/10) Scaling, Mass-Scaled Projectile Drag, Planet-Level Tiles/Hazards & Weapon Swap Recalc
    do
        -- 57a. Jetpack thrust & Glider lift/drag scale linearly with 2^(level/10) to lift level-matched armor
        local jp1 = ItemFactory.makePack(9701, 1, 1.0, false, "jetpack", 1)
        local jp11 = ItemFactory.makePack(9701, 1, 1.0, false, "jetpack", 11)
        assert(math.abs((jp11.thrustForce / jp1.thrustForce) - 2.0) < 0.02,
            "Lv.11 Jetpack thrustForce must scale 2.0x over Lv.1 to match 2^(L/10) armor mass")
        local gl1 = ItemFactory.makePack(9702, 1, 1.0, false, "glider", 1)
        local gl11 = ItemFactory.makePack(9702, 1, 1.0, false, "glider", 11)
        assert(math.abs((gl11.liftCoeff / gl1.liftCoeff) - 2.0) < 1e-4 and math.abs((gl11.dragCoeff / gl1.dragCoeff) - 2.0) < 1e-4,
            "Lv.11 Glider liftCoeff & dragCoeff must scale 2.0x over Lv.1 (preserving L/D ratio)")

        -- 57b. Projectile drag obeys Newton's 2nd Law (a_drag = F_drag / projMass): heavier slug loses less speed
        local lightSlug = { x = 100, y = 100, vx = 800, vy = 0, projMass = Constants.BALLISTIC_MASS, projectileType = "ballistic", grav = 0, drag = Constants.BALLISTIC_DRAG_COEFF, life = 5, r = 4, dmg = 10 }
        local heavySlug = { x = 100, y = 100, vx = 800, vy = 0, projMass = Constants.BALLISTIC_MASS * 4, projectileType = "ballistic", grav = 0, drag = Constants.BALLISTIC_DRAG_COEFF, life = 5, r = 4, dmg = 10 }
        local dragCtx = { world = testHub, enemies = {}, guards = {}, projectiles = { lightSlug, heavySlug }, particles = {}, texts = {}, fx = {}, loot = {} }
        Projectiles.updateAll(dragCtx, state, nil, 0.05, nil)
        assert(heavySlug.vx > lightSlug.vx + 10,
            "Heavier projectile must lose less speed to air drag (a = F_drag / mass)")

        -- 57c. Planet-level exponential scaling (2^((L-1)/10)) for gravity tiles, brittle rock & floating platforms
        local highWorld = { W = 40, H = 40, TILE = Constants.TILE_SIZE, planetLevel = 21, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        local lowWorld = { W = 40, H = 40, TILE = Constants.TILE_SIZE, planetLevel = 1, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        assert(math.abs(Physics.getWorldLevelScale(highWorld) - 4.0) < 1e-6, "Lv.21 planetLevelScale must equal 4.0x")
        WorldGrid.setTile(lowWorld, 10, 10, Tiles.ID.GRAV_PULL_BG)
        WorldGrid.setTile(highWorld, 10, 10, Tiles.ID.GRAV_PULL_BG)
        local lowAx = Physics.sampleGravityFieldAccel(lowWorld, 8.5 * Constants.TILE_SIZE, 10.5 * Constants.TILE_SIZE)
        local highAx = Physics.sampleGravityFieldAccel(highWorld, 8.5 * Constants.TILE_SIZE, 10.5 * Constants.TILE_SIZE)
        assert(math.abs((highAx / lowAx) - 4.0) < 1e-4, "Lv.21 gravity field tile must pull 4.0x harder than Lv.1")

        WorldGrid.setTile(highWorld, 15, 15, Tiles.ID.BRITTLE_ROCK)
        assert(not Physics.tryShatterTile(highWorld, 15, 15, Constants.BRITTLE_TILE_BREAK_ENERGY * 2.0, nil),
            "Lv.21 brittle rock must resist 2x base energy (needs 4x)")
        assert(Physics.tryShatterTile(highWorld, 15, 15, Constants.BRITTLE_TILE_BREAK_ENERGY * 4.1, nil),
            "Lv.21 brittle rock must shatter above 4x base energy")

        local FloatingPlatforms = require("src.world.floating_platforms")
        local fpLow = FloatingPlatforms.new({ x = 100, y = 100, levelScale = 1.0 })
        local fpHigh = FloatingPlatforms.new({ x = 100, y = 100, levelScale = 4.0 })
        assert(math.abs((fpHigh.mass / fpLow.mass) - 4.0) < 1e-6 and math.abs((fpHigh.kSpring / fpLow.kSpring) - 4.0) < 1e-6,
            "Floating platform mass & spring stiffness must scale with planet levelScale")

        -- 57d. Weapon swap conserves total carried mass (both hotbar weapons are weighed) while updating active penetration
        local PlayerMovement = require("src.player.player_movement")
        local svSlots, svActive = state.weaponSlots, player.activeSlot
        local wLight = ItemFactory.makeWeapon(9703, 1, 1.0, false, "ranged", "gun", 1, 3.0); wLight.mass = 5; wLight.penetration = 2
        local wHeavy = ItemFactory.makeWeapon(9704, 1, 1.0, false, "ranged", "gun", 10, 3.0); wHeavy.mass = 55; wHeavy.penetration = 15
        state.weaponSlots = { wLight, wHeavy }
        player.activeSlot = 1
        PlayerStats.recalculate(state, player)
        local massBeforeSwap = player.mass
        local penBeforeSwap = player.penetration
        player.pendingSlot = 2
        player.swapTimer = 0.01
        PlayerMovement.tickTimers(state, player, 0.02)
        assert(player.activeSlot == 2 and math.abs(player.mass - massBeforeSwap) < 1e-6,
            "Swapping between carried hotbar weapons must conserve total carried mass")
        assert(player.penetration > penBeforeSwap + 10,
            "Completing a weapon swap must immediately update player.penetration for the newly active weapon")
        state.weaponSlots, player.activeSlot = svSlots, svActive
        PlayerStats.recalculate(state, player)
    end

    -- 58. v0.25.7 Universal Creature Hazard Symmetry, Guard Collision Damage & Weighted Inventory (1,000-Potion Hoarders)
    do
        local CreatureMod = require("src.entities.creature")
        local CreatureAI = require("src.entities.creature_ai")
        local GuardAI = require("src.entities.guard_ai")

        -- 58a. Universal hazard symmetry: Player, Enemy, and Guard all take identical scaled hazard damage + knock-up
        local hw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, planetLevel = 11, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        for tx = 8, 14 do WorldGrid.setTile(hw, tx, 20, Tiles.ID.HAZARD) end

        local hEnemy = CreatureMod.GearlessCreature.new({
            x = 11 * 32, y = 20 * 32 - 2, vx = 0, vy = 80, w = 24, h = 52, level = 1, baseMass = Constants.MASS_BASE, baseHP = 500,
        })
        hEnemy:recalculateStats(); hEnemy.hp = hEnemy.maxHP; hEnemy.invuln = 0; hEnemy.hitFlash = 0; hEnemy.slowTimer = 0; hEnemy.animTime = 0; hEnemy.facing = 1; hEnemy.shootCd = 1
        local hGuard = CreatureMod.GearedCreature.new({
            x = 11 * 32, y = 20 * 32 - 2, vx = 0, vy = 80, w = 24, h = 52, level = 1, baseMass = Constants.MASS_BASE, baseHP = 500,
        })
        hGuard:recalculateStats(); hGuard.hp = hGuard.maxHP; hGuard.invuln = 0; hGuard.hitFlash = 0; hGuard.slowTimer = 0; hGuard.animTime = 0; hGuard.facing = 1
        local hCtx = { world = hw, enemies = { hEnemy }, guards = { hGuard }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        local pDummy = PlayerStats.newPlayer(state); pDummy.x = 30 * 32; pDummy.y = 5 * 32
        CreatureAI.updateAll(hCtx, state, pDummy, 0.02, nil)
        GuardAI.updateAll(hCtx, 0.02, nil)
        assert(hEnemy.hp < hEnemy.maxHP and hEnemy.vy < -50 and hEnemy.hazardCooldown > 0,
            "Enemies touching hazard tiles must take scaled damage, upward repulsion, and hazard tick cooldown")
        assert(hGuard.hp < hGuard.maxHP and hGuard.vy < -50 and hGuard.hazardCooldown > 0,
            "Guards touching hazard tiles must take scaled damage, upward repulsion, and hazard tick cooldown")

        -- 58b. Guard unified fall collision damage
        local fw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, planetLevel = 1, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        for tx = 8, 14 do WorldGrid.setTile(fw, tx, 20, Tiles.ID.ROCK) end
        local fGuard = CreatureMod.GearedCreature.new({
            x = 11 * 32, y = 20 * 32 - 6, vx = 0, vy = 1100, w = 24, h = 52, level = 1, baseMass = Constants.MASS_BASE, baseHP = 500,
        })
        fGuard:recalculateStats(); fGuard.hp = fGuard.maxHP; fGuard.invuln = 0; fGuard.hitFlash = 0; fGuard.slowTimer = 0; fGuard.animTime = 0; fGuard.facing = 1
        local fCtx = { world = fw, enemies = {}, guards = { fGuard }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        GuardAI.updateAll(fCtx, 0.02, nil)
        assert(fGuard.hp < fGuard.maxHP, "Guards slamming into ground above safe landing speed must take unified fall damage")

        -- 58c. 1,000-Potion Hoarder test: 1,000 Health Stims add 500 kg encumbrance, slow movement, and add ZERO AR!
        local svStims, svBag, svSlots, svArm = state.stims, state.backpack, state.weaponSlots, state.equipped.armor
        state.backpack = {}
        state.stims = 0
        PlayerStats.recalculate(state, player)
        local mass0, speed0, jump0, ar0 = player.mass, player.speed, player.jumpVel, player.armorRating
        state.stims = 1000
        PlayerStats.recalculate(state, player)
        local expectedStimKg = 1000 * Constants.STIM_MASS
        assert(math.abs(player.backpackMass - expectedStimKg) < 1e-6,
            "1,000 Health Stims must add 1000 * STIM_MASS (500 kg) to player.backpackMass")
        assert(math.abs(player.mass - (mass0 + expectedStimKg)) < 1e-6,
            "1,000 Health Stims must add 500 kg to total physics mass")
        assert(player.speed < speed0 * 0.6 and player.jumpVel < jump0 * 0.6,
            "Hoarding 1,000 Health Stims must severely slow walk and jump speed")
        assert(math.abs(player.armorRating - ar0) < 1e-9,
            "Hoarding 1,000 Health Stims MUST NOT inflate Armor Rating (AR)")
        state.stims, state.backpack, state.weaponSlots, state.equipped.armor = svStims, svBag, svSlots, svArm
        PlayerStats.recalculate(state, player)
    end

    -- 59. v0.25.8 Zero Player Invulnerability, Zero PLAYER_* Constants & Unified Creature Ground Acceleration
    do
        local Creatures = require("src.config.creatures")

        -- 59a. Zero PLAYER_* constants exist anywhere in Constants
        for k in pairs(Constants) do
            assert(type(k) ~= "string" or k:sub(1, 7) ~= "PLAYER_",
                "Policy violation: Constants." .. tostring(k) .. " must be universal CREATURE_*/HUMANOID_*, not PLAYER_*")
        end

        -- 59b. Zero post-hit invulnerability on Player: back-to-back hits BOTH deal full damage
        local testP = PlayerStats.newPlayer(state)
        testP.maxHP = 1000
        testP.hp = 1000
        local pCtx = { world = testHub, particles = {}, texts = {}, fx = {}, loot = {} }
        PlayerCombat.damagePlayer(pCtx, state, testP, 50, nil, 0, 0, Constants.PENETRATION_BASE, 0)
        local hpAfterHit1 = testP.hp
        assert(hpAfterHit1 < 1000, "First hit must damage Player")
        PlayerCombat.damagePlayer(pCtx, state, testP, 50, nil, 0, 0, Constants.PENETRATION_BASE, 0)
        assert(testP.hp < hpAfterHit1, "Second immediate hit must ALSO damage Player (zero post-hit invulnerability!)")

        -- 59c. Touching a hazard sets hazardCooldown (throttling spike ticks) WITHOUT blocking bullets
        local hzWorld = { W = 20, H = 20, TILE = Constants.TILE_SIZE, planetLevel = 1 }
        testP.hazardCooldown = 0
        local hDmg = testP:applyHazardContact(hzWorld, { touchedHazard = true })
        assert(hDmg > 0 and testP.hazardCooldown > 0, "Hazard contact must deal damage and start hazardCooldown")
        local hpAfterHazard = testP.hp
        PlayerCombat.damagePlayer(pCtx, state, testP, 50, nil, 0, 0, Constants.PENETRATION_BASE, 0)
        assert(testP.hp < hpAfterHazard, "hazardCooldown must NEVER block bullet damage")

        -- 59d. Justified creature groundAccelMult: Raider = 1.0 (matches Player), 4-legged Stalker > 1.0, heavy Boss < 1.0
        assert((Creatures.get("raider").groundAccelMult or 0) == 1.0, "Raider groundAccelMult must match Player (1.0)")
        assert((Creatures.get("stalker").groundAccelMult or 0) > 1.0, "4-legged Stalker must have justified groundAccelMult > 1.0")
        assert((Creatures.get("boss").groundAccelMult or 1) < 1.0, "Heavy Sovereign Architect must have justified groundAccelMult < 1.0")

        -- 59e. Zero artificial collision cooldown: back-to-back pinball impacts BOTH pay full kinetic damage
        assert(Constants.COLLISION_DAMAGE_COOLDOWN == nil, "Artificial COLLISION_DAMAGE_COOLDOWN must not exist")
        testP.hp = 1000
        local slam1 = testP:takeCollisionDamage(200)
        local slam2 = testP:takeCollisionDamage(200)
        assert(slam1 > 0 and slam2 > 0 and testP.hp < 1000 - slam1,
            "Back-to-back kinetic impacts (e.g. corner pinball) must BOTH deal full collision damage")
    end

    -- 60. v0.25.10 Unified Horizontal Motor, AI Air-Slingshot Conservation, Universal Recoil Lock & Raider 1.0x Parity
    do
        local Creatures = require("src.config.creatures")
        local CreatureMod = require("src.entities.creature")
        local AIController = require("src.entities.ai_controller")

        -- 60a. Raider is a strict 1:1 humanoid peer to the Player
        assert(Creatures.get("raider").walkSpeedMult == 1.0, "Raider walkSpeedMult must be 1.0 (1:1 humanoid peer)")

        -- 60b. AI mid-air slingshot momentum conservation matches Player 1:1
        local airBot = CreatureMod.GearedCreature.new({
            x = 200, y = 200, vx = 900, vy = 0, baseMass = Constants.MASS_BASE, drag = 0, linearDrag = 0, gravityScale = 0,
        })
        airBot:recalculateStats()
        airBot.onGround = false
        local airWorld = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        local cmd = AIController.newCommand()
        cmd.moveDir = 1
        AIController.executeGround(airWorld, airBot, cmd, 0.05)
        assert(math.abs(airBot.vx - 900) < 1e-3,
            "Airborne AI pushing in same direction above walk speed must conserve slingshot momentum just like Player")

        -- 60c. Universal Creature:applyRecoilImpulse sets recoilLockTimer on grounded AI & yields motor during slide
        local gBot = CreatureMod.GearedCreature.new({
            x = 200, y = 200, vx = 0, vy = 0, baseMass = Constants.MASS_BASE,
        })
        gBot:recalculateStats()
        gBot.onGround = true
        gBot:applyRecoilImpulse(-15000, 0)
        assert((gBot.recoilLockTimer or 0) > 0 and gBot.vx < -100,
            "Grounded Creature:applyRecoilImpulse must impart recoil velocity and set recoilLockTimer")
        local vxAfterRecoil = gBot.vx
        -- Trying to sprint right during recoilLockTimer must yield to friction instead of instantly canceling recoil
        Physics.applyCreatureHorizontalMotor(gBot, 1, gBot.speed, 0.02)
        assert(gBot.vx < 0 and math.abs(gBot.vx) < math.abs(vxAfterRecoil),
            "Grounded creature under recoilLockTimer must slide under friction instead of motor-canceling recoil")
        gBot:tickTimers(0.2)
        assert(gBot.recoilLockTimer == 0, "Creature:tickTimers must tick recoilLockTimer down cleanly")
    end

    -- 61. v0.25.11 Zero 60-FPS Contact Spam (Melee Cooldown & Charge) + Piercing Projectile Player Parity
    do
        local CreatureMod = require("src.entities.creature")
        local CreatureAI = require("src.entities.creature_ai")

        -- 61a. Stationary ranged Raider overlapping Player deals 0 magic contact damage;
        --      melee Stalker deals 1 bite (spending Charge + setting attackCd) and CANNOT spam next frame!
        local cPlayer = PlayerStats.newPlayer(state)
        cPlayer.x = 300; cPlayer.y = 300; cPlayer.vx = 0; cPlayer.vy = 0; cPlayer.maxHP = 1000; cPlayer.hp = 1000

        local cRaider = CreatureMod.GearedCreature.new({
            x = 302, y = 300, vx = 0, vy = 0, w = 24, h = 52, baseMass = Constants.MASS_BASE, baseHP = 500,
        })
        cRaider:recalculateStats(); cRaider.hp = cRaider.maxHP; cRaider.kind = "raider"; cRaider.aiBehavior = "ranged_kite"; cRaider.animTime = 0; cRaider.shootCd = 99
        local rCtx = { world = testHub, enemies = { cRaider }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        CreatureAI.updateAll(rCtx, state, cPlayer, 0.016, nil)
        assert(cPlayer.hp == 1000, "Stationary ranged enemy overlapping Player must NOT deal free magic contact damage")

        local cStalker = CreatureMod.GearlessCreature.new({
            x = 302, y = 300, vx = 0, vy = 0, w = 34, h = 28, baseMass = Constants.MASS_BASE, baseHP = 500,
        })
        cStalker:recalculateStats(); cStalker.hp = cStalker.maxHP; cStalker.energy = cStalker.maxEnergy; cStalker.kind = "stalker"; cStalker.aiBehavior = "melee_leap"; cStalker.animTime = 0; cStalker.attackCd = 0
        local sCtx = { world = testHub, enemies = { cStalker }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        local stalkerEnergyBefore = cStalker.energy
        CreatureAI.updateAll(sCtx, state, cPlayer, 0.016, nil)
        local hpAfterBite1 = cPlayer.hp
        assert(hpAfterBite1 < 1000 and cStalker.attackCd > 0 and cStalker.energy < stalkerEnergyBefore,
            "Melee Stalker bite must deal damage, spend Charge, and trigger attackCd")
        -- Second frame immediately after: must NOT deal another bite while attackCd > 0!
        cStalker.x = cPlayer.x + 2; cStalker.y = cPlayer.y; cStalker.vx = 0; cStalker.vy = 0; cPlayer.vx = 0; cPlayer.vy = 0
        CreatureAI.updateAll(sCtx, state, cPlayer, 0.016, nil)
        assert(cPlayer.hp == hpAfterBite1,
            "Melee Stalker must NOT deal 60-FPS contact damage while attackCd > 0")

        -- 61b. Piercing projectile hits Player ONCE and continues flying (matching Enemy & Guard pierce behavior)
        local pierceProj = {
            x = cPlayer.x - 10, y = cPlayer.y - 26, vx = 600, vy = 0, r = 4, dmg = 40, pen = Constants.PENETRATION_BASE,
            projMass = Constants.BALLISTIC_MASS, projectileType = "ballistic", grav = 0, drag = 0, life = 2.0,
            fromPlayer = false, pierce = true,
        }
        local pCtx = { world = testHub, enemies = {}, guards = {}, projectiles = { pierceProj }, particles = {}, texts = {}, fx = {}, loot = {} }
        local hpBeforePierce = cPlayer.hp
        Projectiles.updateAll(pCtx, state, cPlayer, 0.05, nil)
        assert(cPlayer.hp < hpBeforePierce and #pCtx.projectiles == 1 and pierceProj.hitIds and pierceProj.hitIds[cPlayer],
            "Piercing projectile must hit Player once, record hitIds[player], and keep flying")
    end

    -- 62. v0.25.12 Zero ENEMY_* Constants & Universal Hostile Body Collision/Melee Parity (Guards vs Stalkers)
    do
        local CreatureMod = require("src.entities.creature")
        local CreatureAI = require("src.entities.creature_ai")
        local Factions = require("src.config.factions")

        -- 62a. Neither PLAYER_* nor ENEMY_* constants may exist in Constants
        for k in pairs(Constants) do
            assert(type(k) ~= "string" or (k:sub(1, 7) ~= "PLAYER_" and k:sub(1, 6) ~= "ENEMY_" and k:sub(1, 9) ~= "AI_ENEMY_"),
                "Policy violation: Constants." .. tostring(k) .. " must be universal CREATURE_*, not PLAYER_*/ENEMY_*")
        end

        -- 62b. Stalker overlapping a Hub Guard deals a melee bite (spending Charge + setting attackCd), not passing through!
        local gGuard = CreatureMod.GearedCreature.new({
            x = 400, y = 300, vx = 0, vy = 0, w = 24, h = 52, faction = Factions.ID.CORPORATE, baseMass = Constants.MASS_BASE, baseHP = 500,
        })
        gGuard:recalculateStats(); gGuard.hp = gGuard.maxHP
        local gStalker = CreatureMod.GearlessCreature.new({
            x = 402, y = 300, vx = 0, vy = 0, w = 34, h = 28, faction = Factions.ID.HOSTILE, baseMass = Constants.MASS_BASE, baseHP = 500,
        })
        gStalker:recalculateStats(); gStalker.hp = gStalker.maxHP; gStalker.energy = gStalker.maxEnergy
        gStalker.kind = "stalker"; gStalker.aiBehavior = "melee_leap"; gStalker.animTime = 0; gStalker.attackCd = 0
        local farPlayer = PlayerStats.newPlayer(state); farPlayer.x = 50; farPlayer.y = 50
        local gCtx = { world = testHub, enemies = { gStalker }, guards = { gGuard }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        local guardHpBefore = gGuard.hp
        CreatureAI.updateAll(gCtx, state, farPlayer, 0.016, nil)
        assert(gGuard.hp < guardHpBefore and gStalker.attackCd > 0 and gStalker.energy < gStalker.maxEnergy,
            "Stalker overlapping a Hub Guard must bite, spend Charge, and trigger attackCd identically to Player")

        -- 62c. Physics.getWorldLevelScale O(1) cache updates cleanly if planetLevel changes
        local cWorld = { planetLevel = 1 }
        assert(math.abs(Physics.getWorldLevelScale(cWorld) - 1.0) < 1e-9, "Lv.1 cached worldLevelScale must be 1.0")
        cWorld.planetLevel = 21
        assert(math.abs(Physics.getWorldLevelScale(cWorld) - 4.0) < 1e-6, "Updating planetLevel must invalidate cache cleanly")

        -- 63. v0.26.8 Universal non-overhead collision cushioning + DAMAGE_PER_JOULE = 0.000003
        assert(math.abs(Constants.DAMAGE_PER_JOULE - 0.000003) < 1e-12, "DAMAGE_PER_JOULE must be 0.000003")
        local cDummy = CreatureMod.GearedCreature.new({ level = 1, baseMass = Constants.MASS_BASE, baseHP = 100 })
        cDummy:recalculateStats()
        local cushion = cDummy:getCollisionCushionSpeed()
        assert(cushion > 0 and math.abs(cushion - (cDummy.jumpVel * Constants.SAFE_LANDING_JUMP_MULT)) < 1e-6,
            "getCollisionCushionSpeed must equal jumpVel * SAFE_LANDING_JUMP_MULT")
        -- Wall/floor/side impact below cushion deals 0 damage; overhead (safeSpeed = 0) at same speed deals > 0
        assert(Physics.computeImpactDamage(cDummy.mass, Constants.TILE_WALL_MASS, cushion * 0.9, cushion, 0.2) == 0,
            "Non-overhead wall/floor/side impact below cushion must deal 0 raw damage")
        assert(Physics.computeImpactDamage(cDummy.mass, Constants.TILE_WALL_MASS, cushion * 0.9, 0, 0.2) > 0,
            "Overhead ceiling/stomp impact (safeSpeed=0) at same speed must NOT be cushioned")
    end

end

function SmokeAndTests.runUnitTests()
    print("=== RUNNING STARSTRIDER TEST SUITE (v0.27.0) ===")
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
    do
        local savedSlots = state.weaponSlots
        local savedGrapple = state.equipped.grapple
        local savedPack = state.equipped.pack
        local savedStims = state.stims
        state.equipped.armor = nil
        state.equipped.grapple = nil
        state.equipped.pack = nil
        state.weaponSlots = {}
        state.backpack = {}
        state.stims = 0
        PlayerStats.recalculate(state, player)
        assert(player.mass == Constants.MASS_BASE, "Fully naked empty-backpack mass must equal MASS_BASE")
        assert(player.nakedPlusArmorMass == Constants.MASS_BASE, "Fully naked nakedPlusArmorMass must equal MASS_BASE")
        assert(math.abs(player.armorQuality - Constants.ARMOR_QUALITY_BASE) < 1e-6, "Naked creature must have BASE_ARMOR_QUALITY")
        local refPen = math.pow(2, (player.level or 1) / 10) * Constants.PENETRATION_BASE
        local expectedNakedAR = Constants.AR_BASE * (Constants.ARMOR_QUALITY_BASE / (refPen + Constants.ARMOR_QUALITY_BASE)) * (Constants.MASS_BASE / Constants.MASS_BASE)
        assert(math.abs(player.damageShare - (1.0 / expectedNakedAR)) < 1e-6, "Naked DamageShare must equal 1 / AR")
        assert(math.abs(player.speed - Constants.WALK_SPEED_BASE) < 0.05, "Fully naked 0-STR walk speed must equal base walk speed")
        assert(math.abs(player.jumpVel - Constants.JUMP_SPEED_BASE) < 0.05, "Fully naked 0-STR jump speed must equal base jump speed")
        state.weaponSlots = savedSlots
        state.equipped.grapple = savedGrapple
        state.equipped.pack = savedPack
        state.stims = savedStims
    end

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
        { x = 350, y = 175, vx = 12000, vy = 0, fromPlayer = true, dmg = 50, pen = 20, projMass = Constants.BALLISTIC_MASS, elem = "kinetic", color = { 1, 1, 1 }, life = 1.0, r = 4 }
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
    assert(math.abs(expectedHits - (Constants.AVERAGE_FIGHT_DURATION / (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE))) < 0.001, "Equal-stat baseline raw hits must match AVERAGE_FIGHT_DURATION / (JOULES_PER_CHARGE * DAMAGE_PER_JOULE)")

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
    -- Verify 1.0 Galilean velocity inheritance (accounting for exact airborne recoil energy split)
    do
        local gunLaunch = require("src.config.formulas").solveShotRecoilAndSpeed(gunWpn.energy * Constants.JOULES_PER_CHARGE, gunWpn.projMass, Physics.getMass(player), 0, false, 0)
        assert(math.abs(math.sqrt((gunProj.vx - 100) ^ 2 + (gunProj.vy or 0) ^ 2) - gunLaunch) < 1e-3, "Bullet must inherit 1.0x shooter velocity on top of energy-conserving muzzle speed")
    end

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
    while #openCtx.projectiles > 0 and ticks < 1000 do
        openCtx.projectiles[1].x = testHub.dockSpawn.x
        Projectiles.updateAll(openCtx, state, player, 0.02, nil)
        ticks = ticks + 1
    end
    assert(#openCtx.projectiles == 0 and ticks < 900, "Energy bullet must slow to <= 50 px/s via pure quadratic drag")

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
    assert(player.crouching and player.h == Constants.HUMANOID_CROUCH_HEIGHT, "Crouching must lower hitbox height to HUMANOID_CROUCH_HEIGHT (30)")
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
    player.h = Constants.HUMANOID_CROUCH_HEIGHT
    local savedPx, savedPy = player.x, player.y
    player.x, player.y = Constants.HUB_LIFT_WALL_WEST_X * Constants.TILE_SIZE + 16, Constants.HUB_UPPER_DECK_Y * Constants.TILE_SIZE
    PlayerMovement.updateCrouch(testHub, player, { down = false })
    assert(player.crouching and player.h == Constants.HUMANOID_CROUCH_HEIGHT, "Player must stay crouched when ceiling blocks standing")

    player.x, player.y = savedPx, savedPy
    PlayerMovement.updateCrouch(testHub, player, { down = false })
    assert(not player.crouching and player.h == Constants.HUMANOID_STANDING_HEIGHT, "Player must stand back up when ceiling is clear")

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
    assert(lv1Raider.dmg <= Constants.WEAPON_RAW_DPS_BASE * 1.5, "Lv.1 Raider shot damage must be normalized to player weapon scale (got " .. tostring(lv1Raider.dmg) .. ")")

    -- 25. v0.19.0 Playtest Tuning: No gun burn DoT, playable bullet speeds, equal Lv.1 Power & 3s TTK
    local burnTestEnemy = CreatureMod.GearlessCreature.new({ level = 1, baseHP = 100, baseMass = 50 })
    burnTestEnemy:recalculateStats()
    burnTestEnemy.hp = burnTestEnemy.maxHP
    require("src.entities.creature_ai").damageCreature({ world = testHub, enemies = { burnTestEnemy }, particles = {}, texts = {}, fx = {}, loot = {} }, state, player, burnTestEnemy, 10, 0, 0, "plasma", nil, 20, 0, false)
    assert((burnTestEnemy.burnTimer or 0) == 0 and (burnTestEnemy.burnDps or 0) == 0, "Guns must NOT apply burn DoT")

    local lv1GunSpd = Physics.projectileSpeedFromEnergy(Constants.WEAPON_RAW_DPS_BASE, Constants.BALLISTIC_MASS)
    assert(lv1GunSpd >= 800 and lv1GunSpd <= 1400, "Lv.1 Gun bullet speed must be playable (~1000 px/s), got " .. tostring(lv1GunSpd))

    -- 26. v0.19.0 Exact User-Defined Formulas Verification
    local s1 = math.pow(2, 1 / 10)
    local a1 = ItemFactory.makeArmor(901, 1, 1.0, nil, 1, 3.0)
    local w1 = ItemFactory.makeWeapon(902, 1, 1.0, false, "ranged", "gun", 1, 3.0)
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
    local addedItemsMass = testArm.mass + testGun.mass + testGrp.mass
    local expectedPackMass = addedItemsMass + Inventory.stimMass(state)
    assert(math.abs(player.backpackMass - expectedPackMass) < 1e-6, "player.backpackMass must equal sum of backpack item masses + stim mass")
    assert(math.abs(player.mass - (emptyPackMass + addedItemsMass)) < 1e-6, "player.mass must include backpack encumbrance mass")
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


    -- 55. v0.25.4 Strict AR Mass Separation (ONLY nakedPlusArmorMass counts toward AR; weapon/grapple/pack/backpack are physics-only)
    do
        local heavyWpn = ItemFactory.makeWeapon(9551, 1, 1.0, false, "ranged", "gun", 30)
        local heavyGrp = ItemFactory.makeGrappleHook(9552, 1, 1.0, false, "cable", 30)
        local heavyPack = ItemFactory.makePack(9553, 1, 1.0, false, "jetpack", 30)
        local baseArm = ItemFactory.makeArmor(9554, 1, 1.0, "medium", 5)
        heavyWpn.mass = 45.0
        heavyGrp.mass = 25.0
        heavyPack.mass = 35.0

        local arFighter = CreatureMod.GearedCreature.new({
            x = 0, y = 0, level = state.level or 1, baseMass = Constants.MASS_BASE, armor = baseArm,
        })
        arFighter:recalculateStats(nil, baseArm, 0, 0)
        local baseMassOnly = arFighter.mass
        local baseSpeed = arFighter.speed
        local baseAR = arFighter.armorRating
        assert(math.abs(arFighter.nakedPlusArmorMass - (Constants.MASS_BASE + baseArm.mass)) < 1e-6,
            "nakedPlusArmorMass must equal baseMass + equippedArmorMass")
        assert(math.abs(arFighter.nonArmorEquipmentMass) < 1e-9,
            "Unarmed fighter without grapple/pack must have 0 nonArmorEquipmentMass")

        -- Equip heavy weapon + grapple + pack + backpack -> physics mass rises & speed drops, AR stays 100% identical!
        arFighter.weapon = heavyWpn
        arFighter.grapple = heavyGrp
        arFighter.pack = heavyPack
        arFighter:recalculateStats(heavyWpn, baseArm, 40.0, 0)
        local expectedNonArmor = heavyWpn.mass + heavyGrp.mass + heavyPack.mass
        assert(math.abs(arFighter.nonArmorEquipmentMass - expectedNonArmor) < 1e-6,
            "nonArmorEquipmentMass must sum equipped weapon + grapple + pack masses")
        assert(math.abs(arFighter.backpackMass - 40.0) < 1e-6,
            "backpackMass must track cargo mass separately from equipped gear")
        assert(math.abs(arFighter.mass - (baseMassOnly + expectedNonArmor + 40.0)) < 1e-6,
            "totalPhysicsMass (self.mass) must equal nakedPlusArmorMass + nonArmorEquipmentMass + backpackMass")
        assert(arFighter.speed < baseSpeed,
            "Non-armor equipment + backpack mass must slow movement speed")
        assert(math.abs(arFighter.nakedPlusArmorMass - (Constants.MASS_BASE + baseArm.mass)) < 1e-6,
            "Non-armor equipment MUST NOT inflate nakedPlusArmorMass")
        assert(math.abs(arFighter.armorMassForAR - arFighter.nakedPlusArmorMass) < 1e-9,
            "armorMassForAR alias must match nakedPlusArmorMass")
        assert(math.abs(arFighter.armorRating - baseAR) < 1e-9,
            "Non-armor equipment + backpack mass MUST NOT inflate Armor Rating")

        -- Verify PlayerStats.recalculate also includes weapon + grapple + pack in physics mass without inflating AR
        local sv = { state.weaponSlots, state.equipped.armor, state.equipped.grapple, state.equipped.pack, state.backpack, state.stims }
        state.weaponSlots = { heavyWpn }
        player.activeSlot = 1
        state.equipped.armor = baseArm
        state.equipped.grapple = heavyGrp
        state.equipped.pack = heavyPack
        state.backpack = {}
        state.stims = 0
        PlayerStats.recalculate(state, player)
        assert(math.abs(player.nakedPlusArmorMass - (Constants.MASS_BASE + baseArm.mass)) < 1e-6,
            "Player nakedPlusArmorMass must exclude weapon, grapple, and pack")
        assert(math.abs(player.nonArmorEquipmentMass - expectedNonArmor) < 1e-6,
            "Player nonArmorEquipmentMass must include weapon + grapple + pack")
        assert(math.abs(player.backpackMass) < 1e-9,
            "Player backpackMass must remain 0 when backpack is empty even with pack & grapple equipped")
        assert(math.abs(player.mass - (Constants.MASS_BASE + baseArm.mass + expectedNonArmor)) < 1e-6,
            "Player totalPhysicsMass must include naked + armor + weapon + grapple + pack")
        assert(math.abs(player.armorRating - baseAR) < 1e-9,
            "Player AR must match identical-armor fighter with zero non-armor gear")
        state.weaponSlots, state.equipped.armor, state.equipped.grapple, state.equipped.pack, state.backpack, state.stims = sv[1], sv[2], sv[3], sv[4], sv[5], sv[6]
        PlayerStats.recalculate(state, player)
    end

    -- 56. v0.25.5 Audit Regression: Weapon Mass Scaling (non-squared), Guard Pen/Inelastic Split, AI Glider MASS_BASE
    do
        -- 56a. Weapon mass scales strictly as 2^(level/10), NEVER squared 2^(level/5)
        local wLv1 = ItemFactory.makeWeapon(9601, 1, 1.0, false, "ranged", "gun", 1, 3.0)
        local wLv11 = ItemFactory.makeWeapon(9601, 1, 1.0, false, "ranged", "gun", 11, 3.0)
        local massRatio = wLv11.mass / math.max(1e-9, wLv1.mass)
        assert(math.abs(massRatio - 2.0) < 1e-4,
            "Deterministic Lv.11 vs Lv.1 weapon mass must scale by exactly 2.0x (not 4.0x squared), got " .. tostring(massRatio))

        -- 56b. AI Glider produces full MASS_BASE-scaled aerodynamic lift force matching Player Glider
        local AIController = require("src.entities.ai_controller")
        local glideBot = CreatureMod.GearedCreature.new({
            x = 200, y = 200, vx = 120, vy = 320, baseMass = Constants.MASS_BASE,
            pack = { sub = "glider", liftCoeff = Constants.GLIDER_LIFT_COEFF, dragCoeff = Constants.GLIDER_INDUCED_DRAG_COEFF },
        })
        glideBot:recalculateStats()
        glideBot.onGround = false
        glideBot.fx, glideBot.fy = 0, 0
        AIController.updateTraversalPack(testHub, glideBot, { wantClimb = false }, 0.016)
        assert(glideBot.gliding and glideBot.fy < -5000,
            "AI Glider must generate MASS_BASE-scaled upward lift force (not 100x under-scaled)")

        -- 56c. Guard damage routes through inelastic mass-ratio split & guard weapon fires with full base+bonus Penetration
        local GuardAI = require("src.entities.guard_ai")
        local guardWpn = ItemFactory.makeWeapon(9602, 1, 1.0, false, "ranged", "gun", 1, 3.0)
        local testGuard = CreatureMod.GearedCreature.new({
            x = 200, y = 200, level = 1, baseMass = Constants.MASS_BASE, weapon = guardWpn,
        })
        testGuard:recalculateStats(guardWpn, nil)
        testGuard.hp = testGuard.maxHP
        testGuard.vx, testGuard.vy = 0, 0
        local gCtx = { world = testHub, projectiles = {}, particles = {}, texts = {}, fx = {}, guards = { testGuard }, enemies = {} }
        GuardAI.damageGuard(gCtx, testGuard, 40, 200, 0, nil, Constants.PENETRATION_BASE, 20)
        assert(testGuard.vx > 0 and testGuard.hp < testGuard.maxHP,
            "GuardAI.damageGuard must apply unified inelastic damage + knockback")
    end

    runV256AuditTests(state, player, testHub)
    runV23Tests(testHub, testPlanet)
    runV231Tests(testHub)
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
