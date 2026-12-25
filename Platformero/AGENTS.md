# Project Guide — Starstrider (LÖVE 2D / LuaJIT)

## Architecture Map (Modular `src/` Layout)
Every file has one clear job and short, plain-English functions:

- `main.lua` — Minimal LÖVE lifecycle entry point (`load`, `keypressed`, `mouse*`, `update`, `draw`), custom keybind routing, and camera screen shake.
- `conf.lua` — LÖVE window & engine settings (`1280x720`, resizable).
- `src/config/`
  - `constants.lua` — All tunable progression (`LEVEL_POWER_STEP = 2^0.1`, `PROGRESSION_EXPONENT = 0.5`, `BASE_ARMOR_QUALITY = 20`, `BASE_PENETRATION = 20`, `GEAR_BASE_VALUE = 65`, `ARMOR_BASE_QUALITY_BONUS = 15`, `GEAR_DROP_TAIL_EXPONENT = 2.0`, `COLLISION_ENERGY_TO_DAMAGE = 0.0000012`, `COLLISION_MIN_HP_RATIO = 0.05`, `COLLISION_PEN_PER_KG = BASE_PENETRATION / PLAYER_MASS`, `RECOIL_MOMENTUM_SCALE = 2.0`, `WEAPON_WINDUP_FRACTION = 0.50`, `WEAPON_RECOVERY_FRACTION = 0.50`, crouch constants), physics (zero hard caps, zero safe speeds), economy, and UI numbers.
  - `tiles.lua` — Named tile IDs (`EMPTY`, `DIRT`, `GRASS`, `STAIR_L`, `DOOR_CLOSED`, etc.).
  - `biomes.lua` — 5 planet biome themes, palettes, and decorative grass/flower tables.
  - `fuels.lua` — 3 fuel tiers (`Crude`, `Refined`, `Antimatter`) with cost/bulk/power math.
  - `items_data.lua` — Continuous power-color readout (`itemColor` / `colorForPowerScale`, NO discrete rarity tiers), elements, weapon (`pen`, `projMass`), tech, **grapple** archetypes, weight-classed **Light/Medium/Heavy** armor profiles (`ARMOR_PROFILES`), and Loaner catalog.
- `src/core/`
  - `random.lua` — Deterministic hash & LCG random generator.
  - `save_game.lua` — Pure-Lua serializer & `savegame.lua` read/write.
  - `keybinds.lua` — Customizable keyboard bindings (`state.keybinds`), pretty HUD labels, and action polling with arrow-key fallbacks.
  - `music.lua` — Looping ambient track controller & mute toggle.
  - `game_state.lua` — New-game state builder (`stats = { vit, str, bat, acc }`), backward-compatible load normalizer (migrating legacy `cap/pwr -> bat`, `agi -> str`, and keybinds), and 5% debt interest ticks.
- `src/items/`
  - `item_ids.lua` — Unique sequential item ID generator.
  - `item_factory.lua` — Procedural weapons (`penetration`, `projMass`), weight-classed armor (`armorQualityFromValue`), tech, **grappling hooks**, and transparent item descriptions (`DMG | PEN`, `AR (Q:...) | SPD%`).
  - `inventory.lua` — Backpack bulk math, adding items, equipping & unequipping slots.
  - `loot_tables.lua` (in `src/config/`) — Declarative `lootPct`, `powerMult`, guaranteed drops, weighted table draws, and `maxGearDrops` caps for all 5 enemy archetypes and 3 chest tiers.
  - `loot_budget.lua` — Unified **5-Step Pareto Loot & Reward Pipeline** (`settleReward`, `settleKill`, `settleChest`): `RewardBudget = Power`, `Uniform(0, 2/AVG_PARETO) * Pareto(2.0)`, guaranteed drop deduction (`50%` sticker), highest-affordable `2^(1/10)` gear level forging, remainder as Pixels.
  - `vendor_stock.lua` — Persisted, sticker-budgeted Hub Quartermaster shop stock (`gameState.vendorStocks[hubKey]`), weighted draws with caps, 100% sticker purchases, and restocks.
- `src/galaxy/`
  - `galaxy_map.lua` — On-demand Superposition Star Map, landmarks, and `nearestHub`.
  - `ship_fuel.lua` — Ship fuel bay bulk, total LY power, loading, and jump consumption.
- `src/assets/`
  - `tile_atlas.lua` — `512x512` procedural + pixel-art tile atlas builder.
  - `sprites.lua` — Backgrounds, props, FX strips, lighting canvas, and preserved fallback assets (62 files untouched in `assets/`).
  - `skeleton_rig.lua` — **Pure mathematical 2D bone & analytical 2-bone IK pose solvers** (`solveHumanoid`, `solveWeaponBones`, `solveQuadruped`, `solveDrone`, `solveArchitectBoss`), zero LÖVE graphics calls.
  - `sounds.lua` — Procedural PCM sound effects (including `grapple_fire` and `grapple_latch`).
  - `asset_loader.lua` — One-call `buildAll()` loader and `playSound()`.
- `src/world/`
  - `world_grid.lua` — `ffi` `uint8_t` wrapping `320x144` tile grid & shortest horizontal distance across seam.
  - `physics.lua` — **Single unified 2D Newtonian physics engine** (zero hard velocity caps, zero safe-speed floors): `ensureBody` (`NaN`/`Inf`/mass sanitization), `addForce`/`applyForce`/`applyImpulse`, exact 1:1 two-body `resolvePairCollision`, gravity + implicit linear/quadratic aerodynamic drag, velocity-space tether/pendulum/winch solver (`body.tether`, zero teleportation), `hasCeilingClearance` (crouch safety), auto-substepped AABB tile collision (`MAX_SUBSTEPS = 256`) with restitution/catwalks/stairs/elevator/hazards (`Physics.step`), uncapped `knockbackSpeedFromEnergy` / `projectileSpeedFromEnergy`, and point-body step (`Physics.stepPoint`).
  - `planet_generator.lua` — Surface terrain, catwalk shafts (spaced every 2 tiles for tuned jump), caverns, vaults, portals, and Boss Arena.
  - `hub_generator.lua` — 3-deck walkable Hub Station interior (7 doors, 2 staircases, Turbolift, 5 terminals).
  - `hub_mechanics.lua` — Hub door animations and Turbolift cab movement.
  - `world_renderer.lua` — Parallax sky, surface trees/props, and autotiled `SpriteBatch` terrain.
  - `lighting_renderer.lua` — Underground darkness mask, directional flashlight cone, projectile glow, and subtle atmospheric vignette.
- `src/player/`
  - `player_stats.lua` — Symmetric 2×2 attributes (`vit`, `str`, `bat`, `acc`) scaling by `2^(pts/10)`, `AR = TotalMass * ArmorQuality`, Energy-derived walk/jump speed (`sqrt(2E / TotalMass)`), exact Accuracy Crit math (`CR / (CR + 1)` & `DMG * (CR + 2)`), pure `%` `damageShare(pen, targetAR)`, XP leveling (`+1 Stat Pt`, `100 * 2^((lvl-1)/5)`), and weapon swaps.
  - `grappling_hook.lua` — Grapple state machine, aim range ring & live anchor reticle (`findAimAnchor`, `drawAimIndicator`), and `player.tether` controller (physics solved inside `Physics.step`).
  - `player_movement.lua` — Uncapped Strength-scaled ground/air motor steering, **crouch** posture (`52 -> 30 px` hitbox with ceiling clearance, `2.5×` bracing), recoil slide lock window, Battery-scaled energy regen, jump, dash, hover, and motion trail tracking.
  - `player_combat.lua` — Symmetric `0.5 * rate` windup + `0.5 * rate` recovery attack animation, energy-proportional primary & alt-ability damage (`energyCost * DAMAGE_PER_ENERGY`, zero Battery damage inflation), Accuracy crits (`rollCrit`, unrounded float through `rollPostMitigation`), exact 1:1 Newton's Third Law recoil (`RECOIL_MOMENTUM_SCALE = 1.0`), physics-impulse `blink`, bouncy grenades, blast shockwaves, pure `%` penetration mitigation, and mass-scaled knockback/parry.
  - `player_death.lua` — Hospital teleport, 150 px bill -> Debt, and gear impound (weapons, armor, tech, grapple, backpack).
  - `player_renderer.lua` — Ground contact shadow, motion afterimage trail, character sprite (including `p_crouch` / `p_crouch_attack`), lowered crouch shoulder offset, layered metallic+elemental weapons with **windup charge glow**, **recoil kickback**, muzzle flashes, swap bar, parry & slash arcs.
- `src/entities/`
  - `effects.lua` — Particles, sprite FX, floating text, and bouncy physics loot drop spawners.
  - `enemy_spawner.lua` — Token-leveled enemies (`level = 1 + 5*log2(P)`, `level - 1` random `vit/str/bat/acc` tokens), gearless naked mass (`str`) & damage (`bat`) scaling, geared virtual armor/weapon scaling, `Q/Pen ~ P^0.5`, normalized `EnemyPower = RewardBudget` (`LEVEL1_POWER_ANCHOR = 25`), and `planetRewardPower(node)` for chests.
  - `skeleton_renderer.lua` — Crisp capsule-bone & pivot-joint vector renderer for Player, Hub NPCs, Raiders, Guardians, Quadruped Stalkers, Flying Drones, Sovereign Architect Boss, and articulated Weapon bones (creature PNGs uncoupled).
  - `enemy_ai.lua` — Inelastic mass-ratio impact split (`M_t / (M_p + M_t)` damage vs `M_p / (M_p + M_t)` knockback), `Pen / (Pen + AR)` pure `%` mitigation, golden `"CRIT!"` popups, bonus **WALL SLAM!** impact damage, elemental status effects, and death loot.
  - `projectiles.lua` — Pure quadratic-drag bullets with **continuous `10 px` swept ray/segment collision** (uncapped speed, zero tunneling, single-hit `hitIds` on piercing rounds), bouncy grenades (`Physics.stepPoint`), and enemy bolts forwarding `pen`, `projMass`, and `isCrit`.
  - `loot_and_chests.lua` — Chest opening, bouncy loot drops (`Physics.step`), auto-pickup, and bouncy particles (`Physics.stepPoint`).
  - `world_objects_renderer.lua` — Hub props, swirling energy portals, chests, glowing loot, shadowed enemies with elemental auras, energy-trailed projectiles, and drop-shadowed combat text.
  - `world_simulator.lua` — Single per-frame world update coordinator (sole runtime caller of `GrapplingHook.update` and `Physics.step` for the player).
- `src/ui/`
  - `ui_buttons.lua` — Immediate-mode button registry.
  - `ui_keybinds_panel.lua` — Click-to-rebind Controls & Keybinds modal opened from Pause Menu.
  - `ui_star_map.lua` — Shared Star Map + Warp/Portal sidebar.
  - `ui_cargo_panel.lua` — Symmetric 2×2 attributes (`vit`, `str`, `bat`, `acc`), live `MASS | AR | SPD% | CRIT%` summary, Weapon Slots, Armor, Tech, **Grapple** slot, Fuel Bay, and Backpack.
  - `ui_hospital_panel.lua` — Shared Debt payment & Impound reclaim panel.
  - `ui_depot_panel.lua` — Shared Loaner Armory (including Loaner Cable Hook), Crate, and Fuel Shop.
  - `ui_qol_panel.lua` — Shared QoL & Ship Upgrades list.
  - `ui_planet_hud.lua` — Vitals, live **Physics & Armor Telemetry** card (`SPD`, `MASS`, `AR`, `SPD%`, `CRIT%`), Weapon + Grapple HUD hotbar, Boss bar, Telemetry Scanner, dynamic keybind prompts.
  - `ui_screens.lua` — Title screen, Pause menu (with Controls / Keybinds), Death modal, Toast banner, Bridge shell, and Hub Overlay shell.
- `src/game/`
  - `session.lua` — Runtime session state, Controls modal state, camera screen shake, and location transitions.
  - `interactions.lua` — Interact key handlers for Hub and Planet.
  - `smoke_and_tests.lua` — `--test` unit tests (v0.8.0 `Power = DPS * EHP`, `2^(1/10)` attributes, `AR = TotalMass * Quality`, `Pen/(Pen+AR)`, exact Crit identity, legacy save migration, unified `Physics`, grapple cancel momentum, `NaN`/`Inf` resilience, keybinds) and `--smoke-render` / `--shot` / `--preview-shots` drivers.

## Balance, Physics & Input Conventions
- **One Unified Physics Module (`src/world/physics.lua`)**: Never write ad-hoc gravity, drag, bounce, or position-teleportation hacks in gameplay modules. All bodies move via `Physics.step(world, body, dt, options)` or `Physics.stepPoint(world, point, dt, options)`, and rope/winch constraints attach via `body.tether`.
- **Zero-Magic-Number Pacing & Kinetic Projectiles**: `TARGET_HITS_TO_KILL = 3`, `TARGET_HIT_INTERVAL = 1.0`, `DAMAGE_ROLL_MIN/MAX = 0.50..1.50`, and `BATTERY_BASE_POWER` govern all weapon & enemy baselines. Ballistic projectile speed (`Physics.projectileSpeedFromEnergy`) and impact damage (`Physics.projectileEnergyFromSpeed`) derive directly from kinetic energy under uniform drag.
- **Power & Symmetric 2×2 Attributes**: Every enemy computes `Power = DPS * EHP` and rewards linear `XP`. Every player level grants `+1` Stat Point (`2^(1/10)` multiplier) into `vit` (HP), `str` (Move/Jump Energy), `bat` (Shot Energy / Suit EN), or `acc` (Crit Rating `CR = 2^(acc/10) - 1`).
- **Per-Tile Restitution & `(1 - e^2)` Conservation**: `Tiles.RESTITUTION` defines material `e` per tile (`DIRT 0.10` to `METAL 0.52`). `Physics.combineRestitution(e1, e2)` computes `sqrt(e1 * e2)`; `Physics.computeImpactDamage` multiplies kinetic impact damage by `(1 - e^2)` so bounce energy (`e^2`) + damage (`1 - e^2`) = 100%.
- **Tile Mass & Zero-Safe-Speed Collision Damage**: Solid tiles carry `Constants.TILE_WALL_MASS = 1,000,000 kg`. Fall, wall, ceiling, and creature-to-creature collisions all use `Physics.computeImpactDamage(selfMass, otherMass, impactSpeed, 0, restitution)` (zero safe speed) and `Physics.shouldApplyCollisionDamage(mitigated, maxHP)` (cushioned solely below `5%` of target `maxHP`).
- **Armor Quality, Mass & Penetration**: `DamageShare = (Pen / (Pen + ArmorQuality)) * (BaseMass / TotalMass)` (`BASE_ARMOR_QUALITY = 20`, `BASE_PENETRATION = 20`, nonlinear `PieceQuality = 15 * (Value / 65)^0.5`, zero flat soak).
- **Continuous Unbounded Gear Power**: No discrete rarity tiers (`Common..Legendary`). Drops roll a Pareto heavy tail (`bonus = u^(-1/2)`) where higher-power items naturally drop less often with no upper cap.
- **No Hard Caps / Floors**: Never add velocity clamps, minimum speed ratios, minimum jump floors, or safe-speed collision thresholds. Use swept ray stepping for fast projectiles and quadratic aerodynamic drag for terminal velocity.
- **Single Grapple Updater**: Only `src/entities/world_simulator.lua` may call `GrapplingHook.update` at runtime.
- **Custom Keybinds**: All gameplay key checks and HUD hints must go through `src/core/keybinds.lua`.
- **Canonical Field Names**: Always use `node.planetSeed`, `world.spawnMarkers`, `world.dockSpawn` / `world.medSpawn`, `terminal.id`, `Tiles.ID.*`, and `player.grapple.cooldown`.

## Running & Testing
- Play: `play.bat` or `love .`
- Headless unit tests: `love . --test`
- Visual smoke test: `love . --smoke-render`
- Preview screenshots: `love . --preview-shots`

## Non-Negotiable Rules
- **MANDATORY AFTER EVERY PROMPT**: Before finishing any prompt that modifies the project, ALWAYS update `AGENTS.md`, `Alignment.md`, `Changelog.md`, `TODO.md`, and `formulas.md` (when any formula/constant changes) automatically without being reminded.
- Keep every module small, focused, and readable at a glance.
- Preserve all 62 art & audio files in `assets/`.
- Do not add mining or base-building mechanics.
- Preserve `64x64` humanoid frames and `32x32` tiles.

- **v0.18.0 Invariant:** ALL movement (walking, jumping, falling, drag, grapple winch/swing, enemy movement/jumps/flight, knockback, hazard repulsion) MUST take `mass` into account with zero magic numbers. Only `gun` (ballistic) and `laser` (energy, 0G, higher drag, 50 px/s despawn) weapons exist; thrusters/tech, melee, and alt-fire are removed for now.
