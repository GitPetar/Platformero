# Project Guide — Starstrider (LÖVE 2D / LuaJIT)

## Architecture Map (Modular `src/` Layout)
Every file has one clear job and short, plain-English functions:

- `main.lua` — Minimal LÖVE lifecycle entry point (`load`, `keypressed`, `mouse*`, `update`, `draw`), custom keybind routing, and camera screen shake.
- `conf.lua` — LÖVE window & engine settings (`1280x720`, resizable).
- `src/config/`
  - `constants.lua` — All tunable progression (`PROGRESSION_EXPONENT = 0.5`, `ARMOR_MITIGATION_REF = 20`, `ARMOR_MIN_SPEED_RATIO = 0.50`), physics (mass, drag, inertia, friction, wall-slam thresholds, pendulum grapple), economy, and UI numbers.
  - `tiles.lua` — Named tile IDs (`EMPTY`, `DIRT`, `GRASS`, `STAIR_L`, `DOOR_CLOSED`, etc.).
  - `biomes.lua` — 5 planet biome themes, palettes, and decorative grass/flower tables.
  - `fuels.lua` — 3 fuel tiers (`Crude`, `Refined`, `Antimatter`) with cost/bulk/power math.
  - `items_data.lua` — Exponent-`0.5` rarities, elements, weapon/tech/**grapple** archetypes, weight-classed **Light/Medium/Heavy** armor profiles (`ARMOR_PROFILES`), and Loaner catalog.
- `src/core/`
  - `random.lua` — Deterministic hash & LCG random generator.
  - `save_game.lua` — Pure-Lua serializer & `savegame.lua` read/write.
  - `keybinds.lua` — Customizable keyboard bindings (`state.keybinds`), pretty HUD labels, and action polling with arrow-key fallbacks.
  - `music.lua` — Looping ambient track controller & mute toggle.
  - `game_state.lua` — New-game state builder, backward-compatible load normalizer (including keybinds), and 5% debt interest ticks.
- `src/items/`
  - `item_ids.lua` — Unique sequential item ID generator.
  - `item_factory.lua` — Procedural weapons, weight-classed armor, tech, **grappling hooks** (all scaled by `x^0.5`), and transparent item descriptions (`+kg | -% DMG | % SPD`).
  - `inventory.lua` — Backpack bulk math, adding items, equipping & unequipping slots.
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
  - `player_stats.lua` — Exponent-`0.5` stat curve (`statCurve`), Newtonian armor encumbrance (`TotalMass / 75`), speed slowdown (`BaseSpeed / Encumbrance`), amplified protection (`BaseDEF * Encumbrance`), pure `%` mitigation (`damageShare`), XP leveling, and weapon swaps.
  - `grappling_hook.lua` — Grapple state machine, aim range ring & live anchor reticle (`findAimAnchor`, `drawAimIndicator`), and `player.tether` controller (physics solved inside `Physics.step`).
  - `player_movement.lua` — Armor-mass-scaled ground/air motor steering, jump, dash, hover, and motion trail tracking (no duplicate force integration).
  - `player_combat.lua` — Primary attacks, muzzle flash, camera shake, Newton's Third Law weapon recoil impulses, bouncy grenades, blast shockwaves, pure `%` mitigation (`calculateDamageTaken`, zero flat soak), and mass-scaled knockback/parry.
  - `player_death.lua` — Hospital teleport, 150 px bill -> Debt, and gear impound (weapons, armor, tech, grapple, backpack).
  - `player_renderer.lua` — Ground contact shadow, motion afterimage trail, character sprite, layered metallic+elemental weapons with muzzle flashes, swap bar, parry & slash arcs.
- `src/entities/`
  - `effects.lua` — Particles, sprite FX, floating text, and bouncy physics loot drop spawners.
  - `enemy_spawner.lua` — Planet mobs, Vault Guardians, and The Sovereign Architect Final Boss scaled by `threat^0.5` with distinct physical `mass`, `drag`, `linearDrag`, `gravityScale`, and `restitution`.
  - `enemy_ai.lua` — Heavy mass-scaled knockback impulses, bonus **WALL SLAM!** impact damage from `Physics.step` contacts, elemental status effects, and death loot.
  - `projectiles.lua` — Bullet, bouncy grenade (`Physics.stepPoint`), and enemy bolt updates, wall bounces/impacts, directional knockback, and parry reflection.
  - `loot_and_chests.lua` — Chest opening, bouncy loot drops (`Physics.step`), auto-pickup, and bouncy particles (`Physics.stepPoint`).
  - `world_objects_renderer.lua` — Hub props, swirling energy portals, chests, glowing loot, shadowed enemies with elemental auras, energy-trailed projectiles, and drop-shadowed combat text.
  - `world_simulator.lua` — Single per-frame world update coordinator (sole runtime caller of `GrapplingHook.update` and `Physics.step` for the player).
- `src/ui/`
  - `ui_buttons.lua` — Immediate-mode button registry.
  - `ui_keybinds_panel.lua` — Click-to-rebind Controls & Keybinds modal opened from Pause Menu.
  - `ui_star_map.lua` — Shared Star Map + Warp/Portal sidebar.
  - `ui_cargo_panel.lua` — Stats (`x^0.5`), live Mass / Speed% / `%` Mitigation summary, Weapon Slots, Armor, Tech, **Grapple** slot, Fuel Bay, and Backpack.
  - `ui_hospital_panel.lua` — Shared Debt payment & Impound reclaim panel.
  - `ui_depot_panel.lua` — Shared Loaner Armory (including Loaner Cable Hook), Crate, and Fuel Shop.
  - `ui_qol_panel.lua` — Shared QoL & Ship Upgrades list.
  - `ui_planet_hud.lua` — Vitals, live **Physics & Armor Telemetry** card (`SPD`, `MASS`, `SPD%`, `MIT -%`), Weapon + Grapple HUD hotbar, Boss bar, Telemetry Scanner, dynamic keybind prompts.
  - `ui_screens.lua` — Title screen, Pause menu (with Controls / Keybinds), Death modal, Toast banner, Bridge shell, and Hub Overlay shell.
- `src/game/`
  - `session.lua` — Runtime session state, Controls modal state, camera screen shake, and location transitions.
  - `interactions.lua` — Interact key handlers for Hub and Planet.
  - `smoke_and_tests.lua` — `--test` unit tests (unified `Physics` engine, mid-pull grapple cancel momentum preservation, `NaN`/`Inf` sanitization, exponent-`0.5` progression, armor mass trade-off, pure `%` mitigation, keybinds) and `--smoke-render` / `--shot` / `--preview-shots` drivers.

## Balance, Physics & Input Conventions
- **One Unified Physics Module (`src/world/physics.lua`)**: Never write ad-hoc gravity, drag, bounce, or position-teleportation hacks in gameplay modules. All bodies move via `Physics.step(world, body, dt, options)` or `Physics.stepPoint(world, point, dt, options)`, and rope/winch constraints attach via `body.tether`.
- **Exponent `0.5` Progression**: Threat, rarity, player stats, XP thresholds, and enemy scaling all derive from `Constants.PROGRESSION_EXPONENT = 0.5`.
- **Armor Mass Trade-Off & Pure `%` Mitigation**: `Encumbrance = (PLAYER_MASS + armorMass) / PLAYER_MASS`. Walk speed, dash speed, and ground acceleration scale by `1 / Encumbrance` (floored at `0.50`); effective armor defense scales by `* Encumbrance`. Damage taken uses pure hyperbolic `%` mitigation (`Ref / (Ref + EffectiveDEF)`, `Ref = 20`) — never flat damage soak.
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
