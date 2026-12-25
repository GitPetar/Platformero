# Changelog

## v0.16.0 — 2026-12-25
### Added & Changed
- **Uncoupled Creature & Weapon Assets → Procedural Bone & IK Rigs (`src/assets/skeleton_rig.lua`, `src/entities/skeleton_renderer.lua`, `src/player/player_renderer.lua`, `src/entities/world_objects_renderer.lua`)**:
  - Replaced creature PNG draws (Player, Hub NPCs, Raiders, Guardians, Stalkers, Drones, Sovereign Architect Boss) with articulated 2-bone IK capsule skeletons, depth-shaded rear limbs, crouch knee-tuck matching `30 px` hitbox, aiming visors, windup charge glow, recoil kickback, and articulated weapon bone segments (all 62 files in `assets/` remain untouched on disk).
- **`2^(1/10)` Gear Levels + `Random(1, 5)` Mass & Energy Draw (`src/config/constants.lua`, `src/items/item_factory.lua`, UI panels)**:
  - Added explicit `level` (`P_item(L) = 2^((L - 1) / 10)`, `StickerValue(L) = BaseSticker * 2^((L - 1) / 5)`) and `[Lv.X]` badges across hotbars, Cargo, Quartermaster, Impound, and loot prompts.
  - Scaled `ArmorMass = ARMOR_SLOT_MASS * Random(1, 5) * P_item^0.25` and `Weapon.energy = WEAPON_BASE_ENERGY_DRAW * P_item^0.25 * Random(1, 5) / FiringRate` (strictly proportional to damage via `DAMAGE_PER_ENERGY = 2.0`).
  - Added `ItemFactory.highestLevelForBudget` and `ItemFactory.makeGearAtMaxBudget` so dropped gear always spawns at the highest affordable level for the budget.
- **Token-Leveled Enemy Scaling & Normalized Power (`src/entities/enemy_spawner.lua`, `src/entities/enemy_ai.lua`)**:
  - Every enemy receives `level = 1 + 5*log2(P)` and randomly distributes `level - 1` `+1` Stat Tokens across `{ vit, str, bat, acc }` (with gearless creatures scaling naked `mass` from `str` and direct damage from `bat`, and all enemies rolling real `acc` crits).
  - Normalized `EnemyPower` to `LEVEL1_POWER_ANCHOR = 25.0` (`EnemyPower == RewardBudget`, literal `1:1`) and added `Lv.X` display tags on enemies & bosses.
- **Unified 5-Step Pareto Loot & Chest Pipeline (`src/config/loot_tables.lua`, `src/items/loot_budget.lua`, `src/entities/loot_and_chests.lua`)**:
  - Shared `settleReward` pipeline for both enemies and planet-power chests: `lootPct` split (`100%` for chests, `0 XP`) → `Uniform(0, 2/AVG_PARETO) * Pareto(alpha = 2.0)` (`AVG = 2.0`, `E = 1.00`) → guaranteed drops (`50%` sticker) → weighted table draws forging max-affordable-level gear → remainder paid as Pixels.
  - Scaled Hub Vendor budget linearly with `threat` (`P_item^2` growth) so distant Hubs stock higher-level gear.

## v0.15.0 — 2026-12-25
### Changed
- **Battery Decoupled from Damage/Velocity (`src/player/player_stats.lua`, `src/player/player_movement.lua`, `src/player/player_combat.lua`, `src/ui/ui_cargo_panel.lua`)**: `Battery (bat)` now strictly multiplies `maxEnergy` (`100`) and `energyRegen` (`28 EN/s`) by `2^(bat/10)`; `player.dmgMult = 1.0`.
- **Strict Energy-Proportional Weapon & Alt-Ability Output (`src/config/constants.lua`, `src/items/item_factory.lua`, `src/player/player_combat.lua`, `src/core/game_state.lua`)**: Added `DAMAGE_PER_ENERGY = 2.0` and `WEAPON_BASE_ENERGY_PER_SEC = BATTERY_BASE_POWER / DAMAGE_PER_ENERGY`. All weapons (ranged & melee) and alt-abilities compute output strictly from `energyCost * DAMAGE_PER_ENERGY` (legacy saved weapons migrate automatically).
- **Visible Projectile Drag (`src/config/constants.lua`)**: Increased `PROJECTILE_AIR_DRAG` from `0.00025` to `0.0012` so shots visibly slow down over distance (`~35%+` speed loss in `0.5s`).
- **Exact 1:1 Momentum Conservation & Enemy Collision Fixes (`src/world/physics.lua`, `src/entities/projectiles.lua`, `src/entities/enemy_ai.lua`, `src/config/constants.lua`)**:
  - Set `RECOIL_MOMENTUM_SCALE = 1.0` so firing obeys exact 1:1 momentum transfer.
  - Added `Physics.resolvePairCollision(bodyA, bodyB, nx, ny, restitution)` so ramming lightweight enemies physically launches them away into walls/floors and skips free enemy contact bites when rammed at high speed.
  - Forwarded actual projectile velocity `(proj.vx, proj.vy)` into `EnemyAI.damageEnemy` instead of hardcoded `(±110, -45)`.
  - Tuned `COLLISION_ENERGY_TO_DAMAGE` from `0.0000012` to `0.0000016` (normal `390 px/s` jump stays `< 5% maxHP` while `420+ px/s` drops/slams deal damage).
- **Damage Roll Hygiene (`src/player/player_combat.lua`, `src/entities/enemy_ai.lua`)**: Kept float precision through `rollCrit` until single final rounding inside `rollPostMitigation`; routed Volt chain lightning through normal `EnemyAI.damageEnemy` mitigation + `50%–150%` roll (non-chaining).

## v0.14.0 — 2026-12-25
### Added & Changed
- **Resolved all `XXX` markers in `formulas.md` & synchronized every constant digit-for-digit**:
  - **Nonlinear Armor Quality (`src/items/item_factory.lua`, `src/config/constants.lua`)**: Replaced linear `value / 4.2` with `PieceQuality = 15 * (Value / 65)^0.5` (`Value ~ Quality^2`), matching weapon DPS/Penetration scaling per pixel spent.
  - **Zero Hard Caps / Floors (`src/config/constants.lua`, `src/world/physics.lua`, `src/player/player_stats.lua`, `src/player/player_movement.lua`)**: Removed `PROJECTILE_MAX_SPEED`, `MAX_HORIZONTAL_SPEED`, `MAX_FALL_SPEED`, `ARMOR_MIN_SPEED_RATIO`, `PLAYER_MIN_JUMP_SPEED`, `massRatio` `1.40` ceiling, `MAX_SUBSTEPS = 6` low cap (now `256` loop safety), and grapple cooldown `0.22` floor (now hyperbolic `cooldown / sqrt(gearScale)`).
  - **Swept Ray/Segment Projectiles & Pure Quadratic Drag (`src/entities/projectiles.lua`)**: Removed `PROJECTILE_LINEAR_DRAG` (single quadratic drag term `PROJECTILE_AIR_DRAG = 0.00025`). Added `10 px` continuous swept segment stepping with `hitIds` deduplication for piercing rounds so arbitrarily fast bullets never tunnel.
  - **Zero Safe Speed + `5% maxHP` Scuff Cushion (`src/world/physics.lua`, `src/entities/world_simulator.lua`, `src/entities/enemy_ai.lua`)**: Removed `COLLISION_SAFE_FALL_SPEED` and `COLLISION_SAFE_WALL_SPEED` (`safeSpeed = 0` everywhere), recalibrated `COLLISION_ENERGY_TO_DAMAGE = 0.0000012` and `COLLISION_MIN_HP_RATIO = 0.05` so normal walk/jump landings are cushioned below `5% maxHP` while deep falls hurt and uncapped knockback roundtrips cleanly into wall-slam energy.
  - **Eliminated Gear Rarity Tiers (`src/config/items_data.lua`, `src/items/item_factory.lua`, UI/renderer callers)**: Replaced discrete `Common..Legendary` tiers with continuous unbounded `Power Rating` drawn from a Pareto heavy tail (`GEAR_DROP_TAIL_EXPONENT = 2.0`, `P(Bonus >= b) = b^-2`) and smooth continuous power-color interpolation (`ItemsData.itemColor`).
  - **Symmetric Firearm Attack Animation (`src/player/player_combat.lua`, `src/player/player_renderer.lua`)**: Added `0.5 * weapon.rate` pre-shot windup (with charge glow & pullback) and `0.5 * weapon.rate` post-shot recovery (with kickback & pitch) so slow heavy weapons cannot snap-fire while keeping sustained `DPS = energyPerShot / rate` invariant.
  - **Newton's Third Law Recoil & Frame-Order Fix (`src/player/player_combat.lua`, `src/entities/world_simulator.lua`, `src/player/player_movement.lua`)**: Replaced hardcoded `WEAPON_RECOIL_IMPULSE` table and magic `* 0.45` Y-damper with symmetric `pellets * projMass * launchSpeed * RECOIL_MOMENTUM_SCALE` across all ranged weapons and alt abilities (including grenades, bursts, and slugs). Moved weapon firing before `Physics.step` and added `recoilLockTimer` (scaled inversely by `sqrt(strMult) * crouchBrace`) so grounded walk motor never erases pistol/rifle kick. Fixed `altId == "blink"` wall-teleportation to use a real physics dash impulse.
  - **Crouch Mechanic (`src/player/player_movement.lua`, `src/assets/sprites.lua`, `src/player/player_renderer.lua`, `src/player/grappling_hook.lua`, `src/ui/ui_planet_hud.lua`)**: Added `[S]` / `down` crouch lowering hitbox `52 -> 30 px` (ducks under chest-height horizontal bolts), lowering shoulder/muzzle/grapple origin `-34 -> -20 px`, enforcing `Physics.hasCeilingClearance` before standing, multiplying ground bracing by `2.5×`, and integrating `p_crouch.png` & `p_crouch_attack.png` (62 total assets).
- **Cleanup & Governance**: Deleted unused `src/world/physics_body.lua` and `src/world/physics_collision.lua`; removed dead `XP_PER_POWER`; documented mandatory post-prompt doc updates (`AGENTS.md`, `Alignment.md`, `Changelog.md`, `TODO.md`, `formulas.md`) in both root and project `AGENTS.md`.

## v0.13.0 — 2026-12-25
### Changed
- **Mass-Scaled Collision Penetration (`src/config/constants.lua`, `src/world/physics.lua`, `src/player/player_combat.lua`, `src/entities/enemy_ai.lua`)**:
  - Added `Constants.COLLISION_PEN_PER_KG = BASE_PENETRATION / PLAYER_MASS` and `Physics.collisionPenetrationFromMass(mass)` so wall/floor/ceiling impacts scale Penetration with the colliding creature's own mass (preventing walls from bypassing high `ArmorQuality` and reproducing the real-world Square-Cube Law), while creature-to-creature rams scale Penetration with the opposing creature's mass.

## v0.12.0 — 2026-12-25
### Changed
- **Energy-Conserving Knockback (`src/world/physics.lua`, `src/entities/enemy_ai.lua`)**: Added `Physics.knockbackSpeedFromEnergy(kbEnergy, targetMass)` so every hit's knockback velocity is derived directly from the remaining inelastic energy $E_{kb} = \frac{M_p}{M_p + M_t} \cdot E$ using `Constants.COLLISION_ENERGY_TO_DAMAGE`. Direct damage ($x \cdot E$) and wall-slam energy ($(1 - e^2) \cdot y \cdot E$) now form a closed, energy-conserving loop.
- **Wall Penetration = Target Total Armor Quality (`src/player/player_combat.lua`, `src/entities/enemy_ai.lua`, `src/config/constants.lua`)**: Replaced `lastKnockPenTimer` with `Constants.COLLISION_WALL_PEN_RATIO = 1.0` so all wall, floor, and ceiling impacts scale Penetration to the target's Total `ArmorQuality` (constant 50% quality share at every tier, plus `BaseMass / TotalMass` cushion), keeping direct and collision mitigation on equal footing.

## v0.11.0 — 2026-12-25
### Changed
- **Decoupled Penetration vs. Armor Quality (`src/player/player_stats.lua`, `src/player/player_combat.lua`, `src/entities/enemy_spawner.lua`, `src/entities/enemy_ai.lua`, `src/items/item_factory.lua`)**:
  - Replaced `Pen / (Pen + ArmorQuality * TotalMass)` with `DamageShare = (Pen / (Pen + ArmorQuality)) * (BaseMass / TotalMass)` so Penetration acts strictly against `ArmorQuality` (mass-independent) and Armor Mass independently provides a clean linear EHP cushion (`TotalMass / BaseMass`).
  - Aligned `Constants.BASE_ARMOR_QUALITY = 20`, `Constants.BASE_PENETRATION = 20`, and `Constants.ARMOR_VALUE_PER_QUALITY = 4.2` (zero magic numbers; pre-v0.11.0 saved armor items migrate seamlessly).
  - Updated Planet HUD, Cargo Panel, and Armor item descriptions to display `Q` (Armor Quality) and effective `MIT%` alongside `MASS` and `SPD%`.
- **Scaling Collision Damage (`src/player/player_combat.lua`, `src/entities/enemy_ai.lua`, `src/entities/world_simulator.lua`)**:
  - Combat knockback impacts (Wall/Ceiling/Floor Slams) now inherit the triggering attacker's `Penetration` (`lastKnockPen`, remembered for `Constants.COLLISION_PEN_MEMORY_SECONDS = 1.5s`), and creature-to-creature rams pass attacker Penetration.
  - Pure environmental falls scale Penetration with target `ArmorQuality` (`Constants.COLLISION_ENV_PEN_RATIO = 1.0`) so fall and collision damage stay relevant at every armor tier while still ignoring sub-1% maxHP scuffs.

## v0.10.0 — 2026-12-25
### Changed
- **Zero-Magic-Number Pacing Constants (`src/config/constants.lua`)**: Centralized `PLAYER_BASE_HP = 100`, `TARGET_HITS_TO_KILL = 3`, `TARGET_HIT_INTERVAL = 1.0`, `DAMAGE_ROLL_MIN = 0.50`, `DAMAGE_ROLL_MAX = 1.50`, `BATTERY_BASE_POWER = 2 * PLAYER_BASE_HP / (TARGET_HITS_TO_KILL * TARGET_HIT_INTERVAL)`, uniform projectile drag (`PROJECTILE_AIR_DRAG`, `PROJECTILE_LINEAR_DRAG`), `HUB_DISTANCE_POWER_SCALE`, and `ENEMY_POWER_VARIANCE_MIN/MAX`.
- **50%–150% Post-Mitigation Damage Roll (`PlayerCombat.rollPostMitigation`)**: Applied uniformly after Penetration/AR mitigation on both player and enemy hits.
- **Equal-Battery Kinetic Projectiles (`src/world/physics.lua`, `src/player/player_combat.lua`, `src/entities/projectiles.lua`)**: All weapons output identical Battery Power (`Energy/sec = Damage / Firing_Speed`) across different fire rates and projectile masses. Ballistic launch speed is derived directly from `v0 = sqrt(2 * E * SCALE / projMass)`, all projectiles share uniform aerodynamic drag, and impact damage is computed from actual relative impact velocity (`0.5 * m * v_impact^2 / SCALE`) while explosives use Battery-derived chemical payload energy.
- **Hub-Distance & Randomized Enemy Power (`src/entities/enemy_spawner.lua`)**: Enemy Power scales with Euclidean distance from Central Hub `(0, 0)` and rolls per-enemy variance (`0.75x–1.30x`), anchored to the 3-hit / 1.0s equal-stat baseline.

## v0.9.0 — 2026-12-24
### Added & Changed
- **Power-Driven Loot Budget (`src/items/loot_budget.lua`)**: Every enemy's reward units (`Power * REWARD_UNITS_PER_POWER`) split by archetype `goldPct` into **Base XP** and **Extra Pixels** (rolled `0%–200%`). Dropped gear, fuel, and stims deduct **50% of their listed sticker value** from the enemy's pixel payout (`pixelsNow = max(0, budget - 0.5 * itemValue)`, zero loot debt). Includes `LootBudget.computeEncounterPower` (`(sum(sqrt(P)))^2`) for multi-enemy packs.
- **100% / 50% / 25% Economy & Budget-Stocked Hub Quartermaster (`src/items/vendor_stock.lua`, `src/ui/ui_depot_panel.lua`)**: Locked 100% vendor buy / 50% loot-budget charge / 25% item & fuel salvage (`ITEM_SALVAGE_RATIO = 0.25`). Replaced blind Hub Depot weapon crates with a persisted, sticker-budgeted **Hub Quartermaster** (`gameState.vendorStocks[hubKey]`) that never rerolls on open and supports paid shipment restocks (`75 px`).
- **Additive Armor Rating Formula Fix (`src/player/player_stats.lua`, `src/items/item_factory.lua`)**: Updated `Total AR = (Naked_AR + Sum(Armor_AR)) * (Naked_Mass + Sum(Armor_Mass))` so armor piece quality (`val / 420`) adds cleanly onto the `0.20` naked baseline instead of overwriting it.
- Expanded `--test` unit tests and noted future roadmap items (elemental RPS, Super Mario–style traversal & combat redesign, Space Pirates, and QoL milestone perks) in `TODO.md` and `Alignment.md`.

## v0.8.0 — 2026-12-24
### Changed
- **Locked Combat, Power & Progression System**:
  - **Symmetric 2×2 Attributes (`2^(1/10)` per level)**: Replaced legacy `cap`/`pwr`/`agi` with **Vitality (`vit`)** (HP), **Strength (`str`)** (Movement & Jump Energy `v = sqrt(2E / TotalMass)` enabling heavier armor), **Battery (`bat`)** (outgoing projectile/melee kinetic energy + suit energy/regen), and **Accuracy (`acc`)** (Crit Rating `CR = 2^(acc / 10) - 1`). Each level-up awards `+1` Stat Point (`1.0718×`, doubling every 10 levels), with XP threshold scaling as `100 * 2^((level - 1) / 5)`. Legacy saves seamlessly migrate `cap/pwr -> bat` and `agi -> str`.
  - **Exact Accuracy Crit Math**: `Crit Chance = CR / (CR + 1)` and `Crit Damage = Damage * (CR + 2)`, yielding an exact algebraic expected damage multiplier of `CR + 1` with golden `"CRIT!"` combat popups.
  - **Armor Rating = `TotalMass * ArmorQuality` & Penetration**: All creatures (player and enemies) have naked baseline `ArmorQuality = 0.20` and baseline `Penetration = 15`. Equipped armor's `ArmorQuality` scales with item value, while weapons/projectiles carry `Penetration` and `projMass`. Pure `%` mitigation uses `DamageShare = Pen / (Pen + TargetAR)` (zero flat soak).
  - **Per-Tile Restitution (`e`) & `(1 - e^2)` Energy Conservation (`src/config/tiles.lua`, `src/world/physics.lua`)**: Assigned realistic material restitution (`DIRT 0.10`, `TURF 0.14`, `ROCK 0.34`, `RUIN 0.38`, `CATWALK 0.44`, `DOOR 0.50`, `METAL 0.52`), combined via geometric mean `e = sqrt(e_body * e_tile)`. Bodies bounce off walls/floors at `-e * v` while `(1 - e^2)` of impact energy converts to damage.
  - **Tile Mass & Unified Kinetic Collision Damage (`src/world/physics.lua`)**: Gave solid wall/floor/ceiling tiles explicit mass (`Constants.TILE_WALL_MASS = 1,000,000 kg`) so `M_wall / (M_body + M_wall) ≈ 1.0`. Added unified collision damage (`Physics.computeImpactDamage`, `Physics.shouldApplyCollisionDamage`) for **ground/fall impacts**, **wall slams**, **ceiling slams**, and **creature-to-creature collisions** (using reduced-mass ratios), mitigated by `Armor Rating` and automatically **ignored if post-mitigation damage is `< 1%` of `maxHP`**.
  - **Inelastic Mass-Ratio Impact Split**: On enemy hit, kinetic energy splits by `M_target / (M_proj + M_target)` into direct Damage and `M_proj / (M_proj + M_target)` into Knockback (fueling **WALL SLAM!**).
  - **Enemy `Power = DPS * EHP` & Linear XP**: Every spawned enemy computes exact `EHP`, `DPS`, `Power = DPS * EHP`, and linear `XP = Power * XP_PER_POWER`.
  - Updated Cargo Panel, Planet Physics Telemetry HUD (`MASS | AR | SPD% | CRIT%`), item tooltips (`DMG | PEN`, `AR (Q:...) | SPD%`), and `--test` unit test suite.

## v0.7.0 — 2026-12-24
### Changed
- **Unified, Bug-Resistant 2D Newtonian Physics Engine (`src/world/physics.lua`)**:
  - Consolidated `physics_body.lua`, `physics_collision.lua`, grappling-hook pendulum math, bouncy grenade collision, and particle bounce loops into **one single unified module** (`src/world/physics.lua`).
  - **Fixed Grapple Cancel Momentum Loss**: Replaced silent rope position teleportation with a pure velocity-space tether & winch constraint solver (`solveTetherConstraint`) inside `Physics.step()`. Reeling upward (`W`) now drives real upward velocity (`vy`), so canceling the grapple mid-pull (`F`) preserves 100% of upward and tangential momentum in a natural ballistic arc.
  - **Defensive Robustness**: Added automatic `NaN`/`Inf`/negative-mass sanitization (`Physics.ensureBody`), `dt` lag-spike clamping (`MAX_STEP_DT = 0.05s`), automatic anti-tunneling sub-stepping for fast bodies, and a unified `contact` result (`onGround`, `landed`, `hitWall`, `hitCeiling`, `touchedHazard`, `impactVx`, `impactVy`) shared by the player, enemies, and loot drops.
  - Removed fragmented `physics_body.lua` and `physics_collision.lua`, updated all callers (`world_simulator`, `grappling_hook`, `player_movement`, `player_combat`, `enemy_ai`, `projectiles`, `loot_and_chests`), and added unit tests for mid-pull grapple cancel momentum preservation and `NaN`/`Inf` resilience.

## v0.6.0 — 2026-12-24
### Changed
- **Exponent `0.5` (Square-Root) Progression Curve**: Replaced linear scaling with `x^0.5` (`PROGRESSION_EXPONENT = 0.5`) across planet threat, rarities (`1.00, 1.41, 1.73, 2.00, 2.24`), player RPG stats, XP thresholds, and enemy scaling.
- **Newtonian Armor Mass Trade-Off & Pure `%` Mitigation**: Split armor into **Light**, **Medium**, and **Heavy** profiles and removed flat damage soak in favor of pure hyperbolic `%` mitigation.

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
