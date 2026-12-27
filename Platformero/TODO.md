# TODO

## Completed (v0.27.1) — Edge-of-Screen / Edge-of-Map Enemy Retaliation & Test Arena Zone 7 Fix
- [x] **Full `1920x1080` AI Sight, Wake & Fire Ranges**: Aligned `AI_CREATURE_DETECT_RANGE`, `GUARD_DETECT_RANGE`, `guardian`/`boss`, `wakeDist`, and fire caps to `Constants.NN_SIGHT_RADIUS` (`~1101.45 px`).
- [x] **Immediate Long-Range Retaliation & World-Aware Wrap**: Updated `notifyDamagedBy`, `acquireTarget`, `CreatureAI.updateAll` (both rule-based & `[F8]` neural), and `ai_perception.lua` wrap calls so enemies shot from any edge or distance immediately wake, turn, advance, and fire back.
- [x] **Test Arena Zone 7 Trap & Weapon-Energy Parity**: Lowered Zone 7 divider curb (`128 px -> 32 px`) with reachable step catwalks and added `weapon.energy <= maxEnergy * 0.90` guard in `enemy_spawner.lua`; verified with regression test `#52i`, `love . --test`, and `love . --smoke-render`.

## Completed (v0.27.0) — Future-Proof Continual-Learning, Ecosystem- & Breeding-Ready Universal Neural Engine
- [x] **116-in / 12-out Schema-Named RMSNorm Residual GRU (`14,372` params, `57,488` bytes)**: Continuous physical morphology/projectile-gravity sensors, pit/hazard/head-overhang/wall-clearable feelers (`[34..38]`), ecological drives (`hunt/survive/forage/social`), multi-entity viewport (primary target, secondary apex threat, conspecific/ally/mate/resource waypoint), and `utility_interact` (`out[11]`).
- [x] **Function-Preserving Cross-Patch Net2Net Migration (`NNEngine.migrateWeights`, `wakeExpandedUnits`)**: Automatic name-based remapping + $\sqrt{H_{\text{old}}/H_{\text{new}}}$ RMSNorm gain scaling across future schema expansions (`v0.27 -> v0.28` verified at `maxAbsDiff = 1.04e-07`, `0` NaNs).
- [x] **Prior-Anchored Continual Learning (`--patch-train=N`) & Two-Phase DAgger + Deterministic-CRN Anti-Pacifist ES**: Exact analytical backprop (`#52e2` FD check), event-boosted multi-drive DAgger (`--distill-epochs=N`), elastic anchor pull, variance-floored updates, online anchor replay, anti-pacifist timeout penalty, deterministic CRN `evaluateCandidate` + 2-seed×8-biome `evaluateValidation`, and non-regressing `valScore` gate.
- [x] **Procedural Hybrid Species, Neuro-Genetic Breeding & Full `[F8]` Campaign Parity**: Added `guardian` & procedural `hybrid` training morphologies, neuron-aligned BLX-α `breedWeights`/`breedGenome`, 8-biome zero-sim-to-real-gap gym (ceiling boundary, weapon-energy legality, brittle-rock door breaching, `noWrap`), live `[F8]` across Raiders/Stalkers/Drones/Guardians/Guards, and deleted 5 stale duplicate files.
- [x] **Trained, Benchmarked & Synced (`ai_brain_v2.bin`)**: Verified across all 8 biomes, unseen `0.35G`/`1.80G`, all 5 morphologies incl. `hybrid`, all 3 ecological drives (`HUNT`/`FLEE`/`FORAGE`), `love . --test`, and `love . --smoke-render`.

## Completed (v0.25.0–v0.25.13) — Neural Lab, Gear/Grapple Randomization, AR Mass Separation, Physics Scaling & Full Creature Symmetry
- [x] **Zero Player Invulnerability, Zero `PLAYER_*` Constants & Magic-Number Sweep (`v0.25.8`)**: Stripped all post-hit Player `invuln`, isolated `hazardCooldown` so spikes never block bullets, unified `Creature:tickTimers(dt)`, and removed artificial `COLLISION_DAMAGE_COOLDOWN` (`v0.25.9`) so every real kinetic impact registers, replaced all `PLAYER_*` / `ENEMY_*_ACCEL` constants with universal `CREATURE_*` / `HUMANOID_*` constants + justified `groundAccelMult` in `creatures.lua`, and hoisted core combat/movement magic numbers into `constants.lua`.
- [x] **Universal Creature Hazard Symmetry & Weighted Inventory (`v0.25.7`)**: Unified full-AABB hazard overlap + canonical `Creature:applyHazardContact` across Player, Enemies (ground/flying/Omega boss), Guards, and Neural Lab fighters; added Guard fall/wall/ceiling collision damage; weighted Health Stims (`0.5 kg` each) and inactive hotbar weapon slots in carried physics mass (zero AR inflation).
- [x] **Mass-Aware Drag, Pack/Tile/Hazard Exponential Scaling & Swap Fix (`v0.25.6`)**: Scaled Jetpack/Glider with `2^(L/10)`, made projectile & point-body drag obey `a = F_drag / mass`, scaled hazards/gravity-tiles/updrafts/tar/mag-rails/brittle-rock/floating-platforms exponentially with planet level, fixed weapon-swap mass recalc bug, extracted shared `Physics.applyGliderAerodynamics`, and added unambiguous item stat aliases.
- [x] **Deep Recurrent Neural AI Lab (`v0.25.0–v0.25.1`)**: Pure LuaJIT FFI GRU network (`48 -> 64 -> 64 GRU -> 9`, `28,489` params) + OpenAI ES trainer (`--train`, `--watch`, `[F8]` live toggle) + Anti-Stuck & Smart Flying Probe overhaul.
- [x] **Gear Stat Randomization & Neural Domain Randomization (`v0.25.2`)**: Fixed `armorQuality` & `penetration` per level; level-scaled + randomized `armor.mass`, `weapon.energy` (divided by `firingRate`), `weapon.projMass`, and `weapon`/`grapple`/`pack` mass; randomized `weapon.firingRate`; paired per-seed Neural Lab gear randomization.
- [x] **AI Recovery Scaling & Grapple Length-vs-Pull Tradeoff (`v0.25.3`)**: AI recovery animation scales with `weapon.rate`; grapple `range` strictly randomized (no level scaling); `pullForce`/`pullSpeed` scale with level divided by length ratio; `swingForce` scales with level (`2^(level/10)`).
- [x] **Strict AR Mass Separation (`v0.25.4`)**: Renamed mass variables unambiguously (`nakedPlusArmorMass`, `nonArmorEquipmentMass`, `backpackMass`, `totalPhysicsMass`); guaranteed weapon/grapple/pack/backpack mass NEVER inflates `AR`.
- [x] **Codebase Audit, Bug Fixes & Speedups (`v0.25.5`)**: Fixed weapon mass double-scaling (`2^(L/5)` -> `2^(L/10)`), fixed AI glider 100× under-powered lift/drag, fixed guard & Neural Lab penetration/crit/recoil/drag bugs, optimized `projectiles.lua`, removed 4 dead root monolith files, and synced `Alignment.md`, `Bugs.md`, `Changelog.md`, and `TODO.md`.

- [x] **Unified Creature Horizontal Motor, Universal Recoil & Raider 1:1 Parity (`v0.25.10`)**: Extracted shared `Physics.applyCreatureHorizontalMotor` (giving AI identical air-slingshot conservation & `recoilLockTimer` sliding), added universal `Creature:applyRecoilImpulse` across Player/Enemies/Omega Boss/Guards/Neural Lab, fixed Guard & NN `PROJECTILE_INHERIT_VELOCITY`, and set Raider `walkSpeedMult = 1.0`.

- [x] **60-FPS Contact-Damage Fix, Piercing Parity & Dead-Import Cleanup (`v0.25.11`)**: Gated melee contact bites to melee creatures with `attackCd` + Charge spending, added `proj.pierce` parity to `checkHitPlayer`, hoisted `RAM_MIN_CLOSING_SPEED`, and removed all 4 unused `require` imports.

- [x] **Zero `ENEMY_*` Constants & Hostile Guard/Enemy Body Collision Parity (`v0.25.12`)**: Dropped `ENEMY_PROJ_MASS`, renamed all `ENEMY_*` / `AI_ENEMY_*` constants to `CREATURE_*` / `AI_CREATURE_*`, and unified hostile body collisions & melee biting across Player and Hub Guards.

- [x] **World-Scale Cache, Exact Platform Bounce Impulse & Hub Collision Parity (`v0.25.13`)**: Cached `Physics.getWorldLevelScale`, optimized `FloatingPlatforms` loops + exact Newton's 3rd Law bounce impulse, removed Player-only Hub collision immunity and magic `/ 360`.

## Completed (v0.25.14–v0.26.8) — Ballistics Calibration, Non-Overhead Cushioning, `creature_ai` Rename & S-Tier Neural Lab
- [x] **Ballistics Calibration & Non-Overhead Collision Cushioning (`v0.25.15–v0.25.16`)**: Calibrated `JOULES_PER_CHARGE = 750000`, `DAMAGE_PER_JOULE = 0.000003`, `BALLISTIC_MASS = 27`, `LASER_MASS = 30`, and drag so ballistic slugs arc ~978 px; cushioned all non-overhead impacts (floors, walls, side rams) via `Creature:getCollisionCushionSpeed()` while keeping overhead ceiling slams and head stomps un-cushioned.
- [x] **Player == Creature Rename & Zero Drift (`v0.26.3`, `v0.26.7`)**: Renamed `enemy_ai.lua` -> `creature_ai.lua` (`CreatureAI.damageCreature`), `LootTables.ENEMY_PROFILES` -> `CREATURE_PROFILES`, and `damageEnemyFn` -> `damageCreatureFn`; verified 0 stale `PLAYER_*`/`ENEMY_*`/`enemy_ai`/`damageEnemy` references across `src/`.
- [x] **1920×1080 Fair Vision, Residual GRU & S-Tier Patch-Proof ML (`v0.26.0–v0.26.8`)**: Upgraded to `72 -> 48 tanh -> 32 GRU + 72->9 Residual Skip -> 9` (`12,225` params, AdamW, paired Box-Muller, O(1) raycast LUT, Multi-Arena L/R-balanced CRN), competence-gated auto-annealing rewards (closest-approach aiming funnel, PBRS hunting >500 px, capped air+ground tiles, effective grapple displacement, adaptive `-400 -> -800` death penalty), 6-arena held-out validation, Stage 3 Hall-of-Fame League Self-Play, fixed Neural Lab `canCrouch` + 2× Charge regen + `[F8]` sight parity, and hoisted all ML magic numbers.

## Open Design / Logic Review Items (Deferred by Request)
- [ ] **Jetpacks Paused**: Decide later whether to keep (and unify fuel pool) or remove Jetpacks.
- [ ] **Loaner Gear Redesign**: Rethink loaner items from scratch later.

## Creature AI Architecture & Roadmap (Shallow Composition + 1 Shared 4-Stage Brain)
Design principles:
- **Composition over deep inheritance**: Keep `Creature -> GearedCreature / GearlessCreature` flat; describe capabilities via **tags** (`humanoid`, `canWalk`, `canJump`, `canFly`, `canCrouch`, `immovable`, `isBoss`) and **components** (`brain`, `weapon`, `grapple`, `pack`, `leashPost`). Keep tiles as flyweight `TileDef` + flat byte grid.
- **One shared brain for all creatures**: `Sensors -> Memory -> Decision Maker -> Virtual Controller (Actuators)`, parameterized by personality weights & capability tags rather than per-species AI scripts.

### AI Chunk 1 (v0.24.0) — Tags, Components, Unified Perception, Ballistic Aim & Terrain Feelers
- [x] Add capability `tags` and `brain` / `leashPost` components across `creature.lua`, `player_stats.lua`, and `enemy_spawner.lua` (enemies & landing-pad guards).
- [x] Create `src/entities/ai_perception.lua`: stepped tile-grid Line-of-Sight (LOS) raycast, unified `Factions.isHostile` target acquisition (`player` + `guards` + `enemies`), 2-iteration Newtonian velocity-lead & gravity-arc ballistic aim solver, physics-derived ground terrain feelers (clearable wall height from `jumpVel^2/(2g)`, hazards, cliffs, catwalks), and 4-way flying obstacle avoidance.
- [x] Create `src/entities/ai_brain.lua`: shared Brain component with archetype personality profiles, short-term target & attacker threat memory, and soft behavioral ally separation (prevents same-faction stacking).
- [x] Wire Chunk 1 into `enemy_ai.lua`, `guard_ai.lua`, and `projectiles.lua` so enemies and guards mutually detect and fight each other, respect LOS, lead shots, navigate walls/hazards/catwalks, and flank without stacking.

### AI Chunk 2 (v0.24.1) — Utility Decision Maker & Tactical State Machine
- [x] Replace ad-hoc chase/patrol branches with scored Utility Goals (`ENGAGE`, `REPOSITION_FOR_LOS`, `INVESTIGATE_LAST_SEEN`, `RECHARGE_COVER`, `HOLD_POST`, `PATROL`) using per-profile weights (`aggression`, `caution`, `preferredRange`, `leashWeight`) and hysteresis (`AI_STATE_SWITCH_BONUS`).
- [x] Make creatures actively investigate `lastSeenX/Y` for `AI_MEMORY_DURATION` when LOS breaks and back off / hold fire while Charge is low (`AI_LOW_CHARGE_RATIO` -> `AI_RECHARGE_RESUME_RATIO`).

### AI Chunk 3 (v0.24.2) — Unified Virtual Controller (Actuators), Crouch & Readable Telegraphs
- [x] Route all AI movement/combat through a single player-equivalent virtual input struct (`src/entities/ai_controller.lua`: `moveDir`, `jump`, `crouch`, `dropThrough`, `aimAngle`, `fire`) so AI obeys 100% of player Newtonian physics.
- [x] Add visible pre-shot attack windup (`AI_WINDUP_SCALE`, `AI_MIN_WINDUP` + muzzle telegraph glint in `world_objects_renderer.lua`) and tactical crouching (bracing heavy recoil & ducking incoming head-level shots) for humanoid Raiders & Guards.

### AI Chunk 4 (v0.24.3) — Gear-Using AI (Grapple, Jetpack, Glider) & Archetype Signatures
- [x] Let pack-equipped humanoids fire Clutch Jetpack bursts to recover from lethal falls/knockback or scale high ledges, deploy Aero Glider lift on hard descents, and let grapple-equipped Guards/Raiders winch-climb anchors/ledges via `actor.tether`.
- [x] Add Stalker coiled ballistic pounce telegraph (`AI_POUNCE_WINDUP`), Probe vertical incoming-shot dodging (`AIController.senseFlyingThreatDodge`), and Boss phase-aware utility scaling.

### AI Chunk 5 (v0.24.4) — Platform Navigation Graph (Vertical Hunting)
- [x] Pre-bake lightweight platform nodes + jump/drop/drop_through/grapple links per planet chunk (`src/world/nav_graph.lua`) and integrate bounded A* vertical routing into `AIController.followNavPath`, `enemy_ai.lua`, and `guard_ai.lua` so creatures hunt across Giant Trees, Floating Platforms, and caverns.


## Completed (v0.23.0) — Fun, Physics Tiles, Grapple Overhaul & Verticality
### Phase 1: Tile Class Registry & New Physics Tiles
- [x] Refactor `src/config/tiles.lua` into structured `TileDef` classes (`SolidTile`, `PlatformTile`, `BackgroundTile`, `FieldTile`) preserving full backward compatibility (`Tiles.ID`, `Tiles.IS_SOLID`, `Tiles.RESTITUTION`).
- [x] Add new physics tiles: `BOUNCY_WALL` (`e = 1.0`), `ICE` (low friction), `GRAPPLE_BG` (hookable background), `GRAV_PULL_BG` & `GRAV_PUSH_BG`, `GRAV_PULL_WALL` & `GRAV_PUSH_WALL`, `UPDRAFT` (thermal wind vent), `BRITTLE_ROCK` (energy-fracture breakable rock), `MAG_RAIL` (tangential accelerator), `TAR` (viscous brake pad), `TREE_TRUNK` (hookable giant tree trunk).
- [x] Add procedural pixel-art atlas slots (`128..139`) in `src/assets/tile_atlas.lua` and rendering in `src/world/world_renderer.lua`.
- [x] Wire tile friction, gravity push/pull fields, updraft wind, tar drag, mag-rail boost, and kinetic brittle-rock shattering into `src/world/physics.lua`, `src/player/player_movement.lua`, and `src/entities/projectiles.lua`.

### Phase 2: Grapple Overhaul, Active Jump-Bounce, Wall-Kick & Leg-Damped Stomp
- [x] Overhaul `src/player/grappling_hook.lua`: hold `[F]` / Middle Mouse to extend, release to start retraction; latch solid walls on impact; latch platforms & `GRAPPLE_BG`/`TREE_TRUNK` on retraction; support two-body enemy grapple tether.
- [x] Add Hold-Jump Active Bounce in `src/world/physics.lua`: holding Jump on floor/catwalk bounce injects exact Jump Work ($W_{\text{jump}} = \frac{1}{2} m v_{\text{jump}}^2$) into upward rebound KE ($v_y' = -\sqrt{(e v)^2 + v_{\text{jump}}^2}$).
- [x] Add Wall-Kick in `src/player/player_movement.lua`: jumping off a wall in mid-air injects Jump Work along wall normal + upward.
- [x] Fix Leg-Damped Enemy Stomping in `src/entities/enemy_ai.lua`: downward feet-first stomp applies `safeLand` to player (legs absorb impact) while enemy takes full `safeSpeed = 0` damage; holding Jump on stomp vaults player upward and drives enemy down by Newton's 3rd Law.

### Phase 3: Vertical World, Real-Physics Floating Platforms, Jetpacks, Gliders & UI
- [x] Create `src/world/floating_platforms.lua`: real-physics rigid-body floating platforms (`mass`, spring-buoyancy $F = k(y_0 - y) - c v_y$, Newton's 3rd Law landing weight, jump-off recoil, projectile momentum transfer) and render in `world_objects_renderer.lua`.
- [x] Add `pack` equipment slot (`Jetpack` burning Ship Jump Fuel LY for real upward thrust $F/m$; `Glider` with real 2D aerodynamic lift & induced drag $F_{\text{lift}} \propto C_L v^2$, synergizing with `UPDRAFT` vents) across `items_data.lua`, `item_factory.lua`, `inventory.lua`, `game_state.lua`, `ui_cargo_panel.lua`, `ui_depot_panel.lua`, `ui_planet_hud.lua`, `player_movement.lua`, `player_renderer.lua`.
- [x] Upgrade `src/world/planet_generator.lua`: Giant Trees (`TREE_TRUNK` + branching canopy + treetop chests), Floating Isles with real-physics Floating Platforms, Updraft Vents, Bouncy Wall shafts, Ice patches, Gravity Push/Pull anomalies, Brittle Rock secret pockets, Mag-Rails, Tar crash pads, and `GRAPPLE_BG` anchor rails.
- [x] Add scrollable unlimited Backpack in `src/ui/ui_cargo_panel.lua` + `main.lua` (`wheelmoved` + Prev/Next buttons).
- [x] Add comprehensive unit tests in `src/game/smoke_and_tests.lua` covering every single new feature, run full verification (`0` syntax errors, `0` global writes, `ALL TESTS PASSED!`), update all docs, and package `Platformero_Build_v0.23.0.zip`.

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
- [ ] Planet-specific gravity modifiers (`gravityOverride` directly supported by unified `Physics.step()`).
- [ ] Destructible physics crates & explosive barrels in planet caverns and vaults.
- [ ] Optional grapple hook upgradeable winch perks (pulling lightweight enemies or loot canisters using the same `body.tether` constraint!).

## Completed in v0.18.0
- [x] Force-limited mass-scaled grappling hook winch & release jump
- [x] Mass-scaled aerodynamic drag & enemy movement/jump physics
- [x] Symmetric inelastic player knockback & 1.0x Galilean bullet inheritance
- [x] Removed thrusters/tech, melee weapons, and alt/special weapon attacks
- [x] Implemented Gun (ballistic) vs. Laser Gun (0G, higher drag, 50 px/s despawn)
