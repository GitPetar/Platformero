# Project Guide — Starstrider (LÖVE 2D / LuaJIT)

## Architecture Map (Modular `src/` Layout)
Every file has one clear job and short, plain-English functions:

- `main.lua` — Minimal LÖVE lifecycle entry point (`load`, `keypressed`, `mouse*`, `update`, `draw`).
- `conf.lua` — LÖVE window & engine settings (`1280x720`, resizable).
- `src/config/`
  - `constants.lua` — All tunable physics (mass, drag, acceleration, friction, restitution, pendulum grapple, knockback stun), economy, and UI numbers.
  - `tiles.lua` — Named tile IDs (`EMPTY`, `DIRT`, `GRASS`, `STAIR_L`, `DOOR_CLOSED`, etc.).
  - `biomes.lua` — 5 planet biome themes, palettes, and decorative grass/flower tables.
  - `fuels.lua` — 3 fuel tiers (`Crude`, `Refined`, `Antimatter`) with cost/bulk/power math.
  - `items_data.lua` — Rarities, elements, weapon/armor/tech/**grapple** archetypes, and Loaner catalog.
- `src/core/`
  - `random.lua` — Deterministic hash & LCG random generator.
  - `save_game.lua` — Pure-Lua serializer & `savegame.lua` read/write.
  - `music.lua` — Looping ambient track controller & mute toggle (`[M]`).
  - `game_state.lua` — New-game state builder, backward-compatible load normalizer, and 5% debt interest ticks.
- `src/items/`
  - `item_ids.lua` — Unique sequential item ID generator.
  - `item_factory.lua` — Procedural weapons, armor, tech, **grappling hooks**, and item descriptions.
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
  - `planet_generator.lua` — Surface terrain, catwalk shafts (spaced every 2 tiles for tuned jump), caverns, vaults, portals, and Boss Arena.
  - `hub_generator.lua` — 3-deck walkable Hub Station interior (7 doors, 2 staircases, Turbolift, 5 terminals).
  - `hub_mechanics.lua` — Hub door animations and Turbolift cab movement.
  - `physics_body.lua` — Newtonian 2D physics helper: mass (`getMass`), forces (`applyForce`), momentum impulses (`applyImpulse`), aerodynamic drag + gravity (`integrateForces`), and ground acceleration/friction (`accelerateTowardsX`, `applyGroundFriction`).
  - `physics_collision.lua` — Axis-separated AABB collision, velocity `restitution` bouncing (`MIN_BOUNCE_SPEED = 45`), one-way catwalks, diagonal stair ramps, and hazards.
  - `world_renderer.lua` — Parallax sky, surface trees/props, and autotiled `SpriteBatch` terrain.
  - `lighting_renderer.lua` — Underground darkness mask, directional flashlight cone, and projectile glow.
- `src/player/`
  - `player_stats.lua` — Derived stats (`maxHP`, `maxEnergy`, armor-scaled `mass`, `drag`, `linearDrag`, reduced `speed`, reduced `jumpVel`), XP leveling, weapon swaps.
  - `grappling_hook.lua` — True pendulum grappling hook: tile latching, locked `ropeLength` circle constraint, tangential swing pumping (`[A/D]`), winch reel (`[W/S]`), slingshot release (`[Space]`), and taut/slack catenary rope rendering.
  - `player_movement.lua` — Ground acceleration/friction, momentum-preserving air steering, aerodynamic drag, `knockbackTimer` stun, dash/hover tech, and jumping.
  - `player_combat.lua` — Primary attacks, Newton's Third Law weapon recoil impulses, bouncy grenades, blast shockwaves with distance falloff, and mass-scaled player knockback/parry.
  - `player_death.lua` — Hospital teleport, 150 px bill -> Debt, and gear impound (weapons, armor, tech, grapple, backpack).
  - `player_renderer.lua` — Player sprite, articulated weapon arm, 1.5s swap bar, parry & slash arcs.
- `src/entities/`
  - `effects.lua` — Particles, sprite FX, floating text, and bouncy physics loot drop spawners.
  - `enemy_spawner.lua` — Planet mobs, Vault Guardians, and The Sovereign Architect Final Boss with physical `mass`, `drag`, `linearDrag`, `gravityScale`, and `restitution`.
  - `enemy_ai.lua` — Mass-scaled knockback impulses, Newtonian enemy steering/bouncing, elemental status effects, and death loot.
  - `projectiles.lua` — Bullet, bouncy grenade, and enemy bolt updates, wall bounces/impacts, directional knockback, and parry reflection.
  - `loot_and_chests.lua` — Chest opening, bouncy loot drop physics with ground friction, auto-pickup, and bouncy air-dragged particles.
  - `world_objects_renderer.lua` — Hub props, portals, chests, loot, enemies, projectiles, and FX rendering.
  - `world_simulator.lua` — Single per-frame world update coordinator (sole runtime caller of `GrapplingHook.update`).
- `src/ui/`
  - `ui_buttons.lua` — Immediate-mode button registry.
  - `ui_star_map.lua` — Shared Star Map + Warp/Portal sidebar.
  - `ui_cargo_panel.lua` — Stats, Weapon Slots, Armor, Tech, **Grapple [F]** slot, Fuel Bay, and Backpack.
  - `ui_hospital_panel.lua` — Shared Debt payment & Impound reclaim panel.
  - `ui_depot_panel.lua` — Shared Loaner Armory (including Loaner Cable Hook), Crate, and Fuel Shop.
  - `ui_qol_panel.lua` — Shared QoL & Ship Upgrades list.
  - `ui_planet_hud.lua` — Vitals, Weapon + Grapple HUD hotbar, Boss bar, Telemetry Scanner, and `[E]` prompts.
  - `ui_screens.lua` — Title screen, Pause menu, Death modal, Toast banner, Bridge shell, and Hub Overlay shell.
- `src/game/`
  - `session.lua` — Runtime session state and location transitions (`enterHub`, `beamDown`, `beamUp`, `warpToNode`, `emergencyTow`).
  - `interactions.lua` — `[E]` interaction handlers for Hub and Planet.
  - `smoke_and_tests.lua` — `--test` unit tests (including Newtonian physics & pendulum grapple) and `--smoke-render` / `--shot` / `--preview-shots` drivers.

## Physics System Conventions
- **All moving bodies** (`player`, `enemies`, `loot`, `bouncy projectiles`) use `PhysicsBody.integrateForces` for gravity and implicit linear+quadratic aerodynamic drag (`1 / (1 + (linearDrag + drag * speed) * dt)`), and `PhysicsBody.applyImpulse` for knockback/recoil so velocity changes scale inversely with `body.mass`.
- **Single Grapple Updater**: Only `src/entities/world_simulator.lua` may call `GrapplingHook.update` at runtime (never duplicate it in `player_movement.lua`).
- **Momentum Conservation**: Air steering in `player_movement.lua` must never clamp horizontal speed down below current slingshot/recoil/knockback momentum when the player holds that direction.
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
