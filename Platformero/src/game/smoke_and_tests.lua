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
        assert(Tiles.getGrappleMode(Tiles.ID.ROCK) == "bite", "Solid tiles must support bite mode when grapple claw opens")
        assert(Tiles.getGrappleMode(Tiles.ID.BOUNCY_WALL) == "bounce", "Bouncy Wall must always bounce physical grapple hook")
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

    -- 33. v0.28.1 Physical Ballistic Grappling Hook (No Auto-Reel on Release; Hold *UP to Reel & Snag GRAPPLE_BG)
    do
        local gw = { W = 40, H = 40, TILE = Constants.TILE_SIZE, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40) }
        WorldGrid.setTile(gw, 14, 10, Tiles.ID.GRAPPLE_BG)
        local gState = GameState.new(42)
        local gPlayer = PlayerStats.newPlayer(gState)
        gPlayer.x = 10.5 * 32
        gPlayer.y = 10.5 * 32 + 34
        gPlayer.onGround = true
        -- Keep floor under player so gravity doesn't drop player away from GRAPPLE_BG during flight test
        for tx = 8, 16 do WorldGrid.setTile(gw, tx, 12, Tiles.ID.TURF) end
        local gCtx = { world = gw, enemies = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        -- Fire slightly upward so gravity arc threads cleanly through GRAPPLE_BG (tx=14, ty=10) while holding *HOOK
        local aimA = -0.10
        GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = aimA }, nil)
        for _ = 1, 10 do
            GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = aimA }, nil)
            Physics.step(gw, gPlayer, 0.016)
        end
        assert(gPlayer.grapple.state == "shooting" and gPlayer.tether and gPlayer.tether.hookBody and gPlayer.tether.hookBody.x > 14.5 * 32,
            "Physical grapple hook must fly past GRAPPLE_BG while holding *HOOK (got x=" .. tostring(gPlayer.tether and gPlayer.tether.hookBody and gPlayer.tether.hookBody.x) .. ")")
        -- Release *HOOK WITHOUT holding *UP -> claw opens, NO auto-reel!
        for _ = 1, 5 do
            GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, aimAngle = aimA }, nil)
            Physics.step(gw, gPlayer, 0.016)
        end
        assert(gPlayer.tether ~= nil and not gPlayer.tether.reelingHook and gPlayer.tether.clawOpen and gPlayer.grapple.state == "shooting",
            "Releasing *HOOK without *UP must open claw with NO auto-reel")
        assert(gPlayer.tether.hookBody.x > 14.5 * 32,
            "Hook must remain past GRAPPLE_BG until player holds *UP to reel it back")
        -- Hold *UP -> reels back and snags GRAPPLE_BG!
        for _ = 1, 35 do
            GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = true, aimAngle = aimA }, nil)
            Physics.step(gw, gPlayer, 0.016)
            if gPlayer.grapple.state == "latched" then break end
        end
        assert(gPlayer.grapple.state == "latched" and gPlayer.tether ~= nil and gPlayer.tether.hookBody.snagged,
            "Holding *UP after releasing *HOOK must reel back and snag onto GRAPPLE_BG")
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

    -- 38. v0.29.0 Full-Loot Physical Death (All items dropped, zero-value starter gear issued, no impound) + Pack in Vendor/Loot
    do
        local dState = GameState.new(602)
        dState.currentNodeKey = "1,0"
        dState.equipped.pack = ItemFactory.makePack(10, 2, 1.0, false, "jetpack", 2)
        local dPlayer = PlayerStats.newPlayer(dState)
        dPlayer.x = 320; dPlayer.y = 400
        local dCtx = { loot = {}, zoneTime = 12.5 }
        local dRep = PlayerDeath.handleDeath(dState, dPlayer, nil, nil, dCtx)
        assert(dState.impound == nil, "Legacy impound must be completely removed")
        assert(dState.equipped.pack == nil, "Non-loaner equipped.pack must be dropped on death")
        local foundPackDrop = false
        for _, drop in ipairs(dCtx.loot) do
            if drop.payload and drop.payload.kind == "item" and drop.payload.item and drop.payload.item.slotType == "pack" then
                foundPackDrop = true
                assert(drop.spawnedAt == 12.5, "Dropped loot must stamp spawnedAt for future timeout policy")
            end
        end
        assert(foundPackDrop and dRep.droppedCount >= 4, "All equipped/backpack items must drop physically into ctx.loot")
        assert(dState.weaponSlots[1] ~= nil and dState.weaponSlots[1].isStarter == true and dState.weaponSlots[1].value == 0,
            "Death must auto-equip zero-value physical starter gear")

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

    -- 42. v0.28.2 Build-Time Toggleable Tutorial Playground, Climbable Walls & Deterministic Baseline Loadout
    do
        local BuildFlags = require("src.config.build_flags")
        local Formulas = require("src.config.formulas")
        local Session = require("src.game.session")
        local savedFlag = BuildFlags.ENABLE_TEST_ARENA

        BuildFlags.ENABLE_TEST_ARENA = false
        local blockedSess = Session.new(nil)
        assert(blockedSess:enterTestArena() == false, "enterTestArena must refuse entry when BuildFlags.ENABLE_TEST_ARENA is false")

        BuildFlags.ENABLE_TEST_ARENA = true
        local arenaSess = Session.new(nil)
        assert(arenaSess:enterTestArena() == true and arenaSess.isTestArena == true, "enterTestArena must load Tutorial Playground when flag is true")
        local aw = arenaSess.ctx.world
        assert(aw.isTestArena == true, "Tutorial Playground world must be marked isTestArena")
        assert(#(aw.floatingPlatforms or {}) >= 4, "Tutorial Playground must include floating platforms")
        assert(#(aw.signs or {}) >= 8, "Tutorial Playground must include labeled tutorial zone plaques")
        assert(arenaSess.state.equipped.pack and arenaSess.state.equipped.pack.sub == "jetpack", "Tutorial Playground must equip Jetpack by default")
        assert(arenaSess.state.backpack[1] and arenaSess.state.backpack[1].item.sub == "glider", "Tutorial Playground must place Glider in backpack for instant swap")

        -- Verify both weapon slots are unlocked with crisp baseline stats (never slow broken rolls)
        assert(arenaSess.state.maxWeaponSlots == 2, "Tutorial Playground must unlock both Gun (slot 1) and Laser (slot 2)")
        local gun = arenaSess.state.weaponSlots[1]
        local laser = arenaSess.state.weaponSlots[2]
        assert(gun and gun.sub == "gun" and gun.rate == 1.0, "Tutorial Gun must use baseline 1.0s rate")
        assert(laser and (laser.sub == "plasma" or laser.sub == "laser") and laser.rate == 1.0, "Tutorial Plasma Blaster must use baseline 1.0s rate")
        arenaSess.player.onGround = true
        local brace = PlayerCombat.computeGroundBraceImpulse(arenaSess.player)
        local gunV0 = Formulas.solveShotRecoilAndSpeed(gun.energy * Constants.JOULES_PER_CHARGE, gun.projMass, arenaSess.player.mass, 0, true, brace)
        local laserV0 = Formulas.solveShotRecoilAndSpeed(laser.energy * Constants.JOULES_PER_CHARGE, laser.projMass, arenaSess.player.mass, 0, true, brace)
        assert(gunV0 >= 1200 and laserV0 >= 1200, "Tutorial weapons must launch at baseline speed >= 1200 px/s (got gun=" .. string.format("%.0f", gunV0) .. ", laser=" .. string.format("%.0f", laserV0) .. ")")
        assert(PlayerStats.requestWeaponSwap(arenaSess.state, arenaSess.player, 2, nil) == true, "Player must be able to swap to slot 2 Laser in Tutorial Playground")
        assert(arenaSess.state.equipped.grapple and arenaSess.state.equipped.grapple.range >= 280, "Tutorial grapple must use baseline >= 280px cable length")

        -- Verify Zone 2 climbable walls course (4-tile ROCK, 6-tile ROCK tower, 8-tile RUIN cliff + ceiling arch)
        assert(WorldGrid.getTile(aw, 45, 44) == Tiles.ID.ROCK and WorldGrid.getTile(aw, 45, 47) == Tiles.ID.ROCK, "Zone 2 Wall A (4-tile ROCK) must be solid")
        assert(WorldGrid.getTile(aw, 52, 42) == Tiles.ID.ROCK and WorldGrid.getTile(aw, 53, 42) == Tiles.ID.ROCK, "Zone 2 Wall B (6-tile ROCK tower) must be solid")
        assert(WorldGrid.getTile(aw, 61, 40) == Tiles.ID.RUIN and WorldGrid.getTile(aw, 62, 40) == Tiles.ID.RUIN, "Zone 2 Wall C (8-tile RUIN cliff) must be solid")
        assert(WorldGrid.getTile(aw, 60, 36) == Tiles.ID.ROCK and WorldGrid.getTile(aw, 63, 36) == Tiles.ID.ROCK, "Zone 2 ceiling arch must be solid for overhead bite/swing")

        -- Verify zero-penalty death respawn in Tutorial Playground (no loot drop, keeps pack/weapons)
        local rep = PlayerDeath.handleDeath(arenaSess.state, arenaSess.player, arenaSess.ctx.onDeath, nil, arenaSess.ctx)
        assert(rep.isTestArena == true and arenaSess.state.equipped.pack ~= nil and (rep.droppedCount or 0) == 0,
            "Death in Tutorial Playground must respawn with zero loot drop or gear loss")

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
        for _ = 1, 160 do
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

        -- 49b. Grapple-equipped Guard lobs weighted physical hook onto overhead ledge & reels upward
        local grGuard = CreatureMod.GearedCreature.new({
            x = 12 * 32, y = 20 * 32, vx = 0, vy = 0, w = 24, h = 52,
            faction = Factions.ID.CORPORATE, baseHP = 400, baseMass = 100,
        })
        grGuard:recalculateStats(); grGuard.onGround = true; grGuard.facing = 1
        grGuard.grapple = ItemFactory.makeGrappleHook(502, 1, 1.0, false, "cable", 5, 4.0)
        local climbCmd = AIController.newCommand()
        climbCmd.wantClimb = true; climbCmd.climbTargetX = 16 * 32; climbCmd.climbTargetY = 13.5 * 32
        AIController.updateGrapple(gw, grGuard, climbCmd, 0.02)
        assert(grGuard.tether ~= nil and grGuard.tether.hookBody ~= nil and grGuard.tether.reelSpeed > 0,
            "Grapple-equipped AI must launch real weighted hook tether to climb toward high targets")
        for _ = 1, 45 do
            AIController.updateGrapple(gw, grGuard, climbCmd, 0.02)
            Physics.step(gw, grGuard, 0.02)
            if grGuard.tether and grGuard.tether.hookBody and grGuard.tether.hookBody.snagged then break end
        end
        assert(grGuard.tether and grGuard.tether.hookBody and grGuard.tether.hookBody.snagged,
            "AI weighted hook must arc onto overhead ledge and snag physically")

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
        assert(layout.totalParams == 14596, "Universal 120->44(RMSNorm)->GRU32+Skip->12 network must have exact 14596 parameters, got " .. tostring(layout.totalParams))
        assert(#NNSensors.INPUT_CHANNELS == 120 and #NNSensors.OUTPUT_CHANNELS == 12,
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
            tags = { canFly = true, canJump = false }, gravityScale = 1.0, baseMass = 70, baseHP = 80, baseJumpSpeed = 0,
        })
        flyBot.flying = true; flyBot:recalculateStats()
        flyBot.maxFuel = Constants.FLY_FUEL_MAX; flyBot.fuel = Constants.FLY_FUEL_MAX
        AIController.executeFlying(vWorld, flyBot, cmd, 0.05, 1.0)
        assert(flyBot.vx > 0 and flyBot.vy < 0 and flyBot.fuel < flyBot.maxFuel,
            "executeFlying must thrust Probe in both X and Y under full gravity while burning fuel")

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

        local _ckOk, _ckErr = pcall(function()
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

        -- Exact Function-Preserving Net2Net Patch Migration into an expanded future schema (136 -> 56 -> GRU40 -> 15)
        local oldW, oldL = NNEngine.newWeights(9001)
        local newL = NNEngine.buildLayoutFor(136, 56, 40, 15)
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

            -- Tutorial Playground Zone 8 enemies must clear x=176 divider curb and retaliate when shot from Zone 7
            local savedNN = NNTrainer.campaignEnabled
            NNTrainer.campaignEnabled = false
            local taWorld = TestArenaGenerator.generate(nil)
            local taEnemies = EnemySpawner.populatePlanet(taWorld, taWorld.node)
            local taPlayer = PlayerStats.newPlayer(eState)
            taPlayer.x, taPlayer.y = 163 * 32, 48 * 32
            for _, en in ipairs(taEnemies) do if en.brain then en.brain:notifyDamagedBy(taPlayer) end end
            local taCtx = { world = taWorld, enemies = taEnemies, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            for _ = 1, 120 do CreatureAI.updateAll(taCtx, eState, taPlayer, 1 / 30, nil) end
            local anyCrossed = false
            for _, en in ipairs(taEnemies) do
                if not en.isTargetDummy and en.x < 176 * 32 then anyCrossed = true end
            end
            assert(anyCrossed and #taCtx.projectiles >= 1,
                "Tutorial Playground Zone 8 enemies must cross x=176 divider curb and shoot back when engaged from Zone 7")
            NNTrainer.campaignEnabled = savedNN
        end

        -- 52j. v0.27.2 Codebase Sweep: Bounded noWrap WorldGrid & NavGraph, Guard Energy Legality/Parity, Seam Muzzle Wrap & Variable Gravity
        do
            local Factions = require("src.config.factions")
            local AIBrain = require("src.entities.ai_brain")
            local EnemySpawner = require("src.entities.enemy_spawner")
            local NavGraph = require("src.world.nav_graph")
            local CreatureMod = require("src.entities.creature")
            local CreatureAI = require("src.entities.creature_ai")
            local GuardAI = require("src.entities.guard_ai")

            -- (1) Bounded noWrap WorldGrid out-of-bounds safety
            local bw = {
                W = 20, H = 20, TILE = Constants.TILE_SIZE, noWrap = true,
                tiles = WorldGrid.newByteGrid(20, 20),
                bg = WorldGrid.newByteGrid(20, 20),
            }
            WorldGrid.setTile(bw, 19, 10, Tiles.ID.EMPTY)
            WorldGrid.setTile(bw, 0, 10, Tiles.ID.EMPTY)
            assert(WorldGrid.getTile(bw, -1, 10) == Tiles.ID.ROCK, "noWrap getTile(-1, y) must return ROCK boundary")
            assert(WorldGrid.getTile(bw, 20, 10) == Tiles.ID.ROCK, "noWrap getTile(W, y) must return ROCK boundary")
            assert(WorldGrid.getBackground(bw, -1, 10) == 0 and WorldGrid.getBackground(bw, 20, 10) == 0,
                "noWrap getBackground out-of-bounds must return 0")
            WorldGrid.setTile(bw, -1, 10, Tiles.ID.HAZARD)
            assert(WorldGrid.getTile(bw, 19, 10) == Tiles.ID.EMPTY, "noWrap setTile(-1, y) must NOT wrap into x=19")

            -- (2) Bounded noWrap NavGraph must NOT link left edge to right edge across opposite walls
            local nw = {
                W = 58, H = 36, TILE = Constants.TILE_SIZE, noWrap = true,
                tiles = WorldGrid.newByteGrid(58, 36),
                bg = WorldGrid.newByteGrid(58, 36),
                floatingPlatforms = {},
            }
            for tx = 2, 6 do WorldGrid.setTile(nw, tx, 20, Tiles.ID.METAL) end
            for tx = 51, 55 do WorldGrid.setTile(nw, tx, 20, Tiles.ID.METAL) end
            local ng = NavGraph.build(nw)
            local leftNode = NavGraph.findNearestNode(ng, 4 * 32, 20 * 32)
            local rightNode = NavGraph.findNearestNode(ng, 53 * 32, 20 * 32)
            assert(leftNode and rightNode and leftNode.id ~= rightNode.id, "noWrap NavGraph must find distinct edge platforms")
            assert(#leftNode.edges == 0 and #rightNode.edges == 0, "noWrap NavGraph must NOT wrap edges between opposite arena walls")
            -- Add interior stepping stones and verify real multi-hop path works
            for tx = 11, 15 do WorldGrid.setTile(nw, tx, 20, Tiles.ID.METAL) end
            for tx = 20, 24 do WorldGrid.setTile(nw, tx, 20, Tiles.ID.METAL) end
            local ng2 = NavGraph.build(nw)
            local path2 = NavGraph.findPath(ng2, 4 * 32, 20 * 32, 22 * 32, 20 * 32, { canJump = true, canDrop = true })
            assert(path2 and #path2.edges >= 2, "noWrap NavGraph must still path across valid interior hops")

            -- (3) High-level Landing Guards always spawn with affordable weapon.energy <= maxEnergy * 0.90
            local gw = {
                W = 320, H = 144, TILE = Constants.TILE_SIZE,
                portals = { { id = "surf_1", x = 1600, y = 1000 } },
                tiles = WorldGrid.newByteGrid(320, 144),
                bg = WorldGrid.newByteGrid(320, 144),
            }
            for s = 1, 25 do
                local hiGuards = EnemySpawner.spawnLandingGuards(gw, { x = 300, y = 400, planetSeed = 5000 + s * 13 })
                for _, g in ipairs(hiGuards) do
                    assert(g.weapon and (g.weapon.continuous or (g.weapon.energy or 0) <= g.maxEnergy * 0.90),
                        "High-level Guard must never spawn with unfireable weapon energy > 90% maxEnergy")
                end
            end

            -- (4) Planet seam muzzleX wrapping + GuardAI multi-pellet/pierce + variable 0.5G world gravity parity
            local savedNN2 = NNTrainer.campaignEnabled
            NNTrainer.campaignEnabled = false
            local seamW = {
                W = 320, H = 40, TILE = Constants.TILE_SIZE, gravity = 570,
                tiles = WorldGrid.newByteGrid(320, 40),
                bg = WorldGrid.newByteGrid(320, 40),
                floatingPlatforms = {},
            }
            for tx = 0, seamW.W - 1 do WorldGrid.setTile(seamW, tx, 24, Tiles.ID.TURF) end
            local swState = GameState.new(272)
            local swPlayer = PlayerStats.newPlayer(swState)
            swPlayer.x, swPlayer.y = 4, 24 * 32
            swPlayer.energy = swPlayer.maxEnergy
            swPlayer.onGround = true
            local gun = ItemFactory.makeWeapon(9701, 1, 1.0, false, "ranged", "gun", 1, 3.0)
            gun.pellets = 3
            gun.pierce = true
            gun.gravityScale = 1.0
            local swCtx = { world = seamW, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            PlayerCombat.firePrimary(swCtx, swState, swPlayer, gun, math.pi, nil, nil, false)
            assert(#swCtx.projectiles == 3, "PlayerCombat multi-pellet gun must spawn 3 pellets")
            assert(swCtx.projectiles[1].x >= 0 and swCtx.projectiles[1].x < seamW.W * 32,
                "PlayerCombat muzzleX near planet seam must wrap into [0, W*32), got " .. tostring(swCtx.projectiles[1].x))
            assert(math.abs(swCtx.projectiles[1].grav - 570) < 1e-6,
                "PlayerCombat ballistic projectile must respect world.gravity (570)")

            -- GuardAI multi-pellet, pierce, and world.gravity parity
            local pg = CreatureMod.GearedCreature.new({
                x = 400, y = 24 * 32, w = 24, h = 52, standingHeight = 52,
                tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                level = 5, stats = { vit = 2, str = 1, bat = 4, acc = 0 },
                weapon = gun, faction = Factions.ID.CORPORATE, brain = AIBrain.new("guard"),
            })
            pg:recalculateStats(gun, nil)
            pg.hp = pg.maxHP; pg.energy = pg.maxEnergy; pg.onGround = true; pg.isGuard = true
            pg.postX, pg.postY = 400, 24 * 32; pg.leashPost = { x = 400, y = 24 * 32, range = 420 }
            local foe = CreatureMod.GearedCreature.new({
                x = 640, y = 24 * 32, w = 24, h = 52, standingHeight = 52,
                tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                level = 1, baseHP = 100, baseMass = 100, weapon = gun,
                faction = Factions.ID.HOSTILE, brain = AIBrain.new("raider"),
            })
            foe:recalculateStats(gun, nil)
            foe.hp = foe.maxHP; foe.energy = foe.maxEnergy; foe.onGround = true
            foe.kind = "raider"; foe.aiBehavior = "ranged_kite"; foe.baseShootCd = 1.0
            foe.animTime = 0; foe.hitFlash = 0; foe.slowTimer = 0
            local gCtx2 = { world = seamW, enemies = { foe }, guards = { pg }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            local guardSaw3, guardSawPierce, enemySawPierce = false, false, false
            for _ = 1, 90 do
                GuardAI.updateAll(gCtx2, 1 / 30, nil)
                CreatureAI.updateAll(gCtx2, swState, swPlayer, 1 / 30, nil)
                local guardCount = 0
                for _, pr in ipairs(gCtx2.projectiles) do
                    if pr.grav then assert(math.abs(pr.grav - 570) < 1e-6, "Guard/Enemy ballistic grav must match world.gravity (570)") end
                    if pr.fromGuard then
                        guardCount = guardCount + 1
                        if pr.pierce then guardSawPierce = true end
                    elseif pr.owner == foe and pr.pierce then
                        enemySawPierce = true
                    end
                end
                if guardCount >= 3 then guardSaw3 = true end
            end
            assert(guardSaw3 and guardSawPierce, "GuardAI must fire multi-pellet piercing weapons matching weapon.pellets and weapon.pierce")
            assert(enemySawPierce, "CreatureAI must forward weapon.pierce on enemy projectiles")
            NNTrainer.campaignEnabled = savedNN2
        end

        -- 52k. v0.28.1 Physical Ballistic Grappling Hook 3-Button Controls (*HOOK, *UP, *DOWN), Bounce/Bite & Tall-Wall Climb
        do
            local Factions = require("src.config.factions")
            local AIController = require("src.entities.ai_controller")

            -- (1) Weighted ballistic hook arc, Newton's 3rd Law recoil, NO auto-reel at maxLength, manual *UP stow
            local airW = { W = 60, H = 40, TILE = Constants.TILE_SIZE, noWrap = true, tiles = WorldGrid.newByteGrid(60, 40), bg = WorldGrid.newByteGrid(60, 40), floatingPlatforms = {} }
            local aState = GameState.new(280)
            local aPlayer = PlayerStats.newPlayer(aState)
            aPlayer.x, aPlayer.y, aPlayer.vx, aPlayer.vy, aPlayer.onGround = 10 * 32, 15 * 32, 0, 0, false
            local hookItem = ItemFactory.makeGrappleHook(9801, 1, 1.0, false, "tether", 1, 3.5)
            aState.equipped.grapple = hookItem
            assert(hookItem.hookMass and hookItem.hookMass > 0, "Grapple hook item must carry positive hookMass")
            local aCtx = { world = airW, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            GrapplingHook.update(aCtx, aState, aPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = 0 }, nil)
            assert(aPlayer.tether and aPlayer.tether.hookBody and aPlayer.tether.hookBody.mass == hookItem.hookMass,
                "Launched tether must spawn persistent weighted hookBody")
            assert(aPlayer.vx < 0, "Launching a weighted hook horizontally in mid-air must impart opposite Newton's 3rd Law recoil")
            local startHookY = aPlayer.tether.hookBody.y
            for _ = 1, 12 do
                GrapplingHook.update(aCtx, aState, aPlayer, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = 0 }, nil)
                Physics.step(airW, aPlayer, 0.016, { gravityOverride = 0 }) -- player suspended so hook arc is isolated
            end
            assert(aPlayer.tether and aPlayer.tether.hookBody.y > startHookY + 20,
                "Weighted grappling hook projectile must arc downward under world gravity")
            -- Release *HOOK with NO *UP -> hook reaches maxLength and hangs taut with ZERO auto-reel!
            for _ = 1, 50 do
                GrapplingHook.update(aCtx, aState, aPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, aimAngle = 0 }, nil)
                Physics.step(airW, aPlayer, 0.016, { gravityOverride = 0 })
            end
            assert(aPlayer.tether ~= nil and not aPlayer.tether.reelingHook and aPlayer.grapple.state == "shooting",
                "Open-claw hook reaching maxLength with no *UP must NEVER auto-reel or disappear")
            local airLen = Physics.computeRopeLength(aPlayer, aPlayer.tether, airW)
            assert(airLen <= hookItem.range + 4,
                "Unhooked taut hook must stay constrained at maxLength (got " .. string.format("%.1f", airLen) .. " > " .. tostring(hookItem.range) .. ")")
            -- *DOWN while UNHOOKED must NOT extend or alter rope state
            local preDownLen = aPlayer.tether.length
            GrapplingHook.update(aCtx, aState, aPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, down = true, aimAngle = 0 }, nil)
            Physics.step(airW, aPlayer, 0.016, { gravityOverride = 0 })
            assert(aPlayer.tether and aPlayer.tether.length <= preDownLen + 1.0,
                "*DOWN must do nothing while hook is unhooked")
            -- Release *UP mid-haul stops hauling immediately, then holding *UP reels cleanly back to idle
            for _ = 1, 5 do
                GrapplingHook.update(aCtx, aState, aPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = true, aimAngle = 0 }, nil)
                Physics.step(airW, aPlayer, 0.016, { gravityOverride = 0 })
            end
            assert(aPlayer.grapple.state == "retracting", "Holding *UP on unhooked hook must enter reeling state")
            GrapplingHook.update(aCtx, aState, aPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, aimAngle = 0 }, nil)
            assert(aPlayer.tether and not aPlayer.tether.reelingHook and aPlayer.grapple.state == "shooting",
                "Releasing *UP mid-haul must stop reeling immediately")
            for _ = 1, 60 do
                GrapplingHook.update(aCtx, aState, aPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = true, aimAngle = 0 }, nil)
                Physics.step(airW, aPlayer, 0.016, { gravityOverride = 0 })
                if aPlayer.grapple.state == "idle" then break end
            end
            assert(aPlayer.grapple.state == "idle" and aPlayer.tether == nil,
                "Holding *UP on open-air hook must reel back and stow cleanly to idle")

            -- (2) Hold *HOOK (clawOpen=false): flat vertical wall & flat ceiling BOUNCE, never bite, never disappear!
            local boxW = { W = 40, H = 40, TILE = Constants.TILE_SIZE, noWrap = true, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40), floatingPlatforms = {} }
            for tx = 4, 30 do WorldGrid.setTile(boxW, tx, 24, Tiles.ID.TURF) end
            for ty = 10, 23 do WorldGrid.setTile(boxW, 14, ty, Tiles.ID.ROCK) end
            for tx = 4, 20 do WorldGrid.setTile(boxW, tx, 14, Tiles.ID.ROCK) end
            local bState = GameState.new(281)
            bState.equipped.grapple = ItemFactory.makeGrappleHook(9802, 1, 1.0, false, "tether", 1, 3.5)
            local bPlayer = PlayerStats.newPlayer(bState)
            bPlayer.x, bPlayer.y, bPlayer.onGround = 10 * 32, 24 * 32, true
            local bCtx = { world = boxW, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = 0 }, nil)
            local wallBounced = false
            for _ = 1, 20 do
                GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = 0 }, nil)
                Physics.step(boxW, bPlayer, 0.016)
                local hb = bPlayer.tether and bPlayer.tether.hookBody
                if hb and hb.hitWall and hb.vx < 0 then wallBounced = true; break end
            end
            assert(wallBounced and bPlayer.tether ~= nil and not bPlayer.tether.hookBody.snagged,
                "HOLDING *HOOK hitting a flat vertical ROCK wall must bounce back without disappearing or biting")
            GrapplingHook.reset(bPlayer); bPlayer.grapple.cooldown = 0
            -- Shoot straight up into flat solid ceiling while HOLDING -> bounces!
            bPlayer.x, bPlayer.y, bPlayer.vx, bPlayer.vy, bPlayer.onGround = 9 * 32, 24 * 32, 0, 0, true
            GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
            local ceilBounced = false
            for _ = 1, 40 do
                GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(boxW, bPlayer, 0.016)
                local hb = bPlayer.tether and bPlayer.tether.hookBody
                if hb and hb.y > 14 * 32 + 32 and hb.vy > 0 then ceilBounced = true; break end
            end
            assert(ceilBounced and bPlayer.tether ~= nil and not bPlayer.tether.hookBody.snagged,
                "HOLDING *HOOK hitting a flat solid ceiling must bounce down without biting or vanishing")

            -- (2b) RELEASE *HOOK (tap for bite!): bites ON IMPACT (no *UP needed), then *UP reels in & *DOWN extends up to maxLength!
            GrapplingHook.reset(bPlayer); bPlayer.grapple.cooldown = 0
            bPlayer.x, bPlayer.y, bPlayer.vx, bPlayer.vy, bPlayer.onGround = 9 * 32, 24 * 32, 0, 0, true
            GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
            for _ = 1, 35 do
                GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(boxW, bPlayer, 0.016)
                if GrapplingHook.isLatched(bPlayer) then break end
            end
            assert(GrapplingHook.isLatched(bPlayer) and bPlayer.tether.hookBody.snagKind == "bite",
                "RELEASING *HOOK mid-flight toward a solid ceiling must BITE ON IMPACT")
            -- While hooked: *UP shortens rope, *DOWN extends rope back toward maxLength!
            local lenOnLatch = bPlayer.tether.length
            for _ = 1, 15 do
                GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = true, down = false, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(boxW, bPlayer, 0.016)
            end
            local lenAfterUp = bPlayer.tether.length
            assert(lenAfterUp < lenOnLatch - 10, "Holding *UP while hooked must shorten rope")
            for _ = 1, 20 do
                GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, down = true, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(boxW, bPlayer, 0.016)
            end
            local lenAfterDown = bPlayer.tether.length
            assert(lenAfterDown > lenAfterUp + 10 and lenAfterDown <= bPlayer.tether.maxLength + 0.01,
                "Holding *DOWN while hooked must extend rope up to maxLength")
            -- BOUNCY_WALL must STILL bounce even when claw is OPEN (released)!
            for tx = 4, 20 do WorldGrid.setTile(boxW, tx, 14, Tiles.ID.BOUNCY_WALL) end
            GrapplingHook.reset(bPlayer); bPlayer.grapple.cooldown = 0
            bPlayer.x, bPlayer.y, bPlayer.vx, bPlayer.vy, bPlayer.onGround = 9 * 32, 24 * 32, 0, 0, true
            GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
            local bouncyDeflected = false
            for _ = 1, 40 do
                GrapplingHook.update(bCtx, bState, bPlayer, 0.016, { grapplePressed = false, grappleDown = false, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(boxW, bPlayer, 0.016)
                local hb = bPlayer.tether and bPlayer.tether.hookBody
                if hb and hb.vy > 0 and not hb.snagged then bouncyDeflected = true; break end
            end
            assert(bouncyDeflected and not GrapplingHook.isLatched(bPlayer),
                "BOUNCY_WALL must always bounce the grapple hook even when claw is open")

            -- (3) Tall 5-tile (160px) wall climb via corner-wrapping rope (PLAYER)
            local wallW = { W = 40, H = 40, TILE = Constants.TILE_SIZE, noWrap = true, tiles = WorldGrid.newByteGrid(40, 40), bg = WorldGrid.newByteGrid(40, 40), floatingPlatforms = {} }
            for tx = 4, 30 do WorldGrid.setTile(wallW, tx, 24, Tiles.ID.TURF) end
            for ty = 19, 23 do WorldGrid.setTile(wallW, 14, ty, Tiles.ID.ROCK) end -- 160px tall wall (> 2x jump height!)
            local wState = GameState.new(282)
            wState.equipped.grapple = ItemFactory.makeGrappleHook(9803, 1, 1.0, false, "tether", 1, 3.8)
            local wPlayer = PlayerStats.newPlayer(wState)
            wPlayer.x, wPlayer.y, wPlayer.vx, wPlayer.vy, wPlayer.onGround = 11.5 * 32, 24 * 32, 0, 0, true
            local wCtx = { world = wallW, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            local lobAngle = -1.10 -- steep arc up and over the 160px wall
            GrapplingHook.update(wCtx, wState, wPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = lobAngle }, nil)
            local sawPivot = false
            for _ = 1, 45 do
                GrapplingHook.update(wCtx, wState, wPlayer, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = lobAngle }, nil)
                Physics.step(wallW, wPlayer, 0.016)
                local t = wPlayer.tether
                if t and t.pivots and #t.pivots >= 1 then sawPivot = true end
                if t and t.hookBody and t.hookBody.x > 14.5 * 32 and t.hookBody.y >= 19 * 32 then break end
            end
            assert(wPlayer.tether and wPlayer.tether.hookBody.x > 14 * 32,
                "Player weighted hook must arc OVER the 160px wall without disappearing")
            -- Release [F] -> snag behind wall/on top -> reel UP (W) & push RIGHT (D) -> vault OVER with Space (jumpPressed while up=true)!
            for tick = 1, 120 do
                local holdingUp = true
                local spaceJump = (wPlayer.grapple.state == "latched" and wPlayer.y <= 20.5 * 32)
                GrapplingHook.update(wCtx, wState, wPlayer, 0.016, {
                    grapplePressed = false, grappleDown = false,
                    up = holdingUp, right = true, jumpPressed = spaceJump, aimAngle = lobAngle,
                }, nil)
                Physics.applyCreatureHorizontalMotor(wPlayer, 1, wPlayer.speed, 0.016)
                Physics.step(wallW, wPlayer, 0.016)
                if wPlayer.tether and wPlayer.tether.pivots and #wPlayer.tether.pivots >= 1 then sawPivot = true end
                if wPlayer.x > 15.0 * 32 and wPlayer.y <= 24 * 32 then break end
            end
            assert(sawPivot, "Rope draped over a 160px wall must wrap around its exposed top corner pivot")
            assert(wPlayer.x > 14.5 * 32 and wPlayer.y <= 24 * 32,
                "Player must climb UP and OVER the 160px wall using the weighted hook & rope (got x=" .. string.format("%.1f", wPlayer.x) .. ", y=" .. string.format("%.1f", wPlayer.y) .. ")")

            -- (4) Same 160px wall climb via corner-wrapping rope (AI HUMANOID)
            local aiBot = CreatureMod.GearedCreature.new({
                x = 11.5 * 32, y = 24 * 32, w = 24, h = 52, standingHeight = 52,
                tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                faction = Factions.ID.CORPORATE, baseHP = 200, baseMass = 100,
            })
            aiBot:recalculateStats(); aiBot.onGround = true; aiBot.facing = 1
            aiBot.grapple = ItemFactory.makeGrappleHook(9804, 1, 1.0, false, "tether", 1, 3.8)
            local aiCmd = AIController.newCommand()
            aiCmd.wantClimb = true; aiCmd.climbTargetX = 16.5 * 32; aiCmd.climbTargetY = 18.0 * 32
            aiCmd.moveDir = 1
            local aiMinY = aiBot.y
            for _ = 1, 140 do
                AIController.updateGrapple(wallW, aiBot, aiCmd, 0.016)
                Physics.applyCreatureHorizontalMotor(aiBot, 1, aiBot.speed, 0.016)
                Physics.step(wallW, aiBot, 0.016)
                if aiBot.y < aiMinY then aiMinY = aiBot.y end
                if aiBot.x > 14.6 * 32 then break end
            end
            assert(aiMinY <= 19.2 * 32 and aiBot.x > 14.5 * 32,
                "AI humanoid must lob weighted hook over 160px wall, wrap/snag corner, and climb OVER (minY=" .. string.format("%.1f", aiMinY) .. ", x=" .. string.format("%.1f", aiBot.x) .. ")")
        end

        -- 52l. v0.28.3 Six Bug Fixes: Platform Offset, Tap-Retract, Lift-Off, Guard Jetpack Throttle, High-Angle Bombardment & RMB Camera Look
        do
            local Factions = require("src.config.factions")
            local AIController = require("src.entities.ai_controller")
            local GuardAI = require("src.entities.guard_ai")
            local Session = require("src.game.session")

            -- (1) Grapple pins to exact off-center impact point on FloatingPlatform (never snaps to center)
            local fpW = { W = 60, H = 40, TILE = Constants.TILE_SIZE, noWrap = true, tiles = WorldGrid.newByteGrid(60, 40), bg = WorldGrid.newByteGrid(60, 40), floatingPlatforms = {} }
            local plat = FloatingPlatforms.new({ x = 20 * 32, y = 16 * 32, w = 128, h = 16, mass = 220 })
            fpW.floatingPlatforms[1] = plat
            local fState = GameState.new(2831)
            fState.equipped.grapple = ItemFactory.makeGrappleHook(9831, 1, 1.0, false, "tether", 3, 3.0)
            local fPlayer = PlayerStats.newPlayer(fState)
            fPlayer.x, fPlayer.y, fPlayer.vx, fPlayer.vy, fPlayer.onGround = 20 * 32 - 44, 22 * 32, 0, 0, false
            local fCtx = { world = fpW, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
            for _ = 1, 30 do
                GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = false, grappleDown = false, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(fpW, fPlayer, 0.016, { gravityOverride = 0 })
                if GrapplingHook.isLatched(fPlayer) then break end
            end
            assert(GrapplingHook.isLatched(fPlayer) and fPlayer.tether.targetBody == plat,
                "Open-claw hook hitting floating platform underside must latch onto it")
            assert(fPlayer.tether.targetOffsetX and fPlayer.tether.targetOffsetX < -20,
                "Floating platform latch must preserve exact off-center impact X (got " .. tostring(fPlayer.tether.targetOffsetX) .. ")")
            local ax1, ay1 = Physics.getTargetAttachPoint(fPlayer.tether, fpW)
            plat.x = plat.x + 12; plat.y = plat.y + 6
            local ax2, ay2 = Physics.getTargetAttachPoint(fPlayer.tether, fpW)
            assert(math.abs((ax2 - ax1) - 12) < 1e-3 and math.abs((ay2 - ay1) - 6) < 1e-3,
                "Floating platform attach point must move with the bobbing platform")

            -- (2) Tapping *HOOK while latched unhooks & retracts smoothly (never vanishes); tapping while unhooked also retracts cleanly
            fPlayer.vy = -180
            GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
            assert(fPlayer.grapple.state == "retracting" and fPlayer.tether ~= nil and fPlayer.tether.forceRetract == true and fPlayer.tether.targetBody == nil,
                "Tapping *HOOK while hooked must unhook and begin retracting instead of vanishing")
            assert(fPlayer.vy < -100, "Tapping *HOOK while hooked must preserve player upward velocity")
            for _ = 1, 50 do
                GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = false, grappleDown = false, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(fpW, fPlayer, 0.016, { gravityOverride = 0 })
                if fPlayer.grapple.state == "idle" then break end
            end
            assert(fPlayer.grapple.state == "idle" and fPlayer.tether == nil,
                "Force-retracted hook must reel back cleanly and stow to idle")
            -- Tap *HOOK while unhooked in mid-air -> retracts cleanly without re-biting
            fPlayer.grapple.cooldown = 0
            GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
            for _ = 1, 4 do
                GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(fpW, fPlayer, 0.016, { gravityOverride = 0 })
            end
            GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = true, grappleDown = false, aimAngle = -math.pi * 0.5 }, nil)
            assert(fPlayer.grapple.state == "retracting" and fPlayer.tether and fPlayer.tether.forceRetract == true,
                "Tapping *HOOK while unhooked must begin force-retracting immediately")
            for _ = 1, 50 do
                GrapplingHook.update(fCtx, fState, fPlayer, 0.016, { grapplePressed = false, grappleDown = false, aimAngle = -math.pi * 0.5 }, nil)
                Physics.step(fpW, fPlayer, 0.016, { gravityOverride = 0 })
                if fPlayer.grapple.state == "idle" then break end
            end
            assert(fPlayer.grapple.state == "idle" and fPlayer.tether == nil,
                "Unhooked tap-retract must stow cleanly to idle without re-biting platform")

            -- (3) Standing on a floating platform must NOT block upward grapple winch lift-off
            local liftW = { W = 60, H = 40, TILE = Constants.TILE_SIZE, noWrap = true, tiles = WorldGrid.newByteGrid(60, 40), bg = WorldGrid.newByteGrid(60, 40), floatingPlatforms = {} }
            local liftPlat = FloatingPlatforms.new({ x = 20 * 32, y = 20 * 32, w = 128, h = 16, mass = 220 })
            liftW.floatingPlatforms[1] = liftPlat
            WorldGrid.setTile(liftW, 20, 14, Tiles.ID.GRAPPLE_BG)
            local lState = GameState.new(2832)
            lState.equipped.grapple = ItemFactory.makeGrappleHook(9832, 1, 1.0, false, "tether", 3, 3.0)
            local lPlayer = PlayerStats.newPlayer(lState)
            lPlayer.x, lPlayer.y, lPlayer.vx, lPlayer.vy, lPlayer.onGround = 20 * 32, 20 * 32, 0, 0, true
            lPlayer.grapple.state = "latched"
            lPlayer.tether = {
                hookBody = { x = 20.5 * 32, y = 14.5 * 32, vx = 0, vy = 0, mass = 2.0, snagged = true, snagKind = "retract" },
                pivots = {}, anchorX = 20.5 * 32, anchorY = 14.5 * 32, offsetY = Constants.HUMANOID_STANDING_SHOULDER_Y,
                length = 160, minLength = Constants.GRAPPLE_MIN_ROPE_LENGTH, maxLength = 350,
                reelSpeed = 430, pullForce = 250000, tangentialForce = 0, damping = 0.1, isTaut = true,
            }
            local lCtx = { world = liftW, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            for _ = 1, 20 do
                GrapplingHook.update(lCtx, lState, lPlayer, 0.016, { up = true }, nil)
                Physics.step(liftW, lPlayer, 0.016)
                FloatingPlatforms.resolveBody(liftW, lPlayer, 0.016, false, false)
            end
            assert(lPlayer.y < liftPlat.y - 20 and lPlayer.vy < -50,
                "Reeling up while standing on a floating platform must lift player cleanly off (y=" .. string.format("%.1f", lPlayer.y) .. ", platY=" .. tostring(liftPlat.y) .. ", vy=" .. string.format("%.1f", lPlayer.vy) .. ")")

            -- (4) Jetpack Guard throttles upward climb & reserves fuel so it never shoots into space and dies
            local jw = { W = 60, H = 60, TILE = Constants.TILE_SIZE, noWrap = true, tiles = WorldGrid.newByteGrid(60, 60), bg = WorldGrid.newByteGrid(60, 60), floatingPlatforms = {} }
            for tx = 1, 58 do WorldGrid.setTile(jw, tx, 45, Tiles.ID.METAL) end
            local jpGuard = CreatureMod.GearedCreature.new({
                x = 20 * 32, y = 45 * 32, w = 24, h = 52, standingHeight = 52,
                tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                faction = Factions.ID.CORPORATE, baseHP = 300, baseMass = 100,
                pack = ItemFactory.makePack(9833, 1, 1.0, false, "jetpack", 11),
            })
            jpGuard:recalculateStats()
            jpGuard.hp = jpGuard.maxHP
            jpGuard.onGround = false; jpGuard.y = 44 * 32
            local jCmd = AIController.newCommand()
            jCmd.wantClimb = true
            local minVy = 0
            local jpCtx = { world = jw, guards = { jpGuard }, enemies = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            for _ = 1, 180 do
                AIController.updateTraversalPack(jw, jpGuard, jCmd, 1 / 60)
                local c = Physics.step(jw, jpGuard, 1 / 60)
                if jpGuard.vy < minVy then minVy = jpGuard.vy end
                if c.impactVy > 0 then
                    local raw = Physics.computeImpactDamage(Physics.getMass(jpGuard), Constants.TILE_WALL_MASS, c.impactVy, jpGuard:getCollisionCushionSpeed(), c.floorRestitution)
                    jpGuard:takeCollisionDamage(raw)
                end
            end
            assert(minVy > -700, "Jetpack Guard must throttle upward climb speed instead of rocketing into space (minVy=" .. string.format("%.1f", minVy) .. ")")
            assert(jpGuard.hp == jpGuard.maxHP, "Jetpack Guard must land safely after climbing without killing itself (hp=" .. tostring(jpGuard.hp) .. "/" .. tostring(jpGuard.maxHP) .. ")")

            -- (5) Steep 89-deg ballistic bombardment shell survives offscreen apex (< 50 px/s) & lands back on ground
            local bWorld = { W = 80, H = 80, TILE = Constants.TILE_SIZE, noWrap = true, tiles = WorldGrid.newByteGrid(80, 80), bg = WorldGrid.newByteGrid(80, 80), floatingPlatforms = {} }
            for tx = 1, 78 do WorldGrid.setTile(bWorld, tx, 60, Tiles.ID.TURF) end
            local rad89 = math.rad(89)
            local shell = {
                x = 20 * 32, y = 58 * 32, vx = math.cos(rad89) * 1361, vy = -math.sin(rad89) * 1361,
                launchSpeed = 1361, fromPlayer = true, projectileType = "ballistic", dmg = 50, pen = 1,
                projMass = Constants.BALLISTIC_MASS, grav = Constants.GRAVITY, drag = Constants.BALLISTIC_DRAG_COEFF,
                linearDrag = 0, minSpeed = Constants.PROJECTILE_MIN_SPEED, life = Constants.PROJECTILE_MAX_LIFE, r = 4,
            }
            local bCtx = { world = bWorld, enemies = {}, guards = {}, projectiles = { shell }, particles = {}, texts = {}, fx = {}, loot = {} }
            local bState = GameState.new(2833)
            local bDummy = PlayerStats.newPlayer(bState); bDummy.x = 5 * 32; bDummy.y = 60 * 32
            local sawSlowApex = false
            local hitGround = false
            for _ = 1, 300 do
                Projectiles.updateAll(bCtx, bState, bDummy, 1 / 60, nil)
                if #bCtx.projectiles == 0 then
                    hitGround = (sawSlowApex == true)
                    break
                end
                local spd = math.sqrt(shell.vx * shell.vx + shell.vy * shell.vy)
                if spd < Constants.PROJECTILE_MIN_SPEED then sawSlowApex = true end
            end
            assert(sawSlowApex and hitGround and shell.y >= 59 * 32,
                "Ballistic 89-deg bombardment shell must survive <50 px/s apex and fall back to hit ground (sawSlowApex=" .. tostring(sawSlowApex) .. ", y=" .. string.format("%.1f", shell.y) .. ")")

            -- (6) RMB smooth camera look-ahead pans toward cursor (clamped) & smoothly returns to (0, 0) on release
            local camSess = Session.new(nil)
            for _ = 1, 60 do camSess:updateCameraLook(1 / 60, 1280, 720, true, 1280, 720) end
            assert(camSess.camOffsetX > 400 and camSess.camOffsetX <= Constants.CAMERA_LOOK_MAX_X,
                "Holding RMB must smoothly pan camera X toward cursor up to max clamp (got " .. string.format("%.1f", camSess.camOffsetX) .. ")")
            assert(camSess.camOffsetY > 250 and camSess.camOffsetY <= Constants.CAMERA_LOOK_MAX_Y,
                "Holding RMB must smoothly pan camera Y toward cursor up to max clamp (got " .. string.format("%.1f", camSess.camOffsetY) .. ")")
            camSess:updateCameraLook(1 / 60, 1280, 720, false, 1280, 720)
            assert(camSess.camOffsetX > 0 and camSess.camOffsetX < Constants.CAMERA_LOOK_MAX_X,
                "Releasing RMB must return camera smoothly (not instant snap)")
            for _ = 1, 120 do camSess:updateCameraLook(1 / 60, 1280, 720, false, 1280, 720) end
            assert(camSess.camOffsetX == 0 and camSess.camOffsetY == 0,
                "Releasing RMB must settle camera offset cleanly back to (0, 0)")
        end

        -- 52m. v0.28.4 Fixed Starter Planet ("Verdant Prime"), ENEMY_LEVEL_OFFSET = -3 & Code Sweep
        do
            -- (1) Starter Planet node at cell (1,0) is identical across different galaxy seeds
            local nA = GalaxyMap.collapseCell(1111, 1, 0)
            local nB = GalaxyMap.collapseCell(9999, 1, 0)
            assert(nA and nB and nA.isStarter and nB.isStarter, "Cell (1,0) must always be the fixed Starter Planet")
            assert(nA.name == "Verdant Prime" and nB.name == "Verdant Prime", "Starter Planet must always be named Verdant Prime")
            assert(nA.planetSeed == GalaxyMap.STARTER_SEED and nB.planetSeed == GalaxyMap.STARTER_SEED, "Starter Planet seed must be fixed regardless of galaxy seed")

            -- (2) Two independent generations produce byte-identical tiles & identical layout metadata
            local wA = PlanetGenerator.generate(nA, nil)
            local wB = PlanetGenerator.generate(nB, nil)
            assert(wA.isStarter and wB.isStarter, "Generated Starter Planet must be flagged isStarter")
            assert(#wA.portals == 6 and #wB.portals == 6, "Verdant Prime must have all 6 portals (got " .. tostring(#wA.portals) .. ")")
            local totalBytes = wA.W * wA.H
            for i = 0, totalBytes - 1 do
                assert(wA.tiles[i] == wB.tiles[i], "Verdant Prime tile byte mismatch at index " .. tostring(i))
            end
            assert(#wA.chests == #wB.chests and #wA.chests >= 5, "Verdant Prime must have >= 5 deterministic chests")
            assert(#wA.floatingPlatforms == #wB.floatingPlatforms and #wA.floatingPlatforms >= 3, "Verdant Prime must have >= 3 floating platforms")
            assert(#wA.spawnMarkers == #wB.spawnMarkers and #wA.spawnMarkers >= 6, "Verdant Prime must have deterministic spawn markers")
            assert(wA.navGraph and wA.navGraph.nodes and #wA.navGraph.nodes >= 10, "Verdant Prime must pre-bake a populated NavGraph")

            -- (3) Verify BRITTLE_ROCK secret pocket, sloping cave mouth, portal IDs, Lv.-2 (shown as Lv.0) enemies & Lv.1 Starter Guardian
            local portalIds = {}
            for _, p in ipairs(wA.portals) do portalIds[p.id] = true end
            for _, id in ipairs({ "surf_1", "surf_2", "mid_1", "mid_2", "deep_1", "deep_2" }) do
                assert(portalIds[id] == true, "Verdant Prime missing portal " .. id)
            end
            assert(WorldGrid.getTile(wA, 129, 67) == Tiles.ID.BRITTLE_ROCK, "Verdant Prime Crystal Grotto must have BRITTLE_ROCK secret wall")
            assert(WorldGrid.getTile(wA, 95, 35) == Tiles.ID.EMPTY and WorldGrid.getTile(wA, 105, 48) == Tiles.ID.EMPTY, "Verdant Prime must have open sloping cave mouth down to Crystal Grotto")

            local sEnemies = EnemySpawner.populatePlanet(wA, nA)
            local stdCount, sawBoss = 0, false
            for _, en in ipairs(sEnemies) do
                if en.isBoss then
                    sawBoss = true
                    assert(en.level == 1, "Verdant Prime Starter Vault Guardian must be Lv.1 (4 + CREATURE_LEVEL_OFFSET, got " .. tostring(en.level) .. ")")
                else
                    stdCount = stdCount + 1
                    assert(en.level == -2, "Verdant Prime standard enemies must be Lv.-2 (1 + CREATURE_LEVEL_OFFSET, got " .. tostring(en.level) .. ")")
                end
            end
            assert(stdCount >= 6 and sawBoss, "Verdant Prime must populate standard Lv.-2 enemies and the Lv.1 Starter Vault Guardian")

            -- (4) CREATURE_LEVEL_OFFSET = -3 shifts procedural planets down by 3 levels (allowing true negative levels)
            assert(Constants.CREATURE_LEVEL_OFFSET == -3, "CREATURE_LEVEL_OFFSET must be -3")
            local log2 = math.log(2)
            for _, dist in ipairs({ 20, 50 }) do
                local pNode = { key = "p_" .. dist, x = dist, y = 0, planetSeed = 5000 + dist, threat = 2, biomeIdx = 1 }
                local scale = EnemySpawner.hubDistanceScale(pNode)
                local rawBaseLvl = math.floor(1 + 5 * (math.log(scale) / log2) + 0.5)
                local pWorld = { W = 40, H = 40, TILE = Constants.TILE_SIZE, spawnMarkers = { { x = 300, y = 300, kind = "raider" } } }
                local spawned = EnemySpawner.populatePlanet(pWorld, pNode)
                local expectedMax = math.floor(1 + 5 * (math.log(scale * Constants.CREATURE_RATING_VARIANCE_MAX) / log2) + 0.5) + Constants.CREATURE_LEVEL_OFFSET
                local expectedMin = math.floor(1 + 5 * (math.log(scale * Constants.CREATURE_RATING_VARIANCE_MIN) / log2) + 0.5) + Constants.CREATURE_LEVEL_OFFSET
                assert(spawned[1].level >= expectedMin and spawned[1].level <= expectedMax and spawned[1].level < rawBaseLvl,
                    "Procedural enemy at " .. dist .. " LY must be shifted down by ~3 levels (got Lv." .. tostring(spawned[1].level) .. ", rawBase=" .. tostring(rawBaseLvl) .. ")")
            end

            -- (5) Sweep check: GameState.normalizeLoaded must NOT attach hookMass to weapons
            local normState = GameState.new(4242)
            normState.weaponSlots[1].hookMass = nil
            GameState.normalizeLoaded(normState)
            assert(normState.weaponSlots[1].hookMass == nil, "normalizeLoaded must never attach hookMass to weapon items")
        end

        -- 52n. v0.28.5 Grouped Gravity Walls & Zero BOUNCY_WALL Grapple Snags
        do
            local tilePx = Constants.TILE_SIZE
            -- (1) Positive wall grouping: 4 orthogonally adjacent GRAV_PULL_WALL tiles form 1 group with centroid (15.5*32, 12.0*32)
            local gw = {
                W = 40, H = 30, TILE = tilePx, noWrap = true, planetLevel = 1,
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
            }
            for ty = 10, 13 do
                WorldGrid.setTile(gw, 15, ty, Tiles.ID.GRAV_PULL_WALL)
            end
            local groups1 = Physics.getGravityWallGroups(gw)
            assert(#groups1 == 1 and groups1[1].count == 4, "4 orthogonally adjacent GRAV_PULL_WALL tiles must form 1 group")
            assert(math.abs(groups1[1].cx - 15.5 * tilePx) < 1e-6 and math.abs(groups1[1].cy - 12.0 * tilePx) < 1e-6,
                "Positive wall group centroid must be exact center (15.5*32, 12.0*32)")
            local axMid, ayMid = Physics.sampleGravityFieldAccel(gw, 18.5 * tilePx, 12.0 * tilePx)
            assert(axMid < 0 and math.abs(ayMid) < 1e-6, "Beside group centroid, pull must point straight toward centroid with ay == 0")
            local axTop, ayTop = Physics.sampleGravityFieldAccel(gw, 18.5 * tilePx, 10.5 * tilePx)
            local axBot, ayBot = Physics.sampleGravityFieldAccel(gw, 18.5 * tilePx, 13.5 * tilePx)
            assert(ayTop > 0 and ayBot < 0 and math.abs(ayTop + ayBot) < 1e-6 and math.abs(axTop - axBot) < 1e-6,
                "Gravity pull must be symmetric above/below group centroid (zero per-tile gravity)")
            local baseDef = Tiles.getDef(Tiles.ID.GRAV_PULL_WALL)
            assert(math.abs(groups1[1].gravAccel - baseDef.gravAccel * math.sqrt(4)) < 1e-6,
                "Group gravAccel must scale as def.gravAccel * sqrt(count)")

            -- (2) Opposite signs never merge; diagonal-only tiles form separate groups; setTile invalidates cache
            for ty = 10, 13 do
                WorldGrid.setTile(gw, 16, ty, Tiles.ID.GRAV_PUSH_WALL)
            end
            local groups2 = Physics.getGravityWallGroups(gw)
            assert(#groups2 == 2, "Adjacent GRAV_PULL_WALL and GRAV_PUSH_WALL groups must NEVER merge")
            local gwDiag = {
                W = 20, H = 20, TILE = tilePx, noWrap = true, planetLevel = 1,
                tiles = WorldGrid.newByteGrid(20, 20), bg = WorldGrid.newByteGrid(20, 20),
            }
            WorldGrid.setTile(gwDiag, 5, 5, Tiles.ID.GRAV_PULL_WALL)
            WorldGrid.setTile(gwDiag, 6, 6, Tiles.ID.GRAV_PULL_WALL)
            assert(#Physics.getGravityWallGroups(gwDiag) == 2, "Diagonally-only adjacent gravity walls must form separate groups")
            WorldGrid.setTile(gwDiag, 6, 5, Tiles.ID.GRAV_PULL_WALL)
            assert(#Physics.getGravityWallGroups(gwDiag) == 1 and Physics.getGravityWallGroups(gwDiag)[1].count == 3,
                "WorldGrid.setTile bridging diagonal tiles must invalidate cache and merge into 1 group of 3")

            -- (3) Zero BOUNCY_WALL grapple snags: ledge retract, wrapped bouncy pivot break/retract, and release after bounce
            local bw = {
                W = 40, H = 30, TILE = tilePx, noWrap = true, planetLevel = 1, gravity = 0,
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
            }
            -- Horizontal bouncy ledge from x=10..12, y=10
            for tx = 10, 12 do WorldGrid.setTile(bw, tx, 10, Tiles.ID.BOUNCY_WALL) end
            local pB = PlayerStats.newPlayer(GameState.new(5151))
            local hookItem = ItemFactory.makeGrappleHook(9999, 1, 1.0, false, "tether")
            pB.x = 15 * tilePx; pB.y = 10.5 * tilePx; pB.vx = 0; pB.vy = 0; pB.onGround = true
            local tether = Physics.createGrappleTether(pB, hookItem, 0, { clawOpen = true })
            tether.reelingHook = true
            tether.hookBody.x = 10.5 * tilePx; tether.hookBody.y = 10 * tilePx - 2
            tether.hookBody.vx = 0; tether.hookBody.vy = 0
            tether.hookBody.onGround = true
            tether.hookBody.onBiteableGround = false
            pB.tether = tether
            for _ = 1, 20 do
                if tether.stowed or tether.hookBody.snagged then break end
                Physics.stepGrappleHook(bw, pB, tether, 1 / 60)
            end
            assert(not tether.hookBody.snagged, "Retracting (*UP) across a BOUNCY_WALL ledge must NEVER snag")

            -- Wrapped bouncy pivot break/retraction: open claw + reelingHook pops pivot cleanly without snagging
            local tether2 = Physics.createGrappleTether(pB, hookItem, 0, { clawOpen = true })
            tether2.reelingHook = true
            tether2.pivots = { { x = 12 * tilePx + 2, y = 10 * tilePx - 2, sign = 1, bouncy = true } }
            tether2.hookBody.x = 12 * tilePx - 4; tether2.hookBody.y = 10 * tilePx - 4
            tether2.hookBody.vx = 0; tether2.hookBody.vy = 0
            tether2.hookBody.onGround = false
            tether2.hookBody.onBiteableGround = false
            pB.tether = tether2
            for _ = 1, 15 do
                if tether2.stowed or tether2.hookBody.snagged then break end
                Physics.stepGrappleHook(bw, pB, tether2, 1 / 60)
            end
            assert(not tether2.hookBody.snagged and #tether2.pivots == 0,
                "Retracting past a BOUNCY_WALL corner pivot must pop the pivot cleanly without snagging")

            -- Releasing *HOOK right after bouncing off a BOUNCY_WALL must NOT bite
            local relState = GameState.new(5252)
            relState.equipped.grapple = hookItem
            local pRel = PlayerStats.newPlayer(relState)
            pRel.x = 15 * tilePx; pRel.y = 10.5 * tilePx; pRel.vx = 0; pRel.vy = 0; pRel.onGround = true
            local tRel = Physics.createGrappleTether(pRel, hookItem, math.pi, { clawOpen = false })
            tRel.hookBody.x = 13 * tilePx + 3; tRel.hookBody.y = 10.5 * tilePx
            tRel.hookBody.vx = 180; tRel.hookBody.vy = 0
            tRel.hookBody.hitWall = true
            tRel.hookBody.hitBiteableWall = false
            tRel.hookBody.onGround = false
            tRel.hookBody.onBiteableGround = false
            pRel.tether = tRel
            pRel.grapple = { state = "shooting", cooldown = 0, tipX = tRel.hookBody.x, tipY = tRel.hookBody.y, ropeLength = 100, isTaut = false }
            local gCtx = { world = bw, enemies = {}, guards = {}, particles = {}, texts = {}, fx = {} }
            local GrapplingHookMod = require("src.player.grappling_hook")
            GrapplingHookMod.update(gCtx, relState, pRel, 1 / 60, { grapplePressed = false, grappleDown = false, up = false, down = false }, nil)
            assert(not tRel.hookBody.snagged and pRel.grapple.state == "shooting",
                "Releasing *HOOK right after bouncing off BOUNCY_WALL (hitWall=true, hitBiteableWall=false) must NOT bite")
        end

        -- 52o. v0.28.6 Negative Enemy Levels & Lv.0 Tooltip Display
        do
            local function isFinitePos(v)
                return type(v) == "number" and v == v and v > 0 and v < math.huge
            end

            -- (1) Negative-level procedural enemies spawn near Hub (0 LY & 4 LY) with strictly weaker finite stats
            local nearMarkers = {
                { x = 200, y = 200, kind = "raider" },
                { x = 260, y = 200, kind = "stalker" },
                { x = 320, y = 200, kind = "drone" },
            }
            local sawNeg = false
            local log2 = math.log(2)
            for _, dist in ipairs({ 0, 4 }) do
                local nWorld = { W = 40, H = 30, TILE = Constants.TILE_SIZE, spawnMarkers = nearMarkers }
                local nNode = { key = "neg_" .. dist, x = dist, y = 0, planetSeed = 6100 + dist, threat = 1, biomeIdx = 1 }
                local scale = EnemySpawner.hubDistanceScale(nNode)
                local expectedMin = math.floor(1 + 5 * (math.log(scale * Constants.CREATURE_RATING_VARIANCE_MIN) / log2) + 0.5) + Constants.CREATURE_LEVEL_OFFSET
                local expectedMax = math.floor(1 + 5 * (math.log(scale * Constants.CREATURE_RATING_VARIANCE_MAX) / log2) + 0.5) + Constants.CREATURE_LEVEL_OFFSET
                local spawned = EnemySpawner.populatePlanet(nWorld, nNode)
                assert(#spawned == 3, "Must spawn all 3 test enemies at dist " .. dist)
                for _, en in ipairs(spawned) do
                    assert(en.level >= expectedMin and en.level <= expectedMax,
                        "Enemy at " .. dist .. " LY level must lie in [" .. expectedMin .. ", " .. expectedMax .. "] (got " .. tostring(en.level) .. ")")
                    if dist == 0 then
                        assert(en.level <= 0, "Enemy at 0 LY with CREATURE_LEVEL_OFFSET=-3 must be <= Lv.0 (got " .. tostring(en.level) .. ")")
                    end
                    if en.level < 0 then sawNeg = true end
                    assert(isFinitePos(en.maxHP) and isFinitePos(en.maxEnergy) and isFinitePos(en.mass)
                        and isFinitePos(en.armorQuality) and isFinitePos(en.penetration)
                        and isFinitePos(en.dmg) and isFinitePos(en.power) and isFinitePos(en.xp),
                        "Negative-level enemy stats must all be strictly positive finite numbers")
                    if en.hasGear and en.level <= 0 then
                        assert(en.armor == nil and en.weapon ~= nil and en.weapon.level <= 0,
                            "Negative-level GearedCreature must spawn unarmored with a negative/zero-level weapon")
                    end
                    if en.level <= 0 then
                        assert(en.speed <= en.baseWalkSpeed + 1e-6,
                            "Negative-level enemy must NOT speed up above baseWalkSpeed as biological mass shrinks")
                    end
                end
            end
            assert(sawNeg, "Near-Hub spawning must produce enemies with strictly negative internal levels (< 0)")

            -- (2) Monotonic weakening: Lv.-5 < Lv.-2 < Lv.1 across both GearedCreature and GearlessCreature
            local wM5 = ItemFactory.makeWeapon(7101, 1, 1.0, false, "ranged", "gun", -5, 3.0)
            local wM2 = ItemFactory.makeWeapon(7101, 1, 1.0, false, "ranged", "gun", -2, 3.0)
            local wP1 = ItemFactory.makeWeapon(7101, 1, 1.0, false, "ranged", "gun", 1, 3.0)
            local aP1 = ItemFactory.makeArmor(7102, 1, 1.0, nil, 1, 3.0)
            local gM5 = CreatureMod.GearedCreature.new({ level = -5, stats = { vit = -2, str = -2, bat = -2, acc = 0 }, weapon = wM5 })
            local gM2 = CreatureMod.GearedCreature.new({ level = -2, stats = { vit = -1, str = -1, bat = -1, acc = 0 }, weapon = wM2 })
            local gP1 = CreatureMod.GearedCreature.new({ level = 1, stats = { vit = 0, str = 0, bat = 0, acc = 0 }, weapon = wP1, armor = aP1 })
            gM5:recalculateStats(); gM2:recalculateStats(); gP1:recalculateStats()
            assert(gM5.power < gM2.power and gM2.power < gP1.power, "GearedCreature power must increase monotonically from Lv.-5 -> Lv.-2 -> Lv.1")
            assert(gM5.speed <= gM5.baseWalkSpeed + 1e-6 and gM2.speed <= gM2.baseWalkSpeed + 1e-6,
                "Negative-level GearedCreature must not exceed baseWalkSpeed")

            local lM5 = CreatureMod.GearlessCreature.new({ level = -5, stats = { vit = -2, str = -2, bat = -2, acc = 0 }, baseMass = 50, baseAttackEnergy = 7 })
            local lM2 = CreatureMod.GearlessCreature.new({ level = -2, stats = { vit = -1, str = -1, bat = -1, acc = 0 }, baseMass = 50, baseAttackEnergy = 7 })
            local lP1 = CreatureMod.GearlessCreature.new({ level = 1, stats = { vit = 0, str = 0, bat = 0, acc = 0 }, baseMass = 50, baseAttackEnergy = 7 })
            lM5:recalculateStats(); lM2:recalculateStats(); lP1:recalculateStats()
            assert(lM5.power < lM2.power and lM2.power < lP1.power, "GearlessCreature power must increase monotonically from Lv.-5 -> Lv.-2 -> Lv.1")
            assert(lM5.mass < lM2.mass and lM2.mass < lP1.mass, "GearlessCreature mass must scale smoothly below MASS_BASE for negative levels")
            assert(lM5.speed <= lM5.baseWalkSpeed + 1e-6 and lM2.speed <= lM2.baseWalkSpeed + 1e-6,
                "Negative-level GearlessCreature must not exceed baseWalkSpeed")

            -- (3) Display helpers show Lv.0 for all level <= 0 without mutating internal level
            local CreatureCls = CreatureMod.Creature
            assert(CreatureCls.displayLevel(-5) == 0 and CreatureCls.displayLevel(-2) == 0 and CreatureCls.displayLevel(0) == 0,
                "displayLevel must show 0 for all levels <= 0")
            assert(CreatureCls.displayLevel(1) == 1 and CreatureCls.displayLevel(4) == 4,
                "displayLevel must preserve positive levels")
            assert(wM2.level == -2, "Negative-level weapon must retain internal level = -2")
            assert(ItemFactory.formatName(wM2):sub(1, 6) == "[Lv.0]", "formatName must display negative-level item as [Lv.0]")
            assert(ItemFactory.describeItem(wM2):sub(1, 4) == "LV 0", "describeItem must display negative-level item as LV 0")

            -- (4) LootBudget.settleKill on negative-level enemy grants >= 1 XP, >= 0 pixels, and >= Lv.1 dropped gear
            local killRes = LootBudget.settleKill(gM2, 1, 2.5)
            assert((killRes.xp or 0) >= 1 and (killRes.pixels or 0) >= 0, "Killing a negative-level enemy must award >= 1 XP and >= 0 pixels")
            for _, d in ipairs(killRes.drops or {}) do
                if d.payload and d.payload.kind == "item" and d.payload.item then
                    assert((d.payload.item.level or 0) >= 1, "Dropped player loot must NEVER be below Lv.1")
                end
            end
        end

        -- 53. v0.29.0 MMO Milestone 1: Full-Loot Death, Hub Bank, Virtual Currency, XP Orbs, Social PvP & Server Core
        do
            local Factions = require("src.config.factions")
            local HubBank = require("src.items.hub_bank")
            local LootAndChests = require("src.entities.loot_and_chests")
            local CreatureAI = require("src.entities.creature_ai")
            local WorldSimulator = require("src.entities.world_simulator")
            local ServerCore = require("src.net.server_core")

            -- (1) Hub Bank: deposit reduces carried mass, withdraw restores, Hub isolation, paid LY x bulk transfer, legacy impound migration
            local bState = GameState.new(8100)
            bState.pixels = 500
            local bPlayer = PlayerStats.newPlayer(bState)
            local massBefore = bPlayer.mass
            local okDep = HubBank.depositFromBackpack(bState, bPlayer, "0,0", 1, PlayerStats.recalculate)
            assert(okDep and bPlayer.mass < massBefore and #HubBank.getVault(bState, "0,0") == 1,
                "Depositing to Hub Bank must move item out of backpack and reduce carried mass")
            assert(#HubBank.getVault(bState, "8,6") == 0, "Hub Bank vaults must be isolated per Hub")
            local fee = HubBank.computeTransferFee(bState.seed, "0,0", "8,6", HubBank.getVault(bState, "0,0")[1].item)
            assert(fee >= Constants.BANK_TRANSFER_MIN_FEE, "Inter-Hub transfer fee must be >= BANK_TRANSFER_MIN_FEE")
            bState.pixels = 0
            local failTr = HubBank.transferItem(bState, "0,0", "8,6", 1)
            assert(not failTr, "Inter-Hub transfer must fail when virtual Pixels are insufficient")
            bState.pixels = fee + 10
            local okTr, charged = HubBank.transferItem(bState, "0,0", "8,6", 1)
            assert(okTr and charged == fee and bState.pixels == 10 and #HubBank.getVault(bState, "0,0") == 0 and #HubBank.getVault(bState, "8,6") == 1,
                "Inter-Hub transfer must deduct virtual fee and physically move item to destination Hub")
            local okWd = HubBank.withdrawToBackpack(bState, bPlayer, "8,6", 1, PlayerStats.recalculate)
            assert(okWd and #bState.backpack == 1 and #HubBank.getVault(bState, "8,6") == 0, "Withdrawing must return item to backpack")
            -- Legacy impound migration
            local legState = GameState.new(8101)
            legState.impound = { { item = ItemFactory.makeWeapon(8102, 1, 1.0, false, "ranged", "gun", 2) } }
            GameState.normalizeLoaded(legState)
            assert(legState.impound == nil and #(legState.banks["0,0"] or {}) == 1,
                "Legacy state.impound must migrate into Hub Bank '0,0' and be removed")

            -- (2) Virtual currency on chests + WoW-style Party XP/Pixel split + physical xp_orb on Guard/non-player kill
            local zWorld = {
                W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1,
                node = { key = "1,0", x = 4, y = 0, threat = 1, planetSeed = 8200 },
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30), chests = {},
            }
            for tx = 0, 39 do WorldGrid.setTile(zWorld, tx, 20, Tiles.ID.ROCK) end
            local aliceS = GameState.new(8201); aliceS.playerId = "alice"; aliceS.playerName = "Alice"; aliceS.partyId = "p1"; aliceS.pixels = 0
            local bobS = GameState.new(8202); bobS.playerId = "bob"; bobS.playerName = "Bob"; bobS.partyId = "p1"; bobS.pixels = 0
            local alice = PlayerStats.newPlayer(aliceS); alice.x = 300; alice.y = 20 * 32; alice.hp = alice.maxHP
            local bob = PlayerStats.newPlayer(bobS); bob.x = 360; bob.y = 20 * 32; bob.hp = bob.maxHP
            local zCtx = {
                world = zWorld, players = { { player = alice, state = aliceS }, { player = bob, state = bobS } },
                enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {},
                respawnQueue = {}, tileDeltas = {}, zoneTime = 0,
            }
            local chest = { id = "tc", x = 320, y = 20 * 32, tier = 1, opened = false }
            zWorld.chests[1] = chest
            LootAndChests.openChest(zCtx, aliceS, chest, nil, alice)
            assert(aliceS.pixels > 0 and chest.respawnTimer == Constants.ZONE_CHEST_RESPAWN_SECONDS,
                "openChest must credit virtual Pixels directly and start respawn timer")
            for _, d in ipairs(zCtx.loot) do
                assert(d.payload.kind ~= "pixels", "openChest must NOT spawn physical 'pixels' drops")
            end

            -- Party kill splits virtual XP & pixels across Alice & Bob
            local aPx0, bPx0, aXp0, bXp0 = aliceS.pixels, bobS.pixels, aliceS.xp, bobS.xp
            local partyTarget = CreatureMod.GearlessCreature.new({
                x = 330, y = 20 * 32, level = 1, baseHP = 20, baseMass = 50,
                faction = Factions.ID.HOSTILE,
            })
            partyTarget:recalculateStats(); partyTarget.hp = partyTarget.maxHP
            partyTarget._spawnMarker = { x = 330, y = 20 * 32, kind = "stalker", levelOverride = 1 }
            CreatureAI.damageCreature(zCtx, aliceS, alice, partyTarget, 5000, 10, 0, "kinetic", nil, 10, 20, false, alice)
            assert((aliceS.xp > aXp0 or aliceS.level > 1) and (bobS.xp > bXp0 or bobS.level > 1),
                "Party kill must split virtual XP to nearby party members")
            assert(aliceS.pixels >= aPx0 and bobS.pixels >= bPx0, "Party kill must split virtual Pixels without loss")
            assert(#zCtx.respawnQueue == 1, "Defeated enemy with _spawnMarker must queue a persistent-zone respawn")

            -- Non-player kill (Guard) drops a physical xp_orb that awards XP on walk-over
            local guardActor = { isGuard = true, faction = Factions.ID.CORPORATE }
            local gTarget = CreatureMod.GearlessCreature.new({
                x = 300, y = 20 * 32, level = 1, baseHP = 20, baseMass = 50,
                faction = Factions.ID.HOSTILE,
            })
            gTarget:recalculateStats(); gTarget.hp = gTarget.maxHP
            zCtx.loot = {}
            CreatureAI.damageCreature(zCtx, aliceS, alice, gTarget, 5000, 10, 0, "kinetic", nil, 10, 20, false, guardActor)
            local xpOrb = nil
            for _, d in ipairs(zCtx.loot) do
                if d.payload and d.payload.kind == "xp_orb" then xpOrb = d; break end
            end
            assert(xpOrb ~= nil and xpOrb.payload.amount > 0, "Non-player kill (Guard) must drop a physical xp_orb")
            xpOrb.x = alice.x; xpOrb.y = alice.y - 10; xpOrb.vx = 0; xpOrb.vy = 0
            local xpBeforeOrb = aliceS.xp
            local lvBeforeOrb = aliceS.level
            LootAndChests.updateLootDrops(zCtx, aliceS, alice, 0.016, nil)
            assert(aliceS.xp > xpBeforeOrb or aliceS.level > lvBeforeOrb, "Walking over xp_orb must grant XP")

            -- Persistent-zone respawn timers restore chest & enemy
            alice.x = 700; bob.x = 760
            LootAndChests.updateZoneRespawns(zCtx, Constants.ZONE_CHEST_RESPAWN_SECONDS + 1)
            assert(chest.opened == false, "Opened chest must respawn after ZONE_CHEST_RESPAWN_SECONDS")
            assert(#zCtx.enemies == 1, "Defeated creature must respawn after ZONE_CREATURE_RESPAWN_SECONDS")

            -- (3) Social Full-Loot PvP Factions & live PvP collision/projectile hit inside WorldSimulator.stepZone
            local eveS = GameState.new(8203); eveS.playerId = "eve"; eveS.playerName = "Eve"
            local zoeS = GameState.new(8204); zoeS.playerId = "zoe"; zoeS.playerName = "Zoe"
            local eve = PlayerStats.newPlayer(eveS); eve.x = 300; eve.y = 20 * 32; eve.vx = 320; eve.hp = eve.maxHP
            local zoe = PlayerStats.newPlayer(zoeS); zoe.x = 308; zoe.y = 20 * 32; zoe.vx = -320; zoe.hp = zoe.maxHP
            assert(Factions.canDamage(eve, zoe) and Factions.canCollide(eve, zoe) and Factions.canGrappleTarget(eve, zoe),
                "Unallied players must be mutually hostile (Full-Loot PvP default everywhere)")
            -- Party disables friendly fire & collision
            eve.partyId = "squad"; zoe.partyId = "squad"
            assert(not Factions.canDamage(eve, zoe) and not Factions.canCollide(eve, zoe),
                "Party members must have zero friendly fire and zero body collision")
            eve.partyId = nil; zoe.partyId = nil
            -- Guild disables friendly fire & collision
            eve.guildId = "corp"; zoe.guildId = "corp"
            assert(not Factions.canDamage(eve, zoe) and not Factions.canCollide(eve, zoe),
                "Guild members must have zero friendly fire and zero body collision")
            eve.guildId = nil; zoe.guildId = nil
            -- Friends disables friendly fire & collision
            eve.friends = { zoe = true }
            assert(not Factions.canDamage(eve, zoe) and not Factions.canCollide(eve, zoe),
                "Friends must have zero friendly fire and zero body collision")
            eve.friends = {}

            -- Live PvP bullet hit inside WorldSimulator.stepZone
            local pvpCtx = {
                world = zWorld, players = { { player = eve, state = eveS }, { player = zoe, state = zoeS } },
                enemies = {}, guards = {}, projectiles = {
                    { x = eve.x + 2, y = eve.y - 26, vx = 600, vy = 0, grav = 0, drag = 0, r = 5, dmg = 45, pen = 1, projMass = 27, owner = eve, faction = Factions.ID.CORPORATE, life = 2 },
                }, particles = {}, texts = {}, fx = {}, loot = {}, respawnQueue = {}, tileDeltas = {}, zoneTime = 0,
            }
            local zoeHpBefore = zoe.hp
            WorldSimulator.stepZone(pvpCtx, 1 / 60, nil)
            assert(zoe.hp < zoeHpBefore, "Unallied player's projectile must damage rival player inside WorldSimulator.stepZone")

            -- (4) PlayerStore (token security), WorldManager (hibernate + interest), and ServerCore (multi-zone concurrent sim)
            local srv = ServerCore.new({ seed = 8300, inMemory = true })
            local pAlice = srv:connectPlayer("Alice", "tok_alice")
            local pBob, badErr = srv:connectPlayer("Bob", "tok_bob")
            assert(pAlice and pBob and not badErr, "ServerCore must connect multiple players cleanly")
            local badJoin, errMsg = srv:connectPlayer("Alice", "wrong_token")
            assert(not badJoin and errMsg ~= nil, "PlayerStore must reject mismatched client secret token")
            -- Move Bob to Verdant Prime ("1,0") while Alice stays in Central Hub ("0,0")
            pBob.state.ship.fuel = 100
            local okWarp = srv:warpToNode("bob", "1,0")
            local okBeam = srv:beamDown("bob", "surf_1")
            assert(okWarp and okBeam, "Bob must warp and beam to Verdant Prime independently of Alice")
            assert(pAlice.player.zoneKey == "0,0" and pBob.player.zoneKey == "1,0",
                "ServerCore must keep players in independent concurrent zones")
            srv:setPlayerInput("alice", { seq = 7, right = true, aimAngle = 0 })
            srv:update(1 / 30)
            local snapA = srv:buildSnapshotForPlayer("alice")
            local snapB = srv:buildSnapshotForPlayer("bob")
            assert(snapA and snapA.ackSeq == 7 and snapA.zoneKey == "0,0" and snapB and snapB.zoneKey == "1,0",
                "Snapshots must carry ackSeq and zone-isolated interest state")
            -- Disconnect Bob -> empty planet zone hibernates after ZONE_HIBERNATE_SECONDS
            srv:disconnectPlayer("bob")
            assert(srv.worlds:getZone("1,0") ~= nil, "Empty zone should stay warm before hibernate timer expires")
            srv.worlds:stepAll(Constants.ZONE_HIBERNATE_SECONDS + 1, nil)
            assert(srv.worlds:getZone("1,0") == nil, "Empty zone must hibernate after ZONE_HIBERNATE_SECONDS")
        end

        -- 54. v0.29.1 Newtonian Probes (Gravity ON, Smooth Acceleration, Independent Fuel, Zero Jump Cushioning)
        do
            -- (1) Lv.1 & Lv.25 Probes share identical fixed fuel, gravityScale=1.0, jumpVel=0, cushion=0
            local pWorld1 = { W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
                spawnMarkers = { { x = 300, y = 300, kind = "drone", levelOverride = 1 }, { x = 400, y = 300, kind = "drone", levelOverride = 25 } } }
            for tx = 0, 39 do WorldGrid.setTile(pWorld1, tx, 20, Tiles.ID.ROCK) end
            local probes = EnemySpawner.populatePlanet(pWorld1, { x = 0, y = 0, planetSeed = 9101 })
            local pr1, pr25 = probes[1], probes[2]
            assert(pr1.gravityScale == 1.0 and pr25.gravityScale == 1.0, "Probes must have gravityScale == 1.0 (gravity ON)")
            assert(pr1.jumpVel == 0 and pr25.jumpVel == 0, "Legless Probes must have jumpVel == 0")
            assert(pr1:getCollisionCushionSpeed() == 0 and pr25:getCollisionCushionSpeed() == 0, "Probes must have ZERO jump collision cushioning")
            assert(pr1.maxFuel == Constants.FLY_FUEL_MAX and pr25.maxFuel == Constants.FLY_FUEL_MAX and pr1.fuel == pr25.fuel,
                "Probe fuel tank must be strictly independent of stats/level")

            -- (2) Smooth Newtonian acceleration & inertia (no instant snapping/stopping)
            pr1.x = 300; pr1.y = 300; pr1.vx = 0; pr1.vy = 0; pr1.onGround = false
            local dt = 1 / 60
            local cmdRight = AIController.newCommand(); cmdRight.moveDir = 1; cmdRight.targetVy = 0
            AIController.executeFlying(pWorld1, pr1, cmdRight, dt, 1.0)
            assert(pr1.vx > 0 and pr1.vx <= Constants.CREATURE_FLY_ACCEL_X * dt + 0.5,
                "Probe must accelerate smoothly from rest (got vx=" .. tostring(pr1.vx) .. ")")
            assert(pr1.fuel < pr1.maxFuel, "Active Probe thrusters must burn fuel")

            pr1.vx = 150
            local cmdLeft = AIController.newCommand(); cmdLeft.moveDir = -1; cmdLeft.targetVy = 0
            for _ = 1, 5 do
                AIController.executeFlying(pWorld1, pr1, cmdLeft, dt, 1.0)
            end
            assert(pr1.vx > 0 and pr1.vx < 150,
                "Reversing direction must smoothly decelerate instead of instantly snapping/stopping (got vx=" .. tostring(pr1.vx) .. ")")

            -- (3) Out-of-fuel Probe falls under full planetary gravity; grounded Probe refuels
            pr1.fuel = 0; pr1.vx = 0; pr1.vy = 0; pr1.y = 200; pr1.onGround = false
            for _ = 1, 10 do
                AIController.executeFlying(pWorld1, pr1, cmdRight, dt, 1.0)
            end
            assert(pr1.vy > 100 and pr1.thrustY == 0, "Empty-fuel Probe must fall under full gravity with zero thrust (got vy=" .. tostring(pr1.vy) .. ")")
            pr1.x = 300; pr1.y = 20 * 32; pr1.vx = 0; pr1.vy = 0; pr1.onGround = true; pr1.fuel = 0; pr1.refueling = true
            AIController.executeFlying(pWorld1, pr1, cmdRight, 0.5, 1.0)
            assert(pr1.fuel > 0, "Grounded Probe must regenerate fuel")

            -- (4) Zero jump collision cushioning vs legged Raider + no horizontal jump-work bounce damping
            local raiderRef = CreatureMod.GearedCreature.new({ level = 1, baseMass = Constants.MASS_BASE, baseHP = 100 })
            raiderRef:recalculateStats()
            assert(Physics.computeImpactDamage(pr1.mass, Constants.TILE_WALL_MASS, 250, pr1:getCollisionCushionSpeed(), 0.2) > 0,
                "Probe impact at 250 px/s must deal > 0 raw damage (zero jump cushioning)")
            assert(Physics.computeImpactDamage(raiderRef.mass, Constants.TILE_WALL_MASS, 250, raiderRef:getCollisionCushionSpeed(), 0.2) == 0,
                "Legged Raider impact at 250 px/s must stay cushioned (0 raw damage)")
            pr1.x = 300; pr1.y = 20 * 32 - 4; pr1.vx = 200; pr1.vy = 300; pr1.onGround = false; pr1.restitution = 0.6; pr1.fuel = 0
            Physics.step(pWorld1, pr1, 0.05)
            assert(pr1.vx > 160, "Probe floor bounce must NOT apply jump-work horizontal damping (got vx=" .. tostring(pr1.vx) .. ")")

            -- (5) Automated Physics-Integrity Policy Guard over ALL creatures in Creatures.LIST
            local CreaturesReg = require("src.config.creatures")
            local allMarkers = {}
            local bossTest = nil
            for idx, def in ipairs(CreaturesReg.LIST) do
                if def.role == "standard" then
                    allMarkers[#allMarkers + 1] = { x = 100 + idx * 60, y = 300, kind = def.id, levelOverride = 1 }
                elseif def.role == "guardian" then
                    bossTest = { x = 500, y = 300, isOmega = false, levelOverride = 1 }
                end
            end
            local policyWorld = { W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
                spawnMarkers = allMarkers, bossSpawn = bossTest }
            local policyCreatures = EnemySpawner.populatePlanet(policyWorld, { x = 0, y = 0, planetSeed = 9202 })
            for _, def in ipairs(CreaturesReg.LIST) do
                if def.role == "guard" then
                    policyCreatures[#policyCreatures + 1] = EnemySpawner.spawnSingleGuard(policyWorld, 260, 300, 1, 9204, 1)
                end
            end
            local omegaWorld = { W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
                spawnMarkers = {}, bossSpawn = { x = 500, y = 300, isOmega = true, levelOverride = 1 } }
            local omegaList = EnemySpawner.populatePlanet(omegaWorld, { x = 0, y = 0, planetSeed = 9203 })
            if omegaList[1] then policyCreatures[#policyCreatures + 1] = omegaList[1] end
            assert(#policyCreatures == #CreaturesReg.LIST, "Physics policy guard must inspect every entry in Creatures.LIST")
            for _, en in ipairs(policyCreatures) do
                assert(en.gravityScale == 1.0,
                    "Physics policy violation: creature '" .. tostring(en.kind) .. "' must have gravityScale == 1.0 (got " .. tostring(en.gravityScale) .. ")")
                if en.flying or (en.tags and en.tags.canJump == false) then
                    assert(en.jumpVel == 0,
                        "Physics policy violation: non-jumping/flying creature '" .. tostring(en.kind) .. "' must have jumpVel == 0")
                    assert(en:getCollisionCushionSpeed() == 0,
                        "Physics policy violation: non-jumping/flying creature '" .. tostring(en.kind) .. "' must have getCollisionCushionSpeed() == 0")
                end
                if en.flying then
                    assert(en.maxFuel == Constants.FLY_FUEL_MAX and en.fuel == en.maxFuel,
                        "Physics policy violation: flying creature '" .. tostring(en.kind) .. "' must have independent fixed FLY_FUEL_MAX fuel tank")
                end
            end
            for _, relPath in ipairs({ "src/entities/creature_ai.lua", "src/entities/ai_controller.lua" }) do
                local f = io.open(relPath, "r")
                assert(f ~= nil, "Physics policy guard could not read " .. relPath)
                local src = f:read("*a")
                f:close()
                assert(not src:match("gravityOverride%s*=%s*0"),
                    "Physics policy violation: " .. relPath .. " must NEVER use gravityOverride = 0")
            end
        end

        -- 55. v0.30.0 Pass 1: Continuous Beam Laser, Physical Blast Wave, Ricochet, Grenade, Rocket, Homing, Mine & Tradeoff Randomization
        do
            local Explosions = require("src.entities.explosions")
            local Projectiles = require("src.entities.projectiles")
            local CreatureAI = require("src.entities.creature_ai")
            local Factions = require("src.config.factions")

            -- (1) All 8 archetypes generate cleanly + legacy "laser" alias & save migration -> "plasma"
            local allSubs = { "gun", "plasma", "laser_beam", "ricochet", "grenade", "rocket", "homing", "mine" }
            for i, sub in ipairs(allSubs) do
                local dw = ItemFactory.makeWeapon(9500 + i, 1, 1.0, false, "ranged", sub, 1, 3.0)
                assert(dw.sub == sub, "Deterministic weapon generation failed for " .. sub)
                local rw = ItemFactory.makeWeapon(9600 + i * 7, 1, 1.0, false, "ranged", sub, 1)
                if sub == "rocket" or sub == "homing" then
                    assert(math.abs((rw.propellantShare + rw.warheadShare) - 1.0) < 1e-6, sub .. " propellant+warhead shares must sum to 1.0")
                elseif sub == "laser_beam" then
                    assert(rw.continuous and rw.beamAtten > 0 and rw.focusRoll ~= nil, "laser_beam must be continuous with focusRoll/beamAtten")
                elseif sub == "ricochet" then
                    assert(rw.bouncesAllSolids and rw.maxBounces >= 2 and rw.maxBounces <= 6, "ricochet must have bouncesAllSolids & maxBounces in [2..6]")
                elseif sub == "grenade" then
                    assert(rw.explosive and rw.fuseTime > 0 and rw.blastRadius > 0, "grenade must carry explosive fuse/radius")
                elseif sub == "mine" then
                    assert(rw.explosive and rw.triggerRadius > 0 and rw.armDelay > 0, "mine must carry triggerRadius & armDelay")
                end
            end
            local legacyAlias = ItemFactory.makeWeapon(9599, 1, 1.0, false, "ranged", "laser", 1, 3.0)
            assert(legacyAlias.sub == "plasma" and legacyAlias.projectileType == "energy", "Legacy forcedSub='laser' must alias to 'plasma'")
            local migState = GameState.new(9598)
            migState.weaponSlots[1] = { id = 1, slotType = "weapon", kind = "ranged", sub = "laser", level = 1, value = 65 }
            GameState.normalizeLoaded(migState)
            assert(migState.weaponSlots[1].sub == "plasma", "normalizeLoaded must migrate legacy sub='laser' -> 'plasma'")

            -- (2) Continuous Beam Laser: instant hit, distance attenuation (near > far), 0 recoil, 0 knockback, wall occlusion
            local w55 = { W = 50, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                tiles = WorldGrid.newByteGrid(50, 30), bg = WorldGrid.newByteGrid(50, 30) }
            for tx = 0, 49 do WorldGrid.setTile(w55, tx, 20, Tiles.ID.ROCK) end
            local beamState = GameState.new(9510)
            local beamPlayer = PlayerStats.newPlayer(beamState)
            beamPlayer.x = 100; beamPlayer.y = 20 * 32; beamPlayer.vx = 0; beamPlayer.vy = 0; beamPlayer.energy = beamPlayer.maxEnergy
            local beamWpn = ItemFactory.makeWeapon(9511, 1, 1.0, false, "ranged", "laser_beam", 1, 3.0)
            local nearT = CreatureMod.GearlessCreature.new({ x = 220, y = 20 * 32, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
            local farT = CreatureMod.GearlessCreature.new({ x = 620, y = 20 * 32, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
            nearT:recalculateStats(); nearT.hp = nearT.maxHP
            farT:recalculateStats(); farT.hp = farT.maxHP
            local nearCtx = { world = w55, players = { { player = beamPlayer, state = beamState } }, enemies = { nearT }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            local farCtx = { world = w55, players = { { player = beamPlayer, state = beamState } }, enemies = { farT }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            PlayerCombat.updateContinuousBeam(nearCtx, beamState, beamPlayer, beamWpn, Constants.LASER_BEAM_WINDUP, 0, nil, CreatureAI.damageCreature)
            local nearLost = nearT.maxHP - nearT.hp
            assert(nearLost > 0 and beamPlayer.vx == 0 and nearT.vx == 0 and beamPlayer.activeBeam and beamPlayer.activeBeam.hit and beamPlayer.activeBeam.charging == false,
                "Beam Laser must ignite after warm-up and hit instantly with 0 recoil and 0 knockback")
            beamPlayer.energy = beamPlayer.maxEnergy; beamPlayer.vx = 0
            local nearBeforeTick = nearT.hp
            PlayerCombat.updateContinuousBeam(nearCtx, beamState, beamPlayer, beamWpn, 0.1, 0, nil, CreatureAI.damageCreature)
            local nearTickLost = nearBeforeTick - nearT.hp
            beamPlayer.energy = beamPlayer.maxEnergy; beamPlayer.vx = 0
            PlayerCombat.updateContinuousBeam(farCtx, beamState, beamPlayer, beamWpn, 0.1, 0, nil, CreatureAI.damageCreature)
            local farLost = farT.maxHP - farT.hp
            assert(farLost > 0 and nearTickLost > farLost * 1.15, "Beam Laser must attenuate damage with distance (near=" .. tostring(nearTickLost) .. ", far=" .. tostring(farLost) .. ")")
            -- Solid wall blocks beam
            WorldGrid.setTile(w55, 5, 19, Tiles.ID.ROCK)
            WorldGrid.setTile(w55, 5, 18, Tiles.ID.ROCK)
            local wallHp0 = nearT.hp
            PlayerCombat.updateContinuousBeam(nearCtx, beamState, beamPlayer, beamWpn, 0.1, 0, nil, CreatureAI.damageCreature)
            assert(nearT.hp == wallHp0, "Solid wall must occlude Beam Laser")
            WorldGrid.setTile(w55, 5, 19, Tiles.ID.EMPTY)
            WorldGrid.setTile(w55, 5, 18, Tiles.ID.EMPTY)

            -- (3) Physical Blast Wave: falloff, LOS wall occlusion, self-damage ON + upward rocket-jump impulse, ally protected, BRITTLE_ROCK shatter, mine chain reaction
            local bState = GameState.new(9520); bState.playerId = "shooter"; bState.partyId = "alpha"
            local aState = GameState.new(9521); aState.playerId = "ally"; aState.partyId = "alpha"
            local shooter = PlayerStats.newPlayer(bState); shooter.x = 300; shooter.y = 20 * 32; shooter.maxHP = 500; shooter.hp = 500; shooter.vx = 0; shooter.vy = 0
            local ally = PlayerStats.newPlayer(aState); ally.x = 330; ally.y = 20 * 32; ally.hp = ally.maxHP
            local eClose = CreatureMod.GearlessCreature.new({ x = 320, y = 20 * 32, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
            local eFar = CreatureMod.GearlessCreature.new({ x = 420, y = 20 * 32, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
            local eWall = CreatureMod.GearlessCreature.new({ x = 220, y = 20 * 32, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
            eClose:recalculateStats(); eClose.hp = eClose.maxHP
            eFar:recalculateStats(); eFar.hp = eFar.maxHP
            eWall:recalculateStats(); eWall.hp = eWall.maxHP
            WorldGrid.setTile(w55, 8, 19, Tiles.ID.ROCK) -- x=256..288 blocks eWall at 220
            WorldGrid.setTile(w55, 8, 18, Tiles.ID.ROCK)
            WorldGrid.setTile(w55, 10, 17, Tiles.ID.BRITTLE_ROCK) -- overhead block shattered by blast without occluding eClose/eFar
            local chainMine = { x = 335, y = 20 * 32 - 20, isMine = true, shootable = true, planted = true, armTimer = 0, warheadEnergy = 50, owner = shooter, faction = Factions.ID.CORPORATE, life = 10 }
            local exCtx = { world = w55, players = { { player = shooter, state = bState }, { player = ally, state = aState } }, enemies = { eClose, eFar, eWall }, guards = {}, projectiles = { chainMine }, particles = {}, texts = {}, fx = {}, loot = {}, tileDeltas = {} }
            local sHp0 = shooter.hp
            local aHp0 = ally.hp
            Explosions.detonate(exCtx, bState, shooter, { x = 300, y = 20 * 32 - 4, totalDamageEnergy = 200, pen = 5, radius = 140, owner = shooter, faction = Factions.ID.CORPORATE }, nil)
            assert(shooter.hp < sHp0 and shooter.vy < -20, "Explosion must deal self-damage AND impart upward rocket-jump impulse to shooter")
            assert(ally.hp == aHp0, "Explosion must protect allied Party members from friendly fire")
            assert((eClose.maxHP - eClose.hp) > (eFar.maxHP - eFar.hp) and eFar.hp < eFar.maxHP, "Explosion must apply radial distance falloff")
            assert(eWall.hp == eWall.maxHP, "Solid wall must occlude explosion blast wave")
            assert(WorldGrid.getTile(w55, 10, 17) == Tiles.ID.EMPTY, "Explosion must shatter nearby BRITTLE_ROCK")
            assert(chainMine.forceDetonate == true, "Explosion must chain-detonate shootable mine within radius & LOS")

            -- (4) Ricochet Disk bounces off normal ROCK wall (not just BOUNCY_WALL)
            local rWorld = { W = 30, H = 20, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                tiles = WorldGrid.newByteGrid(30, 20), bg = WorldGrid.newByteGrid(30, 20) }
            for ty = 0, 19 do WorldGrid.setTile(rWorld, 15, ty, Tiles.ID.ROCK) end
            local rProj = { x = 14.5 * 32, y = 10 * 32, vx = 500, vy = 0, grav = 0, drag = 0, r = 5, projectileType = "ricochet", bouncesAllSolids = true, maxBounces = 4, restitution = 0.9, owner = shooter, faction = Factions.ID.CORPORATE, life = 5 }
            local rCtx = { world = rWorld, players = {}, enemies = {}, guards = {}, projectiles = { rProj }, particles = {}, texts = {}, fx = {}, loot = {} }
            Projectiles.updateAll(rCtx, bState, shooter, 0.05, nil)
            assert(#rCtx.projectiles == 1 and rProj.bounces == 1 and rProj.vx < 0, "Ricochet disk must bounce off normal ROCK wall")

            -- (5) Grenade fuse, Rocket thrust & interception, Homing finite turn, Mine stick/proximity/cap
            local gProj = { x = 200, y = 200, vx = 0, vy = 0, grav = 0, drag = 0, r = 5, projectileType = "grenade", explosive = true, bouncesAllSolids = true, fuse = 0.02, warheadEnergy = 60, blastRadius = 90, owner = shooter, faction = Factions.ID.CORPORATE, life = 5 }
            local gCtx = { world = rWorld, players = {}, enemies = {}, guards = {}, projectiles = { gProj }, particles = {}, texts = {}, fx = {}, loot = {} }
            Projectiles.updateAll(gCtx, bState, shooter, 0.05, nil)
            assert(#gCtx.projectiles == 0 and #gCtx.fx >= 1, "Grenade must detonate when fuse expires")

            local rkProj = { x = 100, y = 200, vx = 200, vy = 0, grav = Constants.GRAVITY, drag = 0, r = 5.5, projectileType = "rocket", explosive = true, detonateOnSolid = true, shootable = true, rocketThrust = 1950, rocketFuel = 1.0, warheadEnergy = 80, blastRadius = 100, owner = shooter, faction = Factions.ID.CORPORATE, life = 5 }
            local rkCtx = { world = rWorld, players = {}, enemies = {}, guards = {}, projectiles = { rkProj }, particles = {}, texts = {}, fx = {}, loot = {} }
            Projectiles.updateAll(rkCtx, bState, shooter, 0.05, nil)
            assert(rkProj.vx > 260 and rkProj.rocketFuel < 1.0, "Rocket must accelerate forward while burning rocketFuel under gravity")
            local interceptBullet = { x = rkProj.x - 4, y = rkProj.y, vx = 600, vy = 0, grav = 0, drag = 0, r = 4, owner = eClose, faction = Factions.ID.HOSTILE, life = 2 }
            rkCtx.projectiles[#rkCtx.projectiles + 1] = interceptBullet
            Projectiles.updateAll(rkCtx, bState, shooter, 0.02, nil)
            assert(rkProj.forceDetonate == true, "Mid-air shootable rocket must trigger forceDetonate when intercepted")

            local hmTarget = CreatureMod.GearlessCreature.new({ x = 350, y = 140, level = 1, baseHP = 200, baseMass = 100, faction = Factions.ID.HOSTILE })
            hmTarget:recalculateStats(); hmTarget.hp = hmTarget.maxHP
            local hmProj = { x = 100, y = 200, vx = 300, vy = 0, grav = 0, drag = 0, r = 5, projectileType = "homing", homing = true, armTimer = 0, turnAccel = 1350, rocketThrust = 1200, rocketFuel = 1.5, explosive = true, detonateOnSolid = true, shootable = true, owner = shooter, faction = Factions.ID.CORPORATE, life = 5 }
            local hmCtx = { world = rWorld, players = {}, enemies = { hmTarget }, guards = {}, projectiles = { hmProj }, particles = {}, texts = {}, fx = {}, loot = {} }
            Projectiles.updateAll(hmCtx, bState, shooter, 0.05, nil)
            assert(hmProj.vy < -10, "Homing missile must steer smoothly upward toward forward-cone hostile via finite turnAccel")

            -- Mine cap (max 4 active per owner) + proximity trigger
            local mineWpn = ItemFactory.makeWeapon(9530, 1, 1.0, false, "ranged", "mine", 1, 3.0)
            local mCtx = { world = rWorld, players = { { player = shooter, state = bState } }, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            shooter.x = 100; shooter.y = 200
            for _ = 1, 5 do
                shooter.energy = shooter.maxEnergy
                PlayerCombat.firePrimary(mCtx, bState, shooter, mineWpn, 0, nil, nil, true)
            end
            assert(mCtx.projectiles[1].forceDetonate == true, "Placing a 5th mine must flag oldest mine to detonate (MINE_MAX_ACTIVE_PER_OWNER = 4)")
            local proxEnemy = CreatureMod.GearlessCreature.new({ x = 220, y = 300, level = 1, baseHP = 200, baseMass = 100, faction = Factions.ID.HOSTILE })
            proxEnemy:recalculateStats(); proxEnemy.hp = proxEnemy.maxHP
            local plantedMine = { x = 210, y = 300, vx = 0, vy = 0, grav = 0, r = 6, isMine = true, planted = true, armTimer = 0, triggerRadius = 48, explosive = true, shootable = true, warheadEnergy = 120, blastRadius = 110, owner = shooter, faction = Factions.ID.CORPORATE, life = 30 }
            local pCtx = { world = rWorld, players = {}, enemies = { proxEnemy }, guards = {}, projectiles = { plantedMine }, particles = {}, texts = {}, fx = {}, loot = {} }
            Projectiles.updateAll(pCtx, bState, shooter, 0.05, nil)
            assert(#pCtx.projectiles == 0 and proxEnemy.hp < proxEnemy.maxHP, "Armed planted mine must detonate on hostile proximity")
        end

        -- 56. v0.30.1 Pass 2: Bomber Probe, Raider/Guard 8-Weapon Parity, Tutorial Weapon Racks & Updated AI Training Regime
        do
            local CreaturesReg = require("src.config.creatures")
            local ItemsData = require("src.config.items_data")
            local GuardAI = require("src.entities.guard_ai")
            local TestArenaGenerator = require("src.world.test_arena_generator")
            local Interactions = require("src.game.interactions")
            local Factions = require("src.config.factions")

            -- (1) Bomber Probe: Newtonian invariants, proximity arm fuse, death detonation & hostile chain-blast
            local bWorld = { W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
                spawnMarkers = {
                    { x = 300, y = 20 * 32 - 12, kind = "bomber_probe", levelOverride = 1 },
                    { x = 340, y = 20 * 32, kind = "raider", levelOverride = 1 },
                } }
            for tx = 0, 39 do WorldGrid.setTile(bWorld, tx, 20, Tiles.ID.ROCK) end
            local spawned56 = EnemySpawner.populatePlanet(bWorld, { x = 0, y = 0, planetSeed = 9601 })
            local bomber, nearbyRaider = spawned56[1], spawned56[2]
            assert(bomber.kind == "bomber_probe" and bomber.flying and bomber.gravityScale == 1.0 and bomber.jumpVel == 0 and bomber.maxFuel == Constants.FLY_FUEL_MAX,
                "bomber_probe must inherit 100% Newtonian Probe invariants")
            local bpState = GameState.new(9602)
            local bpPlayer = PlayerStats.newPlayer(bpState)
            bpPlayer.x = 320; bpPlayer.y = 20 * 32; bpPlayer.maxHP = 500; bpPlayer.hp = 500
            local bpCtx = { world = bWorld, players = { { player = bpPlayer, state = bpState } }, localPlayer = bpPlayer, enemies = { bomber, nearbyRaider }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            local rHp0 = nearbyRaider.hp
            CreatureAI.updateAll(bpCtx, bpState, bpPlayer, 0.05, nil)
            assert(bomber.detonateTimer == nil, "Full-HP bomber_probe must hold voluntary fuse when only 1 target & close ally are in blast radius")
            -- When critically wounded (< 35% HP), bomber_probe arms and detonates (damaging BOTH player and nearby enemy via damageAll!)
            bomber.hp = bomber.maxHP * 0.25
            CreatureAI.updateAll(bpCtx, bpState, bpPlayer, 0.05, nil)
            assert(bomber.detonateTimer ~= nil and bomber.detonateTimer > 0, "bomber_probe must arm proximity fuse when hostile is within trigger dist")
            local pHpBeforeBoom = bpPlayer.hp
            CreatureAI.updateAll(bpCtx, bpState, bpPlayer, Constants.BOMBER_PROBE_FUSE + 0.05, nil)
            assert(bomber._detonated == true and bomber.hp <= 0, "bomber_probe must detonate when arm fuse expires")
            assert(bpPlayer.hp < pHpBeforeBoom and nearbyRaider.hp < rHp0, "bomber_probe detonation must damage BOTH player and nearby enemy (damageAll chain reaction)")

            -- Death detonation without double-detonating
            local bomber2 = EnemySpawner.populatePlanet({ W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
                spawnMarkers = { { x = 300, y = 20 * 32 - 12, kind = "bomber_probe", levelOverride = 1 } } }, { x = 0, y = 0, planetSeed = 9603 })[1]
            local fxBefore = #bpCtx.fx
            bpCtx.enemies = { bomber2 }
            CreatureAI.damageCreature(bpCtx, bpState, bpPlayer, bomber2, 9999, 0, 0, "kinetic", nil, 100, 10, false, bpPlayer)
            assert(bomber2._detonated == true and #bpCtx.fx > fxBefore, "Killing bomber_probe must trigger death detonation")
            local fxAfter = #bpCtx.fx
            CreatureAI.damageCreature(bpCtx, bpState, bpPlayer, bomber2, 9999, 0, 0, "kinetic", nil, 100, 10, false, bpPlayer)
            assert(#bpCtx.fx == fxAfter, "bomber_probe must never double-detonate")

            -- (2) Raiders & Guards roll ALL 8 weapon archetypes + continuous beam + safe explosive retreat
            local seenRaiderSubs, seenGuardSubs = {}, {}
            for s = 1, 80 do
                local rw = { W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
                    tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30),
                    spawnMarkers = { { x = 300, y = 20 * 32, kind = "raider", levelOverride = 1 } },
                    portals = { { x = 300, y = 20 * 32 } } }
                local rs = EnemySpawner.populatePlanet(rw, { x = 0, y = 0, planetSeed = 3000 + s * 17 })
                if rs[1] and rs[1].weapon then seenRaiderSubs[rs[1].weapon.sub] = true end
                local gs = EnemySpawner.spawnLandingGuards(rw, { x = 0, y = 0, planetSeed = 4000 + s * 23 })
                for _, g in ipairs(gs) do if g.weapon then seenGuardSubs[g.weapon.sub] = true end end
            end
            for _, spec in ipairs(ItemsData.RANGED_TYPES) do
                assert(seenRaiderSubs[spec.sub], "Raiders must roll weapon archetype '" .. spec.sub .. "'")
                assert(seenGuardSubs[spec.sub], "Landing Guards must roll weapon archetype '" .. spec.sub .. "'")
            end

            -- Raider continuous laser_beam hits Player with 0 recoil & sets activeBeam; Guard unsafe explosive check
            local beamRaider = CreatureMod.GearedCreature.new({
                x = 180, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 200, baseMass = 100,
                faction = Factions.ID.HOSTILE, tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                weapon = ItemFactory.makeWeapon(9610, 1, 1.0, false, "ranged", "laser_beam", 1, 3.0),
            })
            beamRaider:recalculateStats(); beamRaider.hp = beamRaider.maxHP; beamRaider.energy = beamRaider.maxEnergy; beamRaider.vx = 0
            local targetPState = GameState.new(9611)
            local targetP = PlayerStats.newPlayer(targetPState); targetP.x = 320; targetP.y = 20 * 32; targetP.maxHP = 500; targetP.hp = 500
            local rBeamCtx = { world = bWorld, players = { { player = targetP, state = targetPState } }, localPlayer = targetP, enemies = { beamRaider }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            PlayerCombat.updateContinuousBeam(rBeamCtx, targetPState, beamRaider, beamRaider.weapon, 0.1, 0, nil, CreatureAI.damageCreature)
            assert(targetP.hp == 500 and (beamRaider.windupTimer or 0) > 0 and beamRaider.activeBeam ~= nil and beamRaider.activeBeam.charging == true,
                "Raider Beam Laser must telegraph warm-up before igniting (0 premature damage)")
            PlayerCombat.updateContinuousBeam(rBeamCtx, targetPState, beamRaider, beamRaider.weapon, Constants.LASER_BEAM_WINDUP + 0.1, 0, nil, CreatureAI.damageCreature)
            assert(targetP.hp < 500 and beamRaider.vx == 0 and beamRaider.activeBeam ~= nil and beamRaider.activeBeam.hit and beamRaider.activeBeam.charging == false,
                "Raider continuous Beam Laser must ignite after warm-up, damage player with 0 recoil, and populate activeBeam")
            local rkGuard = CreatureMod.GearedCreature.new({
                x = 200, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 200, baseMass = 100,
                faction = Factions.ID.CORPORATE, tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                weapon = ItemFactory.makeWeapon(9612, 1, 1.0, false, "ranged", "rocket", 1, 3.0),
            })
            rkGuard:recalculateStats()
            assert(AIController.isWeaponUnsafeClose(rkGuard, 40) == true and AIController.isWeaponUnsafeClose(rkGuard, 300) == false,
                "AIController.isWeaponUnsafeClose must guard against point-blank explosive self-fire")
            -- Guard continuous beam damages hostile enemy
            local gBeam = CreatureMod.GearedCreature.new({
                x = 180, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 200, baseMass = 100,
                faction = Factions.ID.CORPORATE, tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                weapon = ItemFactory.makeWeapon(9613, 1, 1.0, false, "ranged", "laser_beam", 1, 3.0),
            })
            gBeam.isGuard = true; gBeam:recalculateStats(); gBeam.hp = gBeam.maxHP; gBeam.energy = gBeam.maxEnergy
            local gTarget = CreatureMod.GearlessCreature.new({ x = 320, y = 20 * 32, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
            gTarget:recalculateStats(); gTarget.hp = gTarget.maxHP
            local gBeamCtx = { world = bWorld, players = {}, enemies = { gTarget }, guards = { gBeam }, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
            PlayerCombat.updateContinuousBeam(gBeamCtx, nil, gBeam, gBeam.weapon, 0.1, 0, nil, nil)
            assert(gTarget.hp == gTarget.maxHP and gBeam.activeBeam and gBeam.activeBeam.charging == true, "Guard Beam Laser must telegraph warm-up before damaging")
            PlayerCombat.updateContinuousBeam(gBeamCtx, nil, gBeam, gBeam.weapon, Constants.LASER_BEAM_WINDUP + 0.1, 0, nil, nil)
            assert(gTarget.hp < gTarget.maxHP and gBeam.activeBeam and gBeam.activeBeam.hit and gBeam.activeBeam.charging == false, "Guard continuous Beam Laser must damage hostile enemy after warm-up")

            -- (3) Tutorial Playground Weapon Test Racks & Bomber Probe
            local tpWorld = TestArenaGenerator.generate(nil)
            assert(tpWorld.weaponRacks and #tpWorld.weaponRacks >= 1, "Tutorial Playground must include Weapon Test Racks")
            local hasTPBomber = false
            for _, mk in ipairs(tpWorld.spawnMarkers or {}) do
                if mk.kind == "bomber_probe" then hasTPBomber = true end
            end
            assert(hasTPBomber, "Tutorial Playground Zone 8 must include a bomber_probe")
            local mockSession = { state = GameState.new(9620), player = nil, _arenaWeaponIdx = 0 }
            mockSession.player = PlayerStats.newPlayer(mockSession.state)
            mockSession.state.activeWeaponSlot = 1
            local cycledSubs = {}
            for _ = 1, #ItemsData.RANGED_TYPES do
                local wpn = Interactions.cycleTestArenaWeapon(mockSession)
                cycledSubs[wpn.sub] = true
                assert(mockSession.player.swapTimer == 0, "Weapon Rack swap must be instant (swapTimer == 0)")
            end
            for _, spec in ipairs(ItemsData.RANGED_TYPES) do
                assert(cycledSubs[spec.sub], "Weapon Rack must cycle through '" .. spec.sub .. "'")
            end

            -- (4) Updated NNSensors (120-in): new channels, truthful flying gravity, zero-NaN beam/bomber & 116->120 Net2Net migration
            local sBrain = NNEngine.newBrain(w)
            local beamActor = CreatureMod.GearedCreature.new({
                x = 200, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 100, baseMass = 100,
                faction = Factions.ID.HOSTILE, tags = { canCrouch = true },
                weapon = ItemFactory.makeWeapon(9630, 1, 1.0, false, "ranged", "laser_beam", 1, 3.0),
            })
            beamActor:recalculateStats(); beamActor.energy = beamActor.maxEnergy
            bomber.hp = bomber.maxHP; bomber.fuel = bomber.maxFuel * 0.25; bomber.detonateTimer = nil; bomber._detonated = false
            NNSensors.encode(bWorld, beamActor, { projectiles = {} }, bomber, true, 100, 0, 100, sBrain)
            for i = 0, 119 do assert(sBrain.inp[i] == sBrain.inp[i], "NNSensors beam encode produced NaN at index " .. i) end
            assert(sBrain.inp[9] == -1.0 and sBrain.inp[13] == 1.0 and sBrain.inp[118] == 1.0 and sBrain.inp[119] > 0.5,
                "NNSensors must encode laser_beam mode/speed and target bomber_probe explosive threat")
            NNSensors.encode(bWorld, bomber, { projectiles = {} }, beamActor, true, -100, 0, 100, sBrain)
            assert(math.abs(sBrain.inp[24]) < 1e-4, "Truthful flying gravity sensor [24] must report 1.0G (0.0), not 0G")
            assert(sBrain.inp[116] < -0.4 and sBrain.inp[117] > 0.5 and sBrain.inp[118] == -1.0,
                "NNSensors must encode flying fuel [116], bomber blast radius [117], and bomber mode [118]")

            -- Live 116->120 Net2Net migration preserves prior outputs (< 1e-5)
            local in116, out12 = {}, {}
            for i = 1, 116 do in116[i] = NNSensors.INPUT_CHANNELS[i] end
            for j = 1, 12 do out12[j] = NNSensors.OUTPUT_CHANNELS[j] end
            local lay116 = NNEngine.buildLayoutFor(116, 44, 32, 12)
            local lay120 = NNEngine.getLayout()
            local w116 = ffi.new("float[?]", lay116.totalParams)
            for i = 0, lay116.totalParams - 1 do w116[i] = math.sin(i * 0.13) * 0.08 end
            for j = 0, 43 do w116[lay116.lnGain + j] = 1.0 end
            local w120 = NNEngine.migrateWeights(w116, lay116, in116, out12, lay120, NNSensors.INPUT_CHANNELS, NNSensors.OUTPUT_CHANNELS)
            local b116 = NNEngine.newBrainForLayout(w116, lay116)
            local b120 = NNEngine.newBrainForLayout(w120, lay120)
            for i = 0, 115 do local v = math.cos(i * 0.27) * 0.5; b116.inp[i] = v; b120.inp[i] = v end
            for i = 116, 119 do b120.inp[i] = 0.85 end
            local o116 = NNEngine.forward(b116)
            local o120 = NNEngine.forward(b120)
            local maxMigDiff = 0
            for j = 0, 11 do maxMigDiff = math.max(maxMigDiff, math.abs(o116[j] - o120[j])) end
            assert(maxMigDiff < 1e-5, "116->120 Net2Net migration must preserve outputs (<1e-5), got " .. tostring(maxMigDiff))

            -- (5) NNTrainer: self-damage never inflates damageDealt, teacher suppresses close rocket & descends low-fuel Probe, 1 fast distill epoch
            local tOut = ffi.new("float[12]")
            local closeTarget = { x = beamActor.x + 40, y = beamActor.y, h = 52, hp = 100, maxHP = 100, vx = 0, vy = 0 }
            beamActor.weapon = ItemFactory.makeWeapon(9631, 1, 1.0, false, "ranged", "rocket", 1, 3.0)
            NNTrainer.queryTeacherAction(bWorld, beamActor, { projectiles = {} }, closeTarget, true, 40, 0, 40, tOut)
            assert(tOut[7] < 0 and tOut[0] < 0, "DAgger teacher must suppress point-blank rocket fire and back away")
            bomber.fuel = bomber.maxFuel * 0.05; bomber.onGround = false; bomber.refueling = false
            NNTrainer.queryTeacherAction(bWorld, bomber, { projectiles = {} }, beamActor, true, 120, -40, 126, tOut)
            assert(bomber.refueling == true and tOut[1] > 0.5, "DAgger teacher must descend low-fuel Newtonian Probe to refuel")

            local selfRkWorld = NNTrainer.buildArenaWorld(701, 1, "frontier_hills", 1, 1.0)
            local selfShooter = CreatureMod.GearedCreature.new({
                x = 240, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 500, baseMass = 100,
                faction = Factions.ID.HOSTILE, tags = { canCrouch = true },
                weapon = ItemFactory.makeWeapon(9632, 1, 1.0, false, "ranged", "grenade", 1, 3.0),
            })
            selfShooter:recalculateStats(); selfShooter.hp = 500; selfShooter.damageDealt = 0; selfShooter.damageTaken = 0
            local selfCtx = { world = selfRkWorld, projectiles = { { x = 240, y = 20 * 32 - 12, vx = 0, vy = 0, r = 5, fuse = 0.01, explosive = true, warheadEnergy = 120, blastRadius = 110, owner = selfShooter, faction = Factions.ID.HOSTILE, life = 5 } }, enemies = {}, guards = {} }
            local selfNN = NNEngine.newBrain(w)
            local dummyOpp = CreatureMod.GearedCreature.new({ x = 600, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.CORPORATE })
            dummyOpp:recalculateStats(); dummyOpp.hp = 500
            NNTrainer.stepBoutTick(selfRkWorld, selfCtx, { selfShooter, dummyOpp }, selfShooter, dummyOpp, selfNN, nil, 1, {}, 1 / 30)
            assert((selfShooter.damageTaken or 0) > 0 and (selfShooter.damageDealt or 0) == 0,
                "Arena blast self-damage must increment damageTaken and NEVER inflate damageDealt")

            local _, dValFit = NNTrainer.runDistillation(1, { fresh = true, episodesPerEpoch = 2, miniBatchEps = 2 })
            assert(dValFit == dValFit, "Updated 8-weapon / bomber_probe DAgger distillation epoch must complete with finite validation score")
        end

        -- 57. v0.30.2 Code Sweep, Guard Priority (Allies > Self > Kills) & Kamikaze Probe Priority (Max Enemy, Min Ally)
        do
            local Factions = require("src.config.factions")
            local GuardAI = require("src.entities.guard_ai")
            local sWorld = NNTrainer.buildArenaWorld(8801, 1, "frontier_hills", 1, 1.0)
            local pState = GameState.new(9701)
            local allyP = PlayerStats.newPlayer(pState); allyP.x = 260; allyP.y = 20 * 32; allyP.maxHP = 100; allyP.hp = 40
            local threat1 = CreatureMod.GearedCreature.new({
                x = 290, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 100, baseMass = 100,
                faction = Factions.ID.HOSTILE, tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
            })
            threat1:recalculateStats(); threat1.hp = 100
            local guard = CreatureMod.GearedCreature.new({
                x = 200, y = 20 * 32, w = 24, h = 52, level = 1, baseHP = 100, baseMass = 100,
                faction = Factions.ID.CORPORATE, tags = { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
                weapon = ItemFactory.makeWeapon(9702, 1, 1.0, false, "ranged", "gun", 1, 3.0),
                brain = require("src.entities.ai_brain").new("guard"),
            })
            guard.isGuard = true; guard.leashPost = { x = 180, y = 20 * 32, range = Constants.GUARD_LEASH_RANGE }
            guard:recalculateStats(); guard.hp = 100; guard.energy = guard.maxEnergy

            -- (1) NNSensors scans ctx.players & prioritizes injured ally over static leashPost in [64..67]
            local sCtx = { world = sWorld, players = { { player = allyP, state = pState } }, enemies = { threat1 }, guards = { guard }, projectiles = {} }
            local sBrain = NNEngine.newBrain(w)
            NNSensors.encode(sWorld, guard, sCtx, threat1, true, 90, 0, 90, sBrain)
            assert(sBrain.inp[67] == 1.0 and sBrain.inp[66] > 0.70,
                "Guard sensor [64..67] must sense endangered ally from ctx.players ahead of leashPost (role=" .. tostring(sBrain.inp[66]) .. ")")
            local threat2 = CreatureMod.GearedCreature.new({ x = 350, y = 20 * 32, level = 1, baseHP = 100, baseMass = 100, faction = Factions.ID.HOSTILE })
            threat2:recalculateStats(); threat2.hp = 100
            sCtx.enemies = { threat1, threat2 }
            NNSensors.encode(sWorld, guard, sCtx, threat1, true, 90, 0, 90, sBrain)
            assert(sBrain.inp[63] == 1.0, "Secondary hostile threat [60..63] must detect second visible enemy")

            -- (2) Shared NNTrainer.resolveCampaignStep steps both Guard and Enemy cleanly
            local savedW = NNTrainer.campaignWeights
            NNTrainer.campaignWeights = w
            local gCmd, gContact = NNTrainer.resolveCampaignStep(sCtx, guard, nil, threat1, true, 90, 0, 90, 1 / 60)
            local eCmd, eContact = NNTrainer.resolveCampaignStep(sCtx, threat1, allyP, allyP, true, -30, 0, 30, 1 / 60)
            NNTrainer.campaignWeights = savedW
            assert(gCmd and gContact and eCmd and eContact, "resolveCampaignStep must drive both Guard and Enemy cleanly")

            -- (3) Guard lexicographic reward order: Allies Alive > Stay Alive > Kill Enemies
            local rOpts = { shapingScale = 0.0 }
            local gBest = NNTrainer.computeEpisodeReward({ isGuard = true, hp = 100, maxHP = 100, damageTaken = 0, damageDealt = 100, enemyKills = 1, _trackedAlly = { hp = 100, maxHP = 100, damageTaken = 0 } }, { hp = 0, maxHP = 100 }, 2, rOpts)
            local gSelfDead = NNTrainer.computeEpisodeReward({ isGuard = true, hp = 0, maxHP = 100, damageTaken = 100, damageDealt = 100, enemyKills = 1, _trackedAlly = { hp = 100, maxHP = 100, damageTaken = 0 } }, { hp = 0, maxHP = 100 }, 2, rOpts)
            local gAllyDead = NNTrainer.computeEpisodeReward({ isGuard = true, hp = 100, maxHP = 100, damageTaken = 0, damageDealt = 100, enemyKills = 1, _trackedAlly = { hp = 0, maxHP = 100, damageTaken = 100 } }, { hp = 0, maxHP = 100 }, 2, rOpts)
            assert(gBest > gSelfDead and gSelfDead > gAllyDead,
                string.format("Guard reward must strictly rank Allies Alive > Stay Alive > Kill Enemies (%.1f > %.1f > %.1f)", gBest, gSelfDead, gAllyDead))
            local foundAlly, _, _, foundThreat = AIController.findEndangeredAlly(guard, sCtx, sWorld)
            assert(foundAlly == allyP and foundThreat == threat1, "findEndangeredAlly must return threatened player ally and attacker")
            local tBuf = ffi.new("float[12]")
            NNTrainer.queryTeacherAction(sWorld, guard, sCtx, threat1, true, 90, 0, 90, tBuf)
            assert(tBuf[0] == tBuf[0], "Guard DAgger teacher output must be finite")

            -- (4) Kamikaze Probe reward order: 2 enemies > 1 enemy > wasted death > ally friendly-fire; zero death penalty on hit
            local bDouble = NNTrainer.computeEpisodeReward({ kind = "bomber_probe", aiBehavior = "flying_bomber", hp = 0, maxHP = 65, damageDealt = 200, enemyKills = 2, allyDamageDealt = 0, allyKills = 0, _trackedAlly = { maxHP = 100 } }, { hp = 0, maxHP = 100 }, 2, rOpts)
            local bSingle = NNTrainer.computeEpisodeReward({ kind = "bomber_probe", aiBehavior = "flying_bomber", hp = 0, maxHP = 65, damageDealt = 100, enemyKills = 1, allyDamageDealt = 0, allyKills = 0, _trackedAlly = { maxHP = 100 } }, { hp = 0, maxHP = 100 }, 2, rOpts)
            local bWasted = NNTrainer.computeEpisodeReward({ kind = "bomber_probe", aiBehavior = "flying_bomber", hp = 0, maxHP = 65, damageDealt = 0, enemyKills = 0, allyDamageDealt = 0, allyKills = 0, _trackedAlly = { maxHP = 100 } }, { hp = 100, maxHP = 100 }, 2, rOpts)
            local bHitAlly = NNTrainer.computeEpisodeReward({ kind = "bomber_probe", aiBehavior = "flying_bomber", hp = 0, maxHP = 65, damageDealt = 100, enemyKills = 1, allyDamageDealt = 100, allyKills = 1, _trackedAlly = { maxHP = 100 } }, { hp = 0, maxHP = 100 }, 2, rOpts)
            assert(bDouble > bSingle and bSingle > 0 and bSingle > bWasted and bWasted > bHitAlly,
                string.format("Kamikaze reward must rank 2E > 1E > 0 > wasted > allyKill (%.1f > %.1f > %.1f > %.1f)", bDouble, bSingle, bWasted, bHitAlly))

            -- Cluster centroid & ally avoidance check
            local bomberU = CreatureMod.GearlessCreature.new({ x = 100, y = 300, w = 28, h = 24, level = 1, baseHP = 65, baseMass = 65, faction = Factions.ID.HOSTILE })
            bomberU.kind = "bomber_probe"; bomberU.aiBehavior = "flying_bomber"; bomberU.flying = true; bomberU:recalculateStats()
            local hA = CreatureMod.GearlessCreature.new({ x = 300, y = 300, level = 1, baseHP = 100, baseMass = 100, faction = Factions.ID.CORPORATE })
            local hB = CreatureMod.GearlessCreature.new({ x = 380, y = 300, level = 1, baseHP = 100, baseMass = 100, faction = Factions.ID.CORPORATE })
            local alNear = CreatureMod.GearlessCreature.new({ x = 260, y = 300, level = 1, baseHP = 100, baseMass = 100, faction = Factions.ID.HOSTILE })
            hA:recalculateStats(); hA.hp = 100; hB:recalculateStats(); hB.hp = 100; alNear:recalculateStats(); alNear.hp = 100
            local cCtx = { world = sWorld, enemies = { bomberU, alNear }, guards = { hA, hB }, projectiles = {} }
            local gx, _ = AIController.computeBomberDiveGoal(sWorld, bomberU, cCtx, hA)
            assert(gx > 340, "Bomber dive goal must shift toward enemy cluster centroid (340) and away from left ally (got " .. tostring(gx) .. ")")

            -- (5) Static sweep guard: guard_ai.lua has no unused Formulas/CreatureMod/NNEngine requires
            local gf = io.open("src/entities/guard_ai.lua", "r")
            assert(gf ~= nil, "Could not open guard_ai.lua")
            local gSrc = gf:read("*a"); gf:close()
            assert(not gSrc:match("local Formulas%s*="), "guard_ai.lua must not keep unused Formulas require")
            assert(not gSrc:match("local CreatureMod%s*="), "guard_ai.lua must not keep unused CreatureMod require")
            assert(not gSrc:match("local NNEngine%s*="), "guard_ai.lua must not keep unused NNEngine require")
        end
        end)

        -- Restore original trained checkpoint in BOTH local dir and love.filesystem (always runs via pcall!)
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
        assert(_ckOk, _ckErr)
    end

    -- 58. v0.30.3 Playground Respawns, Shooting Targets, Beam Laser Rebalance & Audio Throttle
    do
        local TestArenaGenerator = require("src.world.test_arena_generator")
        local Interactions = require("src.game.interactions")
        local LootAndChests = require("src.entities.loot_and_chests")
        local CreatureAI = require("src.entities.creature_ai")
        local AssetLoader = require("src.assets.asset_loader")
        local Session = require("src.game.session")
        local Factions = require("src.config.factions")

        -- (1) Beam Laser v0.31.4 rework: full 1.0 efficiency, Gun-parity attenuation (0.0014), 1.8x charge-burst, 1.25s warm-up telegraph, overheat lockout & silenced 60 Hz popup spam
        assert(Constants.LASER_BEAM_EFFICIENCY == 1.0 and Constants.LASER_BEAM_CHARGE_MULT == 1.8
            and Constants.LASER_BEAM_WINDUP == 1.25 and Constants.LASER_BEAM_ATTENUATION == 0.0014,
            "Beam Laser must use full 1.0 efficiency, 1.8x charge burst, 1.25s warm-up, and Gun-parity attenuation 0.0014")
        local bw = { W = 50, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
            tiles = WorldGrid.newByteGrid(50, 30), bg = WorldGrid.newByteGrid(50, 30) }
        for tx = 0, 49 do WorldGrid.setTile(bw, tx, 20, Tiles.ID.ROCK) end
        local bs = GameState.new(9801)
        local bp = PlayerStats.newPlayer(bs)
        bp.x = 100; bp.y = 20 * 32; bp.energy = bp.maxEnergy
        local beamW = ItemFactory.makeWeapon(9802, 1, 1.0, false, "ranged", "laser_beam", 1, 3.0)
        local bt = CreatureMod.GearlessCreature.new({ x = 220, y = 20 * 32, level = 1, baseHP = 1000, baseMass = 100, faction = Factions.ID.HOSTILE })
        bt:recalculateStats(); bt.hp = bt.maxHP
        local bCtx = { world = bw, players = { { player = bp, state = bs } }, localPlayer = bp, enemies = { bt }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        -- Warm-up telegraph (0.5s < 1.25s): zero Charge spent, zero damage, active sightline
        local hp0 = bt.hp
        local en0 = bp.energy
        PlayerCombat.updateContinuousBeam(bCtx, bs, bp, beamW, 0.50, 0, nil, CreatureAI.damageCreature)
        assert(bt.hp == hp0 and bp.energy == en0 and bp.activeBeam and bp.activeBeam.charging == true and (bp.windupTimer or 0) > 0,
            "Beam Laser warm-up must deal 0 dmg, spend 0 Charge, and show charging sightline")
        -- Finish warm-up (0.80s -> total 1.30s >= 1.25s): ignites immediately at full 100% power!
        PlayerCombat.updateContinuousBeam(bCtx, bs, bp, beamW, 0.80, 0, nil, CreatureAI.damageCreature)
        assert(bp._beamIgnited == true and bp.activeBeam and bp.activeBeam.charging == false and bt.hp < hp0 and bp.energy < en0,
            "Beam Laser must ignite immediately at full power once warm-up finishes")
        -- Sub-interval tick emits no popup until LASER_BEAM_TICK_INTERVAL accumulates
        bCtx.texts = {}
        bp._beamAccum = 0; bp._beamShownDmg = 0
        bp.energy = bp.maxEnergy
        PlayerCombat.updateContinuousBeam(bCtx, bs, bp, beamW, 0.02, 0, nil, CreatureAI.damageCreature)
        assert(#bCtx.texts == 0, "Beam Laser must NOT emit floating popup on every sub-interval tick")
        -- Popup emits cleanly once accumulated dt reaches LASER_BEAM_TICK_INTERVAL
        for _ = 1, 6 do
            bp.energy = bp.maxEnergy
            PlayerCombat.updateContinuousBeam(bCtx, bs, bp, beamW, 0.02, 0, nil, CreatureAI.damageCreature)
        end
        assert(#bCtx.texts >= 1, "Beam Laser must emit aggregated popup on LASER_BEAM_TICK_INTERVAL")
        -- Overheat lockout prevents 0%-Charge infinite trickle fire
        bp.energy = 0.2
        local okLow = PlayerCombat.updateContinuousBeam(bCtx, bs, bp, beamW, 0.05, 0, nil, CreatureAI.damageCreature)
        assert(okLow == false and bp._beamOverheated == true, "Beam Laser must enter overheat lockout when Charge drains")
        bp.energy = bp.maxEnergy * (Constants.LASER_BEAM_RESTART_CHARGE_RATIO - 0.05)
        assert(PlayerCombat.updateContinuousBeam(bCtx, bs, bp, beamW, 0.05, 0, nil, CreatureAI.damageCreature) == false,
            "Overheated Beam Laser must refuse restart below LASER_BEAM_RESTART_CHARGE_RATIO")
        bp.energy = bp.maxEnergy * (Constants.LASER_BEAM_RESTART_CHARGE_RATIO + 0.05)
        assert(PlayerCombat.updateContinuousBeam(bCtx, bs, bp, beamW, 0.05, 0, nil, CreatureAI.damageCreature) == true and not bp._beamOverheated,
            "Beam Laser must clear overheat once recharged past LASER_BEAM_RESTART_CHARGE_RATIO")

        -- (2) Audio volume & rate-limit throttling
        assert(Constants.SFX_VOLUME <= 0.45 and Constants.MUSIC_VOLUME <= 0.20,
            "Audio volumes must stay comfortably attenuated (SFX <= 0.45, Music <= 0.20)")
        local playCount = 0
        local mockSrc = { stop = function() end, play = function() playCount = playCount + 1 end, setVolume = function() end }
        local mockAssets = { sfx = { hit = mockSrc, beam = mockSrc, laser = mockSrc, target_hit = mockSrc }, _sfxLastPlayed = {} }
        local r1 = AssetLoader.playSound(mockAssets, "hit")
        local r2 = AssetLoader.playSound(mockAssets, "hit")
        assert(r1 == true, "First hit SFX must play")
        if love and love.timer and love.timer.getTime then
            assert(r2 == false and playCount == 1, "Back-to-back hit SFX within min interval must be throttled")
        end

        -- (3) Upgraded Tutorial Playground: Zone 9 range, targets, consoles & quick-warp portals
        local sess = Session.new(nil)
        assert(sess:enterTestArena() == true, "enterTestArena must succeed")
        local aw = sess.ctx.world
        assert(aw.targetDummies and #aw.targetDummies >= 9, "Playground must include >= 9 shooting target specs")
        assert(aw.arenaConsoles and #aw.arenaConsoles >= 3, "Playground must include respawn & guard consoles")
        local hasWarpOut, hasWarpBack, hasPatrol, hasArmored = false, false, false, false
        for _, pt in ipairs(aw.portals or {}) do
            if pt.id == "arena_to_range" and pt.warpTo then hasWarpOut = true end
            if pt.id == "arena_to_spawn" and pt.warpTo then hasWarpBack = true end
        end
        for _, sp in ipairs(aw.targetDummies) do
            if sp.mode == "patrol" then hasPatrol = true end
            if sp.armorLevel then hasArmored = true end
        end
        assert(hasWarpOut and hasWarpBack and hasPatrol and hasArmored,
            "Playground must provide Spawn<->Range quick-warp, patrol rail target, and armored target")

        -- (4) Target Dummy live DPS, Newtonian motion, auto-repair & zero-loot fast respawn
        local patrolDummy, postDummy = nil, nil
        for _, en in ipairs(sess.ctx.enemies) do
            if en.isTargetDummy and en.dummyMode == "patrol" then patrolDummy = en end
            if en.isTargetDummy and en.dummyMode == "post" and not en.armor then postDummy = en end
        end
        assert(patrolDummy and postDummy, "Spawned playground must contain patrol and post dummies")
        assert(patrolDummy.gravityScale == 1.0 and patrolDummy.jumpVel == 0, "Target dummy must obey gravity with jumpVel == 0")
        local pdStartX = patrolDummy.x
        for _ = 1, 20 do CreatureAI.updateAll(sess.ctx, sess.state, sess.player, 1 / 30, nil) end
        assert(math.abs(patrolDummy.x - pdStartX) > 10, "Moving rail patrol target must travel along its rail")
        CreatureAI.damageCreature(sess.ctx, sess.state, sess.player, postDummy, 40, 0, 0, "kinetic", nil, 1, 0, false, sess.player)
        CreatureAI.updateAll(sess.ctx, sess.state, sess.player, 1 / 30, nil)
        assert((postDummy._lastHitDmg or 0) > 0 and (postDummy._liveDps or 0) > 0,
            "Target dummy must record _lastHitDmg and _liveDps (hp=" .. tostring(postDummy.hp) .. ", last=" .. tostring(postDummy._lastHitDmg) .. ", dps=" .. tostring(postDummy._liveDps) .. ")")
        for _ = 1, 130 do CreatureAI.updateAll(sess.ctx, sess.state, sess.player, 1 / 30, nil) end
        assert(postDummy.hp == postDummy.maxHP, "Idle target dummy must auto-repair after 4.0s")
        -- Destroy target dummy -> queues fast respawn with zero loot drops
        local loot0 = #sess.ctx.loot
        CreatureAI.damageCreature(sess.ctx, sess.state, sess.player, postDummy, 99999, 0, 0, "kinetic", nil, 100, 0, false, sess.player)
        assert(#sess.ctx.loot == loot0, "Destroying a target dummy must drop zero loot")
        CreatureAI.updateAll(sess.ctx, sess.state, sess.player, 1 / 30, nil)
        local cntBefore = #sess.ctx.enemies
        LootAndChests.updateZoneRespawns(sess.ctx, Constants.TEST_ARENA_TARGET_RESPAWN_SECONDS + 0.1)
        assert(#sess.ctx.enemies == cntBefore + 1, "Destroyed target dummy must auto-respawn inside Tutorial Playground")

        -- (5) Playground enemy auto-respawn + Respawn Console + Guard Console (capped at 2)
        local z8Enemy = nil
        for _, en in ipairs(sess.ctx.enemies) do
            if not en.isTargetDummy and en._spawnMarker then z8Enemy = en break end
        end
        assert(z8Enemy ~= nil, "Playground must have respawnable Zone 8 enemy")
        local q0 = #(sess.ctx.respawnQueue or {})
        CreatureAI.damageCreature(sess.ctx, sess.state, sess.player, z8Enemy, 99999, 0, 0, "kinetic", nil, 100, 0, false, sess.player)
        assert(#sess.ctx.respawnQueue == q0 + 1, "Killing a Zone 8 playground enemy must queue respawn")
        CreatureAI.updateAll(sess.ctx, sess.state, sess.player, 1 / 30, nil)
        local enBefore = #sess.ctx.enemies
        LootAndChests.updateZoneRespawns(sess.ctx, Constants.TEST_ARENA_RESPAWN_SECONDS + 0.1)
        assert(#sess.ctx.enemies == enBefore + 1, "Zone 8 playground enemy must auto-respawn after TEST_ARENA_RESPAWN_SECONDS")
        WorldGrid.setTile(aw, 105, 47, Tiles.ID.EMPTY)
        Interactions.respawnTestArenaEntities(sess)
        assert(WorldGrid.getTile(aw, 105, 47) == Tiles.ID.BRITTLE_ROCK, "Respawn console must restore shattered BRITTLE_ROCK")
        Interactions.spawnTestArenaGuard(sess)
        Interactions.spawnTestArenaGuard(sess)
        Interactions.spawnTestArenaGuard(sess)
        assert(#sess.ctx.guards == 2, "Playground guard console must cap friendly guards at 2")
    end

    -- 59. v0.30.4 Battlefield Weapon Balance, Friendly Warhead Protection, Stabilized Rockets/Homing & 3v3 Squad Training
    do
        local ffi = require("ffi")
        local Projectiles = require("src.entities.projectiles")
        local Factions = require("src.config.factions")
        local AIController = require("src.entities.ai_controller")
        local NNEngine = require("src.ai.nn_engine")
        local NNTrainer = require("src.ai.nn_trainer")
        local w59 = { W = 60, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
            tiles = WorldGrid.newByteGrid(60, 30), bg = WorldGrid.newByteGrid(60, 30) }
        for tx = 0, 59 do WorldGrid.setTile(w59, tx, 20, Tiles.ID.ROCK) end
        local sA = GameState.new(9901); sA.playerId = "a"; sA.partyId = "blue"
        local sB = GameState.new(9902); sB.playerId = "b"; sB.partyId = "blue"
        local sC = GameState.new(9903); sC.playerId = "c"; sC.partyId = "red"
        local pA = PlayerStats.newPlayer(sA); pA.x = 120; pA.y = 20 * 32
        local pB = PlayerStats.newPlayer(sB); pB.x = 100; pB.y = 20 * 32
        local pC = PlayerStats.newPlayer(sC); pC.x = 300; pC.y = 20 * 32

        -- (1) Friendly bullet/beam must NOT detonate same-faction ally's rocket; hostile bullet DOES; owner CAN shoot own armed mine
        local allyRocket = { x = 200, y = 18 * 32, vx = 0, vy = 0, grav = 0, drag = 0, r = 5.5, explosive = true, shootable = true, rocketFuel = 1.0, warheadEnergy = 80, owner = pA, faction = Factions.ID.CORPORATE, life = 5 }
        local allyBullet = { x = 196, y = 18 * 32, vx = 400, vy = 0, grav = 0, drag = 0, r = 4, owner = pB, faction = Factions.ID.CORPORATE, life = 5 }
        local ctx59 = { world = w59, players = { { player = pA, state = sA }, { player = pB, state = sB }, { player = pC, state = sC } }, enemies = {}, guards = {}, projectiles = { allyRocket, allyBullet }, particles = {}, texts = {}, fx = {}, loot = {} }
        Projectiles.updateAll(ctx59, sA, pA, 0.02, nil)
        assert(not allyRocket.forceDetonate, "Friendly teammate bullet must NOT detonate ally's shootable rocket mid-air")
        local foeBullet = { x = allyRocket.x - 4, y = allyRocket.y, vx = 400, vy = 0, grav = 0, drag = 0, r = 4, owner = pC, faction = Factions.ID.HOSTILE, life = 5 }
        ctx59.projectiles[#ctx59.projectiles + 1] = foeBullet
        Projectiles.updateAll(ctx59, sA, pA, 0.02, nil)
        assert(allyRocket.forceDetonate == true, "Hostile bullet MUST intercept shootable rocket mid-air")

        local ownMine = { x = 260, y = 18 * 32, vx = 0, vy = 0, grav = 0, r = 6, isMine = true, planted = true, armTimer = 0, shootable = true, owner = pA, faction = Factions.ID.CORPORATE, life = 10 }
        local ownBullet = { x = 256, y = 18 * 32, vx = 400, vy = 0, grav = 0, drag = 0, r = 4, owner = pA, faction = Factions.ID.CORPORATE, life = 5 }
        ctx59.projectiles = { ownMine, ownBullet }
        Projectiles.updateAll(ctx59, sA, pA, 0.02, nil)
        assert(ownMine.forceDetonate == true, "Owner must still be able to shoot and detonate their own armed mine")

        -- (2) Gyro-stabilized rocket maintains forward level flight while burning fuel instead of nose-diving into floor
        local stRocket = { x = 100, y = 16 * 32, vx = 650, vy = 0, grav = Constants.GRAVITY, drag = 0, r = 5.5,
            projectileType = "rocket", explosive = true, detonateOnSolid = true, shootable = true,
            stabilized = true, thrustDirX = 1, thrustDirY = 0, rocketThrust = Constants.ROCKET_BASE_THRUST_ACCEL, rocketFuel = 1.0,
            warheadEnergy = 80, blastRadius = Constants.ROCKET_BASE_RADIUS, owner = pA, faction = Factions.ID.CORPORATE, life = 5 }
        local rkCtx = { world = w59, players = {}, enemies = {}, guards = {}, projectiles = { stRocket }, particles = {}, texts = {}, fx = {}, loot = {} }
        local startY = stRocket.y
        for _ = 1, 15 do Projectiles.updateAll(rkCtx, sA, pA, 1 / 60, nil) end
        assert(#rkCtx.projectiles == 1 and stRocket.x > 280 and (stRocket.y - startY) < 20,
            "Gyro-stabilized rocket must fly nearly level while burning fuel (dx=" .. tostring(stRocket.x - 100) .. ", dy=" .. tostring(stRocket.y - startY) .. ")")

        -- (3) Flying unplanted mine detonates on direct hostile creature hit; miss still sticks to solid ground
        local mineFoe = CreatureMod.GearlessCreature.new({ x = 220, y = 20 * 32, level = 1, baseHP = 200, baseMass = 100, faction = Factions.ID.HOSTILE })
        mineFoe:recalculateStats(); mineFoe.hp = 200
        local flyMine = { x = 200, y = 20 * 32 - 20, vx = 500, vy = 0, grav = 0, drag = 0, r = 6,
            isMine = true, sticksToSolid = true, detonateOnCreature = true, explosive = true, shootable = true,
            warheadEnergy = 120, blastRadius = Constants.MINE_BASE_RADIUS, owner = pA, faction = Factions.ID.CORPORATE, life = 10 }
        local mCtx = { world = w59, players = {}, enemies = { mineFoe }, guards = {}, projectiles = { flyMine }, particles = {}, texts = {}, fx = {}, loot = {} }
        Projectiles.updateAll(mCtx, sA, pA, 0.06, nil)
        assert(#mCtx.projectiles == 0 and mineFoe.hp < mineFoe.maxHP, "Flying unplanted mine must detonate on direct hostile impact")

        -- (4) AIController.isWeaponUnsafeClose checks foreground wall cover along aimAngle for rockets/homing
        WorldGrid.setTile(w59, 6, 18, Tiles.ID.ROCK)
        local rkActor = { weapon = { explosive = true, sub = "rocket", blastRadius = Constants.ROCKET_BASE_RADIUS } }
        assert(AIController.isWeaponUnsafeClose(rkActor, 400, w59, 5 * 32, 18.5 * 32, 0) == true,
            "isWeaponUnsafeClose must block rocket fire into foreground wall cover inside blastRadius")
        assert(AIController.isWeaponUnsafeClose(rkActor, 400, w59, 5 * 32, 18.5 * 32, -math.pi * 0.5) == false,
            "isWeaponUnsafeClose must allow rocket fire when aim line is clear")

        -- (5) Ricochet carries heavier mass & higher drag than baseline Gun (no zero-tradeoff superiority)
        assert(Constants.RICOCHET_MASS > Constants.BALLISTIC_MASS and Constants.RICOCHET_DRAG_COEFF > Constants.BALLISTIC_DRAG_COEFF,
            "Ricochet disk must trade mass/drag against Gun for its 4-bounce utility")

        -- (6) NNTrainer 3v3 squad training scenario runs cleanly with finite fitness
        local lay = NNEngine.getLayout()
        local zw = ffi.new("float[?]", lay.totalParams)
        local sqFit = NNTrainer.evaluateCandidate(zw, 2, 3, nil, { shapingScale = 0.0 }, 1, "frontier_hills", "raider", "raider", 3, 1.0, nil, true)
        assert(sqFit == sqFit and math.abs(sqFit) < 1e6, "3v3 squad battlefield training episode must produce finite fitness")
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
        assert((Creatures.get("humanoid").groundAccelMult or 0) == 1.0, "Raider groundAccelMult must match Player (1.0)")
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
        assert(Creatures.get("humanoid").walkSpeedMult == 1.0, "Raider walkSpeedMult must be 1.0 (1:1 humanoid peer)")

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

local function runV306Tests()
    -- 60. v0.30.6 Save Roll Preservation, Weapon Rack Slot Fix & Full 7-Stage Proving Grounds Playthrough
    do
        local Tutorial = require("src.game.tutorial")
        local Session = require("src.game.session")
        local Interactions = require("src.game.interactions")
        local ItemFactory60 = require("src.items.item_factory")
        local SaveGame60 = require("src.core.save_game")

        -- (1) GameState.normalizeLoaded preserves randomized rolls & applies LASER_BEAM_EFFICIENCY
        local freshBeam = ItemFactory60.makeWeapon(60001, 1, 1.0, false, "ranged", "laser_beam", 4, 3.0)
        local freshGun = ItemFactory60.makeWeapon(60002, 1, 1.0, false, "ranged", "gun", 5, 3.0)
        freshGun.drawRoll = 4.5
        freshGun.projMassRoll = 1.5
        freshGun.energy = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * freshGun.rate * math.pow(2, 5 / 10) * (4.5 / 3.0)
        freshGun.projMass = Constants.BALLISTIC_MASS * math.pow(2, 5 / 10) * (1.5 / 3.0)
        local freshPlasma = ItemFactory60.makeWeapon(60003, 1, 1.0, false, "ranged", "plasma", 5, 3.0)
        freshPlasma.drawRoll = 2.0
        freshPlasma.projMassRoll = 4.2
        local expectedPlasmaMass = Constants.LASER_MASS * math.pow(2, 5 / 10) * (4.2 / 3.0)
        local expectedPlasmaEnergy = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * freshPlasma.rate * math.pow(2, 5 / 10) * (2.0 / 3.0)
        local freshArmor = ItemFactory60.makeArmor(60004, 1, 1.0, "heavy", 6, 4.6)
        local expectedArmorMass = freshArmor.mass
        local expectedGunMass = freshGun.projMass
        local expectedGunEnergy = freshGun.energy
        local expectedBeamDmg = freshBeam.energyPerShot

        local rollState = GameState.new(60010)
        rollState.maxWeaponSlots = 3
        rollState.weaponSlots[1] = freshGun
        rollState.weaponSlots[2] = freshPlasma
        rollState.weaponSlots[3] = freshBeam
        rollState.equipped.armor = freshArmor
        GameState.normalizeLoaded(rollState)
        assert(math.abs(rollState.equipped.armor.mass - expectedArmorMass) < 1e-6,
            "normalizeLoaded must preserve randomized armor.weightRoll mass")
        assert(math.abs(rollState.weaponSlots[1].projMass - expectedGunMass) < 1e-6 and math.abs(rollState.weaponSlots[1].energy - expectedGunEnergy) < 1e-6,
            "normalizeLoaded must preserve randomized gun drawRoll and projMassRoll")
        assert(math.abs(rollState.weaponSlots[2].projMass - expectedPlasmaMass) < 1e-6 and math.abs(rollState.weaponSlots[2].energy - expectedPlasmaEnergy) < 1e-6,
            "normalizeLoaded must preserve randomized plasma drawRoll and projMassRoll")
        assert(math.abs(rollState.weaponSlots[3].energyPerShot - expectedBeamDmg) < 1e-6 and math.abs(rollState.weaponSlots[3].damage - expectedBeamDmg) < 1e-6,
            "normalizeLoaded must apply LASER_BEAM_EFFICIENCY on laser_beam weapons")

        -- (2) Sandbox Weapon Rack cycles player.activeSlot and has no nag checklist
        local rackSess = Session.new(nil)
        assert(rackSess:enterTestArena() == true and rackSess.tutorial == nil, "Sandbox must load cleanly without forcing Boot Camp checklist")
        rackSess.player.activeSlot = 1
        local slot2Before = rackSess.state.weaponSlots[2]
        Interactions.cycleTestArenaWeapon(rackSess)
        assert(rackSess.state.weaponSlots[1] ~= nil and rackSess.state.weaponSlots[2] == slot2Before and rackSess._arenaRackUsed == true,
            "cycleTestArenaWeapon must replace player.activeSlot (Slot 1) and mark _arenaRackUsed")

        -- (3) Full 7-Stage Proving Grounds Tutorial Mission Playthrough
        local mSess = Session.new(nil)
        mSess.smokeMode = true
        assert(mSess:enterTutorialMission() == true and mSess.isTutorialMission == true, "enterTutorialMission must succeed")
        local mw = mSess.ctx.world
        assert(mw.isTutorialMission == true and mw.noWrap == true and #mw.doors == 4 and #mw.tutorialPickups == 5,
            "Proving Grounds must build bounded 7-stage world with 4 bulkhead doors and 5 reward pedestals")
        -- Starts empty-handed
        assert(mSess.state.weaponSlots[1] == nil and mSess.state.equipped.armor == nil
            and mSess.state.equipped.grapple == nil and mSess.state.equipped.pack == nil,
            "Proving Grounds must start player unarmed and unarmored")
        assert(#mSess.ctx.guards == 0 and mSess.tutorial.stage7Spawned == false and #mSess.ctx.enemies == 2,
            "Proving Grounds must lazy-spawn Stage 7 Guard/hostiles (only 2 dummies on Frame 1)")

        -- (3b) REAL Physics.step / PlayerMovement traversal simulations for every obstacle!
        local PlayerMovement60 = require("src.player.player_movement")
        local function simStep(p, input, dt)
            PlayerMovement60.tickTimers(mSess.state, p, dt)
            PlayerMovement60.updateCrouch(mw, p, input)
            PlayerMovement60.updateVelocity(mSess.ctx, mSess.state, p, dt, input, nil)
            local c = Physics.step(mw, p, dt, {
                dropThroughPlatforms = (p.dropTimer or 0) > 0,
                jumpHeld = input.jumpHeld and true or false,
            })
            return c
        end
        local tp = mSess.player
        -- Stage 1a: Run right & jump onto 1-tile grassy step (x = 27..29, y = 47)
        tp.x = 25.5 * 32; tp.y = 48 * 32; tp.vx = 0; tp.vy = 0; tp.onGround = true
        for tick = 1, 50 do
            simStep(tp, { right = true, jumpPressed = (tick == 4), jumpHeld = (tick >= 4 and tick <= 16) }, 1 / 60)
        end
        assert(tp.y <= 47 * 32 + 0.5 and tp.x >= 27 * 32,
            string.format("Stage 1 grassy step must be jumpable with Lv.1 jump (x=%.1f, y=%.1f, targetY<=%d)", tp.x, tp.y, 47 * 32))

        -- Stage 1b: Crouch-duct (x = 31..34, opening y = 47 only)
        tp.x = 30.2 * 32; tp.y = 48 * 32; tp.vx = 0; tp.vy = 0; tp.onGround = true
        for _ = 1, 220 do
            simStep(tp, { right = true, down = true }, 1 / 60)
        end
        assert(tp.x >= 34.8 * 32 and tp.y >= 48 * 32 - 0.5,
            string.format("Stage 1 crouch-duct must be passable while crouched (x=%.1f, targetX>=%.1f)", tp.x, 34.8 * 32))
        tp.crouching = false; tp.h = Constants.HUMANOID_STANDING_HEIGHT

        -- Stage 1c: Drop through Supply Hollow catwalk (BASE_Y -> BASE_Y+2) and jump back out via BASE_Y+1 step
        tp.x = 38.5 * 32; tp.y = 48 * 32; tp.vx = 0; tp.vy = 0; tp.onGround = true
        for tick = 1, 35 do
            simStep(tp, { down = (tick == 1), jumpPressed = (tick == 1) }, 1 / 60)
        end
        assert(tp.y >= 49.5 * 32, "Stage 1 [S+SPACE] must drop into Supply Hollow (got y=" .. tostring(tp.y) .. ")")
        -- Jump left onto BASE_Y+1 step (x=36..37), then back up to BASE_Y catwalk (y=48)
        for tick = 1, 45 do
            simStep(tp, { left = true, jumpPressed = (tick == 2), jumpHeld = (tick >= 2 and tick <= 12) }, 1 / 60)
        end
        local onMidStep = tp.y <= 49 * 32 + 0.5
        assert(onMidStep, "Must reach Stage 1 hollow recovery catwalk (y=" .. tostring(tp.y) .. ")")
        for tick = 1, 45 do
            simStep(tp, { right = true, jumpPressed = (tick == 2), jumpHeld = (tick >= 2 and tick <= 12) }, 1 / 60)
        end
        assert(tp.y <= 48 * 32 + 0.5, "Must escape Stage 1 Supply Hollow back onto main deck (y=" .. tostring(tp.y) .. ")")

        -- Stage 3a: Hold-SPACE active super-bounce on BOUNCY_WALL clears 4-tile DECK_Y (y = 44 = 128 px above 48)
        tp.x = 76.5 * 32; tp.y = 48 * 32; tp.vx = 0; tp.vy = 0; tp.onGround = true
        local minBounceY = tp.y
        for tick = 1, 240 do
            simStep(tp, { jumpPressed = (tick == 1), jumpHeld = true }, 1 / 60)
            if tp.y < minBounceY then minBounceY = tp.y end
        end
        assert(minBounceY <= 44 * 32 - 8,
            string.format("Stage 3 BOUNCY_WALL active bounce must clear 4-tile DECK_Y=%d (got minY=%.1f)", 44 * 32, minBounceY))

        -- Stage 3b: Mag-Rail -> Ice -> shatter Stage 3 BRITTLE_ROCK on body smash!
        tp.x = 84.5 * 32; tp.y = 44 * 32; tp.vx = 0; tp.vy = 0; tp.onGround = true
        for _ = 1, 90 do
            simStep(tp, { right = true }, 1 / 60)
        end
        local s3Bt = mw.stage3BrittleTiles[4]
        assert(WorldGrid.getTile(mw, s3Bt.tx, s3Bt.ty) ~= Tiles.ID.BRITTLE_ROCK,
            "Stage 3 Mag-Rail -> Ice run must smash BRITTLE_ROCK barrier on body impact (endX=" .. string.format("%.1f", tp.x) .. ")")

        local function getPickup(kind)
            for _, p in ipairs(mw.tutorialPickups) do if p.kind == kind then return p end end
            return nil
        end
        local function getDoor(id)
            for _, d in ipairs(mw.doors) do if d.id == id then return d end end
            return nil
        end

        -- Stage 1: Crouch duct (30 px fits, 52 px blocked) + Pistol pickup opens door_stage1
        local ductX = 32.5 * Constants.TILE_SIZE
        local ductFloorY = 48 * Constants.TILE_SIZE
        assert(Physics.hasCeilingClearance(mw, ductX, ductFloorY, 24, Constants.HUMANOID_CROUCH_HEIGHT) == true,
            "Stage 1 crawl-duct must fit crouched humanoid (30 px)")
        assert(Physics.hasCeilingClearance(mw, ductX, ductFloorY, 24, Constants.HUMANOID_STANDING_HEIGHT) == false,
            "Stage 1 crawl-duct must block standing humanoid (52 px)")
        assert(Tutorial.claimPickup(mSess, getPickup("pistol")) == true)
        assert(mSess.state.weaponSlots[1] and mSess.state.weaponSlots[1].sub == "gun" and getDoor("door_stage1").open == true,
            "Pistol pedestal must equip gun in Slot 1 and open door_stage1")

        -- Stage 2: Pistol shot energy shatters Brittle Rock barrier (1 shot)
        local gun1 = mSess.state.weaponSlots[1]
        local shotKE = gun1.energy * Constants.JOULES_PER_CHARGE
        local bt2 = mw.stage2BrittleTiles[1]
        assert(Physics.tryShatterTile(mw, bt2.tx, bt2.ty, shotKE, nil) == true,
            "Kinetic Pistol shot must shatter Stage 2 BRITTLE_ROCK barrier in 1 hit")
        mSess.player.x = 48 * Constants.TILE_SIZE
        Tutorial.update(mSess, 0.016)
        assert(mSess.tutorial.stage == 2 and mSess.tutorial.stage2OrbSpawned == true,
            "Stage 2 must advance stage/checkpoint and spawn XP orb when barrier shatters")

        -- Stage 3: Grapple pickup equips grapple, grants XP, opens door_stage3
        mSess.player.x = 76 * Constants.TILE_SIZE
        Tutorial.update(mSess, 0.016)
        assert(mSess.tutorial.stage == 3)
        assert(Tutorial.claimPickup(mSess, getPickup("grapple")) == true)
        assert(mSess.state.equipped.grapple ~= nil and getDoor("door_stage3").open == true and mSess.state.xp >= 50,
            "Grapple pedestal must equip grapple, grant XP, and open door_stage3")

        -- Stage 4: Armory pickup unlocks Slot 2, equips Plasma, adds Medium Armor & 2 Stims
        mSess.player.x = 108 * Constants.TILE_SIZE
        Tutorial.update(mSess, 0.016)
        assert(mSess.tutorial.stage == 4)
        assert(Tutorial.claimPickup(mSess, getPickup("armory")) == true)
        assert(mSess.state.maxWeaponSlots == 2 and mSess.state.weaponSlots[2] and mSess.state.weaponSlots[2].sub == "plasma"
            and mSess.state.stims >= 2 and #mSess.state.backpack >= 1 and mSess.state.statPoints >= 1,
            "Armory Cache must unlock Slot 2 Plasma, Medium Armor in backpack, 2 stims, and >=1 stat point")

        -- Stage 5: Equip armor + spend 1 stat point + swap to Slot 2 -> opens door_stage5 -> claim Glider
        mSess.player.x = 141 * Constants.TILE_SIZE
        Tutorial.update(mSess, 0.016)
        assert(mSess.tutorial.stage == 5 and getDoor("door_stage5").open == false)
        Inventory.equipFromBackpack(mSess.state, mSess.player, 1, PlayerStats.recalculate)
        mSess.state.statPoints = mSess.state.statPoints - 1
        mSess.state.stats.vit = (mSess.state.stats.vit or 0) + 1
        mSess.player.activeSlot = 2
        Tutorial.update(mSess, 0.016)
        assert(getDoor("door_stage5").open == true, "Stage 5 must open door_stage5 after armor equip + stat spend + weapon swap")
        assert(Tutorial.claimPickup(mSess, getPickup("glider")) == true and mSess.state.equipped.pack.sub == "glider",
            "Glider pedestal must equip Aero Glider Wing")

        -- Stage 6 real physics: Jump + hold Glider while steering inside x=166..168 UPDRAFT rises above SKY_Y (y = 34)
        tp.x = 167.2 * 32; tp.y = 48 * 32; tp.vx = 0; tp.vy = 0; tp.onGround = true
        local minSkyY = tp.y
        for tick = 1, 220 do
            simStep(tp, { dash = true, left = tp.x > 167.8 * 32, right = tp.x < 166.6 * 32, jumpPressed = (tick == 1), jumpHeld = true }, 1 / 60)
            if tp.y < minSkyY then minSkyY = tp.y end
        end
        assert(minSkyY <= 34 * 32 - 4,
            string.format("Stage 6 UPDRAFT + Glider must lift player above SKY_Y=%d (got minY=%.1f, endX=%.1f)", 34 * 32, minSkyY, tp.x))

        -- Stage 6: Jetpack pickup swaps Glider to backpack, equips Jetpack, adds +25 LY fuel
        mSess.player.x = 165 * Constants.TILE_SIZE
        Tutorial.update(mSess, 0.016)
        assert(mSess.tutorial.stage == 6)
        local fuelBefore = mSess.state.ship.fuel
        assert(Tutorial.claimPickup(mSess, getPickup("jetpack")) == true and mSess.state.equipped.pack.sub == "jetpack"
            and mSess.state.ship.fuel >= fuelBefore + 24.9,
            "Jetpack pedestal must equip Jetpack and add +25 LY Ship Fuel")

        -- Stage 7: Lazy spawn on entry; checkpoint respawn keeps gear; clearing all 4 opens door_stage7
        mSess.player.x = 195 * Constants.TILE_SIZE
        Tutorial.update(mSess, 0.016)
        assert(mSess.tutorial.stage == 7 and mSess.tutorial.stage7Spawned == true and #mSess.ctx.guards == 1,
            "Approaching Stage 7 must lazy-spawn 1 Allied Guard + 4 Outpost hostiles")
        assert(getDoor("door_stage7").open == false, "door_stage7 must stay closed while Stage 7 hostiles live")
        mSess.player.x = 220 * Constants.TILE_SIZE
        mSess.ctx.onDeath()
        assert(math.abs(mSess.player.x - mSess.tutorial.checkpoint.x) < 1e-3 and mSess.state.equipped.pack.sub == "jetpack",
            "Tutorial death must respawn at last checkpoint with zero gear loss")
        for _, en in ipairs(mSess.ctx.enemies) do
            if not en.isTargetDummy then en.hp = 0 end
        end
        Tutorial.update(mSess, 0.016)
        assert(mSess.tutorial.outpostCleared == true and getDoor("door_stage7").open == true and mSess.ctx.unlocked["tutorial_extract"] == true,
            "Clearing all Stage 7 hostiles must open door_stage7 and unlock Extraction Portal")

        -- Extraction bonus when no prior save file exists
        local savedHas = SaveGame60.hasSaveFile
        SaveGame60.hasSaveFile = function() return false end
        mSess:completeTutorialMission()
        SaveGame60.hasSaveFile = savedHas
        assert(mSess.isTutorialMission == false and mSess.state.location == "hub"
            and mSess.state.pixels == 180 + 150 and mSess.state.stims == 3,
            "Completing Proving Grounds on fresh campaign must launch Hub with +150 px & +1 stim bonus")

        -- (4) Campaign First-Run Wayfinder Steps 1 -> 4 -> 0 + Veteran Save default
        local campSess = Session.new(nil)
        campSess.smokeMode = true
        campSess:activateState(GameState.new(60020), false)
        assert(campSess.state.campaignGuideStep == 1)
        campSess.hubOverlay = "map"
        Tutorial.update(campSess, 0.016)
        assert(campSess.state.campaignGuideStep == 2)
        campSess.state.currentNodeKey = "1,0"
        Tutorial.update(campSess, 0.016)
        assert(campSess.state.campaignGuideStep == 3)
        campSess.state.location = "planet"
        Tutorial.update(campSess, 0.016)
        assert(campSess.state.campaignGuideStep == 4)
        campSess.state.xp = 15
        campSess.invOpen = true
        Tutorial.update(campSess, 0.016)
        assert(campSess.state.campaignGuideStep == 0, "Campaign Wayfinder must complete (0) after loot/XP and opening Cargo")

        local vetSave = GameState.new(60030)
        vetSave.level = 5
        vetSave.campaignGuideStep = nil
        GameState.normalizeLoaded(vetSave)
        assert(vetSave.campaignGuideStep == 0, "Veteran saves (level > 1) must default campaignGuideStep = 0")
    end
end

function SmokeAndTests.runUnitTests()
    print("=== RUNNING STARSTRIDER TEST SUITE (v0.32.0) ===")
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

    -- 5. Unified Physical Ballistic Grappling Hook: hold-slack past GRAPPLE_BG, release to snag, winch pull + cancel mid-pull momentum preservation!
    assert(state.equipped.grapple ~= nil, "Starter grappling hook should be equipped")
    assert(state.equipped.grapple.slotType == "grapple", "Starter grapple slotType must be 'grapple'")

    local testHubNode = GalaxyMap.collapseCell(1234, 0, 0)
    local testHub = HubGenerator.generate(testHubNode, nil)
    do
    -- Place an overhead retract anchor (GRAPPLE_BG) above dock spawn so vertical test snags cleanly
    local dockTx = math.floor(testHub.dockSpawn.x / Constants.TILE_SIZE)
    local dockTy = math.floor(testHub.dockSpawn.y / Constants.TILE_SIZE)
    WorldGrid.setTile(testHub, dockTx, dockTy - 5, Tiles.ID.GRAPPLE_BG)
    local testCtx = { world = testHub, particles = {}, texts = {}, fx = {}, loot = {}, enemies = {}, projectiles = {} }
    player.x = (dockTx + 0.5) * Constants.TILE_SIZE
    player.y = testHub.dockSpawn.y
    player.vx = 0
    player.vy = 0

    local _, _, foundCeilingAnchor, anchorMode = GrapplingHook.findAimAnchor(testHub, player, state.equipped.grapple, -math.pi * 0.5)
    assert(foundCeilingAnchor == true and anchorMode == "retract", "Ballistic grapple arc must detect overhead GRAPPLE_BG retract anchor")

    GrapplingHook.update(testCtx, state, player, 0.016, { grapplePressed = true, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
    assert(player.grapple.state == "shooting" and player.tether ~= nil and player.tether.hookBody ~= nil, "Grapple should launch weighted hook projectile")
    for _ = 1, 14 do
        GrapplingHook.update(testCtx, state, player, 0.016, { grapplePressed = false, grappleDown = true, aimAngle = -math.pi * 0.5 }, nil)
        Physics.step(testHub, player, 0.016)
    end
    for _ = 1, 30 do
        GrapplingHook.update(testCtx, state, player, 0.02, { grapplePressed = false, grappleDown = false, up = false, down = false, left = false, right = false, jumpPressed = false }, nil)
        Physics.step(testHub, player, 0.02)
        if GrapplingHook.isLatched(player) then break end
    end
    assert(GrapplingHook.isLatched(player) and player.tether ~= nil, "Grapple hook must snag GRAPPLE_BG and attach unified Physics tether")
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
    end

    -- Symmetric inelastic mass-scaled damage knockback along incoming vector
    player.vx = 0
    player.vy = 0
    PlayerCombat.damagePlayer(testCtx, state, player, 40, nil, -1, -0.5, Constants.PENETRATION_BASE, 10)
    assert(player.vx < -50 and player.vy < -25, "Inelastic damage knockback must launch player along incoming vector")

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

    -- 11. Full-Loot Death -> Hospital -> Flat Virtual Fee -> Debt -> All Items Dropped + Starter Gear Issued
    state.currentNodeKey = omega.key
    state.pixels = 20
    state.debt = 0
    local deathCtx = { loot = {}, zoneTime = 5 }
    local report = PlayerDeath.handleDeath(state, player, nil, nil, deathCtx)
    assert(state.location == "hub", "Death must teleport player to Hospital Hub")
    assert(state.debt >= 130, "Unpaid medical fee must become Debt")
    assert(state.impound == nil, "Reclamation/Impound must be completely removed")
    assert(report.droppedCount >= 3 and #deathCtx.loot == report.droppedCount, "All equipped weapons, armor, grapple, backpack items & stims must drop physically")
    assert(state.equipped.grapple ~= nil and state.equipped.grapple.isStarter == true and state.equipped.grapple.value == 0,
        "Death must auto-equip zero-value physical starter gear")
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

    -- 22. Per-weapon windup + recovery attack animation (0.5/0.5 default, 0.80/0.20 Plasma)
    state.weaponSlots[1] = fastPistol
    player.activeSlot = 1
    player.swapTimer = 0
    player.energy = player.maxEnergy
    player.attackCd = 0
    player.windupTimer = 0
    player.vx, player.vy = 0, 0
    local animCtx = { world = testHub, enemies = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
    local fpWuFrac = fastPistol.windupFraction or Constants.WEAPON_WINDUP_FRACTION
    local fpRcFrac = fastPistol.recoveryFraction or Constants.WEAPON_RECOVERY_FRACTION
    assert(PlayerCombat.beginPrimaryAttack(animCtx, state, player, fastPistol, 0, nil), "beginPrimaryAttack must start windup")
    assert(math.abs(player.windupTimer - fastPistol.rate * fpWuFrac) < 1e-6, "Pre-shot windup must equal weapon.windupFraction * weapon.rate")
    assert(#animCtx.projectiles == 0, "Shot must NOT fire before windup finishes")
    PlayerCombat.updateAttackAnimation(animCtx, state, player, fastPistol.rate * fpWuFrac + 0.001, 0, nil, nil)
    assert(#animCtx.projectiles == 1, "Shot must fire immediately when windup completes")
    assert(math.abs(player.attackCd - fastPistol.rate * fpRcFrac) < 1e-6, "Post-shot recovery must equal weapon.recoveryFraction * weapon.rate")
    assert(player.vx < -1, "Plasma shot must impart real 1:1 Newtonian recoil velocity")

    -- 23. Gun (Ballistic) vs Laser Gun (Energy) + Universal Newtonian Physics (v0.19.0)
    -- 23a. Zero melee, zero alt attacks, zero tech generated; all 8 ranged physics weapon archetypes allowed
    local VALID_WEAPON_SUBS = {
        gun = true, plasma = true, laser_beam = true, ricochet = true,
        grenade = true, rocket = true, homing = true, mine = true,
    }
    for sIdx = 1, 40 do
        local w = ItemFactory.makeWeapon(7000 + sIdx, 2, 1.0, false)
        assert(w.kind == "ranged" and VALID_WEAPON_SUBS[w.sub] == true, "Unexpected weapon sub: " .. tostring(w.sub))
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
    while #openCtx.projectiles > 0 and ticks < 1500 do
        openCtx.projectiles[1].x = testHub.dockSpawn.x
        Projectiles.updateAll(openCtx, state, player, 0.02, nil)
        ticks = ticks + 1
    end
    assert(#openCtx.projectiles == 0 and ticks < 1400, "Energy bullet must slow to <= 50 px/s via pure quadratic drag")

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
local function runV311ComponentAITests()
    local CreaturesReg = require("src.config.creatures")
    local CreatureComponents = require("src.config.creature_components")
    local Factions = require("src.config.factions")
    local NNEngine = require("src.ai.nn_engine")
    local NNComponentSensors = require("src.ai.nn_component_sensors")
    local NNComponentBundle = require("src.ai.nn_component_bundle")
    local NNComponentTrainer = require("src.ai.nn_component_trainer")
    local NNTrainer = require("src.ai.nn_trainer")

    -- 61a. Component brain auto-resolution across ALL creatures in Creatures.LIST
    local expected = {
        humanoid = { "loco_walk", "combat_ranged", "standard" },
        guard = { "loco_walk", "combat_ranged", "guard" },
        stalker = { "loco_walk", "combat_melee", "standard" },
        drone = { "loco_fly", "combat_ranged", "standard" },
        bomber_probe = { "loco_fly", "combat_bomber", "bomber" },
        guardian = { "loco_walk", "combat_ranged", "standard" },
        boss = { "loco_walk", "combat_ranged", "standard" },
    }
    for _, def in ipairs(CreaturesReg.LIST) do
        local ex = expected[def.id]
        assert(ex ~= nil and def.brains ~= nil, "Missing def.brains for creature " .. tostring(def.id))
        assert(def.brains.loco == ex[1], def.id .. " loco mismatch: " .. tostring(def.brains.loco))
        assert(def.brains.combat == ex[2], def.id .. " combat mismatch: " .. tostring(def.brains.combat))
        assert(def.brains.rewardProfile == ex[3], def.id .. " rewardProfile mismatch: " .. tostring(def.brains.rewardProfile))
    end

    -- 61b. Zero-shot variant remapping (flying_raider + jumpSpeedMult=0 non-jumper)
    local flyRaider = CreatureComponents.createVariant(CreaturesReg.get("humanoid"), {
        id = "flying_raider_test",
        components = { movement = { mode = "fly", fuelMult = 1.0 } },
    })
    assert(flyRaider.brains.loco == "loco_fly" and flyRaider.brains.combat == "combat_ranged",
        "flying_raider must auto-compose loco_fly + combat_ranged")

    local noJumpWalker = CreatureComponents.createVariant(CreaturesReg.get("humanoid"), {
        id = "crawler_test",
        components = { movement = { jumpSpeedMult = 0 } },
    })
    assert(noJumpWalker.tags.canJump == false and noJumpWalker.jumpSpeedMult == 0,
        "jumpSpeedMult=0 variant must disable tags.canJump")

    -- 61c. All 5 component encoders/decoders finite & bounded + Intent Bus bounds
    local bundle = NNComponentBundle.newEmpty(12345)
    local testW = NNTrainer.buildArenaWorld(701, nil, "frontier_hills")
    local testCtx = { world = testW, projectiles = {}, enemies = {}, guards = {} }
    for _, id in ipairs({ "humanoid", "guard", "stalker", "drone", "bomber_probe" }) do
        local f = NNComponentTrainer.spawnComponentFighter(testW, testW.spawnA.x, testW.spawnA.y, Factions.ID.CORPORATE, 77, id)
        local comp = NNComponentBundle.newCompositeBrain(f.def, bundle)
        local cmd = NNComponentSensors.stepCompositeCommand(testW, f, testCtx, {
            target = nil, visible = false, hasLOS = false, dx = 200, dy = 0, dist = 200,
        }, comp, Constants.NN_SIM_DT)
        assert(cmd ~= nil and comp.intentBus[4] >= 0 and comp.intentBus[4] <= 1, "Invalid composite command/intentBus for " .. id)
        for k = 0, comp.locoBrain.layout.nIn - 1 do
            local v = comp.locoBrain.inp[k]
            assert(v == v and v >= -1.0001 and v <= 1.0001, "Out-of-bounds loco input on " .. id .. " idx " .. k .. "=" .. tostring(v))
        end
        for k = 0, comp.combatBrain.layout.nIn - 1 do
            local v = comp.combatBrain.inp[k]
            assert(v == v and v >= -1.0001 and v <= 1.0001, "Out-of-bounds combat input on " .. id .. " idx " .. k .. "=" .. tostring(v))
        end
    end

    -- 61d. Bundle save/load bit-exact round-trip in scratch dir (never touches production checkpoints!)
    local scratchBin = "C:/Users/Korisnik/.gemini/antigravity/brain/bb8bc028-0287-4ae1-b923-299043b6aa1a/scratch/test_comp_v3.bin"
    local scratchMeta = "C:/Users/Korisnik/.gemini/antigravity/brain/bb8bc028-0287-4ae1-b923-299043b6aa1a/scratch/test_comp_v3_meta.lua"
    assert(NNComponentBundle.save(bundle, scratchBin, scratchMeta), "NNComponentBundle.save failed")
    local reloaded = NNComponentBundle.load(scratchBin, scratchMeta)
    assert(reloaded ~= nil, "NNComponentBundle.load failed")
    for _, bid in ipairs(NNComponentBundle.ORDER) do
        NNComponentBundle.assertFrozenUnchanged(bundle.brains[bid], reloaded.brains[bid], NNComponentBundle.SPECS[bid].layout, bid)
    end
    os.remove(scratchBin)
    os.remove(scratchMeta)

    -- 61e. Phase 1 A->B reward strict ordering
    local rArr = NNComponentTrainer.computeLocoReward({ arrived = true, alive = true, startDist = 500, bestDist = 30, arriveFrac = 0.4, dmgFrac = 0, uniqueTiles = 14 })
    local rClose = NNComponentTrainer.computeLocoReward({ arrived = false, alive = true, startDist = 500, bestDist = 180, dmgFrac = 0, uniqueTiles = 8 })
    local rStall = NNComponentTrainer.computeLocoReward({ arrived = false, alive = true, startDist = 500, bestDist = 490, dmgFrac = 0, uniqueTiles = 1 })
    local rDmg = NNComponentTrainer.computeLocoReward({ arrived = false, alive = true, startDist = 500, bestDist = 490, dmgFrac = 0.6, uniqueTiles = 1 })
    local rDead = NNComponentTrainer.computeLocoReward({ arrived = false, alive = false, startDist = 500, bestDist = 490, dmgFrac = 1.0, uniqueTiles = 1 })
    assert(rArr > rClose and rClose > rStall and rStall > rDmg and rDmg > rDead,
        string.format("Phase 1 reward ordering broken: arr=%.1f close=%.1f stall=%.1f dmg=%.1f dead=%.1f", rArr, rClose, rStall, rDmg, rDead))

    -- 61f. Phase 3 Strict Alternating-Freeze Isolation (0.0000000 delta on frozen partner!)
    local locoSnap = NNEngine.cloneWeights(bundle.brains.loco_walk, NNComponentBundle.SPECS.loco_walk.layout)
    local _, _, _, maxD1 = NNComponentTrainer.runAlternatingRound(bundle, "combat_ranged", { "loco_walk", "loco_fly" }, 1, { pairs = 2, arenas = 1, seed = 61001 })
    assert(maxD1 == 0.0, "Frozen loco brains mutated during combat round!")
    NNComponentBundle.assertFrozenUnchanged(locoSnap, bundle.brains.loco_walk, NNComponentBundle.SPECS.loco_walk.layout, "loco_walk")

    local combatSnap = NNEngine.cloneWeights(bundle.brains.combat_ranged, NNComponentBundle.SPECS.combat_ranged.layout)
    local _, _, _, maxD2 = NNComponentTrainer.runAlternatingRound(bundle, "loco_walk", { "combat_ranged", "combat_melee", "combat_bomber" }, 1, { pairs = 2, arenas = 1, seed = 61002 })
    assert(maxD2 == 0.0, "Frozen combat brains mutated during loco round!")
    NNComponentBundle.assertFrozenUnchanged(combatSnap, bundle.brains.combat_ranged, NNComponentBundle.SPECS.combat_ranged.layout, "combat_ranged")

    -- 61g. Campaign [F8] resolveCampaignStep parity with loaded bundle (restored after test!)
    local prevBundle = NNTrainer.campaignBundle
    local prevWeights = NNTrainer.campaignWeights
    local prevEnabled = NNTrainer.campaignEnabled
    NNTrainer.campaignBundle = bundle
    for _, def in ipairs(CreaturesReg.LIST) do
        local f = NNComponentTrainer.spawnComponentFighter(testW, testW.spawnA.x, testW.spawnA.y, Factions.ID.HOSTILE, 99, def.id)
        local cmd = NNTrainer.resolveCampaignStep(testCtx, f, nil, nil, false, 150, 0, 150, Constants.NN_SIM_DT)
        assert(cmd ~= nil and (cmd.aimAngle == cmd.aimAngle), "resolveCampaignStep failed for " .. def.id)
    end

    -- 61h. v0.31.2 Sweep regressions: bundle-only hasCampaignPolicy, randomStatTokens, shared Stalker pounce & CreatureAI dispatch
    NNTrainer.campaignWeights = nil
    assert(NNTrainer.hasCampaignPolicy() == true, "hasCampaignPolicy must be true with v3 bundle even when legacy v2 weights are nil")

    local lv10W = NNTrainer.buildArenaWorld(702, nil, "frontier_hills", 10, 1.0)
    local lv10F = NNComponentTrainer.spawnComponentFighter(lv10W, lv10W.spawnA.x, lv10W.spawnA.y, Factions.ID.HOSTILE, 55, "humanoid")
    assert(lv10F.stats.hp == nil and (lv10F.stats.vit + lv10F.stats.str + lv10F.stats.bat + lv10F.stats.acc) >= 4,
        "spawnComponentFighter must assign real {vit,str,bat,acc} stat tokens")

    local pounceStalker = NNComponentTrainer.spawnComponentFighter(testW, testW.spawnA.x, testW.spawnA.y, Factions.ID.HOSTILE, 88, "stalker")
    pounceStalker.onGround = true; pounceStalker.pounceCd = 0; pounceStalker.pounceWindup = 0; pounceStalker.aimAngle = -0.3
    NNTrainer.stepNeuralStalkerPounce(pounceStalker, { fire = true }, 0.016)
    assert((pounceStalker.pounceWindup or 0) > 0, "stepNeuralStalkerPounce must enter windup on fire/crouch")
    NNTrainer.stepNeuralStalkerPounce(pounceStalker, { fire = false }, Constants.AI_POUNCE_WINDUP + 0.02)
    assert(pounceStalker.onGround == false and pounceStalker.vy < -100, "stepNeuralStalkerPounce must launch Stalker upward after windup")

    local CreatureAI = require("src.entities.creature_ai")
    local dummyPlayer = NNComponentTrainer.spawnComponentFighter(testW, testW.spawnA.x + 120, testW.spawnA.y, Factions.ID.CORPORATE, 44, "humanoid")
    dummyPlayer.isPlayer = true
    local testStalker = NNComponentTrainer.spawnComponentFighter(testW, testW.spawnA.x, testW.spawnA.y, Factions.ID.HOSTILE, 45, "stalker")
    local testBomber = NNComponentTrainer.spawnComponentFighter(testW, testW.spawnA.x + 40, testW.spawnA.y - 60, Factions.ID.HOSTILE, 46, "bomber_probe")
    local aiCtx = { world = testW, enemies = { testStalker, testBomber }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
    NNTrainer.campaignEnabled = true
    CreatureAI.updateAll(aiCtx, { seed = 1 }, dummyPlayer, Constants.NN_SIM_DT, nil)
    assert(testStalker.nnComposite ~= nil and testBomber.nnComposite ~= nil,
        "CreatureAI.updateAll must dispatch v3 composite brains when campaignBundle is set and campaignWeights is nil")

    NNTrainer.campaignEnabled = prevEnabled
    NNTrainer.campaignWeights = prevWeights
    NNTrainer.campaignBundle = prevBundle
end

    local function runV314BeamLaserReworkTests(pState, pActor, hubWorld)
        -- 62. v0.31.4 Beam Laser Warm-Up Charge-Burst Rework + Plasma Revert
        local NNComponentSensors = require("src.ai.nn_component_sensors")
        local SkeletonRig = require("src.assets.skeleton_rig")
        local Factions = require("src.config.factions")
        local CreatureAI = require("src.entities.creature_ai")

        -- 62a. Plasma reverted cleanly back to 1.0s quick-fire 0G bolt with original drag nerf
        local gunW = ItemFactory.makeWeapon(9201, 1, 1.0, false, "ranged", "gun", 1, 3.0)
        local plsW = ItemFactory.makeWeapon(9202, 1, 1.0, false, "ranged", "plasma", 1, 3.0)
        assert(math.abs(plsW.rate - 1.0) < 1e-6, "Reverted Plasma must use baseline 1.0s rate")
        assert(math.abs(plsW.windupFraction - 0.50) < 1e-6 and math.abs(plsW.recoveryFraction - 0.50) < 1e-6,
            "Reverted Plasma must use symmetric 0.50/0.50 windup/recovery")
        assert(plsW.drag == Constants.LASER_DRAG_COEFF and plsW.drag > Constants.BALLISTIC_DRAG_COEFF,
            "Reverted Plasma must restore LASER_DRAG_COEFF = 0.00084 > BALLISTIC_DRAG_COEFF")

        -- 62b. Beam Laser full 1.0 efficiency, Gun-parity attenuation (0.0014) & 1.8x charge burst
        local beamW = ItemFactory.makeWeapon(9203, 1, 1.0, false, "ranged", "laser_beam", 1, 3.0)
        local expectedBeamCharge = gunW.energy * Constants.LASER_BEAM_CHARGE_MULT
        assert(math.abs(beamW.chargePerSec - expectedBeamCharge) < 1e-6, "Beam Laser chargePerSec must equal 1.8x baseline Gun Charge/s")
        assert(math.abs(beamW.energyPerShot - beamW.chargePerSec * Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE) < 1e-6,
            "Beam Laser must have full 1.0 optical efficiency (zero 50% nerf)")
        assert(math.abs(beamW.beamWindup - 1.25) < 1e-6, "Beam Laser beamWindup must equal 1.25s")
        assert(math.abs(beamW.beamAtten - 0.0014) < 1e-6, "Beam Laser beamAtten must equal 0.0014 (Gun range parity)")

        -- 62c. Player Warm-Up -> Cancel Reset -> Ignition -> Continuous High-Charge Burn (0 recoil, 0 knockback)
        local savedEnergy, savedWt, savedWtot, savedMf = pActor.energy, pActor.windupTimer, pActor.windupTotal, pActor.muzzleFlash
        local savedVx, savedVy = pActor.vx, pActor.vy
        local bWorld = { W = 50, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
            tiles = WorldGrid.newByteGrid(50, 30), bg = WorldGrid.newByteGrid(50, 30) }
        for tx = 0, 49 do WorldGrid.setTile(bWorld, tx, 20, Tiles.ID.ROCK) end
        local foe = CreatureMod.GearlessCreature.new({ x = 260, y = 20 * 32, level = 1, baseHP = 1000, baseMass = 100, faction = Factions.ID.HOSTILE })
        foe:recalculateStats(); foe.hp = foe.maxHP; foe.vx = 0
        pActor.x = 120; pActor.y = 20 * 32; pActor.vx = 0; pActor.vy = 0; pActor.energy = pActor.maxEnergy
        pActor._beamOverheated = false
        PlayerCombat.clearContinuousBeam(pActor)
        local bCtx = { world = bWorld, players = { { player = pActor, state = pState } }, localPlayer = pActor, enemies = { foe }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        PlayerCombat.updateContinuousBeam(bCtx, pState, pActor, beamW, 0.50, 0, nil, CreatureAI.damageCreature)
        assert(pActor.activeBeam and pActor.activeBeam.charging == true and (pActor.windupTimer or 0) > 0 and foe.hp == 1000 and pActor.energy == pActor.maxEnergy,
            "Warming Beam Laser must show charging sightline with 0 dmg and 0 Charge spent")
        -- Cancel early resets cleanly
        PlayerCombat.clearContinuousBeam(pActor)
        assert(pActor.windupTimer == 0 and pActor._beamWarmup == 0 and pActor._beamIgnited == false and pActor.activeBeam == nil,
            "Releasing Beam Laser during warm-up must cleanly cancel and reset timers")
        -- Full warm-up ignites and burns continuously with 0 recoil & 0 knockback
        PlayerCombat.updateContinuousBeam(bCtx, pState, pActor, beamW, 1.30, 0, nil, CreatureAI.damageCreature)
        assert(pActor._beamIgnited == true and pActor.activeBeam and pActor.activeBeam.charging == false
            and math.abs(pActor.muzzleFlash - 0.14) < 1e-6 and foe.hp < 1000 and pActor.vx == 0 and foe.vx == 0,
            "Ignited Beam Laser must deal full damage with 0.14s ignition flash, 0 recoil, and 0 knockback")
        local hpAfterIgnite = foe.hp
        PlayerCombat.updateContinuousBeam(bCtx, pState, pActor, beamW, 0.10, 0, nil, CreatureAI.damageCreature)
        assert(foe.hp < hpAfterIgnite and pActor.vx == 0, "Ignited Beam Laser must continue burning while held")
        PlayerCombat.clearContinuousBeam(pActor)
        pActor.energy, pActor.windupTimer, pActor.windupTotal, pActor.muzzleFlash = savedEnergy, savedWt, savedWtot, savedMf
        pActor.vx, pActor.vy = savedVx, savedVy

        -- 62d. Save Normalization, Tooltip & Component Sensor Fix
        local normState = GameState.new(9204)
        local savedBeam = ItemFactory.makeWeapon(9205, 1, 1.0, false, "ranged", "laser_beam", 2, 3.0)
        savedBeam.beamWindup = nil
        savedBeam.chargePerSec = 10
        normState.weaponSlots[2] = savedBeam
        GameState.normalizeLoaded(normState)
        local expLvl2Charge = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * Constants.LASER_BEAM_CHARGE_MULT * math.pow(2, 2 / 10)
        assert(math.abs(normState.weaponSlots[2].beamWindup - 1.25) < 1e-6
            and math.abs(normState.weaponSlots[2].chargePerSec - expLvl2Charge) < 1e-6,
            "normalizeLoaded must restore Beam Laser beamWindup=1.25 and 1.8x chargePerSec")
        local desc = ItemFactory.describeItem(beamW)
        local expWuTag = string.format("WU %.1fs", Constants.LASER_BEAM_WINDUP)
        assert(desc:find(expWuTag, 1, true) ~= nil, "Beam Laser tooltip must display " .. expWuTag .. " (got: " .. tostring(desc) .. ")")

        local inp = {}
        for i = 0, 60 do inp[i] = 0 end
        local sensorBot = {
            x = 100, y = 100, vx = 0, vy = 0, hp = 100, maxHP = 100, energy = 100, maxEnergy = 100,
            onGround = true, facing = 1, weapon = beamW, windupTimer = 0.3125, windupTotal = 1.25,
        }
        NNComponentSensors.encodeCombatRanged(hubWorld, sensorBot, nil, { hasTarget = false }, inp)
        assert(math.abs(inp[8] - 0.5) < 1e-4, "NNComponentSensors.encodeCombatRanged inp[8] must encode windupFrac=0.75 as 0.5")
        assert(inp[9] == -1.0, "NNComponentSensors.encodeCombatRanged inp[9] must report gravMode=-1.0 for Beam Laser")

        -- 62e. SkeletonRig Beam Laser Deep Brace Pull-Back (Plasma matches Gun)
        local gunPose = SkeletonRig.solveHumanoid({
            x = 0, y = 0, scale = 1, facing = 1, vx = 0, vy = 0, onGround = true,
            aimAngle = 0, windupFrac = 0.85, hasWeapon = true, weapon = gunW, idleTime = 0, animTime = 0,
        })
        local plsPose = SkeletonRig.solveHumanoid({
            x = 0, y = 0, scale = 1, facing = 1, vx = 0, vy = 0, onGround = true,
            aimAngle = 0, windupFrac = 0.85, hasWeapon = true, weapon = plsW, idleTime = 0, animTime = 0,
        })
        local beamPose = SkeletonRig.solveHumanoid({
            x = 0, y = 0, scale = 1, facing = 1, vx = 0, vy = 0, onGround = true,
            aimAngle = 0, windupFrac = 0.85, hasWeapon = true, weapon = beamW, idleTime = 0, animTime = 0,
        })
        local gunReach = math.sqrt((gunPose.weaponSocket.x - gunPose.shoulder.x) ^ 2 + (gunPose.weaponSocket.y - gunPose.shoulder.y) ^ 2)
        local plsReach = math.sqrt((plsPose.weaponSocket.x - plsPose.shoulder.x) ^ 2 + (plsPose.weaponSocket.y - plsPose.shoulder.y) ^ 2)
        local beamReach = math.sqrt((beamPose.weaponSocket.x - beamPose.shoulder.x) ^ 2 + (beamPose.weaponSocket.y - beamPose.shoulder.y) ^ 2)
        assert(math.abs(plsReach - gunReach) < 1e-4, "Reverted Plasma must use identical warm-up reach to Gun")
        assert(beamReach == beamReach and beamReach < gunReach, "Beam Laser warm-up must pull weapon closer to shoulder than Gun")
    end

    local function runV315FixesAndSniperRocketTests(pState, pActor, hubWorld)
        -- 63. v0.31.5 Crouch-Jump Fix, Grapple Jump-Retract Fix & Accelerating Sniper Rocket Launcher
        local WorldSimulator = require("src.entities.world_simulator")
        local Factions = require("src.config.factions")

        -- 63a. Crouch-jump in a 1-tile ceiling duct must deal ZERO self-damage & block jump; S+Space catwalk drop still works
        local cw = { W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
            tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30) }
        for tx = 0, 39 do WorldGrid.setTile(cw, tx, 20, Tiles.ID.ROCK) end
        -- Low ceiling at ty = 18 (bottom y = 608) over floor at ty = 20 (top y = 640) -> 32px duct!
        WorldGrid.setTile(cw, 10, 18, Tiles.ID.ROCK)
        local cState = GameState.new(9301)
        local cPlayer = PlayerStats.newPlayer(cState)
        cPlayer.x = 10.5 * 32; cPlayer.y = 20 * 32; cPlayer.vx = 0; cPlayer.vy = 0; cPlayer.onGround = true
        cPlayer.crouching = true; cPlayer.h = Constants.HUMANOID_CROUCH_HEIGHT; cPlayer.hp = cPlayer.maxHP
        local cCtx = { world = cw, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        local baseInput = { left = false, right = false, up = false, down = false, jumpPressed = true, jumpHeld = true, fire = false, aimAngle = 0 }
        for _ = 1, 10 do
            WorldSimulator.update(cCtx, cState, cPlayer, 1 / 60, baseInput, nil)
        end
        assert(cPlayer.hp == cPlayer.maxHP and cPlayer.vy == 0,
            "Jumping while crouched under a 1-tile ceiling must NOT deal ceiling slam damage or launch upward (hp=" .. tostring(cPlayer.hp) .. ", vy=" .. tostring(cPlayer.vy) .. ")")

        -- Verify S + Space catwalk drop-through still works
        WorldGrid.setTile(cw, 20, 20, Tiles.ID.CATWALK)
        cPlayer.x = 20.5 * 32; cPlayer.y = 20 * 32; cPlayer.crouching = true; cPlayer.h = Constants.HUMANOID_CROUCH_HEIGHT; cPlayer.dropTimer = 0
        WorldSimulator.update(cCtx, cState, cPlayer, 1 / 60, { left = false, right = false, up = false, down = true, jumpPressed = true, jumpHeld = false, fire = false, aimAngle = 0 }, nil)
        assert(cPlayer.dropTimer > 0, "S + Space on a catwalk must still trigger drop-through")

        -- 63b. Pressing Space (jump) while latched must RETRACT the grapple hook visibly instead of vanishing
        local gw = { W = 40, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
            tiles = WorldGrid.newByteGrid(40, 30), bg = WorldGrid.newByteGrid(40, 30) }
        for tx = 0, 39 do WorldGrid.setTile(gw, tx, 20, Tiles.ID.ROCK) end
        for tx = 8, 12 do WorldGrid.setTile(gw, tx, 14, Tiles.ID.ROCK) end
        local gState = GameState.new(9302)
        gState.equipped.grapple = ItemFactory.makeGrappleHook(9303, 1, 1.0, false, "cable", 1, 3.0)
        local gPlayer = PlayerStats.newPlayer(gState)
        gPlayer.x = 10.5 * 32; gPlayer.y = 20 * 32; gPlayer.vx = 0; gPlayer.vy = 0; gPlayer.onGround = true
        local gCtx = { world = gw, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = true, grappleDown = true, up = false, down = false, left = false, right = false, jumpPressed = false, aimAngle = -math.pi * 0.5 }, nil)
        for _ = 1, 40 do
            GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, down = false, left = false, right = false, jumpPressed = false, aimAngle = -math.pi * 0.5 }, nil)
            Physics.step(gw, gPlayer, 0.016)
            if gPlayer.grapple.state == "latched" then break end
        end
        assert(gPlayer.grapple.state == "latched" and gPlayer.tether and gPlayer.tether.hookBody, "Grapple hook must latch onto overhead ceiling")
        GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, down = false, left = false, right = false, jumpPressed = true, aimAngle = -math.pi * 0.5 }, nil)
        assert(gPlayer.vy < -200, "Jumping off a latched grapple hook must still grant upward jump boost")
        assert(gPlayer.tether ~= nil and gPlayer.grapple.state == "retracting"
            and gPlayer.tether.forceRetract == true and gPlayer.tether.reelingHook == true
            and gPlayer.tether.hookBody and gPlayer.tether.hookBody.snagged == false,
            "Pressing Space while latched must visibly RETRACT the hook back to shoulder instead of vanishing")
        for _ = 1, 60 do
            GrapplingHook.update(gCtx, gState, gPlayer, 0.016, { grapplePressed = false, grappleDown = false, up = false, down = false, left = false, right = false, jumpPressed = false, aimAngle = -math.pi * 0.5 }, nil)
            Physics.step(gw, gPlayer, 0.016)
            if gPlayer.grapple.state == "idle" then break end
        end
        assert(gPlayer.grapple.state == "idle" and gPlayer.tether == nil, "Retracting hook must stow cleanly at shoulder after jump-off")

        -- 63c. Accelerating Sniper Rocket: 0G, zero drag, terrible close / devastating far (Homing unchanged)
        local rocketW = ItemFactory.makeWeapon(9310, 1, 1.0, false, "ranged", "rocket", 1, 3.0)
        local homingW = ItemFactory.makeWeapon(9311, 1, 1.0, false, "ranged", "homing", 1, 3.0)
        assert(rocketW.drag == 0 and rocketW.gravityScale == 0 and math.abs(rocketW.rate - Constants.ROCKET_BASE_RATE) < 1e-6 and rocketW.spread == 0.008,
            "Rocket Launcher must use 0G, zero drag, ROCKET_BASE_RATE (1.50s), and tight sniper spread (0.008)")
        assert(homingW.gravityScale == 1.0 and homingW.drag == Constants.BALLISTIC_DRAG_COEFF,
            "Homing Launcher must stay decoupled with gravity + drag")
        assert(ItemFactory.describeItem(rocketW):find("ROCKET (ACCEL", 1, true) ~= nil, "Rocket tooltip must show ROCKET (ACCEL ...)")

        local rw = { W = 120, H = 40, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
            tiles = WorldGrid.newByteGrid(120, 40), bg = WorldGrid.newByteGrid(120, 40) }
        local rState = GameState.new(9312)
        local rPlayer = PlayerStats.newPlayer(rState)
        rPlayer.x = 120; rPlayer.y = 600; rPlayer.vx = 0; rPlayer.vy = 0; rPlayer.onGround = true; rPlayer.energy = rPlayer.maxEnergy
        local rCtx = { world = rw, players = { { player = rPlayer, state = rState } }, localPlayer = rPlayer, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        PlayerCombat.firePrimary(rCtx, rState, rPlayer, rocketW, 0, nil, nil, true)
        local rp = rCtx.projectiles[1]
        assert(rp and rp.accelRocket == true and rp.grav == 0 and rp.drag == 0, "Fired rocket must be zero-G, zero-drag accelRocket")
        local v0 = math.sqrt(rp.vx * rp.vx + rp.vy * rp.vy)
        rp.vy = 0; rp.thrustDirX = 1; rp.thrustDirY = 0 -- isolate 0G sag from random 0.008 rad sniper spread
        local y0 = rp.y
        assert(v0 < 450, "Rocket must launch sluggishly from tube (v0=" .. string.format("%.1f", v0) .. ")")
        for _ = 1, 60 do
            Projectiles.updateAll(rCtx, rState, rPlayer, 1 / 60, nil)
        end
        local v1 = math.sqrt(rp.vx * rp.vx + rp.vy * rp.vy)
        assert(#rCtx.projectiles == 1 and v1 > 1700 and math.abs(rp.y - y0) < 1e-3,
            "Rocket must accelerate straight along 0G line past 1700 px/s with zero sag (v1=" .. string.format("%.1f", v1) .. ", dy=" .. tostring(rp.y - y0) .. ")")

        -- Close-range dud vs long-range supersonic snipe damage check
        local closeFoe = CreatureMod.GearlessCreature.new({ x = 220, y = 600, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
        local snipeFoe = CreatureMod.GearlessCreature.new({ x = 1120, y = 600, level = 1, baseHP = 500, baseMass = 100, faction = Factions.ID.HOSTILE })
        closeFoe:recalculateStats(); closeFoe.hp = 500
        snipeFoe:recalculateStats(); snipeFoe.hp = 500
        local closeRk = { x = 215, y = 574, vx = 500, vy = 0, grav = 0, drag = 0, r = 5.5,
            projectileType = "rocket", explosive = true, detonateOnSolid = true, accelRocket = true, forceDetonate = true,
            warheadEnergy = 100, blastRadius = Constants.ROCKET_BASE_RADIUS, owner = rPlayer, faction = Factions.ID.CORPORATE, life = 5 }
        local snipeRk = { x = 1115, y = 574, vx = 1850, vy = 0, grav = 0, drag = 0, r = 5.5,
            projectileType = "rocket", explosive = true, detonateOnSolid = true, accelRocket = true, forceDetonate = true,
            warheadEnergy = 100, blastRadius = Constants.ROCKET_BASE_RADIUS, owner = rPlayer, faction = Factions.ID.CORPORATE, life = 5 }
        local dCtx = { world = rw, players = {}, enemies = { closeFoe, snipeFoe }, guards = {}, projectiles = { closeRk, snipeRk }, particles = {}, texts = {}, fx = {}, loot = {} }
        Projectiles.updateAll(dCtx, rState, rPlayer, 0.016, nil)
        local closeDmg = 500 - closeFoe.hp
        local snipeDmg = 500 - snipeFoe.hp
        assert(snipeDmg > closeDmg * 3.0,
            "Supersonic sniper rocket must deal >3x close-range dud damage (close=" .. string.format("%.1f", closeDmg) .. ", snipe=" .. string.format("%.1f", snipeDmg) .. ")")
        assert(Formulas.rocketBlastRadiusScale(Formulas.rocketSpeedDamageScale(1850)) > Formulas.rocketBlastRadiusScale(Formulas.rocketSpeedDamageScale(500)),
            "Sniper rocket blast radius must expand with speed")
    end

    local function runV320WeaponComponentTests(pState, pActor, hubWorld)
        -- 64. v0.32.0 Composable Weapon Component Engine, Automatic Tradeoffs & Runtime Combos
        local WeaponComponents = require("src.config.weapon_components")
        local ItemsData = require("src.config.items_data")
        local AIController = require("src.entities.ai_controller")
        local Factions = require("src.config.factions")

        -- 64a. All 8 existing archetypes resolve cleanly via WeaponComponents; Gun is 1.0x baseline
        assert(#ItemsData.RANGED_TYPES == 8, "All 8 ranged weapons must resolve from WeaponComponents")
        for _, tmpl in ipairs(ItemsData.RANGED_TYPES) do
            assert(tmpl.components and tmpl.weaponTags, "Resolved weapon '" .. tostring(tmpl.sub) .. "' must carry components & weaponTags")
        end
        local gunT = ItemsData.RANGED_BY_SUB.gun
        assert(gunT.tradeoffMassMult == 1.0 and gunT.rate == 1.0 and gunT.windupFraction == 0.50
            and gunT.drag == Constants.BALLISTIC_DRAG_COEFF and gunT.projMass == Constants.BALLISTIC_MASS,
            "Gun must be the exact 1.0x baseline weapon")

        -- 64b. Build-time validation guards reject illegal / broken definitions
        assert(not pcall(WeaponComponents.resolveAll, {
            { sub = "a", extends = "b", components = { projectile = true, cyclic = true } },
            { sub = "b", extends = "a", components = { projectile = true, cyclic = true } },
        }), "Circular weapon inheritance must fail validation")
        assert(not pcall(WeaponComponents.createVariant, gunT, { sub = "bad_comp", components = { nonexistent = true } }),
            "Unknown weapon component must fail validation")
        assert(not pcall(WeaponComponents.createVariant, gunT, { sub = "bad_flat", components = { bounce = { bounces = 5 } } }),
            "Unknown/non-*Mult field override must fail validation")
        assert(not pcall(WeaponComponents.createVariant, gunT, { sub = "bad_slot", components = { beam = true } }),
            "Exclusive delivery slot conflict (projectile + beam) must fail validation")
        assert(not pcall(WeaponComponents.createVariant, gunT, { sub = "bad_req", components = { homing = true } }),
            "Missing required component (homing without thruster) must fail validation")
        assert(not pcall(WeaponComponents.createVariant, ItemsData.RANGED_BY_SUB.laser_beam, { sub = "bad_beam", components = { bounce = true } }),
            "Illegal combo (beam + bounce) must fail validation")
        assert(not pcall(WeaponComponents.createVariant, ItemsData.RANGED_BY_SUB.mine, { sub = "bad_mine", components = { homing = true } }),
            "Illegal combo (sticky + homing) must fail validation")

        -- 64c. Automatic stacked tradeoffs scale mass, rate, windup & propellant/guidance energy tax
        local rkT = ItemsData.RANGED_BY_SUB.rocket
        local hmT = ItemsData.RANGED_BY_SUB.homing
        assert(rkT.tradeoffMassMult > 1.0 and hmT.tradeoffMassMult > rkT.tradeoffMassMult,
            "Adding thruster + homing must stack carry mass tradeoff")
        assert(math.abs(rkT.windupFraction - 0.55) < 1e-6 and math.abs(hmT.windupFraction - 0.63) < 1e-6,
            "thruster (+0.05) and homing (+0.08) must stack pre-shot windup delay")
        assert(hmT.propellantBaseTax > rkT.propellantBaseTax,
            "homing guidance tax must stack on top of thruster propellant tax")

        -- 64d. Runtime combo variants work end-to-end with ZERO new engine code!
        local cw = { W = 80, H = 30, TILE = Constants.TILE_SIZE, noWrap = true, planetLevel = 1, gravity = Constants.GRAVITY,
            tiles = WorldGrid.newByteGrid(80, 30), bg = WorldGrid.newByteGrid(80, 30) }
        for tx = 0, 79 do WorldGrid.setTile(cw, tx, 20, Tiles.ID.ROCK) end
        local cState = GameState.new(9401)
        local cPlayer = PlayerStats.newPlayer(cState)
        cPlayer.x = 120; cPlayer.y = 14 * 32; cPlayer.vx = 0; cPlayer.vy = 0; cPlayer.onGround = true; cPlayer.energy = cPlayer.maxEnergy

        -- Combo 1: Homing Ricochet Disk (bounce + thruster + homing + kinetic_impact)
        local homingDiskT = WeaponComponents.createVariant(ItemsData.RANGED_BY_SUB.ricochet, {
            sub = "homing_disk",
            name = "Homing Disk",
            components = {
                thruster = { accelSpeedScaling = false, zeroG = false, zeroDrag = false },
                homing = true,
            },
        })
        assert(homingDiskT.tradeoffMassMult > ItemsData.RANGED_BY_SUB.ricochet.tradeoffMassMult
            and homingDiskT.rate > ItemsData.RANGED_BY_SUB.ricochet.rate,
            "Homing Ricochet Disk must pay stacked mass and rate tradeoffs")
        local homingDiskW = ItemFactory.makeWeapon(9402, 1, 1.0, false, "ranged", homingDiskT, 1, 3.0)
        assert(ItemFactory.describeItem(homingDiskW):find("BOUNCE", 1, true) ~= nil
            and ItemFactory.describeItem(homingDiskW):find("HOMING", 1, true) ~= nil,
            "Custom combo tooltip must list its active component tags")
        local foe = CreatureMod.GearlessCreature.new({ x = 360, y = 14 * 32 - 80, level = 1, baseHP = 200, baseMass = 100, faction = Factions.ID.HOSTILE })
        foe:recalculateStats(); foe.hp = 200
        local hdCtx = { world = cw, players = { { player = cPlayer, state = cState } }, localPlayer = cPlayer, enemies = { foe }, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        PlayerCombat.firePrimary(hdCtx, cState, cPlayer, homingDiskW, 0, nil, nil, true)
        local hdProj = hdCtx.projectiles[1]
        assert(hdProj and hdProj.bouncesAllSolids == true and hdProj.homing == true and (hdProj.rocketThrust or 0) > 0,
            "Homing Ricochet Disk projectile must inherit bounce + homing + thruster additively")
        hdProj.armTimer = 0
        for _ = 1, 10 do Projectiles.updateAll(hdCtx, cState, cPlayer, 0.02, nil) end
        assert(hdProj.vy < -10, "Homing Ricochet Disk must steer upward toward hostile target")

        -- Combo 2: Supersonic Kinetic Rail-Dart (0G zero-drag thruster + kinetic_impact, NO explosive)
        local railDartT = WeaponComponents.createVariant(gunT, {
            sub = "rail_dart",
            name = "Rail Dart",
            components = { thruster = true },
        })
        local railDartW = ItemFactory.makeWeapon(9403, 1, 1.0, false, "ranged", railDartT, 1, 3.0)
        local rdCtx = { world = cw, players = { { player = cPlayer, state = cState } }, localPlayer = cPlayer, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        cPlayer.energy = cPlayer.maxEnergy
        PlayerCombat.firePrimary(rdCtx, cState, cPlayer, railDartW, 0, nil, nil, true)
        local rdProj = rdCtx.projectiles[1]
        assert(rdProj and not rdProj.explosive and rdProj.kineticSpeedDamage == true and rdProj.accelRocket == true and rdProj.grav == 0 and rdProj.drag == 0,
            "Supersonic Kinetic Rail-Dart must be non-explosive 0G zero-drag accelerating kinetic projectile")
        for _ = 1, 60 do Projectiles.updateAll(rdCtx, cState, cPlayer, 1 / 60, nil) end
        assert(math.sqrt(rdProj.vx ^ 2 + rdProj.vy ^ 2) > 1700, "Rail-Dart must accelerate past 1700 px/s in 1.0s")
        local aimAng = AIController.solveWeaponAim({ weapon = railDartW }, foe, cPlayer.x, cPlayer.y - 34, 240, -80, cw)
        assert(aimAng == aimAng and math.abs(aimAng) < math.pi + 0.01, "AIController.solveWeaponAim must solve lead angle for custom thruster combos")

        -- Combo 3: Bouncing Sniper Rocket (reflects off solid wall & thrusts along reflected velocity!)
        local bounceRkT = WeaponComponents.createVariant(rkT, {
            sub = "bounce_rocket",
            name = "Bounce Rocket",
            components = { bounce = { dragMult = 1.0 }, explosive = { detonateOnSolid = false } },
        })
        local bounceRkW = ItemFactory.makeWeapon(9404, 1, 1.0, false, "ranged", bounceRkT, 1, 3.0)
        WorldGrid.setTile(cw, 15, 12, Tiles.ID.ROCK)
        WorldGrid.setTile(cw, 15, 13, Tiles.ID.ROCK)
        WorldGrid.setTile(cw, 15, 14, Tiles.ID.ROCK)
        local brCtx = { world = cw, players = { { player = cPlayer, state = cState } }, localPlayer = cPlayer, enemies = {}, guards = {}, projectiles = {}, particles = {}, texts = {}, fx = {}, loot = {} }
        cPlayer.x = 13.5 * 32; cPlayer.y = 14 * 32; cPlayer.energy = cPlayer.maxEnergy
        PlayerCombat.firePrimary(brCtx, cState, cPlayer, bounceRkW, 0, nil, nil, true)
        local brProj = brCtx.projectiles[1]
        assert(brProj and brProj.bouncesAllSolids == true and brProj.detonateOnSolid == false and brProj.explosive == true,
            "Bouncing Sniper Rocket must bounce off walls without prematurely detonating")
        brProj.vx = 500; brProj.vy = 0; brProj.thrustDirX = 1; brProj.thrustDirY = 0
        for _ = 1, 15 do Projectiles.updateAll(brCtx, cState, cPlayer, 0.02, nil) end
        assert((brProj.bounces or 0) >= 1 and brProj.vx < -300,
            "Bouncing Sniper Rocket must thrust along reflected velocity after bouncing (vx=" .. string.format("%.1f", brProj.vx) .. ")")
    end

    runV23Tests(testHub, testPlanet)
    runV231Tests(testHub)
    runV306Tests()
    runV311ComponentAITests()
    runV314BeamLaserReworkTests(state, player, testHub)
    runV315FixesAndSniperRocketTests(state, player, testHub)
    runV320WeaponComponentTests(state, player, testHub)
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
    elseif smokeState.frames == 10 then
        session:enterTutorialMission()
    elseif smokeState.frames >= 13 then
        print("SMOKE RENDER OK")
        love.event.quit(0)
    end
end

return SmokeAndTests
