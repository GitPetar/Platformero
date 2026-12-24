# Changelog

## v0.4.0 — 2026-12-24
### Added
- **Real Newtonian 2D Physics Engine (`src/world/physics_body.lua`, `src/world/physics_collision.lua`, `src/config/constants.lua`)**:
  - Built a dedicated `PhysicsBody` module implementing mass (`a = F / m`), momentum impulses (`deltaV = J / m`), gravity scaling, linear + quadratic aerodynamic drag (`1 / (1 + (linearDrag + drag * speed) * dt)`), ground acceleration/friction, and restitution bouncing.
  - Upgraded `PhysicsCollision.moveAndCollide` with velocity restitution bouncing off walls, ceilings, floors, and catwalks (settling cleanly below `MIN_BOUNCE_SPEED = 45`).
- **True Pendulum Grappling Hook (`src/player/grappling_hook.lua`)**:
  - Latching onto any solid tile or catwalk locks `ropeLength` and simulates full pendulum swing physics under gravity + air drag.
  - `[A/D]` pumps tangential swing force perpendicular to the rope; `[W/Up]` reels the winch in; `[S/Down]` lets cable out up to hook range; `[Space]` slingshot-releases while preserving full swing momentum plus an upward jump boost.
  - Renders a taut straight cable when under tension and an 8-segment sagging catenary curve when slack.
- **Mass-Scaled Knockback, Recoil & Bouncy World Objects (`src/player/player_stats.lua`, `src/player/player_movement.lua`, `src/player/player_combat.lua`, `src/entities/enemy_spawner.lua`, `src/entities/enemy_ai.lua`, `src/entities/projectiles.lua`, `src/entities/loot_and_chests.lua`)**:
  - Player mass scales dynamically with equipped armor (`75 + defense * 1.4 + bulk * 4`). Air steering preserves slingshot/recoil/knockback momentum above walk speed.
  - Every enemy archetype has physical mass, drag, and bounciness (`drone = 22`, `stalker = 45`, `raider = 70`, `guardian = 180`, `boss = 650`), so light drones fly and bounce off walls while heavy bosses barely budge.
  - Added directional mass-scaled knockback + brief stun on player damage, Newton's Third Law weapon recoil impulses, radial blast shockwaves with distance falloff, bouncy grenades, bouncy loot drops with friction, and bouncy air-dragged particles.
  - Expanded `--test` suite in `src/game/smoke_and_tests.lua` to verify mass-scaled impulses, drag damping, pendulum grapple reel/swing/slingshot, air momentum conservation, and damage knockback.

## v0.3.0 — 2026-12-24
### Added
- **Grappling Hook Equipment Slot & Mechanics (`src/player/grappling_hook.lua`, `src/config/items_data.lua`, `src/items/item_factory.lua`, `src/ui/ui_cargo_panel.lua`, `src/ui/ui_planet_hud.lua`)**:
  - Added dedicated `equipped.grapple` slot in Cargo/Gear UI with Store/Equip support, starter `Common Steel Cable Hook`, 4 procedural hook archetypes (`Steel Cable Hook`, `Heavy Winch Hook`, `Longline Tether`, `Mag-Grapple Rig`), and a `Loaner Cable Hook` (25 px rent) in the Hub Loaner Armory.
  - Fire or release with **`[F]`** or **Middle Mouse Button**: sub-stepped hook flight latches onto any solid tile across wrapping planet seams, pulls and swings the player (`[W]` reel faster, `[S]` slow reel, `[A/D]` swing steer), and **`[Space]`** releases with an upward launch boost.
  - Added a live Grappling Hook status badge (`[F]`) on the bottom HUD hotbar, synthesized `grapple_fire` / `grapple_latch` SFX, and full Death -> Impound integration.
- **Full Modular Refactoring (`src/` + slim `main.lua`)**:
  - Split the 5 monolithic root files (`data.lua`, `galaxy.lua`, `world.lua`, `entities.lua`, `main.lua` — 5,473 lines total) into 40 small, single-purpose modules organized by domain (`src/config`, `src/core`, `src/items`, `src/galaxy`, `src/assets`, `src/world`, `src/player`, `src/entities`, `src/ui`, `src/game`).
  - Eliminated all duplicated Bridge vs. Hub Overlay UI code by extracting shared `UIStarMap`, `UICargoPanel`, `UIHospitalPanel`, `UIDepotPanel`, and `UIQolPanel` components.
  - Centralized all physics, economy, and layout numbers in `src/config/constants.lua`.
  - Expanded `--test` unit test suite to verify reduced speed/jump, grappling hook latching/pull/jump-release, grapple equip/unequip, and grapple death impound.
### Changed
- **Reduced Movement Speed & Jump Height (`src/config/constants.lua`, `src/world/planet_generator.lua`)**:
  - Reduced base walk speed from `250` -> `175 px/s`, jump velocity from `470` -> `390 px/s`, Mag-Boots jump from `525` -> `435 px/s`, and Phase Dash from `680` -> `520 px/s`.
  - Adjusted vertical planet shaft catwalks from every 3 tiles (`96 px`) to every 2 tiles (`64 px`) and Boss Arena catwalks to `-2` / `-4` tiles so ungeared players can always climb cleanly without soft-locking.

## v0.2.0 — 2026-12-24
### Added
- **Sunny Lush Pixel-Art & Music Overhaul (`assets/`, `data.lua`, `world.lua`, `entities.lua`, `main.lua`)**:
  - Staged 60 curated files (`2.88 MB`) from `Legacy-Fantasy - High Forest 2.3`, `SunnyLand`, `Magic-Cliffs-Gamekit`, and `CraftPix Industrial Zone` into `starstrider/assets/`.
  - Upgraded to bright, sunlit biomes (`Emerald Meadow`, `Sunlit Golden Grove`, `Azure Oasis Coast`, `Spring Blossom Wilds`, `Starlit Sanctuary`) with drifting cloud/pine/rolling-hill parallax horizons.
  - Expanded tile atlas to `512x512` (`256` slots) with **neighbor autotiling** (lush overhanging grass caps, earth/rock 9-slice edges, industrial steel hull 9-slice, wood & steel catwalk end-caps, ruin bricks/pillars).
  - Added wind-swaying surface trees (`oak`/`pine`/`palm`), bushes, boulders, mushrooms, and Hub lockers/crates/barrels/benches.
  - Wired multi-frame animations: player (`idle`/`run`/`jump`/`fall`/`hurt`/`attack`), enemies (`raider`, `boar`, `blade-fox`, `bee`, `guardian`), breathing Hub NPCs, 8-frame sliding blast doors, 8-frame chests, 4-frame glowing consoles, animated Turbolift platform, and `fxExplode`/`fxPickup` combat FX.
  - Added looping ambient streaming music (`[M]` or Pause Menu to toggle) and `--preview-shots`.

## v0.1.2 — 2026-12-24
### Added
- **Walkable Multi-Room Hub Station Interior**: 3-deck orbital station with 7 interactive bulkhead doors, 2 diagonal Grand Staircases, central Turbolift elevator (`[W/S]` / `[E]`), docked Starship visual, 3 friendly `64x64` NPCs, and `[E]` terminals opening focused service overlays.
- **Title Screen & Pause Menu**: Startup screen lets players preview and **Load Saved Game** or **Start New Game**.
- **Fuel Sell/Discard & Pricing Formula**: Added `Drop` (anywhere) and Hub-only `Sell` (`FUEL_SELL_RATIO = 0.25`) for Backpack and Ship Fuel Bay.
### Fixed
- **Ship Fuel Bay array indexing**, **Star Map label decluttering**, and **Save safety** during test/smoke modes.

## v0.1.1 — 2026-12-24
### Fixed
- `play.bat` path quoting (trailing `\"` escaped the quote).
- Crash when a Vault Guardian was out of chase range (missing `patrolDir`).

## v0.1.0 — 2026-12-24
Initial playable release of **Starstrider** (LÖVE 2D / LuaJIT).
