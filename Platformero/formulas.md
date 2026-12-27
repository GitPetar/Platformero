## v0.22.0 Canonical Specification (Current Source of Truth — `src/config/constants.lua` & `src/config/formulas.lua`)

### Core Baseline Constants
- **Vitals & Energy**: `VITALITY_BASE = 1`, `HP_PER_VITALITY = 100` (`HP_BASE = 100`), `BATTERY_BASE = 1`, `CHARGE_PER_BATTERY = 100` (`CHARGE_BASE = 100`), `CHARGE_REGEN_RATIO_PER_SEC = 1/6` (continuous, never pauses while firing).
- **Mass, Armor & Penetration**: `MASS_BASE = 100 kg`, `ARMOR_QUALITY_BASE = 1`, `PENETRATION_BASE = 1`, `AR_BASE = 2`, `ITEM_MASS_PER_BULK = 2 kg/bulk`.
- **1:1 Joule-to-Damage Conversion**: `JOULES_PER_CHARGE = 500,000`, `DAMAGE_PER_JOULE = 0.000002` (`1 Damage = 500,000 J`), `WEAPON_RAW_DPS_BASE = 33.333...`.
- **Ballistics & Drag**: `BALLISTIC_MASS = 20`, `BALLISTIC_DRAG_COEFF = 0.0012` (gravity `1140 px/s²`); `LASER_MASS = 8`, `LASER_DRAG_COEFF = 0.0032` (`gravity = 0`); `BODY_QUADRATIC_DRAG = 0.0005`, `BODY_STOKES_DRAG = 0.3`.
- **Movement & Restitution**: `WALK_SPEED_BASE = 175 px/s`, `JUMP_SPEED_BASE = 390 px/s`, `SAFE_LANDING_JUMP_MULT = 1.15`, `BODY_RESTITUTION = 0.20`, `Tiles.RESTITUTION = { DIRT=0.10, TURF=0.14, ROCK=0.34, RUIN=0.38, CATWALK=0.44, DOOR_CLOSED=0.50, METAL=0.52 }`.
- **Recoil & Fuel**: `GROUND_RECOIL_BRACE_MULT = 1`, `PLAYER_CROUCH_BRACING_MULT = 2.5`, `RECOIL_MOMENTUM_SCALE = 1`; `SHIP_FUEL_START = 30 LY`, `SHIP_MAX_FUEL_BASE = 40 LY`, `SHIP_FUEL_TANK_UPGRADE_STEP = 25 LY`, `BASE_FUEL_COST = 2 LY`.

### Active v0.22.0 Physics & Mitigation Equations
- **Encumbrance vs. Armor Rating**:
  - `armorMassForAR = baseMass + equippedArmorMass` (excludes `backpackMass`)
  - `self.mass = armorMassForAR + backpackMass` (governs all kinematics, knockback, recoil, collision KE, grapple)
  - $\text{AR} = \frac{Q_{\text{total}}}{\text{Pen} + Q_{\text{total}}} \cdot \text{armorMassForAR} \cdot 0.01$ (or exact `Formulas.armorRating`)
- **Relative-Velocity Knockback**: Projectiles impart knockback along true 2D relative velocity $(\vec{v}_{\text{proj}} - \vec{v}_{\text{target}})$.
- **Closing-Speed Creature Collisions**: Creature-vs-creature impacts gate on $v_{\text{close}} = (\vec{v}_A - \vec{v}_B) \cdot \hat{n} > 0$ and compute damage from $v_{\text{close}}$ (not total relative speed).
- **Jump-Work Horizontal Floor-Bounce Damping**: On a hard floor bounce for any legged creature (`jumpVel > 0`), horizontal kinetic energy is reduced by exact Jump Work $W_{\text{jump}} = \frac{1}{2} m v_{\text{jump}}^2$:
  $$E_x' = \max\!\left(0,\; \frac{1}{2} m v_x^2 - \frac{1}{2} m v_{\text{jump}}^2\right), \qquad v_x' = \operatorname{sgn}(v_x) \sqrt{\frac{2 E_x'}{m}}$$
  Legless bodies (`jumpVel == nil`) experience zero hardcoded floor-bounce horizontal damping.

---

## v0.18.0 Addendum — Unified OOP Creature Hierarchy & 1:1 Kinetic Energy Scale
- **Single Kinetic Energy Conversion**: `KINETIC_ENERGY_TO_DAMAGE = 0.0000016` ($K = 1 / 0.0000016 = 625{,}000	ext{ kg}\cdot	ext{px}^2/	ext{s}^2$ per damage). Bullets, wall slams, falls, creature rams, and knockback all use the exact same conversion constant.
- **Pure Quadratic Bullet Drag**: Both Gun (`drag = 0.0012`, `grav = 1140`) and Laser Gun (`drag = 0.0032`, `grav = 0`) use `linearDrag = 0` and despawn on hit or at `speed <= 50 px/s`.
- **OOP `Creature` Hierarchy (`src/entities/creature.lua`)**:
  - `GearedCreature` (Player, Raider, Vault Guardian, Sovereign Architect): `shotEnergy = weapon.energy * DAMAGE_PER_ENERGY`; `bat` scales `maxEnergy` & `energyRegen` only.
  - `GearlessCreature` (Stalker, Drone): `nakedMass = baseMass * P_item(L)^0.25`, `nakedQuality = BASE_ARMOR_QUALITY + ARMOR_BASE_QUALITY_BONUS * qWeight * P_item(L)`, `naturalPen = BASE_PENETRATION * penWeight * P_item(L)`, `shotEnergy = baseAttackEnergy * DAMAGE_PER_ENERGY * 2^(bat/10)`.

# Starstrider — Canonical Formula & Invariant Specification (v0.16.0)

This document is the **single mathematical source of truth** for **Starstrider // Corporate Frontier**. Every combat, physics, progression, and economy calculation in the codebase must match these equations and constants digit-for-digit. Use Section 8 (**Drift-Check Audit Checklist**) to verify that future changes have not strayed from the design pillars.

## 1. Master Pacing Anchors & Constants (`src/config/constants.lua`)

All formulas are driven by named constants—**zero magic numbers**, **zero hard caps**, and **zero artificial speed floors** inside simulation modules.

| Constant | Value | Role |
| ----- | ----- | ----- |
| `HP_BASE` | `100` | Base creature HP |
| `BATTERY_BASE` | `100` | Base suit battery capacity at `bat = 0` |
| `BATTERY_REGEN_PER_SECOND_BASE` | `BASE_BATTERY / 1/6` | Base suit battery regen/sec at `bat = 0` (scales by `2^(bat/10)`) |
| `DAMAGE_PER_BATTERY` | `2.0` | Strict battery-to-damage proportionality (`1 EN` spent = `2.0` raw shot battery) |
| `AVERAGE_FIGHT_DURATION` | `3` | Average hits to kill when all attributes, Pen & Armor Quality are equal |
| `BASE_ATTACK_INTERVAL` | `1.0 s` | Average seconds per hit |
| `DAMAGE_ROLL_MIN` / `MAX` | `0.50` / `1.50` | Post-mitigation damage roll bounds (mean `= 1.00`) |
| `WEAPON_BASE_BATTERY_SPENT_PER_SEC` | `BASE_BATTERY / AVERAGE_FIGHT_DURATION` | Baseline Suit battery draw per second for standard weapons |
| `WEAPON_BASE_BATTERY_SPENT_PER_SHOT` | `WEAPON_BASE_BATTERY_SPENT_PER_SEC * BASE_ATTACK_INTERVAL` |
| `POWER_STEP` | `2^(1/5) ≈ 1.07177` | Average power multiplier per Level |
| `GEAR_LEVEL_POWER_STEP` | `POWER_STEP^0.5` | Exact `2^(1/10)` power multiplier per Gear Level (`P_item(L) = 2^((L - 1) / 10)`) |
| `GEAR_LEVEL_MASS_EXPONENT` | `0.25` | Gear scaling for `ArmorMass` (`P_item^0.25`) |
| `GEAR_LEVEL_BATTERY_COST_EXPONENT` | `0.25` | Gear scaling for `WeaponBatteryCost` (`P_item^0.25`) |
| `GEAR_RANDOM_ROLL_MIN` / `MAX` / `MEAN` | `1.0` / `5.0` / `3.0` | `Random(1, 5)` roll for Armor weight & Weapon battery draw |
| `ARMOR_MASS_BASE` | `CREATURE_MASS_BASE * GEAR_POWER_STEP` | Full-body armor base mass |
| `LOOT_PARETO_ALPHA` | `2.0` | 5-Step Pareto Loot tail exponent (`AVERAGE_PARETO_DISTRIBUTION_BONUS = 2.0`) |
| `LOOT_UNIFORM_ROLL_MAX` | `2.0 / 2.0 = 1.0` | Uniform roll ceiling `[0, 200% / AVG_PARETO]` so `E[U * Pareto] = 1.00` |
| `CHEST_SUPPLY` / `VAULT` / `BOSS_POWER_MULT` | `1.5` / `3.2` / `6.0` | Chest reward budget multipliers relative to Planet Power |
| `REWARD_UNITS_PER_POWER` | `1.0` | Literal `1:1` normalized `RewardBudget = EnemyPower` |
| `PROGRESSION_EXPONENT` | `0.5` | Sub-linear stat-from-power scaling (`statScale = Power^0.5`, `Value ~ Power ~ Scale^2`) |
| `LEVEL_POWER_STEP` | `2^(1/10) ≈ 1.07177` | Exact per-level multiplier per `+1` Stat Point (doubles every 10 levels) |
| `BASE_HUMANOID_MASS` (`PLAYER_MASS`) | `75 kg` | Naked character base mass (`BaseMass`) |
| `BASE_ARMOR_QUALITY` | `20` | Naked creature baseline `ArmorQuality` (same unit scale as `Penetration`) |
| `BASE_PENETRATION` | `20` | Naked creature baseline `Penetration` (same unit scale as `ArmorQuality`) |
| `GEAR_BASE_VALUE` | `65 px` | Reference sticker value of a `1.0×` Power standard item |
| `ARMOR_BASE_QUALITY_BONUS` | `15` | `PieceQuality` added at `Value = GEAR_BASE_VALUE`; scales nonlinearly as `(Value / 65)^0.5` |
| `GEAR_DROP_TAIL_EXPONENT` | `2.0` | Pareto tail exponent $\alpha$ for unbounded continuous gear rolls: $P(\text{Bonus} \ge b) = b^{-2}$ |
| `PROJECTILE_KE_SPEED_SCALE` | `25,000` | Converts kinetic energy/mass into playable launch speed (`px/s`) |
| `PROJECTILE_AIR_DRAG` | `0.0012` | Single uniform quadratic air drag for all projectiles (visible deceleration over range) |
| `TILE_WALL_MASS` | `1,000,000 kg` | Solid wall/floor/ceiling mass (`M_wall / (M_body + M_wall) ≈ 1.0`) |
| `COLLISION_ENERGY_TO_DAMAGE` | `0.0000016` | Converts kinetic energy (`0.5 * m * v^2`) to raw collision damage (and back for knockback) |
| `COLLISION_MIN_HP_RATIO` | `0.05` | Zero safe speed; ignore collision damage solely when mitigated damage `< 5%` of `maxHP` |
| `COLLISION_PEN_PER_KG` | `20 / 75` | Mass-scaled collision Penetration (`BASE_PENETRATION / PLAYER_MASS`) |
| `RECOIL_MOMENTUM_SCALE` | `1.0` | Exact 1:1 Newton's Third Law recoil momentum ($J = N \cdot M_p \cdot v_0$) |
| `WEAPON_WINDUP_FRACTION` | `0.50` | Pre-shot attack animation windup (`0.5 × weapon.rate` before shot fires) |
| `WEAPON_RECOVERY_FRACTION` | `0.50` | Post-shot recovery animation (`0.5 × weapon.rate` after shot; total cycle `= weapon.rate`) |
| `PLAYER_STANDING_HEIGHT` / `CROUCH_HEIGHT` | `52 px` / `30 px` | Standing vs crouched hitbox height (ducks under horizontal chest-height bolts) |
| `PLAYER_STANDING_SHOULDER_Y` / `CROUCH_SHOULDER_Y` | `-34 px` / `-20 px` | Shoulder / muzzle / grapple anchor offset from feet |
| `PLAYER_CROUCH_SPEED_RATIO` | `0.45` | Walk speed multiplier while crouching |
| `PLAYER_CROUCH_BRACING_MULT` | `2.5` | Ground bracing friction & recoil absorption multiplier while crouched |
| `PLAYER_RECOIL_GROUND_LOCK` | `0.10 s` | Brief motor-yield window after firing so ground recoil slides (scaled inversely by $\sqrt{\text{strMult}} \cdot \text{brace}$) |
| `HUB_DISTANCE_POWER_SCALE` | `0.045` | Enemy Power scaling per LY distance from Central Hub `(0, 0)` |
| `ENEMY_POWER_VARIANCE_MIN` / `MAX` | `0.75` / `1.30` | Per-enemy random Power roll around planet baseline |
| `GUARDIAN_POWER_MULTIPLIER` | `3.5` | Vault Guardian Power multiplier over standard enemies |
| `OMEGA_POWER_MULTIPLIER` | `12.0` | Final Boss Power multiplier over standard enemies |
| `REWARD_UNITS_PER_POWER` | `1.0` | Exact `1:1` normalized Reward Budget per Enemy Power |
| `LOOT_CHARGE_RATIO` | `0.50` | Dropped items deduct `50%` of sticker value from enemy pixel budget |
| `ITEM_SALVAGE_RATIO` / `FUEL_SELL_RATIO` | `0.25` | `100%` vendor buy / `50%` loot-charge / `25%` resale/salvage economy |

### Design Note — Why Pure Quadratic Drag (No Linear Drag Term on Projectiles)?
In classical fluid dynamics, drag force is $F_d = c_1 v + c_2 v^2$: linear Stokes drag ($c_1 v$) dominates only for tiny, very slow drifting objects near rest (like settling dust particles), whereas quadratic Newtonian pressure drag ($c_2 v^2$) dominates at high bullet/flight speeds. Previously projectiles carried both terms (`0.12` linear + `0.00025` quadratic). As of v0.14.0, projectiles use **pure quadratic drag** (`PROJECTILE_AIR_DRAG = 0.00025`), eliminating the redundant linear coefficient.

## 2. Progression, Attributes & Power Invariant

### Core Power Invariant

$$
\text{Power} = \text{DPS} \times \text{EHP}
$$

* Player `Power` grows **linearly with play time** and **exponentially with level**.
* **Why `XP_next(level) = 100 × 2^((level - 1) / 5)`?**
  Matching *Epic Adventure System* (`powerDoublingLevels = 5`, `gearPowerShare = 0.5`):
  1. Each level grants `+1` Stat Point (`2^(1/10)` multiplier to one attribute axis).
  2. Matched gear supplies the other `2^(1/10)` per level.
  3. Combined character+gear `Power` therefore **doubles every 5 levels**: $P(L) \propto (2^{1/10} \cdot 2^{1/10})^{L-1} = 2^{(L-1)/5}$.
  4. Because enemy XP rewards scale linearly with `EnemyPower`, setting `XP_next(L) = 100 × 2^((L - 1) / 5)` keeps **time-to-level roughly constant** at matched difficulty, which turns exponential-by-level Power into **linear-by-play-time** Power!

$$
\text{XP}_{\text{next}}(\text{level}) = \left\lfloor 100 \times 2^{(\text{level} - 1)/5} + 0.5 \right\rfloor
$$

### Symmetric 2×2 Attributes (`src/player/player_stats.lua`)

For any attribute with $p$ points invested:

$$
M(p) = 2^{p / 10} = (\text{LEVEL\_POWER\_STEP})^p
$$

| Attribute | Axis | Formula | Role |
| ----- | ----- | ----- | ----- |
| **Vitality (`vit`)** | **EHP** | $\text{maxHP} = \lfloor (\text{PLAYER\_BASE\_HP} + \text{armor.maxHP}) \cdot M(\text{vit}) + 0.5 \rfloor$ | Scales Health directly |
| **Strength (`str`)** | **EHP** | $E_{\text{move}} = E_{\text{move,base}} \cdot M(\text{str})$, $E_{\text{jump}} = E_{\text{jump,base}} \cdot M(\text{str})$ | Carries heavier Armor Mass at higher speed & strengthens grounded recoil bracing |
| **Battery (`bat`)** | **DPS** | $\text{maxEnergy} = \lfloor (100 + \text{armor.maxEnergy}) \cdot M(\text{bat}) + 0.5 \rfloor$, $\text{regen} = 28 \cdot M(\text{bat})$ | **Strictly** Suit Energy capacity & regeneration (never inflates bullet speed/damage) |
| **Accuracy (`acc`)** | **DPS** | $\text{CR} = M(\text{acc}) - 1$ | Scales Crit Chance & Crit Damage cleanly |

### Exact Accuracy Crit Identity

$$
\text{CritChance} = \frac{\text{CR}}{\text{CR} + 1}, \qquad \text{CritDamageMult} = \text{CR} + 2
$$

$$
\mathbb{E}[\text{DamageMult}] = (1 - \text{CritChance}) \cdot 1 + \text{CritChance} \cdot (\text{CR} + 2) = \text{CR} + 1 = 2^{\text{acc}/10}
$$

### Continuous Unbounded Gear Power Scaling (No Rarity Tiers) (`src/items/item_factory.lua`)

Discrete rarity tiers (`Common..Legendary`) are removed. Every item is ranked purely by its continuous **Power Rating** (`item.power`). Higher-power drops naturally occur less often via a Pareto heavy-tail roll ($u \in (0, 1]$):

$$
\text{Bonus} = \max\!\left(\text{minBonus},\; u^{-1 / \text{GEAR\_DROP\_TAIL\_EXPONENT}}\right) \implies P(\text{Bonus} \ge b) = b^{-2}
$$

$$
\text{ItemPower} = \text{BasePower} \times \text{Bonus}, \qquad \text{GearScale} = \text{ItemPower}^{0.5}, \qquad \text{StickerValue} \propto \text{ItemPower}
$$

* `2×` power drops 25% of the time; `3×` drops 11%; `5×` drops 4%; `10×` drops 1% — completely continuous with **zero upper cap**.
* UI colors interpolate smoothly from `item.powerScale` purely as a visual power indicator (not discrete tiers).

## 3. Armor, Mass & Decoupled Mitigation

### Nonlinear Armor Quality & Additive Total Mass

Every creature has a naked baseline (`BASE_ARMOR_QUALITY = 20`, `BaseMass = 75 kg`). Equipped armor's sticker value scales linearly with item `Power` ($\propto \text{Scale}^2$), so `PieceQuality` scales **nonlinearly as `Value^0.5`** (doubling quality requires `4×` sticker value, matching weapon DPS/Penetration scaling per pixel):

$$
\text{ArmorQuality} = \text{BASE\_ARMOR\_QUALITY} + \sum \text{PieceQuality}, \qquad \text{PieceQuality} = \text{ARMOR\_BASE\_QUALITY\_BONUS} \cdot \left(\frac{\text{StickerValue}}{\text{GEAR\_BASE\_VALUE}}\right)^{0.5}
$$

$$
\text{TotalMass} = \text{BaseMass} + \sum \text{ArmorMass}
$$

### Decoupled Pure `%` Mitigation (Zero Flat Soak)

$$
\text{DamageShare} = \left(\frac{\text{Pen}}{\text{Pen} + \text{ArmorQuality}}\right) \times \left(\frac{\text{BaseMass}}{\text{TotalMass}}\right)
$$

$$
\text{Mitigation\%} = (1 - \text{DamageShare}) \times 100
$$

### Exact Effective Health (EHP)

Against reference penetration $\text{Pen}_{\text{ref}} = \text{BASE\_PENETRATION} = 20$:

$$
\text{EHP} = \frac{\text{maxHP}}{\text{DamageShare}(\text{Pen}_{\text{ref}})} = \text{maxHP} \times \left(1 + \frac{\text{ArmorQuality}}{\text{Pen}_{\text{ref}}}\right) \times \left(\frac{\text{TotalMass}}{\text{BaseMass}}\right)
$$

## 4. Weapons, Attack Animation, Kinetic Projectiles & Recoil

### Equal-Battery Weapon Output & Symmetric Attack Animation (`src/player/player_combat.lua`)

Every weapon outputs the exact same Battery Power (`Energy/sec`), split symmetrically across pre-shot windup and post-shot recovery so slow heavy weapons cannot snap-fire without committing to an animation:

$$
T_{\text{windup}} = 0.50 \times \text{rate}, \qquad T_{\text{recovery}} = 0.50 \times \text{rate}, \qquad T_{\text{cycle}} = T_{\text{windup}} + T_{\text{recovery}} = \text{rate}
$$

$$
\text{WeaponEnergyCost} = \max\!\left(1,\; \left\lfloor \text{WEAPON\_BASE\_ENERGY\_PER\_SEC} \cdot \text{rate} \cdot \text{GearScale} + 0.5 \right\rfloor\right)
$$

$$
E_{\text{shot}} = \text{WeaponEnergyCost} \times \text{DAMAGE\_PER\_ENERGY}, \qquad E_{\text{proj}} = \frac{E_{\text{shot}}}{\text{pellets}}
$$

* **Battery decouples from velocity**: `Battery` strictly expands `maxEnergy` and `energyRegen`, allowing players to sustain heavier, higher-Power, higher-energy-cost weapons without inflating muzzle velocity. Both primary weapons (ranged & melee) and alt-abilities obey `Output = EnergyCost × DAMAGE_PER_ENERGY` (`2.0`).

### Uncapped Ballistic Speed, Pure Quadratic Drag & Swept Ray Collision (`src/world/physics.lua`, `src/entities/projectiles.lua`)

* **Launch velocity** (zero max-speed cap):

  $$
  v_0 = \sqrt{\frac{2 \cdot E_{\text{proj}} \cdot \text{PROJECTILE\_KE\_SPEED\_SCALE}}{M_p}}
  $$

* **Pure quadratic aerodynamic drag** (single coefficient `0.0012` — visibly slows shots over range):

  $$
  \text{damping} = \frac{1}{1 + \text{PROJECTILE\_AIR\_DRAG} \cdot \Vert\vec{v}\Vert \cdot \Delta t}
  $$

* **Continuous swept ray/segment stepping**: Every ballistic projectile steps along `(prevX, prevY) -> (nextX, nextY)` in `10 px` increments checking entities and solid tiles in front-to-back order (piercing rounds track `proj.hitIds` so each enemy is hit at most once). Arbitrarily fast rounds never tunnel.

* **Ballistic impact energy** from actual relative impact velocity $\Vert\vec{v}_{\text{proj}} - \vec{v}_{\text{target}}\Vert$:

  $$
  E_{\text{impact}} = \frac{\frac{1}{2} M_p \Vert\vec{v}_{\text{rel}}\Vert^2}{\text{PROJECTILE\_KE\_SPEED\_SCALE}} \times \text{CritMult}
  $$

### Newton's Third Law Recoil & Ground Bracing

Every projectile launch (primary weapons AND grenade/burst/recoil alt-fires) imparts symmetric 2D recoil momentum:

$$
J = N_{\text{pellets}} \cdot M_p \cdot v_0 \cdot \text{RECOIL\_MOMENTUM\_SCALE}, \qquad \vec{J}_{\text{recoil}} = -J \, (\cos\theta,\; \sin\theta)
$$

* On the ground, normal force cancels downward recoil ($\Delta v_y > 0$ into floor), while **crouching** divides horizontal kick by $\sqrt{\text{PLAYER\_CROUCH\_BRACING\_MULT}}$ (`√2.5 ≈ 1.58×` reduction) and multiplies Coulomb ground bracing friction by `2.5×`.
* Grounded motor yields for `PLAYER_RECOIL_GROUND_LOCK / (√strMult · braceMult)` so light weapons visibly kick before **Strength + Ground Friction** arrests the slide.
* In mid-air, there is no ground to brace against, so full Newtonian recoil impulse propels the shooter.

### Inelastic Damage vs. Knockback Split & Post-Mitigation Roll

$$
x = \frac{M_t}{M_p + M_t}, \qquad y = \frac{M_p}{M_p + M_t} = 1 - x
$$

$$
E_{\text{direct}} = x \cdot E_{\text{impact}}, \qquad E_{\text{kb}} = y \cdot E_{\text{impact}}
$$

$$
\text{Damage}_{\text{final}} = \max\!\left(1,\; \left\lfloor E_{\text{direct}} \cdot \text{DamageShare} \cdot U(0.50,\, 1.50) + 0.5 \right\rfloor\right)
$$

## 5. Newtonian Movement, Crouch, Restitution & Zero-Safe-Speed Collision Physics

### Uncapped Energy-Derived Movement Speeds (`src/player/player_stats.lua`, `src/player/player_movement.lua`)

$$
v_{\text{walk}} = \sqrt{\frac{2 \cdot E_{\text{move}}}{\text{TotalMass}}}, \qquad v_{\text{jump}} = \sqrt{\frac{2 \cdot E_{\text{jump}}}{\text{TotalMass}}}, \qquad v_{\text{dash}} = v_{\text{dash,base}} \cdot \sqrt{\frac{\text{BaseMass} \cdot M(\text{str})}{\text{TotalMass}}}
$$

* **Zero artificial velocity clamps or speed floors**: Terminal velocity emerges naturally from quadratic air drag; `Strength` servo ratio `(BaseMass * √strMult) / TotalMass` is uncapped.
* **Crouch (`[S]` / `down` while grounded)**: Hitbox drops from `52 px` to `30 px` (ducks under horizontal chest-height bolts), shoulder/muzzle drops from `-34 px` to `-20 px`, walk speed scales by `0.45×`, bracing multiplies by `2.5×`, and uncrouching verifies solid ceiling clearance (`Physics.hasCeilingClearance`).
* **Tether / Grapple**: Solved strictly in velocity space (zero position teleportation) so canceling mid-pull preserves 100% of upward and tangential momentum.

### Per-Tile Restitution & Zero-Safe-Speed Collision Damage

Each tile material has restitution $e \in [0, 1]$ (`DIRT = 0.10`, `TURF = 0.14`, `ROCK = 0.34`, `RUIN = 0.38`, `CATWALK = 0.44`, `DOOR_CLOSED = 0.50`, `METAL = 0.52`), combined via $e_{\text{eff}} = \sqrt{e_1 \cdot e_2}$.

**Zero safe speed**: Every impact computes kinetic damage using the full impact speed `|v|`:

$$
\text{RawCollisionDmg} = \frac{1}{2} m_1 v^2 \cdot \text{COLLISION\_ENERGY\_TO\_DAMAGE} \cdot \left(\frac{m_2}{m_1 + m_2}\right) \cdot (1 - e_{\text{eff}}^2)
$$

* **Scuff Cushion Filter**: Applied **only if** $\text{MitigatedCollisionDmg} \ge 0.05 \times \text{maxHP}$ (`5% maxHP`). Normal walking (`175 px/s` $\approx 0.92\text{ HP}$) and normal jumps (`390 px/s` on turf $\approx 4.47\text{ HP}$) remain below the cushion, while drops above `~420 px/s` and high-speed rams deal kinetic damage.
* **Exact 1:1 Two-Body Momentum Transfer (`Physics.resolvePairCollision`)**: Creature-to-creature collisions apply equal-and-opposite impulse $J = -(1 + e) \frac{(\vec{v}_B - \vec{v}_A) \cdot \hat{n}}{1/m_A + 1/m_B}$ — the exact same conservation-of-momentum law as weapon recoil — launching lightweight enemies into walls on high-speed rams.
* **Uncapped Energy-Conserving Knockback Velocity**:

  $$
  v_{\text{kb}} = \sqrt{\frac{2 \cdot E_{\text{kb}}}{M_t \cdot \text{COLLISION\_ENERGY\_TO\_DAMAGE}}}
  $$

  Roundtrips exactly into $(1 - e_{\text{eff}}^2) \cdot E_{\text{kb}}$ raw wall-slam damage at all energy levels.
* **Mass-Scaled Collision Penetration (Square-Cube Law)**: $\text{CollisionPen}(m) = m \times (\text{BASE\_PENETRATION} / \text{PLAYER\_MASS})$.

## 6. Enemy Scaling & Encounter Power (`src/entities/enemy_spawner.lua`)

$$
d_{\text{hub}} = \sqrt{x^2 + y^2}, \qquad \text{DistanceScale} = 1 + d_{\text{hub}} \cdot \text{HUB\_DISTANCE\_POWER\_SCALE}
$$

$$
\text{TargetPowerScale} = \text{DistanceScale} \times U(0.75,\, 1.30) \times \text{BossMult}, \qquad \text{StatScale} = \sqrt{\text{TargetPowerScale}}
$$

$$
\text{EnemyPower} = \left(\frac{\text{DMG}}{\text{AttackInterval}}\right) \times \left(\frac{\text{maxHP}}{\text{DamageShare}_{\text{enemy}}}\right), \qquad P_{\text{encounter}} = \left(\sum_i \sqrt{P_i}\right)^2
$$

### `2^(1/10)` Gear Levels, `Random(1, 5)` Armor Mass & Weapon Energy Cost (`src/items/item_factory.lua`)

Every item carries an explicit integer **Level `L`** matching the player's `2^(1/10)` curve:

$$
P_{\text{item}}(L) = 2^{(L - 1) / 10}, \qquad \text{StickerValue}(L) = \left\lfloor \text{BaseSticker} \times P_{\text{item}}(L)^2 + 0.5 \right\rfloor = \left\lfloor \text{BaseSticker} \times 2^{(L - 1) / 5} + 0.5 \right\rfloor
$$

* **Armor Mass**: $\text{ArmorMass} = \text{ARMOR\_SLOT\_MASS} \times \text{Uniform}(1, 5) \times P_{\text{item}}^{0.25}$ (rewards **Strength** on higher-level armors!).
* **Armor Quality**: $\text{PieceQuality} = \text{ARMOR\_BASE\_QUALITY\_BONUS} \times (\text{StickerValue} / \text{GEAR\_BASE\_VALUE})^{0.5} = 15 \cdot P_{\text{item}}$.
* **Weapon Energy Cost & Damage**:
  $$
  \text{EnergyCostPerShot} = \frac{\text{WEAPON\_BASE\_ENERGY\_DRAW} \times P_{\text{item}}^{0.25} \times \text{Uniform}(1, 5)}{\text{FiringRate}}, \qquad E_{\text{shot}} = \text{EnergyCostPerShot} \times \text{DAMAGE\_PER\_ENERGY}
  $$
  (where $\text{FiringRate} = 1 / \text{cooldown}$ is determined by weapon type; rewards **Battery** on higher-level weapons!).
* **Weapon Penetration**: $\text{Pen} = \text{template.pen} \times P_{\text{item}}$.

### Token-Leveled Enemy Scaling (`src/entities/enemy_spawner.lua`)

Every enemy receives a **Level** $L = \max(1, \lfloor 1 + 5 \log_2(P_{\text{mult}}) + 0.5 \rfloor)$ and distributes $L - 1$ random `+1` Stat Tokens (`×2^(1/10)` each) across `{ vit, str, bat, acc }`:
* **`vit`**: Multiplies `maxHP`.
* **`acc`**: Grants real enemy `CritRating = 2^(acc/10) - 1`.
* **`str`**: Geared enemies carry heavier armor at speed; gearless enemies (`stalker`, `drone`) multiply naked `TotalMass` directly by `2^(str/10)`.
* **`bat`**: Geared enemies wield higher-energy weapons; gearless enemies multiply projectile/contact damage directly by `2^(bat/10)`.
* **Naked `ArmorQuality` & `Penetration`**: Scale by $P_{\text{mult}}^{0.5}$.
* **Normalized Power**: $\text{EnemyPower} = \text{LEVEL1\_POWER\_ANCHOR} \times \frac{\text{DPS} \times \text{EHP}}{\text{RAW\_LEVEL1\_POWER}} = \text{RewardBudget}$ (`1:1`).

## 7. Economy, Unified 5-Step Pareto Loot Pipeline & Death/Debt

Both **enemies** and **planet-power chests** (`src/config/loot_tables.lua`, `src/items/loot_budget.lua`) execute the exact same 5-step pipeline:

1. **Step 1 (Split)**: `LootBudget = RewardBudget × lootPct`, `XP = RewardBudget - LootBudget` (Chests: `lootPct = 100%`, `0 XP`, `RewardBudget = PlanetRewardPower × chestMult`).
2. **Step 2 (Mean-Preserving Jackpot Roll)**: `RolledBudget = LootBudget × Uniform(0, 2 / AVERAGE_PARETO_BONUS) × Pareto(alpha=2.0)` (`E[mult] = 0.5 × 2.0 = 1.00`).
3. **Step 3 (Guaranteed Drops)**: Spawn guaranteed profile drops and deduct `50%` of sticker value (`remainingBudget = max(0, remainingBudget - charge)`).
4. **Step 4 (Weighted Loot Table at Highest Affordable Level)**: When `Gear` rolls and `remainingBudget >= 0.50 × BaseSticker`, forge the item at the **highest integer `2^(1/10)` Level** affordable by `remainingBudget` (`ItemFactory.highestLevelForBudget`) and deduct `50%` sticker.
5. **Step 5 (Pixels Remainder)**: `PixelsNow = max(0, floor(remainingBudget + 0.5))`.

* **Trade Ratio**: `100%` vendor buy / `50%` loot-charge / `25%` salvage & fuel resale.
* **Death / Impound / Debt**: Flat `150 px` medical bill (shortfall -> `Debt`, `+5% / 60s`), reclaim cost `floor(0.50 * value) + ceil(3.5 * d_hub * bulk)`.

## 8. Drift-Check Audit Checklist (Verify Before Every Release)

* [x] **3-Hit / 1.0s Equal Baseline**: `HP = 100`, `Q = 20`, `Pen = 20`, `M = 75 kg` averages `3.0` hits at `1.0 s/hit` (`BATTERY_BASE_POWER = 66.67`).
* [x] **Exact `2^(1/10)` Scaling**: `10` points in any attribute yields `2.0000×` (`vit`, `str`, `bat`, `acc`).
* [x] **Zero Flat Soak & Mass-Independent Penetration**: Doubling `Pen` yields identical `%` DPS gain at `75 kg` and `300 kg`.
* [x] **Nonlinear Armor Quality**: `4×` sticker value yields `2×` `PieceQuality` (`Value^0.5`).
* [x] **Continuous Power Gear (Zero Rarity Tiers)**: Unbounded Pareto heavy tail (`P(Bonus >= b) = b^-2`), zero discrete rarity tiers.
* [x] **Uncapped Speeds & Swept Anti-Tunneling**: Zero `PROJECTILE_MAX_SPEED` / `MAX_HORIZONTAL_SPEED` / `MAX_FALL_SPEED` / `ARMOR_MIN_SPEED_RATIO` / `PLAYER_MIN_JUMP_SPEED` caps; fast projectiles sweep every `10 px`.
* [x] **Zero Safe Speed + `5% maxHP` Scuff Cushion**: `safeSpeed = 0` everywhere; normal walk/jump ignored by `< 5% maxHP`.
* [x] **Symmetric `0.5 * rate` Windup + `0.5 * rate` Recovery**: Slow firearms telegraph visibly while preserving exact `DPS = energyPerShot / rate`.
* [x] **Newton's Third Law Recoil & Crouch**: All projectile weapons/alts recoil symmetrically; crouching lowers hitbox (`52 -> 30 px`) and braces recoil (`2.5×`).
* [x] **Knockback ↔ Wall-Slam Energy Conservation**: Uncapped `knockbackSpeedFromEnergy` roundtrips identically into wall-slam raw damage.

---

## v0.17.0 Addendum — Universal Newtonian Physics & Ballistic vs. Energy Projectiles

- **Force-Limited Grapple Winch:** $a_{\text{winch}} = \frac{F_{\text{pull}}}{m_{\text{body}}}$ (capped at `reelSpeed`), with $F_{\text{pull}} = F_{\text{base}} \cdot P_{\text{item}}^{0.25}$ (`140 kN` Cable, `195 kN` Heavy Winch, `128 kN` Longline, `165 kN` Mag-Grapple). Vertical hoisting requires $F_{\text{pull}} > m_{\text{body}} g$.
- **Mass-Scaled Aerodynamic Drag:** $d_{\text{eff}} = (k_1 + k_2 v) \cdot \frac{M_{\text{player}}}{m_{\text{body}}}$ so heavier bodies carry greater inertia ($a_d \propto 1/m$).
- **Enemy Motor & Jump:** `motorMassRatio` $= \frac{m_{\text{base}} \sqrt{\text{strMult}}}{m_{\text{total}}}$, $v_{\text{jump}} = \sqrt{\frac{2 E_{\text{jump}}}{m_{\text{total}}}}$.
- **Symmetric Inelastic Knockback ($x + y = 1$):** Both `EnemyAI.damageEnemy` and `PlayerCombat.damagePlayer` split incoming energy into direct damage $x = \frac{M_t}{M_p + M_t}$ and knockback energy $E_{\text{kb}} = y E$ converted via `Physics.knockbackSpeedFromEnergy(E_kb, M_t)` along the incoming velocity vector.
- **Galilean Projectile Velocity:** $\vec{v}_{\text{proj}} = \vec{v}_{\text{muzzle}} + 1.0 \cdot \vec{v}_{\text{shooter}}$.
- **Ballistic Gun vs. Laser Gun:**
  - **Gun:** $g = 1140\text{ px/s}^2$, $k_2 = 0.0012$, $k_1 = 0$, $m_p = 2.5$.
  - **Laser Gun:** $g = 0$, $k_2 = 0.0032$, $k_1 = 1.80$, $m_p = 0.45$.
  - **Natural Despawn:** Hit (wall/creature) or $|\vec{v}| \le 50\text{ px/s}$ (`PROJECTILE_MIN_SPEED`).

## Equal-Power Creature Rule & Pure-Lua Data-Driven Config (NON-NEGOTIABLE)
- **Pure Lua Source of Truth (Zero Build Step)**: All tunable constants (`src/config/constants.lua`), pure physics formulas (`src/config/formulas.lua`), and creature definitions (`src/config/creatures.lua`) live directly in clean Lua files—no Excel importer, no Python, no `build.bat`. `play.bat` launches LÖVE directly.
- **Equal Power at Equal Level**: All creatures of the same level share the exact same baseline constants (`HP_BASE`, `MASS_BASE`, `CHARGE_BASE`, `CHARGE_REGEN_BASE`, `WEAPON_CHARGE_PER_SEC`, `TARGET_HIT_INTERVAL`, `WALK_SPEED_BASE`, `JUMP_SPEED_BASE`) and scale identically by level.
- **Zero Arbitrary Stats / Zero Magic Numbers**: Never hardcode per-creature HP, mass, attack charge, or movement speeds in `enemy_spawner.lua`, and never inflate HP or damage to "compensate" for low mass.
- **Justified Multipliers Only**: Every creature is defined in `src/config/creatures.lua`. Any multiplier other than `1.0` MUST include a written `justification` right next to it (for example: *Probe: Has the advantage of flying, so `hpMult = 0.80`; small and light chassis, so `massMult = 0.70`*).
- **Data-Driven New Creatures**: Adding a new entry to `Creatures.LIST` in `src/config/creatures.lua` automatically makes the new creature spawn on planets, use its configured AI & visual rig/tint, fight with equal-power scaling, and drop loot without touching any other code.

---

## v0.27.0 Addendum — Universal Continual-Learning Neural Architecture (`src/ai/`)

### 1. RMSNorm Residual-Skip GRU Forward Pass (`14,372` float32 params)
Dimensions: `NN_INPUT_SIZE = 116`, `NN_HIDDEN_SIZE = 44`, `NN_GRU_SIZE = 32`, `NN_OUTPUT_SIZE = 12`.

$$
z_1 = W_1 x + b_1, \qquad r_{\text{rms}} = \frac{1}{\sqrt{\frac{1}{H}\sum_{j=1}^{H} z_{1,j}^2 + 10^{-5}}}, \qquad h_1 = \tanh(z_1 \cdot r_{\text{rms}} \odot \gamma)
$$

$$
z_t = \sigma(W_z [h_1; h_{t-1}] + b_z), \qquad r_t = \sigma(W_r [h_1; h_{t-1}] + b_r)
$$

$$
\tilde{h}_t = \tanh(W_h [h_1; r_t \odot h_{t-1}] + b_h), \qquad h_t = (1 - z_t) \odot h_{t-1} + z_t \odot \tilde{h}_t
$$

$$
y_t = \tanh(W_{\text{out}} h_t + W_{\text{skip}} x + b_{\text{out}})
$$

Exact parameter count:
$$
116\cdot 44 + 44 + 44 + 3\cdot((44+32)\cdot 32 + 32) + 12\cdot 32 + 12\cdot 116 + 12 = 14{,}372\;\text{floats}\;(57{,}488\;\text{bytes})
$$

### 2. Function-Preserving Cross-Patch Net2Net Migration (`NNEngine.migrateWeights`)
When a future patch widens the hidden layer $H_{\text{old}} \to H_{\text{new}}$ with new rows zero-initialized ($z_{1,j}=0, \gamma_j=0$ for $j \ge H_{\text{old}}$), RMSNorm invariance holds by rescaling surviving gains:

$$
\gamma^{\text{new}}_j = \gamma^{\text{old}}_j \cdot \sqrt{\frac{H_{\text{old}}}{H_{\text{new}}}}
$$

Because $\sum_{j=1}^{H_{\text{new}}} z_{1,j}^2 = \sum_{j=1}^{H_{\text{old}}} z_{1,j}^2$, the normalized pre-activation matches identically on Frame 0 (measured `maxAbsDiff = 1.04e-07` for `v0.27 -> v0.28`). Newly added output biases default to $-0.65$ (safely below `NN_THRESH_UTILITY = 0.35`).

### 3. Prior-Anchored Continual Learning (`--patch-train=N`)
During post-patch fine-tuning relative to prior anchor weights $w_{\text{anchor}}$ (`NN_ANCHOR_DECAY = 0.004`, variance floor $\epsilon = 0.025$):

$$
w \leftarrow w - \eta \cdot \lambda_{\text{anchor}} (w - w_{\text{anchor}}) \pm \eta \cdot \frac{\hat{m}}{\sqrt{\hat{v}} + \epsilon}
$$

(`+` for ES ascent, `-` for DAgger replay descent). Non-regressing checkpoint promotion scores:

$$
\text{valScore} = \text{valFit} + 250 \cdot \text{valDmg} + 250 \cdot \text{valWin}
$$

### 4. Anti-Pacifist Timeout Penalty (Opt-In During ES Search)
When `rewardOpts.antiPacifist == true` and both fighters survive to timeout (`NN_EPISODE_SECONDS = 11.0`):

$$
R_{\text{ap}} = R - \left(1 - \min(1,\, 2.5 \cdot f_{\text{dmg}})\right) \cdot 180
$$

Leaves `computeEpisodeReward` exact for unit test `#52d` when `antiPacifist` is unset.

### 5. Coherent Neuro-Genetic Breeding (`NNEngine.breedWeights`, `NNEngine.breedGenome`)
Per functional neuron/gate/output unit, draw $t = \operatorname{clip}(-{\alpha} + u(1 + 2\alpha),\, 0,\, 1)$ ($\alpha = 0.25$) and blend weights/traits as $c = t \cdot A + (1 - t) \cdot B + \xi$, with sparse Gaussian mutation (`mutationRate = 0.08`, `mutationSigma = 0.02` for weights; `0.06` for trait genomes clamped to `[0, 1]` drives and `[0.35, 2.50]` multipliers).

### 6. Key `v0.27.0–v0.27.1` Neural & Sight Constants (`src/config/constants.lua`)
- `NN_SIGHT_HALF_W = 960`, `NN_SIGHT_HALF_H = 540`, `NN_SIGHT_RADIUS = sqrt(960^2 + 540^2) ≈ 1101.45 px`
- `AI_CREATURE_DETECT_RANGE = NN_SIGHT_RADIUS`, `GUARD_DETECT_RANGE = NN_SIGHT_RADIUS` (fair `1920x1080` viewport parity across rule-based & neural AI, plus immediate `recentAttacker` retaliation at any range)
- `NN_INPUT_SIZE = 116`, `NN_HIDDEN_SIZE = 44`, `NN_GRU_SIZE = 32`, `NN_OUTPUT_SIZE = 12`
- `NN_THRESH_JUMP = 0.20`, `NN_THRESH_CROUCH = 0.30`, `NN_THRESH_DROP = 0.40`, `NN_THRESH_GRAPPLE = 0.35`, `NN_THRESH_UTILITY = 0.35`
- `NN_ANCHOR_DECAY = 0.004`, `NN_VAL_ARENAS = 8`, `NN_ES_PAIRS = 20`, `NN_EVAL_ARENAS = 4`, `NN_EPISODE_SECONDS = 11.0`
