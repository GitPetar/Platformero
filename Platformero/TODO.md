# TODO

## Completed (v0.13.0)
- [x] Switched collision Penetration to mass scaling (`Constants.COLLISION_PEN_PER_KG = BASE_PENETRATION / PLAYER_MASS`, `Physics.collisionPenetrationFromMass`): wall/floor/ceiling hits scale with self mass; creature-to-creature rams scale with opposing creature mass.
- [x] Added high-Quality wall-slam protection (`Q = 100,000` never bypassed) and heavy-vs-light rammer Penetration tests to `--test`.

## Completed (v0.12.0)
- [x] Implemented energy-conserving knockback velocity (`Physics.knockbackSpeedFromEnergy`) derived directly from $E_{kb} = (M_p / (M_p + M_t)) \cdot E$ so wall slams recover $\approx (1 - e^2) \cdot y \cdot E$ raw damage.
- [x] Set wall/floor/ceiling collision Penetration equal to target's Total `ArmorQuality` (`Constants.COLLISION_WALL_PEN_RATIO = 1.0`) for a constant 50% quality share at every tier, removing the temporary `lastKnockPenTimer` workaround.
- [x] Added exact $y \cdot E \leftrightarrow$ wall-slam energy conservation roundtrip assertion to `--test`.

## Completed (v0.11.0)
- [x] Decoupled Penetration from Armor Mass: `DamageShare = (Pen / (Pen + ArmorQuality)) * (BaseMass / TotalMass)` with aligned `BASE_ARMOR_QUALITY = 20`, `BASE_PENETRATION = 20`, and `ARMOR_VALUE_PER_QUALITY = 4.2` (zero magic numbers, seamless pre-v0.11.0 save migration).
- [x] Fixed Collision Damage late-game scaling: combat knockback wall/ceiling/floor slams inherit attacker Penetration (`lastKnockPen`), creature rams pass attacker Penetration, and environmental falls scale Penetration with target `ArmorQuality` (`COLLISION_ENV_PEN_RATIO = 1.0`).
- [x] Updated Planet HUD, Cargo Panel, Armor descriptions (`+Q`, `MIT%`, `SPD%`), Enemy EHP/Power math, and `--test` unit tests (including algebraic mass-independence and high-armor fall checks).

## Completed (v0.10.0)
- [x] Added zero-magic-number pacing constants (`TARGET_HITS_TO_KILL = 3`, `TARGET_HIT_INTERVAL = 1.0`, `DAMAGE_ROLL_MIN/MAX = 0.50..1.50`, `BATTERY_BASE_POWER`, `PROJECTILE_KE_SPEED_SCALE`, `PROJECTILE_AIR_DRAG`, `HUB_DISTANCE_POWER_SCALE`, `ENEMY_POWER_VARIANCE_MIN/MAX`).
- [x] Implemented `50%–150%` post-mitigation damage roll (`PlayerCombat.rollPostMitigation`) on both player and enemy hits.
- [x] Wired equal-Battery weapon DPS (`Damage / Firing_Speed`), kinetic launch velocity (`sqrt(2*E*SCALE/m)`), uniform projectile drag, and impact-speed kinetic damage (`0.5*m*v^2/SCALE`), keeping explosives chemical.
- [x] Implemented Hub-distance enemy Power scaling + per-enemy random Power variance (`0.75x–1.30x`) anchored to the 3-hit / 1.0s baseline.

## Completed (v0.9.0)
- [x] Implemented Power-driven Loot Budget (`src/items/loot_budget.lua`) with archetype `goldPct`, `0%–200%` pixel roll, 50% item sticker deduction (zero loot debt), and `EncounterPower = (sum(sqrt(P)))^2`.
- [x] Implemented 100% buy / 50% loot-charge / 25% salvage economy (`Constants.ITEM_SALVAGE_RATIO = 0.25`) and persisted, sticker-budgeted **Hub Quartermaster** vendor (`src/items/vendor_stock.lua`, `src/ui/ui_depot_panel.lua`).
- [x] Verified and updated `Total AR = (Naked_AR + Sum(Armor_AR)) * (Naked_Mass + Sum(Armor_Mass))` in `player_stats.lua` and `item_factory.lua`.

## Noted for Later (Roadmap)
- [ ] **Elemental Rock-Paper-Scissors**: Keep 1 universal damage type + 1 universal `AR` for now; later explore a clean rock-paper-scissors elemental damage/resistance triangle.
- [ ] **Platformer-First Combat & Traversal Redesign + Objective Clocks**: Redesign combat and level layout so traversal itself is challenging (Super Mario–style platforming difficulty) and add Vault/Planet Objective Clocks.
- [ ] **Space Pirates & Star Map Travel Encounters**: Add proper space pirate encounters, warp lane risk, and route decisions on the Star Map.
- [ ] **QoL Milestone Perks**: Automatic quality-of-life suit perks unlocked at level milestones without spending `+1` `2^(1/10)` Stat Points.

## Completed (v0.8.0)
- [x] Implemented locked symmetric 2×2 attribute system (`vit` Vitality, `str` Strength, `bat` Battery, `acc` Accuracy) where each level grants `+1` Stat Point multiplying its dimension by `2^(1/10)` and XP thresholds scale as `100 * 2^((level - 1) / 5)`.
- [x] Implemented `AR = Creature_Total_Mass * Armor_Quality` (with `Armor_Quality` scaling by item value and naked baseline `0.20`) and weapon/projectile `Penetration` (naked baseline `15`) with pure `%` mitigation `Pen / (Pen + TargetAR)`.
- [x] Implemented exact Accuracy Crit formulas (`Crit Chance = CR / (CR + 1)`, `Crit Damage = Damage * (CR + 2)`, expected multiplier `= CR + 1`) and inelastic mass-ratio Damage/Knockback impact split (`M_t / (M_p + M_t)`).
- [x] Added realistic per-tile material restitution (`Tiles.RESTITUTION`: `DIRT 0.10` to `METAL 0.52`), `Physics.combineRestitution`, and exact `(1 - e^2)` energy conservation in `Physics.computeImpactDamage` so enemies bounce off walls naturally.
- [x] Added `Constants.TILE_WALL_MASS` (`1,000,000 kg`) and unified kinetic collision damage (fall/ground, wall slam, ceiling slam, creature-to-creature) inside `src/world/physics.lua`, ignoring any collision below `1%` of target `maxHP`.
- [x] Implemented Enemy `Power = DPS * EHP` and linear XP rewards, updated Cargo/HUD telemetry, added legacy save migration (`cap/pwr -> bat`, `agi -> str`), and expanded `--test` unit tests.

## Completed (v0.7.0)
- [x] Consolidated all physics (`physics_body.lua`, `physics_collision.lua`, grapple pendulum/winch, bouncy grenades, bouncy particles) into ONE unified, bug-resistant module: `src/world/physics.lua`.
- [x] Fixed grapple cancel mid-pull momentum loss by solving rope tension and winch reeling strictly in velocity space (`solveTetherConstraint`, zero position teleportation).
- [x] Added defensive `NaN`/`Inf`/mass sanitization, `dt` lag-spike clamping, automatic anti-tunneling sub-stepping, unified `contact` returns, and regression tests in `--test`.

## Completed (v0.6.0)
- [x] Switched threat, rarity, and gear scaling to exponent `0.5` (`Constants.PROGRESSION_EXPONENT = 0.5`) and added Light/Medium/Heavy armor weight classes with pure `%` mitigation.

## Completed (v0.5.0)
- [x] Full Keybind Remapping (`src/core/keybinds.lua`, `src/ui/ui_keybinds_panel.lua`), live Physics Telemetry HUD, grapple range ring & anchor reticle, **WALL SLAM!** bonus damage, screen shake, afterimages, layered weapons, and glowing trails.

## Future Ideas
- [ ] Weapon mass / bulk trade-offs (heavier weapons adding minor mass/inertia or slower swap vs higher projectile mass & wall-slam force).
- [ ] Planet-specific gravity modifiers (`gravityOverride` directly supported by unified `Physics.step()`).
- [ ] Destructible physics crates & explosive barrels in planet caverns and vaults.
- [ ] Optional grapple hook upgradeable winch perks (pulling lightweight enemies or loot canisters using the same `body.tether` constraint!).
