-- =============================================================================
-- CANONICAL PURE PHYSICS & BALANCE FORMULAS (src/config/formulas.lua)
-- Single source of truth for all pure mathematical equations in Platformero.
-- All constants come from src/config/constants.lua (pure-Lua single source of
-- truth; zero build step).
-- Stateful simulation loops remain in src/world/ and src/entities/.
-- =============================================================================

local Constants = require("src.config.constants")

local Formulas = {}

local LOG2 = math.log(2)
local MIN_MASS = 0.1

-- -----------------------------------------------------------------------------
-- 1. Attributes & Core Resources (HP, Vitality, Battery, Charge, Strength, Acc)
-- -----------------------------------------------------------------------------

-- Exponential attribute multiplier from invested stat points:
--   M(p) = ATTRIBUTE_STEP^p = 2^(p / 10)  (doubles every 10 points; negative points scale smoothly < 1).
function Formulas.attributeMultiplier(points)
    return math.pow(Constants.ATTRIBUTE_STEP, points or 0)
end

-- Effective Vitality attribute from invested Vitality points:
--   Vitality = VITALITY_BASE * 2^(vitPoints / 10).
function Formulas.vitality(vitPoints)
    return Constants.VITALITY_BASE * Formulas.attributeMultiplier(vitPoints)
end

-- Maximum HP derived from Vitality plus any flat armor HP bonus:
--   maxHP = (Vitality * HP_PER_VITALITY) + bonusHP  [HP].
function Formulas.maxHP(vitality, bonusHP)
    return (vitality * Constants.HP_PER_VITALITY) + (bonusHP or 0)
end

-- Effective Battery attribute from invested Battery points:
--   Battery = BATTERY_BASE * 2^(batPoints / 10).
function Formulas.battery(batPoints)
    return Constants.BATTERY_BASE * Formulas.attributeMultiplier(batPoints)
end

-- Maximum suit Charge capacity derived from Battery plus any flat armor Charge bonus:
--   maxCharge = (Battery * CHARGE_PER_BATTERY) + bonusCharge  [C].
function Formulas.maxCharge(battery, bonusCharge)
    return (battery * Constants.CHARGE_PER_BATTERY) + (bonusCharge or 0)
end

-- Continuous suit Charge recharge current (never pauses after firing):
--   chargeRegen = maxCharge * CHARGE_REGEN_RATIO_PER_SEC  [C/s].
function Formulas.chargeRegen(maxCharge)
    return maxCharge * Constants.CHARGE_REGEN_RATIO_PER_SEC
end

-- Effective Strength attribute from invested Strength points (scales walk/jump work & bracing):
--   Strength = STRENGTH_BASE * 2^(strPoints / 10).
function Formulas.strength(strPoints)
    return Constants.STRENGTH_BASE * Formulas.attributeMultiplier(strPoints)
end

-- Effective Accuracy attribute from invested Accuracy points (drives Crit Rating):
--   Accuracy = ACCURACY_BASE * 2^(accPoints / 10).
function Formulas.accuracy(accPoints)
    return Constants.ACCURACY_BASE * Formulas.attributeMultiplier(accPoints)
end

-- Dimensionless Crit Rating derived from Accuracy:
--   CR = max(0, Accuracy - 1).
function Formulas.critRating(accuracy)
    return math.max(0, (accuracy or Constants.ACCURACY_BASE) - 1.0)
end

-- Critical hit probability from Crit Rating (approaches 100% asymptotically):
--   CritChance = CR / (CR + 1).
function Formulas.critChance(critRating)
    local cr = math.max(0, critRating or 0)
    return cr / (cr + 1.0)
end

-- Critical hit damage multiplier from Crit Rating:
--   CritMult = CR + 2  (guarantees exact E[DamageMult] = CR + 1 = 2^(acc / 10)).
function Formulas.critDamageMultiplier(critRating)
    return math.max(0, critRating or 0) + 2.0
end

-- -----------------------------------------------------------------------------
-- 2. Weapons, Ballistics & Pure Quadratic Drag (Real SI-Style Units: C, J, kg)
-- -----------------------------------------------------------------------------

-- Suit Charge consumed per shot for a weapon of given Gear Rating, random roll, and fire rate:
--   chargePerShot = (WEAPON_CHARGE_DRAW_BASE * itemRating^GEAR_STAT_EXPONENT * roll) / firingRate  [C/shot].
function Formulas.weaponChargePerShot(itemRating, randomRoll, firingRate)
    local statScale = math.pow(math.max(0.1, itemRating or 1.0), Constants.GEAR_STAT_EXPONENT)
    local rate = math.max(1e-4, firingRate or 1.0)
    return (Constants.WEAPON_CHARGE_DRAW_BASE * statScale * (randomRoll or Constants.GEAR_RANDOM_ROLL_MEAN)) / rate
end

-- Muzzle Kinetic Energy imparted to a shot from the Charge spent:
--   muzzleKE = chargePerShot * JOULES_PER_CHARGE  [J = kg*px^2/s^2].
function Formulas.muzzleKE(chargePerShot)
    return math.max(0, chargePerShot or 0) * Constants.JOULES_PER_CHARGE
end

-- Uncapped Newtonian launch velocity from Muzzle Kinetic Energy and projectile mass:
--   v0 = sqrt(2 * muzzleKE / projMass)  [px/s].
-- Gun projectile mass scaled by weapon level (same 2^(level/10) curve as charge cost):
--   projMass = baseProjMass * 2^(level / 10)  [kg].
--   Because both shot KE and projMass scale by 2^(level/10), muzzle speed v0 = sqrt(2*KE/m) stays constant across all levels.
function Formulas.weaponProjectileMass(baseProjMass, level)
    return math.max(MIN_MASS, baseProjMass or Constants.BALLISTIC_MASS) * math.pow(2, (level or 0) / 10)
end

function Formulas.muzzleSpeed(muzzleKE, projMass)
    local ke = math.max(0, muzzleKE or 0)
    local m = math.max(MIN_MASS, projMass or 1.0)
    return math.sqrt((2.0 * ke) / m)
end

-- Implicit Euler velocity damping factor for pure quadratic aerodynamic drag (F_d ~ k2 * v^2):
--   damping = 1 / (1 + dragCoeff * |v| * dt)  [dimensionless in (0, 1]].
function Formulas.quadraticDragDamping(dragCoeff, speed, dt)
    return 1.0 / (1.0 + math.max(0, dragCoeff or 0) * math.abs(speed or 0) * math.max(0, dt or 0))
end

-- Kinetic Energy delivered by a projectile impacting at relative speed |v_proj - v_target|:
--   impactKE = 0.5 * projMass * relSpeed^2  [J].
function Formulas.impactKE(projMass, relSpeed)
    local m = math.max(MIN_MASS, projMass or 1.0)
    local v = math.abs(relSpeed or 0)
    return 0.5 * m * v * v
end

-- -----------------------------------------------------------------------------
-- 3. Inelastic Split, Recoil, Knockback & Universal Kinetic Damage
-- -----------------------------------------------------------------------------

-- Fraction x of impact Kinetic Energy absorbed as direct deformation damage in an inelastic hit:
--   x = targetMass / (projMass + targetMass);  remaining (1 - x) transfers into knockback KE.
function Formulas.inelasticDamageShare(projMass, targetMass)
    local mp = math.max(MIN_MASS, projMass or 1.0)
    local mt = math.max(MIN_MASS, targetMass or Constants.MASS_BASE)
    return mt / (mp + mt)
end

-- Newton's Third Law recoil momentum magnitude imparted to the shooter when firing:
--   J = pellets * projMass * muzzleSpeed * RECOIL_MOMENTUM_SCALE  [kg*px/s].

-- Exact energy-conserving shot & recoil solver (100% Newtonian: E_bullet + E_recoil = shotKE):
--   - Mid-air (onGround = false): two-body split where bullet gets M/(M+m) of shotKE and
--     shooter recoils with m/(M+m) of shotKE (zero free energy).
--   - Grounded (onGround = true): floor absorbs downward recoil (sin(aim) <= 0) and legs brace
--     horizontally up to `braceImpulse = M * walkSpeed * GROUND_RECOIL_BRACE_MULT * sqrt(crouchMult)`.
--     Every joule of recoil prevented by bracing goes directly into a faster, harder-hitting bullet!
--   Returns: launchSpeed [px/s], recoilJx [kg*px/s], recoilJy [kg*px/s].
function Formulas.solveShotRecoilAndSpeed(shotKE, totalProjMass, shooterMass, aimAngle, onGround, braceImpulse)
    local E = math.max(0, shotKE or 0)
    local m = math.max(MIN_MASS, totalProjMass or 1.0)
    local M = math.max(MIN_MASS, shooterMass or Constants.MASS_BASE)
    if E <= 0 then return 0, 0, 0 end

    local cosA = math.cos(aimAngle or 0)
    local sinA = math.sin(aimAngle or 0)

    if not onGround then
        -- Pure two-body energy + momentum conservation in mid-air
        local vBullet = math.sqrt((2.0 * E / m) * (M / (M + m)))
        local jMag = m * vBullet * Constants.RECOIL_MOMENTUM_SCALE
        return vBullet, -cosA * jMag, -sinA * jMag
    end

    -- Grounded: floor blocks downward recoil (jy > 0), legs brace horizontal recoil up to jBrace
    local cx = math.abs(cosA)
    local sy = sinA > 0 and sinA or 0 -- only upward recoil (shooting downward) lifts shooter off floor
    local jBrace = math.max(0, braceImpulse or 0)

    -- Subcase A: fully braced horizontally (m * v * cx <= jBrace -> recoilJx = 0)
    local vFullBrace = math.sqrt((2.0 * E) / (m * (1.0 + (m * sy * sy) / M)))
    if (m * vFullBrace * cx) <= jBrace + 1e-9 then
        local jy = -sy * m * vFullBrace * Constants.RECOIL_MOMENTUM_SCALE
        return vFullBrace, 0, jy
    end

    -- Subcase B: partially braced horizontally -> solve exact quadratic A*v^2 - B*v + C = 0
    local A = 0.5 * m * (1.0 + (m * (cx * cx + sy * sy)) / M)
    local B = (m * cx * jBrace) / M
    local C = (jBrace * jBrace) / (2.0 * M) - E
    local disc = math.max(0, B * B - 4.0 * A * C)
    local vPartial = (B + math.sqrt(disc)) / (2.0 * A)

    local jxMag = math.max(0, m * vPartial * cx - jBrace) * Constants.RECOIL_MOMENTUM_SCALE
    local jx = (cosA >= 0) and -jxMag or jxMag
    local jy = -sy * m * vPartial * Constants.RECOIL_MOMENTUM_SCALE
    return vPartial, jx, jy
end

function Formulas.recoilImpulse(pellets, projMass, muzzleSpeed)
    return math.max(1, pellets or 1) * math.max(MIN_MASS, projMass or 1.0) * math.abs(muzzleSpeed or 0) * Constants.RECOIL_MOMENTUM_SCALE
end

-- Exact energy-conserving knockback velocity imparted to a target of targetMass from recoilKE:
--   v_kb = sqrt(2 * recoilKE / targetMass)  [px/s].
function Formulas.knockbackSpeed(recoilKE, targetMass)
    local ke = math.max(0, recoilKE or 0)
    local m = math.max(MIN_MASS, targetMass or Constants.MASS_BASE)
    return math.sqrt((2.0 * ke) / m)
end

-- Universal conversion from absorbed Kinetic Energy (Joules) into raw pre-mitigation HP damage:
--   rawDamage = absorbedKE * DAMAGE_PER_JOULE  [HP]  (shared identically by bullets, falls, and wall slams).
function Formulas.rawKineticDamage(absorbedKE)
    return math.max(0, absorbedKE or 0) * Constants.DAMAGE_PER_JOULE
end

-- Kinetic Energy lost to deformation when selfMass collides with otherMass at impactSpeed:
--   absorbedKE = 0.5 * m1 * v^2 * (m2 / (m1 + m2)) * (1 - e^2)  [J], where e is effective restitution.
function Formulas.collisionAbsorbedKE(selfMass, otherMass, impactSpeed, restitution)
    local m1 = math.max(MIN_MASS, selfMass or Constants.MASS_BASE)
    local m2 = math.max(MIN_MASS, otherMass or Constants.TILE_WALL_MASS)
    local v = math.abs(impactSpeed or 0)
    local e = math.max(0, math.min(1, restitution or 0))
    return 0.5 * m1 * v * v * (m2 / (m1 + m2)) * (1.0 - e * e)
end

-- Raw pre-mitigation HP damage from any solid collision (wall, floor, ceiling, or creature ram):
--   rawDamage = collisionAbsorbedKE(m1, m2, v, e) * DAMAGE_PER_JOULE  [HP].
function Formulas.collisionRawDamage(selfMass, otherMass, impactSpeed, restitution)
    return Formulas.rawKineticDamage(Formulas.collisionAbsorbedKE(selfMass, otherMass, impactSpeed, restitution))
end

-- Mass-scaled collision Penetration (Square-Cube Law):
--   collisionPen = mass * COLLISION_PEN_PER_KG  [pen].
function Formulas.collisionPenetration(mass)
    return math.max(MIN_MASS, mass or Constants.MASS_BASE) * Constants.COLLISION_PEN_PER_KG
end

-- Scuff cushion filter: returns true only when post-mitigation collision damage meets or exceeds 5% maxHP:
--   mitigatedDamage >= maxHP * COLLISION_MIN_HP_RATIO.
function Formulas.exceedsScuffThreshold(mitigatedDamage, maxHP)
    return (mitigatedDamage or 0) >= math.max(0, maxHP or Constants.HP_BASE) * Constants.COLLISION_MIN_HP_RATIO
end

-- -----------------------------------------------------------------------------
-- 4. Armor, Movement Work & Body Drag
-- -----------------------------------------------------------------------------

-- Effective Armor Rating from Armor Quality, incoming Penetration, and Naked+Armor Mass ONLY:
--   AR = AR_BASE * (TotalQ / (Pen + TotalQ)) * (nakedPlusArmorMass / MASS_BASE).
-- NEVER pass weapon, grapple, pack, or backpack mass here!
function Formulas.armorRating(totalQuality, penetration, nakedPlusArmorMass)
    local q = math.max(0, totalQuality or Constants.ARMOR_QUALITY_BASE)
    local pen = math.max(0, penetration or Constants.PENETRATION_BASE)
    local denom = pen + q
    if denom <= 0 then
        return 0
    end
    return Constants.AR_BASE * (q / denom) * (math.max(MIN_MASS, nakedPlusArmorMass or Constants.MASS_BASE) / Constants.MASS_BASE)
end

-- Equipped armor mass added at integer Gear Level L:
--   armorMass(L) = (2^(L / 10) - 1) * MASS_BASE  [kg]  (so TotalMass = 2^(L / 10) * MASS_BASE).
function Formulas.armorMass(level)
    local scale = math.pow(Constants.ATTRIBUTE_STEP, math.max(0, level or 0))
    return (scale - 1.0) * Constants.MASS_BASE
end

-- Equipped armor quality bonus added at integer Gear Level L:
--   armorQuality(L) = (2^(L / 10) - 1) * ARMOR_QUALITY_BASE  (so TotalQ = 2^(L / 10) * ARMOR_QUALITY_BASE).
function Formulas.armorQuality(level)
    local scale = math.pow(Constants.ATTRIBUTE_STEP, math.max(0, level or 0))
    return (scale - 1.0) * Constants.ARMOR_QUALITY_BASE
end

-- Weapon penetration bonus added at integer Gear Level L:
--   weaponPen(L) = (2^(L / 10) - 1) * PENETRATION_BASE  (so TotalPen = 2^(L / 10) * PENETRATION_BASE).
function Formulas.weaponPenetration(level)
    local scale = math.pow(Constants.ATTRIBUTE_STEP, math.max(0, level or 0))
    return (scale - 1.0) * Constants.PENETRATION_BASE
end

-- Work-Energy Theorem movement/jump velocity for any creature (unified for WALK_WORK_BASE & JUMP_WORK_BASE):
--   v = sqrt(2 * baseWork * Strength / totalMass)  [px/s].
function Formulas.actuatorSpeed(baseWork, strength, totalMass)
    local w = math.max(0, baseWork or 0) * math.max(0.1, strength or Constants.STRENGTH_BASE)
    local m = math.max(MIN_MASS, totalMass or Constants.MASS_BASE)
    return math.sqrt((2.0 * w) / m)
end

-- Mass-scaled aerodynamic damping for creature bodies (heavier bodies carry greater inertia):
--   damping = 1 / (1 + (stokesDrag + quadDrag * |v|) * (MASS_BASE / bodyMass) * dt).
function Formulas.bodyAirDragDamping(stokesDrag, quadDrag, speed, bodyMass, dt)
    local dragMassScale = Constants.MASS_BASE / math.max(MIN_MASS, bodyMass or Constants.MASS_BASE)
    return 1.0 / (1.0 + ((stokesDrag or 0) + (quadDrag or 0) * math.abs(speed or 0)) * dragMassScale * math.max(0, dt or 0))
end

-- -----------------------------------------------------------------------------
-- 5. Progression, Gear Rating & Pareto Loot
-- -----------------------------------------------------------------------------

-- Continuous Gear Rating from integer Gear Level L (supports negative levels for weak enemies):
--   P_item(L) = ATTRIBUTE_STEP^(L - 1) = 2^((L - 1) / 10).
function Formulas.gearRatingFromLevel(level)
    return math.pow(Constants.ATTRIBUTE_STEP, (level or 1) - 1)
end

-- Inverse conversion from Gear Rating to highest integer Gear Level (floored so drops never exceed budget):
--   L = max(1, floor(1 + 10 * log2(itemRating))).
function Formulas.gearLevelFromRating(itemRating)
    local r = math.max(1.0, itemRating or 1.0)
    return math.max(1, math.floor(1 + 10 * (math.log(r) / LOG2) + 1e-9))
end

-- Market sticker value for an item at integer Gear Level L:
--   StickerValue(L) = round(baseSticker * P_item(L)^2)  [px currency].
function Formulas.stickerValueFromLevel(level, baseSticker)
    local r = Formulas.gearRatingFromLevel(level)
    return math.floor((baseSticker or Constants.GEAR_BASE_VALUE) * (r * r) + 0.5)
end

-- XP required to advance from level L to L + 1 (keeps time-to-level constant as Combat Rating doubles every 5 levels):
--   XP_next(L) = round(100 * 2^((L - 1) / 5)).
function Formulas.xpForNextLevel(level)
    return math.floor(100 * math.pow(2, math.max(0, (level or 1) - 1) / 5.0) + 0.5)
end

-- Non-Newtonian sniper rocket speed-to-warhead scaling (weak close-range dud, devastating supersonic snipe):
--   M(v) = clamp((v / ROCKET_SPEED_REF)^ROCKET_SPEED_DMG_EXP, ROCKET_SPEED_DMG_MIN, ROCKET_SPEED_DMG_MAX).
function Formulas.rocketSpeedDamageScale(speed)
    local v = math.max(0, speed or 0)
    local ratio = v / math.max(1, Constants.ROCKET_SPEED_REF)
    local raw = math.pow(ratio, Constants.ROCKET_SPEED_DMG_EXP)
    return math.max(Constants.ROCKET_SPEED_DMG_MIN, math.min(Constants.ROCKET_SPEED_DMG_MAX, raw))
end

-- Sniper rocket blast radius scale derived from warhead speed multiplier (compact close, wide supersonic).
function Formulas.rocketBlastRadiusScale(speedScale)
    local s = math.max(0, speedScale or 1.0)
    return 0.65 + 0.35 * math.min(1.6, s)
end

-- Unbounded continuous Pareto heavy-tail roll from uniform u in (0, 1]:
--   Bonus = max(minBonus, u^(-1 / GEAR_DROP_TAIL_EXPONENT))  -> P(Bonus >= b) = b^-2.
function Formulas.paretoBonus(u, minBonus)
    local clampedU = math.max(1e-6, u or 1.0)
    return math.max(minBonus or 1.0, math.pow(clampedU, -1.0 / Constants.GEAR_DROP_TAIL_EXPONENT))
end

return Formulas
