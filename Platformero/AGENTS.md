# AGENTS.md — Starstrider Developer Guide

Read `Alignment.md` before making changes. Follow the user's strict priority order:
1. **Token cost** (keep code and edits concise, batch tool calls)
2. **Runtime efficiency** (LuaJIT + FFI, single-draw-call `SpriteBatch`, active-range AI culling)
3. **Memory footprint** (one active planet in RAM, deterministic superposition galaxy, procedural assets)

## File Map (`C:\Platformero\starstrider\`)
- `play.bat` — Launches the game via `C:\Program Files\LOVE\love.exe`.
- `conf.lua` — Window config (`1280x720`, resizable, `identity = "starstrider_save"`); disables window/graphics/audio under `--test`.
- `data.lua` — Deterministic hash/RNG, tile IDs, biome palettes, 3 fuel tiers, rarities/elements, procedural weapon/armor/tech/loaner generators, procedural `32x32` tile atlas, `64x64` humanoid sprites, `128x128` Final Boss sprite, and synthesized SFX.
- `galaxy.lua` — Superposition galaxy cell collapse, Central Hub `(0,0)`, Mid-Rim Hub `(24,18)`, Final Boss world `(68,51)`, `nearestHub()`, and Ship Fuel Bay bulk/consumption math.
- `world.lua` — Flat `ffi` `uint8_t` wrapping planet (`320x144` tiles @ `32x32`), surface/shafts/caverns/vaults/boss arena, portals, chests, `SpriteBatch` rendering, and underground flashlight lightmap canvas.
- `entities.lua` — `64x64` player physics/tech, `1..3` weapon slots with `1.5s` swap timer, primary & alt combat, enemies (`raider`, `stalker`, `drone`, `guardian`, Final Boss `boss`), XP leveling, backpack bulk, and death -> Hospital -> Impound -> Debt flow.
- `main.lua` — Game loop, pure-Lua auto-save serializer, Bridge UI (`Star Map`, `Cargo`, `Hospital & Depot`, `QoL Upgrades`), Planet HUD, debt interest ticker, `--test`, and `--smoke-render`.

## Verification Commands
Run both after code edits (from PowerShell):
```powershell
& "C:\Program Files\LOVE\lovec.exe" C:\Platformero\starstrider --test
& "C:\Program Files\LOVE\lovec.exe" C:\Platformero\starstrider --smoke-render
```
- `--test` runs headless logic assertions and must print `ALL TESTS PASSED` (exit `0`).
- `--smoke-render` opens OpenGL, cycles all 4 Bridge UI tabs, beams down to `Singularity Citadel`, renders planet + `SpriteBatch` + `64x64` sprites + flashlight, and must print `SMOKE RENDER OK` (exit `0`).

## Maintenance Rules
- Do **not** add mining or base-building mechanics.
- Preserve `64x64` humanoid frame and `32x32` tile dimensions.
- Keep `Alignment.md`, `Changelog.md`, and `TODO.md` updated when behavior or user preferences change.

- `--shot` captures the Star Map at zoom 5.2 / 8 / 11 to `%APPDATA%\LOVE\starstrider_save\map_*.png` for visual checks. Smoke/shot runs never write `savegame.lua`.
- `--preview-shots` captures `preview_hub.png` and `preview_planet.png` to `%APPDATA%\LOVE\starstrider_save\` for visual verification without saving.
- Curated external pixel-art & audio assets live in `C:\Platformero\starstrider\assets\` (`tiles/`, `bg/`, `props/`, `chars/`, `fx/`, `music/`, ~2.9 MB total).
