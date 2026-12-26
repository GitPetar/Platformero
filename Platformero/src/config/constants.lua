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
Constants.JOULES_PER_CHARGE = 500000 -- Muzzle Kinetic Energy (J) produced per 1.0 Charge spent
Constants.WEAPON_POWER_WATTS = Constants.WEAPON_CHARGE_PER_SEC * Constants.JOULES_PER_CHARGE -- Baseline weapon kinetic output power in Watts (J/s)
Constants.DAMAGE_PER_JOULE = 0.000002 -- Universal Kinetic Energy to raw HP damage (bullets & walls)
Constants.WEAPON_RAW_DPS_BASE = Constants.WEAPON_POWER_WATTS * Constants.DAMAGE_PER_JOULE -- Baseline Lv.1 weapon raw DPS at muzzle
Constants.COLLISION_PEN_PER_KG = Constants.PENETRATION_BASE / Constants.MASS_BASE -- Mass-scaled collision Penetration (Square-Cube Law)
Constants.ITEM_MASS_PER_BULK = 2 -- Physical mass (kg) per bulk unit for non-armor items (weapons & grapples)

-- Ballistics & Drag
Constants.BALLISTIC_MASS = 20 -- Base ballistic slug mass (scales with gun level 2^(L/10), keeping muzzle speed constant)
Constants.BALLISTIC_DRAG_COEFF = 0.0012 -- Pure quadratic air drag coefficient for ballistic slugs
Constants.LASER_MASS = 8 -- Base laser bolt effective impulse mass (zero gravity; scales with gun level 2^(L/10))
Constants.LASER_DRAG_COEFF = 0.0032 -- Pure quadratic atmospheric attenuation drag for laser bolts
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
Constants.ENEMY_RATING_VARIANCE_MIN = 0.75 -- Per-enemy random Combat Rating floor (75%)
Constants.ENEMY_RATING_VARIANCE_MAX = 1.3 -- Per-enemy random Combat Rating ceiling (130%)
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
Constants.WORLD_HALF_WIDTH_PIXELS = Constants.WORLD_WIDTH_PIXELS * 0.5

-- Ballistics & Drag
Constants.PROJECTILE_MIN_SPEED = 50 -- Negligible speed (px/s) at which bullets dissipate naturally
Constants.PROJECTILE_MAX_LIFE = 30 -- Safety ceiling (s) so stalled bullets can never leak memory
Constants.PROJECTILE_INHERIT_VELOCITY = 1 -- Full Galilean shooter velocity addition (zero magic fractions)
Constants.ENEMY_PROJ_MASS = 8 -- Fallback enemy projectile mass for symmetric inelastic knockback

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

-- Kinematics & AI
Constants.PLAYER_GROUND_ACCEL = 1180 -- Weighty run acceleration (scaled by BaseMass * sqrt(strMult) / TotalMass)
Constants.PLAYER_GROUND_FRICTION = 1080 -- Weighty stopping/bracing inertia (scaled by BaseMass * sqrt(strMult) / TotalMass)
Constants.PLAYER_AIR_ACCEL = 540 -- Mid-air steering (conserves slingshot speed!)
Constants.PLAYER_AIR_BRAKE = 340 -- Mid-air counter-steering force
Constants.WALL_SLAM_MIN_SPEED = 205 -- Impact speed threshold for wall-slam FX
Constants.HEAVY_LANDING_SPEED = 360 -- Fall speed that triggers landing dust + camera thud
Constants.ENEMY_GROUND_ACCEL = 900 -- Baseline ground acceleration at enemy baseMass
Constants.ENEMY_AIR_ACCEL = 360 -- Baseline air steering acceleration at enemy baseMass
Constants.ENEMY_GROUND_FRICTION = 460 -- Baseline ground friction at enemy baseMass
Constants.ENEMY_BOSS_ACCEL = 650 -- Baseline boss acceleration at boss baseMass
Constants.ENEMY_FLY_ACCEL_X = 520 -- Baseline horizontal hover thrust at drone baseMass
Constants.ENEMY_FLY_ACCEL_Y = 460 -- Baseline vertical hover thrust at drone baseMass
Constants.ENEMY_FLY_MAX_VY = 140 -- Target vertical hover climb speed (px/s)
Constants.ENEMY_FLY_Y_GAIN = 2.5 -- Proportional altitude tracking gain (1/s)

-- Collision Damage
Constants.TILE_WALL_MASS = 1000000 -- Solid wall/floor/ceiling tile mass (kg) -> M_wall/(M_body+M_wall) ≈ 1.0
Constants.COLLISION_MIN_HP_RATIO = 0.05 -- Ignore collision damage if post-mitigation damage < 5% of target maxHP
Constants.SAFE_LANDING_JUMP_MULT = 1.15 -- Floor landing speed cushion multiplier relative to creature jumpVel
Constants.HAZARD_BASE_DAMAGE = 12 -- Base raw damage on hazard contact
Constants.HAZARD_THREAT_DAMAGE = 4 -- Extra raw hazard damage per planet threat tier

-- Player & Weapons
Constants.PLAYER_STANDING_HEIGHT = 52 -- Standing collision hitbox height (inside 64x64 visual frame)
Constants.PLAYER_CROUCH_HEIGHT = 30 -- Crouched hitbox height (ducks under horizontal chest-height bolts)
Constants.PLAYER_STANDING_SHOULDER_Y = -34 -- Standing shoulder/muzzle/grapple origin offset from feet
Constants.PLAYER_CROUCH_SHOULDER_Y = -20 -- Crouched shoulder/muzzle/grapple origin offset from feet
Constants.PLAYER_CROUCH_SPEED_RATIO = 0.45 -- Walk speed multiplier while crouching
Constants.PLAYER_CROUCH_BRACING_MULT = 2.5 -- Ground bracing friction & horizontal recoil absorption multiplier while crouched
Constants.PLAYER_RECOIL_GROUND_LOCK = 0.1 -- Brief motor-yield window after firing so ground recoil visibly slides
Constants.RECOIL_MOMENTUM_SCALE = 1 -- Exact 1:1 Newton's Third Law recoil momentum (pellets * m_p * v_0)
Constants.GROUND_RECOIL_BRACE_MULT = 1 -- Grounded leg-brace impulse multiplier relative to walking momentum (mass * walkSpeed)
Constants.WEAPON_WINDUP_FRACTION = 0.5 -- Pre-shot attack animation fraction of weapon.rate (0.5 before shot)
Constants.WEAPON_RECOVERY_FRACTION = 0.5 -- Post-shot recovery animation fraction of weapon.rate (0.5 after shot)
Constants.COYOTE_TIME_SECONDS = 0.1
Constants.CATWALK_DROP_DURATION = 0.24
Constants.WEAPON_SWAP_DURATION = 1.5

-- Grappling Hook
Constants.GRAPPLE_SUBSTEPS = 6
Constants.GRAPPLE_RETRACT_SPEED = 1450
Constants.GRAPPLE_MIN_ROPE_LENGTH = 28 -- Shortest reel-in length (px)
Constants.GRAPPLE_BASE_PULL_FORCE = 250000 -- Default winch force (N); snappy lift at 93 kg, still fails if m*g > 250 kN!
Constants.GRAPPLE_SWING_FORCE = 75000 -- Tangential pump force (N) when pressing A/D on rope (a = F / body.mass)
Constants.GRAPPLE_REEL_OUT_RATIO = 0.65 -- Speed ratio of rappelling down when holding S
Constants.GRAPPLE_RELEASE_JUMP_FACTOR = 0.92 -- Mass-scaled jump-off factor on Space (-player.jumpVel * factor)
Constants.GRAPPLE_SWING_DAMPING = 0.1 -- Rope air damping at PLAYER_MASS (scales by PLAYER_MASS / body.mass)
Constants.GRAPPLE_STRETCH_CORRECTION_RATE = 10 -- Baumgarte passive cable stretch recovery gain (1/s)
Constants.GRAPPLE_MAX_CORRECTION_SPEED = 260 -- Passive cable stretch recovery velocity cap (px/s)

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
Constants.MEDICAL_BILL_FLAT = 150
Constants.DEBT_INTEREST_INTERVAL = 60
Constants.DEBT_INTEREST_RATE = 0.05
Constants.AUTOSAVE_INTERVAL = 25
Constants.TOW_BASE_FEE = 120
Constants.TOW_FEE_PER_LY = 5

-- Atlas & Audio
Constants.ATLAS_SIZE = 512
Constants.ATLAS_COLUMNS = 16
Constants.MUSIC_VOLUME = 0.22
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

return Constants
