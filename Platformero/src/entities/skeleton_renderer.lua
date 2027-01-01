-- =============================================================================
-- SKELETON RENDERER (v0.16.0 — Vector Bone & Weapon Renderer)
-- Renders crisp capsule bones, joints, visors, depth-shaded rear limbs, and
-- articulated weapon rigs from SkeletonRig pose data (zero creature PNGs).
-- =============================================================================

local SkeletonRig = require("src.assets.skeleton_rig")

local SkeletonRenderer = {}

local PALETTES = {
    player = {
        bone = { 0.36, 0.62, 0.88 },
        armor = { 0.22, 0.38, 0.58 },
        joint = { 0.95, 0.78, 0.28 },
        head = { 0.44, 0.70, 0.96 },
        visor = { 0.30, 0.98, 1.00 },
    },
    humanoid = {
        bone = { 0.62, 0.22, 0.24 },
        armor = { 0.38, 0.14, 0.18 },
        joint = { 0.92, 0.42, 0.26 },
        head = { 0.54, 0.18, 0.22 },
        visor = { 1.00, 0.25, 0.20 },
    },
    raider = {
        bone = { 0.62, 0.22, 0.24 },
        armor = { 0.38, 0.14, 0.18 },
        joint = { 0.92, 0.42, 0.26 },
        head = { 0.54, 0.18, 0.22 },
        visor = { 1.00, 0.25, 0.20 },
    },
    guardian = {
        bone = { 0.34, 0.28, 0.42 },
        armor = { 0.84, 0.66, 0.22 },
        joint = { 1.00, 0.86, 0.32 },
        head = { 0.42, 0.34, 0.52 },
        visor = { 1.00, 0.78, 0.22 },
    },
    med = {
        bone = { 0.84, 0.92, 0.98 },
        armor = { 0.22, 0.72, 0.86 },
        joint = { 0.35, 0.98, 1.00 },
        head = { 0.92, 0.96, 1.00 },
        visor = { 0.28, 0.96, 1.00 },
    },
    depot = {
        bone = { 0.64, 0.52, 0.34 },
        armor = { 0.88, 0.62, 0.22 },
        joint = { 1.00, 0.84, 0.34 },
        head = { 0.72, 0.58, 0.38 },
        visor = { 1.00, 0.88, 0.32 },
    },
    qol = {
        bone = { 0.54, 0.42, 0.78 },
        armor = { 0.38, 0.28, 0.60 },
        joint = { 0.96, 0.78, 0.28 },
        head = { 0.64, 0.50, 0.88 },
        visor = { 0.62, 0.92, 1.00 },
    },
    boss = {
        bone = { 0.34, 0.22, 0.48 },
        armor = { 0.58, 0.30, 0.72 },
        joint = { 1.00, 0.80, 0.24 },
        head = { 0.48, 0.28, 0.64 },
        visor = { 1.00, 0.28, 0.92 },
    },
}

local function shade(col, mult, alpha)
    return col[1] * mult, col[2] * mult, col[3] * mult, alpha or 1
end

local function drawCapsuleBone(x1, y1, x2, y2, thickness, r, g, b, a)
    love.graphics.setColor(r, g, b, a or 1)
    love.graphics.setLineWidth(thickness)
    love.graphics.line(x1, y1, x2, y2)
    love.graphics.setLineWidth(1)
    local rad = thickness * 0.5
    love.graphics.circle("fill", x1, y1, rad)
    love.graphics.circle("fill", x2, y2, rad)
end

local function drawJoint(x, y, radius, r, g, b, a)
    love.graphics.setColor(0.08, 0.10, 0.14, a or 1)
    love.graphics.circle("fill", x, y, radius + 0.9)
    love.graphics.setColor(r, g, b, a or 1)
    love.graphics.circle("fill", x, y, radius)
end

local function drawLimb(limb, thickness, boneCol, jointCol, mult, alpha)
    local br, bg, bb, ba = shade(boneCol, mult, alpha)
    local jr, jg, jb, ja = shade(jointCol, mult, alpha)
    drawCapsuleBone(limb.rx, limb.ry, limb.jx, limb.jy, thickness, br, bg, bb, ba)
    drawCapsuleBone(limb.jx, limb.jy, limb.ex, limb.ey, thickness * 0.88, br, bg, bb, ba)
    drawJoint(limb.jx, limb.jy, thickness * 0.42, jr, jg, jb, ja)
end

function SkeletonRenderer.drawWeaponBones(weapon, socket, scale, windupFrac, muzzleFlash, alpha, time)
    if not weapon or not socket then return end
    local s = scale or 1.0
    local wb = SkeletonRig.solveWeaponBones(weapon, socket, s)
    local elemCol = wb.elemColor
    local a = alpha or 1
    local t = time or ((love and love.timer and love.timer.getTime) and love.timer.getTime() or 0)
    local isBeamLaser = (wb.sub == "laser_beam" or (weapon and weapon.continuous == true))

    love.graphics.push()
    love.graphics.translate(socket.x, socket.y)
    love.graphics.rotate(socket.angle)

    if wb.kind == "ranged" then
        if wb.stock.x1 < 0 then
            drawCapsuleBone(wb.stock.x1, wb.stock.y1, wb.stock.x2, wb.stock.y2, 3.2 * (scale or 1), 0.18, 0.22, 0.28, a)
        end
        drawCapsuleBone(wb.grip.x1, wb.grip.y1, wb.grip.x2, wb.grip.y2, wb.grip.t, 0.24, 0.28, 0.34, a)
        drawCapsuleBone(wb.receiver.x1, wb.receiver.y1, wb.receiver.x2, wb.receiver.y2, wb.receiver.t, 0.30, 0.36, 0.46, a)
        drawCapsuleBone(wb.barrel.x1, wb.barrel.y1, wb.barrel.x2, wb.barrel.y2, wb.barrel.t, 0.56, 0.64, 0.74, a)
        drawCapsuleBone(wb.core.x1, wb.core.y1, wb.core.x2, wb.core.y2, wb.core.t, elemCol[1], elemCol[2], elemCol[3], a)

        -- Pre-shot windup charge glow (Beam Laser gets a big unmistakable capacitor warm-up animation)
        if (windupFrac or 0) > 0 then
            local w = math.max(0, math.min(1, windupFrac))
            if isBeamLaser then
                local w2 = w * w
                local mx, my = wb.muzzle.x, wb.muzzle.y
                local pulse = 0.86 + 0.14 * math.sin(t * 28)

                -- Superheated glowing core rails along the barrel
                local cr = elemCol[1] + (1 - elemCol[1]) * 0.65 * w
                local cg = elemCol[2] + (1 - elemCol[2]) * 0.65 * w
                local cb = elemCol[3] + (1 - elemCol[3]) * 0.65 * w
                drawCapsuleBone(wb.core.x1, wb.core.y1, wb.core.x2, wb.core.y2, wb.core.t * (1.2 + 1.5 * w), cr, cg, cb, (0.45 + 0.50 * w) * a)

                -- Two contracting energy-gathering rings pulling inward to the muzzle
                local ringR1 = (26 - 16 * w) * s
                love.graphics.setLineWidth(1.2 + 1.8 * w)
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], (0.28 + 0.68 * w) * a)
                love.graphics.circle("line", mx, my, ringR1)
                local cyc = (w * 2.4) % 1.0
                local ringR2 = (22 * (1 - cyc) + 4) * s
                love.graphics.setColor(1, 0.98, 0.90, (0.20 + 0.55 * cyc) * a)
                love.graphics.circle("line", mx, my, ringR2)

                -- 4 swirling converging energy filaments with white tip sparks
                local outerR = (25 - 11 * w) * s
                love.graphics.setLineWidth(1.3 + 1.2 * w)
                for i = 1, 4 do
                    local ang = t * 5.2 + i * (math.pi * 0.5)
                    local sx1 = mx + math.cos(ang) * outerR
                    local sy1 = my + math.sin(ang) * outerR
                    love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], (0.40 + 0.52 * w) * a)
                    love.graphics.line(sx1, sy1, mx, my)
                    love.graphics.setColor(1, 0.98, 0.90, (0.55 + 0.45 * w) * a)
                    love.graphics.circle("fill", sx1, sy1, (1.4 + 1.2 * w) * s)
                end
                love.graphics.setLineWidth(1)

                -- Growing multi-layered plasma orb at muzzle
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], (0.18 + 0.32 * w) * a)
                love.graphics.circle("fill", mx, my, (5.0 + 14.0 * w) * s * pulse)
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], (0.45 + 0.45 * w) * a)
                love.graphics.circle("fill", mx, my, (3.5 + 8.5 * w) * s * pulse)
                love.graphics.setColor(1, 0.98, 0.88, (0.72 + 0.28 * w) * a)
                love.graphics.circle("fill", mx, my, (1.5 + 5.0 * w2) * s)

                -- Critical-charge 4-point peak flash star right before firing
                if w > 0.72 then
                    local flare = ((w - 0.72) / 0.28) * 16 * s
                    love.graphics.setColor(1, 0.98, 0.92, (0.55 + 0.45 * ((w - 0.72) / 0.28)) * a)
                    love.graphics.setLineWidth(2.0 * s)
                    love.graphics.line(mx - flare, my, mx + flare, my)
                    love.graphics.line(mx, my - flare, mx, my + flare)
                    love.graphics.setLineWidth(1)
                end
            else
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], (0.30 + 0.55 * w) * a)
                love.graphics.circle("fill", wb.muzzle.x, wb.muzzle.y, 2.5 + 6.5 * w)
                love.graphics.setColor(1, 0.98, 0.85, (0.55 + 0.45 * w) * a)
                love.graphics.circle("fill", wb.muzzle.x, wb.muzzle.y, 1.2 + 2.8 * w)
            end
        end

        if (muzzleFlash or 0) > 0 then
            if isBeamLaser then
                local f = math.min(1, muzzleFlash / 0.14)
                love.graphics.setLineWidth(2.2 * s * f + 0.5)
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 0.65 * f * a)
                love.graphics.circle("line", wb.muzzle.x + 2 * s, wb.muzzle.y, (8 + 20 * (1 - f)) * s)
                love.graphics.setLineWidth(1)
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 0.62 * f * a)
                love.graphics.circle("fill", wb.muzzle.x + 3 * s, wb.muzzle.y, 15 * f * s)
                love.graphics.setColor(1, 0.98, 0.90, 0.98 * f * a)
                love.graphics.polygon("fill",
                    wb.muzzle.x + 26 * f * s, wb.muzzle.y,
                    wb.muzzle.x + 3 * s, wb.muzzle.y - 7 * f * s,
                    wb.muzzle.x - 3 * s, wb.muzzle.y,
                    wb.muzzle.x + 3 * s, wb.muzzle.y + 7 * f * s
                )
            else
                local f = muzzleFlash / 0.08
                love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 0.55 * f * a)
                love.graphics.circle("fill", wb.muzzle.x + 2, wb.muzzle.y, 10 * f)
                love.graphics.setColor(1, 0.98, 0.85, 0.95 * f * a)
                love.graphics.polygon("fill",
                    wb.muzzle.x + 14 * f, wb.muzzle.y,
                    wb.muzzle.x + 2, wb.muzzle.y - 4 * f,
                    wb.muzzle.x - 2, wb.muzzle.y,
                    wb.muzzle.x + 2, wb.muzzle.y + 4 * f
                )
            end
        end
    else
        drawCapsuleBone(wb.shaft.x1, wb.shaft.y1, wb.shaft.x2, wb.shaft.y2, wb.shaft.t, 0.44, 0.50, 0.58, a)
        drawCapsuleBone(wb.guard.x1, wb.guard.y1, wb.guard.x2, wb.guard.y2, wb.guard.t, 0.94, 0.78, 0.28, a)
        if wb.sub == "hammer" then
            love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], a)
            love.graphics.rectangle("fill", wb.headLen - 7, -wb.headThick * 0.5, 11, wb.headThick, 2, 2)
        else
            love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], 0.40 * a)
            love.graphics.polygon("fill", 4, -wb.headThick, wb.headLen + 5, 0, 4, wb.headThick)
            love.graphics.setColor(elemCol[1], elemCol[2], elemCol[3], a)
            love.graphics.polygon("fill", 4, -wb.headThick * 0.6, wb.headLen + 2, 0, 4, wb.headThick * 0.6)
        end
    end

    love.graphics.pop()
end

function SkeletonRenderer.drawHumanoid(pose, paletteKey, opts)
    opts = opts or {}
    local pal = PALETTES[paletteKey or "player"] or PALETTES.player
    local s = pose.scale or 1.0
    local a = opts.alpha or 1.0
    local tint = opts.tint

    local boneCol = tint or pal.bone
    local armorCol = tint or pal.armor
    local jointCol = tint or pal.joint
    local headCol = tint or pal.head
    local visorCol = pal.visor
    local bulkBonus = (opts.armorWeightRoll and (opts.armorWeightRoll - 1.0) * 0.45) or 0
    local limbT = (4.2 + bulkBonus * 0.7) * s
    local spineT = (7.2 + bulkBonus * 1.4) * s

    -- Rear limbs (darkened for crisp depth readability)
    drawLimb(pose.backLeg, limbT, boneCol, jointCol, 0.58, a)
    drawLimb(pose.backArm, limbT * 0.85, boneCol, jointCol, 0.58, a)

    -- Spine + chest armor rib plate
    drawCapsuleBone(pose.hip.x, pose.hip.y, pose.neck.x, pose.neck.y, spineT, shade(armorCol, 1.0, a))
    drawCapsuleBone(
        pose.hip.x + (pose.neck.x - pose.hip.x) * 0.45,
        pose.hip.y + (pose.neck.y - pose.hip.y) * 0.45,
        pose.neck.x, pose.neck.y,
        spineT * 1.15, shade(boneCol, 1.02, a)
    )
    drawJoint(pose.hip.x, pose.hip.y, 2.8 * s, shade(jointCol, 0.9, a))
    drawJoint(pose.shoulder.x, pose.shoulder.y, 3.0 * s, shade(jointCol, 1.0, a))

    -- Head + directional visor bone
    love.graphics.setColor(0.08, 0.10, 0.14, a)
    love.graphics.circle("fill", pose.head.x, pose.head.y, pose.head.r + 1.0)
    love.graphics.setColor(shade(headCol, 1.0, a))
    love.graphics.circle("fill", pose.head.x, pose.head.y, pose.head.r)
    love.graphics.setLineWidth(2.6 * s)
    love.graphics.setColor(visorCol[1], visorCol[2], visorCol[3], a)
    love.graphics.line(pose.head.visorX1, pose.head.visorY1, pose.head.visorX2, pose.head.visorY2)
    love.graphics.setLineWidth(1)

    -- Front leg
    drawLimb(pose.frontLeg, limbT, boneCol, jointCol, 1.0, a)

    -- Weapon rig attached to weaponSocket (when not swapping)
    if opts.weapon then
        SkeletonRenderer.drawWeaponBones(opts.weapon, pose.weaponSocket, s, opts.windupFrac, opts.muzzleFlash, a, opts.time)
    end

    -- Front aiming arm + hand joint
    drawLimb(pose.frontArm, limbT * 0.88, boneCol, jointCol, 1.0, a)
    drawJoint(pose.frontArm.ex, pose.frontArm.ey, 2.2 * s, shade(jointCol, 1.05, a))
end

function SkeletonRenderer.drawQuadruped(pose, tint)
    local main = tint or { 0.68, 0.28, 0.50 }
    local joint = tint or { 1.0, 0.78, 0.24 }
    drawLimb(pose.backLeg2, 3.4, main, joint, 0.55)
    drawLimb(pose.frontLeg2, 3.4, main, joint, 0.55)
    drawCapsuleBone(pose.tail.x1, pose.tail.y1, pose.tail.mx, pose.tail.my, 2.8, shade(main, 0.85))
    drawCapsuleBone(pose.tail.mx, pose.tail.my, pose.tail.x2, pose.tail.y2, 2.0, shade(joint, 0.9))
    drawCapsuleBone(pose.hip.x, pose.hip.y, pose.chest.x, pose.chest.y, 6.2, shade(main, 1.0))
    drawCapsuleBone(pose.chest.x, pose.chest.y, pose.head.x, pose.head.y, 4.4, shade(main, 1.08))
    love.graphics.setColor(0.08, 0.08, 0.12, 1)
    love.graphics.circle("fill", pose.head.x, pose.head.y, pose.head.r + 0.9)
    love.graphics.setColor(shade(main, 1.1))
    love.graphics.circle("fill", pose.head.x, pose.head.y, pose.head.r)
    drawCapsuleBone(pose.jaw.x1, pose.jaw.y1, pose.jaw.x2, pose.jaw.y2, 2.2, shade(joint, 1.0))
    love.graphics.setColor(1.0, 0.92, 0.24, 1)
    love.graphics.circle("fill", pose.head.eyeX, pose.head.eyeY, 1.8)
    drawLimb(pose.backLeg1, 3.6, main, joint, 1.0)
    drawLimb(pose.frontLeg1, 3.6, main, joint, 1.0)
end

function SkeletonRenderer.drawDrone(pose, tint)
    local body = tint or { 0.36, 0.48, 0.60 }
    local accent = { 0.30, 0.92, 1.0 }
    drawCapsuleBone(pose.antenna.x1, pose.antenna.y1, pose.antenna.x2, pose.antenna.y2, 1.8, shade(accent, 0.9))
    drawCapsuleBone(pose.wingLeft.x1, pose.wingLeft.y1, pose.wingLeft.x2, pose.wingLeft.y2, 3.0, shade(body, 0.85))
    drawCapsuleBone(pose.wingRight.x1, pose.wingRight.y1, pose.wingRight.x2, pose.wingRight.y2, 3.0, shade(body, 0.85))

    -- Thruster exhaust plumes under each pod (scaled by real Newtonian thrust magnitude)
    local tMag = pose.thrustMag or 0
    if tMag > 0.05 then
        local plumeLen = 5 + tMag * 12
        local sway = -(pose.thrustX or 0) * 14
        love.graphics.setColor(0.32, 0.90, 1.0, 0.55 + tMag * 0.30)
        love.graphics.polygon("fill", pose.leftPod.x - 3, pose.leftPod.y + 3, pose.leftPod.x + 3, pose.leftPod.y + 3, pose.leftPod.x + sway, pose.leftPod.y + 3 + plumeLen)
        love.graphics.polygon("fill", pose.rightPod.x - 3, pose.rightPod.y + 3, pose.rightPod.x + 3, pose.rightPod.y + 3, pose.rightPod.x + sway, pose.rightPod.y + 3 + plumeLen)
        love.graphics.setColor(1.0, 0.85, 0.35, 0.72)
        love.graphics.polygon("fill", pose.leftPod.x - 1.5, pose.leftPod.y + 3, pose.leftPod.x + 1.5, pose.leftPod.y + 3, pose.leftPod.x + sway * 0.5, pose.leftPod.y + 3 + plumeLen * 0.55)
        love.graphics.polygon("fill", pose.rightPod.x - 1.5, pose.rightPod.y + 3, pose.rightPod.x + 1.5, pose.rightPod.y + 3, pose.rightPod.x + sway * 0.5, pose.rightPod.y + 3 + plumeLen * 0.55)
    end

    -- Spinning rotor blades on each thruster pod
    local blade = 5 + math.abs(math.sin(pose.spin)) * 4
    love.graphics.setColor(0.75, 0.95, 1.0, 0.78)
    love.graphics.setLineWidth(2)
    love.graphics.line(pose.leftPod.x - blade, pose.leftPod.y - 4, pose.leftPod.x + blade, pose.leftPod.y - 4)
    love.graphics.line(pose.rightPod.x - blade, pose.rightPod.y - 4, pose.rightPod.x + blade, pose.rightPod.y - 4)
    love.graphics.setLineWidth(1)
    drawJoint(pose.leftPod.x, pose.leftPod.y, 3.4, shade(body, 1.15))
    drawJoint(pose.rightPod.x, pose.rightPod.y, 3.4, shade(body, 1.15))

    -- Gyro core + aiming optic
    love.graphics.setColor(0.08, 0.10, 0.14, 1)
    love.graphics.circle("fill", pose.core.x, pose.core.y, pose.core.r + 1.2)
    love.graphics.setColor(shade(body, 1.0))
    love.graphics.circle("fill", pose.core.x, pose.core.y, pose.core.r)
    love.graphics.setColor(1.0, 0.25, 0.22, 1)
    love.graphics.circle("fill", pose.eye.x, pose.eye.y, pose.eye.r)
end

function SkeletonRenderer.drawArchitectBoss(pose, tint, time)
    local pal = PALETTES.boss
    local t = time or 0
    -- Floating shoulder pylons
    love.graphics.setColor(0.95, 0.28, 0.90, 0.28)
    love.graphics.circle("fill", pose.leftPylon.x, pose.leftPylon.y, 16)
    love.graphics.circle("fill", pose.rightPylon.x, pose.rightPylon.y, 16)
    drawCapsuleBone(pose.shoulder.x, pose.shoulder.y, pose.leftPylon.x, pose.leftPylon.y, 2.2, 0.92, 0.30, 0.90, 0.65)
    drawCapsuleBone(pose.shoulder.x, pose.shoulder.y, pose.rightPylon.x, pose.rightPylon.y, 2.2, 0.92, 0.30, 0.90, 0.65)
    drawJoint(pose.leftPylon.x, pose.leftPylon.y, 7.5, shade(pal.joint, 1.0))
    drawJoint(pose.rightPylon.x, pose.rightPylon.y, 7.5, shade(pal.joint, 1.0))

    -- Base bipedal mech skeleton
    SkeletonRenderer.drawHumanoid(pose, "boss", {
        tint = tint,
        armorWeightRoll = 4.8,
        weapon = { kind = "ranged", sub = "railgun", elemColor = { 1.0, 0.28, 0.92 } },
    })

    -- Pulsing phase reactor core on chest
    local glow = 0.6 + 0.4 * math.sin(t * (4 + pose.phase * 2))
    love.graphics.setColor(1.0, 0.25, 0.90, 0.45 * glow)
    love.graphics.circle("fill", pose.core.x, pose.core.y, pose.core.r * 1.6)
    love.graphics.setColor(1.0, 0.90, 1.0, 0.95)
    love.graphics.circle("fill", pose.core.x, pose.core.y, pose.core.r * 0.65)
end

return SkeletonRenderer
