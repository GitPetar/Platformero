-- =============================================================================
-- SKELETON RIG (v0.16.0 — Pure Mathematical 2D Bone & IK Pose Solvers)
-- Zero LÖVE graphics calls so rigs are 100% unit-testable headlessly.
-- Powers EVERY creature & weapon while keeping PNG assets untouched on disk
-- for future per-bone skin overlays:
--   - Humanoid 2-bone limb IK (Player, Hub NPCs, Raiders, Vault Guardians)
--   - Weapon bone segments (stock, receiver, barrel, core, blade, muzzle tip)
--   - Quadruped 4-leg IK rig (Stalker)
--   - Gyro-pod thruster rig (Flying Drone)
--   - Multi-jointed mech boss rig (The Sovereign Architect)
-- =============================================================================

local SkeletonRig = {}

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function isTwoHandedWeapon(weapon)
    if not weapon then return false end
    local sub = weapon.sub
    return sub == "gun" or sub == "plasma" or sub == "laser" or sub == "laser_beam"
        or sub == "ricochet" or sub == "grenade" or sub == "rocket" or sub == "homing" or sub == "mine"
        or sub == "rifle" or sub == "scatter" or sub == "railgun" or sub == "launcher"
end

-- Analytical 2-bone IK solver (law of cosines).
-- Returns (jointX, jointY, endX, endY) guaranteed finite for any target.
function SkeletonRig.solveTwoBoneIK(rootX, rootY, targetX, targetY, len1, len2, bendDir)
    local dx = targetX - rootX
    local dy = targetY - rootY
    local dist = math.sqrt(dx * dx + dy * dy)
    local minReach = math.abs(len1 - len2) + 0.5
    local maxReach = (len1 + len2) - 0.5
    local clampedDist = clamp(dist, minReach, maxReach)

    local baseAngle = (dist > 0.0001) and math.atan2(dy, dx) or (math.pi * 0.5)
    local cosAlpha = clamp((len1 * len1 + clampedDist * clampedDist - len2 * len2) / (2 * len1 * clampedDist), -1, 1)
    local alpha = math.acos(cosAlpha)
    local bend = (bendDir == -1) and -1 or 1
    local jointAngle = baseAngle + bend * alpha

    local jointX = rootX + math.cos(jointAngle) * len1
    local jointY = rootY + math.sin(jointAngle) * len1
    local endX = rootX + math.cos(baseAngle) * clampedDist
    local endY = rootY + math.sin(baseAngle) * clampedDist
    return jointX, jointY, endX, endY
end

-- Shared articulated Humanoid skeleton solver (Player, Hub NPCs, Raiders, Guardians).
function SkeletonRig.solveHumanoid(p)
    local x = p.x or 0
    local y = p.y or 0 -- Feet anchor
    local s = p.scale or 1.0
    local facing = (p.facing == -1) and -1 or 1
    local vx = p.vx or 0
    local vy = p.vy or 0
    local onGround = p.onGround ~= false
    local crouching = p.crouching and true or false
    local idleTime = p.idleTime or 0
    local animTime = p.animTime or 0
    local aimAngle = p.aimAngle or (facing == 1 and 0 or math.pi)
    local windupFrac = clamp(p.windupFrac or 0, 0, 1)
    local recoveryFrac = clamp(p.recoveryFrac or 0, 0, 1)
    local meleeFrac = clamp(p.meleeFrac or 0, 0, 1)
    local hasWeapon = p.hasWeapon and true or false
    local isBeamLaser = (p.weapon and (p.weapon.sub == "laser_beam" or p.weapon.continuous == true)) and true or false

    local moving = onGround and math.abs(vx) > 12
    local runBlend = clamp(math.abs(vx) / 175, 0, 1.4)
    local stridePhase = animTime * 1.15

    -- Pelvis / spine kinematics (crouch lowers total head top to match 30 px hitbox!)
    local hipY, spineLean
    if crouching then
        hipY = y - 13 * s
        spineLean = 0.28 * facing
    elseif not onGround then
        hipY = y - 24 * s
        spineLean = clamp(vx / 320, -0.20, 0.20)
    elseif moving then
        local bob = math.abs(math.sin(stridePhase)) * 2.8 * math.min(1, runBlend) * s
        hipY = y - 23.5 * s - bob
        spineLean = clamp(vx / 260, -0.22, 0.22)
    else
        local breathe = math.sin(idleTime * 3.4) * 1.1 * s
        hipY = y - 24 * s + breathe
        spineLean = 0.04 * facing
    end

    if isBeamLaser and windupFrac > 0 then
        spineLean = spineLean - windupFrac * 0.14 * facing
    end

    local hipX = x
    local spineLen = (crouching and 11.5 or 14.5) * s
    local neckX = hipX + math.sin(spineLean) * spineLen
    local neckY = hipY - math.cos(spineLean) * spineLen
    local shoulderX = neckX
    local shoulderY = neckY + 2.5 * s
    local headRadius = 6.2 * s
    local headX = neckX + math.sin(spineLean * 0.5) * (5.2 * s)
    local headY = neckY - (5.6 * s)

    -- Visor direction tracks aim subtly within facing hemisphere
    local lookAngle = aimAngle
    if facing == 1 and math.cos(lookAngle) < 0.1 then
        lookAngle = (math.sin(lookAngle) >= 0) and 1.2 or -1.2
    elseif facing == -1 and math.cos(lookAngle) > -0.1 then
        lookAngle = (math.sin(lookAngle) >= 0) and (math.pi - 1.2) or (-math.pi + 1.2)
    end
    local visorStartX = headX + math.cos(lookAngle) * (1.2 * s)
    local visorStartY = headY + math.sin(lookAngle) * (1.2 * s) - 0.5 * s
    local visorEndX = headX + math.cos(lookAngle) * (6.2 * s)
    local visorEndY = headY + math.sin(lookAngle) * (6.2 * s) - 0.5 * s

    -- Legs (2-bone IK bending knees forward along facing direction)
    local thighLen = 12.5 * s
    local shinLen = 12.5 * s
    local kneeBend = -facing -- Screen Y points down: negative angle bends knee forward for facing=+1

    local frontFootX, frontFootY, backFootX, backFootY
    if crouching then
        frontFootX = x + 7.5 * facing * s
        frontFootY = y
        backFootX = x - 7.5 * facing * s
        backFootY = y
    elseif not onGround then
        if vy < 0 then
            -- Jumping tuck
            frontFootX = x + 7 * facing * s
            frontFootY = y - 8 * s
            backFootX = x - 6 * facing * s
            backFootY = y - 5 * s
        else
            -- Falling brace
            frontFootX = x + 5 * facing * s
            frontFootY = y - 2 * s
            backFootX = x - 7 * facing * s
            backFootY = y - 5 * s
        end
    elseif moving then
        local strideAmp = 10.5 * math.min(1.2, runBlend) * s
        local liftAmp = 6.5 * math.min(1.1, runBlend) * s
        frontFootX = x + math.sin(stridePhase) * strideAmp * facing
        frontFootY = y - math.max(0, math.cos(stridePhase)) * liftAmp
        backFootX = x + math.sin(stridePhase + math.pi) * strideAmp * facing
        backFootY = y - math.max(0, math.cos(stridePhase + math.pi)) * liftAmp
    else
        frontFootX = x + 5.5 * facing * s
        frontFootY = y
        backFootX = x - 5.5 * facing * s
        backFootY = y
    end

    local bKneeX, bKneeY, bEndX, bEndY = SkeletonRig.solveTwoBoneIK(hipX - 1.5 * facing * s, hipY, backFootX, backFootY, thighLen, shinLen, kneeBend)
    local fKneeX, fKneeY, fEndX, fEndY = SkeletonRig.solveTwoBoneIK(hipX + 1.5 * facing * s, hipY, frontFootX, frontFootY, thighLen, shinLen, kneeBend)

    -- Arms + Weapon Socket (frontArm IK aims weapon; backArm supports 2H weapons or swings)
    local upperArmLen = 9.5 * s
    local foreArmLen = 9.5 * s
    local elbowBend = facing -- Bend elbows naturally downward/back

    local recoilPitch = recoveryFrac * -0.18 * facing
    local weaponAngle = aimAngle + recoilPitch
    if meleeFrac > 0 then
        -- Smooth sweeping cleave arc during melee attacks
        local swingOffset = (-1.15 + meleeFrac * 2.30) * facing
        weaponAngle = aimAngle + swingOffset
    end

    local pullBack = (isBeamLaser and windupFrac > 0)
        and ((windupFrac * 7.8 + recoveryFrac * 8.4) * s)
        or ((windupFrac * 4.2 + recoveryFrac * 7.2) * s)
    local tremorX, tremorY = 0, 0
    if isBeamLaser and windupFrac > 0 then
        local tremorPhase = (idleTime + animTime) * 58
        local tremor = windupFrac * windupFrac
        weaponAngle = weaponAngle + math.sin(tremorPhase) * tremor * 0.035
        local perp = math.cos(tremorPhase * 1.3) * tremor * 1.45 * s
        tremorX = -math.sin(weaponAngle) * perp
        tremorY = math.cos(weaponAngle) * perp
    end
    local reachDist = (hasWeapon and 13.5 or 10.0) * s - pullBack

    local fHandTargetX = shoulderX + math.cos(weaponAngle) * reachDist + tremorX
    local fHandTargetY = shoulderY + math.sin(weaponAngle) * reachDist + tremorY
    if not hasWeapon then
        if moving then
            fHandTargetX = shoulderX + math.sin(stridePhase + math.pi) * 8.5 * facing * s
            fHandTargetY = shoulderY + 12 * s
        else
            fHandTargetX = shoulderX + 4.5 * facing * s
            fHandTargetY = shoulderY + 13 * s
        end
    end

    local fElbowX, fElbowY, fHandX, fHandY = SkeletonRig.solveTwoBoneIK(shoulderX, shoulderY, fHandTargetX, fHandTargetY, upperArmLen, foreArmLen, elbowBend)

    local bHandTargetX, bHandTargetY
    if hasWeapon and isTwoHandedWeapon(p.weapon) then
        bHandTargetX = fHandX + math.cos(weaponAngle) * (8.5 * s)
        bHandTargetY = fHandY + math.sin(weaponAngle) * (8.5 * s)
    elseif moving then
        bHandTargetX = shoulderX + math.sin(stridePhase) * 8.5 * facing * s
        bHandTargetY = shoulderY + 12 * s
    elseif crouching then
        bHandTargetX = shoulderX + 6 * facing * s
        bHandTargetY = shoulderY + 9 * s
    else
        bHandTargetX = shoulderX - 4 * facing * s
        bHandTargetY = shoulderY + 13 * s
    end
    local bElbowX, bElbowY, bHandX, bHandY = SkeletonRig.solveTwoBoneIK(shoulderX - 1.5 * facing * s, shoulderY, bHandTargetX, bHandTargetY, upperArmLen, foreArmLen, elbowBend)

    return {
        x = x, y = y, scale = s, facing = facing,
        hip = { x = hipX, y = hipY },
        neck = { x = neckX, y = neckY },
        shoulder = { x = shoulderX, y = shoulderY },
        head = { x = headX, y = headY, r = headRadius, visorX1 = visorStartX, visorY1 = visorStartY, visorX2 = visorEndX, visorY2 = visorEndY },
        backLeg = { rx = hipX - 1.5 * facing * s, ry = hipY, jx = bKneeX, jy = bKneeY, ex = bEndX, ey = bEndY },
        frontLeg = { rx = hipX + 1.5 * facing * s, ry = hipY, jx = fKneeX, jy = fKneeY, ex = fEndX, ey = fEndY },
        backArm = { rx = shoulderX - 1.5 * facing * s, ry = shoulderY, jx = bElbowX, jy = bElbowY, ex = bHandX, ey = bHandY },
        frontArm = { rx = shoulderX, ry = shoulderY, jx = fElbowX, jy = fElbowY, ex = fHandX, ey = fHandY },
        weaponSocket = { x = fHandX, y = fHandY, angle = weaponAngle },
    }
end

-- Computes local weapon bone segments relative to socket (0, 0) rotated along socket.angle.
function SkeletonRig.solveWeaponBones(weapon, socket, scale)
    local s = scale or 1.0
    local sub = weapon and weapon.sub or "rifle"
    local kind = weapon and weapon.kind or "ranged"
    local elemCol = (weapon and weapon.elemColor) or { 0.35, 0.90, 1.0 }

    if kind == "ranged" then
        local barrelLen = ((sub == "laser_beam" or sub == "rocket" or sub == "homing") and 27
            or ((sub == "laser" or sub == "plasma") and 24
            or (sub == "railgun" and 28 or (sub == "pistol" and 13 or 20)))) * s
        local stockLen = (sub == "pistol" or sub == "mine") and 0 or (8 * s)
        local thick = ((sub == "grenade" or sub == "rocket" or sub == "homing" or sub == "launcher") and 5.6
            or ((sub == "laser" or sub == "plasma" or sub == "laser_beam") and 3.4 or 3.8)) * s
        return {
            kind = "ranged",
            sub = sub,
            elemColor = elemCol,
            stock = { x1 = -stockLen, y1 = 1 * s, x2 = 1 * s, y2 = 0 },
            receiver = { x1 = -2 * s, y1 = -1.5 * s, x2 = barrelLen * 0.58, y2 = -1.5 * s, t = thick },
            barrel = { x1 = barrelLen * 0.45, y1 = -1.8 * s, x2 = barrelLen, y2 = -1.8 * s, t = thick * 0.58 },
            grip = { x1 = 0, y1 = 0, x2 = -1.5 * s, y2 = 6.5 * s, t = 2.6 * s },
            core = { x1 = 3 * s, y1 = -1.5 * s, x2 = barrelLen - 3 * s, y2 = -1.5 * s, t = thick * 0.34 },
            muzzle = { x = barrelLen + 2 * s, y = -1.8 * s },
        }
    end

    local bladeLen = (sub == "spear" and 42 or (sub == "hammer" and 26 or (sub == "sword" and 28 or 19))) * s
    local guardW = (sub == "hammer" and 10 or 5.5) * s
    return {
        kind = "melee",
        sub = sub,
        elemColor = elemCol,
        shaft = { x1 = -6 * s, y1 = 0, x2 = bladeLen, y2 = 0, t = (sub == "hammer" and 3.0 or 2.4) * s },
        guard = { x1 = 3 * s, y1 = -guardW, x2 = 3 * s, y2 = guardW, t = 2.8 * s },
        headLen = bladeLen,
        headThick = (sub == "hammer" and 11 or (sub == "sword" and 4.6 or 3.2)) * s,
        muzzle = { x = bladeLen, y = 0 },
    }
end

-- Articulated Quadruped beast skeleton (Stalker).
function SkeletonRig.solveQuadruped(enemy)
    local x, y = enemy.x or 0, enemy.y or 0
    local facing = (enemy.facing == -1) and -1 or 1
    local moving = math.abs(enemy.vx or 0) > 10
    local onGround = enemy.onGround ~= false
    local phase = (enemy.animTime or 0) * 1.65
    local bounce = moving and math.abs(math.sin(phase)) * 2.5 or math.sin(phase * 0.6) * 0.9

    local hipX, hipY = x - 11 * facing, y - 14 - bounce
    local chestX, chestY = x + 10 * facing, y - 16 - bounce
    local headX, headY = chestX + 10 * facing, chestY - 5
    local tailMidX, tailMidY = hipX - 8 * facing, hipY - 3 + math.sin(phase) * 2
    local tailTipX, tailTipY = tailMidX - 8 * facing, tailMidY - 2 + math.cos(phase) * 2.5

    local function legIK(rx, ry, offPhase, strideBias)
        local fx, fy
        if not onGround then
            fx = rx + strideBias * facing * 10
            fy = y - 5
        elseif moving then
            fx = rx + math.sin(phase + offPhase) * 8 * facing
            fy = y - math.max(0, math.cos(phase + offPhase)) * 5.5
        else
            fx = rx + strideBias * facing * 2
            fy = y
        end
        local jx, jy, ex, ey = SkeletonRig.solveTwoBoneIK(rx, ry, fx, fy, 8.5, 8.5, facing)
        return { rx = rx, ry = ry, jx = jx, jy = jy, ex = ex, ey = ey }
    end

    return {
        facing = facing,
        hip = { x = hipX, y = hipY },
        chest = { x = chestX, y = chestY },
        head = { x = headX, y = headY, r = 5.5, eyeX = headX + 3.0 * facing, eyeY = headY - 1.2 },
        jaw = { x1 = headX + 1 * facing, y1 = headY + 2.5, x2 = headX + 7.5 * facing, y2 = headY + 3.5 },
        tail = { x1 = hipX, y1 = hipY, mx = tailMidX, my = tailMidY, x2 = tailTipX, y2 = tailTipY },
        backLeg1 = legIK(hipX, hipY, 0, -1),
        backLeg2 = legIK(hipX + 2 * facing, hipY, math.pi, -0.5),
        frontLeg1 = legIK(chestX, chestY, math.pi * 0.5, 1),
        frontLeg2 = legIK(chestX - 2 * facing, chestY, math.pi * 1.5, 0.5),
    }
end

-- Articulated Flying Drone gyro-rig (tilts with real thruster vector and dims rotors when unpowered).
function SkeletonRig.solveDrone(enemy)
    local x, y = enemy.x or 0, enemy.y or 0
    local facing = (enemy.facing == -1) and -1 or 1
    local t = enemy.animTime or 0
    local tx = enemy.thrustX or 0
    local ty = enemy.thrustY or 0
    local thrustMag = math.sqrt(tx * tx + ty * ty)
    local tilt = (thrustMag > 0.01) and clamp(tx * 1.4, -0.42, 0.42) or clamp((enemy.vx or 0) / 300, -0.35, 0.35)
    local cx, cy = x, y - 12 + (thrustMag > 0.05 and (math.sin(t * 2.2) * 2.0) or 0)
    local aim = enemy.aimAngle or (facing == 1 and 0 or math.pi)

    local cosT, sinT = math.cos(tilt), math.sin(tilt)
    local leftPodX, leftPodY = cx - cosT * 14, cy - sinT * 14 - 2
    local rightPodX, rightPodY = cx + cosT * 14, cy + sinT * 14 - 2

    return {
        core = { x = cx, y = cy, r = 8.5 },
        eye = { x = cx + math.cos(aim) * 5.5, y = cy + math.sin(aim) * 5.5, r = 3.0 },
        leftPod = { x = leftPodX, y = leftPodY },
        rightPod = { x = rightPodX, y = rightPodY },
        wingLeft = { x1 = cx - cosT * 8, y1 = cy - sinT * 8, x2 = leftPodX, y2 = leftPodY },
        wingRight = { x1 = cx + cosT * 8, y1 = cy + sinT * 8, x2 = rightPodX, y2 = rightPodY },
        antenna = { x1 = cx, y1 = cy - 8, x2 = cx - facing * 4, y2 = cy - 17 },
        spin = t * (thrustMag > 0.05 and 14 or 3),
        thrustMag = thrustMag,
        thrustX = tx,
    }
end

-- Towering multi-jointed Sovereign Architect Boss mech skeleton (112 px tall).
function SkeletonRig.solveArchitectBoss(enemy, time)
    local x, y = enemy.x or 0, enemy.y or 0
    local facing = (enemy.facing == -1) and -1 or 1
    local phase = enemy.phase or 1
    local t = time or enemy.animTime or 0
    local base = SkeletonRig.solveHumanoid({
        x = x, y = y, scale = 2.05, facing = facing,
        vx = enemy.vx or 0, vy = enemy.vy or 0,
        onGround = enemy.onGround ~= false,
        aimAngle = enemy.aimAngle or (facing == 1 and 0 or math.pi),
        animTime = enemy.animTime or 0,
        idleTime = t,
        recoveryFrac = math.min(1, (enemy.shootAnimTimer or 0) / 0.28),
        hasWeapon = true,
        weapon = { kind = "ranged", sub = "railgun", elemColor = { 1.0, 0.28, 0.90 } },
    })

    local pylonOrbit = 38 + phase * 4
    base.phase = phase
    base.leftPylon = {
        x = base.shoulder.x - math.cos(t * (1.4 + phase * 0.4)) * pylonOrbit,
        y = base.shoulder.y - 16 + math.sin(t * 2.2) * 8,
    }
    base.rightPylon = {
        x = base.shoulder.x + math.cos(t * (1.4 + phase * 0.4)) * pylonOrbit,
        y = base.shoulder.y - 16 - math.sin(t * 2.2) * 8,
    }
    base.core = {
        x = (base.hip.x + base.shoulder.x) * 0.5,
        y = (base.hip.y + base.shoulder.y) * 0.5,
        r = 11 + math.sin(t * (3 + phase * 2)) * 2,
    }
    return base
end

return SkeletonRig
