# Starstrider — Canonical Formula & Invariant Specification (v0.32.0)

This document is the **single mathematical source of truth** for **Starstrider // Corporate Frontier** (`src/config/constants.lua` & `src/config/formulas.lua`). Zero magic numbers, zero velocity caps, zero speed/jump floors, and zero `PLAYER_*`/`ENEMY_*` constants.

---

## 1. Core Baseline Constants (`src/config/constants.lua`)
- **Vitals & Energy**: `VITALITY_BASE = 1`, `HP_PER_VITALITY = 100` (`HP_BASE = 100`), `BATTERY_BASE = 1`, `CHARGE_PER_BATTERY = 100` (`CHARGE_BASE = 100`), `CHARGE_REGEN_RATIO_PER_SEC = 1/6` (continuous, never pauses while firing).
- **Mass, Armor & Penetration**: `MASS_BASE = 100 kg`, `ARMOR_QUALITY_BASE = 1`, `PENETRATION_BASE = 1`, `AR_BASE = 2`, `ITEM_MASS_PER_BULK = 2 kg/bulk`, `STIM_MASS = 0.5 kg`.
- **1:1 Joule-to-Damage Conversion**: `JOULES_PER_CHARGE = 750,000`, `DAMAGE_PER_JOULE = 0.000003`, `AVERAGE_FIGHT_DURATION = 3`, `TARGET_HIT_INTERVAL = 1.0 s`, `WEAPON_RAW_DPS_BASE = 75.0` (`(100/3) * 750,000 * 0.000003`).
- **Damage Roll Bounds**: `DAMAGE_ROLL_MIN = 0.50`, `DAMAGE_ROLL_MAX = 1.50` (mean `1.00`, applied post-mitigation).
- **Ballistics & Drag (Pure Quadratic, `linearDrag = 0`, inverse-mass scaled)**: `BALLISTIC_MASS = 27`, `BALLISTIC_DRAG_COEFF = 0.0005` (`grav = world.gravity * gravityScale`, default `1140 px/s²`); `LASER_MASS = 30`, `LASER_DRAG_COEFF = 0.00084` (`gravity = 0`, restored in `v0.31.4`); `BODY_QUADRATIC_DRAG = 0.0005`, `BODY_STOKES_DRAG = 0.3`; `PROJECTILE_MIN_SPEED = 50 px/s` (zero-G energy bolts only; `grav ~= 0` shells persist through apex).
- **Movement, Posture & Restitution**: `WALK_SPEED_BASE = 175 px/s`, `JUMP_SPEED_BASE = 390 px/s`, `SAFE_LANDING_JUMP_MULT = 1.15`, `CREATURE_GROUND_ACCEL = 1180`, `HUMANOID_STANDING_HEIGHT = 52 px`, `HUMANOID_CROUCH_HEIGHT = 30 px`, `HUMANOID_STANDING_SHOULDER_Y = -34 px`, `HUMANOID_CROUCH_SHOULDER_Y = -20 px`, `HUMANOID_CROUCH_SPEED_RATIO = 0.45`, `HUMANOID_CROUCH_BRACING_MULT = 2.5`, `BODY_RESTITUTION = 0.20`, `TILE_WALL_MASS = 1,000,000 kg`.
- **Material Restitution (`Tiles.RESTITUTION`)**: `DIRT = 0.10`, `TURF = 0.14`, `ROCK = 0.34`, `RUIN = 0.38`, `CATWALK = 0.44`, `DOOR_CLOSED = 0.50`, `METAL = 0.52`, `BOUNCY_WALL = 1.0`.
- **Recoil & Ship Fuel**: `GROUND_RECOIL_BRACE_MULT = 1`, `RECOIL_MOMENTUM_SCALE = 1`; `SHIP_FUEL_START = 30 LY`, `SHIP_MAX_FUEL_BASE = 40 LY`, `SHIP_FUEL_TANK_UPGRADE_STEP = 25 LY`, `BASE_FUEL_COST = 2 LY`.
- **Audio & Tutorial Playground**: `MUSIC_VOLUME = 0.16`, `SFX_VOLUME = 0.35`, `SFX_MIN_INTERVAL = { hit = 0.06, beam = 0.11, explosion = 0.08, target_hit = 0.05 }`, `TEST_ARENA_RESPAWN_SECONDS = 4.0`, `TEST_ARENA_TARGET_RESPAWN_SECONDS = 2.5`, `TEST_ARENA_BRITTLE_RESPAWN_SECONDS = 8.0`.
- **RMB Camera Look-Ahead**: `CAMERA_LOOK_SPEED = 4.5 /s`, `CAMERA_RETURN_SPEED = 7.5 /s`, `CAMERA_LOOK_MAX_X = 480 px`, `CAMERA_LOOK_MAX_Y = 300 px`, exponential smoothing $\alpha = 1 - e^{-k\,\Delta t}$.

---

## 2. Attributes, Armor Rating & Encumbrance
- **Symmetric 2×2 Attribute Multiplier**: $M(p) = 2^{p / 10}$ for `vit` (HP), `str` (move/jump actuator work), `bat` (max Charge & continuous `maxCharge / 6` regen), and `acc` (Crit Rating).
- **Exact Accuracy Crit Identity**:
  $$\text{CR} = 2^{\text{acc}/10} - 1, \qquad \text{CritChance} = \frac{\text{CR}}{\text{CR} + 1}, \qquad \text{CritMult} = \text{CR} + 2, \qquad \mathbb{E}[\text{DmgMult}] = 2^{\text{acc}/10}$$
- **XP Threshold**: $\text{XP}_{\text{next}}(L) = \lfloor 100 \cdot 2^{(L - 1) / 5} + 0.5 \rfloor$ (`+1` Stat Point per level).
- **Strict AR Mass Separation**:
  - `nakedPlusArmorMass = baseMass + equippedArmorMass` **ONLY** counts toward `AR`.
  - `totalPhysicsMass = nakedPlusArmorMass + nonArmorEquipmentMass + backpackMass` (includes active/holstered weapons, grapple, pack, backpack items, and all carried stims at `0.5 kg` each) drives kinematics, recoil, knockback, grapple tension, and collision KE.
  $$\text{AR} = \text{AR\_BASE} \cdot \frac{Q_{\text{total}}}{\text{Pen} + Q_{\text{total}}} \cdot \frac{\text{nakedPlusArmorMass}}{\text{MASS\_BASE}}, \qquad \text{Damage}_{\text{final}} = \frac{\text{rawDamage} \cdot \text{damageFraction}}{\text{AR}} \cdot U(0.50, 1.50)$$
- **Gear Scaling & Randomization (`Uniform(1, 5) / 3` -> `0.33×..1.67×`, preserved across saves via `weightRoll`, `drawRoll`, `projMassRoll`)**:
  - Fixed with level `L`: `armorQuality = (2^(L/10) - 1) * ARMOR_QUALITY_BASE`, `penetration = (2^(L/10) - 1) * PENETRATION_BASE`.
  - Level-scaled + randomized: `armor.mass`, `weapon.chargeCost`, `weapon.projMass`, and item physical `mass` (`2^(L/10)`).
  - Randomized independent of level: `weapon.shotsPerSec` (`firingRate`), `grapple.range` (`>= 160 px`).
- **Negative Enemy Levels**: `CREATURE_LEVEL_OFFSET = -3` with zero `Lv.1` simulation floor for procedural enemies (`2^(L/10)` smooth scaling; `Verdant Prime` spawns `Lv.-2` foes & `Lv.1` Guardian). Tooltips/HUD display `max(0, floor(level))` via `Creature.displayLevel`. Player loot, vendor stock, and Landing Guards remain `>= Lv.1`.

---

## 3. Newtonian Kinematics, Collisions, Recoil & Grappling Hook
- **Actuator Speeds & Jump Work**: $v_{\text{walk}} = \sqrt{2 E_{\text{move}} / M_{\text{total}}}$, $v_{\text{jump}} = \sqrt{2 E_{\text{jump}} / M_{\text{total}}}$.
- **Exact 1:1 Shot Recoil & Muzzle Speed**: `Formulas.solveShotRecoilAndSpeed` conserves momentum and kinetic energy simultaneously; grounded bracing scales with walking momentum (`mass * walkSpeed`) and crouch (`2.5×`).
- **Per-Weapon Windup & Recovery Animation (`v0.31.4`)**:
  - Discrete weapons (`gun`, reverted `plasma`, etc.): `T_windup = 0.50 * rate`, `T_recovery = 0.50 * rate` (`WEAPON_WINDUP_FRACTION = 0.50`, `WEAPON_RECOVERY_FRACTION = 0.50`).
  - **Beam Laser (`laser_beam`)**: Dedicated `LASER_BEAM_WINDUP = 1.25 s` pre-ignition telegraph (targeting sightline + capacitor charge FX, `0` dmg / `0` Charge while charging, cancels cleanly on release/LOS loss) → instant `100%` power continuous `1.8×` Charge-burst (`LASER_BEAM_CHARGE_MULT = 1.8`, `LASER_BEAM_EFFICIENCY = 1.0`, `LASER_BEAM_ATTENUATION = 0.0014`, `LASER_BEAM_RESTART_CHARGE_RATIO = 0.25`). Shared identically by Player, Raiders, Guards, and Neural Lab.
- **Exact Gun vs. Beam Laser Physics Comparison (`Lv.0`, $S_0 = 1.0$, mean roll `3/3`, unarmored `100 kg` grounded standing shooter `J_brace = 17,500` & `100 kg` target `AR = 1.0`)**:
  - `gun`: `0.50 s` WU (`1.0/s` discrete), `33.3 C/s`, `1.00` eff., `93.5%` KE × `78.74%` HP (`73.6%` net grounded; `62.0%` air), $e^{-2(0.0005)d}$ (`100 / 74.1 / 54.9 / 40.7 / 30.1%` at `0/300/600/900/1200 px`), HP DPS `55.2 / 40.9 / 30.3 / 22.4`.
  - Old `laser_beam` (`v0.30.4`–`v0.31.2`): `0.00 s` WU (`0.30 s` spool), `33.3 C/s`, `0.50` eff. (`-50%` nerf), `100%` net (0 recoil/KB), $1/(1+0.0049\,d)$ (`100 / 40.5 / 25.4 / 18.5 / 14.5%`), HP DPS `37.5 / 15.2 / 9.5 / 6.9` (`-69%` @`600 px`).
  - **New `laser_beam` (`v0.31.4`)**: `1.25 s` WU (0 dmg / 0 C while charging), `60.0 C/s` (`64.3 C/s` Lv.1) while held, `1.00` eff., `100%` net (0 recoil/KB, instant `0 ms`, `0` spread, max `1200 px`), $1/(1+0.0014\,d)$ (`100 / 70.4 / 54.3 / 44.2 / 37.3%`), active HP DPS `135.0 / 95.1 / 73.4 / 59.7` (`~43.2 HP/s` full-cycle avg @ `300 px`: `2.30 s` burn + `1.50 s` recharge + `1.25 s` WU = `5.05 s`, vs Gun `40.9 HP/s`).
- **Inelastic Impact Split**: Along true 2D relative velocity $(\vec{v}_{\text{proj}} - \vec{v}_{\text{target}})$, $x = M_t / (M_p + M_t)$ goes to direct HP and $y = M_p / (M_p + M_t)$ converts to knockback KE ($v_{\text{kb}} = \sqrt{2 E_{\text{kb}} / (M_t \cdot \text{DAMAGE\_PER\_JOULE})}$).
- **Collisions & Restitution**: $e_{\text{eff}} = \sqrt{e_1 e_2}$, `rawDmg = 0.5 * m1 * v_eff^2 * DAMAGE_PER_JOULE * (m2 / (m1 + m2)) * (1 - e_eff^2)`. Non-overhead impacts (floors, walls, side rams) are cushioned by `Creature:getCollisionCushionSpeed()` (`jumpVel * 1.15`; `0` for flyers); overhead impacts (ceilings, stomps) use `safeSpeed = 0`. Scuff filter ignores mitigated collision damage `< 5% maxHP`. Creature-vs-creature impacts use closing speed $v_{\text{close}} = (\vec{v}_A - \vec{v}_B) \cdot \hat{n} > 0$. Hard floor bounces on legged creatures damp horizontal KE by exact Jump Work $W_{\text{jump}} = \frac{1}{2} m v_{\text{jump}}^2$; holding Jump injects Jump Work into upward rebound KE.
- **Physical Ballistic Grappling Hook (3-Button Controls, Zero Auto-Reel, Zero `BOUNCY_WALL` Snags)**:
  - `hookMass = max(1.0, itemMass * 0.50)`, `GRAPPLE_HOOK_RESTITUTION = 0.35`, `GRAPPLE_HOOK_DRAG_COEFF = 0.0003` (scaled by `2.0 / hookMass`), `GRAPPLE_HOOK_FLOOR_FRICTION = 520 px/s²`, `GRAPPLE_MAX_PIVOTS = 12`, `GRAPPLE_STOW_DIST = 26 px`.
  - `*HOOK` press shoots closed-claw (`clawOpen = false`); tapping `*HOOK`, pressing `*JUMP` while latched (`giveJumpBoost = true`), dead-target, or snap-range detach all call `beginRetract` (`forceRetract = true`, keeps 100% velocity, visibly retracts around corners to shoulder). `*HOOK` release sets `clawOpen = true` with zero auto-reel. `*UP` reels/hauls; `*DOWN` extends **only when hooked**. `Space` jumps/vaults (blocked while `crouching == true`, matching AI parity — zero 1-tile crouch-duct ceiling slams).
- **Grouped Gravity Walls (`Physics.getGravityWallGroups`)**: Orthogonally adjacent (4-way, same sign) `GRAV_PULL_WALL` / `GRAV_PUSH_WALL` clusters emit one centroid-originated field:
  $$a_{\text{group}} = a_{\text{def}} \cdot \sqrt{N} \cdot \text{worldScale} \cdot \frac{s}{d + s} \cdot \text{sign}, \qquad R_{\text{group}} = d_{\max} + (r_{\text{tiles}} + 0.5)\cdot\text{TILE\_SIZE}$$
- **Newtonian Flying Thrusters & Fixed Fuel**: `CREATURE_FLY_ACCEL_X = 280`, `CREATURE_FLY_ACCEL_Y = 360`, `CREATURE_FLY_MAX_THRUST_ACCEL = 1850` ($\approx 1.62\,G$), `gravityScale = 1.0`, `FLY_FUEL_MAX = 10.0` (independent of stats/level), burn `1.0 /s` at `1.0G`, ground refill `2.8 /s`, `jumpSpeedMult = 0` (`getCollisionCushionSpeed() = 0`).

---

## 4. 8-Weapon Arsenal & Explosives
- **Continuous Beam Laser (`laser_beam`, `v0.31.4`)**: `LASER_BEAM_MAX_RANGE = 1200 px`, `LASER_BEAM_ATTENUATION = 0.0014 /px` (Gun range parity), `LASER_BEAM_STEP_PX = 8 px`, `LASER_BEAM_TICK_INTERVAL = 0.12 s`, `LASER_BEAM_EFFICIENCY = 1.0`, `LASER_BEAM_CHARGE_MULT = 1.8`, `LASER_BEAM_WINDUP = 1.25 s`, `LASER_BEAM_SPOOL_TIME = 0`, `LASER_BEAM_SPOOL_MIN = 1.0`, `LASER_BEAM_RESTART_CHARGE_RATIO = 0.25`; zero recoil, zero knockback.
- **Physical Blast Wave (`Explosions.detonate`)**: `BLAST_DAMAGE_SHARE = 0.72` (remaining `0.28` -> outward impulse KE), `BLAST_SHATTER_MULT = 1.35`, intensity $I = \min(1.35, 1/\sqrt{s_R})$, falloff $f(d) = \max(0, 1 - (d/R)^{1.5})$, solid-wall LOS occlusion, self-damage ON, allies protected. Friendly-safe warhead interception (`Factions.canDamage`, owner can shoot own armed mine).
- **Projectile Archetypes**: `RICOCHET` (`m = 38 kg`, `drag = 0.00095`, `rate = 1.05 s`, `bounces = 4`, `e = 0.80`); `GRENADE` (`m = 38 kg`, `fuse = 2.2 s`, `rate = 1.35 s`, `e = 0.55`, `R = 112 px`); **`ROCKET` (`v0.31.5` non-Newtonian accelerating sniper missile — explicit exception for fun: `m = 32 kg`, `0G`, `drag = 0`, `rate = 1.50 s`, `spread = 0.008`, `launchKE = 4%` `~301 px/s`, `propellant = 0.10`, `a = 1600 px/s²`, `fuel = 3.5 s`, `R_base = 118 px`; speed-scaled warhead $M(v) = \text{clamp}((v/1350)^{1.5},\;0.20,\;2.80)$ & radius $R_{\text{eff}} = R_{\text{base}}(0.65 + 0.35\min(1.6, M))$ — `Lv.0` center HP: `16.4` @`50 px`, `30.5` @`150 px`, `48.2` @`300 px`, `69.0` @`500 px`, `92.2` @`750 px`, `113.5` @`1000 px`, `152.8` @`1500 px`)**; `HOMING` (`m = 28 kg`, `rate = 1.35 s`, `launchKE = 32%` via `HOMING_LAUNCH_ENERGY_SHARE`, `gyroLift = 0.65`, `propellant = 0.18`, `a = 1950`, `turnAccel = 2400`, `fuel = 2.4 s`, `arm = 0.08 s`, `lockRange = 880`, `cosMin = 0.15`, `R = 114 px`); `MINE` (`m = 34 kg`, `rate = 1.12 s`, `arm = 0.50 s`, `trigger = 56 px`, `R = 120 px`, `maxActive = 4`, `life = 45 s`, direct-hit unplanted detonation).
- **Bomber Probe (`bomber_probe`)**: `BOMBER_PROBE_TRIGGER_DIST = 64 px`, `BOMBER_PROBE_FUSE = 0.45 s`, `BOMBER_PROBE_BLAST_RADIUS = 124 px`, `BOMBER_PROBE_BLAST_MULT = 3.2`, `damageAll = true` + `_detonated` guard.
- **AI Explosive Safety**: `AI_EXPLOSIVE_SAFE_DIST_MULT = 1.15` plus 4-step muzzle wall-clearance check along `aimAngle` for rockets/homing.
- **Composable Weapon Components & Stacked Tradeoffs (`v0.32.0`, `src/config/weapon_components.lua`)**:
  - Baseline `gun` (`projectile + cyclic + kinetic_impact`): `bulk = 2`, `weaponMassMult = 1.00`, `rate = 1.00 s`, `windupFraction = 0.50`, `drag = 0.0005`, `projMass = 27 kg`, `spread = 0.03 rad`, `propellantBaseTax = 0.00`.
  - Additive component tradeoffs (multiply/stack automatically on any combo):
    - `zero_g`: `weaponMass ×1.05`, `drag ×1.68` (`0.00084`), `projMass ×1.11` (`30 kg`), `spread ×0.50`.
    - `bounce`: `weaponMass ×1.08`, `rate ×1.05`, `drag ×1.90` (`0.00095`), `projMass ×1.41` (`38 kg`), `spread ×0.67`.
    - `explosive`: `bulk +1`, `rate ×1.25`, `projMass ×1.26` (unless overridden).
    - `fuse`: `weaponMass ×1.05`, `rate ×1.08` (requires `explosive`).
    - `thruster`: `weaponMass ×1.12`, `rate ×1.20`, `windup +0.05`, `propellantTax = 0.10`, `0G`/`zeroDrag` by default (`spread ×0.267`).
    - `homing`: `weaponMass ×1.10`, `rate ×1.08`, `windup +0.08`, `guidanceTax = 0.08`, `blastRadius ×0.85` (requires `thruster`).
    - `sticky`: `weaponMass ×1.06`, `rate ×1.12`, `drag ×0.90`, `projMass ×1.26`, `spread ×0.67` (requires `explosive`; conflicts with `bounce`/`thruster`/`homing`/`fuse`/`zero_g`).
- **Projectile Mass Tradeoff Math (fixed KE $E$, shooter $M_s = 100\text{ kg}$, target $M_t = 100\text{ kg}$, $c = 0.0005$)**:
  - $v_0 \propto m_p^{-1/2}$, recoil momentum $p \propto m_p^{+1/2}$, airborne KE kept & direct HP share $= M / (M + m_p)$, drag coeff $c_{\text{eff}} \propto 1/m_p$.
  - `15 kg`: `87.0%` HP share, `34.0%` KE kept @`600 px` (`28.7%` net grounded HP).
  - `27 kg` (Gun): `78.7%` HP share, `54.9%` KE kept @`600 px` (`40.4%` net grounded HP).
  - `54 kg`: `64.9%` HP share, **`74.1%` KE kept @`600 px` (`40.9%` net grounded HP)** + heavy knockback / `WALL SLAM!`.

---

## 5. Economy, Hub Banks, Full-Loot Death & MMO Server Core
- **5-Step Pareto Loot Pipeline**: `RewardBudget = Power = DPS * EHP` (`LEVEL1_COMBAT_RATING_ANCHOR = 25`), `Uniform(0, 1) * Pareto(alpha = 2.0)` (`E = 1.0`), 100% vendor buy / 50% loot-charge / 25% salvage.
- **Hub Bank Transfer Fee**: $\max(5,\; \lceil \text{distLY} \cdot 2.0 \cdot \max(1, \text{bulk}) \rceil)$ virtual Pixels.
- **Death & Debt**: Full-loot physical drop at death site + zero-value starter kit issued; flat `150 px` Hospital bill (shortfall -> Debt, `+5% / 60s`). Impound/Reclamation is completely removed.
- **Persistent Zones & Server Core**: `ZONE_CREATURE_RESPAWN_SECONDS = 45` (bosses `3×`), `ZONE_CHEST_RESPAWN_SECONDS = 120`, `ZONE_HIBERNATE_SECONDS = 60`, `PARTY_XP_SHARE_RANGE = 1600 px`, `SERVER_TICK_HZ = 60`, `NET_SNAPSHOT_HZ = 25`, `NET_INTEREST_HALF_W = 1280 px`, `NET_INTEREST_HALF_H = 820 px`.

---

## 6. Neural Lab & Role-Specialized AI (`src/ai/`)
- **Schema**: `NN_INPUT_SIZE = 120`, `NN_HIDDEN_SIZE = 44` (RMSNorm), `NN_GRU_SIZE = 32`, `NN_OUTPUT_SIZE = 12`, Residual Skip `120 -> 12` (`14,596` float32 params, `58,384` bytes). Channels `[116..119]`: `self_fly_fuel`, `self_weapon_blast`, `self_weapon_mode`, `target_explosive_threat`; flying gravity sensor `[24]` reports true `1.0G`.
- **Sight & Thresholds**: `NN_SIGHT_HALF_W = 960`, `NN_SIGHT_HALF_H = 540`, `NN_SIGHT_RADIUS ≈ 1101.45 px`, `AI_CREATURE_DETECT_RANGE = GUARD_DETECT_RANGE = NN_SIGHT_RADIUS`, `NN_ANCHOR_DECAY = 0.004`, `NN_EPISODE_SECONDS = 11.0`, `NN_VAL_ARENAS = 8`, `NN_ES_PAIRS = 20`, `NN_EVAL_ARENAS = 4`.
- **Role Rewards**:
  - **Guard (`Allies Alive > Stay Alive > Kill Enemies`)**: `ALLY_DEATH = -1200`, `ALLY_DMG = -450`, `ALLY_ALIVE = 350`, `SELF_DEATH = -600`, `SELF_DMG = -180`, `ENEMY_DMG = 150`, `ENEMY_KILL = 250`, `GUARD_ALLY_PROTECT_RANGE = 320 px`, `GUARD_SELF_PRESERVE_HP_RATIO = 0.40`.
  - **Kamikaze Probe (`Max Enemy Dmg, Min Ally Dmg`)**: `ENEMY_DMG = 450`, `ENEMY_KILL = 200`, `ALLY_DMG = -600`, `ALLY_KILL = -500`, `WASTED_DEATH = -150`, `BOMBER_CLUSTER_LINK_MULT = 1.8`, `BOMBER_ALLY_AVOID_MULT = 1.15`, `BOMBER_ALLY_HOLD_FUSE_MULT = 0.85`.
- **Net2Net Migration & Validation Score**: $\gamma^{\text{new}}_j = \gamma^{\text{old}}_j \sqrt{H_{\text{old}} / H_{\text{new}}}$; $\text{valScore} = \text{valFit} + 250 \cdot \text{valDmg} + 250 \cdot \text{valWin}$.

---

## 7. Drift-Check Audit Checklist
- [x] Zero `Constants.PLAYER_*` or `Constants.ENEMY_*` constants; zero `gravityOverride = 0` in AI.
- [x] Zero hard velocity caps, zero speed/jump floors, zero post-hit Player invulnerability.
- [x] `nakedPlusArmorMass` strictly separated from weapon/pack/grapple/backpack/stim encumbrance.
- [x] `GameState.normalizeLoaded` preserves `weightRoll`, `drawRoll`, `projMassRoll`, and `LASER_BEAM_EFFICIENCY`.
- [x] `ai_brain_v2.bin` untouched by tests (`SHA256 = 6A4F427F6B8436FF0C06B948197022B3DCEDA99FE6157087175737C5A1161941`).
- [x] All `62` files preserved in `assets/`.

## 7. Modular Component-Brain AI & 3-Phase Training (`v0.31.1`)
- **Component Layouts** (all RMSNorm-GRU + direct Residual Skip, stored in `ai_components_v3.bin`, `24,590` params total / `98,360` bytes):
  - `loco_walk`: `90 -> 32 -> GRU24 + Skip -> 8` (`7,968` params) — `move_x, move_y, jump, crouch, drop_through, grapple, grapple_aim_x, grapple_aim_y`
  - `loco_fly`: `74 -> 28 -> GRU20 + Skip -> 4` (`5,448` params) — `thrust_x, thrust_y, hover_throttle, land_refuel`
  - `combat_ranged`: `52 -> 28 -> GRU20 + Skip -> 8` (`5,036` params) — `aim_x, aim_y, fire, utility` + 4-float Intent Bus
  - `combat_melee`: `40 -> 20 -> GRU16 + Skip -> 7` (`3,015` params) — `aim_x, aim_y, pounce_strike` + 4-float Intent Bus
  - `combat_bomber`: `44 -> 20 -> GRU16 + Skip -> 7` (`3,123` params) — `dive_x, dive_y, arm_fuse` + 4-float Intent Bus
- **4-Float Combat → Locomotion Intent Bus**: `want_range ∈ [-1, 1]` (`-1` rush/dive, `+1` kite), `want_brace ∈ [-1, 1]` (`+1` hold/crouch-brace), `want_strafe ∈ [-1, 1]`, `combat_urgency ∈ [0, 1]`.
- **Phase 1 `A -> B` Locomotion Reward**:
  - $R_{\text{loco}} = R_{\text{arr}} + R_{\text{prog}} + R_{\text{move}} + R_{\text{surv}} - P_{\text{dmg}} + R_{\text{dodge}} + R_{\text{intent}} - P_{\text{stall}} - P_{\text{fuel}}$
  - Arrival `+140 + 45·(1 - arriveFrac)` (`r = 56 px`), PBRS Progress `95·clamp((d0 - dBest)/d0, -0.5, 1)`, Move `18·min(1, uniqueTiles/14)`, Survive `+35` (Death `-120`), Damage `-110·(dmg/maxHP)`, Dodge `+12·min(3, dodged)`, Intent (Drill C) `+30·matchFrac`, Stall `-25`, Flyer empty fuel `-18`.
- **Phase 3 Alternating-Freeze Co-Evolution**: `3` cycles × `8` gens per half-round (`σ ∈ {0.020, 0.014, 0.008}`, `lr ∈ {0.012, 0.008, 0.004}`), prior-anchor pull (`NN_ANCHOR_DECAY = 0.004`), `15%` Phase-1 `A -> B` retention mixed into Locomotion rounds, `12`-episode CRN validation gate, and bit-exact `assertFrozenUnchanged` (`maxAbsDelta == 0.0`).
- **Component Pre-Training Defaults (`v0.31.2`)**: `NN_COMP_DAGGER_EPOCHS = 30`, `NN_COMP_PHASE1_GENS = 20`, `NN_COMP_PHASE2_GENS = 20`, `ROCKET_BASE_PROPELLANT_SHARE = 0.10`, `HOMING_BASE_PROPELLANT_SHARE = 0.18`.
