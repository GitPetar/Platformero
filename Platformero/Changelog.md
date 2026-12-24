# Changelog

## v0.7.0 — 2026-12-24
### Changed
- **Unified, Bug-Resistant 2D Newtonian Physics Engine (`src/world/physics.lua`)**:
  - Consolidated `physics_body.lua`, `physics_collision.lua`, grappling-hook pendulum math, bouncy grenade collision, and particle bounce loops into **one single unified module** (`src/world/physics.lua`).
  - **Fixed Grapple Cancel Momentum Loss**: Replaced silent rope position teleportation with a pure velocity-space tether & winch constraint solver (`solveTetherConstraint`) inside `Physics.step()`. Reeling upward (`W`) now drives real upward velocity (`vy`), so canceling the grapple mid-pull (`F`) preserves 100% of upward and tangential momentum in a natural ballistic arc.
  - **Defensive Robustness**: Added automatic `NaN`/`Inf`/negative-mass sanitization (`Physics.ensureBody`), `dt` lag-spike clamping (`MAX_STEP_DT = 0.05s`), automatic anti-tunneling sub-stepping for fast bodies, and a unified `contact` result (`onGround`, `landed`, `hitWall`, `hitCeiling`, `touchedHazard`, `impactVx`, `impactVy`) shared by the player, enemies, and loot drops.
  - Removed fragmented `physics_body.lua` and `physics_collision.lua`, updated all callers (`world_simulator`, `grappling_hook`, `player_movement`, `player_combat`, `enemy_ai`, `projectiles`, `loot_and_chests`), and added unit tests for mid-pull grapple cancel momentum preservation and `NaN`/`Inf` resilience.

## v0.6.0 — 2026-12-24
### Changed
- **Exponent `0.5` (Square-Root) Progression Curve**: Replaced linear scaling with `x^0.5` (`PROGRESSION_EXPONENT = 0.5`) across planet threat, rarities (`1.00, 1.41, 1.73, 2.00, 2.24`), player RPG stats (`(1 + pts)^0.5 - 1`), XP thresholds, and enemy scaling.
- **Newtonian Armor Mass Trade-Off & Pure `%` Mitigation**: Split armor into **Light** (`+10 kg`), **Medium** (`+25 kg`), and **Heavy** (`+60 kg`) profiles; heavier mass slows walk/dash speed and inertia (`BaseSpeed / Encumbrance`) while boosting effective protection (`BaseDEF * Encumbrance`) and knockback resistance (`J / m`). Removed flat damage soak in favor of pure hyperbolic `%` mitigation (`20 / (20 + EffectiveDEF)`).

## v0.5.0 — 2026-12-24
### Added
- Full keybind remapping (`src/core/keybinds.lua`, `src/ui/ui_keybinds_panel.lua`), live Physics & Armor Telemetry HUD card, grapple range ring & live anchor reticle, **WALL SLAM!** enemy impact damage, heavy landing dust/thud, camera screen shake, motion afterimages, layered weapons, glowing projectile trails, swirling portals, and vignette.

## v0.4.0 — 2026-12-24
### Added
- Initial Newtonian 2D physics, pendulum grappling hook, weapon recoil, blast shockwaves, bouncy grenades, bouncy loot drops, and per-archetype enemy mass/drag/restitution.

## v0.3.0 — 2026-12-24
### Added
- Dedicated Grappling Hook equipment slot (`equipped.grapple`), 4 procedural hook archetypes, Loaner Cable Hook, reduced walk speed (`175 px/s`) & jump (`390 px/s`), and full modular `src/` refactor.

## v0.1.0–v0.2.0 — 2026-12-24
- Initial playable release of **Starstrider** (LÖVE 2D / LuaJIT) with 60 curated pixel-art & audio assets (`2.88 MB`), 5 sunlit biomes, 3-deck walkable Hub Station, Superposition Star Map, 3-tier fuel logistics, and Corporate Debt / Impound economy.
