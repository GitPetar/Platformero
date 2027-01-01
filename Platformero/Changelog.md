## v0.32.0 — Composable Weapon Component Engine, Automatic Tradeoffs & Runtime Combos
- **Created `src/config/weapon_components.lua` (mirrors `creature_components.lua`)**:
  - Added 12 orthogonal components across 3 exclusive slots (`delivery`: `projectile` | `beam`, `trigger`: `cyclic` | `warmup_continuous`, `payload`: `kinetic_impact` | `explosive`) plus 6 stackable modifiers (`zero_g`, `bounce`, `fuse`, `thruster`, `homing`, `sticky`).
  - Build-time validation enforces circular-`extends` detection, unknown component/field rejection, `*Mult` multiplier-only numeric overrides, exclusive slots, `requires` dependencies (`homing` → `thruster`, `fuse`/`sticky` → `explosive`), and `conflicts` (`beam + bounce`, `sticky + homing`, etc.).
  - Regular `gun` is the exact `1.0×` baseline; every utility component stacks explicit tradeoffs (`weaponMassMult`, `rateMult`, `windupDelta`, `dragMult`, `projMassMult`, `propellantTax`, `guidanceTax`, `bulkDelta`, `blastRadiusMult`).
- **Refactored All 8 Existing Weapons & Pipeline (`items_data.lua`, `item_factory.lua`, `game_state.lua`)**:
  - Converted `ItemsData.RANGED_TYPES` to `WeaponComponents.resolveAll(ItemsData.RAW_RANGED_TYPES)` preserving exact 1:1 stats across all 8 archetypes (`gun`, `plasma`, `laser_beam`, `ricochet`, `grenade`, `rocket`, `homing`, `mine`) while exposing `ItemsData.RANGED_BY_SUB` and `WeaponComponents.createVariant`.
  - Updated `ItemFactory.makeWeapon` to accept string `sub` OR resolved variant tables, apply `tradeoffMassMult`, run orthogonal component roll blocks, attach `.components`/`.weaponTags`/component physics fields, and emit component-tag tooltips for custom combos.
  - Updated `GameState.normalizeLoaded` to backfill `.components`, `.weaponTags`, windup/recovery fractions, `tradeoffMassMult`, `launchEnergyShare`, and explosive flags while preserving saved randomized rolls.
- **Component-Driven Combat, Projectiles, Rendering & AI Parity (`player_combat.lua`, `projectiles.lua`, `world_objects_renderer.lua`, `ai_controller.lua`, `nn_trainer.lua`, `nn_sensors.lua`, `nn_component_sensors.lua`)**:
  - Replaced mutually exclusive `if sub == ... elseif ...` ladders in `PlayerCombat.fireWeaponForCreature` and `NNTrainer.fireArenaShot` with additive per-component projectile assembly so arbitrary combos inherit `bounce + homing + thruster`, `kinetic_impact + thruster`, or `bounce + rocket` seamlessly.
  - Fixed thruster heading in `projectiles.lua` and `nn_trainer.lua` (`not proj.bouncesAllSolids`) so **Bouncing Rockets** accelerate along their reflected velocity after bouncing off walls, and wired per-projectile `gyroLiftRatio`.
  - Refactored `world_objects_renderer.lua` projectile drawing into composable layers (thruster exhaust plume, body/nose cone, bounce rim overlay, Mach shock chevron) so custom combos look distinct automatically.
  - Replaced hardcoded `sub` checks in `AIController.solveWeaponAim`, `NNSensors`, `NNComponentSensors`, and `NNTrainer` with component queries + flat-field mock fallbacks.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.32.0`; added `#64` (`runV320WeaponComponentTests`) verifying all 8 resolved weapons, `gun` `1.0×` baseline, 7 build-time validation guards, stacked mass/rate/windup/tax tradeoffs, and 3 live end-to-end runtime combos (*Homing Ricochet Disk*, *Supersonic Kinetic Rail-Dart*, *Bouncing Sniper Rocket*).
  - Verified: `lovec.exe --test` (`ALL TESTS PASSED!`, exit `0`), `lovec.exe --smoke-render` (`SMOKE RENDER OK`, exit `0`), `ASSETS=62`, `BAD_CONSTS=0`, `GRAV_RUN=0`, `ai_brain_v2.bin` SHA-256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`).

## v0.31.5 — Crouch-Jump Fix, Grapple Jump-Retract Fix & Accelerating Sniper Rocket Launcher
- **Fixed Crouch-Jump Ceiling-Slam Self-Damage (`src/player/player_movement.lua`)**:
  - Blocked jumping and wall-kicking while `player.crouching == true`, matching `AIController.executeGround` parity so pressing `Space` inside a 1-tile crouch duct never slams the player's head into the ceiling for self-damage. `S + Space` catwalk drop-through continues working identically.
- **Fixed Grappling Hook Vanishing on `*JUMP` (`src/player/grappling_hook.lua`, `src/entities/ai_controller.lua`)**:
  - Extended `GrapplingHook.beginRetract(player, assets, giveJumpBoost)` to deliver the exact `GRAPPLE_RELEASE_JUMP_FACTOR` upward vault boost when jumping off a latched hook and visibly retract the hook smoothly back to shoulder (`forceRetract = true`, `reelingHook = true`, `grapple.state = "retracting"`).
  - Updated latched `*JUMP`, dead-target, and snap-range detach paths to call `beginRetract` instead of `release`. Added matching `beginAIGrappleRetract` in `ai_controller.lua` for AI jump-release and wall-top vaults.
- **Reworked Rocket Launcher (`sub = "rocket"`) into Accelerating Sniper Missiles (`constants.lua`, `formulas.lua`, `items_data.lua`, `item_factory.lua`, `game_state.lua`, `player_combat.lua`, `projectiles.lua`, `world_objects_renderer.lua`, `ai_controller.lua`, `nn_trainer.lua`, `nn_sensors.lua`, `nn_component_sensors.lua`)**:
  - Explicitly broke Newtonian drag/deceleration on sniper rockets (user-approved exception): `0G`, `drag = 0`, `spread = 0.008 rad`, `ROCKET_BASE_RATE = 1.50 s`, sluggish `ROCKET_LAUNCH_ENERGY_SHARE = 0.04` (`~301 px/s`), sustained `ROCKET_BASE_THRUST_ACCEL = 1600 px/s²` (`3.5 s` burn), `ROCKET_BASE_RADIUS = 118 px`.
  - Added pure speed-scaling warhead & blast formulas (`Formulas.rocketSpeedDamageScale`, `Formulas.rocketBlastRadiusScale`): weak dud close (`0.23×` / `16.4 HP` @ `50 px`), overtakes Gun around `500 px`, supersonic Mach sniper long-range (`1.26×` / `92.2 HP` @ `750 px`, `1.56×` / `113.5 HP` @ `1,000 px`, `2.10×` / `152.8 HP` @ `1,500 px`, capped `2.80×`).
  - Decoupled **Homing Launcher (`sub = "homing"`)** via `HOMING_LAUNCH_ENERGY_SHARE = 0.32` (keeps gravity + drag + tracking intact).
  - Added speed-scaled dual-layer exhaust plume, rocket nose cone, glowing spark trail, and cyan-white **Mach shock chevron** once `speed >= ROCKET_SPEED_REF (1350 px/s)`; updated AI lead solver (`solveWeaponAim` & `nn_trainer.lua`) to use exact accelerating travel time; mirrored `accelRocket` detonation scaling inside `detonateArenaBlast`.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.31.5`; added `#63` (`runV315FixesAndSniperRocketTests`) verifying crouch-jump zero self-damage + `S+Space` drop-through, grapple `*JUMP` retract-until-stow, sniper rocket `0G` zero-drag acceleration (`v0 < 450` → `v1 = 1906 px/s`), `> 3×` supersonic snipe vs close-range dud damage, expanding blast radius, and Homing decoupling.
  - Verified: `lovec.exe --test` (`ALL TESTS PASSED!`, exit `0`), `lovec.exe --smoke-render` (`SMOKE RENDER OK`, exit `0`), `ASSETS=62`, `BAD_CONSTS=0`, `GRAV_RUN=0`, `ai_brain_v2.bin` SHA-256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`).

## v0.31.4 — Beam Laser (`laser_beam`) Warm-Up Charge-Burst Rework & Plasma Revert
- **Reverted Plasma Blaster (`sub = "plasma"`) to Quick-Fire `1.0 s` 0G Bolt (`constants.lua`, `items_data.lua`, `item_factory.lua`, `game_state.lua`, `player_combat.lua`, `world_objects_renderer.lua`, `sounds.lua`)**:
  - Restored `LASER_DRAG_COEFF = 0.00084`, `rate = 1.0`, symmetric `0.50/0.50` windup/recovery, bolt radius `3.5 / 5.0`, `muzzleFlash = 0.08`, crisp `sfx.laser`, and standard bolt/rig/muzzle visuals so **Beam Laser** is the signature warm-up burst weapon.
  - Preserved the genuine shared fixes: Raider/Guardian/Guard `windupFrac` & `time` rendering parity and `NNComponentSensors.encodeCombatRanged` `inp[8..9]` fixes.
- **Reworked Beam Laser (`sub = "laser_beam"`) — Full Efficiency + Big Pre-Ignition Warm-Up Telegraph (`constants.lua`, `items_data.lua`, `item_factory.lua`, `game_state.lua`)**:
  - Removed the flat 50% damage nerf (`LASER_BEAM_EFFICIENCY = 0.50 -> 1.0`), steep divergence nerf (`LASER_BEAM_ATTENUATION = 0.0049 -> 0.0014`, Gun range parity), and cold-start spool penalty (`LASER_BEAM_SPOOL_TIME = 0`, `LASER_BEAM_SPOOL_MIN = 1.0`).
  - Added `LASER_BEAM_WINDUP = 1.25 s` pre-ignition telegraph, `LASER_BEAM_CHARGE_MULT = 1.8` (`60.0 C/s` Lv.0 / `64.3 C/s` Lv.1 high-charge burst while ignited), and `LASER_BEAM_RESTART_CHARGE_RATIO = 0.25`. Tooltips now display `WU 1.2s` / `WU 1.3s` (`string.format("WU %.1fs", beamWindup)`).
- **Shared Warm-Up State Machine, Targeting Sightline & Full-Parity AI (`player_combat.lua`, `world_simulator.lua`, `creature_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`, `nn_component_trainer.lua`)**:
  - Extracted `raycastBeamLine` in `player_combat.lua`; `updateContinuousBeam` now runs a zero-Charge / zero-damage `1.25 s` warm-up phase (`activeBeam.charging = true`, `windupTimer > 0`), cancels cleanly via `clearContinuousBeam` on release/LOS loss, and ignites immediately at full 100% power (`muzzleFlash = 0.14`, 10 ignition sparks, `sfx.beam_ignite`) until released or overheated.
  - Removed `windupTimer = 0` clobbering on continuous weapons across `world_simulator.lua`, `creature_ai.lua`, `guard_ai.lua`, and `nn_trainer.lua`; mirrored warm-up state in `stepArenaBeam` and added dim-sightline rendering in both Watch Labs.
- **Moved Big "Before" Animation & Audio to Beam Laser (`skeleton_rig.lua`, `skeleton_renderer.lua`, `world_objects_renderer.lua`, `sounds.lua`, `asset_loader.lua`)**:
  - Deep torso brace lean, `7.8×` arm pull-back, capacitor tremor, superheated core rails, 2 contracting rings, 4 swirling filaments, growing 3-layer emitter orb, peak flash star (`w > 0.72`), and ignition discharge ring now trigger strictly on `laser_beam`.
  - Upgraded `drawActiveBeam` with a pulsing laser targeting sightline + shrinking lock reticle while `beam.charging == true`, and a thicker blazing 3-layer beam when ignited; renamed `sfx.plasma_charge` → `sfx.beam_charge` and added `sfx.beam_ignite` (`SFX_MIN_INTERVAL`: `0.25` / `0.20`).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.31.4`; reverted `#42` & `#23b` to Plasma `1.0 s` / `0.00084` drag; updated `#55(2)`, `#56`, and `#58(1)` for the `1.25 s` Beam warm-up; replaced `#62` with `runV314BeamLaserReworkTests` (Plasma revert, Beam `1.0` eff / `1.8×` burst / `0.0014` atten, warm-up → cancel → ignite → burn with 0 recoil/KB, `normalizeLoaded`, tooltip, `NNComponentSensors` `inp[8..9]`, and `SkeletonRig` brace parity).
  - Verified: `lovec.exe --test` (`ALL TESTS PASSED!`, exit `0`), `lovec.exe --smoke-render` (`SMOKE RENDER OK`, exit `0`), `ASSETS=62`, `BAD_CONSTS=0`, `GRAV_RUN=0`, `ai_brain_v2.bin` SHA-256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`).

## v0.31.3 — Plasma Gun Charge-Burst Rework & Big "Before" Warm-Up Animation
- **Eliminated Artificial Range Nerf; Rebalanced via High-Commitment Charge Burst (`src/config/constants.lua`, `src/config/items_data.lua`, `src/items/item_factory.lua`, `src/core/game_state.lua`)**:
  - Lowered `LASER_DRAG_COEFF` from `0.00084` → `0.0005` (exact parity with `BALLISTIC_DRAG_COEFF`, removing the `-18.5% / -33.5% / -45.9%` damage loss at `300 / 600 / 900 px`).
  - Added `PLASMA_BASE_RATE = 1.8`, `PLASMA_WINDUP_FRACTION = 0.80`, and `PLASMA_RECOVERY_FRACTION = 0.20` — packs `1.8×` Charge & Kinetic Energy (`60.0 C` / `45.0 MJ` at Lv.0; `64.3 C` / `144.7` raw at Lv.1) into each `0G` bolt while conserving exact baseline raw DPS (`75.0 /s`).
  - Persisted `windupFraction` / `recoveryFraction` on weapons in `ItemFactory.makeWeapon` & `GameState.normalizeLoaded`; updated Plasma item descriptions to display warm-up time (`WU 1.4s`).
- **Player & AI Windup/Recovery Symmetry + Component Sensor Fix (`src/player/player_combat.lua`, `src/entities/ai_controller.lua`, `src/ai/nn_component_sensors.lua`)**:
  - Updated `PlayerCombat.beginPrimaryAttack`, `PlayerCombat.firePrimary`, and `AIController.updateWeaponWindup` to honor per-weapon `windupFraction` / `recoveryFraction` (`Player == Creature` symmetry; mock bots with `weapon == nil` keep `AI_WINDUP_SCALE = 0.45`).
  - Fixed `NNComponentSensors.encodeCombatRanged` to detect `0G` Plasma on `inp[9]` (`-1.0`) and encode true `actor.windupTimer / actor.windupTotal` progress on `inp[8]` (previously checked non-existent `wpn.windup`).
- **Big "Before" Warm-Up Animation, Audio & Chunkier Plasma Bolt (`src/assets/skeleton_rig.lua`, `src/entities/skeleton_renderer.lua`, `src/entities/world_objects_renderer.lua`, `src/assets/sounds.lua`, `src/assets/asset_loader.lua`)**:
  - **Pose (`SkeletonRig.solveHumanoid`)**: Plasma warm-up applies rearward torso brace lean, deeper arm pull-back (`7.8×` vs `4.2×`), and progressive high-frequency capacitor tremor (`windupFrac²`).
  - **Muzzle Charge FX (`SkeletonRenderer.drawWeaponBones`)**: Superheated glowing core rails, two contracting energy-gathering rings, 4 swirling converging energy filaments with white tip sparks, growing 3-layer plasma orb, critical-charge 4-point peak flash star (`w > 0.72`), and enlarged discharge ring + flare (`0.14 s` flash).
  - **Enemy/Guard Parity & Bolts (`WorldObjectsRenderer`)**: Passed `windupFrac` & `time` into Raider/Guardian/Guard `drawHumanoid` calls (eliminating duplicate fallback glint on humanoids); bumped energy bolt radius (`5.5` / `7.0` crit), added 8 discharge spark particles, longer tail (`46 px`), and 4-layer glowing plasma orb.
  - **Audio (`Sounds`, `AssetLoader`)**: Added envelope support to `makeSynthSound`, synthesized rising dual-harmonic `sfx.plasma_charge` (`0.68 s`, throttled `0.25 s`), and upgraded `sfx.laser` (`0.16 s` punchy discharge).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.31.3`; updated `#42` (`PLASMA_BASE_RATE`), `#22` (per-weapon `windupFraction`/`recoveryFraction` on legacy `"laser"` alias), `#23b` (ballistic-parity drag & `120 px/s` despawn check), and `#44` (`160` ticks = `3.20 s` so Guards rolling Plasma finish warm-up).
  - Added `#62` (`runV313PlasmaReworkTests`) covering charge-burst conservation, Player `80%/20%` split, AI symmetry, `normalizeLoaded` + `WU 1.4s` tooltip + `NNComponentSensors` `inp[8..9]`, and `SkeletonRig` deep brace pull-back.
  - Verified: `lovec.exe --test` (`ALL TESTS PASSED!`, exit `0`), `lovec.exe --smoke-render` (`SMOKE RENDER OK`, exit `0`), `62` assets intact, `0` `PLAYER_*`/`ENEMY_*`, `0` runtime `gravityOverride = 0`, `ai_brain_v2.bin` SHA-256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`).

## v0.31.2 (Docs) — `WorldGen.md` Procedural Generation & Living Economy Blueprint
- **Locked Architecture Spec (`WorldGen.md`, zero runtime `.lua` changes)**:
  - Codified 5 expandability rules (semantic indirection, pure registry auto-discovery, isolated seed sub-streams, immutable gen vs. sparse deltas, unified planet/instance contract).
  - Defined the 4-layer causal pipeline: Layer 0 `PlanetProfile` (Pareto planet sizes, handcrafted overrides, density→gravity, `resourceWealth`, `civTier`, 2–5 Voronoi factions), Layer 1 stratified auto-matching `Biomes` & gravity-aware spacing, Layer 2 Starbound-style ASCII connector grammar solver + semantic faction/biome palettes emitting `SettlementSpec`, and Layer 3 active-bubble `1 Hz` real-time economy (with lazy catch-up) + deferred ecosystem/evolution spatial hooks.
  - Added copy-ready pure-Lua schemas (`PlanetProfile`, `BiomeDef`, `FactionDef`, `GrammarPart`, `SettlementSpec`, `EconomicNode`) and a 4-milestone roadmap synced into `AGENTS.md`, `Alignment.md`, and `TODO.md`.

## v0.31.2 — Full 86-File Code Sweep & Modular Campaign `[F8]` Fixes
- **Fixed Campaign `[F8]` Bundle-Only Dispatch (`src/ai/nn_trainer.lua`, `src/entities/creature_ai.lua`, `src/entities/guard_ai.lua`, `main.lua`)**:
  - Added `NNTrainer.hasCampaignPolicy()` and replaced `NNTrainer.campaignWeights` gates in `creature_ai.lua` and `guard_ai.lua` so `v3` modular brains run even when legacy `ai_brain_v2.bin` is absent.
  - Updated `[F8]` toast in `main.lua` to report `MODULAR v3 (5 Brains, Phase X, Cycles Y)` when `campaignBundle` is active.
- **Fixed Shared Stalker Pounce & Neural Bomber Fuse (`src/ai/nn_trainer.lua`, `src/entities/creature_ai.lua`, `src/ai/nn_component_trainer.lua`)**:
  - Extracted shared `NNTrainer.stepNeuralStalkerPounce(actor, cmd, dt)` and called it in `stepActorWithNN`, `resolveCampaignStep` (`campaignBundle` branch — previously set `pounceWindup` without ticking/launching), `runJointEpisode`, and `newWatchLab`.
  - Passed `neuralArmFlag = enemy.nnComposite and (cmd.fire == true) or nil` into `tickBomberFuse` so neural Bomber Probes genuinely own their proximity fuse timing in campaign play.
- **Fixed `spawnComponentFighter` Stats, Double-Counted Ally Blast Damage & Watch Lab (`src/ai/nn_component_trainer.lua`)**:
  - Switched `spawnComponentFighter` to `NNTrainer.ArenaSim.randomStatTokens(level, rng)` (replacing wrong `{ hp, mass, charge, speed, damage }` keys with real `{ vit, str, bat, acc }`), initialized `fighter.animTime = 0`, removed duplicate manual `allyDamageDealt` tracking (`detonateArenaBlast` already counts it) & dead `prevDet`/`prevAllyHp2` lines, and wired `Constants.NN_COMP_DAGGER_EPOCHS`/`PHASE1_GENS`/`PHASE2_GENS` defaults.
  - Upgraded `newWatchLab` with a fixed `NN_SIM_DT` accumulator, viewport-clamped `spawnB` (`260..680 px`), shared Stalker pounce, active laser beam rendering, and pulsing Bomber fuse rings.
- **Constants Cleanup & Propellant Formula Parity (`src/config/constants.lua`, `src/items/item_factory.lua`, `src/ai/nn_component_bundle.lua`, `src/ai/nn_component_sensors.lua`)**:
  - Updated `NN_COMP_DAGGER_EPOCHS = 30`, `NN_COMP_PHASE1_GENS = 20`, `NN_COMP_PHASE2_GENS = 20`; removed 5 dead constants (`WORLD_HALF_WIDTH_PIXELS`, `GRAPPLE_SUBSTEPS`, `GRAPPLE_RETRACT_SUBSTEP_PX`, `NN_GRAPPLE_AIM_X`, `NN_GRAPPLE_AIM_Y`).
  - Wired `Constants.ROCKET_BASE_PROPELLANT_SHARE`, `Constants.HOMING_BASE_PROPELLANT_SHARE`, and `Constants.NN_INTENT_BUS_SIZE`.
- **Tests & Full Static Audit (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.31.2` and added `#61h` verifying `hasCampaignPolicy()` bundle-only, `randomStatTokens`, `stepNeuralStalkerPounce` windup+launch, and `CreatureAI.updateAll` `v3` dispatch.
  - Verified: `unusedReq=0`, `unusedFn=0`, `unreqMod=0`, `unusedConst=2` (intentional `WALK_WORK_BASE`, `NET_SNAPSHOT_HZ`), `badConsts=0`, `assets=62`, `--test` `ALL TESTS PASSED!`, `--smoke-render` `SMOKE RENDER OK`, `ai_brain_v2.bin` SHA-256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`).

## v0.31.1 — Modular Component-Brain AI Architecture & 3-Phase Training Environment
- **Component-Bound Brain Auto-Resolution (`src/config/creature_components.lua`, `src/config/creatures.lua`, `src/config/constants.lua`)**:
  - Added structural `brainId`, `rewardProfile` (`"standard" | "guard" | "bomber"`), and `brainOverrides` schema fields (100% compliant with `*Mult` guard) and auto-derived `def.brains = { loco, combat, rewardProfile }` for every creature and runtime `createVariant`.
  - Setting `movement.jumpSpeedMult = 0` now cleanly disables `tags.canJump` and sets `jumpVel = 0`.
  - Tagged `guard` with `rewardProfile = "guard"` and `bomber_probe` with `rewardProfile = "bomber"`.
- **5 Modular Component Brains & 4-Float Intent Bus (`src/ai/nn_engine.lua`, `src/ai/nn_sensors.lua`, `src/ai/nn_component_sensors.lua`, `src/ai/nn_component_bundle.lua`)**:
  - Generalized `NNEngine` (`newWeightsForLayout`, `cloneWeights`, `newESOptimizer`, `breedWeights`) for arbitrary layouts while preserving legacy monolith behavior.
  - Built 5 compact RMSNorm-GRU + Skip brains in one versioned bundle (`ai_components_v3.bin`, `24,590` float32 params = `98,360` bytes; each creature evaluates only 2 brains at runtime): `loco_walk` (`90->32->GRU24->8`), `loco_fly` (`74->28->GRU20->4`), `combat_ranged` (`52->28->GRU20->8`), `combat_melee` (`40->20->GRU16->7`), and `combat_bomber` (`44->20->GRU16->7`).
  - Added Combat → Locomotion 4-float Intent Bus (`want_range`, `want_brace`, `want_strafe`, `combat_urgency`), zero-sensor-shift `goal_dx/dy/dist/los` alignment, per-component Net2Net migration, and bit-exact `assertFrozenUnchanged`.
- **3-Phase Modular Training Gym, Campaign `[F8]` Integration & Watch Lab (`src/ai/nn_component_trainer.lua`, `src/ai/nn_trainer.lua`, `main.lua`)**:
  - **Phase 1 (Isolated Locomotion)**: 4-drill `A -> B` curriculum (Obstacle, Live Turret Fire, Moving Ring + Synthetic Intent Bus, Fall/Fuel Recovery) across 8 biomes, `0.50G..1.55G`, randomized `*Mult` (`0.65x..1.40x`), and 10% `jumpSpeedMult = 0` variants; real DAgger warm-start (`beta 0.9 -> 0.0`) + CRN OpenAI ES.
  - **Phase 2 (Isolated Combat)**: Paired with frozen Phase-1 locomotion across all 8 weapons, Guard+Ally escort, Melee duels, and Bomber+Ally clusters, with true ballistic-energy speed/gravity parity, viewport-range spawns, dense shaping, and fixed `opt.mean` validation.
  - **Phase 3 (Joint Alternating-Freeze Co-Evolution)**: 3 cycles × 8 gens per half-round (`sigmas 0.020 -> 0.014 -> 0.008`, 12-ep CRN eval), strictly asserting `FROZEN maxDelta=0.000000` on every half-round with prior-anchor pull and 15% Phase-1 `A -> B` retention.
  - Added CLI flags (`--train-components`, `--fresh-components`, `--train-loco=N`, `--train-combat=N`, `--train-joint=N`, `--eval-components`, `--watch-components`). `[F8]` / `--neural` now prefers `ai_components_v3.bin` and falls back to `ai_brain_v2.bin`.
- **Measured Clean Training Results (`--train-components --fresh-components`, `171.4s`)**:
  - `loco_walk`: `BEFORE +81.7 (arr=38%)` → `BEST +130.8 (arr=50%, surv=88%)`; Phase 3 joint climbed `-15.8 → +17.0 → +37.5 → +57.2` while preserving `A->B +130.4`.
  - `loco_fly`: `BEFORE +13.9 (arr=0%, dmg=14%)` → `DAGGER +160.0 (arr=25%, dmg=0%)` → `BEST +212.1 (arr=50%, surv=100%, dmg=0%)` (peak `63%` arr); Phase 3 preserved exact `A->B +212.1`.
  - `combat_ranged`: `BEFORE +18.6 (dmg=12%, win=13%)` → `PHASE 2 BEST +196.9 (dmg=32%, win=13%, allySafe=100%)`; Phase 3 climbed `+47.3 → +63.2 → +86.0` (all `FROZEN maxDelta=0.000000`).
  - `combat_melee` / `combat_bomber`: eliminated flatlines (ES peaks `+81.9` / `+294.3`), `allySafe=100%`, non-regressing guard held clean baselines.
  - **Zero-Shot Unseen Variants (`0` extra training)**: `flying_raider` (`win=33%`), `heavy_stalker` (`win=17%`), `fast_guard` (`fit=+158.3, win=33%`), `crawler_raider` (`win=33%`).
- **Fixes & Tests (`src/game/smoke_and_tests.lua`)**:
  - Fixed pre-existing `#54` Physics Policy Guard (`guard` role added, `7 == 7` inspected) and `#60` Proving Grounds Stage 3 bounce (`240` ticks) + Stage 6 updraft/glider steering inside column.
  - Added `#61` (`runV311ComponentAITests`) covering component brain resolution, zero-shot variant remapping, finite sensor/Intent Bus bounds, scratch save/load round-trip, Phase 1 reward ordering, Phase 3 strict `0.000000` freeze isolation, and `[F8]` campaign step parity.
  - Verified: `--eval-components` `EXIT=0`, `--test` `ALL TESTS PASSED!`, `--smoke-render` `SMOKE RENDER OK`, `62` assets intact, `0` `PLAYER_*`/`ENEMY_*`, `0` runtime `gravityOverride = 0`, `ai_brain_v2.bin` SHA-256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`).

## v0.31.0 — Composable Creature Components & Multi-Level Bucket System
- **Composable Component Engine (`src/config/creature_components.lua`, `src/config/constants.lua`)**:
  - Added canonical component schemas (`body`, `movement` with `mode = "walk" | "fly"`, `equipment`, `natural_attack`, `explosive_core`, `post_regeneration`, `ai_profile`, `boss_aura`).
  - Supports multi-level bucket inheritance (`extends`), component removal (`remove = { ... }`), multiplier-only numeric overrides (`*Mult`), and `CreatureComponents.createVariant(baseDef, spec)` for runtime variants.
  - Build-time startup validation catches circular inheritance, unknown components/fields, flat numeric overrides, and mutually exclusive slot conflicts (`equipment` vs `natural_attack`), while auto-deriving capability `tags` (`canWalk`, `canJump`, `canFly`, `canCrouch`, `isBoss`, etc.).
- **Bucket-Based Creature Registry (`src/config/creatures.lua`, `src/entities/creature.lua`, `src/player/player_stats.lua`, `src/entities/enemy_spawner.lua`, `src/entities/guard_ai.lua`)**:
  - `guard` now inherits the entire `humanoid` bucket and adds `post_regeneration` (heals 8% maxHP/sec with green particles when standing on its designated `leashPost` after 4s out of combat).
  - `bomber_probe` inherits `drone` + adds `explosive_core`; `guardian` inherits `humanoid` + adds `boss_aura`; `boss` inherits `guardian` (`humanoid -> guardian -> boss`).
  - `Creature:hasComponent(name)`, `Creature:getComponent(name)`, and `CreatureComponents.tick(self, dt)` run uniformly for every creature.

## v0.30.7 — Multi-Platform Hold-Down Descent & Canonical Humanoid Unification
- **Continuous Multi-Platform Drop-Through (`src/entities/world_simulator.lua`)**:
  - Holding `Down` while airborne (or during `dropTimer`) now keeps `dropThroughPlatforms = true` across every one-way Catwalk, Stair, and Floating Platform below until `Down` is released or solid ground is reached, while holding `Down` alone on a platform still crouches.
- **Canonical `Humanoid` Species (`src/config/creatures.lua`, `src/player/player_stats.lua`, `src/entities/enemy_spawner.lua`, `src/config/loot_tables.lua`, `src/entities/ai_brain.lua`, `src/entities/skeleton_renderer.lua`, `src/entities/world_objects_renderer.lua`, `src/ai/nn_trainer.lua`, world generators)**:
  - Replaced `"raider"` in `Creatures.LIST` with canonical `id = "humanoid"` (`displayName = "Humanoid"`). Player (`PlayerStats.newPlayer`), Security Guards (`EnemySpawner.spawnSingleGuard`), and hostile Humanoids (`EnemySpawner.populatePlanet`) all instantiate from the exact same `Creatures.get("humanoid")` definition, differing only in AI/controller and faction.
- **Grapple Swing Jump Momentum Audit (`src/player/grappling_hook.lua`, `src/world/physics.lua`)**:
  - Verified that jumping from a latched, taut grappling hook preserves 100% of horizontal swing velocity (`vx`), preserves upward swing velocity (`vy < 0`) while adding the `0.92 * jumpVel` vault boost, and conserves above-walk-speed slingshot momentum in mid-air.

## v0.30.6 — Complete Tutorial Redesign: 7-Stage Playable Prologue ("Proving Grounds")
- **Separated Tutorial from Sandbox (`src/ui/ui_screens.lua`, `src/game/session.lua`)**:
  - Brand-new **`Play Tutorial: Proving Grounds`** button launches a handcrafted, linear, gradual 7-stage prologue (`Session:enterTutorialMission`) with zero dev portals, zero QA zone signs, zero ASCII `[x]` checklist boxes, and zero debug warp buttons.
  - **`Physics Sandbox & Shooting Range`** (`TestArenaGenerator`) stays cleanly separate with zero nag checklists so free-play testing and existing tests (`#42`, `#52i`, `#56(3)`, `#58`) remain intact.
- **Gradual 7-Stage Progression With Real Gates & Rewards (`src/world/tutorial_mission_generator.lua`, `src/game/tutorial.lua`, `src/game/interactions.lua`, `src/world/hub_mechanics.lua`, `src/entities/world_simulator.lua`, `src/world/world_renderer.lua`, `src/entities/world_objects_renderer.lua`)**:
  1. **Crash Site (`x = 18..46`)**: Unarmed & unarmored beside a smoking crashed Escape Pod; jump ledge, 1-tile (`32 px`) crawl-duct (`[S]`), Catwalk bridge over Supply Hollow (`[S+SPACE]`). Claim **Kinetic Pistol** (`+60 px`) → opens **Bulkhead Door 1**.
  2. **Firing Tunnel (`x = 46..72`)**: Target Post (recoil / crouch-brace / `[Hold RMB]` look) + `BRITTLE_ROCK` barrier (1-shot Pistol breach) → drops glowing **`+55 XP` Orb**.
  3. **Kinetic Courtyard (`x = 72..105`)**: `BOUNCY_WALL` super-bounce ledge → `MAG_RAIL` → `ICE` → `BRITTLE_ROCK` → `TAR` pad. Claim **Longline Grapple** (`+50 XP`) → opens **Bulkhead Door 2**.
  4. **Overgrown Cliff & Canopy (`x = 105..138`)**: 5-tile climbable wall with animated 3-step grapple arc + overhead `GRAPPLE_BG` anchors + Giant Tree + forgiving `BOUNCY_WALL` safety floor. Claim **Armory Cache** (Slot 2 **Plasma Blaster**, **Medium Armor**, **2 Stims**, `+80 px`, guaranteed `+1 Stat Point`).
  5. **Suit Calibration & Arsenal Bay (`x = 138..162`)**: Equip Armor, spend `+1 Stat Point`, and swap weapon (`[2]`) — plus optional **8-Weapon Arsenal Rack** & Armored Target Dummy — to automatically open **Bulkhead Door 3** → claim **Aero Glider Wing**.
  6. **Sky Spire (`x = 162..192`)**: Thermal `UPDRAFT` shaft + 3 **Floating Platforms** + `GRAV_PULL_BG` anomaly → claim **Jetpack** (`+25 LY` Ship Fuel, Glider stored in Cargo).
  7. **Frontier Outpost (`x = 192..236`)**: Allied Landing Guard + 4 `Lv.-2` (`Lv.0`) hostiles (Stalker, Raider, Probe, Bomber Probe). Clear Outpost → opens **Bulkhead Door 4** → Boss Vault Chest + **Orbital Extraction Portal** (`+150 px` & `+1` stim Graduate Bonus on new campaign; checkpoint respawns keep all gear).
- **UI & Visual Language (`src/ui/ui_style.lua`, `src/game/tutorial.lua`, `src/ui/ui_planet_hud.lua`, `src/ui/ui_screens.lua`, `main.lua`)**:
  - Added `UIStyle` (lazy-cached font ladder `tiny..hero`, frosted glass panels, beveled keycaps, progress dots), proximity-faded diegetic world keycaps, animated Stage 4 grapple arc, single top-center frosted-glass stage pill, cinematic stage title fades, minimal 4-step Campaign Wayfinder, crashed Escape Pod visual, glowing reward pedestals, and animated sliding Bulkhead Doors outside Hub.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Updated banner to `v0.30.6`, rewrote `#60` (`runV306Tests`) to verify a **full Stage 1 → 7 Proving Grounds playthrough** (crouch-duct clearance, 1-shot brittle breach, all 5 reward pedestals, all 4 Bulkhead Doors, checkpoint respawn, Graduate Bonus), save roll preservation, clean Sandbox, and Campaign Wayfinder `1 -> 4 -> 0`.
  - Extended `--smoke-render` to render Proving Grounds frames directly.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `ai_brain_v2.bin` SHA256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `0` `PLAYER_*`/`ENEMY_*`; `0` `gravityOverride = 0`.

## v0.30.5 — Code Sweep, Playability Bugfixes & Interactive First-Time Tutorial / Onboarding
- **Code Sweep & Playability Bugfixes**:
  - **Save-Reload Gear Roll Preservation (`src/items/item_factory.lua`, `src/core/game_state.lua`)**: Added `projMassRoll` persistence on weapons and updated `GameState.normalizeLoaded` so `armor.weightRoll`, `gun`/`plasma` `drawRoll` & `projMassRoll`, and `LASER_BEAM_EFFICIENCY` (`0.50`) survive save/reload without wiping randomized rolls or doubling Beam Laser tooltip DPS.
  - **Weapon Rack Active-Slot Fix (`src/game/interactions.lua`, `src/ui/ui_planet_hud.lua`)**: `Interactions.cycleTestArenaWeapon` and its HUD prompt now target `player.activeSlot` instead of stale `state.activeWeaponSlot or 2` and set `session._arenaRackUsed = true`.
  - **Wrong Controls, Stale "Reclamation" Copy & Sandbox Save Protection (`main.lua`, `src/ui/ui_planet_hud.lua`, `src/ui/ui_cargo_panel.lua`, `src/ui/ui_star_map.lua`, `src/world/hub_generator.lua`, `src/world/test_arena_generator.lua`, `src/entities/world_objects_renderer.lua`, `src/ui/ui_screens.lua`)**: Fixed HUD hint bar (`[LMB] Shoot  [Hold RMB] Look  [F1] Help`), dynamic 3-button grapple status badge, dynamic Hub terminal/Cargo `[key]` labels, Zone 1 sign (`[S] Crouch  [S+SPACE] Drop Catwalk`), removed stale `"Reclamation"` UI/sign labels (`"HOSPITAL & HUB BANK"`, `"Hospital & Hub Bank Station"`), replaced hardcoded `34` camera/player offsets in `main.lua` with `Constants.HUMANOID_STANDING_SHOULDER_Y`, disabled Save (`F5` & Pause) inside Tutorial Playground so sandbox gear never overwrites real saves, and cleaned stale comments in `constants.lua`, `items_data.lua`, `creature_ai.lua`, and `player_combat.lua`.
- **Interactive First-Time Tutorial & Onboarding (`src/game/tutorial.lua`, `src/game/session.lua`, `src/ui/ui_screens.lua`, `src/ui/ui_star_map.lua`, `main.lua`)**:
  - **Title Screen Onboarding**: Brand-new players (no save) see **`Play Tutorial (Boot Camp — Recommended)`** first; returning players see `Continue Saved Game` / `Start New Campaign` / `Tutorial & Shooting Range`.
  - **6-Step Interactive Boot Camp (Tutorial Playground)**: Tracks Move/Jump/Drop -> Shoot & Feel Recoil -> 8-Weapon Arsenal (`[E]` Rack or swap) -> 3-Button Grapple Climb (`Wall A`) -> Physics Toys (Bouncy super-bounce or Brittle Rock shatter) -> Live Combat Yard (with 1-click `Warp to Combat ->`), rewarding each step with chimes/banners and ending in a **`LAUNCH NEW CAMPAIGN ->`** / **`CONTINUE CAMPAIGN ->`** graduation card (`Session:launchCampaignFromTutorial`).
  - **5-Step Campaign First-Run Guide (`state.campaignGuideStep = 1..5 -> 0`)**: Guides new campaign players from Hub Nav Console -> Warp to `[STARTER] Verdant Prime` (pulsing `START HERE` ring + 1-click sidebar selector) -> Beam Down -> Hunt/Loot/Cargo `[TAB]` -> Extract/Unlock 2nd Portal. Veteran saves (`level > 1` or `>1` visited node) default to `0`.
  - **Visual Guidance & `[F1]` Quick-Controls Help Card**: Added world objective diamond beacons, off-screen edge distance arrows, non-overlapping top-right Mission Card (`Hide` button), Star Map/Bridge guide banner, and toggleable `[F1]`/`? [F1]` Quick Controls & Physics Guide modal.
- **Doc De-Bloating & Tests (`formulas.md`, `TODO.md`, `src/game/smoke_and_tests.lua`)**:
  - Rewrote `formulas.md` into a single concise, contradiction-free `v0.30.5` source of truth (removing stale `v0.16/v0.17/v0.18` legacy tables) and removed obsolete duplicate `Uniform Modular Humanoids` entry from `TODO.md`.
  - Bumped test banner to `v0.30.5` and added `#60` (`runV305Tests`) verifying save roll preservation, `LASER_BEAM_EFFICIENCY`, Weapon Rack `player.activeSlot`, Boot Camp Steps `1 -> 7` + dismiss, Campaign Guide Steps `1 -> 5 -> 0`, and veteran save default.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `ai_brain_v2.bin` SHA256 unchanged (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `0` `PLAYER_*`/`ENEMY_*`; `0` `gravityOverride = 0`; `0` stale `Reclamation` strings.

## v0.30.4 — 3v3 Battlefield Weapon Balance, Friendly Warhead Protection, Stabilized Rockets/Homing & Squad Training
- **Root Battlefield Physics Fixes (`src/entities/projectiles.lua`, `src/player/player_combat.lua`, `src/ai/nn_trainer.lua`, `src/entities/ai_controller.lua`, `src/entities/creature_ai.lua`, `src/entities/guard_ai.lua`)**:
  - **Friendly-Safe Warhead Interception**: Replaced owner-only check with `Factions.canDamage(proj, other)` (plus owner shooting own armed mine) across `projectiles.lua`, `player_combat.lua`, and `nn_trainer.lua`, stopping teammates from detonating each other's freshly launched rockets in squads.
  - **Gyro-Stabilized Rocket & Homing Flight**: Stored `stabilized`/`thrustDirX`/`thrustDirY` on rockets & homing missiles; applied `ROCKET_GYRO_LIFT_RATIO = 0.65` fin lift while burning fuel (eliminating Frame-1 nose-dives into the floor) and proportional lateral homing steering capped by `turnAccel * dt`.
  - **Flying Mine Direct-Hit Detonation**: Allowed unplanted flying mines (`detonateOnCreature = true`) to detonate on direct hostile impact while misses still stick to solid terrain as proximity traps.
  - **AI Foreground Wall-Clearance Check**: Extended `AIController.isWeaponUnsafeClose(actor, dist, world, muzzleX, muzzleY, aimAngle)` to scan 4 steps along `aimAngle` inside `0.95 * blastRadius` for rockets/homing, stopping wall-clip self-blasts across `creature_ai.lua`, `guard_ai.lua`, and `nn_trainer.lua`.
- **4-Pass Empirical 3v3 Battlefield Balance Calibration (`src/config/constants.lua`, `src/config/items_data.lua`, `src/items/item_factory.lua`)**:
  - Tuned: `RICOCHET` (`mass 24→38`, `drag 0.0004→0.00095`, `rate 0.90→1.05`, `restitution 0.90→0.80` / `0.70+bounceRoll*0.03`), `LASER_BEAM` (`eff 0.65→0.50`, `atten 0.0042→0.0049`), `LASER_DRAG_COEFF` (`0.0012→0.00084`), `BLAST_DAMAGE_SHARE` (`0.65→0.72`), `ROCKET` (`launchShare 0.08→0.32`, `propellant 0.15→0.10`, `thrust 1950→2600`, `R 120→140`, `rate 1.50→1.12`), `HOMING` (`propellant 0.30→0.18`, `thrust 1650→1950`, `turnAccel 1350→2400`, `arm 0.15→0.08`, `lockRange 760→880`, `cosMin 0.35→0.15`, `R 96→114`, `rate 1.60→1.35`), and `MINE` (`mass 44→34`, `arm 0.80→0.50`, `trigger 48→56`, `R 116→120`, `rate 1.20→1.12`). Baseline `gun` (`27 kg`, `drag 0.0005`, `rate 1.0`) kept unchanged.
  - **672-Battle Mirrored 3v3 Squad Tournament Results (6 Biomes, 18 s — `ScoreWR` BEFORE → AFTER Pass 4)**:
    - **Classic Tactical AI**: `ricochet` `83.9% → 47.6%`, `laser_beam` `70.2% → 63.1%`, `gun` `64.9% → 47.0%`, `plasma` `46.4% → 45.2%`, `grenade` `44.0% → 48.2%`, `mine` `44.0% → 52.4%`, `homing` `29.8% → 56.5%`, `rocket` `16.7% → 39.9%` (`DecisiveWR 40.6%`).
    - **Trained Neural AI [F8]**: `ricochet` `83.3% → 60.7%`, `gun` `64.3% → 53.0%`, `plasma` `61.9% → 61.3%`, `laser_beam` `60.7% → 39.3%`, `grenade` `47.0% → 54.2%`, `mine` `33.9% → 42.9%`, `homing` `25.6% → 50.6%`, `rocket` `23.2% → 38.1%`.
- **3v3 Squad Battlefields in Neural Training (`src/ai/nn_trainer.lua`)**:
  - Extended `buildArenaScenario` / `evaluateCandidate` with `allowSquads` (enabled in `runGeneration` and `runDistillation`), turning `~33%` of standard episodes (`seed % 3 == 0`) into 3v3 mixed-morphology squad battlefields.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.30.4`, updated `#55(5)` (actual hostile `eClose` bullet instead of party ally), `#58(1)` (`eff <= 0.65`), `#23b` (quadratic drag tick cap for `LASER_DRAG_COEFF = 0.00084`), and added `#59` verifying friendly warhead protection, gyro-stabilized rockets, flying mine direct-hit, muzzle wall-clearance check, `ricochet` tradeoff vs `gun`, and `allowSquads` 3v3 training.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). SHA256 preserved bit-for-bit (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `0` `PLAYER_*`/`ENEMY_*` constants; `0` `gravityOverride = 0`.

## v0.30.3 — Upgraded Tutorial Playground (Respawnable Enemies + Shooting Targets), Beam Laser Rebalance & Audio Overhaul
- **Beam Laser Rebalance & Zero 60 Hz Popup/Audio Spam (`src/config/constants.lua`, `src/items/item_factory.lua`, `src/player/player_combat.lua`, `src/entities/creature_ai.lua`, `src/entities/guard_ai.lua`, `src/entities/world_simulator.lua`, `src/ai/nn_trainer.lua`)**:
  - Nerfed `laser_beam` from OP #1 (`82.0% @ 100 px / 64.5% @ 250 px / 47.6% @ 500 px`, `0.00 s` windup, `projMass = 0` bypassing knockback split, 0%-Charge infinite trickle-fire) to balanced precision hitscan (`45.8% / 31.7% / 21.0%` spooled): `LASER_BEAM_EFFICIENCY = 0.65`, `LASER_BEAM_ATTENUATION = 0.0042 /px`, `0.30 s` thermal spool-up (`50% -> 100%`), and `20%` Charge overheat lockout after draining. Tooltip DPS reflects real `0.65` optical efficiency.
  - Extracted `PlayerCombat.clearContinuousBeam`, switched continuous beam hits to silent/deterministic per-frame burns (`forcedRoll = 1.0`, `noPopup`, `noShake`, `silent`) that emit ONE aggregated floating number, spark burst, and soft `"beam"` / `"target_hit"` cue per `LASER_BEAM_TICK_INTERVAL` (`0.12 s`) or kill. Mirrored efficiency, spool-up, and overheat lockout in `nn_trainer.lua:stepArenaBeam`.
- **Audio Volume Attenuation, New SFX & Rate-Limit Throttling (`src/config/constants.lua`, `src/assets/sounds.lua`, `src/assets/asset_loader.lua`)**:
  - Lowered `MUSIC_VOLUME` (`0.22 → 0.16`), added `SFX_VOLUME = 0.35`, dropped raw synth amplitude (`0.25 → 0.18 * gain`), softened `hit`/`explosion`/`shoot`, and added missing/new SFX: `laser`, `beam`, `target_hit`, `warp`, and `death`.
  - Added `SFX_MIN_INTERVAL` throttling (`hit = 0.06 s`, `beam = 0.11 s`, `explosion = 0.08 s`, `target_hit = 0.05 s`) in `AssetLoader.playSound(assets, name, volumeMult)` eliminating 60 Hz white-noise buzzsaw restarts.
- **Upgraded 9-Zone Tutorial Playground, Respawnable Enemies & Live DPS Shooting Targets (`src/world/test_arena_generator.lua`, `src/entities/enemy_spawner.lua`, `src/entities/creature_ai.lua`, `src/entities/loot_and_chests.lua`, `src/entities/projectiles.lua`, `src/entities/explosions.lua`, `src/game/interactions.lua`, `src/entities/world_objects_renderer.lua`, `src/ui/ui_planet_hud.lua`)**:
  - Expanded `ARENA_RIGHT_X` (`193 → 252`) keeping Zones 1–7 coordinates intact. Added quick-warp portals (`Spawn <-> Range`), Zone 3 bank-shot target behind a 3-tile half-wall, Zone 4 auto-restoring `BRITTLE_ROCK` (`8.0 s`), Zone 6 gravity-curve target, and Zone 8 expanded yard with **5 respawnable `Lv.2` enemies** (`4.0 s` auto-respawn) plus `[E]` **Respawn Console** & **Summon Friendly Guard Console** (capped at 2 via shared `EnemySpawner.spawnSingleGuard`).
  - Built **Zone 9: Ballistics & Live DPS Shooting Range** with overhead `BOUNCY_WALL` strip, Weapon Rack, Respawn Console, and 6 target stations (`100 px`, `250 px`, Armored `[Lv.6]`, `570 px` pedestal, moving patrol rail, and 3-target AoE cluster).
  - Added `EnemySpawner.spawnTargetDummy` (Newtonian `gravityScale = 1.0`, `jumpVel = 0`, spring-post recoil wobble or rail patrol, live `LAST X | DPS Y` readout, `4.0 s` idle auto-repair, `2.5 s` zero-loot auto-respawn).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.30.3`, updated `#52i` curb check to exclude `isTargetDummy`, and added `#58` covering Beam Laser nerf/spool/overheat/popup throttling, audio attenuation & rate limiting, Zone 9 layout/warps/consoles, target dummy live DPS/patrol/auto-repair/zero-loot respawn, Zone 8 enemy auto-respawn, `BRITTLE_ROCK` restore, and Guard console cap.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). SHA256 of `ai_brain_v2.bin` preserved bit-for-bit (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `0` `PLAYER_*`/`ENEMY_*` constants; `0` `gravityOverride = 0`.

## v0.30.2 — Code Sweep, Guard Ally-Defense & Kamikaze Probe Role-Specialized AI Training
- **Code Sweep & Deduplication (`main.lua`, `src/entities/creature_ai.lua`, `src/entities/guard_ai.lua`, `src/ai/nn_trainer.lua`, `src/game/smoke_and_tests.lua`)**:
  - Removed unused `require` imports: `NNEngine` from `creature_ai.lua`, and `Factions`/`Formulas`/`CreatureMod`/`NNEngine` from `guard_ai.lua`.
  - Extracted shared `NNTrainer.resolveCampaignStep(ctx, actor, player, target, hasLOS, dx, dy, dist, dt)` replacing duplicated `[F8]` neural fallback blocks across `creature_ai.lua` (`updateFlyingEnemy`, `updateGroundEnemy`) and `guard_ai.lua`.
  - Fixed missing `world` argument in `nn_trainer.lua` (`AIPerception.solveAimAngle(..., world)`), updated stale `6 Morphs` banner to `8 Morphs incl. Guard, Bomber & Hybrid`, and fixed stale `main.lua` comment (`3-tier ship fuel bay` → `unified LY ship fuel bay`).
  - Wrapped `smoke_and_tests.lua` `#52f..#57` in `pcall` so `ai_brain_v2.bin` and `ai_brain_v2_meta.lua` are always restored bit-for-bit even if an assertion fails.
  - Static sweep across all 78 `.lua` files verified: `0` `PLAYER_*`/`ENEMY_*` constants, `0` `gravityOverride = 0`, `0` `.invuln` outside tests, and `0` unused local functions.
- **Role-Specialized AI Priorities (`src/config/constants.lua`, `src/ai/nn_sensors.lua`, `src/entities/ai_controller.lua`, `src/entities/creature_ai.lua`, `src/entities/guard_ai.lua`, `src/ai/nn_trainer.lua`)**:
  - **Guards (`Allies Alive > Stay Alive > Kill Enemies`)**: Added `NN_GUARD_REWARD_*` and `GUARD_ALLY_PROTECT_RANGE` / `GUARD_SELF_PRESERVE_HP_RATIO` constants. `NNSensors` now scans `ctx.players` (`threat2` / `nearAlly`) and checks visible same-faction allies ahead of `leashPost` (Guards focus lowest-`hpRatio` ally with role-specific ecological drives). Added `AIController.findEndangeredAlly` so classic Guards intercept threats and bodyguard between ally and attacker, retreating only at `<= 40% HP` when allies are safe. Multi-unit arenas train Guards with exact lexicographic rewards (`ally_alive + self_alive + kill > ally_alive + self_dead + kill > ally_dead + self_alive + kill`).
  - **Kamikaze Probes (`Max Enemy Dmg, Min Ally Dmg`)**: Added `NN_BOMBER_REWARD_*` and `BOMBER_CLUSTER_LINK_MULT` / `BOMBER_ALLY_AVOID_MULT` / `BOMBER_ALLY_HOLD_FUSE_MULT` constants. Added `AIController.computeBomberDiveGoal` (enemy cluster centroid diving + lateral ally-avoidance bias + hold-fuse flag). Voluntary proximity arming holds back when a same-faction ally is inside blast range on a single target and Bomber `hp >= 35% maxHP` (death detonation still always fires). Training grants zero death penalty on productive detonations while penalizing friendly fire and wasted deaths.
  - Extended `nn_trainer.lua` with `"guard"` morphology (`registerArenaFighter`, `buildArenaScenario`, `stepArenaExtraUnits`), `allyDamageDealt`/`allyKills`/`enemyKills` blast tracking, `focusTarget` multi-unit Guard DAgger supervision, and `VAL_SUITE` role assignments (`cryo_mag_rink` runs `guard`, `vertical_shaft` runs `bomber_probe`).
- **Role-Specialized AI Training (`ai_brain_v2.bin` / `ai_brain_v2_meta.lua`)**:
  - **Phase 1 DAgger (`love . --distill-epochs=45`, `39 s`)**: Loss `5.6057 → 0.8185` (`0.8206` at epoch 45); aim error `0.92 → 0.01`, fire error `0.77 → 0.11`; OOD validation `-182.2` (`0%` dmg, `0%` win) → best saved **`+47.1`** (`32%` dmg, `19%` win) at epoch `35/45` (`SKY ISLES:+391(74%)`, `GRAV LAB:+350(74%)`, `RICOCHET:+68(50%)`, `ICE/MAG [Guard]:-23(10%)` up from `-786`).
  - **Phase 2 Anchored ES (`love . --patch-train=20`, `38 s`)**: Step A 6-epoch anchored DAgger warm-in peaked at `valFit=+55.0 | valDmg=35% | valWin=19%` (`01/06`) and `ICE/MAG [Guard]:+372(46%)` (`06/06`, `loss=0.7458`, `aim=0.01,0.02`, `fir=0.08`); Step B ES reached `best=+530.1` (`dmg=31%`, `win=24%`, gen 14) and `OOD VAL 0015 valFit=+48.2`. Non-regressing gate kept best checkpoint (`gen = 20`, `stage = 2`, `valFit = +29.0`, `valDmg = 32%`, `valWin = 19%`, `score = +156.5`, `58,384` bytes).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.30.2`; updated `#56(1)` for full-HP ally-safe fuse hold AND critically-wounded (`25% HP`) arm/detonate/chain-reaction; added `#57` covering `NNSensors` `ctx.players`/`threat2`/`nearAlly` priority over `leashPost`, `resolveCampaignStep`, Guard lexicographic rewards + `findEndangeredAlly` + teacher finiteness, Kamikaze Probe reward ordering + zero death penalty + `computeBomberDiveGoal`, and static check on `guard_ai.lua` removed imports.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). SHA256 of `ai_brain_v2.bin` identical before & after (`6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact.

## v0.30.1 — Weapons & Explosives Pass 2: Bomber Probe, Full AI 8-Weapon Parity, Tutorial Weapon Racks & Updated AI Training Regime
- **Living Bomb Creature (`src/config/creatures.lua`, `src/config/loot_tables.lua`, `src/entities/ai_brain.lua`, `src/entities/explosions.lua`, `src/entities/creature_ai.lua`, `src/entities/world_objects_renderer.lua`)**:
  - Added `bomber_probe` (`Bomber Probe`) on the 100% Newtonian Probe chassis (`gravityScale = 1.0`, fixed `FLY_FUEL_MAX = 10.0`, `jumpSpeedMult = 0`, zero cushioning, `hpMult = 0.65`, `massMult = 0.65`, `walkSpeedMult = 1.05`). Dives aggressively toward hostiles, arms a `0.45 s` glowing proximity fuse within `64 px`, and detonates via `Explosions.detonate` on expiry or death (`damageAll = true`, `sourceEntity` / `_detonated` guards preventing double detonation or self-recursion).
  - Updated `world_objects_renderer.lua` with crimson-amber pulsing warning halo/blast-radius telegraph, thrust-tilted rotor visuals, enemy rolled weapon silhouettes, and continuous laser beam rendering for enemies & guards.
- **Full `Player == Creature` 8-Weapon AI Parity (`src/player/player_combat.lua`, `src/entities/ai_controller.lua`, `src/entities/enemy_spawner.lua`, `src/entities/creature_ai.lua`, `src/entities/guard_ai.lua`)**:
  - Generalized `PlayerCombat.updateContinuousBeam` for Players, Raiders, and Guards (with fallback `ctx.localPlayer` check and lazy `CreatureAI.damageCreature`), and extracted shared `PlayerCombat.fireWeaponForCreature` so all 7 discrete archetypes behave identically across Players, Raiders, and Guards.
  - Added `AIController.isWeaponUnsafeClose` (`1.15 * blastRadius` / `0.9 * triggerRadius` min safe distance) and `AIController.solveWeaponAim` (instant 0-lead beam, thrust-boosted rocket/homing, ballistic arc); Raiders and Guards now roll all 8 weapon archetypes, bypass the `0.90 * maxEnergy` cap for continuous beams, and retreat instead of suiciding point-blank with explosives.
- **Tutorial Playground Weapon Racks & Bomber Probe (`src/world/test_arena_generator.lua`, `src/game/interactions.lua`, `src/game/session.lua`)**:
  - Added `[E]` Weapon Test Racks (spawn & Zone 8) cycling deterministically through all 8 weapon archetypes with instant equip (`swapTimer = 0`) and added a `bomber_probe` spawn in Zone 8 with updated tutorial plaques.
- **Updated Neural AI Training Regime (`src/config/constants.lua`, `src/ai/nn_sensors.lua`, `src/ai/nn_trainer.lua`)**:
  - Expanded `nn_sensors.lua` from `116` → `120` named inputs (`14,596` params, `58,384` bytes; exact Net2Net migration from `116`-in preserved `< 1e-5`), appending `self_fly_fuel`, `self_weapon_blast`, `self_weapon_mode`, and `target_explosive_threat`, fixing `projMass == 0` for `laser_beam` and truthful `1.0G` flying gravity (`inp[24]`).
  - Upgraded `nn_trainer.lua` (`spawnArenaFighter`, `detonateArenaBlast`, `stepArenaBeam`, `fireArenaShot`, `stepArenaProjectiles`, `stepArenaActorWeapons`, `stepSparringBot`, `queryTeacherAction`, `drawWatchLab`) to train across all 8 weapon archetypes, continuous beams, sticky mines, homing missiles, rockets, grenades, ricochets, Newtonian Probe low-fuel descent/refueling, and `bomber_probe` (blast self-damage never inflates `damageDealt`).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.30.1`, updated `#52` (`120`-in / `14,596` params / `136`-in Net2Net) and `#231` guard affordability check for continuous beams, and added `#56` covering `bomber_probe` invariants/fuse/death/chain-blast/no-double-detonate, Raider/Guard 8-weapon rolling + continuous beam + safe retreat, Tutorial Playground racks + `bomber_probe`, `120`-in `NNSensors` + `116 -> 120` Net2Net migration, `NNTrainer` self-damage hygiene + teacher fuel/safe-dist checks + 1 fast DAgger distillation epoch (`0.44 s`).
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact. Note: first test run hit line 1380 before restore, replacing the previous 1-gen dummy `ai_brain_v2.bin` (`116`-in, `valFit=-999`) with the new 1-gen `120`-in checkpoint; subsequent passing run restored cleanly.

## v0.30.0 — Weapons & Explosives Pass 1: Physical Blast Engine, Continuous Beam Laser & 8-Weapon Arsenal
- **Physical Blast Wave Engine (`src/entities/explosions.lua`)**:
  - Added `Explosions.detonate` with strict 1:1 energy-budget conservation: radius concentration scaling (`min(1.35, 1/sqrt(radiusScale))`), radial falloff (`max(0, 1 - (dist/radius)^1.5)`), solid-wall LOS occlusion (`AIPerception.hasLineOfSight`), **self-damage ON** (with underfoot upward rocket-jump impulse), **allies protected** (Party/Guild/Friends), `BLAST_DAMAGE_SHARE = 0.65` damage + `0.35` outward Newtonian impulse KE (passing `projMass = 0` to avoid double inelastic division), `BRITTLE_ROCK` shatter + tile delta logging, floating-platform/loot impulses, shootable warhead chain reactions (`forceDetonate`), and expanding `blast_ring` VFX.
- **8-Weapon Arsenal, Tradeoff Randomization & Legacy Save Migration (`src/config/constants.lua`, `src/config/items_data.lua`, `src/items/item_factory.lua`, `src/core/game_state.lua`, `src/game/session.lua`)**:
  - Renamed legacy 0G bolt `"laser"` → `"plasma"` (`Plasma Blaster`) with transparent `forcedSub` aliasing and `GameState.normalizeLoaded` migration.
  - Added `laser_beam` (`Beam Laser`), `ricochet` (`Ricochet Launcher`), `grenade` (`Grenade Launcher`), `rocket` (`Rocket Launcher`), `homing` (`Homing Launcher`), and `mine` (`Mine Layer`) with physics-tradeoff randomization rolls: `focusRoll` (reach vs optics mass), `bounceRoll` (max bounces/restitution vs mass), `fuseRoll`, `blastRadiusRoll` (radius vs center intensity), `propellantRoll` (thrust/turn/fuel vs warhead share summing to `1.0`), and `triggerRoll`.
- **Continuous Beam, Newtonian Rockets/Homing, Sticky Mines & All-Solid Ricochet (`src/player/player_combat.lua`, `src/entities/world_simulator.lua`, `src/entities/projectiles.lua`)**:
  - Added `PlayerCombat.updateContinuousBeam` (instant seam-wrapped raycast, atmospheric attenuation, zero recoil, zero knockback, wall/warhead hitstop) wired into `WorldSimulator`.
  - Extended `Projectiles.updateAll` with `forceDetonate`, sticky armed proximity mines (`MINE_MAX_ACTIVE_PER_OWNER = 4`), grenade fuses & rolling settle, onboard Newtonian rocket thrust under full gravity + drag, finite-`turnAccel` forward-cone homing steering, mid-air shootable warhead interception, all-solid bouncing (`ricochet`/`grenade`), and explosive wall/creature detonation.
- **Rendering, HUD & Weapon Rigs (`src/entities/world_objects_renderer.lua`, `src/assets/skeleton_rig.lua`, `src/ui/ui_planet_hud.lua`)**:
  - Added glowing continuous beam rendering, expanding `blast_ring` shockwaves, distinct projectile silhouettes (spinning ricochet disk, blinking grenade fuse, rocket/homing thrust plumes, blinking armed mine ring), updated weapon rig sizing, and HUD mode labels for all 8 weapons.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.30.0`, updated `#42` (`plasma`) & `#23a` (all 8 valid weapon subs), and added `#55` verifying tradeoff randomization, legacy `"laser"` migration, continuous beam attenuation/0-recoil/0-knockback/wall-occlusion, blast falloff/wall-occlusion/self-damage/rocket-jump/ally-protection/`BRITTLE_ROCK`/chain-reaction, ricochet `ROCK` bounce, grenade fuse, rocket thrust & mid-air interception, homing finite steering, mine cap (`4`), and proximity trigger.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.29.1 — 100% Newtonian Probes & Automated Physics-Integrity Guards
- **100% Newtonian Thruster Flight & Independent Fuel (`src/config/constants.lua`, `src/config/creatures.lua`, `src/entities/creature.lua`, `src/entities/enemy_spawner.lua`, `src/entities/ai_controller.lua`, `src/entities/creature_ai.lua`, `src/ai/nn_trainer.lua`)**:
  - Turned planetary gravity ON for all flying creatures (`gravityScale = 1.0` in `enemy_spawner.lua` and `nn_trainer.lua`, removed `{ gravityOverride = 0 }` from `ai_controller.lua` and `creature_ai.lua`).
  - Replaced uncoupled X/Y snapping in `AIController.executeFlying` and `creature_ai.lua:updateFlyingEnemy` with circularly-capped proportional Newtonian thruster forces (`CREATURE_FLY_ACCEL_X = 280`, `CREATURE_FLY_ACCEL_Y = 360`, `CREATURE_FLY_MAX_THRUST_ACCEL = 1850`, `CREATURE_FLY_VEL_GAIN_X = 2.6`, `CREATURE_FLY_VEL_GAIN_Y = 3.2`) applied strictly via `Physics.addForce` and `Physics.step`.
  - Added a fixed stat-/level-independent `fuel` tank (`FLY_FUEL_MAX = 10.0`, `FLY_FUEL_BURN_PER_G_SEC = 1.0`, `FLY_FUEL_REGEN_GROUND = 2.8`, `FLY_FUEL_LAND_RATIO = 0.22`, `FLY_FUEL_RESUME_RATIO = 0.45`, `FLY_SAFE_LAND_VY = 115`): Probes burn fuel proportional to real thrust magnitude, descend to land and refuel when low, and plummet under gravity if emptied.
  - Set Probe `jumpSpeedMult = 0` in `creatures.lua` (and explicit `~= nil` checks in `creature.lua`, `enemy_spawner.lua`, `nn_trainer.lua`) and updated `Creature:getCollisionCushionSpeed()` to return `0` for `self.flying` or `tags.canJump == false` — eliminating all jump collision cushioning and jump-work floor-bounce horizontal damping on legless flyers.
- **Visual Feedback (`src/assets/skeleton_rig.lua`, `src/entities/skeleton_renderer.lua`, `src/entities/world_objects_renderer.lua`)**:
  - Tilted Probe chassis from real thrust vector `enemy.thrustX`, slowed rotor spin when unpowered, drew thruster exhaust plumes scaled by `thrustMag`, and added a compact amber/orange fuel bar beneath Probes whenever `fuel < maxFuel`.
- **Automated Physics-Integrity Policy Guards & Tests (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.29.1`, updated `#52c` for full-gravity fuel-burning `executeFlying`, and added `#54` testing Lv.1 vs Lv.25 fixed fuel, smooth acceleration/deceleration inertia, empty-fuel freefall (`10` ticks at `1/60s`), grounded refueling, zero jump cushioning vs legged Raider, zero jump-work bounce damping, and an automated Policy Guard checking every creature in `Creatures.LIST` + scanning `creature_ai.lua` / `ai_controller.lua` for forbidden `gravityOverride = 0`.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.29.0 — MMO Milestone 1: Full-Loot PvP, Hub Banks, XP Orbs, Persistent Zones & Server Core
- **Full-Loot Physical Death & Hub-Localized Banks (`src/player/player_death.lua`, `src/items/hub_bank.lua`, `src/core/game_state.lua`, `src/ui/ui_hospital_panel.lua`, `src/ui/ui_screens.lua`, `src/world/hub_generator.lua`)**:
  - Removed Reclamation/Impound completely (`IMPOUND_VALUE_RATIO` / `IMPOUND_DELIVERY_PER_LY_BULK` removed; legacy `state.impound` migrates into `state.banks["0,0"]` on load).
  - Death outside Tutorial Playground now drops ALL physical items (equipped weapons/armor/grapple/pack, backpack items, and stims) into `ctx.loot` stamped with `spawnedAt`, charges the flat virtual Hospital bill/Debt, issues zero-value physical starter gear (`GameState.grantStarterGear(..., true)`), and teleports to the nearest Hospital Hub.
  - Added `src/items/hub_bank.lua` for per-Hub physical vaults (`depositFromBackpack`, `withdrawToBackpack`, `computeTransferFee`, `transferItem`, `listOtherHubsWithItems`) with paid LY × bulk inter-Hub transfers in virtual Pixels; replaced Impound UI with Hub Bank Vault UI (`HOSPITAL & BANK`).
- **Social Full-Loot PvP Factions (`src/config/factions.lua`, `src/player/player_stats.lua`, `src/player/grappling_hook.lua`)**:
  - Made distinct players mutually hostile everywhere by default (`canDamage`, `canCollide`, `canGrappleTarget`); sharing `partyId`, `guildId`, or `friends` automatically disables friendly fire and body collision while keeping Corporate Guards allied.
  - Added `grappleTargetMode` (`"hostile"` default, ready for future ally/enemy toggle) and `wantedLevel = 0` hooks on player state.
- **Virtual Currency, Physical XP Orbs & Persistent Zones (`src/entities/loot_and_chests.lua`, `src/entities/creature_ai.lua`, `src/entities/enemy_spawner.lua`, `src/entities/effects.lua`, `src/entities/world_objects_renderer.lua`)**:
  - Credited virtual Pixels directly on chest open and tagged/party kills (no physical `"pixels"` loot drops); split virtual XP & Pixels WoW-style across nearby party members (`PARTY_XP_SHARE_RANGE = 1600`).
  - Dropped physical `xp_orb` collectibles on non-player kills (Guards, environment, NPCs) with pulsing cyan-gold rendering and auto-pickup XP award.
  - Added `EnemySpawner.respawnFromMarker` and `LootAndChests.updateZoneRespawns` (`ZONE_CREATURE_RESPAWN_SECONDS = 45`, `ZONE_CHEST_RESPAWN_SECONDS = 120`), plus `spawnedAt` on all drops.
- **Multi-Player Simulation & Unified Server Core (`src/entities/world_simulator.lua`, `src/entities/projectiles.lua`, `src/entities/ai_perception.lua`, `src/world/hub_mechanics.lua`, `src/game/session.lua`, `src/net/player_store.lua`, `src/net/world_manager.lua`, `src/net/server_core.lua`)**:
  - Converted simulation, AI targeting, projectiles, loot pickup, Turbolift, and rendering to iterate `ctx.players` (with PvP collision/stomp damage and remote player nameplates); kept `WorldSimulator.update` backward-compatible for single-player tests.
  - Created `PlayerStore` (per-universe profile persistence + secret token verification), `WorldManager` (multi-zone lazy-load, tile delta logging, empty-zone hibernation, wrapped spatial interest query), and fixed `60 Hz` `ServerCore` (independent travel, social RPCs, Bank RPCs, sequenced inputs, `ackSeq` interest snapshots ready for Milestone 2 ENet UDP).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.29.0`, updated `#11`/`#38`/`#42` for full-loot death & starter gear, and added `#53` covering Hub Banks & legacy migration, virtual currency, party XP/pixel split, Guard `xp_orb` drop & pickup, zone respawns, social PvP factions, live PvP projectile hit, `PlayerStore` token rejection, concurrent multi-zone `ServerCore`, snapshots, and zone hibernation.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.28.6 — True Negative Enemy Levels (Displayed as Lv.0 in Tooltips)
- **Continuous Negative-Level Math (`src/config/formulas.lua`, `src/entities/creature.lua`, `src/items/item_factory.lua`)**:
  - Removed `math.max(0, ...)` clamps in `Formulas.attributeMultiplier`, `Formulas.weaponProjectileMass`, `Formulas.gearRatingFromLevel`, `Creature.attributeMultiplier`, and `ItemFactory.powerFromLevel`, and removed the `math.max(1, ...)` level clamp in `Creature.new` and `ItemFactory`'s `resolveLevelAndPower` (for explicit `forcedLevel ~= nil`).
  - Added `Creature.displayLevel(level)` returning `math.max(0, math.floor(level or 1))` and clamped `ItemFactory.formatName` / `ItemFactory.describeItem` display strings to `>= 0` so negative levels show as `[Lv.0]` / `LV 0` while preserving exact internal `.level`.
  - Updated `Creature:recalculateStats` to allow `nakedPlusArmorMass` below `baseMass` using `effectiveNakedMass = math.min(nakedMass, nakedPlusArmorMass)` for movement/jump work, `motorMassRatio`, and `massCushion` so negative-level creatures weaken monotonically without speeding up above `baseWalkSpeed` (`Lv.1+` unchanged).
  - Updated `GearedCreature:computeGearOrInnateStats` to apply `innateScale = 2^(level/10)` when `level < 0` and unarmored (zero `isPlayer` branch), and guarded `ItemFactory.makeArmor`'s `armorMass` at `>= 0`.
- **Spawner & Starter Planet (`src/entities/enemy_spawner.lua`, `src/world/starter_planet_generator.lua`)**:
  - Removed `math.max(1, ...)` clamps in `levelFromTargetPower`, `makeStandardEnemy`, and `makeBossEnemy` (explicit `~= nil` checks for `levelOverride`); extended `distributeTokens` to deduct negative tokens across `{ "vit", "str", "bat" }` (keeping `acc >= 0`).
  - Updated `ensureAffordableWeapon` to step down into negative weapon levels instead of upgrading weak enemies to `Lv.1`, skipped armor (`armor = nil`) for `level < 1` geared enemies, and kept `planetLevel >= 1` for Landing Guards.
  - Lowered **Verdant Prime** standard enemies from `levelOverride = 1` → `-2` (exact `1 + CREATURE_LEVEL_OFFSET`, shown as `Lv.0`) and Starter Vault Guardian from `4` → `1` (exact `4 + CREATURE_LEVEL_OFFSET`).
- **Tooltip / Nameplate / HUD Display (`src/entities/world_objects_renderer.lua`, `src/ui/ui_planet_hud.lua`)**:
  - Routed enemy nameplates, Guard badges, and Boss HP bar level readouts through `Creature.displayLevel(...)` so internal negative levels always render as `Lv.0`.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.28.6`, updated `#52m` for Verdant Prime (`Lv.-2` / `Lv.1`) and unfloored `CREATURE_LEVEL_OFFSET = -3`, and added `#52o` covering near-Hub negative-level enemies (`0 LY` / `4 LY`), strictly positive finite stats, monotonic `Lv.-5 < Lv.-2 < Lv.1` scaling across `GearedCreature` and `GearlessCreature`, `speed <= baseWalkSpeed`, `Lv.0` display formatting, and `LootBudget.settleKill` granting `>= 1` XP / `>= 0` pixels / `>= Lv.1` player loot.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.28.5 — Grouped Gravity Walls & Zero Bouncy-Wall Grapple Snags
- **Grouped Gravity Walls (`src/world/world_grid.lua`, `src/world/physics.lua`)**:
  - Added `Physics.getGravityWallGroups(world)` using 4-way orthogonal BFS (respecting `world.noWrap` vs cylindrical wrapping) to group contiguous `GRAV_PULL_WALL` and separately `GRAV_PUSH_WALL` tiles (opposite signs and diagonal-only tiles never merge).
  - Individual `GRAV_PULL_WALL` / `GRAV_PUSH_WALL` tiles now emit zero per-tile gravity; each group emits a single field from its unwrapped centermost centroid `(cx, cy)` with `gravAccel = def.gravAccel * math.sqrt(count)` and `reachPx = maxTileDist + (GRAV_FIELD_RADIUS_TILES + 0.5) * tilePx` (`GRAV_PULL_BG` / `GRAV_PUSH_BG` remain per-tile).
  - Invalidated `world._gravWallGroups = nil` in `WorldGrid.setTile` whenever old or new tile is a gravity wall.
- **Zero `BOUNCY_WALL` Grapple Snags (`src/world/physics.lua`, `src/player/grappling_hook.lua`, `src/entities/ai_controller.lua`)**:
  - Added `Physics.isTileBiteableSolid` and `Physics.isPointNearBiteableSolid`, tagged exposed corners/pivots with `bouncy = (tid == TILE_ID.BOUNCY_WALL)`, and split `onBiteableGround` / `hitBiteableWall` from generic `onGround` / `hitWall` on `hookBody`.
  - Kept bouncy floor rebounds active even while `tether.reelingHook` is true, popped reached `pivots[1].bouncy` pivots cleanly during retraction, skipped `BOUNCY_WALL` in ledge catches and wrapped corner catches in `checkHookSnag`, and gated `engageBite` (`grappling_hook.lua`) and AI immediate corner snags (`ai_controller.lua`) on biteable flags.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.28.5` and added regression test block `#52n` verifying positive/negative wall group centroids, symmetric centroid pull (zero per-tile gravity), `sqrt(count)` scaling, opposite-sign & diagonal separation, `setTile` cache invalidation, and zero `BOUNCY_WALL` snags on ledge retract, wrapped pivot break/retraction, and release after bounce.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.28.4 — Code Sweep, Enemy Level Nerf (-3) & Fixed Starbound-Inspired Starter Planet ("Verdant Prime")
- **Code Sweep (`src/core/game_state.lua`, `src/world/lighting_renderer.lua`, `src/world/world_renderer.lua`, `main.lua`, `src/game/smoke_and_tests.lua`)**:
  - Removed dead `item.hookMass` migration inside the `weapon` branch of `GameState.normalizeLoaded`.
  - Replaced hardcoded `player.y - 34` flashlight origin in `lighting_renderer.lua` with exact standing/crouched shoulder offset.
  - Made `depthFade` in `world_renderer.lua` use local `world.surfaceY[centerTileX]` instead of hardcoded `40`.
  - Removed dead `alt = false` field from `main.lua` input table and removed 4 dead `*.invuln = 0` lines in `smoke_and_tests.lua`.
  - Static sweep across all 74 `.lua` files clean: `0` unused requires (also removed unused `Physics` require from `starter_planet_generator.lua`), `0` global functions, `0` stale policy identifiers, `0` missing runtime `world` arguments (`smoke_and_tests.lua:2518` is the intentional default-width test).
- **Enemies Set 3 Levels Back (`src/config/constants.lua`, `src/entities/enemy_spawner.lua`)**:
  - Added `Constants.CREATURE_LEVEL_OFFSET = -3` (named `CREATURE_*` to satisfy the `Player == Creature` policy check) and applied it to `makeStandardEnemy` and `makeBossEnemy` (floored at `Lv.1`, with optional `marker.levelOverride` / `bossSpawn.levelOverride` support). Left `hubDistanceScale` and `spawnLandingGuards` untouched.
- **Fixed Starter Planet "Verdant Prime" (`src/world/starter_planet_generator.lua`, `src/world/planet_generator.lua`, `src/galaxy/galaxy_map.lua`, `src/ui/ui_star_map.lua`)**:
  - Registered cell `(1, 0)` as fixed **Verdant Prime** (`isStarter = true`, `x = 4, y = 0`, `planetSeed = 10001`, independent of galaxy seed) with emerald ring + `[STARTER] Verdant Prime` Star Map label.
  - Built 5 reusable gameplay-focused Starbound-inspired primitives (`terrestrial_worlds.config`, `forest.biome`, `distributions.config`, ASCII `.dungeon` microdungeons): `composeHeightProfile`, `paintStrata`, `carveNaturalTunnel`, `stampBlueprint`, and `scatterClumpedFlora`.
  - Designed 7 interconnected sectors: (A) Landing Meadow + `surf_1`, (B) Terraced Cliffs + ASCII 2-story Frontier Watchtower (`Lv.1` Raiders), (C) Sloping Natural Cave Mouth → Crystal Grotto + `BRITTLE_ROCK` secret treasure pocket + `mid_1`, (D) Giant Canopy Grove + 3 Floating Platforms + Updraft (`Lv.1` Stalkers), (E) High Mesa `surf_2` + Kinetic Canyon (`MAG_RAIL` → `ICE` → `BOUNCY_WALL`) + Cave Mouth B → `mid_2`, (F) ASCII Ruined Viaduct + subterranean Ruined Aqueduct linking `mid_1` ↔ `mid_2` + diagonal ramp down, and (G) Surface Ancient Gate (`gardengate`) + Deep Vault (`deep_1`, `deep_2`) + Sunken Guardian Sanctuary (`Lv.4` Starter Vault Guardian, Boss Cache).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Bumped banner to `v0.28.4` and added test block `#52m` verifying cross-seed Starter Planet invariance, byte-identical terrain across generations, all 6 portals, floating platforms, chests, `BRITTLE_ROCK` secret wall, sloping cave mouth, `Lv.1` standard enemies & `Lv.4` Starter Guardian, `CREATURE_LEVEL_OFFSET = -3` on procedural planets (`20`/`50 LY`), and `normalizeLoaded` weapon `hookMass` cleanliness.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.28.3 — Six Physics, Grapple, Floating Platform, Guard Jetpack, Bombardment & RMB Camera Fixes
- **Exact Floating-Platform Grapple Attachment (`src/world/physics.lua`, `src/player/grappling_hook.lua`)**:
  - Added `Physics.getTargetAttachPoint(tether, world)` and stored `targetOffsetX` / `targetOffsetY` on floating-platform snags (clamped to the platform AABB, with full underside/side bite collision when `clawOpen == true`). Hooks now stay pinned to the exact impact point while the platform bobs (enemies retain torso center offset `0, -h*0.5`).
- **Tap `*HOOK` Unhooks & Retracts Instead of Vanishing (`src/world/physics.lua`, `src/player/grappling_hook.lua`)**:
  - Added `GrapplingHook.beginRetract(player, assets)` and `tether.forceRetract` mode in `Physics.stepGrappleHook`. Pressing `*HOOK` while latched unhooks and retracts cleanly around wrapped corner pivots to the shoulder without vanishing or re-biting (preserving 100% velocity); pressing `*HOOK` while unhooked immediately retracts cleanly. (`Space` vault still releases immediately with jump boost.)
- **Floating-Platform Grapple/Jetpack Lift-Off Fix (`src/world/floating_platforms.lua`)**:
  - Lowered `FLOAT_PLAT_LAND_TOLERANCE_VY` to `0` whenever `liftingOff = (body.tether and reelSpeed > 0) or body.jetpacking`, preventing standing capture from pulling players back onto the platform when reeling up or jetpacking.
- **AI Jetpack Space-Launch Fix (`src/entities/ai_controller.lua`)**:
  - Throttled AI jetpack climb thrust when `vy <= -0.95 * jumpVel` or `y <= cmd.climbTargetY`, reserved `35%` of `AI_PACK_MAX_FUEL` strictly for landing braking, and tightened `fallingHard` trigger from `0.85` → `0.75 * safeLand`.
- **High-Angle Ballistic Bombardment Fix (`src/entities/projectiles.lua`, `src/ai/nn_trainer.lua`)**:
  - Gated `newSpeed <= PROJECTILE_MIN_SPEED` despawn strictly to zero-gravity projectiles (`(proj.grav or 0) == 0`) so steep `89°` artillery shells survive their slow `< 50 px/s` offscreen apex and fall back down under gravity to strike distant targets (0G lasers still dissipate at `<= 50 px/s`).
- **RMB Smooth Cursor Camera Look (`src/config/constants.lua`, `src/game/session.lua`, `main.lua`)**:
  - Added `CAMERA_LOOK_SPEED = 4.5`, `CAMERA_RETURN_SPEED = 7.5`, `CAMERA_LOOK_MAX_X = 480`, `CAMERA_LOOK_MAX_Y = 300`, and `Session:updateCameraLook`. Holding **RMB** smoothly pans the camera toward the cursor (clamped to max look bounds) and releasing **RMB** smoothly returns to center; `computeAimAngle` and `PlayerRenderer.draw` adjust seamlessly by `(camOffsetX, camOffsetY)`.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Updated suite banner to `v0.28.3` and added regression test block `#52l` verifying all 6 fixes: off-center floating-platform attachment + bobbing, tap-`*HOOK` hooked/unhooked force-retract (never vanishes, never re-bites), lift-off while standing on floating platform, Lv.11 Jetpack Guard climb throttle + safe landing (`hp == maxHP`), `89°` ballistic shell surviving `< 50 px/s` apex to hit ground, and RMB smooth camera pan/return.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.28.2 — Tutorial Playground, Climbable Walls Course & Gun/Aim Fixes
- **Fixed Tutorial Gun, Laser, Hotbar & Grapple Loadout (`src/game/session.lua`)**:
  - Root cause of sluggish tutorial gun: `seed = 9901` (Gun) previously rolled `drawRoll = 1.95`, `rateRoll = 1.06` (`0.35 s`), and `projMassRoll = 4.15` (`46.0 kg`), yielding **`v0 = 554 px/s`** (vs baseline `1,361 px/s`); `seed = 9902` (Laser) rolled `v0 = 663 px/s`; `maxWeaponSlots` stayed `1` (locking out Slot 2 Laser); and `seed = 9904` (`cable`) rolled `194 px` reach.
  - Unlocked `arenaState.maxWeaponSlots = 2`, passed `Constants.GEAR_RANDOM_ROLL_MEAN` (`3.0`) as `forcedDrawRoll` to both Slot 1 Gun and Slot 2 Laser (`rate = 1.0 s`, braced `v0 ≈ 1,361` / `1,291 px/s`), and switched `equipped.grapple` to `"tether"` (`Longline Tether`, baseline `range = 350 px`) with `forcedLengthRoll = 3.0` to comfortably climb the 256 px cliff and reach the ceiling arch.
- **Exact Shoulder Aiming (`main.lua`)**:
  - Added shared `computeAimAngle(player, sw, sh)` using exact standing/crouched shoulder screen Y (`sh * 0.5 + (shoulderOffY - HUMANOID_STANDING_SHOULDER_Y)`) instead of the hardcoded `sh * 0.5 - 8` offset in both `love.update` and `love.draw`.
- **8-Zone Tutorial Playground & Climbable Walls (`src/world/test_arena_generator.lua`, `src/entities/world_objects_renderer.lua`, `src/ui/ui_screens.lua`, `src/game/interactions.lua`)**:
  - Renamed Title Screen button, world node, reset portal, and toasts to **Tutorial Playground** (retaining the `BuildFlags.ENABLE_TEST_ARENA` gate).
  - Expanded `ARENA_RIGHT_X` from `165` → `193` and added **Zone 2 (`x = 41..68`) Climbable Walls & 3-Button Grapple Course**: 4-tile (`128 px`) `ROCK` wall (`x = 45`), 6-tile (`192 px`) `ROCK` tower (`x = 52..53`), and 8-tile (`256 px`) `RUIN` cliff (`x = 61..62`) with overhead `ROCK` ceiling arch (`x = 57..66`, `GROUND - 12`) and far-side catwalk (`x = 64..66`, `GROUND - 5`). Shifted old Zones 2–7 right by `+28` tiles to Zones 3–8.
  - Added optional `sign.subtext` two-line plaque rendering in `world_objects_renderer.lua` (`38 px` tall when `subtext` is present, keeping Hub single-line signs at `22 px`) and populated 9 tutorial plaques with concise controls hints.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Updated suite banner to `v0.28.2`, expanded Test `#42` to verify `maxWeaponSlots == 2`, baseline `1.0 s` Gun & Laser rates, grounded braced launch speeds `>= 1,200 px/s`, Slot 2 swap, `tether` range `>= 280 px`, `#signs >= 8`, and Zone 2 solid climbable walls + ceiling arch; shifted Test `#52i` Zone 8 curb-crossing coordinates (`135 -> 163`, `148 -> 176`).
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). `62` assets intact; `ai_brain_v2.bin` untouched in root & AppData.

## v0.28.1 — Exact 3-Button Grappling Hook Controls (Zero Auto-Reel)
- **Removed All Auto-Reeling in Physics (`src/world/physics.lua`)**:
  - Renamed `tether.retracting` → `tether.reelingHook` (default `false`) across `createGrappleTether`, `checkHookSnag`, `stepGrappleHook`, and `solveTetherConstraint`.
  - Deleted the auto-retract trigger when an open-claw hook hits `maxLength`; unhooked hooks now hang/swing taut at `maxLength` via a unified two-body radial constraint with Baumgarte stretch correction (`GRAPPLE_STRETCH_CORRECTION_RATE`, `GRAPPLE_MAX_CORRECTION_SPEED`).
  - While `tether.reelingHook == true`: open-claw hooks run full `checkHookSnag` (retract anchors, ledges, corners, stow); closed-claw hooks never bite ledges/anchors and only stow cleanly at `GRAPPLE_STOW_DIST`.
  - Floating-platform snagging now triggers on `tether.clawOpen or not tether.slackMode` (never merely because `reelingHook` is true).
- **Exact 3-Button Player Controls & HUD (`src/player/grappling_hook.lua`, `src/ui/ui_planet_hud.lua`)**:
  - Renamed `engageBiteOrRetract` → `engageBite`: releasing `*HOOK` opens the claw (`clawOpen = true`, `slackMode = false`, `reelingHook = false`) and checks immediate touch/overlap — **never auto-reels** even after passing a retract anchor.
  - Merged `updateShooting` & `updateRetracting` into `updateUnhooked`: `tether.reelingHook = (input.up == true)` so holding `*UP` reels in and releasing `*UP` stops hauling immediately; `*DOWN` does nothing when unhooked and extends rope up to `maxLength` only when hooked.
  - Added `[REELING...]` status indicator on the planet HUD grapple badge when `grapple.state == "retracting"`.
- **AI Grapple Field Parity (`src/entities/ai_controller.lua`)**:
  - Migrated `tether.retracting` → `tether.reelingHook`; AI explicitly sets `reelingHook = true` only when hauling back onto a passed retract anchor or when a missed open-claw hook hangs taut at `maxLength`, and clears it once snagged.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Updated suite banner to `v0.28.1`, updated Test `#33` (asserts NO auto-reel after releasing `*HOOK`, then reels & snags `GRAPPLE_BG` only on `*UP`), and updated Test `#52k` (asserts open-claw `maxLength` hangs taut with zero auto-reel, `*DOWN` does nothing unhooked and extends up to `maxLength` only when hooked, releasing `*UP` stops hauling immediately, plus full hold-bounce/release-bite/`BOUNCY_WALL`/160 px tall-wall climb checks).
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). Static audit clean (`0` stale `tether.retracting` refs, `62` assets intact, `ai_brain_v2.bin` untouched in root & AppData).

## v0.28.0 — Physical Ballistic Grappling Hook, Corner-Wrapping Rope & Space-Only Jump
- **Persistent Weighted Hook Projectile & Corner-Wrapping Rope (`src/world/physics.lua`, `src/config/constants.lua`, `src/config/tiles.lua`, `src/items/item_factory.lua`, `src/core/game_state.lua`)**:
  - Replaced the zero-G disappearing ray grapple with a true persistent physical `hookBody` projectile (`Physics.createGrappleTether`, `Physics.stepGrappleHook`, `Physics.computeRopeLength`) carrying `hookMass = max(1.0, itemMass * 0.50)`, Newton's 3rd Law launch recoil, `world.gravity`, aerodynamic drag, tile fields, bounce restitution, floor friction, and legacy `hookMass` save migration.
  - Implemented dynamic convex solid-tile corner wrapping & unwrapping (`wrapSegment`, `unwrapPivots`, `GRAPPLE_CORNER_EPS = 1.5`, `GRAPPLE_MAX_PIVOTS = 12`) so ropes drape over wall corners, pull humanoids up to the lip (`GRAPPLE_MIN_ROPE_LENGTH = 16`), and let them climb right over tall walls.
  - Added `clawOpen` state: **Hold MMB / `[F]` (`clawOpen = false`)** bounces/slides off all solid walls, ceilings, and floors and passes through `CATWALK`/`GRAPPLE_BG`/`TREE_TRUNK`/`PILLAR`; **Release MMB / `[F]` (`clawOpen = true`)** bites on impact into solids (`grappleMode = "bite"`, while `BOUNCY_WALL` always bounces `grappleMode = "bounce"`), snags retract anchors/floating platforms/enemies, hauls back if already past a retract anchor, and auto-retracts cleanly at max range in empty air.
- **Controls & Ballistic Rendering (`main.lua`, `src/player/grappling_hook.lua`, `src/entities/world_objects_renderer.lua`, `src/ai/nn_trainer.lua`)**:
  - **Reserved `Space` strictly for jumping/vaulting**: removed `up -> _jumpQueued` in `main.lua` so `W`/`Up` and `S`/`Down` strictly reel in / extend the rope while the hook is present, and `Space` vaults off taut ropes even while holding `W`.
  - Replaced straight zero-G aim preview with a real ballistic arc trace (`findAimAnchor`, `drawAimIndicator`) color-coded for `retract`, `ledge`/`bite`, and `bounce`, and extracted shared corner-wrapped rope & claw renderer `GrapplingHook.drawTetherPolyline` used by Player, Guards, Enemies, and Watch Lab.
- **AI Wall-Clearance Lob & Parity (`src/entities/ai_controller.lua`, `src/world/nav_graph.lua`, `src/ai/nn_trainer.lua`)**:
  - Upgraded `AIController.updateGrapple` to launch the exact same `Physics.createGrappleTether` hook projectile, added wall-clearance arc solving (`solveBallisticGrappleAngle`: lobs closed-claw over blocking walls then opens to bite roof/far side; throws open-claw directly at overhead ledges/ceilings), and added AI wall-top vaulting.
  - Updated `NavGraph` (`findClimbAnchor`) and `NNTrainer` (`findBestGrappleAnchor`) to target exposed solid ledge tops just above the wall lip.
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**:
  - Updated tests `#5`, `#32`, `#33`, and `#49b` and added comprehensive test block `#52k` verifying weighted ballistic arc, recoil, open-air stow, hold-bounce on vertical wall & ceiling, release-bite on ceiling, `BOUNCY_WALL` always-bounce, and **160 px (5-tile) tall-wall climbing for both Player and AI humanoid**.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`). `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`). Static audit clean (`0` stale identifiers, `0` runtime `WorldGrid` calls missing `world`, `0` unused `require`s, `0` global functions, `62` assets intact, `ai_brain_v2.bin` untouched).

## v0.27.2 — Comprehensive Codebase Sweep: Bounded-World Safety, Guard Parity, Variable-Gravity Readiness & Doc Sync
- **Bounded `noWrap` World & NavGraph Isolation (`src/world/world_grid.lua`, `src/world/nav_graph.lua`)**:
  - `WorldGrid.getTile`, `setTile`, `getBackground`, and `setBackground` now strictly respect `world.noWrap` (out-of-bounds reads return `Tiles.ID.ROCK` / `0`; writes safely no-op instead of wrapping across opposite arena walls).
  - `NavGraph` now stores `world` and `noWrap` on the graph, clamps chunk indices and skips cross-edge neighbor lookups on bounded arenas, and passes `world` to every `WorldGrid` call (`clampHorizontalOnNode`, `closestHorizontalPair`, `findClimbAnchor`, floating platforms, `findNearestNode`, `findPath`).
- **Guaranteed High-Level Guard & Enemy Weapon-Energy Legality (`src/entities/enemy_spawner.lua`)**:
  - Extracted shared `ensureAffordableWeapon` helper guaranteeing geared enemies AND `Lv.11..35+` Landing Guards never spawn with unfireable `weapon.energy > maxEnergy * 0.90` (16 random rerolls at level, then highest affordable deterministic level down to `1`).
  - Replaced stale Excel/`build.bat` header comments with pure-Lua `src/config/creatures.lua` references and passed `world` to guard spawn wrapping.
- **Full Combat, Multi-Pellet/Pierce, Fire-Rate & Variable-Gravity Parity (`src/player/player_combat.lua`, `src/entities/guard_ai.lua`, `src/entities/creature_ai.lua`, `src/entities/ai_perception.lua`, `src/entities/ai_controller.lua`, `src/entities/ai_brain.lua`, `src/world/physics.lua`)**:
  - Wrapped `PlayerCombat.firePrimary` and `CreatureAI.fireEnemyVolley` `muzzleX` via `WorldGrid.wrapPixelX(..., world)` to prevent out-of-range seam spawns.
  - Upgraded `GuardAI.fireGuardWeapon` to full multi-pellet, `wpn.spread`, `wpn.drag`, `wpn.gravityScale`, `wpn.pierce` + `hitIds`, `wpn.blast`, `guard:computeGroundBraceImpulse()`, `world.gravity`, and `[F8]` `lastAttacker` retaliation parity.
  - Forwarded `elem`, `pierce`, `hitIds`, and `blast` in `CreatureAI.fireEnemyVolley`; aligned rule-based `updateGroundEnemy` `fireRate` to prefer `enemy.weapon.rate` (matching neural mode, `GuardAI`, and `Alignment.md`).
  - Replaced remaining hardcoded `Constants.GRAVITY` sites in `player_combat.lua`, `guard_ai.lua`, `creature_ai.lua`, `ai_perception.lua`, `ai_controller.lua`, and `physics.lua:stepPoint` with `(world and world.gravity) or Constants.GRAVITY`, and removed 2 unused locals in `Physics.computeImpactDamage`.
- **Complete `world` Propagation & Stale Code/Comment Cleanup**:
  - Passed `world` into every remaining `WorldGrid.wrapPixelX` / `shortestHorizontalDistance` call across `grappling_hook.lua`, `loot_and_chests.lua`, `interactions.lua`, `floating_platforms.lua`, `hub_mechanics.lua`, `lighting_renderer.lua` (also safe `wrapTileX` + nil-safe `surfaceY`), `world_renderer.lua`, `world_objects_renderer.lua` (also removed dead `NPC_TINTS`), `player_renderer.lua`, `main.lua`, `ui_planet_hud.lua`, `planet_generator.lua`, and `nn_trainer.lua`.
  - Updated stale header comments in `src/config/formulas.lua` and `src/entities/projectiles.lua`.
- **Regression Tests & Full Verification (`src/game/smoke_and_tests.lua`)**:
  - Updated suite banner to `v0.27.2` and added test block `#52j` covering `noWrap` `WorldGrid` bounds, `noWrap` `NavGraph` edge isolation & interior pathing, high-level Guard affordability across 25 seeds, seam `muzzleX` wrap, `GuardAI`/`CreatureAI` multi-pellet/pierce parity, and `0.5G` (`570`) `world.gravity` propagation.
  - `love . --test`: `EXIT=0` (`ALL TESTS PASSED!`).
  - `love . --smoke-render`: `EXIT=0` (`SMOKE RENDER OK`).
  - Static hygiene scan: `0` stale policy identifiers, `0` unused `require`s, `0` global functions, `0` runtime `WorldGrid` calls missing `world`, `62` assets intact, `ai_brain_v2.bin` (`57,488` bytes, SHA256 identical across root & AppData) untouched.

## v0.27.1 — Fixed Passive Edge-of-Screen / Edge-of-Map Enemies & Test Arena Zone 7 Trap
- **Full `1920x1080` Parity Sight, Wake & Fire Ranges (`src/config/constants.lua`, `src/entities/ai_brain.lua`, `src/entities/creature_ai.lua`)**:
  - Raised `AI_CREATURE_DETECT_RANGE` and `GUARD_DETECT_RANGE` (plus `guardian`/`boss` profiles) from `560 px` to `Constants.NN_SIGHT_RADIUS` (`~1101.45 px`, matching `±960 × ±540 px` viewport).
  - Raised `CreatureAI.updateAll` `wakeDist` from `860 px` to `math.max(Constants.NN_SIGHT_RADIUS, 1150)` and removed artificial `dist < 480` / `520` / `700` fire caps so ground enemies, Probes, and Bosses engage and shoot back across the entire visible screen.
- **Immediate Long-Range Attacker Retaliation (`src/entities/ai_brain.lua`, `src/entities/ai_perception.lua`, `src/entities/creature_ai.lua`)**:
  - `AIBrain:notifyDamagedBy(attacker)` now immediately populates `lastSeenX/Y` and `memoryTimer`.
  - `AIPerception.acquireTarget` enforces fair `±960 × ±540 px` viewport bounds for ambient spotting while always acquiring a recent attacker (`candidate == recentAttacker`) regardless of distance.
  - `CreatureAI.updateAll` wakes enemies with active `attackerTimer > 0`, and `[F8]` neural mode (`updateFlyingEnemy`, `updateGroundEnemy`) immediately locks onto `lastAttacker` if no primary target is in view.
  - Passed `world` consistently into `WorldGrid.shortestHorizontalDistance` and `WorldGrid.wrapPixelX` across `ai_perception.lua` and `creature_ai.lua`.
- **Test Arena Zone 7 Exit & Campaign Weapon Energy Parity (`src/world/test_arena_generator.lua`, `src/entities/enemy_spawner.lua`)**:
  - Lowered Zone 7's `x = 148` divider wall from `4` tiles (`128 px`, un-jumpable trap) to a `1`-tile (`32 px`) curb flanked by reachable step catwalks (`ARENA_GROUND_Y - 2`), and lowered the Zone 7 overhead catwalk from `-5` to `-3` so armored Raiders and Stalkers can climb out and engage players shooting from Zone 6.
  - Ensured geared campaign enemies in `EnemySpawner.spawnFromDefinition` never spawn with `weapon.energy > maxEnergy * 0.90` (re-rolls up to 16 attempts with `level * 0.5` fallback).
- **Tests & Verification (`src/game/smoke_and_tests.lua`)**: Added regression test `#52i` covering `750 px` / `920 px` screen-edge engagement, `1050 px` long-range retaliation via `notifyDamagedBy`, and Test Arena Zone 7 Raider/Stalker curb-crossing and firing back. `love . --test` (`EXIT=0`, `ALL TESTS PASSED!`) and `love . --smoke-render` (`EXIT=0`, `SMOKE RENDER OK`).

## v0.27.0 — Universal Continual-Learning, Ecosystem- & Breeding-Ready Neural Engine (Zero Sim-to-Real Gap)
- **Future-Proof Continual Architecture (`src/ai/nn_engine.lua`, `src/config/constants.lua`)**:
  - Upgraded to `116 -> 44 (RMSNorm) -> GRU32 + Residual Skip(116->12) -> 12` (**14,372 float32 params**, `57,488` bytes) with `buildLayoutFor` / `newBrainForLayout`.
  - **Named-Schema Function-Preserving Cross-Patch Surgery (`migrateWeights`, `wakeExpandedUnits`)**: Checkpoints persist `schema = { nIn, nHid, nGru, nOut, inNames, outNames }`. Expanding inputs, outputs/gadgets, hidden, or GRU widths automatically remaps surviving channels by name, keeps new neurons/gadgets safely silent at `t=0`, and rescales RMSNorm gains by `sqrt(oldHid / newHid)`. Verified on simulated `v0.27 (14,372) -> v0.28 (18,682)` expansion: **`Frame-0 maxAbsDiff = 1.04e-07`**, `newGadgets = (-0.57, -0.57)`, `postWakeNaN = 0`.
  - **Prior-Anchored Continual Learning (`--patch-train=N`)**: Elastic pull toward `opt.anchorWeights` (`NN_ANCHOR_DECAY = 0.004`), fine-tune variance floor (`eps = 0.025`), interleaved online anchor replay (`runAnchorReplayStep`), and non-regressing composite `valScore = valFit + 250*valDmg + 250*valWin` checkpoint gate.
  - **Coherent Neuro-Genetic Breeding (`breedWeights`, `breedGenome`)**: Neuron-aligned BLX-α row crossover + sparse Gaussian mutation + bounded trait genome crossover for future ecosystem breeding.
  - **Exact Analytical Backpropagation (`backwardStep`, `applyAdamWGrad`)**: Full single-step gradient flow through Output Tanh, Skip/wOut, GRU gates, RMSNorm Jacobian, and Dense1 — verified via finite-difference numerical check (`#52e2`).
- **Physics-First 116-In / 12-Out Ecosystem Sensors (`src/ai/nn_sensors.lua`, `src/entities/ai_controller.lua`)**:
  - Replaced hardcoded weapon mode with continuous `proj_gravity_mode` (`[9]`) and `self_body_height` (`[23]`).
  - Added short-range visual footing, pit/hazard, head-overhang crouch-tunnel, and wall-clearable feelers (`[34..38]`) + `env_ground_restitution` (`[39]`).
  - Added **Ecological Drive Conditioning** (`drive_hunt`, `drive_survive`, `drive_forage`, `drive_social`, `need_energy`, `need_injury` in `[40..45]`), **secondary hostile/apex threat** (`[60..63]`), **nearest conspecific/ally/mate/resource waypoint** (`[64..67]`), and `utility_interact` (`out[11]`, `NN_THRESH_UTILITY = 0.35`).
- **8-Biome, Multi-Morphology, Zero-Sim-to-Real-Gap Gym & Two-Phase Pipeline (`src/ai/nn_trainer.lua`)**:
  - Deleted 5 stale unreferenced duplicate files (`data.lua`, `entities.lua`, `galaxy.lua`, `world.lua`, `src/entities/enemy_ai.lua`).
  - Added world-aware `world.noWrap` bounded arenas, top `ty=0` ceiling boundary (prevents 0G drone void escape), jumpable `frontier_hills` cover (`1..2` tiles), weapon-energy legality check (fixed unfireable Lv.15+ guns), unrestricted `BRITTLE_ROCK` door breaching, full projectile gravity-field/drag/crit/ricochet/shatter/platform parity, and full body contact/stomp/bite parity.
  - Added **`guardian`** and **procedural `hybrid` synthetic morphologies** (training on randomized future-like bodies before adding them!).
  - Fixed CRN & validation determinism (`math.randomseed(episodeSeed)` per episode + 2-seed×8-biome = 16-bout `evaluateValidation`) and added opt-in `antiPacifist` timeout penalty in ES (eliminated coward collapse while keeping test `#52d` untouched).
  - Deployed `[F8]` live neural control across Raiders, Stalkers, Drones, Vault Guardians, and Guards (`creature_ai.lua`, `guard_ai.lua`).
  - Added headless CLI flags `--distill` / `--distill-epochs=N` and `--patch-train` / `--patch-train=N` (`conf.lua`, `main.lua`).
- **Trained Checkpoint (`ai_brain_v2.bin` synced to project root & `%APPDATA%\LOVE\starstrider_save\`)**:
  - Two-step pipeline: Phase 1 `--distill-epochs=80` (`valFit = -68.4 | valDmg = 19% | valWin = 13%`, deterministic 16-bout OOD) → Phase 2 `--patch-train=20` (**`valFit = -29.9 | valDmg = 18% | valWin = 6% | score = +29.4`**, `BEFORE score=-0.1 -> AFTER score=+29.4`, non-regressing; `NaN/Inf = 0`, `mean|w| = 0.1062`).
  - **8-Biome (16 bouts)**: `frontier_hills: +297.2 (49% dmg, 50% win)`, `gravity_anomaly: +15.6 (38%)`, `ricochet_pinball: 21%`, `sky_archipelago: +18.0 (18%)`, `cryo_mag_rink: 14%`, `subterranean_cavern: +16.9`.
  - **Unseen Extreme Gravities (OOD)**: `0.35G` asteroid `26% dmg`, `1.80G` super-gravity `12% dmg / 17% win`.
  - **All 5 Morphologies**: `raider 11%`, `stalker 13%`, `drone 20% / 33% win / 67% survive`, `guardian 34% / 33% win`, unseen procedural `hybrid 20% dmg`.
  - **Same-Weights Ecological Drive Conditioning**: `HUNT` (`avgMoveX=+0.34, fire=150/150, dist 320->4`), `FLEE` (`avgMoveX=-0.40, fire=0/150, dist 320->665, aimCos=+1.00`), `FORAGE` (`avgMoveX=+0.05, fire=0/150`).
- **Verification**: `love . --test` (`EXIT=0`, `ALL TESTS PASSED!` incl. `#52e2` FD gradient check & `#52h` feelers/drives/Net2Net/breeding) and `love . --smoke-render` (`EXIT=0`, `SMOKE RENDER OK`).

## v0.26.8 — Final Project + ML Sweep: 2x Charge Regen Fix, Deduplication, Zero Magic Numbers & Plain-English Docs
- **Fixed 2x Neural Lab Charge Regen Bug (`src/ai/nn_trainer.lua`)**: Removed duplicate `agent:tickEnergy(dt)` / `opponent:tickEnergy(dt)` calls in `evaluateCandidate` and `updateWatchLab` (since `tickTimers(dt)` already ticks Charge once). Neural Lab fighters now regenerate Charge at exact `1.0x` campaign parity, verified by a new regression test in `smoke_and_tests.lua`.
- **Deduplicated Training & Watch Lab Loop (`src/ai/nn_trainer.lua`)**: Extracted shared `NNTrainer.stepBoutTick(...)` so headless training and the live Watch Lab execute the exact same physics, firing, opponent curriculum, and reward-tracking code path.
- **Hoisted All Remaining ML Magic Numbers (`src/config/constants.lua`, `nn_engine.lua`, `nn_sensors.lua`, `nn_trainer.lua`)**: Moved all velocity norms, action deadzones/thresholds, grapple aim scales, sparring bot ranges/jitter/speeds, validation arena count, EMA alpha, LR decay, and HoF pool limits into `constants.lua`.
- **Plain-English Comments & Full Doc Sync (`nn_engine.lua`, `nn_sensors.lua`, `nn_trainer.lua`, `creature.lua`, `Alignment.md`, `TODO.md`)**: Added simple plain-English guides at the top of every ML module, fixed a stale `collision cooldown` comment in `creature.lua`, removed duplicate open bullets in `TODO.md`, and logged all `v0.25.14–v0.26.8` completed milestones.
- **Logic Audit Confirmed**: Verified strict AR mass separation (`nakedPlusArmorMass` ONLY across every call site in `src/`), 0 `PLAYER_*`/`ENEMY_*`/`enemy_ai`/`damageEnemy` hits, and all 63/63 unit tests passing (`v0.26.8`).

## v0.26.7 — Alignment & Sim-to-Real Bug Audit Fix Pass
- **Fixed Dead Crouch Output in Neural Lab (`src/ai/nn_trainer.lua`)**: `spawnArenaFighter` now sets `tags = { canCrouch = true }` and `standingHeight = Constants.HUMANOID_STANDING_HEIGHT` so neural agents can physically crouch during training to duck headshots and brace 2.5x ballistic recoil.
- **Fixed Campaign `[F8]` 1920x1080 Sight Parity (`src/entities/creature_ai.lua`)**: Expanded neural creature wake radius to `Constants.NN_SIGHT_RADIUS` (~1101 px) and wired on-screen player target visibility (`+/-960 x +/-540 px`) when `[F8]` neural mode is active.
- **Zero Residual `ENEMY_*` / `PLAYER_*` / `damageEnemy` Drift**: Renamed `LootTables.ENEMY_PROFILES` -> `LootTables.CREATURE_PROFILES` (`loot_tables.lua`, `loot_budget.lua`), `damageEnemyFn` -> `damageCreatureFn` (`player_combat.lua`), and fixed stale `PLAYER_CROUCH_HEIGHT` assertion text (`smoke_and_tests.lua`).
- **Watch Lab & Docs Sync (`src/ai/nn_trainer.lua`, `Alignment.md`)**: Removed throwaway initial arena build in `newWatchLab`, added `VAL` readout to the Watch Lab HUD, and updated `Alignment.md` to reflect `v0.25.16` non-overhead collision cushioning and the `v0.26.6` `12,225`-param Residual GRU architecture.
- **Verification**: All 63/63 unit tests passing (`v0.26.7`) and mechanical alignment scan confirmed 0 stale `PLAYER_*`/`ENEMY_*`/`enemy_ai`/`damageEnemy` references across `src/`.

## v0.26.6 — Residual Sensor-to-Output Skip, Paired Box-Muller, O(1) Raycast LUT & Held-Out Validation
- **Residual Sensor-to-Output Skip Connection (`src/ai/nn_engine.lua`)**: Added a direct `72 -> 9` (`648`-param) linear skip path (`out = tanh(wOut*h + wSkip*inp + bOut)`, `12,225` total params, ~49 KB checkpoint) so aiming, hazard-jumping, and projectile-dodging reflexes learn in 1 hop while the GRU handles temporal memory, leading, and tactics. Added smooth inverse-time LR decay (`0.02 / (1 + gen * 0.0005)`) for fast early takeoff and stable long-run convergence.
- **2x Faster ES Sampling & O(1) Vision Raycasts (`src/ai/nn_engine.lua`, `src/ai/nn_sensors.lua`)**: Replaced single-sample Box-Muller with paired Box-Muller (2 Gaussians per `log`/`sqrt`) in `sampleCandidate` and `applyESUpdate`, and precomputed an O(1) `TILE_CLASS` lookup table for the 16-ray viewport sensor loop.
- **Balanced L/R Spawn Parity & Realistic Curriculum (`src/ai/nn_trainer.lua`)**: Enforced strict Left/Right spawn parity across the 2 CRN arenas (`Arena 0`: L->R, `Arena 1`: R->L) so every ES gradient is horizontally symmetric; added deterministic Stage 1/2 sparring bot aim sway (`0.14 rad` / `0.04 rad`) to smooth early combat learning.
- **6-Arena Held-Out Validation & AdamW Step Persistence (`src/ai/nn_trainer.lua`, `src/ai/nn_engine.lua`)**: Added `NNTrainer.evaluateValidation(opt)` every 10 gens (3 L->R + 3 R->L fixed held-out arenas) to track unbiased `valFit`/`valDmg`/`valWin` and update `opt.best` strictly on real generalization gains; persisted `opt.step` and `valFit` in checkpoints.
- **Verification**: All 63/63 unit tests passing (`v0.26.6`); 30-gen headless benchmark showed monotonic held-out validation climb (`-72.1 -> -4.3 -> +8.3`) with `0%` benchmark deaths from Gen 20 onward.

## v0.26.5 — 2.6x Faster Compact GRU, Aspect-Ratio-True Aim Sensors & Checkpoint NaN/Inf Safety
- **Compact High-SNR Recurrent Brain (`src/config/constants.lua`, `src/ai/nn_engine.lua`)**: Trimmed `72 -> 64 -> GRU 64 -> 9` (`30,025` params) to `72 -> 48 -> GRU 32 -> 9` (`11,577` params, ~46 KB checkpoint) — 2.6x faster forward passes and 2.6x higher ES gradient SNR. Reinvested speed into `NN_ES_PAIRS = 24` (96 rollouts/gen), `NN_ES_SIGMA = 0.05`, and `NN_ES_LR = 0.012`. Head-to-head 30-gen benchmark on 8 unseen arenas jumped from `4.1%` dmg / `0%` wins to `9.7%` dmg / `13%` wins.
- **Aspect-Ratio-True Unit Target Direction (`src/ai/nn_sensors.lua`)**: Replaced 16:9-stretched `(dx/960, dy/540)` in `inp[18..19]` with scale-invariant unit direction `(dx/dist, dy/dist)` (strictly zeroed when outside the `1920x1080` screen), making target aiming a clean linear map while preserving full distance in `inp[22]`.
- **Stability & Checkpoint Safety (`src/ai/nn_engine.lua`, `src/ai/nn_trainer.lua`)**: Added zero-variance tie-skip guard in `applyESUpdate`, switched `opt.best` tracking to smooth multi-generation `opt.emaFit` (preventing single-arena flukes), and added `finiteOr()` sanitization in `saveCheckpoint` so `-inf`/`NaN` can never corrupt `ai_brain_v1_meta.lua`.
- **Verification**: All 63/63 unit tests passing (`v0.26.5`).

## v0.26.4 — S-Tier Patch-Proof ML Reward Architecture, Auto-Annealing & League Self-Play
- **Projectile Closest-Approach Aiming Funnel (`src/ai/nn_trainer.lua`, `src/config/constants.lua`)**: Replaced uncapped `+1` per-shot spam with a smooth physics gradient tracking each missed projectile's minimum approach distance to the opponent (`+2.0 * (1 - minDist/250)` divided by pellet count, capped at `+15`/ep). Works under any future gravity, drag, or weapon-speed patch with zero hardcoded angle assumptions.
- **Potential-Based Hunting (PBRS)**: Added mathematically un-hackable telescoping potential `Φ(end) - Φ(start)` (`+4/100px`, capped `±20`) strictly outside `500 px` combat range (zero bias inside `500 px`, never penalizes long-range kills).
- **Capped Air+Ground Exploration & Effective Grapple Displacement**: Rewarded every unique visited grid tile including air (`+2`/tile, capped at `+36`/ep) and effective tethered grapple swings displacing `>= 128 px` (`+2`/swing, capped at `+12`/ep, immune to attach/detach click spam).
- **Competence-Gated Auto-Annealing & Adaptive Death Penalty**: Shaping automatically scales `1.0 -> 0.0` as rolling `emaDmgFrac -> 75%` (and wakes back up if a future patch temporarily hurts accuracy). Death penalty ramps from `-400` (positive-EV early combat) to `-800` (full survival priority) between `25%` and `65%` rolling win rate. Gated `+400` kill credit on `>= 5%` actual damage dealt so opponent pit suicides no longer inject fake `+400` noise.
- **Centered Gen-0 Action Thresholds & Stage 3 League Self-Play (`src/ai/nn_sensors.lua`, `src/ai/nn_trainer.lua`, `src/ai/nn_engine.lua`)**: Centered `fire` (`> 0.0`), `jump` (`> 0.10`), and `wantClimb` (`> 0.15`) so Gen-0 networks fire, jump, and grapple immediately; upgraded Stage 3 to deterministic CRN League Self-Play (50% latest self / 35% Hall-of-Fame / 15% scripted bot); persisted `emaDmgFrac` & `emaWinRate` in checkpoints and Watch Lab HUD.
- **Verification**: All 63/63 unit tests passing; empirically verified 15-generation headless LuaJIT benchmark (clean early combat hits by Gen 5, zero NaNs, zero suicide-kill noise).

## v0.26.3 (Pro-Grade ML Engine + CreatureAI Rename)
- **Renamed `src/entities/enemy_ai.lua` → `src/entities/creature_ai.lua` (`CreatureAI`, `CreatureAI.damageCreature`)**: Aligns module naming with the universal `Player == Creature` architecture across all callers (`projectiles.lua`, `world_simulator.lua`, `nn_trainer.lua`, `smoke_and_tests.lua`).
- **Fixed Campaign `[F8]` Double-Damage & Double-Timer Bug (`src/entities/creature_ai.lua`, `src/ai/nn_trainer.lua`)**:
  - `NNTrainer.stepActorWithNN` now accepts `{ skipTimers, skipDamage }` so `[F8]` neural campaign enemies no longer tick timers twice or take 2× wall/fall/ceiling/hazard damage, and now fire at their real equipped weapon rate.
- **Faster, More Stable Deep GRU + OpenAI ES (`src/ai/nn_engine.lua`, `src/ai/nn_trainer.lua`, `src/config/constants.lua`)**:
  - Switched optimizer to **AdamW** (decoupled weight decay) to prevent weight drift over 10,000+ generations.
  - Initialized GRU update-gate bias `bz = -1.0` for smooth temporal memory from Gen 0, precomputed `rh = rGate * h` once per tick in `NNEngine.forward`, and reused zero-allocation FFI scratch brains across headless ES rollouts.
  - Upgraded to **Multi-Arena Common Random Numbers (`NN_EVAL_ARENAS = 2`)** so every ES candidate is averaged across 2 distinct randomized arenas per generation (64 rollouts/gen, 2× cleaner gradients), and persisted `emaFit` & `stageGens` in checkpoint metadata.
- **Upgraded Live Watch Lab HUD (`src/ai/nn_trainer.lua`)**:
  - Added live bout telemetry (`Score`, `Dealt`, `Taken`, `Tiles`, `Shots`, `Time`, `EMA`, `Arena Lv`, `GUN/LASER` tags), fixed Stage 1 `"BOT (SLOW)"` label, and added a **`[V]` toggle** rendering the agent's 16 live `1920×1080` vision rays color-coded by tile category.

## v0.26.2 (Watch Lab Reset Closure Bugfix)
- **Fixed `R`-Key Reset Closure Bug (`src/ai/nn_trainer.lua`)**:
  - `resetDemoEpisode()` inside `NNTrainer.newWatchLab()` previously captured the initial local `opt` variable instead of reading `lab.opt`. Pressing `R` replaced `lab.opt`, leaving `resetDemoEpisode()` permanently stuck on the old `opt.gen` (same arena every bout) and old `opt.mean` (identical bot behavior every bout). Now reads `lab.opt` live on every reset and saves `lab.opt.mean` on `S`.
- **Tests (`src/game/smoke_and_tests.lua`)**: Added regression test verifying `handleWatchKey(wLab, "r")` rebinds `lab.agentNN.weights` to the new `lab.opt.mean` and rolls fresh arenas as `lab.opt.gen` advances (`63/63` passing).

## v0.26.1 (Critical ML Training Fixes: ES Policy Bug, CRN Arenas & Exploration/Shooting Nudges)
- **Fixed Frozen-Brain Bug (`src/ai/nn_engine.lua`, `src/ai/nn_trainer.lua`)**:
  - Previously, `saveCheckpoint` and `--watch` used `opt.best` (which froze onto a single lucky early-generation rollout outlier and even sampled `opt.mean` *after* Adam mutated it). Now OpenAI ES saves and watches **`opt.mean`** (the true trained policy) and tracks `opt.best` by highest `meanFit`.
- **Fixed Cross-Arena Rank Noise (`src/ai/nn_trainer.lua`)**:
  - Switched each ES generation to **Common Random Numbers (CRN)**: all 16 antithetic pairs within a generation compete on the exact same randomized arena/gear seed (with a brand-new random arena every generation), so centered rank-shaping compares brains fairly instead of easy-vs-hard arena luck.
  - Added a 30-gen rolling EMA guard (`opt.emaFit`) so a single fluke arena cannot prematurely skip Stage 1 or Stage 2.
- **Added Exploration & Shooting Nudges (`src/config/constants.lua`, `src/ai/nn_trainer.lua`)**:
  - `Constants.NN_REWARD_NEW_TILE = 1` (`+1` per newly visited tile per episode) and `Constants.NN_REWARD_SHOT_FIRED = 1` (`+1` per shot fired) to break early stand-still local optima and nudge agents to explore and shoot.

## v0.26.0 (Machine Learning: Full Domain Randomization, Fair 1920x1080 Vision & Anchored Rewards)
- **Fair Player-Parity Vision (`src/ai/nn_sensors.lua`, `src/config/constants.lua`)**:
  - Expanded sensor vector to **72 normalized inputs** (`72 -> Dense 64 -> GRU 64 -> 9`, `30,025` float32 params) strictly bounded to the `1920x1080` screen viewport (`NN_SIGHT_HALF_W = 960`, `NN_SIGHT_HALF_H = 540`, diagonal `NN_SIGHT_RADIUS ≈ 1101.45 px`).
  - Removed all non-player cheats (off-screen target coordinates, scripted `AIBrain` last-seen memory, and `AIPerception.senseGroundTerrain` cliff/hazard cheat flags).
  - Added full player-HUD awareness (ballistic vs. laser weapon flag, fire readiness, charge affordability, windup telegraph, mass ratio, aim sin/cos), **16-direction raycasts** out to screen edges distinguishing solid/hazard/catwalk/physics tiles, and **3 nearest on-screen projectiles** normalized by `NN_PROJ_VEL_NORM = 1500` so `1,316 px/s` slugs never saturate.
- **Full Domain Randomization & Exact Physics Fidelity (`src/ai/nn_trainer.lua`)**:
  - `NNTrainer.buildArenaWorld(seed)` now procedurally randomizes `planetLevel` (`1..15`), terrain hills/valleys, hazard pits, cover pillars, catwalks, trees, physics tiles (`BOUNCY_WALL`, `ICE`, `MAG_RAIL`, `GRAV_PULL/PUSH_WALL`, `BRITTLE_ROCK`), floating platforms, and spawns (deterministic per `episodeSeed` so antithetic `+eps / -eps` pairs face identical worlds).
  - `spawnArenaFighter` now uses canonical `Constants.HP_BASE` / `Constants.MASS_BASE` and randomizes level-matched stat tokens, ballistic/laser weapons, armor, glider, and grapple.
  - Upgraded `stepArenaProjectiles` to full swept sub-stepping (zero tunneling), real kinetic impact energy (`Physics.projectileEnergyFromSpeed`), and `PROJECTILE_MIN_SPEED` despawn; upgraded Stage 1/2 sparring bot to use real weapon muzzle speed & gravity.
- **Exact User Reward Function (`NNTrainer.computeEpisodeReward`)**:
  - `-100 * (dmgTaken / maxHP)` (`-1` per `-1 HP` at 100 HP), `+200 * (dmgDealt / oppMaxHP)` (`+2` per `-1 enemy HP` at 100 HP), `-800` death, `+400` kill, `-1` per second elapsed — unified across all 3 curriculum stages.
- **Verification**: All **63/63** unit tests pass (including off-screen invisibility, randomized arena variance, and exact reward checks); headless LuaJIT benchmark runs at **~0.39s / generation** (`16` antithetic pairs = `32` rollouts/gen).

## v0.25.16 (Universal Non-Overhead Collision Cushioning & DAMAGE_PER_JOULE = 0.000003)
- **Universal Non-Overhead Collision Cushioning (`creature.lua`, `world_simulator.lua`, `enemy_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`)**:
  - Added canonical `Creature:getCollisionCushionSpeed()` (`jumpVel * SAFE_LANDING_JUMP_MULT`) shared by Player, Enemies, Omega Boss, Hub Guards, and Neural Lab fighters.
  - All non-overhead collisions — **floors, walls, and side creature-to-creature rams** — are now cushioned by each creature's bracing cushion speed.
  - **Overhead impacts** — **ceiling slams** and **getting stomped on the head** — remain un-cushioned (`safeSpeed = 0`).
- **Kinetic Damage Scaling (`src/config/constants.lua`)**:
  - Raised `Constants.DAMAGE_PER_JOULE` from `0.000002` -> `0.000003` (+50% bullet & high-speed excess-energy damage; Lv.1 geared ballistic TTK now lands at ~1.80s @ 0 px / ~2.91s @ 480 px / ~4.04s @ 960 px).
- **Tests (`src/game/smoke_and_tests.lua`)**: Added test #63 verifying `DAMAGE_PER_JOULE = 0.000003`, `Creature:getCollisionCushionSpeed()`, cushioned wall/floor/side impacts, and un-cushioned overhead impacts (`63/63` passing).

## v0.25.15 (Simulated Ballistic & Laser Range Rebalance — Option 3)
- **Simulation-Calibrated Projectile Constants (`src/config/constants.lua`)**:
  - `Constants.JOULES_PER_CHARGE = 750000` (down from `1000000`; `DAMAGE_PER_JOULE = 0.000002` unchanged so wall damage stays safe).
  - `Constants.BALLISTIC_MASS = 27`, `Constants.BALLISTIC_DRAG_COEFF = 0.0005` (grounded muzzle speed ~1,313 px/s, max arc range ~978 px under `GRAVITY = 1140`, ~66.6% KE retained at 400 px -> ~24.4 HP / ~4.1 hits at mid-range).
  - `Constants.LASER_MASS = 30`, `Constants.LASER_DRAG_COEFF = 0.0012` (zero-gravity Probe/Laser bolts drop from 2,735 -> ~1,080 px/s and retain exact ~9.7%–10% damage at 960 px edge-of-screen).
- **Test Update (`src/game/smoke_and_tests.lua`)**: Updated test #23b laser quadratic-drag despawn tick cap (`< 900` ticks at `dt = 0.02s`) to match `LASER_DRAG_COEFF = 0.0012` (~15.6s to slow from 800 to 50 px/s).

## v0.25.14 (Ballistics Tuning: Heavier, Slower, Harder-Hitting Slugs)
- **Doubled `Constants.JOULES_PER_CHARGE` (`500000` -> `1000000`) & Quadrupled `Constants.BALLISTIC_MASS` (`20` -> `80`)** in `src/config/constants.lua`:
  - `DAMAGE_PER_JOULE` (`0.000002`) stays untouched, so wall/terrain collision damage does not increase.
  - Ideal Lv.1 ballistic muzzle speed drops **29.3%** (`1291 px/s` -> `913 px/s`) since `v = sqrt(2 * 2E / 4m) = v_old / sqrt(2)`.
  - Grounded Lv.1 ballistic raw HP damage against a 100 kg target rises **+33.3%** (`27.8` -> `37.0`) alongside punchier knockback and recoil; laser bolts (`LASER_MASS = 8`) also gain 2× muzzle energy (`1.41×` speed) from `JOULES_PER_CHARGE`.
- **Test Hygiene (`src/game/smoke_and_tests.lua`)**:
  - Updated test #21 (`AVERAGE_FIGHT_DURATION / (JOULES_PER_CHARGE * DAMAGE_PER_JOULE)`), test #23b (exact vector Galilean velocity inheritance accounting for airborne recoil energy split), and test #24d (`Constants.WEAPON_RAW_DPS_BASE * 1.5` instead of magic `40`).

## v0.25.13 — World-Scale Hot-Loop Cache, Exact Platform Bounce Impulse & Hub Collision Parity
- **Hot-Loop Speedup (`src/world/physics.lua`, `src/world/floating_platforms.lua`)**:
  - Added O(1) memoization (`_cachedWorldLevel` / `_cachedWorldLevelScale`) to `Physics.getWorldLevelScale(world)` so tile fields and projectiles skip repeated `math.pow` calls every frame (auto-invalidates if `world.planetLevel` changes).
  - Converted `FloatingPlatforms.updateAll`, `resolveBody`, and `drawAll` to numeric LuaJIT `for i = 1, #plats` loops.
- **Physics & Parity Polish (`src/world/floating_platforms.lua`, `src/entities/world_simulator.lua`)**:
  - Fixed active-bounce Newton's 3rd Law platform impulse (`bMass * |launchVy - body.vy|`) so the platform absorbs the full velocity change imparted to the jumper.
  - Removed Player-only Hub collision immunity (`if not world.isHub`) in `world_simulator.lua` and replaced magic `/ 360` with `/ Constants.HEAVY_LANDING_SPEED`.
- **Verification**: All `62/62` LuaJIT unit tests passing (`0` syntax errors, `0` global leaks, `0` missing/unused constants, `0` unused imports, `0` `PLAYER_*`/`ENEMY_*` constants across all `73` Lua files).

## v0.25.12 — Zero ENEMY_* Constants & Universal Hostile Body-Collision Parity
- **Zero `ENEMY_*` Constants (`constants.lua`, `projectiles.lua`, `enemy_ai.lua`, `enemy_spawner.lua`, `ai_perception.lua`, `ai_brain.lua`)**:
  - Removed `Constants.ENEMY_PROJ_MASS` (`8`, a 10× heavier fallback used only when hitting Player/Guards); fallback now uses `Constants.BALLISTIC_MASS` universally.
  - Renamed `ENEMY_FLY_ACCEL_X/Y`, `ENEMY_FLY_MAX_VY`, `ENEMY_FLY_Y_GAIN`, `ENEMY_RATING_VARIANCE_MIN/MAX`, and `AI_ENEMY_DETECT_RANGE` to universal `CREATURE_*` / `AI_CREATURE_*` constants.
- **Universal Hostile Body Collisions & Melee Biting (`src/entities/creature_ai.lua`)**:
  - Extracted `resolveHostileBodyContact` so kinetic ramming, stomping, and Stalker melee bites (with `attackCd` + Charge gating) run identically between Enemies and Hub Guards as well as Enemies and the Player.
- **Regression Test `#62` (`smoke_and_tests.lua`)**:
  - Asserts zero `PLAYER_*` / `ENEMY_*` / `AI_ENEMY_*` keys exist in `Constants` and verifies Stalker-vs-Guard melee bite parity (`62/62` tests passing).

## v0.25.11 — Critical 60-FPS Contact-Damage Fix, Piercing Parity & Dead-Import Cleanup
- **Critical Bug Fix — 60-FPS Contact-Damage Meatgrinder (`src/entities/creature_ai.lua`, `src/entities/creature.lua`, `src/player/player_movement.lua`)**:
  - After removing Player post-hit `invuln` in `v0.25.8`, `enemy_ai.lua` body overlap could deal `enemy.shotEnergy` **60 times per second** with zero cooldown and zero Charge cost—even from stationary ranged Raiders.
  - Fixed: ONLY melee creatures (`melee_leap` / Stalkers) perform contact bites, and they MUST obey `enemy.attackCd` (`enemy.attackInterval`, ticked uniformly in `Creature:tickTimers(dt)`) AND spend `enemy:spendEnergy(enemy.attackEnergyCost)`. Ranged creatures only deal physical kinetic ramming damage on real high-speed collisions (`RAM_MIN_CLOSING_SPEED = 180`, Omega Boss exemption removed).
- **Piercing Projectile Symmetry (`src/entities/projectiles.lua`)**:
  - Updated `checkHitPlayer` to support `proj.pierce` / `proj.hitIds` identically to `checkHitEnemies` and `checkHitGuards`.
- **Dead-Import & Magic-Number Cleanup (`constants.lua`, `enemy_ai.lua`, `guard_ai.lua`, `grappling_hook.lua`, `smoke_and_tests.lua`)**:
  - Removed all 4 unused `require` imports across the codebase (`0` unused imports, `0` unused constants across all `73` Lua files) and hoisted `Constants.RAM_MIN_CLOSING_SPEED = 180`.
- **Regression Test `#61` (`smoke_and_tests.lua`)**:
  - Verifies zero magic contact damage from ranged enemies, melee Stalker `attackCd` + Charge gating, and piercing projectile parity on the Player (`61/61` tests passing).

## v0.25.10 — Unified Creature Horizontal Motor, Universal Recoil & Raider 1:1 Parity
- **One Shared Horizontal Motor (`physics.lua`, `player_movement.lua`, `ai_controller.lua`)**:
  - Extracted canonical `Physics.applyCreatureHorizontalMotor(body, moveDir, maxMoveSpeed, dt, sepVx)` used identically by both `PlayerMovement` and `AIController.executeGround`.
  - AI creatures now conserve high-speed mid-air slingshot velocity (grapple launches, explosions, knockback) and yield to friction during `recoilLockTimer` identically to the Player.
- **Universal Creature Recoil & Projectile Inheritance (`creature.lua`, `player_combat.lua`, `enemy_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`)**:
  - Added canonical `Creature:computeGroundBraceImpulse()` and `Creature:applyRecoilImpulse(recoilJx, recoilJy)` and ticked `recoilLockTimer` inside `Creature:tickTimers(dt)`.
  - Wired Neural Lab (`fireArenaShot`), Campaign Enemies (including Omega Boss, removing its recoil exemption), Guards, and Player through the exact same energy-conserving recoil + `recoilLockTimer` + `Constants.PROJECTILE_INHERIT_VELOCITY` pipeline, and removed the magic `math.max(32, ...)` damage floor in `nn_trainer.lua`.
- **Raider 1:1 Humanoid Parity (`src/config/creatures.lua`)**:
  - Bumped Raider `walkSpeedMult` from `0.9` to `1.0` so Raiders match the Player 1:1 on every baseline stat.
- **Regression Test `#60` (`smoke_and_tests.lua`)**:
  - Verifies Raider `walkSpeedMult == 1.0`, AI mid-air slingshot conservation, and universal `Creature:applyRecoilImpulse` + `recoilLockTimer` sliding (`60/60` tests passing; `0` global leaks across all `73` Lua files).

## v0.25.9 — Pure Newtonian Collisions (Removed COLLISION_DAMAGE_COOLDOWN)
- **Removed Artificial Collision Cooldown (`constants.lua`, `creature.lua`, `player_movement.lua`, `smoke_and_tests.lua`)**:
  - Deleted `Constants.COLLISION_DAMAGE_COOLDOWN` (`0.16s`) and `self.collisionDamageCd` completely. Every real high-speed wall, floor, or ceiling impact (including rapid corner pinball ricochets) now pays its full kinetic collision damage, filtered only by `COLLISION_MIN_HP_RATIO` (`5%` of `maxHP`).
  - Added pinball double-impact assertion (`#59e`) to `smoke_and_tests.lua` (`59/59` tests passing).

## v0.25.8 — Zero Player Invulnerability, Zero PLAYER_* Constants & Magic-Number Sweep
- **Zero Post-Hit Invulnerability (`creature.lua`, `player_combat.lua`, `player_death.lua`, `player_renderer.lua`)**:
  - Removed `player.invuln` from `PlayerCombat.damagePlayer` (`0.65s`) and `PlayerDeath.handleDeath` (`1.0s`), and removed `respectInvuln` from `Creature:takeDamage`. Every bullet/pellet/melee hit now lands identically on the Player and every other creature.
  - Replaced `self.invuln` with `self.hazardCooldown` (`Constants.HAZARD_TICK_COOLDOWN = 0.65s`) inside `Creature:applyHazardContact` so spike-tile ticks are throttled equally on all creatures WITHOUT ever blocking bullets.
  - Moved `collisionDamageCd` (`Constants.COLLISION_DAMAGE_COOLDOWN = 0.16s`) into `Creature:takeCollisionDamage` and added unified `Creature:tickTimers(dt)` shared by Player, Enemies, Guards, and Neural Lab fighters.
- **Zero `PLAYER_*` Constants & Unified Creature Ground Acceleration (`constants.lua`, `creatures.lua`, `enemy_spawner.lua`, `ai_controller.lua`, `player_movement.lua`, `enemy_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`)**:
  - Eliminated all 11 `PLAYER_*` constants and legacy `ENEMY_GROUND_ACCEL` / `ENEMY_AIR_ACCEL` / `ENEMY_GROUND_FRICTION` / `ENEMY_BOSS_ACCEL` / `HAZARD_THREAT_DAMAGE` constants, replacing them with universal `CREATURE_*` and `HUMANOID_*` constants (`CREATURE_GROUND_ACCEL = 1180`, `CREATURE_GROUND_FRICTION = 1080`, `CREATURE_AIR_ACCEL = 540`, `CREATURE_AIR_BRAKE = 340`, `HUMANOID_STANDING_HEIGHT`, `HUMANOID_CROUCH_*`, `CREATURE_RECOIL_GROUND_LOCK`).
  - Added explicit, justified `groundAccelMult` in `src/config/creatures.lua` (`raider = 1.0`, 4-legged `stalker = 1.15`, `drone = 1.0`, `guardian = 0.85`, `boss = 0.65`) wired into `Creature.new`, `enemy_spawner.lua`, `AIController.executeGround`, `PlayerMovement`, and `updateOmegaBoss`.
- **Magic-Number Cleanup (`constants.lua`, `creature.lua`, `player_movement.lua`, `enemy_ai.lua`, `guard_ai.lua`, `main.lua`)**:
  - Hoisted hardcoded literals into named constants: `HIT_FLASH_DURATION = 0.12`, `COLLISION_DAMAGE_COOLDOWN = 0.16`, `HAZARD_TICK_COOLDOWN = 0.65`, `HAZARD_REPULSION_X_RATIO = 0.45`, `BODY_COLLISION_OVERLAP_RATIO = 0.45`, `CREATURE_SLOW_SPEED_MULT = 0.55`, `STIM_HEAL_FRACTION = 0.45`, `MOTION_TRAIL_MIN_SPEED = 260` (`MOTION_TRAIL_MIN_SPEED_SQ`), and `MOTION_TRAIL_LIFETIME = 0.18`.
- **Regression Test `#59` & Bytecode Audit (`smoke_and_tests.lua`)**:
  - Asserts zero `PLAYER_*` keys exist in `Constants`, back-to-back hits both damage the Player, `hazardCooldown` never blocks bullets, and justified `groundAccelMult` values hold (`59/59` tests passing; `0` syntax errors, `0` global leaks, `0` missing constants across all `73` Lua files).

## v0.25.7 — Universal Creature Hazard Symmetry & Weighted Inventory (Anti-Hoarder Mass)
- **Universal Creature Hazard & Collision Symmetry (`physics.lua`, `creature.lua`, `world_simulator.lua`, `enemy_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`)**:
  - **Full-AABB Hazard Overlap (`src/world/physics.lua`)**: Added a universal AABB hazard overlap scan at the end of `Physics.moveAndCollide` so no creature (walking, jumping upward, moving sideways, or flying) can bypass spikes/lava.
  - **Canonical `Creature:applyHazardContact` (`src/entities/creature.lua`)**: Extracted ONE shared hazard handler (`HAZARD_BASE_DAMAGE * worldScale`, `PENETRATION_BASE * worldScale`, `HAZARD_REPULSION_WORK * worldScale`, `HAZARD_INVULN_DURATION = 0.65s`) used identically by the Player, Ground Enemies, Flying Drones, Omega Boss, Hub Guards, and Neural Lab fighters.
  - **Omega Boss & Guard Collision Parity (`enemy_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`)**: Wired `updateOmegaBoss` into `handleTileCollisionDamage` (previously discarded `Physics.step` contact) and added unified fall/wall-slam/ceiling-slam collision damage to Guards and Neural Lab fighters.
- **All Inventory Items Weighted — Punish 1,000-Potion Hoarders (`constants.lua`, `inventory.lua`, `player_stats.lua`, `main.lua`, `loot_and_chests.lua`, `ui_depot_panel.lua`, `ui_hospital_panel.lua`, `ui_cargo_panel.lua`, `session.lua`)**:
  - **Weighted Health Stims (`Constants.STIM_MASS = 0.5 kg`)**: Added `Inventory.stimMass(gameState)` into `Inventory.backpackMass(gameState)` (1,000 stims = 500 kg encumbrance, zero AR inflation). Recalculates player mass immediately when stims are consumed, picked up, or bought at Depot/Hospital. Cargo UI now displays `Stims: N (X.X kg)`. Lowered Test Arena starter stims from `99` (49.5 kg) to `5` (2.5 kg).
  - **Weighted Inactive Hotbar Weapons (`Inventory.inactiveWeaponSlotsMass`)**: Holstered weapons in inactive `weaponSlots` now count in `nonArmorEquipmentMass`, so swapping hotbar weapons conserves total carried mass while updating active penetration/fire-rate.
- **Regression Test `#58` & Bytecode Audit (`smoke_and_tests.lua`)**:
  - Verified Enemy/Guard hazard damage + knock-up + invuln, Guard fall damage, 1,000-stim 500 kg encumbrance with zero AR inflation, and hotbar weapon-swap mass conservation (`58/58` tests passing; `0` syntax errors, `0` global leaks, `0` missing constants across all `73` Lua files).

## v0.25.6 — Mass-Aware Drag, Pack/Tile/Hazard Exponential Scaling & Swap Bugfix
- **Jetpack & Glider Scaling (`src/items/item_factory.lua`)**: Scaled Jetpack `thrustForce` and Glider `liftCoeff`/`dragCoeff` exponentially with `2^(level/10)` (preserving Glider L/D ratio) so level-matched packs reliably lift level-matched armor.
- **Newtonian Mass-Aware Drag Everywhere (`src/entities/projectiles.lua`, `src/ai/nn_trainer.lua`, `src/world/physics.lua`)**:
  - Projectile quadratic drag now obeys `a_drag = F_drag / projMass` (anchored at `BALLISTIC_MASS` / `LASER_MASS`), so heavier high-level slugs conserve proportionally more momentum through air.
  - Point-body drag (`Physics.stepPoint`) now scales inversely with `point.mass` when set.
- **Exponential Planet-Level Tile & Hazard Scaling (`src/world/physics.lua`, `planet_generator.lua`, `floating_platforms.lua`, `world_simulator.lua`, `nn_trainer.lua`)**:
  - Added canonical `Physics.getWorldLevel(world)` & `Physics.getWorldLevelScale(world)` (`2^((planetLevel - 1) / 10)`).
  - Scaled Hazard damage, Hazard penetration, Hazard repulsion work, Gravity Push/Pull fields, Updraft thermal wind, Viscous Tar, Mag-Rail boost, Brittle Rock break energy, and Floating Platform mass/springs/damping by `worldLevelScale`.
- **Bug Fix, Simplification & Speedups**:
  - **Weapon Swap Mass Recalc Bug (`src/player/player_movement.lua`)**: Fixed `tickTimers` switching `player.activeSlot` without calling `PlayerStats.recalculate`, which left stale weapon mass/penetration active after a swap. Also removed per-frame `math.sqrt` in `updateMotionTrail`.
  - **Shared Aerodynamics & Field Samplers (`src/world/physics.lua`, `player_movement.lua`, `ai_controller.lua`)**: Extracted `Physics.applyGliderAerodynamics` (used by both Player and AI), deduplicated `applyTileFieldForces` to call `sampleGravityFieldAccel`, and simplified `dampHorizontalByJumpWork`.
  - **Clearer Names & Plain-English Comments (`src/items/item_factory.lua`, `physics.lua`, `floating_platforms.lua`, `world_simulator.lua`)**: Added unambiguous item aliases (`bonusPenetration`, `bonusArmorQuality`, `shotCooldownSec`, `shotsPerSec`, `chargeCost`, `muzzleDamage`) and crystal-clear comments.
- **Regression Test `#57` (`smoke_and_tests.lua`)**: Verifies `2^(L/10)` pack scaling, mass-aware projectile drag, `4.0x` Lv.21 tile/platform/shatter scaling, and weapon-swap mass recalculation.

## v0.25.5 — Codebase Logic Audit, Bug Fixes, Speedups & Doc Alignment
- **Critical Bug Fixes**:
  - **Weapon Mass Double-Scaling (`src/items/item_factory.lua`)**: Fixed duplicate `levelScale` and double random-roll multiplication in `ItemFactory.makeWeapon` that was scaling weapon mass as `2^(level/5)` (squared) instead of `2^(level/10)`. Added dedicated `pack` base sticker entry and updated weapon tooltips to display total Penetration (`PENETRATION_BASE + bonus`).
  - **AI Glider 100× Under-Powered Lift/Drag (`src/entities/ai_controller.lua`)**: Added missing `Constants.MASS_BASE` factor and `_localWindY` updraft support so AI gliders match `PlayerMovement` 1:1.
  - **Guard Combat Bugs (`src/entities/guard_ai.lua`)**: Fixed `fireGuardWeapon` passing bonus-only `wpn.penetration` (~15× under-penetration), fixed `guard.critDamage` (`nil` field -> canonical `Creature.rollCrit`), switched guard firing to energy-conserving `Formulas.solveShotRecoilAndSpeed`, and routed `GuardAI.damageGuard` through unified inelastic `Creature:takeDamage`.
  - **Neural Lab Physics Fidelity (`src/ai/nn_trainer.lua`)**: Fixed arena shot penetration (`PENETRATION_BASE + bonus`) and replaced broken explicit linear projectile drag with implicit quadratic drag matching `projectiles.lua`.
- **Cleanup, Simplification & Performance**:
  - **`src/entities/projectiles.lua`**: Deduplicated 3× impact-damage/knockback blocks into `computeProjectileImpact`, eliminated per-substep `{}` allocation in `checkHitGuards`, added `pierce` support for guards, and removed 2 redundant `math.sqrt` calls per projectile per frame.
  - **Dead Code Removal**: Deleted 4 unreferenced pre-refactor root monolith files (`data.lua`, `entities.lua`, `galaxy.lua`, `world.lua`, ~151 KB).
  - **Docs Updated**: Brought `Alignment.md`, `TODO.md`, `Bugs.md`, and `Changelog.md` fully into sync with `v0.25.5`.
- **Regression Test `#56` (`smoke_and_tests.lua`)**: Verifies linear `2^(level/10)` weapon mass scaling, `MASS_BASE`-scaled AI glider lift, and unified guard inelastic damage/knockback.

## v0.25.4 — Strict AR Mass Separation & Explicit Mass Variable Naming
- **Explicit Mass Separation (`src/entities/creature.lua`, `src/config/formulas.lua`, `src/player/player_stats.lua`, `src/entities/enemy_spawner.lua`)**:
  - Renamed ambiguous mass parameters/fields to unmistakable identifiers: `nakedPlusArmorMass` (strictly `baseMass + equippedArmorMass`, used ONLY for `AR`), `nonArmorEquipmentMass` (`equippedWeaponMass + equippedGrappleMass + equippedPackMass`, physics ONLY), `backpackMass` (cargo ONLY), and `totalPhysicsMass` (`self.mass = nakedPlusArmorMass + nonArmorEquipmentMass + backpackMass`, physics ONLY).
  - Fixed `Formulas.armorRating` and `Creature.armorRating` / `Creature.damageShare` to take `nakedPlusArmorMass` exclusively.
  - Wired equipped `weapon.mass`, `grapple.mass`, and `pack.mass` consistently into `nonArmorEquipmentMass` → `totalPhysicsMass` across players, security guards, and geared NPCs while keeping `player.backpackMass` strictly cargo-only and guaranteeing zero AR inflation.
- **Regression Test `#55` (`smoke_and_tests.lua`)**: Verifies heavy weapon + grapple + pack + backpack increases `self.mass` and slows movement speed while leaving `nakedPlusArmorMass`, `armorMassForAR`, and `armorRating` 100% unchanged for both NPCs and the Player.

## v0.25.3 — AI Recovery Animation Scaling & Grapple Length-vs-Pull Tradeoff
- **AI Post-Shot Recovery Scaling (`src/entities/ai_controller.lua`, `world_objects_renderer.lua`)**: AI kickback/recovery animation (`shootAnimTimer` / `shootAnimTotal`) now scales proportionally with `weapon.rate * (1 - AI_WINDUP_SCALE)` instead of a fixed `0.26s`, matching player weapon animation scaling.
- **Grappling Hook Scaling & Tradeoff (`src/items/item_factory.lua`, `grappling_hook.lua`, `constants.lua`)**:
  - **Length (`range`)**: No longer scales with level; strictly randomized around template range (`0.33x..1.67x`, floored at `GRAPPLE_MIN_RANGE = 110 px`).
  - **Pull (`pullForce`, `pullSpeed`)**: Scales with level (`2^(level/10)`) **and divided by length ratio**—short hooks deliver explosive zip-pull force, long hooks trade pull for reach.
  - **Swing (`swingForce`)**: Scales with level (`GRAPPLE_SWING_FORCE * 2^(level/10)`) so heavy high-level armor still swings crisply.
- **Regression Test `#54` (`smoke_and_tests.lua`)**: Verifies AI recovery scaling, non-scaling grapple length, level-scaled pull/swing, and the inverse length-vs-pull tradeoff.

## v0.25.2 — Gear Stat Randomization & Neural Domain Randomization
- **Gear Stat Randomization (`src/items/item_factory.lua`)**:
  - **Fixed with Level:** `armorQuality` and `penetration` remain strictly deterministic per level (`2^(level/10) * BASE - BASE`).
  - **Level-Scaled + Randomized (`roll / GEAR_RANDOM_ROLL_MEAN` in `0.33x..1.67x`):** Armor `mass`, Weapon `energy` (charge cost), Weapon `projMass`, and Weapon/Grapple/Pack physical `mass`.
  - **Randomized Firing Rate:** Weapon `rate` and `firingRate` now roll independently (`0.33x..1.67x` of template rate), displayed cleanly on item tooltips (`ROF` + `CHG` + `kg`).
- **Neural Trainer Domain Randomization (`src/ai/nn_trainer.lua`)**: Randomizes weapon type, armor, jetpack/glider/none, and grapple loadouts per episode seed (paired via Common Random Numbers across each ES antithetic pair).
- **Regression Test `#53` (`smoke_and_tests.lua`)**: Verifies fixed same-level Armor Quality & Penetration, randomized Mass/Charge/ProjMass/FiringRate, and level scaling.

## v0.25.1 — Neural Lab Combat Pacing Fix
- **3-Hit-to-Kill Arena Balance (`src/ai/nn_trainer.lua`, `constants.lua`)**: Lowered training arena fighter HP (`220 -> 85`), set minimum arena shot energy (`32` -> 3 clean hits to kill, matching Platformero's `TARGET_HITS_TO_KILL = 3`), raised `NN_EPISODE_SECONDS` (`9.0s -> 14.0s`), and added small LOS aim-alignment shaping (`+4.0` when firing within ~30° of the target) so OpenAI ES learns marksmanship and secures kills reliably in Stages 2 & 3.

## v0.25.0 — Deep Recurrent Neural AI Lab (Pure LuaJIT FFI + OpenAI ES) & Anti-Stuck Overhaul
- **Pure LuaJIT FFI Deep Recurrent Neural Engine (`src/ai/nn_engine.lua`, `nn_sensors.lua`, `nn_trainer.lua`, `constants.lua`, `main.lua`)**:
  - Built a zero-allocation `float32` FFI recurrent network (`48` physics/raycast/projectile inputs → `64` hidden `tanh` → `64` **GRU recurrent memory** → `9` `AIController` virtual outputs, `28,489` parameters, `~114 KB` binary checkpoint, `< 0.3 ms/frame` at play-time).
  - Implemented **OpenAI Evolution Strategies (ES)** with antithetic mirrored Gaussian perturbations, rank-centered fitness shaping, Adam momentum, L2 weight decay, and an automatic **3-Stage Curriculum + Hall-of-Fame Self-Play** running on Platformero's real Newtonian physics (`love . --train` headless overnight trainer, `love . --watch` live visual Evolution Lab with speed/stage/reset controls, and `[F8]` live in-game toggle to swap campaign enemies between the Utility Brain and trained Neural Brain).
- **Anti-Stuck & Smart Flying Probe Overhaul (`ai_perception.lua`, `ai_controller.lua`, `enemy_ai.lua`, `guard_ai.lua`)**:
  - **Flying Probes**: Added vertical wall-clearance scanning (`climbDirY`), LOS-seeking altitude adjustment (`findFlyingLOSAltitude`), active orbital strafing during `ENGAGE`, and horizontal `PATROL` sweeps instead of idling or nose-bumping walls.
  - **Ground AI**: Added jumpable-gap detection (`gapJumpable`), low-overhang crouch-under (`crouchUnder`), periodic `NavGraph` repathing on `navTimer`, stationary `onCatwalk` detection, and automatic stuck detection + jump/climb unstick recovery (`AIController.updateStuckRecovery`).
- **Regression Tests `#51` & `#52` (`smoke_and_tests.lua`)**: Verifies Probe wall-climb, jumpable-gap detection, stuck recovery, 28,489-param FFI GRU forward pass, OpenAI ES generation step, and binary checkpoint roundtrip.

## v0.24.5 — Hotfix: AI Glider Induced Drag Constant
- **Fixed Crash (`src/entities/ai_controller.lua`)**: Replaced undefined `Constants.GLIDER_INDUCED_DRAG_RATIO` with `pack.dragCoeff or Constants.GLIDER_INDUCED_DRAG_COEFF` (`dragMag = dragCoeff * speedSq`), matching `PlayerMovement` exactly.
- **Codebase-Wide Constants Audit & Test Coverage (`smoke_and_tests.lua`)**: Verified `0` undefined `Constants.*` references across all 74 Lua files and added a direct AI Glider descent regression test to `#49`.

## v0.24.4 — Creature AI Chunk 5: Platform Navigation Graph (Vertical Hunting)
- **Pre-Baked Platform Navigation Graph (`src/world/nav_graph.lua`, `planet_generator.lua`, `test_arena_generator.lua`, `constants.lua`)**:
  - Pre-bakes walkable tile spans (splitting long flat stretches at `NAV_MAX_SPAN_TILES = 12`) and dynamic `FloatingPlatforms` into a chunk-indexed (`NAV_CHUNK_TILES = 16`) directed graph with cylindrical world wrapping.
  - Pre-computes typed traversal links (`walk`, `jump`, `drop`, `drop_through`, and `grapple` with detected hookable anchor coordinates on `TREE_TRUNK`/`GRAPPLE_BG`/solid ledges) plus bounded capability-gated A* (`NavGraph.findPath`, capped at `NAV_MAX_ASTAR_EXPANSIONS = 96`).
- **Vertical Hunting in the 1-Brain Pipeline (`ai_brain.lua`, `ai_controller.lua`, `enemy_ai.lua`, `guard_ai.lua`)**:
  - Added `AIController.followNavPath` with per-brain path caching (`NAV_REPATH_INTERVAL = 0.45s`), translating active graph edges directly into virtual controller inputs (`moveDir`, `jump`, `dropThrough`, `wantClimb`, `climbTargetX/Y`) so ground creatures and guards hunt across Giant Trees, Floating Platforms, and multi-tier caverns while guards respect `leashRange`.
- **Regression Test `#50` (`smoke_and_tests.lua`)**: Verifies pre-baked planet `world.navGraph`, multi-tier ground->catwalk->floating-platform jump routing, capability-gated Giant Tree grapple climbs, and `drop_through` virtual controller execution.

## v0.24.3 — Creature AI Chunk 4: Gear-Using AI & Archetype Combat Signatures
- **Gear-Using AI (`src/entities/ai_controller.lua`, `guard_ai.lua`, `world_objects_renderer.lua`)**:
  - **Clutch Jetpack**: Pack-equipped humanoids fire real upward Newtonian thrust to brake lethal falls/knockback or climb high ledges, using a grounded-regenerating burst budget (`AI_PACK_MAX_FUEL = 1.6s`), with flame rendering.
  - **Aero Glider**: Glider-equipped humanoids deploy real 2D aerodynamic lift on steep descents.
  - **Grapple Hook**: Grapple-equipped Guards and humanoids raycast for overhead anchors and attach real `actor.tether` winch constraints (`AI_GRAPPLE_COOLDOWN = 2.4s`), rendered with live tether lines.
- **Archetype Signatures (`enemy_ai.lua`, `ai_brain.lua`, `ai_controller.lua`)**:
  - **Stalker Coiled Pounce**: Enters a readable `0.26s` crouch-coil windup (`AI_POUNCE_WINDUP`) in `85..260 px` range before launching along a Newtonian ballistic intercept arc.
  - **Probe Vertical Threat Dodging**: Flying Probes sense approaching altitude-matched shots (`AIController.senseFlyingThreatDodge`) and jink vertically out of the line of fire.
  - **Boss Phase Utility Scaling**: Omega Boss ramps aggression and lowers caution across Phases 1–3.
- **Regression Test `#49` (`smoke_and_tests.lua`)**: Verifies AI Jetpack fall braking, AI Grapple winch attachment, Stalker pounce windup & ballistic launch, and Probe vertical threat dodge.

## v0.24.2 — Creature AI Chunk 3: Unified Virtual Controller, Tactical Crouch & Windup Telegraphs
- **Stage 4 Virtual Controller (`src/entities/ai_controller.lua`, `constants.lua`)**:
  - Routed AI ground movement, jumping, catwalk drop-through, crouching, and weapon firing through a single player-equivalent virtual input struct (`moveDir`, `jump`, `crouch`, `dropThrough`, `aimAngle`, `fire`).
  - **Tactical Crouching**: Crouch-capable humanoids (`tags.canCrouch`) automatically duck incoming head-level hostile shots (`AI_DODGE_DETECT_RANGE = 260 px`, lowering hitbox `52 -> 30 px` with ceiling-clearance uncrouch) and crouch to brace heavy ballistic recoil (`PLAYER_CROUCH_BRACING_MULT`) when stationary.
  - **Readable Pre-Shot Windup Telegraphs**: Ranged AI now winds up for `max(AI_MIN_WINDUP, rate * AI_WINDUP_SCALE)` before firing (canceling cleanly if LOS breaks), rendered with weapon windup pose + glowing muzzle telegraph ring in `world_objects_renderer.lua`.
- **Regression Test `#48` (`smoke_and_tests.lua`)**: Verifies readable pre-shot windup timing, crouch-dodging an incoming head-level shot with zero damage, and automatic uncrouch after the threat passes.

## v0.24.1 — Creature AI Chunk 2: Utility Decision Maker & Tactical State Machine
- **Utility Decision Maker (`src/entities/ai_brain.lua`, `constants.lua`)**: Added `AIBrain:decide(actor)` scoring 6 universal tactical goals (`ENGAGE`, `REPOSITION_FOR_LOS`, `INVESTIGATE_LAST_SEEN`, `RECHARGE_COVER`, `HOLD_POST`, `PATROL`) using per-archetype weights (`aggression`, `caution`, `leashWeight`) and commitment hysteresis (`AI_STATE_SWITCH_BONUS = 0.08`).
- **Tactical Combat & Memory Execution (`enemy_ai.lua`, `guard_ai.lua`)**:
  - **Charge Recharge Cover**: Ranged creatures dropping below `AI_LOW_CHARGE_RATIO` (`22%`) retreat and hold fire until Charge recovers to `AI_RECHARGE_RESUME_RATIO` (`55%`).
  - **Reposition for LOS**: Creatures with a blocked sightline actively close/flank and clear obstacles instead of standing idle or firing into walls.
  - **Investigate Last-Seen**: When a seen target ducks out of range, creatures advance to `lastSeenX/Y` for `AI_MEMORY_DURATION` (`3.5s`) before returning to patrol or post.
  - **Leash Pullback**: Guards pulled beyond `leashPost.range` prioritize `HOLD_POST` cleanly.
- **Regression Test `#47` (`smoke_and_tests.lua`)**: Verifies `ENGAGE`, `RECHARGE_COVER` + Charge hysteresis, `REPOSITION_FOR_LOS`, `INVESTIGATE_LAST_SEEN`, and `HOLD_POST` leash pullback.

## v0.24.0 — Creature AI Chunk 1: Tags, Shared Brain, Unified Perception, Ballistic Aim & Feelers
- **AI Roadmap & Architecture (`TODO.md`)**: Documented the 5-chunk shallow-composition + 1-shared-brain AI roadmap.
- **Capability Tags & Brain Components (`creature.lua`, `player_stats.lua`, `enemy_spawner.lua`)**: Added capability `tags` (`humanoid`, `canWalk`, `canJump`, `canFly`, `canCrouch`, `isBoss`) and `brain` / `leashPost` components to Player, Enemies, and Landing-Pad Guards.
- **Unified Perception & Ballistics (`src/entities/ai_perception.lua`, `src/entities/ai_brain.lua`, `constants.lua`)**:
  - Fast stepped tile-grid **Line-of-Sight (LOS)** raycast so creatures stop wasting Charge shooting into solid walls.
  - Unified `Factions.isHostile` target acquisition (`player` + `guards` + `enemies`) with short-term target & attacker threat memory — enemies now actively detect and fight Landing-Pad Guards (and vice versa).
  - 2-iteration Newtonian **velocity-lead & gravity-arc ballistic aim solver** (pure lead for zero-g lasers, elevated gravity arc for ballistic guns).
  - Physics-derived **ground terrain feelers** (clearable wall height from `jumpVel^2 / (2g)`, `HAZARD` & cliff avoidance, `CATWALK` drop-through) and 4-way **flying obstacle avoidance** for Probes.
  - **Soft behavioral ally separation** so same-faction creatures fan out instead of stacking on top of each other.
- **Regression Test `#46` (`smoke_and_tests.lua`)**: Verifies LOS raycast, ballistic/laser lead aiming, ground feelers, enemy-vs-guard mutual targeting, and ally separation.

## v0.23.6 — Faction System (No Friendly Fire & No Same-Faction Creature Collision)
- **Central Faction Registry (`src/config/factions.lua`)**: Added `Factions.ID` (`CORPORATE`, `HOSTILE`, `NEUTRAL`) with `Factions.get`, `Factions.isSameFaction`, `Factions.isHostile`, `Factions.canCollide`, and `Factions.canDamage` (with backward-compatible fallback for legacy untagged test tables).
- **Universal Faction Assignment (`creature.lua`, `player_stats.lua`, `enemy_spawner.lua`, `player_combat.lua`, `guard_ai.lua`, `enemy_ai.lua`)**:
  - Player and Landing-Pad Security Guards are assigned `CORPORATE`; planet enemies and bosses are assigned `HOSTILE`.
  - Every spawned projectile carries its shooter's `faction`.
- **Disabled Same-Faction Friendly Fire & Creature Collision (`physics.lua`, `projectiles.lua`, `enemy_ai.lua`, `guard_ai.lua`, `grappling_hook.lua`)**:
  - `Physics.resolvePairCollision` returns `0, 0` immediately for same-faction creatures (zero impulse, zero velocity change).
  - `Projectiles.updateAll` uses unified `Factions.canDamage(proj, target)` hit checks across enemies, guards, and player so same-faction shots pass cleanly through allies.
  - Enemy AI contact collision/damage, aggro checks, guard threat selection, and grappling-hook creature latching all respect faction allegiance.
- **Regression Test `#45` (`smoke_and_tests.lua`)**: Verifies faction assignments, zero same-faction pair collision, zero same-faction friendly fire across `CORPORATE` and `HOSTILE`, and full cross-faction collision & projectile damage.

## v0.23.5 — Portal Auto-Fire Fix & 2 Level+10 Landing-Pad Security Guards
- **Fixed Accidental Shot on Portal / Menu Entry (`main.lua`, `session.lua`)**: Added `session.suppressFireUntilRelease` when transitioning into a walkable world (`beamDown`, `enterHub`, `enterTestArena`) or clicking UI buttons so held left-click from a menu/portal click never fires a weapon until released.
- **2 Humanoid Landing-Pad Guards (`src/entities/guard_ai.lua`, `enemy_spawner.lua`, `world_simulator.lua`, `projectiles.lua`, `world_objects_renderer.lua`, `constants.lua`)**:
  - Every planet landing platform now spawns 2 friendly humanoid `GearedCreature` guards (`GUARD_COUNT = 2`) at `planetLevel + 10` (`GUARD_LEVEL_BONUS = 10`) with full randomized level-matched gear (`weapon`, `armor`, `grapple`, `pack`) and level-distributed stats.
  - Guards hold the landing perimeter (`GUARD_LEASH_RANGE = 420 px`), aim and engage approaching enemies (`GUARD_DETECT_RANGE = 560 px`) with real kinetic/laser shots and 1:1 recoil, take real enemy fire, and display a distinct cyan `GUARD Lv.X` badge and HP bar.

## v0.23.4 — Grappling Hook Physics Fixes (Ground Speed, Slack & Pendulum Geometry)
- **Fixed Grounded Hook Speed Exploit (`grappling_hook.lua`, `physics.lua`)**: Standing/running on the ground while latched no longer bypasses `PlayerMovement` or fires `GRAPPLE_SWING_FORCE` (`75 kN`) as a frictionless horizontal booster; normal ground walk speed and surface friction apply while the winch and passive taut cable still act physically.
- **Fixed Slack-Rope & Horizontal-Rope Thruster Bugs (`physics.lua`, `grappling_hook.lua`, `constants.lua`)**: Pendulum swing pumping now only engages when airborne, taut (`dist >= length - GRAPPLE_TAUT_SLACK_MARGIN`), and hanging below the anchor (`ny > GRAPPLE_PENDULUM_MIN_NY`), using the continuous tangent `(ny, -nx)` with no sign-flip glitch. Slack airborne movement also yields back to normal air/jetpack/glider controls, and Space release-jump only triggers when grounded or pushing off a taut rope.
- **Regression Test `#43` (`smoke_and_tests.lua`)**: Verifies normal ground walk speed while hooked, zero vertical thruster on horizontal ropes, and smooth pendulum pumping below an anchor.

## v0.23.3 — Build-Time Toggleable Physics & Tile Test Arena
- **Build-Time Toggle (`src/config/build_flags.lua`)**: Added `BuildFlags.ENABLE_TEST_ARENA = true`. Flip to `false` for release builds to hide the Main Menu entry and disable Test Arena loading completely.
- **Main Menu Integration (`src/ui/ui_screens.lua`, `src/game/session.lua`)**: Added `"Physics Test Arena [DEV]"` to the Title Screen when enabled. Entering the arena never overwrites your real save file (`Session:save()` is disabled while `isTestArena` is active) and gives zero-penalty instant respawn on death (`player_death.lua`).
- **7-Zone Sandbox World (`src/world/test_arena_generator.lua`, `src/entities/world_objects_renderer.lua`, `src/game/interactions.lua`)**:
  - Pre-equips Ballistic Gun, Laser Gun, Medium Armor, Grapple Hook, Clutch Jetpack (`999 LY` fuel), and Aero Glider Wing in Backpack (`[Tab]` to swap).
  - Features 7 clearly signed zones: (1) Core Surfaces, (2) Bouncy Wall `e=1.0` & Ricochet Pit, (3) Mag-Rail → Ice → Brittle Rock → Tar Pad, (4) Grapple Anchors & Giant Tree, (5) Gravity Wells & Repulsor Walls, (6) Thermal Updraft + Floating Platforms Sky Tower, and (7) Safe Stomp & Tether Training Yard, plus `[E]` Reset/Heal and Main Menu portals.

## v0.23.2 — Hotfix: Projectile Bouncy-Wall Ricochet Crash & Zero Undefined Globals
- **Fixed Crash in `src/entities/projectiles.lua`**: Replaced undefined globals `dx`/`dy` on lines 147–148 with `subDx`/`subDy` and stepped ricocheting projectiles back to `(prevX, prevY)` so bullets bounce cleanly off `BOUNCY_WALL` without crashing or sticking.
- **Static Global-Read Audit**: Verified `0` undefined `GGET` global reads and `0` `GSET` global writes across all `src/` Lua files, plus added regression test `#41` for `BOUNCY_WALL` ricochet.

## v0.23.1 — Bug Audit, Physics Consistency Fixes & Magic-Number Cleanup
- **Critical Physics & Combat Fixes (`world_simulator.lua`, `enemy_ai.lua`, `physics.lua`, `projectiles.lua`)**:
  - Fixed hard floor bounces and held-Jump active bounces skipping fall damage: player and enemy fall damage now checks `contact.impactVy > 0` (not `contact.landed`), so lethal impacts that bounce instead of settling still apply fall damage against `safeLand` and `floorRestitution`.
  - Fixed `BOUNCY_WALL` (`e = 1.0`) combining via `sqrt(0.20 * 1.0) = 0.447` for creatures: `Physics.combineRestitution(e1, e2)` now returns `1.0` whenever either surface is perfectly elastic (`>= 1.0`), ensuring true 1.0x bounce and zero impact damage on bouncy walls.
  - Fixed two-body passive taut cable constraint in `Physics.solveTetherConstraint` so passive swing tension splits impulse across both `body` and `targetBody` by Newton's 3rd Law (`invMass` vs `targetInvMass`).
  - Extracted `Physics.sampleGravityFieldAccel(world, cx, cy)` and applied it to ballistic projectiles in `projectiles.lua` so bullets curve around gravity wells and deflect off repulsor walls.
  - Wired `FloatingPlatforms.resolveBody` and ice/surface friction acceleration scaling (`MIN_SURFACE_ACCEL_MULT`) into ground enemies in `enemy_ai.lua`.
- **Input, Equipment & Economy Fixes (`main.lua`, `player_death.lua`, `game_state.lua`, `item_factory.lua`, `vendor_stock.lua`)**:
  - Restricted `jumpHeld` in `main.lua` strictly to the `"jump"` action (removed `"up"`/`W`) so reeling in the grappling hook or climbing stairs no longer triggers active pogo-bouncing.
  - Added `"pack"` to death impound / loaner return loops in `player_death.lua` and save-load normalization in `game_state.lua`.
  - Added `"pack"` category to `VendorStock` and `ItemFactory.makeGearAtMaxBudget` so Jetpacks and Gliders appear in shops and loot rolls.
- **Magic-Number Cleanup (`constants.lua` + 8 modules)**:
  - Replaced 19 hardcoded physics, glider, floating-platform, grapple, backpack-UI, and impound constants with named values in `src/config/constants.lua`.
- **Regression Tests (`smoke_and_tests.lua`)**:
  - Added 5 new regression tests (`#36..#40`) covering `BOUNCY_WALL` 1.0x bounce, hard-bounce fall damage, `equipped.pack` impound/loaner/loot, projectile gravity-field curvature, two-body passive tether tension, and enemy floating-platform landings.

## v0.23.0 — Tile Class Registry, Physics Tiles, Grapple Overhaul, Active Bounce/Stomp & Verticality
- **OOP Tile Registry & 12 New Physics Tiles (`tiles.lua`, `tile_atlas.lua`, `world_renderer.lua`, `physics.lua`, `projectiles.lua`)**:
  - Refactored `src/config/tiles.lua` into metatable-based `TileDef` classes (`SolidTile`, `PlatformTile`, `BackgroundTile`, `FieldTile`) preserving full backward compatibility.
  - Added `BOUNCY_WALL` (`e = 1.0`, elastic bullet ricochet), `ICE` (`0.10x` friction), `GRAPPLE_BG` (retract-hookable anchor), `GRAV_PULL_BG` / `GRAV_PUSH_BG`, `GRAV_PULL_WALL` / `GRAV_PUSH_WALL`, `UPDRAFT` (thermal wind column), `BRITTLE_ROCK` (kinetic energy fracture), `MAG_RAIL` (tangential accelerator), `TAR` (viscous brake pad), and `TREE_TRUNK` (hookable giant tree trunk), all with custom procedural atlas art (`slots 128..139`).
- **Grappling Hook Overhaul (`grappling_hook.lua`, `physics.lua`, `main.lua`)**:
  - Hold `[F]` / Middle Mouse to extend; release to immediately start retraction.
  - Solid walls latch **on impact** during extension; platforms (`CATWALK`), `GRAPPLE_BG`, `PILLAR`, and `TREE_TRUNK` pass through on extension and latch **on retraction**.
  - Living enemies can be grappled into a real two-body Newtonian tether ($1/m_1$ vs $1/m_2$ momentum split).
- **Hold-Jump Active Bounce, Wall-Kick & Leg-Damped Enemy Stomp (`physics.lua`, `player_movement.lua`, `enemy_ai.lua`)**:
  - Holding Jump on floor/catwalk bounce injects exact Jump Work ($W_{\text{jump}} = \frac{1}{2} m v_{\text{jump}}^2$) into upward rebound KE ($v_y' = -\sqrt{(e v)^2 + v_{\text{jump}}^2}$).
  - Mid-air Wall-Kick splits exact Jump Work between wall-normal kick and upward lift.
  - Feet-first downward enemy stomps apply `safeLand` to the player (legs absorb impact) while the enemy takes full `safeSpeed = 0` impact damage; holding Jump vaults the player upward and drives the enemy down by Newton's 3rd Law.
- **Vertical World, Real-Physics Floating Platforms, Jetpacks, Gliders & Backpack Scrolling (`floating_platforms.lua`, `planet_generator.lua`, `items_data.lua`, `item_factory.lua`, `ui_cargo_panel.lua`, `ui_depot_panel.lua`, `player_renderer.lua`)**:
  - Created `src/world/floating_platforms.lua`: dynamic spring-buoyant rigid-body platforms ($F = k(y_0 - y) - c v_y$) with real landing weight, jump-off recoil, and projectile momentum transfer.
  - Added `pack` equipment slot (`Clutch Jetpack` burning Ship Jump Fuel LY for real $F/m$ thrust; `Aero Glider Wing` with real 2D aerodynamic lift $F_{\text{lift}} \propto C_L v^2$ + induced drag, synergizing with `UPDRAFT` vents), Loaner Jetpack/Glider in Depot, and visual wing/flame rendering.
  - Upgraded `planet_generator.lua` with Giant Trees, sky Floating Platforms + Updraft columns, Bouncy Wall bumpers, Ice strips, Mag-Rails, Gravity Push/Pull anomalies, Brittle Rock pockets, Tar crash pads, and cavern `GRAPPLE_BG` anchors.
  - Added mouse-wheel and Prev/Next scrolling to the unlimited Backpack in `src/ui/ui_cargo_panel.lua`.

## v0.22.0 — Pure Newtonian Physics Baseline, Jump-Work Floor Damping & Realistic Restitution
- **Realistic Material & Body Restitution Restored (`constants.lua`, `tiles.lua`, `effects.lua`, `loot_and_chests.lua`)**:
  - Restored `Constants.BODY_RESTITUTION = 0.20` (creatures), `Tiles.RESTITUTION` (`DIRT 0.10`, `TURF 0.14`, `ROCK 0.34`, `RUIN 0.38`, `CATWALK 0.44`, `DOOR_CLOSED 0.50`, `METAL 0.52`, `DEFAULT_RESTITUTION = 0.25`), loot drops (`0.48`), and particles (`0.45`).
- **Pure Newtonian Collisions & Zero Arbitrary Cutoffs (`physics.lua`, `enemy_ai.lua`, `projectiles.lua`, `player_combat.lua`)**:
  - Removed `MIN_BOUNCE_SPEED`, `knockbackTimer`, `PLAYER_KNOCKBACK_STUN`, `PLAYER_KNOCKBACK_BOUNCE`, and `ENEMY_KNOCKBACK_STUN`.
  - Walls and ceilings bounce cleanly with zero speed cutoff; floors and catwalks absorb normal landings (`vy <= jumpVel * SAFE_LANDING_JUMP_MULT`) via creature legs and settle non-creature bounces below single-frame gravity (`GRAVITY * dt`).
  - Fixed projectile knockback direction in `src/entities/projectiles.lua` to act along true 2D relative velocity `(relVx, relVy)`.
  - Fixed player-vs-enemy collision damage in `src/entities/creature_ai.lua` to gate on `closingSpeed > 0` and pass `closingSpeed` (not total `relSpeed`) into `Physics.computeImpactDamage`.
- **Energy-Based Horizontal Floor-Bounce Damping (`physics.lua`)**:
  - Removed hardcoded `0.82` horizontal floor-bounce damping and replaced it with `dampHorizontalByJumpWork(entity)`, subtracting exact Jump Work ($W_{\text{jump}} = \frac{1}{2} m v_{\text{jump}}^2$) from horizontal kinetic energy ($E_x = \frac{1}{2} m v_x^2$) for legged creatures; legless objects have zero hardcoded floor damping.

## v0.21.0 — Backpack Encumbrance Mass, Every Item Has Mass & Instant Unified Fuel Drops
- **Removed Backpack Space Limit, Added Physical Encumbrance (`inventory.lua`, `creature.lua`, `player_stats.lua`, `item_factory.lua`)**:
  - Removed `maxBackpackBulk` and `Backpack Exo-Frame` bulk caps — the backpack holds unlimited items.
  - Every item now has physical `.mass` (`kg`): Armor uses `(2^(level/10) - 1) * MASS_BASE`; Weapons and Grapples use `template.bulk * ITEM_MASS_PER_BULK`.
  - Backpack mass adds to full physics mass (`player.mass = bodyMass + backpackMass`), affecting walk/jump speed, acceleration, knockback, recoil, collision KE, and grapple pull, while strictly excluded from `armorMassForAR` so carrying loot never inflates Armor Rating.
  - Verified `AR` includes both `nakedMass + equippedArmorMass` and `nakedArmorQuality + equippedArmorQuality`.
- **Unified Instant Fuel Drops (`fuels.lua`, `ship_fuel.lua`, `loot_budget.lua`, `loot_and_chests.lua`, `ui_depot_panel.lua`, `ui_cargo_panel.lua`, `ui_qol_panel.lua`)**:
  - Removed the 3 fuel tiers (`crude`, `refined`, `antimatter`) and manual bulk canister juggling.
  - Replaced with a single unified Jump Fuel tank (`ship.fuel / ship.maxFuel` in LY; QoL upgrades add `+25 LY` max capacity).
  - Fuel drops roll `+X LY` from the loot budget and auto-transfer instantly into the Ship Fuel Tank on walk-over (leaving excess on the ground if the tank is full).

## v0.19.0 — Exact Float Vitals, Continuous Battery Regen & Exact AR = (Q/(Pen+Q)) * Mass * 0.01
- **Core Constants (`src/config/constants.lua`)**: `BASE_HP = 100`, `BASE_BATTERY = 100` (exact floats internally, displayed as integers on HUD), `AVERAGE_FIGHT_DURATION = 3`, `BASE_BATTERY_REGEN_PER_SEC = 1/6` (continuous, never pauses while shooting), `BASE_CREATURE_MASS = 100`, `BASE_NAKED_ARMOR = 1`, `BASE_NAKED_PENETRATION = 1`, `ARMOR_RATING_PER_KG_MULTIPLIER = 0.01`.
- **Exact Armor Rating & Mitigation (`src/entities/creature.lua`)**:
  - `AR = (Total_Armor_Quality / (Penetration + Total_Armor_Quality)) * Total_Armor_Mass * ARMOR_RATING_PER_KG_MULTIPLIER`
  - `Damage(final) = Damage / AR`
- **Exact Level-Scaled Gear (`src/items/item_factory.lua`, `src/config/items_data.lua`)**:
  - Starter Gun: spends `BASE_BATTERY / 3` (`33.333...`) energy per shot at `1.0s` rate; `Weapon_Penetration = 2^(level/10) * BASE_NAKED_PENETRATION - BASE_NAKED_PENETRATION`.
  - Armor: `Armor_Quality = 2^(level/10) * BASE_NAKED_ARMOR - BASE_NAKED_ARMOR`, `Armor_Mass = 2^(level/10) * BASE_CREATURE_MASS - BASE_CREATURE_MASS`.

## v0.18.1 — Playtest Tuning: Zero Gun DoT, Equal Lv.1 Power, 3-Second TTK, Playable Bullet Speed & Snappy Grapple
- **Removed Gun DoT (`src/entities/creature_ai.lua`)**: Stripped plasma burn DoT and burn tick loop completely; elemental types only tint impact visuals.
- **Equal Lv.1 Enemy Power & Restored 3-Second TTK (`constants.lua`, `item_factory.lua`, `enemy_spawner.lua`)**:
  - Set `PLAYER_BASE_ENERGY_REGEN = 33.33 EN/s` (`66.67` sustained DPS), `BASE_ARMOR_QUALITY = 8`, `ARMOR_BASE_QUALITY_BONUS = 8`, and removed free `armor.maxHP` so Vitality owns HP.
  - Calibrated **Player, Raider, Stalker, and Drone** to the exact same Lv.1 `Power ≈ 25.0` anchor and `~2.8–3.4s` Time-To-Kill.
- **Playable Bullet Speeds + 1:1 Bullet = Collision Damage + Safe Normal Jumps (`constants.lua`, `world_simulator.lua`, `enemy_ai.lua`)**:
  - Set unified `KINETIC_ENERGY_TO_DAMAGE = 0.000008` (`1 Damage = 125,000 kg·px²/s²`), `GUN_BULLET_MASS = 4.0`, `ENERGY_BULLET_MASS = 1.6` → Gun fires at **~1,000 px/s**, Laser Gun at **~1,370 px/s**, and smashing a 50 kg enemy into a wall at 300 px/s deals **18 raw damage** (1:1 Joule-for-Joule with bullets).
  - Floor landings absorb up to `creature.jumpVel * 1.15` (legs absorb their own jump velocity → 0 damage on normal jumps), while wall slams, ceiling slams, and creature rams keep `safeSpeed = 0` for full kinetic damage.
- **Snappier Force-Limited Grappling Hook (`constants.lua`, `items_data.lua`)**: Raised `GRAPPLE_BASE_PULL_FORCE` from `140 kN` to `250 kN` (Heavy Winch `360 kN`, Longline `225 kN`, Mag-Grapple `300 kN`) and `GRAPPLE_SWING_FORCE` to `75 kN` — snappy heroic pull at 93 kg while still strictly obeying mass.

## v0.18.0 — Unified OOP Creature Hierarchy, Pure Quadratic Drag & 1:1 Kinetic Energy Parity
- **Unified OOP `Creature` Hierarchy (`src/entities/creature.lua`)**:
  - Created a single metatable-based OOP class hierarchy shared by **all** creatures (Player, Raiders, Stalkers, Drones, Vault Guardians, and The Sovereign Architect), eliminating all duplicated stat, mitigation, crit, energy, and knockback formulas.
  - **`Creature` (Base Class)**: owns `attributeMultiplier`, `damageShare`, `critChance`, `critDamageMultiplier`, `rollPostMitigation`, `rollCrit`, `recalculateStats`, `tickEnergy`, `spendEnergy`, `takeDamage` (unified inelastic $x+y=1$ split + knockback), and `takeCollisionDamage`.
  - **`GearedCreature` (Player, Raider, Vault Guardian, Sovereign Architect)**: equips real level-matched `ItemFactory` weapons (Gun / Laser Gun) and armor; `bat` strictly scales `maxEnergy` and `energyRegen` (never inflates gun damage), and all enemy ranged attacks spend from their own `energy` pool.
  - **`GearlessCreature` (Stalker, Drone)**: no guns or armor; naked `mass` (`baseMass * P_item^0.25`), naked `armorQuality`, and natural `penetration` scale cleanly with `level`, while natural shooting/attack power scales directly with Battery (`2^(bat/10)`).
- **Enemy Normalization & Multi-Pellet Energy Conservation (`enemy_spawner.lua`, `enemy_ai.lua`)**:
  - Removed free `innateScale` double-dipping and stacked `batMult * pQuarter` damage inflation; Level 1 Raiders now match Level 1 Players (~14–16 shot dmg instead of 70).
  - Multi-pellet enemy volleys (Vault Guardian 3-shot, Boss 3–5 shot & 12-bolt ring) now divide total `shotEnergy` evenly across pellets and spend from `enemy:spendEnergy()`.
- **Pure Quadratic Drag & Unified 1:1 Kinetic Energy Scale (`constants.lua`, `projectiles.lua`, `physics.lua`)**:
  - Removed `ENERGY_BULLET_LINEAR_DRAG` so **all** projectiles (Gun and Laser Gun) obey pure Newtonian quadratic drag only (`linearDrag = 0`).
  - Unified `KINETIC_ENERGY_TO_DAMAGE = 0.0000016` (`PROJECTILE_KE_SPEED_SCALE = 1 / KINETIC_ENERGY_TO_DAMAGE = 625,000` and `COLLISION_ENERGY_TO_DAMAGE = KINETIC_ENERGY_TO_DAMAGE`) so bullet damage, wall slams, falls, creature rams, and knockback all use the exact same Joule-to-Damage conversion (1:1 Joule-for-Joule).

## [v0.17.0] — 2026-12-25
### Added & Changed
- **Universal Newtonian Physics Across ALL Movement (Zero Magic Numbers):**
  - **Force-Limited Grappling Hook Winch (`src/world/physics.lua`, `src/player/grappling_hook.lua`, `src/config/items_data.lua`):** Replaced the infinite-force kinematic `reelSpeed` override and magic `dt * 22` blend with a real `pullForce` (Newtons, scaled by `P_item^0.25`; e.g., `140 kN` Cable Hook, `195 kN` Heavy Winch Hook) applying `a_winch = pullForce / body.mass` capped at `pullSpeed`. Heavy armor (`m * g > pullForce`) can no longer vertically hoist against gravity on a weak cable hook. Removed flat magic `-95 px/s` jump-release boost in favor of pure mass-scaled `player.jumpVel * GRAPPLE_RELEASE_JUMP_FACTOR`, and scaled rope damping by `PLAYER_MASS / body.mass`.
  - **Mass-Scaled Aerodynamic Drag (`src/world/physics.lua`):** `Physics.integrateForces` now scales linear and quadratic air drag deceleration by `PLAYER_MASS / body.mass` (`a_drag = F_drag / m`), giving heavy armor realistic inertia and higher terminal velocity while preserving `75 kg` baseline feel.
  - **Mass-Scaled Enemy Movement & Jumps (`src/entities/enemy_spawner.lua`, `src/entities/creature_ai.lua`):** Replaced all hardcoded enemy jump (`-370`), ground/air/boss acceleration (`900`/`360`/`650`), friction (`460`), and flying thrust (`520`/`460`) magic numbers with named `Constants` scaled by `motorMassRatio = (baseMass * sqrt(strMult)) / mass` and energy-derived `enemy.jumpVel = sqrt(2 * jumpEnergy / mass)`.
  - **Symmetric Inelastic Player Knockback & Galilean Velocity Inheritance (`src/player/player_combat.lua`, `src/entities/projectiles.lua`, `src/entities/world_simulator.lua`):** `PlayerCombat.damagePlayer` now mirrors `EnemyAI.damageEnemy` with exact inelastic mass-ratio splitting (`x + y = 1`) and `Physics.knockbackSpeedFromEnergy(E_kb, player.mass)` along the incoming velocity vector (zero hardcoded `13500`/`20500` impulses or fake `-0.68` upward pops). Player projectiles inherit `1.0x` shooter velocity (`PROJECTILE_INHERIT_VELOCITY = 1.0`). Hazard repulsion scales with `HAZARD_REPULSION_ENERGY` and `player.mass`.
- **Item Cleanup — Gun vs. Laser Gun Only:**
  - Removed **Thrusters / Tech** (`TECH_LIST`, double-jump, hover, dash, magboots), **Melee Weapons** (`MELEE_TYPES`), and **Special / Alt Weapon Attacks** (`RANGED_ALTS`, `MELEE_ALTS`, `fireAltAbility`) to focus on core ranged physics (legacy saves migrate cleanly on load).
  - Kept two distinct ranged archetypes in `ItemsData.RANGED_TYPES`:
    - **Gun (`ballistic`):** Affected by gravity (`GRAVITY_PER_SECOND`), lower drag (`PROJECTILE_AIR_DRAG = 0.0012`), heavier slug (`GUN_BULLET_MASS = 2.5`) for long-range energy retention and strong knockback/recoil.
    - **Laser Gun (`energy`):** Unaffected by gravity (`grav = 0`), compensated by higher quadratic drag (`ENERGY_BULLET_AIR_DRAG = 0.0032`) + atmospheric linear dissipation (`ENERGY_BULLET_LINEAR_DRAG = 1.80`) and low projectile mass (`ENERGY_BULLET_MASS = 0.45`) for flat close/mid-range precision, low recoil, and energy-scaled beam brightness.
  - Both bullet types despawn strictly on hit or when speed drops to `<= PROJECTILE_MIN_SPEED` (`50 px/s`) instead of disappearing on an arbitrary short timer.

# Changelog

## v0.16.0 — 2026-12-25
### Added & Changed
- **Uncoupled Creature & Weapon Assets → Procedural Bone & IK Rigs (`src/assets/skeleton_rig.lua`, `src/entities/skeleton_renderer.lua`, `src/player/player_renderer.lua`, `src/entities/world_objects_renderer.lua`)**:
  - Replaced creature PNG draws (Player, Hub NPCs, Raiders, Guardians, Stalkers, Drones, Sovereign Architect Boss) with articulated 2-bone IK capsule skeletons, depth-shaded rear limbs, crouch knee-tuck matching `30 px` hitbox, aiming visors, windup charge glow, recoil kickback, and articulated weapon bone segments (all 62 files in `assets/` remain untouched on disk).
- **`2^(1/10)` Gear Levels + `Random(1, 5)` Mass & Energy Draw (`src/config/constants.lua`, `src/items/item_factory.lua`, UI panels)**:
  - Added explicit `level` (`P_item(L) = 2^((L - 1) / 10)`, `StickerValue(L) = BaseSticker * 2^((L - 1) / 5)`) and `[Lv.X]` badges across hotbars, Cargo, Quartermaster, Impound, and loot prompts.
  - Scaled `ArmorMass = ARMOR_SLOT_MASS * Random(1, 5) * P_item^0.25` and `Weapon.energy = WEAPON_BASE_ENERGY_DRAW * P_item^0.25 * Random(1, 5) / FiringRate` (strictly proportional to damage via `DAMAGE_PER_ENERGY = 2.0`).
  - Added `ItemFactory.highestLevelForBudget` and `ItemFactory.makeGearAtMaxBudget` so dropped gear always spawns at the highest affordable level for the budget.
- **Token-Leveled Enemy Scaling & Normalized Power (`src/entities/enemy_spawner.lua`, `src/entities/creature_ai.lua`)**:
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
- **Exact 1:1 Momentum Conservation & Enemy Collision Fixes (`src/world/physics.lua`, `src/entities/projectiles.lua`, `src/entities/creature_ai.lua`, `src/config/constants.lua`)**:
  - Set `RECOIL_MOMENTUM_SCALE = 1.0` so firing obeys exact 1:1 momentum transfer.
  - Added `Physics.resolvePairCollision(bodyA, bodyB, nx, ny, restitution)` so ramming lightweight enemies physically launches them away into walls/floors and skips free enemy contact bites when rammed at high speed.
  - Forwarded actual projectile velocity `(proj.vx, proj.vy)` into `EnemyAI.damageEnemy` instead of hardcoded `(±110, -45)`.
  - Tuned `COLLISION_ENERGY_TO_DAMAGE` from `0.0000012` to `0.0000016` (normal `390 px/s` jump stays `< 5% maxHP` while `420+ px/s` drops/slams deal damage).
- **Damage Roll Hygiene (`src/player/player_combat.lua`, `src/entities/creature_ai.lua`)**: Kept float precision through `rollCrit` until single final rounding inside `rollPostMitigation`; routed Volt chain lightning through normal `EnemyAI.damageEnemy` mitigation + `50%–150%` roll (non-chaining).

## v0.14.0 — 2026-12-25
### Added & Changed
- **Resolved all `XXX` markers in `formulas.md` & synchronized every constant digit-for-digit**:
  - **Nonlinear Armor Quality (`src/items/item_factory.lua`, `src/config/constants.lua`)**: Replaced linear `value / 4.2` with `PieceQuality = 15 * (Value / 65)^0.5` (`Value ~ Quality^2`), matching weapon DPS/Penetration scaling per pixel spent.
  - **Zero Hard Caps / Floors (`src/config/constants.lua`, `src/world/physics.lua`, `src/player/player_stats.lua`, `src/player/player_movement.lua`)**: Removed `PROJECTILE_MAX_SPEED`, `MAX_HORIZONTAL_SPEED`, `MAX_FALL_SPEED`, `ARMOR_MIN_SPEED_RATIO`, `PLAYER_MIN_JUMP_SPEED`, `massRatio` `1.40` ceiling, `MAX_SUBSTEPS = 6` low cap (now `256` loop safety), and grapple cooldown `0.22` floor (now hyperbolic `cooldown / sqrt(gearScale)`).
  - **Swept Ray/Segment Projectiles & Pure Quadratic Drag (`src/entities/projectiles.lua`)**: Removed `PROJECTILE_LINEAR_DRAG` (single quadratic drag term `PROJECTILE_AIR_DRAG = 0.00025`). Added `10 px` continuous swept segment stepping with `hitIds` deduplication for piercing rounds so arbitrarily fast bullets never tunnel.
  - **Zero Safe Speed + `5% maxHP` Scuff Cushion (`src/world/physics.lua`, `src/entities/world_simulator.lua`, `src/entities/creature_ai.lua`)**: Removed `COLLISION_SAFE_FALL_SPEED` and `COLLISION_SAFE_WALL_SPEED` (`safeSpeed = 0` everywhere), recalibrated `COLLISION_ENERGY_TO_DAMAGE = 0.0000012` and `COLLISION_MIN_HP_RATIO = 0.05` so normal walk/jump landings are cushioned below `5% maxHP` while deep falls hurt and uncapped knockback roundtrips cleanly into wall-slam energy.
  - **Eliminated Gear Rarity Tiers (`src/config/items_data.lua`, `src/items/item_factory.lua`, UI/renderer callers)**: Replaced discrete `Common..Legendary` tiers with continuous unbounded `Power Rating` drawn from a Pareto heavy tail (`GEAR_DROP_TAIL_EXPONENT = 2.0`, `P(Bonus >= b) = b^-2`) and smooth continuous power-color interpolation (`ItemsData.itemColor`).
  - **Symmetric Firearm Attack Animation (`src/player/player_combat.lua`, `src/player/player_renderer.lua`)**: Added `0.5 * weapon.rate` pre-shot windup (with charge glow & pullback) and `0.5 * weapon.rate` post-shot recovery (with kickback & pitch) so slow heavy weapons cannot snap-fire while keeping sustained `DPS = energyPerShot / rate` invariant.
  - **Newton's Third Law Recoil & Frame-Order Fix (`src/player/player_combat.lua`, `src/entities/world_simulator.lua`, `src/player/player_movement.lua`)**: Replaced hardcoded `WEAPON_RECOIL_IMPULSE` table and magic `* 0.45` Y-damper with symmetric `pellets * projMass * launchSpeed * RECOIL_MOMENTUM_SCALE` across all ranged weapons and alt abilities (including grenades, bursts, and slugs). Moved weapon firing before `Physics.step` and added `recoilLockTimer` (scaled inversely by `sqrt(strMult) * crouchBrace`) so grounded walk motor never erases pistol/rifle kick. Fixed `altId == "blink"` wall-teleportation to use a real physics dash impulse.
  - **Crouch Mechanic (`src/player/player_movement.lua`, `src/assets/sprites.lua`, `src/player/player_renderer.lua`, `src/player/grappling_hook.lua`, `src/ui/ui_planet_hud.lua`)**: Added `[S]` / `down` crouch lowering hitbox `52 -> 30 px` (ducks under chest-height horizontal bolts), lowering shoulder/muzzle/grapple origin `-34 -> -20 px`, enforcing `Physics.hasCeilingClearance` before standing, multiplying ground bracing by `2.5×`, and integrating `p_crouch.png` & `p_crouch_attack.png` (62 total assets).
- **Cleanup & Governance**: Deleted unused `src/world/physics_body.lua` and `src/world/physics_collision.lua`; removed dead `XP_PER_POWER`; documented mandatory post-prompt doc updates (`AGENTS.md`, `Alignment.md`, `Changelog.md`, `TODO.md`, `formulas.md`) in both root and project `AGENTS.md`.

## v0.13.0 — 2026-12-25
### Changed
- **Mass-Scaled Collision Penetration (`src/config/constants.lua`, `src/world/physics.lua`, `src/player/player_combat.lua`, `src/entities/creature_ai.lua`)**:
  - Added `Constants.COLLISION_PEN_PER_KG = BASE_PENETRATION / PLAYER_MASS` and `Physics.collisionPenetrationFromMass(mass)` so wall/floor/ceiling impacts scale Penetration with the colliding creature's own mass (preventing walls from bypassing high `ArmorQuality` and reproducing the real-world Square-Cube Law), while creature-to-creature rams scale Penetration with the opposing creature's mass.

## v0.12.0 — 2026-12-25
### Changed
- **Energy-Conserving Knockback (`src/world/physics.lua`, `src/entities/creature_ai.lua`)**: Added `Physics.knockbackSpeedFromEnergy(kbEnergy, targetMass)` so every hit's knockback velocity is derived directly from the remaining inelastic energy $E_{kb} = \frac{M_p}{M_p + M_t} \cdot E$ using `Constants.COLLISION_ENERGY_TO_DAMAGE`. Direct damage ($x \cdot E$) and wall-slam energy ($(1 - e^2) \cdot y \cdot E$) now form a closed, energy-conserving loop.
- **Wall Penetration = Target Total Armor Quality (`src/player/player_combat.lua`, `src/entities/creature_ai.lua`, `src/config/constants.lua`)**: Replaced `lastKnockPenTimer` with `Constants.COLLISION_WALL_PEN_RATIO = 1.0` so all wall, floor, and ceiling impacts scale Penetration to the target's Total `ArmorQuality` (constant 50% quality share at every tier, plus `BaseMass / TotalMass` cushion), keeping direct and collision mitigation on equal footing.

## v0.11.0 — 2026-12-25
### Changed
- **Decoupled Penetration vs. Armor Quality (`src/player/player_stats.lua`, `src/player/player_combat.lua`, `src/entities/enemy_spawner.lua`, `src/entities/creature_ai.lua`, `src/items/item_factory.lua`)**:
  - Replaced `Pen / (Pen + ArmorQuality * TotalMass)` with `DamageShare = (Pen / (Pen + ArmorQuality)) * (BaseMass / TotalMass)` so Penetration acts strictly against `ArmorQuality` (mass-independent) and Armor Mass independently provides a clean linear EHP cushion (`TotalMass / BaseMass`).
  - Aligned `Constants.BASE_ARMOR_QUALITY = 20`, `Constants.BASE_PENETRATION = 20`, and `Constants.ARMOR_VALUE_PER_QUALITY = 4.2` (zero magic numbers; pre-v0.11.0 saved armor items migrate seamlessly).
  - Updated Planet HUD, Cargo Panel, and Armor item descriptions to display `Q` (Armor Quality) and effective `MIT%` alongside `MASS` and `SPD%`.
- **Scaling Collision Damage (`src/player/player_combat.lua`, `src/entities/creature_ai.lua`, `src/entities/world_simulator.lua`)**:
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

## v0.20.0 — Pure-Lua Equal-Power Creatures Registry (Zero Build Step)
- Added `src/config/creatures.lua` as the single pure-Lua registry for all enemies and bosses with explicit justified multipliers (`hpMult`, `massMult`, `chargeMult`, `attackMult`, `walkSpeedMult`, `jumpSpeedMult`).
- Fixed Probe (Drone) over-tuning: removed hardcoded `baseHP = 180` and `baseAttackEnergy = 46.29`; Probe now uses `HP_Mult = 0.80`, `Mass_Mult = 0.70`, `Walk_Speed_Mult = 0.85`, and `1.0x` baseline attack.
- Refactored `enemy_spawner.lua`, `planet_generator.lua`, `enemy_ai.lua`, and `world_objects_renderer.lua` to load all creatures directly from `src/config/creatures.lua`—add a new table entry and run `play.bat` with zero build step.
- Updated Armor Rating formula to `AR = AR_BASE * (Q / (Pen + Q)) * (Mass / MASS_BASE)` (`AR_BASE = 2.0`), eliminating low-mass damage amplification while preserving pure `2^(L/10)` scaling.
- Rescaled `DAMAGE_PER_JOULE = 0.000002`, `JOULES_PER_CHARGE = 500000`, `BALLISTIC_MASS = 20`, `LASER_MASS = 8`, and scaled weapon charge cost + bullet mass together by `2^(level/10)` so muzzle speed stays constant across all levels and walking into walls deals 0 damage.
