# Project Guide — Starstrider (LÖVE 2D / LuaJIT)

## Architecture Map (Modular `src/` Layout)
Every file has one clear job and short, plain-English functions:

- `main.lua` — Minimal LÖVE lifecycle entry point (`load`, `keypressed`, `mouse*`, `update`, `draw`), custom keybind routing, and camera screen shake.
- `conf.lua` — LÖVE window & engine settings (`1280x720`, resizable).
- `src/config/`
  - `constants.lua` — All tunable progression (`LEVEL_POWER_STEP = 2^0.1`, `PROGRESSION_EXPONENT = 0.5`, `BASE_ARMOR_QUALITY = 20`, `BASE_PENETRATION = 20`, `ARMOR_VALUE_PER_QUALITY = 4.2`, `COLLISION_PEN_PER_KG = BASE_PENETRATION / PLAYER_MASS`, `XP_PER_POWER = 0.045`), physics (mass, move/jump energy, drag, inertia, friction, wall-slam thresholds, pendulum grapple), economy, and UI numbers.
  - `tiles.lua` — Named tile IDs (`EMPTY`, `DIRT`, `GRASS`, `STAIR_L`, `DOOR_CLOSED`, etc.).
  - `biomes.lua` — 5 planet biome themes, palettes, and decorative grass/flower tables.
  - `fuels.lua` — 3 fuel tiers (`Crude`, `Refined`, `Antimatter`) with cost/bulk/power math.
  - `items_data.lua` — Exponent-`0.5` rarities, elements, weapon (`pen`, `projMass`), tech, **grapple** archetypes, weight-classed **Light/Medium/Heavy** armor profiles (`ARMOR_PROFILES`), and Loaner catalog.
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
  - `loot_budget.lua` — Power-driven enemy reward budget, `0%–200%` pixel roll, 50% item sticker deduction (zero loot debt), and `(sum(sqrt(P)))^2` encounter power.
  - `vendor_stock.lua` — Persisted, sticker-budgeted Hub Quartermaster shop stock (`gameState.vendorStocks[hubKey]`), weighted draws with caps, 100% sticker purchases, and restocks.
- `src/galaxy/`
  - `galaxy_map.lua` — On-demand Superposition Star Map, landmarks, and `nearestHub`.
  - `ship_fuel.lua` — Ship fuel bay bulk, total LY power, loading, and jump consumption.
- `src/assets/`
  - `tile_atlas.lua` — `512x512` procedural + pixel-art tile atlas builder.
  - `sprites.lua` — Humanoid sprites, Final Boss sprite, animations, props, parallax, and lighting canvas.
  - `sounds.lua` — Procedural PCM sound effects (including `grapple_fire` and `grapple_latch`).
  - `asset_loader.lua` — One-call `buildAll()` loader and `playSound()`.
- `src/world/`
  - `world_grid.lua` — `ffi` `uint8_t` wrapping `320x144` tile grid & shortest horizontal distance across seam.
  - `physics.lua` — **Single unified 2D Newtonian physics engine**: `ensureBody` (`NaN`/`Inf`/mass sanitization), `addForce`/`applyForce`/`applyImpulse`, gravity + implicit linear/quadratic aerodynamic drag, velocity-space tether/pendulum/winch solver (`body.tether`, zero teleportation), auto-substepped AABB tile collision with restitution/catwalks/stairs/elevator/hazards (`Physics.step`), and point-body step (`Physics.stepPoint`).
  - `planet_generator.lua` — Surface terrain, catwalk shafts (spaced every 2 tiles for tuned jump), caverns, vaults, portals, and Boss Arena.
  - `hub_generator.lua` — 3-deck walkable Hub Station interior (7 doors, 2 staircases, Turbolift, 5 terminals).
  - `hub_mechanics.lua` — Hub door animations and Turbolift cab movement.
  - `world_renderer.lua` — Parallax sky, surface trees/props, and autotiled `SpriteBatch` terrain.
  - `lighting_renderer.lua` — Underground darkness mask, directional flashlight cone, projectile glow, and subtle atmospheric vignette.
- `src/player/`
  - `player_stats.lua` — Symmetric 2×2 attributes (`vit`, `str`, `bat`, `acc`) scaling by `2^(pts/10)`, `AR = TotalMass * ArmorQuality`, Energy-derived walk/jump speed (`sqrt(2E / TotalMass)`), exact Accuracy Crit math (`CR / (CR + 1)` & `DMG * (CR + 2)`), pure `%` `damageShare(pen, targetAR)`, XP leveling (`+1 Stat Pt`, `100 * 2^((lvl-1)/5)`), and weapon swaps.
  - `grappling_hook.lua` — Grapple state machine, aim range ring & live anchor reticle (`findAimAnchor`, `drawAimIndicator`), and `player.tether` controller (physics solved inside `Physics.step`).
  - `player_movement.lua` — Strength-scaled ground/air motor steering, Battery-scaled energy regen, jump, dash, hover, and motion trail tracking.
  - `player_combat.lua` — Primary attacks with Battery energy scaling & Accuracy crits (`rollCrit`), muzzle flash, camera shake, Newton's Third Law weapon recoil impulses, bouncy grenades, blast shockwaves, pure `%` penetration mitigation (`calculateDamageTaken`), and mass-scaled knockback/parry.
  - `player_death.lua` — Hospital teleport, 150 px bill -> Debt, and gear impound (weapons, armor, tech, grapple, backpack).
  - `player_renderer.lua` — Ground contact shadow, motion afterimage trail, character sprite, layered metallic+elemental weapons with muzzle flashes, swap bar, parry & slash arcs.
- `src/entities/`
  - `effects.lua` — Particles, sprite FX, floating text, and bouncy physics loot drop spawners.
  - `enemy_spawner.lua` — Planet mobs, Vault Guardians, and The Sovereign Architect Final Boss with `AR = mass * armorQuality`, baseline/scaled `penetration`, exact `Power = DPS * EHP`, and linear `XP = Power * XP_PER_POWER`.
  - `enemy_ai.lua` — Inelastic mass-ratio impact split (`M_t / (M_p + M_t)` damage vs `M_p / (M_p + M_t)` knockback), `Pen / (Pen + AR)` pure `%` mitigation, golden `"CRIT!"` popups, bonus **WALL SLAM!** impact damage, elemental status effects, and death loot.
  - `projectiles.lua` — Bullet, bouncy grenade (`Physics.stepPoint`), and enemy bolt updates forwarding `pen`, `projMass`, and `isCrit`.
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
- **Tile Mass & Unified Collision Damage**: Solid tiles carry `Constants.TILE_WALL_MASS = 1,000,000 kg`. Fall, wall, ceiling, and creature-to-creature collisions all use `Physics.computeImpactDamage(selfMass, otherMass, impactSpeed, safeSpeed)` and `Physics.shouldApplyCollisionDamage(mitigated, maxHP)` (ignoring any collision below `1%` of target `maxHP`).
- **Armor Rating & Penetration**: `Total AR = (Naked_AR + Sum(Armor_AR)) * (Naked_Mass + Sum(Armor_Mass))` (1 universal damage type & 1 universal AR for now) (naked baseline `0.20`, armor quality scales with item value); pure `%` mitigation is `Pen / (Pen + TargetAR)` with zero flat soak and baseline `Pen = 15`.
- **Single Grapple Updater**: Only `src/entities/world_simulator.lua` may call `GrapplingHook.update` at runtime.
- **Custom Keybinds**: All gameplay key checks and HUD hints must go through `src/core/keybinds.lua`.
- **Canonical Field Names**: Always use `node.planetSeed`, `world.spawnMarkers`, `world.dockSpawn` / `world.medSpawn`, `terminal.id`, `Tiles.ID.*`, and `player.grapple.cooldown`.

## Running & Testing
- Play: `play.bat` or `love .`
- Headless unit tests: `love . --test`
- Visual smoke test: `love . --smoke-render`
- Preview screenshots: `love . --preview-shots`

## Non-Negotiable Rules
- Keep every module small, focused, and readable at a glance.
- Preserve all 60 art & audio files in `assets/`.
- Do not add mining or base-building mechanics.
- Preserve `64x64` humanoid frames and `32x32` tiles.
- Always update `Changelog.md`, `Alignment.md`, `AGENTS.md`, and `TODO.md` when adding features or fixing bugs.
