# Changelog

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
- **Walkable Multi-Room Hub Station Interior (`data.lua`, `world.lua`, `entities.lua`, `main.lua`)**: 3-deck orbital station (`Hospital & Reclamation Med-Bay`, `Observation Promenade`, `Starship Hangar Dock`, `Central Atrium`, `Fuel & Armory Depot`, and `QoL Engineering Lab`) using tile atlas slots `11..15` (`STAIR_R`, `STAIR_L`, `WINDOW`, `DOOR_CLOSED`, `DOOR_OPEN`), 7 interactive bulkhead doors, 2 diagonal Grand Staircases, central Turbolift elevator (`[W/S]` / `[E]`), docked Starship visual, 3 friendly `64x64` NPCs, and `[E]` terminals opening focused service overlays. New games, Hub loads, warps to Hubs, Emergency Tow, and deaths now enter the walkable Hub interior directly (and `drawBridgeUI` adds `ENTER HUB STATION` when docked at a Hub).
- **Title Screen & Pause Menu**: Startup screen lets players preview and **Load Saved Game** or **Start New Game** (plus **Resume Current Session** when opened from Pause → **Main Menu**). Pause Menu now also includes **Load Saved Game**, **Start New Game**, and **Main Menu**.
- **Fuel Sell/Discard & Pricing Formula**: Added `Drop` (anywhere) and Hub-only `Sell` (`FUEL_SELL_RATIO = 0.25`) for Backpack and Ship Fuel Bay; fuel cost computed from `BASE_FUEL_COST`, `GLOBAL_CASH_MULTIPLIER`, and `sqrt(bulk)`.
### Fixed
- **Ship Fuel Bay array indexing**: `drawCargoPanel` now scans `state.ship.fuelBay` canisters (`{ id, rem }`) properly with prorated sell value for partially used canisters.
- **Star Map label decluttering**: Zoom-tiered label visibility with icon/label collision checks.
- **Save safety**: `--test`, `--smoke-render`, and `--shot` never overwrite `savegame.lua`; quitting from the Title Screen does not overwrite saves.

## v0.1.1 — 2026-12-24
### Fixed
- `play.bat` path quoting (trailing `\"` escaped the quote).
- Crash when a Vault Guardian was out of chase range (missing `patrolDir`).

## v0.1.0 — 2026-12-24
Initial playable release of **Starstrider** (LÖVE 2D / LuaJIT).

### Added
- **Procedural Assets (`data.lua`)**: Zero external asset files; generated `32x32` tile atlas (`512x32`), `64x64` humanoid sprites (`player`, `raider`, `guardian`), `128x128` Final Boss mech-titan, radial light gradient, and synthesized sci-fi SFX (`< 120 KB` audio RAM).
- **Superposition Galaxy (`galaxy.lua`)**: Deterministic on-demand star/hub generation anchored at Central Hub `(0,0)`, Mid-Rim Hospital `(24,18)`, and Omega Final Boss world `Singularity Citadel` `(68,51)`.
- **3-Tier Fuel Logistics**: `Crude Slurry Drum` (4 Bulk / 14 LY / 25 px), `Refined Erchius Rod` (2 Bulk / 18 LY / 80 px), and `Antimatter Micro-Core` (1 Bulk / 26 LY / 220 px), plus integer Bulk capacities for Backpack and Ship Fuel Bay and Emergency Corporate Tow.
- **Wrapping Planet & Dungeons (`world.lua`)**: `ffi` `uint8_t` `320x144` wrapping world (`< 50 KB` tile RAM) with rolling surface, 5 catwalk elevator shafts, mid-depth caverns, deep dungeon vaults, Boss Arena, 6 strategic Beam Portals, `SpriteBatch` rendering, and underground directional Suit Flashlight Cone.
- **Combat & Loadout (`entities.lua`)**: Procedural ranged & melee weapons with 5 rarities, 4 elements, `LMB` primary fire, `RMB` alt-abilities, `1..3` unlockable weapon slots (starting at `1`), `1.5s` weapon swap animation, armor suits, movement tech modules, and RPG XP leveling with stat points.
- **Hospital, Reclamation & Debt**: Dying warps to nearest Hospital, charges 150 px flat medical bill (shortfall -> Debt), impounds non-loaner gear at `50%` value + distance delivery fee, allows financing/loaner rentals into Debt, and applies `5%` compound interest every `60s` of in-game time.
- **Endgame Boss & Auto-Save (`main.lua`)**: 3-phase `The Sovereign Architect` Final Boss encounter, pure-Lua auto-save (`savegame.lua`, every 25s + key events + quit), `F5` quick save, `--test`, and `--smoke-render`.
