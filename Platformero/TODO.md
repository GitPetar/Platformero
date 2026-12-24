# TODO

## Completed (v0.7.0)
- [x] Consolidated all physics (`physics_body.lua`, `physics_collision.lua`, grapple pendulum/winch, bouncy grenades, bouncy particles) into ONE unified, bug-resistant module: `src/world/physics.lua`.
- [x] Fixed grapple cancel mid-pull momentum loss by solving rope tension and winch reeling strictly in velocity space (`solveTetherConstraint`, zero position teleportation).
- [x] Added defensive `NaN`/`Inf`/mass sanitization, `dt` lag-spike clamping, automatic anti-tunneling sub-stepping, unified `contact` returns, and regression tests in `--test`.

## Completed (v0.6.0)
- [x] Switched threat, rarity, enemy, XP, and player RPG stat scaling to exponent `0.5` (`Constants.PROGRESSION_EXPONENT = 0.5`).
- [x] Added **Light** (`+10 kg`), **Medium** (`+25 kg`), and **Heavy** (`+60 kg`) armor profiles where armor mass slows walk/dash speed and inertia (`BaseSpeed / Encumbrance`) while boosting effective protection (`BaseDEF * Encumbrance`) and knockback resistance (`J / m`).
- [x] Replaced flat armor damage soak with pure hyperbolic `%` mitigation (`Ref / (Ref + EffectiveDEF)`, `Ref = 20`) and updated HUD/Cargo/tooltip readouts + unit tests.

## Completed (v0.5.0)
- [x] Full Keybind Remapping (`src/core/keybinds.lua`, `src/ui/ui_keybinds_panel.lua`) accessible from Pause Menu -> Controls / Keybinds, saved in `savegame.lua`, with dynamic HUD labels.
- [x] Live Physics & Armor Telemetry HUD card, grapple range ring & live raycasted anchor lock-on reticle, **WALL SLAM!** bonus enemy impact damage, heavy landing dust/thud, camera screen shake, motion afterimages, layered weapons, glowing projectile trails, swirling portals, and vignette.

## Future Ideas
- [ ] Weapon mass / bulk trade-offs (heavier weapons adding minor mass/inertia or slower swap vs higher knockback & wall-slam force).
- [ ] Planet-specific gravity modifiers (`gravityOverride` directly supported by unified `Physics.step()`).
- [ ] Destructible physics crates & explosive barrels in planet caverns and vaults.
- [ ] Optional grapple hook upgradeable winch perks (pulling lightweight enemies or loot canisters using the same `body.tether` constraint!).
