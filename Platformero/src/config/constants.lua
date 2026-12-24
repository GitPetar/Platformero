-- All game numbers in one place so you can tweak them easily.
local Constants = {}

-- World grid dimensions (in tiles and pixels)
Constants.WORLD_WIDTH_TILES = 320
Constants.WORLD_HEIGHT_TILES = 144
Constants.TILE_SIZE = 32
Constants.WORLD_WIDTH_PIXELS = Constants.WORLD_WIDTH_TILES * Constants.TILE_SIZE
Constants.WORLD_HEIGHT_PIXELS = Constants.WORLD_HEIGHT_TILES * Constants.TILE_SIZE
Constants.WORLD_HALF_WIDTH_PIXELS = Constants.WORLD_WIDTH_PIXELS * 0.5

-- Progression & Armor Balance (Square-Root / Exponent 0.5 Curve + Pure % Mitigation)
Constants.PROGRESSION_EXPONENT = 0.5          -- Sub-linear x^0.5 scaling across threat, rarity, stats & XP
Constants.ARMOR_MITIGATION_REF = 20           -- Hyperbolic % mitigation ref: DamageShare = Ref / (Ref + EffectiveDEF)
Constants.ARMOR_MIN_SPEED_RATIO = 0.50        -- Minimum speed ratio under heavy armor mass so movement stays playable

-- Core 2D physics (heavy & weighty feel: strong inertia, armor mass, big knockback & wall bounces)
Constants.GRAVITY_PER_SECOND = 1140
Constants.MAX_FALL_SPEED = 900
Constants.MAX_HORIZONTAL_SPEED = 960
Constants.PLAYER_MASS = 75                    -- Base kg (armor adds mass: slows speed & inertia, boosts protection & KB resist)
Constants.PLAYER_AIR_DRAG = 0.00050           -- Quadratic air drag coefficient
Constants.PLAYER_LINEAR_DRAG = 0.30           -- Gentle linear air resistance
Constants.PLAYER_GROUND_ACCEL = 1180          -- Weighty run acceleration (scaled by 75 / mass)
Constants.PLAYER_GROUND_FRICTION = 1080       -- Weighty stopping inertia (scaled by 75 / mass)
Constants.PLAYER_AIR_ACCEL = 540              -- Mid-air steering (conserves slingshot speed!)
Constants.PLAYER_AIR_BRAKE = 340              -- Mid-air counter-steering force
Constants.PLAYER_KNOCKBACK_STUN = 0.22        -- Weighty knockback arc before regaining control
Constants.PLAYER_KNOCKBACK_BOUNCE = 0.34      -- Restitution when knocked back into walls
Constants.ENEMY_KNOCKBACK_STUN = 0.28         -- Enemies fly back and bounce off walls
Constants.WALL_SLAM_MIN_SPEED = 205           -- Impact speed threshold for bonus wall-slam damage
Constants.HEAVY_LANDING_SPEED = 360           -- Fall speed that triggers landing dust + camera thud

-- Player movement tuning (deliberate base speed & jump; scaled by 1 / encumbrance)
Constants.PLAYER_BASE_WALK_SPEED = 175        -- Unencumbered walk speed (reduced by armor mass)
Constants.PLAYER_BASE_JUMP_SPEED = 390        -- Deliberate jump velocity (~66px max jump height)
Constants.MAGBOOTS_SPEED_MULTIPLIER = 1.18
Constants.MAGBOOTS_JUMP_SPEED = 435
Constants.PLAYER_DASH_SPEED = 520             -- Unencumbered dash speed (scaled by 1 / encumbrance)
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
