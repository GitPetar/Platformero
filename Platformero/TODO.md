# TODO

## Completed (v0.16.0)
- [x] Uncoupled creature & weapon PNGs and built pure mathematical 2-bone IK `src/assets/skeleton_rig.lua` + vector `src/entities/skeleton_renderer.lua` (Player, Hub NPCs, Raiders, Guardians, Stalkers, Drones, Sovereign Architect Boss, all weapon archetypes).
- [x] Implemented `2^(1/10)` Gear Levels (`[Lv.X]` UI badges everywhere), `ArmorMass = ARMOR_SLOT_MASS * Random(1, 5) * P_item^0.25`, and `EnergyCostPerShot = WEAPON_BASE_ENERGY_DRAW * P_item^0.25 * Random(1, 5) / FiringRate`.
- [x] Implemented Token-Leveled Enemy Scaling (`vit/str/bat/acc` random tokens, gearless naked `mass`/`dmg`, enemy `acc` crits, `Q/Pen ~ P^0.5`, normalized `EnemyPower = RewardBudget = 25` at Lv.1).
- [x] Built declarative `src/config/loot_tables.lua` and unified 5-Step Pareto Loot Pipeline (`AVERAGE_PARETO_DISTRIBUTION_BONUS = 2.0`, max-affordable-level gear forging, `100%` Loot planet-power chests, `50%` sticker charge).

## Next Up / Future Ideas
- [ ] **Per-Bone Sprite Skin Overlays**: Attach curated PNG skin/armor/uniform layers onto the locked `skeleton_rig.lua` bone transforms (all 62 files preserved in `assets/`).
- [ ] **Multi-Slot Armor Expansion**: Mirror *Epic Adventure System*'s chest/legs/helm/boots/arms/shoulders slot weights using `ARMOR_SLOT_MASS` shares.

## Completed (v0.15.0)
- [x] Decoupled `Battery (bat)` so it strictly scales `maxEnergy` and `energyRegen` (`2^(bat/10)`), never bullet speed or per-shot damage.
- [x] Tied ALL weapons (ranged & melee) and alt-abilities strictly to their energy cost (`DAMAGE_PER_ENERGY = 2.0`), with legacy save migration.
- [x] Set `RECOIL_MOMENTUM_SCALE = 1.0` and added `Physics.resolvePairCollision` so weapon recoil and entity collisions obey exact 1:1 conservation of momentum.
- [x] Fixed enemy collision resistance: forwarded real projectile `(vx, vy)` knockback direction, launched light enemies on high-speed ram, and tuned `COLLISION_ENERGY_TO_DAMAGE = 0.0000016`.
- [x] Increased `PROJECTILE_AIR_DRAG` to `0.0012` for visible aerodynamic slowdown over distance.
- [x] Removed pre-roll rounding in `firePrimary`/`rollCrit`, routed Volt chain lightning through `EnemyAI.damageEnemy` mitigation + `50%–150%` roll, and added unit tests covering all of the above.

## Completed (v0.14.0)
- [x] Resolved all 9 `XXX` markers in `formulas.md` and synced every constant digit-for-digit with `src/config/constants.lua`.
- [x] Nonlinear `PieceQuality = 15 * (Value / 65)^0.5` matching `Value ~ Power ~ Quality^2`.
- [x] Removed all hard velocity caps (`PROJECTILE_MAX_SPEED`, `MAX_HORIZONTAL_SPEED`, `MAX_FALL_SPEED`), speed/jump floors (`ARMOR_MIN_SPEED_RATIO`, `PLAYER_MIN_JUMP_SPEED`, `massRatio` `1.40`, grapple CD `0.22`), and safe speeds (`COLLISION_SAFE_*`).
- [x] Added pure quadratic projectile drag + `10 px` continuous swept ray/segment anti-tunneling collision (with piercing `hitIds`).
- [x] Replaced discrete rarity tiers (`Common..Legendary`) with continuous unbounded Pareto Power ranking (`GEAR_DROP_TAIL_EXPONENT = 2.0`) and smooth color interpolation.
- [x] Added symmetric `0.5 * rate` pre-shot windup + `0.5 * rate` post-shot recovery attack animation & charge/kickback weapon visuals.
- [x] Fixed recoil across all weapons & alts (Newton's Third Law `pellets * m * v * SCALE`, moved firing before `Physics.step`, `recoilLockTimer` + Strength/crouch bracing) and replaced `blink` teleport with physics dash impulse.
- [x] Added Crouch (`[S]` / `down`: `52 -> 30 px` hitbox, `-34 -> -20 px` shoulder, ceiling clearance, `2.5×` bracing, `p_crouch.png` & `p_crouch_attack.png`, HUD state).
- [x] Deleted stale `physics_body.lua` / `physics_collision.lua`, added mandatory post-prompt doc-sync rule to root & project `AGENTS.md`, and expanded `--test`.

## Next Up / Proposed
- [ ] **Uniform Modular Humanoids (Shared Skeleton + Layered Skins)**: Implement `src/assets/humanoid_rig.lua` + `src/entities/humanoid_renderer.lua` so Player, Raiders, Guardians, and Hub NPCs share 1 articulated 6-bone rig (`backArm`, `backLeg`, `torso`, `head`, `frontLeg`, `frontArm`) with swappable skin/hair/armor/uniform layers (awaiting user sign-off on art direction).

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

## Completed in v0.18.0
- [x] Force-limited mass-scaled grappling hook winch & release jump
- [x] Mass-scaled aerodynamic drag & enemy movement/jump physics
- [x] Symmetric inelastic player knockback & 1.0x Galilean bullet inheritance
- [x] Removed thrusters/tech, melee weapons, and alt/special weapon attacks
- [x] Implemented Gun (ballistic) vs. Laser Gun (0G, higher drag, 50 px/s despawn)
