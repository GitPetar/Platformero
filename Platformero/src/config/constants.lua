-- All game numbers in one place so you can tweak them easily.
local Constants = {}

-- World grid dimensions (in tiles and pixels)
Constants.WORLD_WIDTH_TILES = 320
Constants.WORLD_HEIGHT_TILES = 144
Constants.TILE_SIZE = 32
Constants.WORLD_WIDTH_PIXELS = Constants.WORLD_WIDTH_TILES * Constants.TILE_SIZE
Constants.WORLD_HEIGHT_PIXELS = Constants.WORLD_HEIGHT_TILES * Constants.TILE_SIZE
Constants.WORLD_HALF_WIDTH_PIXELS = Constants.WORLD_WIDTH_PIXELS * 0.5

-- Core Combat Pacing & Balance Anchors (v0.19.0 — Exact User-Defined Formulas)
Constants.BASE_HP = 100                       -- Base humanoid HP (stored as float, displayed as integer)
Constants.BASE_BATTERY = 100                  -- Base humanoid Battery (stored as float, displayed as integer)
Constants.AVERAGE_FIGHT_DURATION = 3          -- Target equal-tier fight duration (seconds)
Constants.BASE_BATTERY_REGEN_PER_SEC = 1 / 6  -- BatteryRegen = maxBattery * BASE_BATTERY_REGEN_PER_SEC (continuous, never pauses)
Constants.BASE_CREATURE_MASS = 100            -- Base humanoid mass (kg)
Constants.BASE_NAKED_ARMOR = 1                -- Base naked Armor Quality
Constants.BASE_NAKED_PENETRATION = 1          -- Base naked Penetration
Constants.ARMOR_RATING_PER_KG_MULTIPLIER = 0.01 -- AR = (TotalQ / (Pen + TotalQ)) * TotalMass * 0.01

-- Compatibility aliases & derived baselines
Constants.PLAYER_BASE_HP = Constants.BASE_HP
Constants.PLAYER_BASE_ENERGY = Constants.BASE_BATTERY
Constants.PLAYER_BASE_ENERGY_REGEN = Constants.BASE_BATTERY * Constants.BASE_BATTERY_REGEN_PER_SEC
Constants.DAMAGE_PER_ENERGY = 0.5             -- 1 battery -> 0.5 raw damage -> / AR(0.50) = 1.0 post-mitigation dmg/battery (3s kill!)
Constants.TARGET_HITS_TO_KILL = Constants.AVERAGE_FIGHT_DURATION
Constants.TARGET_HIT_INTERVAL = 1.0           -- Starter gun: 1 shot/sec, spending BASE_BATTERY / 3 per shot
Constants.DAMAGE_ROLL_MIN = 0.50              -- Post-mitigation damage roll floor (50%)
Constants.DAMAGE_ROLL_MAX = 1.50              -- Post-mitigation damage roll ceiling (150%, mean = 100%)

Constants.BATTERY_BASE_POWER = (Constants.BASE_BATTERY / Constants.AVERAGE_FIGHT_DURATION) * Constants.DAMAGE_PER_ENERGY
Constants.WEAPON_BASE_ENERGY_PER_SEC = Constants.BASE_BATTERY / Constants.AVERAGE_FIGHT_DURATION
-- Lv.1 geared reference: AR = 0.5 * 100 * 2^0.1 * 0.01 = 0.535887, EHP = 100 * 0.535887 = 53.5887, DPS = (100/3)*0.5 = 16.6667
Constants.RAW_LEVEL1_POWER = Constants.BATTERY_BASE_POWER * (Constants.BASE_HP * (0.5 * math.pow(2, 0.1)))
Constants.LEVEL1_POWER_ANCHOR = 25.0          -- Normalized Level-1 EnemyPower (= RewardBudget, 4 kills -> 100 XP)

-- Unified Kinetic Energy <-> Damage Conversion (SINGLE universal constant for bullets, collisions & knockback!)
--   1 Damage = 125,000 kg*px^2/s^2  <=>  KINETIC_ENERGY_TO_DAMAGE = 0.000008
Constants.KINETIC_ENERGY_TO_DAMAGE = 0.000008
Constants.PROJECTILE_KE_SPEED_SCALE = 1.0 / Constants.KINETIC_ENERGY_TO_DAMAGE -- 125,000 (exact inverse; 1:1 Joule-for-Joule)
Constants.PROJECTILE_AIR_DRAG = 0.0012        -- Regular ballistic bullet pure quadratic air drag (affected by gravity)
Constants.ENERGY_BULLET_AIR_DRAG = 0.0032     -- Higher pure quadratic drag for zero-gravity energy/laser bullets
Constants.PROJECTILE_MIN_SPEED = 50           -- Negligible speed (px/s) at which bullets dissipate naturally
Constants.PROJECTILE_MAX_LIFE = 30.0          -- Safety ceiling (s) so stalled bullets can never leak memory
Constants.PROJECTILE_INHERIT_VELOCITY = 1.0   -- Full Galilean shooter velocity addition (zero magic fractions)
Constants.GUN_BULLET_MASS = 4.0               -- Ballistic slug mass -> ~1,000 px/s visible muzzle speed & punchy knockback
Constants.ENERGY_BULLET_MASS = 1.6            -- Energy bolt mass -> ~1,480 px/s snappy bolt & lighter knockback
Constants.ENEMY_PROJ_MASS = 2.0               -- Standard enemy projectile mass for symmetric inelastic knockback
Constants.ENEMY_PROJ_SPEED = 350              -- Standard enemy projectile launch speed (px/s)

-- Galaxy Distance Scaling & Enemy Power Randomization
Constants.HUB_DISTANCE_POWER_SCALE = 0.045    -- Enemy Power rises with LY distance from Central Hub (0, 0)
Constants.ENEMY_POWER_VARIANCE_MIN = 0.75     -- Per-enemy random Power floor (75% of planet baseline)
Constants.ENEMY_POWER_VARIANCE_MAX = 1.30     -- Per-enemy random Power ceiling (130% of planet baseline)
Constants.GUARDIAN_POWER_MULTIPLIER = 3.5     -- Vault Guardian Power multiplier over standard mobs
Constants.OMEGA_POWER_MULTIPLIER = 12.0       -- Final Boss Power multiplier over standard mobs

-- Power, Progression, 2^(1/10) Gear Levels & Armor/Penetration Math (Zero Hard Caps)
Constants.PROGRESSION_EXPONENT = 0.5          -- Sub-linear x^0.5 scaling (Value ~ P_item^2)
Constants.LEVEL_POWER_STEP = math.pow(2, 0.1) -- 2^(1/10) ≈ 1.07177x per level-up attribute pick (2x every 10 levels)
Constants.GEAR_LEVEL_POWER_STEP = Constants.LEVEL_POWER_STEP -- P_item(L) = 2^((L - 1) / 10)
Constants.GEAR_STAT_EXPONENT = 0.25           -- ArmorMass & Weapon Energy/Damage scale by P_item^0.25
Constants.GEAR_RANDOM_ROLL_MIN = 1.0          -- Uniform(1, 5) roll for Armor weight & Weapon energy draw
Constants.GEAR_RANDOM_ROLL_MAX = 5.0
Constants.GEAR_RANDOM_ROLL_MEAN = 3.0
Constants.ARMOR_SLOT_MASS = 12.5              -- Full-body armor base slot mass (12.5..62.5 kg at Lv.1, mean 37.5 kg)
Constants.WEAPON_BASE_ENERGY_DRAW = Constants.WEAPON_BASE_ENERGY_PER_SEC / Constants.GEAR_RANDOM_ROLL_MEAN
Constants.BASE_ARMOR_QUALITY = Constants.BASE_NAKED_ARMOR
Constants.BASE_PENETRATION = Constants.BASE_NAKED_PENETRATION
Constants.GEAR_BASE_VALUE = 65                -- Reference sticker value of a Lv.1 (P_item = 1.0) weapon/armor
Constants.ARMOR_BASE_QUALITY_BONUS = 8        -- PieceQuality at GEAR_BASE_VALUE; scales as (Value / GEAR_BASE_VALUE)^0.5
Constants.GEAR_DROP_TAIL_EXPONENT = 2.0       -- Pareto tail alpha: P(Bonus >= b) = b^-alpha
Constants.LOOT_PARETO_ALPHA = 2.0             -- 5-Step Pareto Loot Roll alpha
Constants.AVERAGE_PARETO_DISTRIBUTION_BONUS = Constants.LOOT_PARETO_ALPHA / (Constants.LOOT_PARETO_ALPHA - 1.0) -- = 2.0
Constants.LOOT_UNIFORM_ROLL_MAX = 2.0 / Constants.AVERAGE_PARETO_DISTRIBUTION_BONUS -- = 1.0 (0%..100%)
Constants.CHEST_SUPPLY_POWER_MULT = 1.5       -- Supply chest reward budget vs Planet Power
Constants.CHEST_VAULT_POWER_MULT = 3.2        -- Vault chest reward budget vs Planet Power
Constants.CHEST_BOSS_POWER_MULT = 6.0         -- Boss cache reward budget vs Planet Power

-- Core 2D Newtonian Physics (ALL movement & drag scale with mass; zero hard velocity caps)
Constants.GRAVITY_PER_SECOND = 1140
Constants.PLAYER_MASS = Constants.BASE_CREATURE_MASS -- Base humanoid mass (100 kg)
Constants.PLAYER_AIR_DRAG = 0.00050           -- Quadratic air drag at PLAYER_MASS (scales inversely by PLAYER_MASS / body.mass)
Constants.PLAYER_LINEAR_DRAG = 0.30           -- Linear air resistance at PLAYER_MASS (scales inversely by PLAYER_MASS / body.mass)
Constants.PLAYER_GROUND_ACCEL = 1180          -- Weighty run acceleration (scaled by BaseMass * sqrt(strMult) / TotalMass)
Constants.PLAYER_GROUND_FRICTION = 1080       -- Weighty stopping/bracing inertia (scaled by BaseMass * sqrt(strMult) / TotalMass)
Constants.PLAYER_AIR_ACCEL = 540              -- Mid-air steering (conserves slingshot speed!)
Constants.PLAYER_AIR_BRAKE = 340              -- Mid-air counter-steering force
Constants.PLAYER_KNOCKBACK_STUN = 0.22        -- Weighty knockback arc before regaining control
Constants.PLAYER_KNOCKBACK_BOUNCE = 0.34      -- Restitution when knocked back into walls
Constants.ENEMY_KNOCKBACK_STUN = 0.28         -- Enemies fly back and bounce off walls
Constants.WALL_SLAM_MIN_SPEED = 205           -- Impact speed threshold for wall-slam FX
Constants.HEAVY_LANDING_SPEED = 360           -- Fall speed that triggers landing dust + camera thud

-- Enemy Newtonian Movement Constants (all scaled by mass; zero hardcoded magic numbers)
Constants.ENEMY_GROUND_ACCEL = 900            -- Baseline ground acceleration at enemy baseMass
Constants.ENEMY_AIR_ACCEL = 360               -- Baseline air steering acceleration at enemy baseMass
Constants.ENEMY_GROUND_FRICTION = 460         -- Baseline ground friction at enemy baseMass
Constants.ENEMY_BOSS_ACCEL = 650              -- Baseline boss acceleration at boss baseMass
Constants.ENEMY_FLY_ACCEL_X = 520             -- Baseline horizontal hover thrust at drone baseMass
Constants.ENEMY_FLY_ACCEL_Y = 460             -- Baseline vertical hover thrust at drone baseMass
Constants.ENEMY_FLY_MAX_VY = 140              -- Target vertical hover climb speed (px/s)
Constants.ENEMY_FLY_Y_GAIN = 2.5              -- Proportional altitude tracking gain (1/s)
Constants.ENEMY_BASE_JUMP_SPEED = 370         -- Baseline enemy jump speed at PLAYER_MASS
Constants.ENEMY_BASE_JUMP_ENERGY = 0.5 * Constants.PLAYER_MASS * Constants.ENEMY_BASE_JUMP_SPEED * Constants.ENEMY_BASE_JUMP_SPEED
Constants.HAZARD_REPULSION_ENERGY = 7.0       -- Upward kinetic repulsion energy on hazard contact (mass-scaled)

-- Unified Kinetic Collision Damage (zero safe speed; cushioned solely by % maxHP threshold)
Constants.TILE_WALL_MASS = 1000000            -- Solid wall/floor/ceiling tile mass (kg) -> M_wall/(M_body+M_wall) ≈ 1.0
Constants.COLLISION_ENERGY_TO_DAMAGE = Constants.KINETIC_ENERGY_TO_DAMAGE -- Identical to projectile energy scale (1:1 Joule-for-Joule)
Constants.COLLISION_MIN_HP_RATIO = 0.05       -- Ignore collision damage if post-mitigation damage < 5% of target maxHP
Constants.COLLISION_PENETRATION = 20          -- Fallback collision penetration (matches BASE_PENETRATION)
Constants.COLLISION_PEN_PER_KG = Constants.BASE_PENETRATION / Constants.PLAYER_MASS -- Mass-scaled collision Pen (20/75 per kg)

-- Player movement, crouch & Newtonian recoil tuning (v = sqrt(2 * Energy / TotalMass), zero floors)
Constants.PLAYER_BASE_WALK_SPEED = 175        -- Unencumbered str=0 walk speed
Constants.PLAYER_BASE_JUMP_SPEED = 390        -- Unencumbered str=0 jump velocity (~66px max jump height)
Constants.PLAYER_BASE_MOVE_ENERGY = 0.5 * Constants.PLAYER_MASS * Constants.PLAYER_BASE_WALK_SPEED * Constants.PLAYER_BASE_WALK_SPEED
Constants.PLAYER_BASE_JUMP_ENERGY = 0.5 * Constants.PLAYER_MASS * Constants.PLAYER_BASE_JUMP_SPEED * Constants.PLAYER_BASE_JUMP_SPEED
Constants.PLAYER_STANDING_HEIGHT = 52         -- Standing collision hitbox height (inside 64x64 visual frame)
Constants.PLAYER_CROUCH_HEIGHT = 30           -- Crouched hitbox height (ducks under horizontal chest-height bolts)
Constants.PLAYER_STANDING_SHOULDER_Y = -34    -- Standing shoulder/muzzle/grapple origin offset from feet
Constants.PLAYER_CROUCH_SHOULDER_Y = -20      -- Crouched shoulder/muzzle/grapple origin offset from feet
Constants.PLAYER_CROUCH_SPEED_RATIO = 0.45    -- Walk speed multiplier while crouching
Constants.PLAYER_CROUCH_BRACING_MULT = 2.5    -- Ground bracing friction & horizontal recoil absorption multiplier while crouched
Constants.PLAYER_RECOIL_GROUND_LOCK = 0.10    -- Brief motor-yield window after firing so ground recoil visibly slides
Constants.RECOIL_MOMENTUM_SCALE = 1.0         -- Exact 1:1 Newton's Third Law recoil momentum (pellets * m_p * v_0)
Constants.WEAPON_WINDUP_FRACTION = 0.50       -- Pre-shot attack animation fraction of weapon.rate (0.5 before shot)
Constants.WEAPON_RECOVERY_FRACTION = 0.50     -- Post-shot recovery animation fraction of weapon.rate (0.5 after shot)
Constants.COYOTE_TIME_SECONDS = 0.10
Constants.CATWALK_DROP_DURATION = 0.24
Constants.WEAPON_SWAP_DURATION = 1.50

-- Real Newtonian Pendulum & Force-Limited Winch Grappling Hook Physics
Constants.GRAPPLE_SUBSTEPS = 6
Constants.GRAPPLE_RETRACT_SPEED = 1450
Constants.GRAPPLE_MIN_ROPE_LENGTH = 28        -- Shortest reel-in length (px)
Constants.GRAPPLE_BASE_PULL_FORCE = 250000    -- Default winch force (N); snappy lift at 93 kg, still fails if m*g > 250 kN!
Constants.GRAPPLE_SWING_FORCE = 75000         -- Tangential pump force (N) when pressing A/D on rope (a = F / body.mass)
Constants.GRAPPLE_REEL_OUT_RATIO = 0.65       -- Speed ratio of rappelling down when holding S
Constants.GRAPPLE_RELEASE_JUMP_FACTOR = 0.92  -- Mass-scaled jump-off factor on Space (-player.jumpVel * factor)
Constants.GRAPPLE_SWING_DAMPING = 0.10        -- Rope air damping at PLAYER_MASS (scales by PLAYER_MASS / body.mass)
Constants.GRAPPLE_STRETCH_CORRECTION_RATE = 10 -- Baumgarte passive cable stretch recovery gain (1/s)
Constants.GRAPPLE_MAX_CORRECTION_SPEED = 260  -- Passive cable stretch recovery velocity cap (px/s)

-- Economy & fuel pricing
Constants.GLOBAL_CASH_MULTIPLIER = 1
Constants.BASE_FUEL_COST = 2
Constants.FUEL_SELL_RATIO = 0.25
Constants.ITEM_SALVAGE_RATIO = 0.25           -- 100% vendor buy / 50% loot-budget charge / 25% resale
Constants.LOOT_CHARGE_RATIO = 0.50            -- Dropped items deduct 50% of sticker value from enemy pixel budget
Constants.REWARD_UNITS_PER_POWER = 1.0        -- Exact 1:1 normalized RewardBudget = EnemyPower
Constants.VENDOR_BASE_BUDGET = 650            -- Persisted Hub Quartermaster sticker budget at Threat 1
Constants.VENDOR_RESTOCK_COST = 75            -- Fee to summon a fresh vendor shipment at current Hub
Constants.STIM_COST = 55
Constants.WEAPON_CRATE_COST = 240
Constants.MEDICAL_BILL_FLAT = 150
Constants.DEBT_INTEREST_INTERVAL = 60
Constants.DEBT_INTEREST_RATE = 0.05
Constants.AUTOSAVE_INTERVAL = 25
Constants.TOW_BASE_FEE = 120
Constants.TOW_FEE_PER_LY = 5

-- Tile atlas & audio
Constants.ATLAS_SIZE = 512
Constants.ATLAS_COLUMNS = 16
Constants.MUSIC_VOLUME = 0.22
Constants.SPRITE_BATCH_CAPACITY = 4200

-- Hub station layout (tile coordinates)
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

-- UI & Hub interaction distances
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

return Constants
