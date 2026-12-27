# Alignment — Starstrider // Corporate Frontier (v0.27.1 Baseline)

## Core Vision
A brisk, legible 2D sci-fi action-platformer & frontier-economy roguelite built in pure Lua / LÖVE 2D (LuaJIT, zero build step), anchored by one unified Newtonian physics engine, mathematically symmetric `2^(1/10)` progression, and a unified 4-stage AI architecture with an optional LuaJIT FFI Deep Recurrent Neural Lab.

## Locked Physics & Combat Invariants (NON-NEGOTIABLE)
- **Universal Creature Symmetry (Player == Creature Policy)**:
  - The Player is no different from any other creature in any physical or environmental regard except being piloted by a human.
  - **Zero Player Invulnerability**: Neither the Player nor any other creature has post-hit invulnerability frames. Every creature shares ONE `Creature:tickTimers(dt)`, ONE `Creature:takeDamage` (zero `invuln`), ONE `Creature:takeCollisionDamage` (zero artificial collision cooldown — every real impact pays its kinetic energy), and ONE `Creature:applyHazardContact` (`HAZARD_TICK_COOLDOWN = 0.65s` throttling spike ticks only, never blocking bullets).
  - **One Shared Horizontal Motor & Recoil Solver**: Player and all AI share ONE `Physics.applyCreatureHorizontalMotor` (ground accel, crouch-bracing, recoil-slide motor lock, air steering, and mid-air slingshot momentum conservation) and ONE `Creature:computeGroundBraceImpulse` / `Creature:applyRecoilImpulse` (across Player, Raiders, Omega Boss, Guards, and Neural Lab fighters). Raiders match Players 1:1 (`walkSpeedMult = 1.0`).
  - **Zero `PLAYER_*` or `ENEMY_*` Constants**: All creatures share `CREATURE_GROUND_ACCEL` (`1180`), `CREATURE_GROUND_FRICTION`, `CREATURE_AIR_ACCEL`, `CREATURE_AIR_BRAKE`, and `HUMANOID_*` crouch/shoulder geometry, with explicit justified per-species multipliers (`groundAccelMult`, `walkSpeedMult`, `jumpSpeedMult`) in `creatures.lua` (e.g., 4-legged Stalker `1.15×` accel/speed, `1.10×` jump).
- **Strict AR Mass Separation & Weighted Inventory (Zero Free Hoarding)**:
  - `AR = AR_BASE * (totalArmorQuality / (penetration + totalArmorQuality)) * (nakedPlusArmorMass / MASS_BASE)`
  - `nakedPlusArmorMass = baseMass + equippedArmorMass` **ONLY** — weapon, grapple, jetpack/glider pack, and backpack mass **NEVER** count toward `AR`.
  - `totalPhysicsMass` (`self.mass`) = `nakedPlusArmorMass + nonArmorEquipmentMass + backpackMass` drives movement speed, jump velocity, acceleration, recoil, knockback inertia, grapple tension, and collision KE.
  - **Every Carried Item Has Mass**: `nonArmorEquipmentMass` includes the active weapon, all holstered/inactive hotbar weapon slots, pack, and grapple; `backpackMass` includes all backpack items PLUS all carried Health Stims (`STIM_MASS = 0.5 kg` each -> 1,000 stims = 500 kg of real encumbrance, zero AR inflation).
  - `Damage(final) = (rawDamage * damageFraction) / AR`, rolled `50%–150%` post-mitigation.
- **Universal Mass-Aware Newtonian Drag (`a_drag = F_drag / mass`)**:
  - **Bodies (`physics.lua`)**: Linear + quadratic drag scales inversely with `body.mass` (`MASS_BASE / body.mass`).
  - **Projectiles (`projectiles.lua`, `nn_trainer.lua`)**: Implicit quadratic drag scales inversely with `proj.projMass` (`baseProjMass / projMass`), so heavier slugs conserve proportionally more momentum through air.
  - **Point Bodies (`physics.lua:stepPoint`)**: Drag scales inversely with `point.mass` when set.
- **Pure Newtonian Movement & Energy Conservation**:
  - Zero velocity caps, zero speed/jump floors, zero knockback stun.
  - Movement & jump speeds derive directly from actuator work: $v = \sqrt{2 E \cdot 2^{\text{str}/10} / M_{\text{total}}}$.
  - Weapon recoil & projectile speed solve simultaneously via `Formulas.solveShotRecoilAndSpeed` (exact 1:1 momentum + energy conservation). Grounded bracing scales with walking momentum (`mass * walkSpeed`) and crouch (`2.5×`).
  - Projectile knockback acts along true 2D relative velocity `(relVx, relVy)` using inelastic energy split $x = M_t / (M_p + M_t)$ (direct HP) and $y = M_p / (M_p + M_t)$ (knockback KE).
  - All non-overhead collisions (floors, walls, and side creature rams) are cushioned by `Creature:getCollisionCushionSpeed()` (`jumpVel * SAFE_LANDING_JUMP_MULT`), while overhead impacts (ceiling slams and head stomps) remain un-cushioned (`safeSpeed = 0`); hard floor bounces damp horizontal KE by exact Jump Work ($v_x' = \sqrt{\max(0, v_x^2 - v_{\text{jump}}^2)}$); holding Jump injects Jump Work into upward rebound KE ($v_y' = -\sqrt{(e v)^2 + v_{\text{jump}}^2}$).
  - Realistic per-tile material restitution (`DIRT 0.10` → `METAL 0.52`, `BOUNCY_WALL 1.0`) combined via $e = \sqrt{e_1 e_2}$, with `(1 - e^2)` converting to collision damage (ignored if post-AR damage `< 5% maxHP`).
- **Exponential Planet-Level Tile & Hazard Scaling (`worldLevelScale = 2^((planetLevel - 1) / 10)`)**:
  - Hazards scale raw damage, penetration, and repulsion work exponentially by `worldLevelScale`.
  - Gravity Push/Pull wells & walls, Updraft thermal vents, Viscous Tar, Mag-Rails, Brittle Rock break energy, and Floating Platform mass/springs/damping all scale by `worldLevelScale` so world mechanics stay proportional to heavy high-level armor.
- **Pendulum Grappling Hook & Traversal Packs**:
  - Velocity-space tether solver (`Physics.step`, zero position teleportation): solid walls latch on impact; platforms, `GRAPPLE_BG`, and `TREE_TRUNK` latch on retraction; enemies support two-body Newtonian tethers.
  - **Grapple Scaling Tradeoff**: Cable `range` (length) does **not** scale with level (strictly randomized, `GRAPPLE_MIN_RANGE = 160 px`); `pullForce` and `pullSpeed` scale with level (`2^(L/10)` / `sqrt(2^(L/10))`) **divided by length ratio**; `swingForce` scales with level (`2^(L/10)`).
  - **Traversal Packs**: Both `Jetpack` (`thrustForce`) and `Glider` (`liftCoeff` & `dragCoeff`, preserving L/D ratio) scale with `2^(L/10)` so level-matched packs lift level-matched armor. Player and AI share one canonical `Physics.applyGliderAerodynamics` function.

## Progression, Gear Randomization & Economy
- **Symmetric 2×2 Attributes (`2^(points / 10)` per dimension)**: `vit` (HP), `str` (move/jump work), `bat` (max Charge & continuous `Charge / 6` regen), `acc` (`CR = 2^(acc/10) - 1`, `CritChance = CR/(CR+1)`, `CritMult = CR+2`).
- **Gear Scaling & Randomization (`Uniform(1, 5) / 3` -> `0.33x..1.67x`)**:
  - **Fixed with Level**: `armorQuality` (`bonusArmorQuality`) and `weaponPenetration` (`bonusPenetration`).
  - **Level-Scaled (`2^(L/10)`) + Randomized**: `armor.mass`, `weapon.chargeCost` (multiplied by `shotCooldownSec` / divided by `shotsPerSec`), `weapon.projMass`, and `weapon`/`grapple`/`pack` physical `mass`.
  - **Randomized (Independent of Level)**: `weapon.shotsPerSec` (`firingRate`) and `grapple.range`.
  - **Symmetric Weapon Animation**: Both Player and AI scale windup and post-shot recovery proportionally with `shotCooldownSec` (`weapon.rate`).
- **Equal-Power Creature Rule & Pure-Lua Config**: All tunable constants (`constants.lua`), pure formulas (`formulas.lua`), and creature definitions (`creatures.lua`) live in pure Lua with zero build steps and zero magic numbers. Every non-`1.0` creature multiplier requires an explicit written `justification`.
- **5-Step Pareto Loot Pipeline & Corporate Economy**: `RewardBudget = Power = DPS * EHP` (normalized to `25` at Lv.1), `Uniform(0, 1) * Pareto(alpha = 2.0)` (`E = 1.0`), 100% vendor buy / 50% loot-charge / 25% salvage, unified instant `LY` ship fuel, and Corporate Hospital debt (`150 px`, `5% / 60s`).

## AI Architecture & Neural Lab
- **1 Shared 4-Stage Brain**: `Sensors (ai_perception.lua)` -> `Memory & Utility (ai_brain.lua)` -> `Pre-baked NavGraph A* (nav_graph.lua)` -> `Player-Equivalent Virtual Controller (ai_controller.lua)`.
- **Pure LuaJIT FFI Universal Continual-Learning Neural Lab (`nn_engine.lua`, `nn_sensors.lua`, `nn_trainer.lua`)**: `116 -> 44 (RMSNorm) -> GRU32 + 116->12 Residual Skip -> 12` (`14,372` float32 params, `57,488` bytes), strictly bounded to `1920x1080` player-parity vision (`+/-960 x +/-540`). Features named input/output schemas + function-preserving Net2Net cross-patch surgery (`migrateWeights`, `maxAbsDiff = 1.04e-07` on `v0.27 -> v0.28` expansion), prior-anchored continual learning (`--patch-train=N` with elastic anchor pull, variance floor, and online anchor replay), species-/biome-/weapon-agnostic continuous physical sensors + pit/head-overhang feelers, ecological drive conditioning (`hunt / survive / forage / social`) + multi-entity awareness, neuron-aligned BLX-α neuro-genetic breeding (`breedWeights`, `breedGenome`), Two-Phase DAgger (`--distill-epochs=N`) + deterministic-CRN anti-pacifist OpenAI ES + PFSP League Self-Play across 8 arena archetypes, variable `0.50G..1.55G`, Lv.1..25, and 6 morphologies (incl. `guardian` & procedural `hybrid` mutants). Deployed live on `[F8]` across Raiders, Stalkers, Drones, Vault Guardians, and Guards.
