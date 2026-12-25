-- All game numbers in one place so you can tweak them easily.
local Constants = {}

-- World grid dimensions (in tiles and pixels)
Constants.WORLD_WIDTH_TILES = 320
Constants.WORLD_HEIGHT_TILES = 144
Constants.TILE_SIZE = 32
Constants.WORLD_WIDTH_PIXELS = Constants.WORLD_WIDTH_TILES * Constants.TILE_SIZE
Constants.WORLD_HEIGHT_PIXELS = Constants.WORLD_HEIGHT_TILES * Constants.TILE_SIZE
Constants.WORLD_HALF_WIDTH_PIXELS = Constants.WORLD_WIDTH_PIXELS * 0.5

-- Core Combat Pacing & Balance Anchors (Zero Magic Numbers)
Constants.PLAYER_BASE_HP = 100                -- Base player & equal-tier creature HP
Constants.PLAYER_BASE_ENERGY = 100            -- Base suit energy capacity at bat = 0
Constants.PLAYER_BASE_ENERGY_REGEN = 28       -- Base suit energy regen/sec at bat = 0 (scales by 2^(bat/10))
Constants.DAMAGE_PER_ENERGY = 2.0             -- Conservation of Suit Energy: 1 EN spent = 2.0 shot energy output
Constants.TARGET_HITS_TO_KILL = 3             -- Average hits to kill when all attributes, Pen & AR are equal
Constants.TARGET_HIT_INTERVAL = 1.0           -- Average seconds per hit (3 hits * 1.0s = 3.0s equal fight)
Constants.DAMAGE_ROLL_MIN = 0.50              -- Post-mitigation damage roll floor (50%)
Constants.DAMAGE_ROLL_MAX = 1.50              -- Post-mitigation damage roll ceiling (150%, mean = 100%)

-- Equal-tier baseline Battery Power (Energy/sec):
-- With equal Pen & AR (50% damage share), pre-mitigation DPS = 2 * BaseHP / (TargetHits * TargetInterval)
Constants.BATTERY_BASE_POWER = (2 * Constants.PLAYER_BASE_HP) / (Constants.TARGET_HITS_TO_KILL * Constants.TARGET_HIT_INTERVAL)
Constants.WEAPON_BASE_ENERGY_PER_SEC = Constants.BATTERY_BASE_POWER / Constants.DAMAGE_PER_ENERGY
Constants.RAW_LEVEL1_POWER = Constants.BATTERY_BASE_POWER * (Constants.PLAYER_BASE_HP / 0.50)
Constants.LEVEL1_POWER_ANCHOR = 25.0          -- Normalized Level-1 EnemyPower (= RewardBudget, 4 kills -> 100 XP)

-- Projectile Kinetic Energy Physics (Pure quadratic drag, uncapped speed + swept ray collision)
Constants.PROJECTILE_KE_SPEED_SCALE = 25000   -- Converts Energy/Mass into playable px/s launch speeds
Constants.PROJECTILE_AIR_DRAG = 0.0012        -- Uniform quadratic air drag (visible deceleration over range)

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
Constants.BASE_ARMOR_QUALITY = 20             -- Naked creature Armor Quality (same unit scale as Penetration)
Constants.BASE_PENETRATION = 20               -- Naked creature baseline Penetration: QualityShare = Pen / (Pen + Quality)
Constants.GEAR_BASE_VALUE = 65                -- Reference sticker value of a Lv.1 (P_item = 1.0) weapon/armor
Constants.ARMOR_BASE_QUALITY_BONUS = 15       -- PieceQuality at GEAR_BASE_VALUE; scales as (Value / GEAR_BASE_VALUE)^0.5
Constants.GEAR_DROP_TAIL_EXPONENT = 2.0       -- Pareto tail alpha: P(Bonus >= b) = b^-alpha
Constants.LOOT_PARETO_ALPHA = 2.0             -- 5-Step Pareto Loot Roll alpha
Constants.AVERAGE_PARETO_DISTRIBUTION_BONUS = Constants.LOOT_PARETO_ALPHA / (Constants.LOOT_PARETO_ALPHA - 1.0) -- = 2.0
Constants.LOOT_UNIFORM_ROLL_MAX = 2.0 / Constants.AVERAGE_PARETO_DISTRIBUTION_BONUS -- = 1.0 (0%..100%)
Constants.CHEST_SUPPLY_POWER_MULT = 1.5       -- Supply chest reward budget vs Planet Power
Constants.CHEST_VAULT_POWER_MULT = 3.2        -- Vault chest reward budget vs Planet Power
Constants.CHEST_BOSS_POWER_MULT = 6.0         -- Boss cache reward budget vs Planet Power

-- Core 2D physics (heavy & weighty Newtonian feel, zero hard velocity caps)
Constants.GRAVITY_PER_SECOND = 1140
Constants.PLAYER_MASS = 75                    -- Base kg (TotalMass = 75 + armorMass)
Constants.PLAYER_AIR_DRAG = 0.00050           -- Quadratic air drag coefficient (yields natural terminal velocity)
Constants.PLAYER_LINEAR_DRAG = 0.30           -- Gentle linear air resistance near rest
Constants.PLAYER_GROUND_ACCEL = 1180          -- Weighty run acceleration (scaled by BaseMass * sqrt(strMult) / TotalMass)
Constants.PLAYER_GROUND_FRICTION = 1080       -- Weighty stopping/bracing inertia (scaled by BaseMass * sqrt(strMult) / TotalMass)
Constants.PLAYER_AIR_ACCEL = 540              -- Mid-air steering (conserves slingshot speed!)
Constants.PLAYER_AIR_BRAKE = 340              -- Mid-air counter-steering force
Constants.PLAYER_KNOCKBACK_STUN = 0.22        -- Weighty knockback arc before regaining control
Constants.PLAYER_KNOCKBACK_BOUNCE = 0.34      -- Restitution when knocked back into walls
Constants.ENEMY_KNOCKBACK_STUN = 0.28         -- Enemies fly back and bounce off walls
Constants.WALL_SLAM_MIN_SPEED = 205           -- Impact speed threshold for wall-slam FX
Constants.HEAVY_LANDING_SPEED = 360           -- Fall speed that triggers landing dust + camera thud

-- Unified Kinetic Collision Damage (zero safe speed; cushioned solely by % maxHP threshold)
Constants.TILE_WALL_MASS = 1000000            -- Solid wall/floor/ceiling tile mass (kg) -> M_wall/(M_body+M_wall) ≈ 1.0
Constants.COLLISION_ENERGY_TO_DAMAGE = 0.0000016 -- Kinetic energy (0.5 * m * v^2) -> raw collision damage (and back for knockback)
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
Constants.MAGBOOTS_SPEED_MULTIPLIER = 1.18
Constants.MAGBOOTS_JUMP_MULTIPLIER = 1.12
Constants.PLAYER_DASH_SPEED = 520             -- Unencumbered dash speed (scales by sqrt(BaseMass * strMult / TotalMass))
Constants.PLAYER_DASH_DURATION = 0.16
Constants.PLAYER_DASH_COOLDOWN = 1.00
Constants.COYOTE_TIME_SECONDS = 0.10
Constants.CATWALK_DROP_DURATION = 0.24
Constants.WEAPON_SWAP_DURATION = 1.50

-- Real Pendulum Grappling Hook physics
Constants.GRAPPLE_SUBSTEPS = 6
Constants.GRAPPLE_RETRACT_SPEED = 1450
Constants.GRAPPLE_MIN_ROPE_LENGTH = 28        -- Shortest reel-in length (px)
Constants.GRAPPLE_SWING_FORCE = 46000         -- Tangential pump force (N) when pressing A/D on rope
Constants.GRAPPLE_REEL_OUT_RATIO = 0.65       -- Speed of rappelling down when holding S
Constants.GRAPPLE_RELEASE_JUMP_FACTOR = 0.92  -- Upward boost added to slingshot velocity on Space
Constants.GRAPPLE_SWING_DAMPING = 0.10        -- Subtle rope air damping so heavy swings carry momentum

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
