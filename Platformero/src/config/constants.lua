-- =============================================================================
-- PLATFORMERO — CANONICAL CONSTANTS (src/config/constants.lua)
-- Single source of truth for all tunable physics, combat, and world numbers.
-- Real physics units everywhere (HP, C, J, kg, px, s); zero 'Energy' overloading.
-- Edit directly and run play.bat (zero build step).
-- =============================================================================

local Constants = {}

-- Attributes & Resources
Constants.VITALITY_BASE = 1 -- Base Vitality attribute at 0 points
Constants.HP_PER_VITALITY = 100 -- Max HP granted per 1.0 Vitality
Constants.HP_BASE = Constants.VITALITY_BASE * Constants.HP_PER_VITALITY -- Base creature max HP at 0 Vitality points
Constants.BATTERY_BASE = 1 -- Base Battery attribute at 0 points
Constants.CHARGE_PER_BATTERY = 100 -- Max Charge granted per 1.0 Battery
Constants.CHARGE_BASE = Constants.BATTERY_BASE * Constants.CHARGE_PER_BATTERY -- Base suit max Charge at 0 Battery points
Constants.CHARGE_REGEN_RATIO_PER_SEC = 1 / 6 -- Continuous Charge recharge fraction per second
Constants.CHARGE_REGEN_BASE = Constants.CHARGE_BASE * Constants.CHARGE_REGEN_RATIO_PER_SEC -- Base suit recharge current at 0 Battery points
Constants.STRENGTH_BASE = 1 -- Base Strength attribute at 0 points
Constants.ACCURACY_BASE = 1 -- Base Accuracy attribute at 0 points (CR = Acc - 1)

-- Combat & Kinetic Physics
Constants.MASS_BASE = 100 -- Base unarmored humanoid mass
Constants.ARMOR_QUALITY_BASE = 1 -- Base unarmored Armor Quality
Constants.PENETRATION_BASE = 1 -- Base Penetration
Constants.AR_BASE = 2 -- Base Armor Rating factor so equal-level MASS_BASE gives AR = 1.0: AR = AR_BASE * (Q / (Pen + Q)) * (Mass / MASS_BASE)
Constants.AVERAGE_FIGHT_DURATION = 3 -- Target equal-tier fight duration
Constants.TARGET_HIT_INTERVAL = 1 -- Starter gun firing interval (1 shot/s)
Constants.DAMAGE_ROLL_MIN = 0.5 -- Post-mitigation damage roll floor (50%)
Constants.DAMAGE_ROLL_MAX = 1.5 -- Post-mitigation damage roll ceiling (150%)
Constants.WEAPON_CHARGE_PER_SEC = Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION -- Baseline weapon Charge draw per second
Constants.JOULES_PER_CHARGE = 750000 -- Muzzle Kinetic Energy (J) produced per 1.0 Charge spent
Constants.WEAPON_POWER_WATTS = Constants.WEAPON_CHARGE_PER_SEC * Constants.JOULES_PER_CHARGE -- Baseline weapon kinetic output power in Watts (J/s)
Constants.DAMAGE_PER_JOULE = 0.000003 -- Universal Kinetic Energy to raw HP damage (bullets & walls)
Constants.WEAPON_RAW_DPS_BASE = Constants.WEAPON_POWER_WATTS * Constants.DAMAGE_PER_JOULE -- Baseline Lv.1 weapon raw DPS at muzzle
Constants.COLLISION_PEN_PER_KG = Constants.PENETRATION_BASE / Constants.MASS_BASE -- Mass-scaled collision Penetration (Square-Cube Law)
Constants.ITEM_MASS_PER_BULK = 2 -- Physical mass (kg) per bulk unit for non-armor items (weapons & grapples)

-- Ballistics & Drag
Constants.BALLISTIC_MASS = 27 -- Base ballistic slug mass (scales with gun level 2^(L/10), keeping muzzle speed constant)
Constants.BALLISTIC_DRAG_COEFF = 0.0005 -- Pure quadratic air drag coefficient for ballistic slugs
Constants.LASER_MASS = 30 -- Base laser bolt effective impulse mass (zero gravity; scales with gun level 2^(L/10))
Constants.LASER_DRAG_COEFF = 0.00084 -- Pure quadratic atmospheric attenuation drag for plasma bolts
Constants.GRAVITY = 1140 -- Standard downward gravitational acceleration
Constants.BODY_QUADRATIC_DRAG = 0.0005 -- Quadratic air drag at MASS_BASE (scales by MASS_BASE / mass)
Constants.BODY_STOKES_DRAG = 0.3 -- Linear Stokes air resistance at MASS_BASE
Constants.BODY_RESTITUTION = 0.20 -- Realistic default bounciness for creatures (soft/armored bodies)
Constants.WALK_SPEED_BASE = 175 -- Unarmored 0-STR walk velocity
Constants.JUMP_SPEED_BASE = 390 -- Unarmored 0-STR jump velocity (all creatures)
Constants.WALK_WORK_BASE = 0.5 * Constants.MASS_BASE * Constants.WALK_SPEED_BASE * Constants.WALK_SPEED_BASE -- Base actuator work to accelerate MASS_BASE to WALK_SPEED_BASE
Constants.JUMP_WORK_BASE = 0.5 * Constants.MASS_BASE * Constants.JUMP_SPEED_BASE * Constants.JUMP_SPEED_BASE -- Base actuator work to launch MASS_BASE at JUMP_SPEED_BASE (all creatures)
Constants.HAZARD_REPULSION_WORK = 7 -- Upward mechanical work imparted on hazard contact

-- Progression & Rating
Constants.ATTRIBUTE_STEP = math.pow(2, 0.1) -- 2^(1/10) multiplier per attribute point or gear level
Constants.RAW_LEVEL1_COMBAT_RATING = Constants.WEAPON_RAW_DPS_BASE * (Constants.HP_BASE * (Constants.AR_BASE * 0.5 * Constants.ATTRIBUTE_STEP)) -- Unnormalized Lv.1 geared Combat Rating (DPS * EHP)
Constants.LEVEL1_COMBAT_RATING_ANCHOR = 25 -- Normalized Lv.1 Combat Rating (= RewardBudget, 4 kills -> 100 XP)
Constants.HUB_DISTANCE_RATING_SCALE = 0.045 -- Enemy Combat Rating scaling per LY from Hub
Constants.CREATURE_LEVEL_OFFSET = -3 -- Shifts procedural creature & boss levels back by 3 (negative levels scale via 2^(L/10), displayed as Lv.0)
Constants.CREATURE_RATING_VARIANCE_MIN = 0.75 -- Per-enemy random Combat Rating floor (75%)
Constants.CREATURE_RATING_VARIANCE_MAX = 1.3 -- Per-enemy random Combat Rating ceiling (130%)
Constants.GUARDIAN_RATING_MULT = 3.5 -- Vault Guardian Combat Rating multiplier
Constants.OMEGA_RATING_MULT = 12 -- Final Boss Combat Rating multiplier
Constants.CHEST_SUPPLY_RATING_MULT = 1.5 -- Supply chest reward budget multiplier
Constants.CHEST_VAULT_RATING_MULT = 3.2 -- Vault chest reward budget multiplier
Constants.CHEST_BOSS_RATING_MULT = 6 -- Boss cache reward budget multiplier
Constants.REWARD_UNITS_PER_RATING = 1 -- 1:1 normalized RewardBudget = CombatRating

-- World Grid
Constants.WORLD_WIDTH_TILES = 320
Constants.WORLD_HEIGHT_TILES = 144
Constants.TILE_SIZE = 32
Constants.WORLD_WIDTH_PIXELS = Constants.WORLD_WIDTH_TILES * Constants.TILE_SIZE

-- Ballistics & Drag
Constants.PROJECTILE_MIN_SPEED = 50 -- Negligible speed (px/s) at which bullets dissipate naturally
Constants.PROJECTILE_MAX_LIFE = 30 -- Safety ceiling (s) so stalled bullets can never leak memory
Constants.PROJECTILE_INHERIT_VELOCITY = 1 -- Full Galilean shooter velocity addition (zero magic fractions)

-- Progression & Rating
Constants.PROGRESSION_EXPONENT = 0.5 -- Sub-linear x^0.5 scaling (Value ~ P_item^2)
Constants.GEAR_STAT_EXPONENT = 0.25 -- ArmorMass & Weapon Energy/Damage scale by P_item^0.25
Constants.GEAR_RANDOM_ROLL_MIN = 1 -- Uniform(1, 5) roll for Armor weight & Weapon energy draw
Constants.GEAR_RANDOM_ROLL_MAX = 5
Constants.GEAR_RANDOM_ROLL_MEAN = 3
Constants.WEAPON_CHARGE_DRAW_BASE = Constants.WEAPON_CHARGE_PER_SEC / Constants.GEAR_RANDOM_ROLL_MEAN -- Per-roll baseline Charge draw (mean roll 3.0 preserves WEAPON_CHARGE_PER_SEC)
Constants.GEAR_BASE_VALUE = 65 -- Reference sticker value of a Lv.1 (P_item = 1.0) weapon/armor
Constants.GEAR_DROP_TAIL_EXPONENT = 2 -- Pareto tail alpha: P(Bonus >= b) = b^-alpha
Constants.LOOT_PARETO_ALPHA = 2 -- 5-Step Pareto Loot Roll alpha
Constants.AVERAGE_PARETO_DISTRIBUTION_BONUS = Constants.LOOT_PARETO_ALPHA / (Constants.LOOT_PARETO_ALPHA - 1.0) -- Equals 2.0
Constants.LOOT_UNIFORM_ROLL_MAX = 2.0 / Constants.AVERAGE_PARETO_DISTRIBUTION_BONUS -- Equals 1.0 (0%..100%)

-- Kinematics & Universal Creature Movement (Player == Creature policy: zero PLAYER_* physics constants!)
Constants.CREATURE_GROUND_ACCEL = 1180 -- Universal baseline ground acceleration (scaled by groundAccelMult * motorMassRatio)
Constants.CREATURE_GROUND_FRICTION = 1080 -- Universal stopping/bracing inertia (scaled by motorMassRatio)
Constants.CREATURE_AIR_ACCEL = 540 -- Universal mid-air steering acceleration (conserves slingshot speed!)
Constants.CREATURE_AIR_BRAKE = 340 -- Universal mid-air counter-steering force
Constants.CREATURE_SLOW_SPEED_MULT = 0.55 -- Walk speed multiplier while slowed
Constants.WALL_SLAM_MIN_SPEED = 205 -- Impact speed threshold for wall-slam FX
Constants.HEAVY_LANDING_SPEED = 360 -- Fall speed that triggers landing dust + camera thud
Constants.CREATURE_FLY_ACCEL_X = 280 -- Smooth horizontal thruster acceleration (px/s^2)
Constants.CREATURE_FLY_ACCEL_Y = 360 -- Smooth net vertical climb acceleration (px/s^2)
Constants.CREATURE_FLY_MAX_THRUST_ACCEL = 1850 -- Circular thruster force budget per kg (~1.62G)
Constants.CREATURE_FLY_VEL_GAIN_X = 2.6 -- Proportional horizontal velocity-to-force gain (1/s)
Constants.CREATURE_FLY_VEL_GAIN_Y = 3.2 -- Proportional vertical velocity-to-force gain (1/s)
Constants.CREATURE_FLY_MAX_VY = 140 -- Target vertical hover climb speed (px/s)
Constants.CREATURE_FLY_Y_GAIN = 2.5 -- Proportional altitude tracking gain (1/s)
Constants.FLY_FUEL_MAX = 10.0 -- Independent fixed fuel tank for flying creatures (zero stat scaling)
Constants.FLY_FUEL_BURN_PER_G_SEC = 1.0 -- Fuel burned/sec at 1.0G thrust (scales linearly with thrust)
Constants.FLY_FUEL_REGEN_GROUND = 2.8 -- Fuel refilled/sec while resting on solid ground
Constants.FLY_FUEL_LAND_RATIO = 0.22 -- AI begins controlled landing descent to refuel below 22%
Constants.FLY_FUEL_RESUME_RATIO = 0.45 -- AI lifts off again past 45% fuel in combat (90% patrolling)
Constants.FLY_SAFE_LAND_VY = 115 -- Controlled landing descent speed while refueling

-- Collision, Hazards & Combat Timers (Shared Identically by ALL Creatures)
Constants.TILE_WALL_MASS = 1000000 -- Solid wall/floor/ceiling tile mass (kg) -> M_wall/(M_body+M_wall) ≈ 1.0
Constants.COLLISION_MIN_HP_RATIO = 0.05 -- Ignore collision damage if post-mitigation damage < 5% of target maxHP
Constants.BODY_COLLISION_OVERLAP_RATIO = 0.45 -- Hitbox overlap fraction for creature-to-creature ramming/stomp
Constants.RAM_MIN_CLOSING_SPEED = 180 -- Minimum closing speed (px/s) that counts as a physical ram impact
Constants.SAFE_LANDING_JUMP_MULT = 1.15 -- Non-overhead collision cushion (floors, walls, side rams) relative to creature jumpVel
Constants.HIT_FLASH_DURATION = 0.12 -- Brief white damage flash duration (s) on any creature hit
Constants.HAZARD_BASE_DAMAGE = 12 -- Base raw damage on hazard contact (scales exponentially with planet level)
Constants.HAZARD_TICK_COOLDOWN = 0.65 -- Cooldown (s) between repeated spike/lava ticks ONLY (NEVER blocks bullets!)
Constants.HAZARD_REPULSION_X_RATIO = 0.45 -- Horizontal knock-back ratio relative to vertical hazard repulsion speed

-- Humanoid Geometry, Stance & Weapons (Shared by Player, Raiders, Guards, Neural Lab Fighters)
Constants.HUMANOID_STANDING_HEIGHT = 52 -- Standing collision hitbox height (inside 64x64 visual frame)
Constants.HUMANOID_CROUCH_HEIGHT = 30 -- Crouched hitbox height (ducks under horizontal chest-height bolts)
Constants.HUMANOID_STANDING_SHOULDER_Y = -34 -- Standing shoulder/muzzle/grapple origin offset from feet
Constants.HUMANOID_CROUCH_SHOULDER_Y = -20 -- Crouched shoulder/muzzle/grapple origin offset from feet
Constants.HUMANOID_CROUCH_SPEED_RATIO = 0.45 -- Walk speed multiplier while crouching
Constants.HUMANOID_CROUCH_BRACING_MULT = 2.5 -- Ground bracing friction & horizontal recoil absorption multiplier while crouched
Constants.CREATURE_RECOIL_GROUND_LOCK = 0.1 -- Brief motor-yield window after firing so ground recoil visibly slides
Constants.MOTION_TRAIL_MIN_SPEED = 260 -- Minimum speed (px/s) to spawn high-velocity afterimage trail
Constants.MOTION_TRAIL_MIN_SPEED_SQ = Constants.MOTION_TRAIL_MIN_SPEED * Constants.MOTION_TRAIL_MIN_SPEED
Constants.MOTION_TRAIL_LIFETIME = 0.18 -- Lifetime (s) of each motion-trail ghost frame
Constants.RECOIL_MOMENTUM_SCALE = 1 -- Exact 1:1 Newton's Third Law recoil momentum (pellets * m_p * v_0)
Constants.GROUND_RECOIL_BRACE_MULT = 1 -- Grounded leg-brace impulse multiplier relative to walking momentum (mass * walkSpeed)
Constants.WEAPON_WINDUP_FRACTION = 0.5 -- Pre-shot attack animation fraction of weapon.rate (0.5 before shot)
Constants.WEAPON_RECOVERY_FRACTION = 0.5 -- Post-shot recovery animation fraction of weapon.rate (0.5 after shot)
Constants.COYOTE_TIME_SECONDS = 0.1
Constants.CATWALK_DROP_DURATION = 0.24
Constants.WEAPON_SWAP_DURATION = 1.5

-- Grappling Hook (v0.28.0 — persistent weighted ballistic hook + corner-wrapping rope)
Constants.GRAPPLE_RETRACT_SPEED = 1450
Constants.GRAPPLE_MIN_ROPE_LENGTH = 16 -- Shortest reel-in length (px) so humanoids can crest & vault wall lips
Constants.GRAPPLE_BASE_PULL_FORCE = 250000 -- Default winch force (N); snappy lift at 93 kg, still fails if m*g > 250 kN!
Constants.GRAPPLE_SWING_FORCE = 75000 -- Tangential pump force (N) when pressing A/D on rope (a = F / body.mass)
Constants.GRAPPLE_MIN_RANGE = 160     -- Minimum randomized grapple cable length (px)
Constants.GRAPPLE_REEL_OUT_RATIO = 0.65 -- Speed ratio of rappelling down when holding S
Constants.GRAPPLE_RELEASE_JUMP_FACTOR = 0.92 -- Mass-scaled jump-off factor on Space (-player.jumpVel * factor)
Constants.GRAPPLE_SWING_DAMPING = 0.1 -- Rope air damping at MASS_BASE (scales by MASS_BASE / body.mass)
Constants.GRAPPLE_STRETCH_CORRECTION_RATE = 10 -- Baumgarte passive cable stretch recovery gain (1/s)
Constants.GRAPPLE_MAX_CORRECTION_SPEED = 260 -- Passive cable stretch recovery velocity cap (px/s)
Constants.GRAPPLE_HOOK_MASS_RATIO = 0.50 -- Fraction of equipped grapple rig mass carried in the throwable claw head
Constants.GRAPPLE_HOOK_MIN_MASS = 1.0 -- Minimum physical hook head mass (kg)
Constants.GRAPPLE_HOOK_RESTITUTION = 0.35 -- Metallic bounce restitution of the claw head against solid tiles
Constants.GRAPPLE_HOOK_DRAG_COEFF = 0.0003 -- Quadratic aerodynamic drag on flying hook head
Constants.GRAPPLE_HOOK_BASE_MASS = 2.0 -- Reference Lv.1 hook head mass (kg) for level-invariant drag scaling
Constants.GRAPPLE_HOOK_FLOOR_FRICTION = 520 -- Ground friction decel (px/s^2) on sliding/settling hook head
Constants.GRAPPLE_HOOK_SUBSTEP_PX = 10 -- Anti-tunneling max substep displacement (px) for flying hook head
Constants.GRAPPLE_CORNER_EPS = 1.5 -- Outset offset (px) keeping wrapped rope corner pivots outside solid tiles
Constants.GRAPPLE_MAX_PIVOTS = 12 -- Safety cap on wrapped corner pivots per rope
Constants.GRAPPLE_STOW_DIST = 26 -- Distance (px) from shoulder at which a returning unsnagged hook stows

-- Economy, Fuel & Debt
Constants.GLOBAL_CASH_MULTIPLIER = 1
Constants.BASE_FUEL_COST = 2 -- Sticker price (px) per 1.0 LY of Jump Fuel
Constants.FUEL_SELL_RATIO = 0.25
Constants.SHIP_FUEL_START = 30 -- Starting Jump Fuel in ship tank (LY)
Constants.SHIP_MAX_FUEL_BASE = 40 -- Base ship Jump Fuel tank capacity (LY)
Constants.SHIP_FUEL_TANK_UPGRADE_STEP = 25 -- Extra Jump Fuel tank capacity (LY) per QoL upgrade tier
Constants.ITEM_SALVAGE_RATIO = 0.25 -- 100% vendor buy / 50% loot-budget charge / 25% resale
Constants.LOOT_CHARGE_RATIO = 0.5 -- Dropped items deduct 50% of sticker value from enemy pixel budget
Constants.VENDOR_BASE_BUDGET = 650 -- Persisted Hub Quartermaster sticker budget at Threat 1
Constants.VENDOR_RESTOCK_COST = 75 -- Fee to summon a fresh vendor shipment at current Hub
Constants.STIM_COST = 55
Constants.STIM_MASS = 0.5 -- Physical mass (kg) per carried Health Stim (1000 stims = 500 kg!)
Constants.STIM_HEAL_FRACTION = 0.45 -- Fraction of maxHP restored when consuming a Health Stim
Constants.MEDICAL_BILL_FLAT = 150
Constants.DEBT_INTEREST_INTERVAL = 60
Constants.DEBT_INTEREST_RATE = 0.05
Constants.AUTOSAVE_INTERVAL = 25
Constants.TOW_BASE_FEE = 120
Constants.TOW_FEE_PER_LY = 5

-- Atlas & Audio
Constants.ATLAS_SIZE = 512
Constants.ATLAS_COLUMNS = 16
Constants.MUSIC_VOLUME = 0.16
Constants.SFX_VOLUME = 0.35
Constants.SPRITE_BATCH_CAPACITY = 4200

-- Hub Layout
Constants.HUB_LEFT_X = 100
Constants.HUB_RIGHT_X = 177
Constants.HUB_CEILING_Y = 19
Constants.HUB_UPPER_DECK_Y = 26
Constants.HUB_MAIN_DECK_Y = 34
Constants.HUB_LOWER_DECK_Y = 42
Constants.HUB_BASE_Y = 45
Constants.HUB_WEST_INNER_X = 106
Constants.HUB_HANGAR_LEFT_X = 102
Constants.HUB_LIFT_WALL_WEST_X = 133
Constants.HUB_LIFT_WALL_EAST_X = 141
Constants.HUB_LIFT_SHAFT_X = 136
Constants.HUB_LIFT_SHAFT_WIDTH = 3
Constants.HUB_QOL_WALL_X = 154
Constants.HUB_DOOR_HEIGHT = 3
Constants.HUB_STAIR_LENGTH = 8
Constants.HUB_UPPER_STAIR_START_X = 158
Constants.HUB_LOWER_STAIR_START_X = 163
Constants.HUB_ELEVATOR_SPEED = 190
Constants.HUB_AMBIENT_DARKNESS = 0.14
Constants.DOOR_ANIMATION_SPEED = 4.2
Constants.STAIR_SNAP_BELOW = 8
Constants.STAIR_SNAP_ABOVE = 24

-- UI & Interaction
Constants.STAR_BG_COUNT = 70
Constants.TITLE_PANEL_WIDTH = 460
Constants.TITLE_PANEL_HEIGHT = 350
Constants.TITLE_BUTTON_WIDTH = 320
Constants.TITLE_BUTTON_HEIGHT = 38
Constants.TITLE_BUTTON_GAP = 48
Constants.PAUSE_PANEL_WIDTH = 300
Constants.PAUSE_PANEL_HEIGHT = 388
Constants.PAUSE_BUTTON_WIDTH = 200
Constants.PAUSE_BUTTON_HEIGHT = 34
Constants.PAUSE_BUTTON_GAP = 42
Constants.HUB_TERMINAL_RANGE_X = 54
Constants.HUB_TERMINAL_RANGE_Y = 64
Constants.HUB_DOOR_RANGE_X = 52
Constants.HUB_DOOR_RANGE_Y = 64
Constants.HUB_LIFT_CALL_RANGE_X = 76
Constants.HUB_DOOR_CLEAR_PADDING = 14
Constants.HUB_LIFT_STAND_TOLERANCE = 14

-- Camera Look-Ahead (Hold RMB to smoothly pan toward cursor; release to return)
Constants.CAMERA_LOOK_SPEED = 4.5
Constants.CAMERA_RETURN_SPEED = 7.5
Constants.CAMERA_LOOK_MAX_X = 480
Constants.CAMERA_LOOK_MAX_Y = 300

-- v0.23.0 Physics Tiles, Wall-Kick, Stomp, Floating Platforms, Jetpack & Glider
Constants.GRAV_FIELD_RADIUS_TILES = 3
Constants.GRAV_BG_ACCEL = 980
Constants.GRAV_WALL_ACCEL = 1280
Constants.GRAV_FIELD_SOFTENING = 28
Constants.UPDRAFT_WIND_SPEED = 560
Constants.UPDRAFT_DRAG_COEFF = 3.2
Constants.TAR_VISCOUS_DRAG = 6.5
Constants.MAG_RAIL_BOOST_ACCEL = 1100
Constants.BRITTLE_TILE_BREAK_ENERGY = 2500000
Constants.ICE_FRICTION_MULT = 0.10
Constants.TAR_FRICTION_MULT = 2.60
Constants.MAG_RAIL_FRICTION_MULT = 0.18

Constants.WALL_KICK_COYOTE_SECONDS = 0.14
Constants.WALL_KICK_HORIZONTAL_SHARE = 0.45
Constants.STOMP_NORMAL_MIN_Y = 0.40

Constants.FLOAT_PLAT_DEFAULT_MASS = 280
Constants.FLOAT_PLAT_SPRING_K = 4200
Constants.FLOAT_PLAT_DAMPING = 900
Constants.FLOAT_PLAT_HORIZ_SPRING_K = 1600
Constants.FLOAT_PLAT_HORIZ_DAMPING = 500
Constants.FLOAT_PLAT_RESTITUTION = 0.40

Constants.JETPACK_THRUST_FORCE = 225000
Constants.JETPACK_FUEL_LY_PER_SEC = 1.2
Constants.GLIDER_LIFT_COEFF = 0.0048
Constants.GLIDER_INDUCED_DRAG_COEFF = 0.0022
Constants.GLIDER_UPDRAFT_AREA_MULT = 2.6

Constants.MAG_RAIL_DIR_THRESHOLD = 10
Constants.MIN_SURFACE_ACCEL_MULT = 0.12
Constants.PROJECTILE_MAX_BOUNCES = 3
Constants.GLIDER_AUTO_DEPLOY_VY = 40
Constants.GLIDER_MIN_AIRSPEED_SQ = 100
Constants.GLIDER_MIN_HORIZ_LIFT = 0.25
Constants.GLIDER_FORWARD_PITCH_BIAS = 0.35
Constants.FLOAT_PLAT_WIDTH = 96
Constants.FLOAT_PLAT_HEIGHT = 16
Constants.FLOAT_PLAT_LAND_TOLERANCE_VY = 20
Constants.FLOAT_PLAT_SNAP_ABOVE = 10
Constants.FLOAT_PLAT_SNAP_BELOW = 12
Constants.FLOAT_PLAT_BOUNCE_MIN_VY = 15
Constants.BACKPACK_VISIBLE_ROWS = 11
Constants.BACKPACK_SCROLL_STEP = 4
Constants.BANK_TRANSFER_PER_LY_BULK = 2.0
Constants.BANK_TRANSFER_MIN_FEE = 5
Constants.ZONE_CREATURE_RESPAWN_SECONDS = 45
Constants.ZONE_CHEST_RESPAWN_SECONDS = 120
Constants.ZONE_HIBERNATE_SECONDS = 60
Constants.PARTY_XP_SHARE_RANGE = 1600
Constants.SERVER_TICK_HZ = 60
Constants.NET_SNAPSHOT_HZ = 25
Constants.NET_INTEREST_HALF_W = 1280
Constants.NET_INTEREST_HALF_H = 820
Constants.GRAPPLE_SNAP_RANGE_MULT = 1.65

Constants.GRAPPLE_PENDULUM_MIN_NY = 0.15 -- Min downward normal component (ny) below anchor for pendulum swing pumping
Constants.GRAPPLE_TAUT_SLACK_MARGIN = 2.0 -- Max slack (px) for tether to count as taut for swing pumping

Constants.NN_SIGHT_HALF_W = 960             -- Half of 1920px screen width: horizontal player sight limit (px)
Constants.NN_SIGHT_HALF_H = 540             -- Half of 1080px screen height: vertical player sight limit (px)
Constants.NN_SIGHT_RADIUS = math.sqrt(Constants.NN_SIGHT_HALF_W * Constants.NN_SIGHT_HALF_W + Constants.NN_SIGHT_HALF_H * Constants.NN_SIGHT_HALF_H) -- Screen center-to-corner sight radius (~1101.45 px)

Constants.GUARD_COUNT = 2 -- Humanoid security guards posted at planet starting platform
Constants.GUARD_LEVEL_BONUS = 10 -- Guard level bonus above planet baseline enemy level
Constants.GUARD_POST_OFFSET_X = 76 -- Horizontal offset (px) from landing portal for left/right guard posts
Constants.POST_REGEN_HP_FRAC_PER_SEC = 0.08 -- Post-regeneration component: heals 8% maxHP/sec on post out of combat
Constants.POST_REGEN_COMBAT_DELAY = 4.0     -- Seconds since last damage before post_regeneration activates
Constants.POST_REGEN_RADIUS = 96            -- Max distance (px) from leashPost for post_regeneration to apply
Constants.GUARD_LEASH_RANGE = 420 -- Max distance (px) guards patrol away from their post
Constants.GUARD_DETECT_RANGE = Constants.NN_SIGHT_RADIUS -- Fair 1920x1080 screen sight range (~1101 px) for guards
Constants.GUARD_PREFERRED_RANGE = 220 -- Preferred combat engagement distance (px) for guards

-- Unified Creature AI (v0.24.0 — Chunk 1: Perception, Ballistics, Feelers, Separation)
Constants.AI_LOS_STEP_PX = 14               -- Tile-raycast step size (px) for line-of-sight checks
Constants.AI_MEMORY_DURATION = 3.5          -- Seconds creature remembers last-seen target position
Constants.AI_THREAT_MEMORY_DURATION = 4.0   -- Seconds creature prioritizes a recent attacker
Constants.AI_SEPARATION_RADIUS = 44         -- Soft ally spacing radius (px) to prevent same-faction stacking
Constants.AI_SEPARATION_SPEED_RATIO = 0.45  -- Max walk-speed fraction contributed by soft ally separation
Constants.AI_BALLISTIC_MAX_LEAD_TIME = 1.25 -- Cap (s) on ballistic/velocity lead prediction horizon
Constants.AI_CLIFF_SAFE_DROP_TILES = 4      -- Max drop (tiles) ground AI walks off without jumping/braking
Constants.AI_FLY_FEELER_DIST_PX = 48        -- Obstacle-avoidance feeler length (px) for flying creatures
Constants.AI_CREATURE_DETECT_RANGE = Constants.NN_SIGHT_RADIUS -- Fair 1920x1080 screen sight range (~1101 px) for enemies
Constants.AI_LOW_CHARGE_RATIO = 0.22        -- Charge ratio below which ranged AI enters RECHARGE_COVER
Constants.AI_RECHARGE_RESUME_RATIO = 0.55   -- Charge ratio hysteresis to resume ENGAGE after recharging
Constants.AI_LOW_HP_RATIO = 0.28            -- HP ratio threshold for cautious archetypes to fall back
Constants.AI_STATE_SWITCH_BONUS = 0.08      -- Utility hysteresis bonus preventing frame-to-frame state flicker
Constants.AI_INVESTIGATE_ARRIVE_PX = 24     -- Horizontal arrival radius (px) to clear lastSeenX investigation
Constants.AI_DODGE_DETECT_RANGE = 260       -- Max distance (px) at which humanoid AI detects incoming head-level shots to crouch-dodge
Constants.AI_WINDUP_SCALE = 0.45            -- AI pre-shot windup fraction of fire rate (readable telegraph before firing)
Constants.AI_MIN_WINDUP = 0.14              -- Minimum visible pre-shot telegraph duration (s)
Constants.AI_PACK_MAX_FUEL = 1.6            -- Internal pack burst budget (s) for AI Jetpack usage
Constants.AI_PACK_REGEN_RATE = 0.45         -- Grounded recharge rate (s/s) for AI Jetpack fuel
Constants.AI_GRAPPLE_COOLDOWN = 2.4         -- Cooldown (s) between AI grapple-hook climbs
Constants.AI_GRAPPLE_MAX_DURATION = 1.6     -- Max duration (s) an AI stays tethered before releasing
Constants.AI_POUNCE_MIN_DIST = 85           -- Min distance (px) for Stalker coiled ballistic pounce
Constants.AI_POUNCE_MAX_DIST = 260          -- Max distance (px) for Stalker coiled ballistic pounce
Constants.AI_POUNCE_WINDUP = 0.26           -- Readable coil telegraph duration (s) before Stalker pounce
Constants.AI_POUNCE_COOLDOWN = 2.2          -- Cooldown (s) between Stalker ballistic pounces
Constants.AI_PROBE_DODGE_VEL = 220          -- Vertical evasive jink target velocity (px/s) for flying Probes
Constants.NAV_CHUNK_TILES = 16              -- Horizontal spatial bucket width (tiles) for Platform Navigation Graph
Constants.NAV_MAX_SPAN_TILES = 12           -- Max platform node span (tiles) before splitting for localized vertical routing
Constants.NAV_MAX_JUMP_UP_PX = 128          -- Max vertical jump-up link height (px) pre-baked in NavGraph
Constants.NAV_MAX_JUMP_HORIZ_PX = 210       -- Max horizontal jump gap (px) pre-baked in NavGraph
Constants.NAV_MAX_DROP_PX = 280             -- Max safe vertical drop link height (px) pre-baked in NavGraph
Constants.NAV_MAX_DROP_HORIZ_PX = 140       -- Max horizontal offset (px) for drop-down links in NavGraph
Constants.NAV_MAX_GRAPPLE_UP_PX = 340       -- Max vertical climb height (px) for grapple/jetpack NavGraph links
Constants.NAV_MAX_GRAPPLE_HORIZ_PX = 240    -- Max horizontal reach (px) for grapple/jetpack NavGraph links
Constants.NAV_MAX_ASTAR_EXPANSIONS = 96     -- Bounded A* node expansion cap per path query
Constants.NAV_REPATH_INTERVAL = 0.45        -- Minimum seconds between AI NavGraph A* repaths
Constants.NAV_ENGAGE_DY_PX = 48             -- Vertical delta (px) above which ground AI engages NavGraph routing
Constants.NAV_TAKEOFF_TOLERANCE_PX = 24     -- Horizontal proximity (px) to edge takeoffX to trigger jump/drop/grapple
Constants.NAV_ARRIVE_TOLERANCE_PX = 28      -- Vertical tolerance (px) to advance to the next NavGraph edge
Constants.AI_STUCK_TIME = 0.45              -- Seconds of blocked movement before triggering AI unstick reflex
Constants.AI_STUCK_MIN_MOVE_PX = 10         -- Minimum displacement (px) per stuck window to count as progress
Constants.AI_UNSTICK_DURATION = 0.28        -- Duration (s) of brief unstick back-step / jump recovery
Constants.AI_FLY_WALL_SCAN_TILES = 10       -- Vertical scan depth (tiles) for flying AI to clear blocking walls
Constants.AI_FLY_STRAFE_INTERVAL = 1.8      -- Seconds between flying Probe orbital strafe direction flips
Constants.NN_INPUT_SIZE = 120               -- Fair 1920x1080 vision + local feelers + ecosystem drives + multi-entity + fuel/explosive sensors
Constants.NN_HIDDEN_SIZE = 44               -- Feed-forward hidden layer width (RMSNorm + tanh)
Constants.NN_GRU_SIZE = 32                  -- Recurrent GRU memory cell width
Constants.NN_OUTPUT_SIZE = 12               -- Universal outputs (moveX/Y, jump, crouch, drop, aimX/Y, fire, grapple, gAimX/Y, utility)
Constants.NN_DECISION_INTERVAL = 0.08       -- Seconds between neural forward passes (~12.5 Hz play-time inference)
Constants.NN_RAY_MAX_DIST = Constants.NN_SIGHT_RADIUS -- Max tile-raycast length (px) matching 1920x1080 corner radius
Constants.NN_RAY_STEP_PX = 20               -- Sub-tile raycast step (< 0.65 tile) balancing corner fidelity and speed
Constants.NN_PROJ_VEL_NORM = 1500           -- Projectile speed normalization scale (px/s) so fast bullets never clip
Constants.NN_ES_SIGMA = 0.04                -- OpenAI ES Gaussian perturbation std-dev (fan-in safe for zero-init head)
Constants.NN_ES_LR = 0.03                   -- OpenAI ES AdamW learning rate
Constants.NN_ES_PAIRS = 20                  -- Antithetic mirrored noise pairs per ES generation
Constants.NN_EVAL_ARENAS = 4                -- Distinct randomized arenas averaged per candidate per generation (CRN)
Constants.NN_WEIGHT_DECAY = 0.0005          -- Gentle L2 weight decay for stable overnight training
Constants.NN_ANCHOR_DECAY = 0.004           -- Elastic pull toward prior checkpoint weights during continual patch fine-tuning
Constants.NN_ES_GRAD_CLIP = 5.0             -- Gradient L2 norm clip guarding AdamW against rare rollout spikes
Constants.NN_SIM_DT = 1 / 30                -- Fixed headless physics timestep (s) for NN training rollouts
Constants.NN_EPISODE_SECONDS = 11.0         -- Max episode duration (s) per training evaluation rollout
Constants.NN_REWARD_DAMAGE_TAKEN_PER_MAX_HP = -100 -- -1 per -1 HP taken at 100 maxHP (scales cleanly by % maxHP)
Constants.NN_REWARD_DAMAGE_DEALT_PER_MAX_HP = 200  -- +2 per -1 enemy HP dealt at 100 maxHP (scales cleanly by % maxHP)
Constants.NN_REWARD_DEATH_EARLY = -400      -- Early-stage death penalty (keeps 50/50 fights positive EV while learning)
Constants.NN_REWARD_DEATH = -800            -- Full survival-priority death penalty once competent (emaWinRate >= 65%)
Constants.NN_DEATH_SCALE_WIN_START = 0.25   -- Rolling win rate where death penalty begins ramping from -400 to -800
Constants.NN_DEATH_SCALE_WIN_END = 0.65     -- Rolling win rate where death penalty reaches full -800
Constants.NN_REWARD_KILL = 400              -- Bonus for finishing off the enemy
Constants.NN_REWARD_TIME_PER_SEC = -1       -- Gentle -1/s time cost to encourage decisive engagements
Constants.NN_SHAPING_FADE_DMG = 0.75        -- Competence-gated auto-annealing: shaping fades to 0 at 75% avg dmg dealt
Constants.NN_REWARD_NEW_TILE = 1            -- +1 per newly visited tile (gentle tie-breaker, never beats combat)
Constants.NN_REWARD_NEW_TILE_CAP = 10       -- Max exploration bonus per episode (prevents jump-spam reward hacks)
Constants.NN_REWARD_GRAPPLE_SWING = 2       -- +2 per effective tethered grapple swing (real displacement, zero spam)
Constants.NN_GRAPPLE_MIN_DISP_PX = 128      -- Min displacement (px, 4 tiles) while tethered to count as an effective swing
Constants.NN_REWARD_GRAPPLE_CAP = 12        -- Max grapple shaping bonus per episode (6 effective swings)
Constants.NN_CLOSE_MISS_RADIUS = 320        -- Closest-approach aiming funnel radius (px) for missed projectiles
Constants.NN_REWARD_CLOSE_MISS_MAX = 4.0    -- Max bonus for a near-miss grazing the opponent (divided by pellet count)
Constants.NN_REWARD_CLOSE_MISS_CAP = 24.0   -- Max projectile closest-approach bonus per episode
Constants.NN_REWARD_AIM_TRACK_PER_SEC = 4.5 -- Sharp cos^4 sightline aim-tracking reward/s (fades to 0 as dmg rises)
Constants.NN_REWARD_AIM_TRACK_CAP = 32.0    -- Max sightline aim-tracking bonus per episode
Constants.NN_HUNT_RANGE_PX = 500            -- Distance outside which PBRS hunting potential applies (0 bias inside 500px)
Constants.NN_REWARD_HUNT_PER_100PX = 4.0    -- Telescoping potential reward per 100px closed from outside combat range
Constants.NN_REWARD_HUNT_CAP = 20.0         -- Clamp on net PBRS hunting reward per episode
Constants.NN_ES_LR_DECAY = 0.0005           -- Inverse-time LR decay per gen: lr = NN_ES_LR / (1 + gen * decay)
Constants.NN_HOF_MAX_SIZE = 16              -- Max historical snapshots kept in Stage 3 PFSP Hall-of-Fame pool
Constants.NN_HOF_SAVE_INTERVAL = 10         -- Generations between Hall-of-Fame snapshot captures
Constants.NN_PFSP_EPS = 0.10                -- Floor weight for Prioritized Fictitious Self-Play opponent sampling
Constants.NN_VAL_ARENAS = 8                 -- Held-out validation arenas (all 8 archetypes, L/R & multi-morphology balanced)
Constants.NN_EMA_ALPHA = 0.10               -- Rolling EMA smoothing factor for fitness, damage, and win rate
Constants.NN_MIN_KILL_DMG_FRAC = 0.05       -- Min % enemy maxHP dealt required to earn kill bonus (blocks suicide freebies)
Constants.NN_VEL_NORM_X = 500               -- Horizontal body speed normalization (px/s) for NN inputs
Constants.NN_VEL_NORM_Y = 700               -- Vertical body speed normalization (px/s) for NN inputs
Constants.NN_PLAT_VEL_NORM = 300            -- Floating platform vertical speed normalization (px/s) for NN inputs
Constants.NN_MOVE_DEADZONE = 0.15           -- Horizontal/vertical stick deadzone for NN move output
Constants.NN_AIM_DEADZONE = 0.05            -- Aim vector deadzone for NN aim output
Constants.NN_THRESH_JUMP = 0.20             -- Output threshold to trigger/hold jump (avoids Gen-0 bunny-hopping)
Constants.NN_THRESH_CROUCH = 0.30           -- Output threshold to trigger crouch / melee pounce coil
Constants.NN_THRESH_DROP = 0.40             -- Output threshold to drop through catwalks & floating platforms
Constants.NN_THRESH_FIRE = 0.0              -- Output threshold to pull trigger (centered at tanh midpoint)
Constants.NN_THRESH_GRAPPLE = 0.35          -- Output threshold to fire/hold grapple hook (prevents Gen-0 lava yank)
Constants.NN_THRESH_REEL = 0.20             -- Vertical stick threshold to reel grapple in/out
Constants.NN_THRESH_UTILITY = 0.35          -- Output threshold for secondary gadget / eat / mate / interact action (out[11])
Constants.NN_GRAPPLE_AIM_DIST = 260         -- 2D grapple aim projection distance (px) along (gAimX, gAimY)
Constants.NN_ARENA_MIN_LEVEL = 1            -- Min randomized planet level in NN training arenas
Constants.NN_ARENA_MAX_LEVEL = 25           -- Max randomized planet level in NN training arenas
Constants.NN_GRAV_MIN_MULT = 0.50           -- Min randomized gravity multiplier in NN arenas (low-G moon)
Constants.NN_GRAV_MAX_MULT = 1.55           -- Max randomized gravity multiplier in NN arenas (heavy world)
Constants.NN_GRAV_DEFAULT_PROB = 0.40       -- Probability of standard 1.0G per arena (60% randomized G)
Constants.NN_BOT_MIN_RANGE = 160            -- Sparring bot preferred close-range backstep threshold (px)
Constants.NN_BOT_MAX_RANGE = 360            -- Sparring bot preferred far-range approach threshold (px)
Constants.NN_STAGE1_BOT_FIRE_MULT = 2.2     -- Stage 1 sparring bot fire-interval multiplier (slower shots)
Constants.NN_STAGE1_BOT_SPEED = 0.45        -- Stage 1 sparring bot movement speed multiplier
Constants.NN_STAGE1_BOT_JITTER = 0.16       -- Stage 1 sparring bot aim sway (rad, ~9 deg)
Constants.NN_STAGE2_BOT_FIRE_MULT = 1.0     -- Stage 2 sparring bot fire-interval multiplier (full weapon rate)
Constants.NN_STAGE2_BOT_SPEED = 0.85        -- Stage 2 sparring bot movement speed multiplier
Constants.NN_STAGE2_BOT_JITTER = 0.04       -- Stage 2 sparring bot aim sway (rad, ~2.3 deg)
Constants.NN_STAGE_MIN_GENS = 25            -- Minimum generations per stage before auto-advancing
Constants.NN_STAGE1_THRESHOLD = 135         -- Mean fitness to auto-advance Stage 1 -> Stage 2
Constants.NN_STAGE2_THRESHOLD = 210         -- Mean fitness to auto-advance Stage 2 -> Stage 3 (Self-Play)

-- v0.31.1 Modular Component-Brain AI Architecture & 3-Phase Training Environment
Constants.NN_COMP_CHECKPOINT_BIN = "ai_components_v3.bin"
Constants.NN_COMP_CHECKPOINT_META = "ai_components_v3_meta.lua"
Constants.NN_INTENT_BUS_SIZE = 4            -- Combat -> Locomotion bus (want_range, want_brace, want_strafe, urgency)

-- Per-component RMSNorm-GRU + Skip layouts (all 5 combined = 24,590 floats ~98.4 KB)
Constants.NN_LOCO_WALK_IN = 90
Constants.NN_LOCO_WALK_HID = 32
Constants.NN_LOCO_WALK_GRU = 24
Constants.NN_LOCO_WALK_OUT = 8

Constants.NN_LOCO_FLY_IN = 74
Constants.NN_LOCO_FLY_HID = 28
Constants.NN_LOCO_FLY_GRU = 20
Constants.NN_LOCO_FLY_OUT = 4

Constants.NN_COMBAT_RANGED_IN = 52
Constants.NN_COMBAT_RANGED_HID = 28
Constants.NN_COMBAT_RANGED_GRU = 20
Constants.NN_COMBAT_RANGED_OUT = 8

Constants.NN_COMBAT_MELEE_IN = 40
Constants.NN_COMBAT_MELEE_HID = 20
Constants.NN_COMBAT_MELEE_GRU = 16
Constants.NN_COMBAT_MELEE_OUT = 7

Constants.NN_COMBAT_BOMBER_IN = 44
Constants.NN_COMBAT_BOMBER_HID = 20
Constants.NN_COMBAT_BOMBER_GRU = 16
Constants.NN_COMBAT_BOMBER_OUT = 7

-- Phase 1 Isolated Locomotion (A -> B + Turret + Intent Ring + Fuel/Recovery) rewards
Constants.NN_LOCO_ARRIVAL_RADIUS = 56       -- Waypoint arrival radius (px)
Constants.NN_LOCO_EPISODE_SECONDS = 9.0     -- Max duration per Phase 1 A->B episode (s)
Constants.NN_LOCO_REWARD_ARRIVAL = 140.0    -- Bonus for reaching waypoint B
Constants.NN_LOCO_REWARD_ARRIVAL_SPEED = 45.0 -- Extra speed bonus scaled by remaining time fraction
Constants.NN_LOCO_REWARD_PROGRESS = 95.0    -- PBRS net distance reduction reward toward B
Constants.NN_LOCO_REWARD_MOVE = 18.0        -- Non-stagnation unique tile exploration reward
Constants.NN_LOCO_REWARD_SURVIVE = 35.0     -- Bonus for surviving episode without dying
Constants.NN_LOCO_REWARD_INTENT = 30.0      -- Drill C bonus for obeying synthetic Intent Bus
Constants.NN_LOCO_REWARD_DODGE_SHOT = 12.0  -- Drill B bonus per incoming shot dodged safely
Constants.NN_LOCO_PENALTY_DAMAGE = -110.0   -- Scaled by HP fraction lost
Constants.NN_LOCO_PENALTY_DEATH = -120.0    -- Lethal fall / hazard / turret kill penalty
Constants.NN_LOCO_PENALTY_STALL = -25.0     -- Timeout penalty when moving < 48px closer to B
Constants.NN_LOCO_PENALTY_FUEL_EMPTY = -18.0 -- Flyer empty-fuel stall penalty

-- Phase 1/2/3 Training Schedule & Component *Mult Domain Randomization
Constants.NN_COMP_DAGGER_EPOCHS = 30
Constants.NN_COMP_PHASE1_GENS = 20
Constants.NN_COMP_PHASE2_GENS = 20
Constants.NN_COMP_ES_PAIRS = 14
Constants.NN_JOINT_ROUND_GENS = 8
Constants.NN_JOINT_CYCLES = 3
Constants.NN_JOINT_RETENTION_FRAC = 0.15    -- 15% Phase 1 A->B retention mixed into Loco joint rounds
Constants.NN_MULT_RAND_MIN = 0.65           -- Lower bound for *Mult component randomization
Constants.NN_MULT_RAND_MAX = 1.40           -- Upper bound for *Mult component randomization
Constants.NN_LOCO_NO_JUMP_PROB = 0.10       -- 10% of loco_walk Phase 1 episodes test jumpSpeedMult = 0

-- v0.30.0 Weapons, Continuous Beam Laser, Ricochet Disk & Physical Blast Wave Arsenal
Constants.LASER_BEAM_MAX_RANGE = 1200       -- Max instant raycast length for continuous Beam Laser (px)
Constants.LASER_BEAM_ATTENUATION = 0.0014   -- Atmospheric beam divergence attenuation (1/px, Gun range parity)
Constants.LASER_BEAM_STEP_PX = 8            -- Raycast step size for instant beam hit detection (px)
Constants.LASER_BEAM_TICK_INTERVAL = 0.12   -- Popup/crit pulse interval while holding continuous beam (s)
Constants.LASER_BEAM_EFFICIENCY = 1.0       -- Full 1:1 Charge -> Joules conversion (balanced by big warm-up telegraph)
Constants.LASER_BEAM_CHARGE_MULT = 1.8      -- High-charge burst drain rate (1.8x baseline Charge/s while ignited)
Constants.LASER_BEAM_WINDUP = 1.25          -- Big pre-ignition warm-up telegraph duration (s) before beam fires
Constants.LASER_BEAM_SPOOL_TIME = 0         -- Instant 100% power once warm-up completes (no post-ignition cold ramp)
Constants.LASER_BEAM_SPOOL_MIN = 1.0        -- Full output immediately upon beam ignition
Constants.LASER_BEAM_RESTART_CHARGE_RATIO = 0.25 -- Must recharge to 25% maxEnergy after emptying before re-warming

-- Tutorial Playground Respawn Timers
Constants.TEST_ARENA_RESPAWN_SECONDS = 4.0
Constants.TEST_ARENA_TARGET_RESPAWN_SECONDS = 2.5
Constants.TEST_ARENA_BRITTLE_RESPAWN_SECONDS = 8.0

Constants.RICOCHET_MASS = 38                -- Baseline mass of a Ricochet disk (kg)
Constants.RICOCHET_DRAG_COEFF = 0.00095     -- Aerodynamic drag coeff for Ricochet disks
Constants.RICOCHET_BASE_BOUNCES = 4         -- Baseline bounces off solid walls
Constants.RICOCHET_RESTITUTION = 0.80       -- Baseline elastic restitution on solid walls

Constants.BLAST_BASE_RADIUS = 104           -- Fallback explosion blast radius (px)
Constants.BLAST_DAMAGE_SHARE = 0.72         -- Share of blast energy dealt as direct damage (rest -> outward impulse)
Constants.BLAST_SHATTER_MULT = 1.35         -- BRITTLE_ROCK shatter KE multiplier for explosions

Constants.GRENADE_MASS = 38                 -- Baseline grenade shell mass (kg)
Constants.GRENADE_DRAG_COEFF = 0.00045      -- Aerodynamic drag coeff for grenades
Constants.GRENADE_BASE_FUSE = 2.2           -- Baseline grenade fuse timer (s)
Constants.GRENADE_BASE_RESTITUTION = 0.55   -- Baseline grenade bounce restitution
Constants.GRENADE_BASE_RADIUS = 112         -- Baseline grenade blast radius (px)

Constants.ROCKET_MASS = 32                    -- Baseline rocket warhead mass (kg)
Constants.ROCKET_LAUNCH_ENERGY_SHARE = 0.04   -- Sluggish close-range tube ejection (~301 px/s, shootable & weak close)
Constants.ROCKET_GYRO_LIFT_RATIO = 0.65       -- Powered aerodynamic fin/gimbal gravity-trim ratio for gravity rockets/homing
Constants.ROCKET_BASE_PROPELLANT_SHARE = 0.10 -- Baseline energy share spent on rocket propulsion
Constants.ROCKET_BASE_THRUST_ACCEL = 1600     -- Sustained zero-drag forward sniper acceleration (px/s^2)
Constants.ROCKET_BASE_FUEL_SEC = 3.5          -- Long sniper rocket motor burn duration (s)
Constants.ROCKET_BASE_RADIUS = 118            -- Focused sniper blast radius (px, scales with speed)
Constants.ROCKET_BASE_RATE = 1.50             -- Deliberate 1.50s sniper rocket reload (1.5x Charge/shot)
Constants.ROCKET_SPEED_REF = 1350             -- Reference speed (px/s) for 1.0x warhead energy (~530 px)
Constants.ROCKET_SPEED_DMG_EXP = 1.5          -- Kinetic warhead power exponent (v / ROCKET_SPEED_REF)^1.5
Constants.ROCKET_SPEED_DMG_MIN = 0.20         -- Point-blank dud floor (20% warhead energy)
Constants.ROCKET_SPEED_DMG_MAX = 2.80         -- Cross-map supersonic sniper cap (280% warhead energy)

Constants.HOMING_MASS = 28                    -- Baseline homing missile mass (kg)
Constants.HOMING_LAUNCH_ENERGY_SHARE = 0.32   -- Launch tube energy share for Homing missiles (decoupled from sniper Rocket)
Constants.HOMING_BASE_PROPELLANT_SHARE = 0.18 -- Baseline energy share spent on guidance + thrust
Constants.HOMING_BASE_THRUST_ACCEL = 1950   -- Baseline forward missile thrust accel (px/s^2)
Constants.HOMING_BASE_TURN_ACCEL = 2400     -- Baseline finite lateral steering accel (px/s^2)
Constants.HOMING_BASE_FUEL_SEC = 2.4        -- Baseline homing missile fuel burn duration (s)
Constants.HOMING_ARM_DELAY = 0.08           -- Delay (s) before homing guidance locks onto a hostile
Constants.HOMING_LOCK_RANGE = 880           -- Max forward-cone target lock range (px)
Constants.HOMING_LOCK_COS_MIN = 0.15        -- Cosine of half-angle of forward lock cone
Constants.HOMING_BASE_RADIUS = 114          -- Baseline homing missile blast radius (px)

Constants.MINE_MASS = 34                    -- Baseline proximity mine mass (kg)
Constants.MINE_BASE_ARM_DELAY = 0.50        -- Baseline arming delay after sticking to solid surface (s)
Constants.MINE_BASE_TRIGGER_RADIUS = 56     -- Baseline proximity trigger radius (px)
Constants.MINE_BASE_RADIUS = 120            -- Baseline mine blast radius (px)
Constants.MINE_MAX_ACTIVE_PER_OWNER = 4     -- Max simultaneous planted/active mines per owner
Constants.MINE_LIFETIME = 45.0              -- Lifetime (s) of a planted mine

-- v0.30.1 Pass 2: Living Bomb (Bomber Probe) & AI Explosive Safety
Constants.BOMBER_PROBE_TRIGGER_DIST = 64    -- Proximity distance (px) that arms Bomber Probe fuse
Constants.BOMBER_PROBE_FUSE = 0.45          -- Glowing arming fuse duration (s) before Bomber Probe detonates
Constants.BOMBER_PROBE_BLAST_RADIUS = 124   -- Physical blast wave radius (px) of Bomber Probe detonation
Constants.BOMBER_PROBE_BLAST_MULT = 3.2     -- Core damage energy multiplier (x shotEnergy) on detonation
Constants.AI_EXPLOSIVE_SAFE_DIST_MULT = 1.15 -- Min safe distance multiplier (x blastRadius) for AI explosive fire

-- v0.30.2 Guard Ally-Defense & Kamikaze Probe Cluster/Ally-Safety Priorities
Constants.NN_GUARD_REWARD_ALLY_DEATH = -1200   -- Top priority: keeping allies alive dominates self & kills
Constants.NN_GUARD_REWARD_ALLY_DMG_PER_HP = -450 -- Heavy penalty per % ally HP lost
Constants.NN_GUARD_REWARD_ALLY_ALIVE = 350     -- Bonus when tracked ally survives the bout
Constants.NN_GUARD_REWARD_SELF_DEATH = -600    -- Second priority: staying alive outranks killing enemies
Constants.NN_GUARD_REWARD_SELF_DMG_PER_HP = -180 -- Penalty per % self HP lost
Constants.NN_GUARD_REWARD_ENEMY_DMG_PER_HP = 150 -- Third priority: damaging enemies
Constants.NN_GUARD_REWARD_ENEMY_KILL = 250     -- Third priority: killing enemies
Constants.GUARD_ALLY_PROTECT_RANGE = 320       -- Distance (px) within which a Guard intercepts threats to an ally
Constants.GUARD_SELF_PRESERVE_HP_RATIO = 0.40  -- HP ratio below which a Guard retreats when allies are safe

Constants.NN_BOMBER_REWARD_ENEMY_DMG_PER_HP = 450 -- Top priority: maximize blast damage to enemies
Constants.NN_BOMBER_REWARD_ENEMY_KILL = 200    -- Bonus per hostile enemy killed
Constants.NN_BOMBER_REWARD_ALLY_DMG_PER_HP = -600 -- Heavy friendly-fire penalty per % ally HP damaged
Constants.NN_BOMBER_REWARD_ALLY_KILL = -500    -- Severe penalty per ally killed by blast
Constants.NN_BOMBER_REWARD_WASTED_DEATH = -150 -- Penalty only if Bomber dies dealing < 5% enemy HP
Constants.BOMBER_CLUSTER_LINK_MULT = 1.8       -- Cluster link radius (x blastRadius) for multi-enemy diving
Constants.BOMBER_ALLY_AVOID_MULT = 1.15        -- Ally avoidance flank radius (x blastRadius) around target cluster
Constants.BOMBER_ALLY_HOLD_FUSE_MULT = 0.85    -- Hold voluntary proximity fuse when single-target & ally inside radius

return Constants
