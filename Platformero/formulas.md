# Starstrider — Canonical Formula & Invariant Specification (v0.13.0)

This document is the **single mathematical source of truth** for **Starstrider // Corporate Frontier**. Every combat, physics, progression, and economy calculation in the codebase must match these equations and constants. Use Section 8 (**Drift-Check Audit Checklist**) to verify that future changes have not strayed from the design pillars.

## 1. Master Pacing Anchors & Constants (`src/config/constants.lua`)

All formulas are driven by named constants—**no magic numbers** inside simulation modules.

| Constant | Value | Role | 
| ----- | ----- | ----- | 
| `BASE_HP` | `100` | Base player & equal-tier creature HP |
| `TARGET_HITS_TO_KILL` | `3` | Average hits to kill when all attributes, Pen & Armor Quality are equal | 
| `TARGET_HIT_INTERVAL` | `1.0 s` | Average seconds per hit (`3 hits × 1.0 s = 3.0 s` equal fight) | 
| `DAMAGE_ROLL_MIN` / `MAX` | `0.50` / `1.50` | Post-mitigation damage roll bounds (mean `= 1.00`) | 
| `BATTERY_BASE_POWER` | `2 * 100 / (3 * 1.0) = 66.67` | Baseline weapon Energy/sec so equal-tier 50% share yields 3-hit kills
| `PROGRESSION_EXPONENT` | `0.5` | Sub-linear Threat & Rarity gear scaling (`x^0.5`) | 
| `LEVEL_POWER_STEP` | `2^(1/10) ≈ 1.07177` | Exact per-level multiplier per `+1` Stat Point (doubles every 10 levels) | 
| `BASE_HUMANOID_MASS` | `75 kg` | Naked character base mass (`BaseMass`) | 
| `BASE_ARMOR_QUALITY` | `1` | Naked creature baseline `ArmorQuality` | 
| `BASE_PENETRATION` | `1` | Naked creature baseline `Penetration` (same unit scale as `ArmorQuality`) | 
| `ARMOR_VALUE_PER_QUALITY` | `4.2` | Market sticker value per `+1.0` `ArmorQuality` | XXX [It's not supposed to be linear!]
| `ARMOR_MIN_SPEED_RATIO` | `0.50` | Minimum movement/acceleration ratio floor under heavy mass | XXX [No hard caps on anything ever. That's not my style. Remove this.]
| `PROJECTILE_KE_SPEED_SCALE` | `25,000` | Converts kinetic energy/mass into playable launch speed (`px/s`) | 
| `PROJECTILE_AIR_DRAG` | `0.00025` | Uniform quadratic air drag for all projectiles | 
| `PROJECTILE_LINEAR_DRAG` | `0.12` | Uniform linear air drag for all projectiles | XXX [Why are there two drags? Explain.]
| `PROJECTILE_MAX_SPEED` | `1,500 px/s` | Anti-tunneling projectile speed cap | XXX [No max speed. We'll just have to calculate frames in advance and predict where stuff ends up after the frame ends. If it proves to be too performance heavy, we'll rethink this.]
| `TILE_WALL_MASS` | `1,000,000 kg` | Solid wall/floor/ceiling mass (`M_wall / (M_body + M_wall) ≈ 1.0`) | 
| `COLLISION_ENERGY_TO_DAMAGE` | `0.0000085` | Converts kinetic energy (`0.5 * m * v^2`) to raw collision damage (and back for knockback) | 
| `COLLISION_SAFE_FALL_SPEED` | `420 px/s` | Vertical landing speed threshold (above `390 px/s` normal jump) | XXX [No speed should be safe. We'll cushion it by ignoring below certain %HP threshold. Remove this.]
| `COLLISION_SAFE_WALL_SPEED` | `220 px/s` | Wall/ceiling/creature impact speed threshold (above `175 px/s` walk) | XXX [No speed should be safe. We'll cushion it by ignoring below certain %HP threshold. Remove this.]
| `COLLISION_MIN_HP_RATIO` | `0.01` | Ignore collision damage if post-mitigation damage `< 1%` of `maxHP` | 
| `COLLISION_PEN_PER_KG` | `1 / 75` | Mass-scaled collision Penetration (`BASE_PENETRATION / PLAYER_MASS`) | 
| `HUB_DISTANCE_POWER_SCALE` | `0.045` | Enemy Power scaling per LY distance from Central Hub `(0, 0)` | 
| `ENEMY_POWER_VARIANCE_MIN` / `MAX` | `0.75` / `1.30` | Per-enemy random Power roll around planet baseline | 
| `GUARDIAN_POWER_MULTIPLIER` | `100` | Vault Guardian Power multiplier over standard enemies | 
| `OMEGA_POWER_MULTIPLIER` | `1000` | Final Boss Power multiplier over standard enemies | 
| `REWARD_UNITS_PER_POWER` | `1` | Linear Reward Units (Base XP + Extra Pixels) per Enemy Power | 
| `LOOT_CHARGE_RATIO` | `0.50` | Dropped items deduct `50%` of sticker value from enemy pixel budget | 
| `ITEM_SALVAGE_RATIO` / `FUEL_SELL_RATIO` | `0.25` | `100%` vendor buy / `50%` loot-charge / `25%` resale/salvage economy | 

## 2. Progression, Attributes & Power Invariant

### Core Power Invariant

$$
\text{Power} = \text{DPS} \times \text{EHP}
$$

* Player `Power` grows **linearly with play time** and **exponentially with level**.

* Every level-up grants **+1 Stat Point** (`2^(1/10)` multiplier to one attribute, assuming that attribute scales linearly with power).

* XP required for next level:
  
  XXX [I don't understand this formula. Double check it. Look at Epic Adventure System leveling if unsure.]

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
| **Strength (`str`)** | **EHP** | $E_{\text{move}} = E_{\text{move,base}} \cdot M(\text{str})$, $E_{\text{jump}} = E_{\text{jump,base}} \cdot M(\text{str})$ | Lets player carry heavier Armor Mass at the same speed | 
| **Battery (`bat`)** | **DPS** | $E_{\text{shot}} = E_{\text{shot,base}} \cdot M(\text{bat})$, $\text{maxEnergy} = \lfloor (100 + \text{armor.maxEnergy}) \cdot M(\text{bat}) + 0.5 \rfloor$ | Scales outgoing weapon energy & suit capacity | 
| **Accuracy (`acc`)** | **DPS** | $\text{CR} = M(\text{acc}) - 1$ | Scales Crit Chance & Crit Damage cleanly | 

### Exact Accuracy Crit Identity

$$
\text{CritChance} = \frac{\text{CR}}{\text{CR} + 1}, \qquad \text{CritDamageMult} = \text{CR} + 2
$$

$$
\mathbb{E}[\text{DamageMult}] = (1 - \text{CritChance}) \cdot 1 + \text{CritChance} \cdot (\text{CR} + 2) = \text{CR} + 1 = 2^{\text{acc}/10}
$$

### Gear Threat & Rarity Scaling (`src/items/item_factory.lua`)

XXX [There should be no gear rarity tier. That's a stupid concept. We'll rank weapons by their power. More powerful weapons will naturally have a lower drop rate.]

$$
\text{ThreatMult}(T) = T^{0.5}, \qquad \text{RarityMult}(R) = R^{0.5}, \qquad \text{GearScale} = T^{0.5} \cdot R^{0.5}
$$

## 3. Armor, Mass & Decoupled Mitigation

### Additive Armor Quality & Total Mass

Every creature has a naked baseline (`BASE_ARMOR_QUALITY = 1`, `BaseMass`). Equipped armor adds both quality and mass:

$$
\text{ArmorQuality} = \text{BASE\_ARMOR\_QUALITY} + \sum \text{PieceQuality}, \qquad \text{PieceQuality} = \frac{\text{StickerValue}}{\text{ARMOR\_VALUE\_PER\_QUALITY}}
$$

$$
\text{TotalMass} = \text{BaseMass} + \sum \text{ArmorMass}
$$

### Decoupled Pure `%` Mitigation (Zero Flat Soak)

Penetration acts **strictly against `ArmorQuality`** (100% independent of `TotalMass`). Armor Mass independently cushions damage linearly:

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

* **Zero flat soak**: `100` damage and `10` damage both take the exact same percentage share.

* **Mass-independence of Penetration**: Doubling `Pen` produces the exact same `%` DPS gain regardless of whether `TotalMass` is `75 kg` or `600 kg`.

* **Linear Mass EHP**: Doubling `TotalMass` (`BaseMass / TotalMass = 0.50`) cleanly doubles `EHP`.

## 4. Weapons, Kinetic Projectiles & Combat Damage Pipeline

### Equal-Battery Weapon Output (`src/items/item_factory.lua`, `src/player/player_combat.lua`)

XXX [Let's add attack animation time for firearms, so that slower weapons don't get an unfair advantage. Let that animation be 0.5 of weapon's cooldown before the cooldown, and 0.5 after]

All weapons of output the **exact same Battery Power** (`Energy/sec = Damage / Firing_Speed`), differing in fire rate (slower shots get more energy), pellet count, projectile mass (`projMass`), and Penetration:

$$
E_{\text{shot,base}} = \text{BATTERY\_BASE\_POWER} \times \text{rate} \times \text{GearScale} \times \text{LoanerMult}
$$

$$
E_{\text{proj}} = \frac{E_{\text{shot,base}} \cdot M(\text{bat})}{\text{pellets}}
$$

### Ballistic Launch Speed, Uniform Drag & Impact-Speed Damage (`src/world/physics.lua`, `src/entities/projectiles.lua`)

* **Launch velocity** from projectile kinetic energy and mass:

  $$
  v_0 = \text{clamp}\!\left(\sqrt{\frac{2 \cdot E_{\text{proj}} \cdot \text{PROJECTILE\_KE\_SPEED\_SCALE}}{M_p}},\; 0,\; \text{PROJECTILE\_MAX\_SPEED}\right)
  $$

* **Uniform aerodynamic drag** (all projectiles share the same drag coefficients):
  

  $$
  \text{damping} = \frac{1}{1 + (\text{PROJECTILE\_LINEAR\_DRAG} + \text{PROJECTILE\_AIR\_DRAG} \cdot \Vert{}\vec{v}\Vert{}) \cdot \Delta t}
  $$

* **Ballistic impact energy** is computed from **actual relative impact velocity** $\Vert{}\vec{v}_{\text{proj}} - \vec{v}_{\text{target}}\Vert{}$:
  

  $$
  E_{\text{impact}} = \frac{\frac{1}{2} M_p \Vert{}\vec{v}_{\text{rel}}\Vert{}^2}{\text{PROJECTILE\_KE\_SPEED\_SCALE}} \times \text{CritMult}
  $$

* **Explosives** (`blast > 0`) deliver chemical payload energy scaled directly from Battery (`E_shot`), independent of impact speed.

### Inelastic Damage vs. Knockback Split (`x + y = 1`) (`src/entities/enemy_ai.lua`)

On impact with target mass $M_t$ and projectile mass $M_p$:

$$
x = \frac{M_t}{M_p + M_t} \quad (\text{direct damage share}), \qquad y = \frac{M_p}{M_p + M_t} = 1 - x \quad (\text{knockback energy share})
$$

$$
E_{\text{direct}} = x \cdot E_{\text{impact}}, \qquad E_{\text{kb}} = y \cdot E_{\text{impact}}
$$

### Post-Mitigation Roll (`50%–150%`)

$$
\text{Damage}_{\text{mit}} = E_{\text{direct}} \times \text{DamageShare}(\text{Pen}, \text{ArmorQuality}, M_t, M_{\text{base}})
$$

$$
\text{Damage}_{\text{final}} = \max\!\left(1,\; \left\lfloor \text{Damage}_{\text{mit}} \cdot U(0.50,\, 1.50) + 0.5 \right\rfloor\right)
$$

## 5. Newtonian Movement, Restitution & Unified Collision Physics (`src/world/physics.lua`)

### Energy-Derived Movement Speeds (`src/player/player_stats.lua`)

$$
v_{\text{walk}} = \sqrt{\frac{2 \cdot E_{\text{move}}}{\text{TotalMass}}}, \qquad v_{\text{jump}} = \max\!\left(v_{\text{jump,min}},\; \sqrt{\frac{2 \cdot E_{\text{jump}}}{\text{TotalMass}}}\right)
$$

$$
v_{\text{dash}} = v_{\text{dash,base}} \cdot \max\!\left(0.50,\; \sqrt{\frac{\text{BaseMass} \cdot M(\text{str})}{\text{TotalMass}}}\right)
$$

* **Forces & Impulses**: $\Delta \vec{v} = \frac{\vec{F}}{m} \Delta t$, instant impulse $\Delta \vec{v} = \frac{\vec{J}}{m}$.

* **Tether / Grapple**: Solved strictly in **velocity space** (zero position teleportation) so canceling mid-pull preserves 100% of upward and tangential momentum.

### Per-Tile Restitution & Geometric Mean (`src/config/tiles.lua`, `src/world/physics.lua`)

Each tile material has a realistic coefficient of restitution $e \in [0, 1]$ (`DIRT = 0.10`, `TURF = 0.14`, `ROCK = 0.34`, `RUIN = 0.38`, `CATWALK = 0.44`, `DOOR_CLOSED = 0.50`, `METAL = 0.52`). Combined bounce between two surfaces:

$$
e_{\text{eff}} = \sqrt{e_1 \cdot e_2}
$$

### Unified Kinetic Collision Damage & Conservation of Energy

When a body of mass $m_1$ hits an object of mass $m_2$ (for walls/floors/ceilings, $m_2 = \text{TILE\_WALL\_MASS} = 10^6\text{ kg}$) at relative speed $v$:

$$
v_{\text{excess}} = \max(0,\; \vert{}v\vert{} - v_{\text{safe}})
$$

$$
\text{RawCollisionDmg} = \frac{1}{2} m_1 v_{\text{excess}}^2 \cdot \text{COLLISION\_ENERGY\_TO\_DAMAGE} \cdot \left(\frac{m_2}{m_1 + m_2}\right) \cdot (1 - e_{\text{eff}}^2)
$$

* Rebound energy ($e_{\text{eff}}^2$) + deformation/damage energy ($1 - e_{\text{eff}}^2$) always sums to `1.0`.

### Energy-Conserving Knockback Velocity

Knockback velocity is derived directly from $E_{\text{kb}} = y \cdot E_{\text{impact}}$ using the exact same `COLLISION_ENERGY_TO_DAMAGE` constant:

$$
v_{\text{kb}} = \text{clamp}\!\left(\sqrt{\frac{2 \cdot E_{\text{kb}}}{M_t \cdot \text{COLLISION\_ENERGY\_TO\_DAMAGE}}},\; 0,\; \text{MAX\_HORIZONTAL\_SPEED}\right)
$$

An immediate wall slam recovers $\approx (1 - e_{\text{eff}}^2) \cdot y \cdot E_{\text{impact}}$ raw damage—zero energy created or destroyed.

### Mass-Scaled Collision Penetration (Square-Cube Law) & Scuff Filter

$$
\text{CollisionPen}(m) = m \times \text{COLLISION\_PEN\_PER\_KG} = m \times \frac{\text{BASE\_PENETRATION}}{\text{PLAYER\_MASS}}
$$

* **Wall / floor / ceiling hit**: Uses the colliding creature's **own mass** ($m = M_{\text{self}}$). High `ArmorQuality` is never bypassed; light creatures survive impacts while heavy armor/bosses crunch harder.

* **Creature-to-creature ram**: Uses the **opposing creature's mass** ($m = M_{\text{other}}$).

* **Scuff filter**: Collision damage is applied **only if** $\text{MitigatedCollisionDmg} \ge 0.01 \times \text{maxHP}$; sub-1% scuffs are silently ignored.

## 6. Enemy Scaling & Encounter Power (`src/entities/enemy_spawner.lua`, `src/items/loot_budget.lua`)

### Hub-Distance & Randomized Enemy Power

For a planet at coordinates $(x, y)$ relative to Central Hub $(0, 0)$:

$$
d_{\text{hub}} = \sqrt{x^2 + y^2}, \qquad \text{DistanceScale} = 1 + d_{\text{hub}} \cdot \text{HUB\_DISTANCE\_POWER\_SCALE}
$$

$$
\text{TargetPowerScale} = \text{DistanceScale} \times U(0.75,\, 1.30) \times \text{BossMult}
$$

$$
\text{StatScale} = \sqrt{\text{TargetPowerScale}}, \qquad \text{QualityScale} = \text{DistanceScale}^{0.25}
$$

### Balanced Baseline Stats (3 Hits / 1.0 s Equal-Stat Anchor)

$$
\text{BaseTargetEHP} = \frac{\text{PLAYER\_BASE\_HP}}{\text{DamageShare}(20, 20, 75, 75)} = 200
$$

$$
\text{HP} = \left\lfloor \text{BaseTargetEHP} \cdot \text{StatScale} \cdot w_{\text{hp}} \cdot \text{DamageShare}_{\text{enemy}} + 0.5 \right\rfloor
$$

$$
\text{DMG} = \left\lfloor \text{BATTERY\_BASE\_POWER} \cdot \text{StatScale} \cdot w_{\text{dmg}} \cdot \text{AttackInterval} + 0.5 \right\rfloor
$$

$$
\text{EnemyPower} = \left(\frac{\text{DMG}}{\text{AttackInterval}}\right) \times \left(\frac{\text{maxHP}}{\text{DamageShare}_{\text{enemy}}}\right)
$$

### Simultaneous Multi-Enemy Encounter Power

$$
P_{\text{encounter}} = \left(\sum_i \sqrt{P_i}\right)^2
$$

## 7. Economy, Loot Budget, Vendors & Death/Debt

### Power-Driven Loot Budget (`src/items/loot_budget.lua`)

$$
\text{RewardUnits} = \text{EnemyPower} \times \text{REWARD\_UNITS\_PER\_POWER}
$$

$$
\text{BaseXP} = \max\!\left(5,\; \left\lfloor \text{RewardUnits} \cdot (1 - \text{goldPct}) + 0.5 \right\rfloor\right)
$$

$$
\text{RolledPixelBudget} = \text{RewardUnits} \cdot \text{goldPct} \cdot U(0.0,\, 2.0)
$$

$$
\text{LootCharge} = 0.50 \times \sum \text{DroppedItemStickerValue}
$$

$$
\text{PixelsNow} = \max\!\left(0,\; \left\lfloor \text{RolledPixelBudget} - \text{LootCharge} + 0.5 \right\rfloor\right) \quad (\text{zero loot debt})
$$

### 100% / 50% / 25% Trade & Hub Quartermaster (`src/items/vendor_stock.lua`)

* **Vendor Buy Price**: `100%` of item sticker value.

* **Loot-Budget Deduction**: `50%` of item sticker value (`LOOT_CHARGE_RATIO = 0.50`).

* **Player Salvage / Fuel Resale**: `25%` of sticker value (`ITEM_SALVAGE_RATIO = 0.25`, `FUEL_SELL_RATIO = 0.25`).

* **Hub Vendor Sticker Budget**: $\text{Budget}(T) = \lfloor \text{VENDOR\_BASE\_BUDGET} \cdot T^{0.5} + 0.5 \rfloor$ (persisted per Hub; restock fee `75 px`).

### Death, Impound & Debt (`src/player/player_death.lua`, `src/core/game_state.lua`)

* **Medical Fee**: Flat `150 px`; any unpaid shortfall adds to Corporate `Debt`.

* **Debt Interest**: `+5%` every `60 s` (`DEBT_INTEREST_RATE = 0.05`).

* **Gear Impound Reclaim Cost** (non-loaner items):
  

  $$
  \text{ReclaimCost} = \lfloor 0.50 \cdot \text{value} \rfloor + \lceil 3.5 \cdot d_{\text{hub}} \cdot \text{bulk} \rceil
  $$

## 8. Drift-Check Audit Checklist (Verify Before Every Release)

Use these 10 mathematical invariants (all mirrored in `src/game/smoke_and_tests.lua --test`) to verify the game has never strayed:

* \[ \] **3-Hit / 1.0s Equal Baseline**: Equal-stat creature (`HP = 100`, `Q = 20`, `Pen = 20`, `M = 75 kg`) averages exactly `3.0` hits at `1.0 s/hit` (`BATTERY_BASE_POWER = 66.67`, `DamageShare = 0.50`).

* \[ \] **Exact `2^(1/10)` Scaling**: `10` points in any attribute yields `2.0000×` (`vit` HP, `str` Move/Jump Energy, `bat` Shot Energy, `acc` Expected Crit Mult `= CR + 1`).

* \[ \] **Zero Flat Soak**: `calculateDamageTaken(100, Q, Pen)` and `calculateDamageTaken(10, Q, Pen)` scale linearly by the exact same `DamageShare`.

* \[ \] **Mass-Independence of Penetration**: Doubling `Pen` gives the identical `%` DPS gain at `TotalMass = 75 kg` and `TotalMass = 300 kg`.

* \[ \] **Linear Mass EHP**: Doubling `TotalMass` cleanly halves `DamageShare` (doubles `EHP`).

* \[ \] **Equal Battery DPS**: Fast weapons (Pistol) and slow weapons (Railgun) of the same tier produce identical `energyPerShot / rate`.

* \[ \] **Kinetic Energy Roundtrip**: Launching at `projectileSpeedFromEnergy(E, m)` and impacting immediately recovers `E` via `projectileEnergyFromSpeed(v, m)`.

* \[ \] **Knockback** $\leftrightarrow$ **Wall-Slam Conservation**: Knockback energy `y * E` converted via `knockbackSpeedFromEnergy` roundtrips into `y * E` raw wall-slam damage at `e = 0`, and `(1 - e^2) * y * E` for `e > 0`.

* \[ \] **Square-Cube Collision Protection**: `Q = 100,000` at `75 kg` is never bypassed by a wall slam; `150 kg` rammer has `6×` the collision Penetration of a `25 kg` drone; `< 1%` maxHP scuffs deal `0` damage.

* \[ \] **Economy & Loot Budget Lock**: `100%` buy / `50%` loot deduction (with `pixelsNow >= 0`, zero loot debt) / `25%` salvage, and `Power = DPS * EHP` across all spawned enemies.