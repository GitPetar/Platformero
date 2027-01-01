# TODO

## Active Roadmap — Expandable Procedural Generation & Living Economy (`WorldGen.md`)
- **Milestone 1 — Layered WorldGen Core & Pareto Worlds**:
  - [ ] Causal `PlanetProfile` (Pareto sizes, handcrafted overrides, `resourceWealth`, `civTier`, Voronoi 2–5 faction sovereignty).
  - [ ] Isolated seed sub-streams (`STREAM_PROFILE..STREAM_ECOLOGY`), chunked `SpriteBatch` rendering for giant worlds, stratified auto-matching `Biomes` registry, and gravity-aware terrain/cave passes.
- **Milestone 2 — Connector Grammar Solver, Faction Palettes & Bounded Instances**:
  - [ ] Pure-Lua `src/world/grammar_solver.lua` + ~15 modular ASCII settlement/outpost/ruin/dungeon parts using semantic tile/slot roles.
  - [ ] 2–5 faction palettes + `SettlementSpec` emission + enterable handcrafted/generated dungeon instances via `WorldManager`.
- **Milestone 3 — Real-Time Economy, Crafting & Faction Trade**:
  - [ ] Active-bubble `1 Hz` `EconomySim` inside `ServerCore` wired to `SettlementSpec.facilities`, intra-planet & inter-planet trade routes, supply/demand pricing, lazy catch-up, crafting stations, and faction standing.
- **Milestone 4 — Living Ecosystems & Evolution**:
  - [ ] Connect future creature evolution, food chains, and breeding directly to `world.regions`, `world.strata`, `world.settlementSafeZones`, and `resourceWealth.bio`.

## Completed (v0.32.0) — Composable Weapon Component Engine & Automatic Tradeoffs
- [x] Created `src/config/weapon_components.lua` mirroring `creature_components.lua` (12 orthogonal components, exclusive slots, dependencies, conflict guards, `*Mult` validation, stacked tradeoffs vs `1.0×` `gun` baseline, `createVariant`).
- [x] Refactored all 8 weapons in `items_data.lua` onto `WeaponComponents.resolveAll`, wired orthogonal roll blocks & combo tooltips in `item_factory.lua`, save backfill in `game_state.lua`, additive projectile assembly in `player_combat.lua` & `nn_trainer.lua`, bounce-thruster heading in `projectiles.lua`, composable projectile layers in `world_objects_renderer.lua`, and component-driven AI queries in `ai_controller.lua`/`nn_sensors.lua`/`nn_component_sensors.lua`.
- [x] Added `#64` (`runV320WeaponComponentTests`) testing all 8 archetypes, 7 validation guards, stacked tradeoffs, and 3 end-to-end custom runtime combos (*Homing Ricochet Disk*, *Supersonic Kinetic Rail-Dart*, *Bouncing Sniper Rocket*). Verified `--test` (`ALL TESTS PASSED!`), `--smoke-render` (`SMOKE RENDER OK`), `62` assets, `ai_brain_v2.bin` SHA-256 unchanged.
- [ ] *(Future)* Optional procedural "exotic combo" weapon drops in high-threat loot/bosses using `WeaponComponents.createVariant` + new additive payload components (`pierce`, `cluster`, `status_effect`, `emp`, `gravity_pulse`).

## Completed (v0.31.5) — Crouch-Jump Fix, Grapple Jump-Retract Fix & Accelerating Sniper Rocket Launcher
- [x] Blocked jumping/wall-kicking while `player.crouching == true` (`player_movement.lua`, matching AI parity) — zero 1-tile crouch-duct ceiling-slam damage while keeping `S + Space` drop-through.
- [x] Extended `GrapplingHook.beginRetract(player, assets, giveJumpBoost)` (plus `beginAIGrappleRetract`) so jumping off a latched hook (and dead-target / snap-range detach) keeps the jump boost and visibly retracts smoothly to shoulder instead of vanishing.
- [x] Reworked `rocket` into non-Newtonian accelerating `0G` zero-drag sniper missiles (`ROCKET_LAUNCH_ENERGY_SHARE = 0.04`, `a = 1600 px/s²`, `3.5 s` burn, `1.50 s` rate, `0.008` spread, speed-scaled warhead `0.20×..2.80×` & expanding blast radius, growing exhaust plume + Mach chevron, exact AI accelerating lead solver); decoupled `homing` via `HOMING_LAUNCH_ENERGY_SHARE = 0.32`.
- [x] Added `#63` (`runV315FixesAndSniperRocketTests`); verified `--test` (`ALL TESTS PASSED!`), `--smoke-render` (`SMOKE RENDER OK`), `62` assets, `ai_brain_v2.bin` SHA-256 unchanged.
- [ ] *(Optional)* Re-run `combat_ranged` modular AI training (`--train-components`) if tuning neural bots for the `1.25 s` Beam Laser warm-up and long-range Sniper Rocket spacing.

## Completed (v0.31.4) — Beam Laser (`laser_beam`) Warm-Up Charge-Burst Rework & Plasma Revert
- [x] Reverted Plasma Blaster (`sub = "plasma"`) back to quick-fire `1.0 s` 0G bolt (`LASER_DRAG_COEFF = 0.00084`, `0.50/0.50` windup/recovery, standard bolt/rig/muzzle visuals) while keeping Raider/Guardian/Guard windup rendering parity and `NNComponentSensors` fixes.
- [x] Reworked Beam Laser (`sub = "laser_beam"`): removed 50% efficiency nerf (`LASER_BEAM_EFFICIENCY = 1.0`), Gun-parity divergence attenuation (`0.0014 /px`), instant `100%` power post-warm-up (`LASER_BEAM_SPOOL_TIME = 0`), `1.25 s` pre-ignition warm-up telegraph (`LASER_BEAM_WINDUP = 1.25`, 0 dmg / 0 Charge while charging), continuous `1.8×` Charge-burst (`LASER_BEAM_CHARGE_MULT = 1.8`), and `25%` overheat lockout (`LASER_BEAM_RESTART_CHARGE_RATIO = 0.25`).
- [x] Moved big capacitor warm-up animation (torso brace + deep pull-back + tremor, glowing rails, contracting rings, 4 filaments, growing orb, peak flare & discharge ring) to Beam Laser; added pulsing targeting sightline + shrinking lock reticle, `sfx.beam_charge` + `sfx.beam_ignite`, and Watch Lab charging sightline.
- [x] Removed `windupTimer = 0` clobbering across `world_simulator.lua`, `creature_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`, and mirrored warm-up in `stepArenaBeam`; updated `#42`, `#23b`, `#55(2)`, `#56`, `#58(1)`, replaced `#62` with `runV314BeamLaserReworkTests`. Verified `--test` (`ALL TESTS PASSED!`), `--smoke-render` (`SMOKE RENDER OK`), `62` assets, `ai_brain_v2.bin` SHA-256 unchanged.
- [ ] *(Optional)* Re-run `combat_ranged` modular AI training (`--train-components`) if tuning neural bots specifically for the new `1.25 s` Beam Laser warm-up telegraph & cover-ducking window.

## Completed (v0.31.3) — Plasma Gun Charge-Burst Rework & Big "Before" Warm-Up Animation *(reverted for Plasma in v0.31.4; moved to Beam Laser)*
- [x] Eliminated artificial Plasma drag nerf (`LASER_DRAG_COEFF = 0.0005` == `BALLISTIC_DRAG_COEFF`), added `PLASMA_BASE_RATE = 1.8`, `PLASMA_WINDUP_FRACTION = 0.80` (`1.44 s`), `PLASMA_RECOVERY_FRACTION = 0.20` (`0.36 s`) conserving `75.0` raw DPS (`1.8×` Charge & KE burst).
- [x] Unified per-weapon `windupFraction`/`recoveryFraction` across `ItemFactory`, `GameState.normalizeLoaded`, `PlayerCombat`, and `AIController.updateWeaponWindup`; fixed `NNComponentSensors.encodeCombatRanged` (`inp[8]` windupFrac, `inp[9]` 0G Plasma).
- [x] Added big Plasma warm-up animation (torso brace + deep pull-back + tremor in `skeleton_rig.lua`; glowing rails, contracting rings, 4 filaments, growing orb, peak flare & discharge ring in `skeleton_renderer.lua`; Raider/Guardian/Guard windup parity & 4-layer plasma bolt in `world_objects_renderer.lua`; `plasma_charge` rising synth + punchier `laser` discharge).
- [x] Updated `#42`, `#22`, `#23b`, `#44`, added `#62` (`runV313PlasmaReworkTests`); verified `--test` (`ALL TESTS PASSED!`), `--smoke-render` (`SMOKE RENDER OK`), `62` assets, `ai_brain_v2.bin` SHA-256 unchanged.
- [ ] *(Optional)* Re-run `combat_ranged` modular AI training (`--train-components`) if tuning neural bots specifically for the new `1.44 s` Plasma warm-up telegraph & dodge window.

## Completed (v0.31.2) — Full 86-File Code Sweep & Campaign `[F8]` Fixes
- [x] Fixed `v3` bundle-only `[F8]` policy gates (`NNTrainer.hasCampaignPolicy()`), `[F8]` HUD toast, shared `NNTrainer.stepNeuralStalkerPounce`, neural Bomber fuse in `tickBomberFuse`, `spawnComponentFighter` `{ vit, str, bat, acc }` stats + `animTime = 0`, duplicate `allyDamageDealt`, Watch Lab fixed-dt/viewport/beam/bomber rendering, 5 dead constants removed, propellant & Intent Bus constants wired, test banner `v0.31.2` + `#61h`.

## Completed (v0.31.1) — Modular Component-Brain AI Architecture & 3-Phase Training Environment
- [x] **Component-Bound Brain Resolution (`creature_components.lua`, `creatures.lua`, `constants.lua`)**: Added structural `brainId`, `rewardProfile`, and `brainOverrides` schema fields, auto-derived `def.brains = { loco, combat, rewardProfile }`, disabled `tags.canJump` when `jumpSpeedMult = 0`, tagged `guard`/`bomber_probe` reward profiles.
- [x] **5 Modular Brains, 4-Float Intent Bus & Bundle Store (`nn_engine.lua`, `nn_sensors.lua`, `nn_component_sensors.lua`, `nn_component_bundle.lua`)**: Generalized `NNEngine` for arbitrary layouts; built `loco_walk` (`90->8`), `loco_fly` (`74->4`), `combat_ranged` (`52->8`), `combat_melee` (`40->7`), and `combat_bomber` (`44->7`) into `ai_components_v3.bin` (`24,590` params, `98,360` bytes) with Net2Net migration and `assertFrozenUnchanged`.
- [x] **3-Phase Modular Training Gym, Campaign `[F8]` & Watch Lab (`nn_component_trainer.lua`, `nn_trainer.lua`, `main.lua`)**: Phase 1 isolated 4-drill `A->B` locomotion, Phase 2 isolated combat vs frozen loco, Phase 3 alternating-freeze joint co-evolution (`FROZEN maxDelta=0.000000`, prior-anchor pull, 15% `A->B` retention), zero-shot variant benchmark, CLI flags (`--train-components`, `--fresh-components`, `--train-loco=N`, `--train-combat=N`, `--train-joint=N`, `--eval-components`, `--watch-components`), and `[F8]` campaign integration with `ai_brain_v2.bin` fallback.
- [x] **Trained, Fixed `#54`/`#60` & Added `#61` (`smoke_and_tests.lua`)**: Full clean 3-phase training (`171.4s`), `loco_walk` `arr=50%`, `loco_fly` `valFit +13.9 -> +212.1 (arr=50%, surv=100%, dmg=0%)`, `combat_ranged` Phase 2 peak `+196.9` (`dmg=32%`) & Phase 3 climb `+47.3 -> +86.0`, zero-shot variants `17%–33%` winrate; `--test` (`ALL TESTS PASSED!`), `--smoke-render` (`SMOKE RENDER OK`), `62` assets, `ai_brain_v2.bin` SHA-256 unchanged.

## Active Roadmap — Weapons, Explosives & Physics Arsenal
- **Pass 1 (`v0.30.0`) — Physical Blast Engine, Continuous Laser & 8-Weapon Arsenal [DONE]**:
  - [x] Physical Blast Wave engine (`src/entities/explosions.lua`): strict 1:1 energy split, radial falloff, solid-wall LOS occlusion, self-damage ON (with rocket-jump impulse), allies protected, `BRITTLE_ROCK` shatter, floating platform/loot impulse, chain-reaction warhead detonation.
  - [x] Rename legacy 0G bolt `"laser"` → `"plasma"` (`Plasma Blaster`) with automatic save migration & `forcedSub` alias.
  - [x] Continuous Beam Laser (`laser_beam`), Ricochet Disk Launcher (`ricochet`), Grenade Launcher (`grenade`), Rocket Launcher (`rocket`), Homing Missile Launcher (`homing`), Mine Layer (`mine`).
  - [x] Physics-tradeoff randomization matrix (`focusRoll`, `bounceRoll`, `fuseRoll`, `blastRadiusRoll`, `propellantRoll`, `triggerRoll`) + rendering, HUD & weapon rig support.
- **Pass 2 (`v0.30.1`) — Bomber Probe, AI Weapon Safety, Tutorial Weapon Rack & Updated AI Training Regime [DONE]**:
  - [x] Living Bomb (`bomber_probe` 100% Newtonian Probe variant that detonates on death or `0.45 s` proximity arm-fuse, `damageAll = true` chain reactions, `_detonated` guard).
  - [x] Full Raider/Guard AI parity for all 8 weapons (`PlayerCombat.updateContinuousBeam` + `fireWeaponForCreature`) with `AIController.isWeaponUnsafeClose` retreat.
  - [x] Interactive `[E]` Weapon Test Racks (all 8 archetypes) & `bomber_probe` encounter in Tutorial Playground.
  - [x] Updated Neural AI training regime (`120`-in / `14,596`-param Net2Net schema, all 8 weapons, Newtonian Probe fuel/refueling, `bomber_probe` across DAgger/ES/PFSP/Watch Lab, self-damage excluded from `damageDealt`).

## Completed (v0.30.6) — Complete Tutorial Redesign: 7-Stage Playable Prologue ("Proving Grounds")
- [x] **7-Stage Proving Grounds Generator & UI Style (`src/world/tutorial_mission_generator.lua`, `src/ui/ui_style.lua`, `src/entities/world_objects_renderer.lua`, `src/world/world_renderer.lua`, `src/world/hub_mechanics.lua`, `src/entities/world_simulator.lua`)**: Handcrafted bounded linear prologue (Crash Site → Firing Tunnel → Kinetic Courtyard → Overgrown Cliff & Canopy → Suit Calibration & Arsenal Bay → Sky Spire → Frontier Outpost) with smoking crashed Escape Pod, 4 animated sliding Bulkhead Doors, 5 glowing reward pedestals, optional 8-weapon bay rack, allied Guard + 4 `Lv.0` hostiles, Boss Vault, and Extraction Portal.
- [x] **Gradual Controller, Diegetic World Cues & Separation from Sandbox (`src/game/tutorial.lua`, `src/game/session.lua`, `src/game/interactions.lua`, `src/ui/ui_planet_hud.lua`, `src/ui/ui_screens.lua`, `main.lua`)**: Starts empty-handed, unlocks 1 system per stage with real rewards & Graduate Bonus (`+150 px`, `+1` stim), proximity-faded world keycaps, animated Stage 4 grapple arc, single frosted-glass top-center stage pill with progress dots, cinematic stage fades, quiet Sandbox (`Physics Sandbox & Shooting Range`), and minimal 4-step Campaign Wayfinder.
- [x] **Playthrough Tests & Verification (`smoke_and_tests.lua`)**: Rewrote `#60` (`runV306Tests`) for full Stage 1→7 playthrough, added Proving Grounds frame to `--smoke-render`, passed `--test` (`SHA_MATCH=True`), `--smoke-render`, `62` assets intact, `0` bad constants/gravity overrides, and synced all 5 docs.

## Completed (v0.30.5) — Code Sweep, Playability Bugfixes & Interactive First-Time Tutorial / Onboarding
- [x] **Code Sweep & Playability Fixes (`game_state.lua`, `item_factory.lua`, `interactions.lua`, `ui_planet_hud.lua`, `ui_cargo_panel.lua`, `ui_star_map.lua`, `ui_screens.lua`, `hub_generator.lua`, `test_arena_generator.lua`, `world_objects_renderer.lua`, `main.lua`)**: Preserved randomized gear rolls (`weightRoll`, `drawRoll`, `projMassRoll`) & `LASER_BEAM_EFFICIENCY` in `normalizeLoaded`, fixed Weapon Rack to target `player.activeSlot`, fixed HUD control hints/dynamic keybinds/3-button grapple badge, removed stale `"Reclamation"` UI/sign text, replaced hardcoded `34` camera offsets, and disabled sandbox Save (`F5` & Pause).
- [x] **Interactive Onboarding (`src/game/tutorial.lua`, `session.lua`, `ui_screens.lua`, `ui_star_map.lua`, `main.lua`)**: Stranger-first Title Screen (`Play Tutorial (Boot Camp — Recommended)`), 6-step interactive Boot Camp + Graduation Launch, 5-step Campaign First-Run Guide (`state.campaignGuideStep`, auto-skipped for veteran saves), world beacons & off-screen edge arrows, pulsing Verdant Prime `START HERE` marker, and `[F1]` Quick-Controls Help Card.
- [x] **Tests, Doc De-Bloating & Verification (`smoke_and_tests.lua`, `formulas.md`, `TODO.md`)**: Added `#60` (`runV305Tests`), de-bloated `formulas.md` into a zero-contradiction `v0.30.5` spec, passed `--test` (`SHA_MATCH=True`), `--smoke-render`, `62` assets intact, `0` bad constants/gravity overrides, `0` stale `Reclamation` strings, and synced all 5 docs.

## Completed (v0.30.4) — 3v3 Battlefield Weapon Balance & Squad Training
- [x] **Battlefield Physics Fixes (`projectiles.lua`, `player_combat.lua`, `ai_controller.lua`, `creature_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`)**: Friendly-safe warhead interception (`Factions.canDamage` + owner armed mine), gyro-stabilized rockets/homing (`ROCKET_GYRO_LIFT_RATIO = 0.65` + proportional steering), flying mine direct-hit detonation, and muzzle wall-clearance checks in `isWeaponUnsafeClose`.
- [x] **4-Pass 3v3 Battlefield Balance Calibration (`constants.lua`, `items_data.lua`, `item_factory.lua`)**: Compressed 672-battle mirrored 3v3 winrates from `16.7%–83.9%` → `39.9%–63.1%` (Classic) and `23.2%–83.3%` → `38.1%–61.3%` (Neural) while keeping baseline `gun` locked.
- [x] **3v3 Squad Training (`nn_trainer.lua`)**: Enabled `allowSquads` (~33% of standard episodes in `runGeneration` & `runDistillation`).
- [x] **Tests & Verification (`smoke_and_tests.lua`)**: Updated `#55(5)`, `#58(1)`, `#23b`, added `#59`, passed `--test` (`SHA_MATCH=True`), `--smoke-render`, `62` assets intact, `0` bad constants/gravity overrides, and synced all 5 docs.

## Completed (v0.30.3) — Upgraded Tutorial Playground, Beam Laser Rebalance & Audio Overhaul
- [x] **Beam Laser Rebalance & Zero 60 Hz Spam (`constants.lua`, `item_factory.lua`, `player_combat.lua`, `creature_ai.lua`, `guard_ai.lua`, `world_simulator.lua`, `nn_trainer.lua`)**: Applied `LASER_BEAM_EFFICIENCY = 0.65`, `LASER_BEAM_ATTENUATION = 0.0042 /px`, `0.30 s` thermal spool-up (`50% -> 100%`), `20%` Charge overheat lockout, `clearContinuousBeam`, and throttled `0.12 s` aggregated popups/audio/sparks.
- [x] **Audio Overhaul (`constants.lua`, `sounds.lua`, `asset_loader.lua`)**: Attenuated `MUSIC_VOLUME = 0.16`, `SFX_VOLUME = 0.35`, `0.18 * gain` synth scale; added `laser`, `beam`, `target_hit`, `warp`, `death`; added `SFX_MIN_INTERVAL` throttling in `AssetLoader.playSound`.
- [x] **Upgraded 9-Zone Tutorial Playground & Shooting Targets (`test_arena_generator.lua`, `enemy_spawner.lua`, `creature_ai.lua`, `loot_and_chests.lua`, `interactions.lua`, `world_objects_renderer.lua`, `ui_planet_hud.lua`)**: Added Zone 9 Live DPS Shooting Range (stationary, armored `Lv.6`, moving rail, AoE cluster), 5 respawnable `Lv.2` Zone 8 enemies (`4.0 s`), auto-restoring `BRITTLE_ROCK` (`8.0 s`), Respawn/Guard consoles, and quick-warp portals (`Spawn <-> Range`).
- [x] **Tests & Verification (`smoke_and_tests.lua`)**: Added `#58`, passed `--test` (`SHA_MATCH=True`), `--smoke-render`, `62` assets intact, `0` bad constants/gravity overrides, and synced all 5 docs.

## Completed (v0.30.2) — Code Sweep & Role-Specialized AI Training (Guard & Kamikaze Probe)
- [x] **Code Sweep & Deduplication (`main.lua`, `creature_ai.lua`, `guard_ai.lua`, `nn_trainer.lua`, `smoke_and_tests.lua`)**: Removed unused requires (`NNEngine`, `Factions`, `Formulas`, `CreatureMod`), extracted shared `NNTrainer.resolveCampaignStep`, fixed `AIPerception.solveAimAngle(..., world)`, updated stale comments/banners, and wrapped `#52f..#57` in `pcall` restoring `ai_brain_v2.bin` bit-for-bit.
- [x] **Guard Ally-Defense Priority (`constants.lua`, `nn_sensors.lua`, `ai_controller.lua`, `guard_ai.lua`, `nn_trainer.lua`)**: Implemented `Allies Alive > Stay Alive > Kill Enemies` across sensors (`nearAlly` ahead of `leashPost`, `ctx.players`), classic AI (`AIController.findEndangeredAlly` + `<= 40% HP` retreat), multi-unit arenas, DAgger `focusTarget` supervision, and exact lexicographic rewards.
- [x] **Kamikaze Probe Priority (`constants.lua`, `ai_controller.lua`, `creature_ai.lua`, `nn_trainer.lua`)**: Implemented `Max Enemy Dmg, Min Ally Dmg` via `AIController.computeBomberDiveGoal` (cluster centroid + lateral ally avoidance + voluntary fuse hold unless critically wounded), friendly-fire/wasted-death penalties, and zero death penalty on productive detonations.
- [x] **Trained & Verified (`ai_brain_v2.bin`)**: Phase 1 DAgger (`45` epochs: `valFit -182.2 -> +47.1`, aim `0.92 -> 0.01`) + Phase 2 Anchored ES (`20` gens: Step A peak `+55.0` / `ICE/MAG [Guard]: +372(46%)`, gate kept `valFit=+29.0`, `valDmg=32%`, `valWin=19%`, `score=+156.5`). Added `#57`, passed `--test` (SHA256 match `True`), `--smoke-render`, `62` assets intact, and synced all 5 docs.

## Active Roadmap — MMORPG Bones & Self-Hosted Multiplayer
- **Milestone 1 (`v0.29.0`) — MMO Economy, Social PvP & Unified Multi-Zone Server Core [DONE]**:
  - [x] Full-loot physical death (drop all equipped/backpack/stims, auto-equip zero-value physical starter kit, remove Reclamation/Impound completely; keep virtual pixels/debt & Hospital bill).
  - [x] Hub-localized physical Banks (`src/items/hub_bank.lua`) + paid inter-Hub item transfers (LY × bulk fee).
  - [x] Persistent MMO zones (physical shared loot & chests, enemy/chest respawn timers, tile delta logging, WoW-style tag/party XP & virtual pixel credit, physical `xp_orb` drops on non-player kills).
  - [x] Social Full-Loot PvP factions (PvP enabled everywhere by default; Party / Guild / Friends auto-disable friendly fire & body collision; `wantedLevel` & `grappleTargetMode` hooks).
  - [x] Multi-player simulation refactor (`ctx.players` everywhere) + `PlayerStore`, multi-zone `WorldManager` (lazy-load + hibernate + spatial interest query), and fixed `60 Hz` `ServerCore`.
- **Milestone 2 (Next) — Live ENet UDP Networking (Host+Play, Direct IP/LAN Join & Headless `--server`)**:
  - [ ] Versioned `src/net/protocol.lua` (sequenced input frames, reliable RPCs, `25 Hz` spatial interest-managed snapshots + tile deltas).
  - [ ] `src/net/server_net.lua` & `src/net/client_net.lua` on LÖVE built-in `enet` with Character Name + auto-generated client secret token + optional server join password.
  - [ ] Title Screen `Host Game` / `Join Server` UI, headless `love . --server` mode, remote player interpolation, and basic Party/Friend/Guild controls.
- **Milestone 3 (Future MMO Polish & Systems)**:
  - [ ] Client-side movement prediction + server reconciliation (using Milestone 2 input sequence hooks).
  - [ ] NPC crime witnessing, Wanted level, and Guard law enforcement (including Hub Guards).
  - [ ] Timed-out dropped loot policy (using `spawnedAt` timestamp on drops).
  - [ ] Grappling hook ally/enemy target toggle (`grappleTargetMode`).
  - [ ] "Beam to Friend" / Party Ship travel convenience.

## Completed (v0.29.1) — 100% Newtonian Probes & Physics-Integrity Guards
- [x] **Newtonian Thrusters, Gravity ON & Independent Fuel (`constants.lua`, `enemy_spawner.lua`, `ai_controller.lua`, `creature_ai.lua`, `nn_trainer.lua`)**: Enabled `gravityScale = 1.0`, removed all `gravityOverride = 0` AI shortcuts, replaced velocity snapping with circularly-capped `Physics.addForce` thrusters, and added fixed stat-independent `FLY_FUEL_MAX = 10.0` fuel tank with thrust-proportional burn, controlled landing descent, and grounded refueling.
- [x] **Zero Jump Cushioning & Visuals (`creatures.lua`, `creature.lua`, `skeleton_rig.lua`, `skeleton_renderer.lua`, `world_objects_renderer.lua`)**: Set Probe `jumpSpeedMult = 0`, returned `0` from `getCollisionCushionSpeed()` for flying/non-jumping creatures, tilted chassis & rendered exhaust plumes from real thrust, and added compact fuel bar when below full.
- [x] **Automated Physics-Integrity Policy Guards & Docs (`smoke_and_tests.lua`, `AGENTS.md`)**: Updated `#52c`, added `#54` (Newtonian Probe suite + `Creatures.LIST` policy guard + static `gravityOverride = 0` scan), added **Physics-First Creature Checklist** to `AGENTS.md`, passed `--test` + `--smoke-render`, verified `ai_brain_v2.bin` & `62` assets intact, and synced all 5 docs.

## Completed (v0.28.6) — True Negative Enemy Levels (Displayed as Lv.0)
- [x] **Continuous Negative-Level Scaling (`formulas.lua`, `creature.lua`, `item_factory.lua`)**: Removed `math.max(0/1, ...)` level/stat clamps, scaled unarmored negative-level geared creatures via `innateScale = 2^(level/10)`, preserved `speed <= baseWalkSpeed` via `effectiveNakedMass`, and guarded `armorMass >= 0`.
- [x] **Spawner & Verdant Prime (`enemy_spawner.lua`, `starter_planet_generator.lua`)**: Allowed negative levels in `levelFromTargetPower`, `makeStandardEnemy`, `makeBossEnemy`, `distributeTokens`, and `ensureAffordableWeapon`; set Verdant Prime standard enemies to `Lv.-2` (shown as `Lv.0`) and Starter Vault Guardian to `Lv.1`; kept Landing Guards & player loot `>= Lv.1`.
- [x] **Lv.0 Tooltips & Verification (`world_objects_renderer.lua`, `ui_planet_hud.lua`, `smoke_and_tests.lua`)**: Added `Creature.displayLevel` and applied it to enemy/guard/boss HUD and item tooltip formatters; updated `#52m`, added `#52o` (banner `v0.28.6`), passed `--test` + `--smoke-render`, confirmed `ai_brain_v2.bin` & `62` assets intact, and updated all 5 docs.

## Completed (v0.28.5) — Grouped Gravity Walls & Zero Bouncy-Wall Grapple Snags
- [x] **Grouped Gravity Walls (`world_grid.lua`, `physics.lua`)**: 4-way orthogonal BFS groups contiguous `GRAV_PULL_WALL` and separately `GRAV_PUSH_WALL` tiles so each group emits a single centroid-originated field with `sqrt(count)` strength scaling (zero per-tile gravity); `WorldGrid.setTile` invalidates `world._gravWallGroups`.
- [x] **Zero `BOUNCY_WALL` Grapple Snags (`physics.lua`, `grappling_hook.lua`, `ai_controller.lua`)**: Added `isTileBiteableSolid` / `isPointNearBiteableSolid`, `pivots[i].bouncy` tagging & clean pop on retraction, `onBiteableGround` / `hitBiteableWall` separation, bouncy floor bounce during haul, and biteable-only checks in `checkHookSnag`, `engageBite`, and AI corner snags.
- [x] **Tests, Verification & Docs (`smoke_and_tests.lua`)**: Added `#52n` (banner `v0.28.5`), passed `--test` + `--smoke-render`, confirmed `ai_brain_v2.bin` & `62` assets intact, and updated all 5 docs.

## Completed (v0.28.4) — Code Sweep, Enemy Level Nerf (-3) & Fixed Starter Planet ("Verdant Prime")
- [x] **Code Sweep (`game_state.lua`, `lighting_renderer.lua`, `world_renderer.lua`, `main.lua`, `smoke_and_tests.lua`)**: Removed dead weapon `hookMass` migration, hardcoded `-34` flashlight origin & `40` depthFade, dead `alt = false`, and 4 dead `invuln = 0` lines; 74-file static audit clean.
- [x] **Set Enemies 3 Levels Back (`constants.lua`, `enemy_spawner.lua`)**: Added `Constants.CREATURE_LEVEL_OFFSET = -3` (floored at `Lv.1`) plus `levelOverride` support while keeping `Player == Creature` policy intact.
- [x] **Fixed Starbound-Inspired Starter Planet (`starter_planet_generator.lua`, `planet_generator.lua`, `galaxy_map.lua`, `ui_star_map.lua`)**: Cell `(1, 0)` always generates byte-identical **Verdant Prime** (`planetSeed = 10001`) using 5 reusable primitives (`composeHeightProfile`, `paintStrata`, `carveNaturalTunnel`, `stampBlueprint`, `scatterClumpedFlora`), 7 sectors, 6 portals, `Lv.1` creatures, and `Lv.4` Starter Vault Guardian.
- [x] **Tests, Verification & Docs (`smoke_and_tests.lua`)**: Added `#52m` (banner `v0.28.4`), passed `--test` + `--smoke-render`, confirmed `ai_brain_v2.bin` & `62` assets intact, and updated all 5 docs.

## Completed (v0.28.3) — Six Physics, Grapple, Platform, Guard Jetpack, Bombardment & RMB Camera Fixes
- [x] **Exact Floating-Platform Grapple Offset & Lift-Off (`physics.lua`, `grappling_hook.lua`, `floating_platforms.lua`)**: Added `Physics.getTargetAttachPoint` with `targetOffsetX`/`targetOffsetY` + full AABB bite on floating platforms; set landing tolerance to `0` while winching/jetpacking off a platform.
- [x] **Tap-`*HOOK` Smooth Retract (`physics.lua`, `grappling_hook.lua`)**: Added `GrapplingHook.beginRetract` + non-snagging `tether.forceRetract` so tapping `*HOOK` unhooks and retracts cleanly around pivots without vanishing or re-biting.
- [x] **AI Jetpack Throttle & Bombardment Apex (`ai_controller.lua`, `projectiles.lua`, `nn_trainer.lua`)**: Capped AI jetpack climb at `-0.95 * jumpVel` with `35%` braking fuel reserve; kept `grav ~= 0` ballistic shells alive through `< 50 px/s` apexes for offscreen bombardment.
- [x] **RMB Smooth Cursor Camera Look & Tests (`constants.lua`, `session.lua`, `main.lua`, `smoke_and_tests.lua`)**: Exponential pan/return camera offset on RMB hold/release with aim/player offset parity, added `#52l` (banner `v0.28.3`), passed `--test` + `--smoke-render`, confirmed `ai_brain_v2.bin` & `62` assets intact, and updated all 5 docs.

## Completed (v0.28.2) — Tutorial Playground, Climbable Walls Course & Gun/Aim Fixes
- [x] **Fix Tutorial Loadout & Branding (`session.lua`, `ui_screens.lua`, `interactions.lua`)**: Unlocked `maxWeaponSlots = 2`, set deterministic `GEAR_RANDOM_ROLL_MEAN` on Gun (`v0 ≈ 1,361 px/s`), Laser (`v0 ≈ 1,291 px/s`), and `"tether"` Longline Tether (`range = 350 px`), and renamed UI/toasts to **Tutorial Playground**.
- [x] **Exact Shoulder Aiming (`main.lua`)**: Replaced hardcoded `sh * 0.5 - 8` with `computeAimAngle(player, sw, sh)` matching exact standing/crouched shoulder screen Y.
- [x] **Climbable Walls & Two-Line Tutorial Plaques (`test_arena_generator.lua`, `world_objects_renderer.lua`)**: Added Zone 2 (`x = 41..68`) with 4/6/8-tile walls + overhead ceiling arch, shifted Zones 3–8 (`+28` tiles, `ARENA_RIGHT_X = 193`), and added `sign.subtext` two-line tutorial plaques across all 9 signs.
- [x] **Tests, Verification & Docs (`smoke_and_tests.lua`)**: Updated banner to `v0.28.2`, expanded `#42`, updated `#52i` to Zone 8 (`x = 176`), passed `--test` + `--smoke-render`, confirmed `ai_brain_v2.bin` & `62` assets intact, and updated all 5 docs.

## Completed (v0.28.1) — Exact 3-Button Grappling Hook Controls (Zero Auto-Reel)
- [x] **Remove All Auto-Reeling (`physics.lua`)**: Renamed `tether.retracting` → `tether.reelingHook`, replaced open-claw `maxLength` auto-retract with taut two-body radial + stretch-correction constraint, and gated snag-on-haul on `tether.clawOpen`.
- [x] **Pure 3-Button Player Controls & HUD (`grappling_hook.lua`, `ui_planet_hud.lua`)**: Merged unhooked update into `updateUnhooked`, renamed `engageBiteOrRetract` → `engageBite` (zero auto-reel on `*HOOK` release), bound `*UP` to haul/winch and `*DOWN` to extend-only-when-hooked, and added `[REELING...]` HUD status.
- [x] **AI Parity & Verification (`ai_controller.lua`, `smoke_and_tests.lua`)**: Migrated AI to `tether.reelingHook` (explicit haul only for passed retract anchors or missed taut hooks), updated `#33` & `#52k` (banner `v0.28.1`), passed `--test` + `--smoke-render` + static audit, and updated all 5 docs.

## Completed (v0.28.0) — Physical Ballistic Grappling Hook, Corner-Wrapping Rope & Space-Only Jump
- [x] **Persistent Weighted Hook Projectile (`physics.lua`, `constants.lua`, `item_factory.lua`, `game_state.lua`)**: `hookMass`, Newton's 3rd Law recoil, `world.gravity`, drag, tile fields, bounce, friction, zero disappearing on hit, and two-body max-range constraint.
- [x] **Hold-MMB-for-Bounce / Release-for-Bite & Corner-Wrapping Rope (`physics.lua`, `tiles.lua`, `grappling_hook.lua`)**: Closed claw bounces/slides & passes retract anchors; open claw bites solid walls/ceilings/floors (`BOUNCY_WALL` always bounces) & snags ledges/anchors/platforms/enemies; dynamic convex corner wrapping/unwrapping lets humanoids climb over tall walls.
- [x] **Space-Only Jump & Shared Rope Rendering (`main.lua`, `grappling_hook.lua`, `world_objects_renderer.lua`, `nn_trainer.lua`)**: `Space` strictly jumps/vaults (even while holding `W`); `W`/`S` strictly reel/extend; ballistic arc preview + `drawTetherPolyline` across Player, Guards, Enemies, and Watch Lab.
- [x] **AI Wall-Clearance Lob & `v0.28.0` Tests (`ai_controller.lua`, `nav_graph.lua`, `smoke_and_tests.lua`)**: Wall-aware lob angle + wall-top vault; updated `#5`/`#32`/`#33`/`#49b` and added `#52k` (Player & AI climbing a 160 px solid wall); `--test` + `--smoke-render` + static audit passed; all 5 docs updated.

## Completed (v0.27.2) — Comprehensive Codebase Sweep
- [x] **Bounded `noWrap` `WorldGrid` & `NavGraph` Isolation**: Out-of-bounds `getTile` returns `ROCK`, `getBackground` returns `0`, `setTile`/`setBackground` no-op; `NavGraph` stores `world`/`noWrap` and clamps chunks with zero opposite-wall wrap edges.
- [x] **Guard & Enemy Weapon-Energy Legality**: Shared `ensureAffordableWeapon` guarantees geared enemies and high-level Landing Guards (`Lv.11..35+`) always spawn with `weapon.energy <= maxEnergy * 0.90`.
- [x] **Full Combat, Multi-Pellet/Pierce, Fire-Rate & Variable-Gravity Parity**: Seam-wrapped `muzzleX`, `GuardAI` multi-pellet/spread/drag/pierce/blast/`lastAttacker` parity, `CreatureAI` `pierce`/`blast`/`weapon.rate` parity, and `(world and world.gravity) or Constants.GRAVITY` across all combat, aim, jump, and point-physics solvers.
- [x] **World-Aware Hygiene & Doc Sync**: Threaded `world` through all remaining `WorldGrid` calls across all 73 `.lua` files (`0` missing runtime args), removed dead `NPC_TINTS` and 2 unused locals, fixed stale Excel/drag comments, added test `#52j`, passed `--test` + `--smoke-render`, and refreshed all 5 docs.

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
