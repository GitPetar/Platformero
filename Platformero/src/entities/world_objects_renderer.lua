-- =============================================================================
-- WORLD OBJECTS RENDERER
-- Draws Hub props, swirling energy portals, chests, glowing loot drops,
-- shadowed enemies with elemental status auras, energy-trailed projectiles,
-- particles, sprite FX, and floating combat text.
-- =============================================================================

local Constants = require("src.config.constants")
local Fuels = require("src.config.fuels")
local ItemsData = require("src.config.items_data")
local WorldGrid = require("src.world.world_grid")
local FloatingPlatforms = require("src.world.floating_platforms")
local SkeletonRig = require("src.assets.skeleton_rig")
local SkeletonRenderer = require("src.entities.skeleton_renderer")

local WorldObjectsRenderer = {}

local NPC_TINTS = {
    med   = { 0.82, 0.98, 1.00 },
    depot = { 1.00, 0.88, 0.68 },
    qol   = { 0.88, 0.78, 1.00 },
}

local function worldToScreenX(worldX, cameraX, screenWidth)
    return WorldGrid.shortestHorizontalDistance(worldX, cameraX + screenWidth * 0.5) + screenWidth * 0.5
end

local function drawHubInterior(world, assets, cameraX, cameraY, screenWidth, time)
    local pulse = 0.72 + 0.28 * math.sin(time * 4)
    local font = love.graphics.getFont()

    -- Room signs / plaques
    for _, sign in ipairs(world.signs or {}) do
        local sx = worldToScreenX(sign.x, cameraX, screenWidth)
        local sy = sign.y - cameraY
        if sx > -260 and sx < screenWidth + 260 then
            local boxWidth = math.max(96, font:getWidth(sign.text) + 18)
            love.graphics.setColor(0.06, 0.09, 0.16, 0.88)
            love.graphics.rectangle("fill", sx - boxWidth * 0.5, sy - 11, boxWidth, 22, 4, 4)
            love.graphics.setColor(sign.col[1], sign.col[2], sign.col[3], 0.75)
            love.graphics.rectangle("line", sx - boxWidth * 0.5, sy - 11, boxWidth, 22, 4, 4)
            love.graphics.setColor(sign.col[1], sign.col[2], sign.col[3], 1)
            love.graphics.printf(sign.text, sx - boxWidth * 0.5, sy - 7, boxWidth, "center")
        end
    end

    -- Docked starship in the Hangar Bay
    if world.shipVisual then
        local sx = worldToScreenX(world.shipVisual.x, cameraX, screenWidth)
        local sy = world.shipVisual.y - cameraY
        if sx > -260 and sx < screenWidth + 260 then
            love.graphics.setColor(0, 0, 0, 0.32)
            love.graphics.ellipse("fill", sx, sy + 2, 92, 8)
            love.graphics.setColor(0.28, 0.34, 0.42, 1)
            love.graphics.rectangle("fill", sx - 68, sy - 20, 8, 20)
            love.graphics.rectangle("fill", sx + 48, sy - 20, 8, 20)
            love.graphics.rectangle("fill", sx - 76, sy - 4, 24, 4)
            love.graphics.rectangle("fill", sx + 40, sy - 4, 24, 4)
            love.graphics.setColor(0.26, 0.86, 1.0, 0.65 * pulse)
            love.graphics.ellipse("fill", sx - 112, sy - 42, 18 * pulse, 10)
            love.graphics.setColor(0.46, 0.54, 0.66, 1)
            love.graphics.polygon("fill", sx - 102, sy - 26, sx - 90, sy - 66, sx + 56, sy - 68, sx + 108, sy - 40, sx + 88, sy - 20, sx - 96, sy - 20)
            love.graphics.setColor(0.22, 0.28, 0.38, 1)
            love.graphics.polygon("line", sx - 102, sy - 26, sx - 90, sy - 66, sx + 56, sy - 68, sx + 108, sy - 40, sx + 88, sy - 20, sx - 96, sy - 20)
            love.graphics.setColor(0.92, 0.68, 0.22, 1)
            love.graphics.rectangle("fill", sx - 82, sy - 38, 148, 6)
            love.graphics.setColor(0.26, 0.88, 1.0, 0.88)
            love.graphics.polygon("fill", sx + 22, sy - 64, sx + 54, sy - 64, sx + 82, sy - 45, sx + 22, sy - 45)
            love.graphics.setColor(0.32, 0.38, 0.48, 1)
            love.graphics.rectangle("fill", sx - 108, sy - 54, 24, 24, 3, 3)
        end
    end

    -- Animated blast doors
    if assets.props and assets.props.door then
        local doorStrip = assets.props.door
        for _, door in ipairs(world.doors or {}) do
            local sx = worldToScreenX((door.tx + 0.5) * Constants.TILE_SIZE, cameraX, screenWidth)
            local sy = (door.tyTop + door.h) * Constants.TILE_SIZE - cameraY
            if sx > -80 and sx < screenWidth + 80 then
                local frame = math.max(1, math.min(doorStrip.n, 1 + math.floor((door.anim or 0) * 4 + 0.5)))
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.draw(doorStrip.img, doorStrip.quads[frame], sx, sy, 0, 1.1, 1.5, 16, 64)
            end
        end
    end

    -- Turbolift shaft and cab
    if world.elevator then
        local lift = world.elevator
        local ex = worldToScreenX(lift.x, cameraX, screenWidth)
        local ey = lift.y - cameraY
        local topY = lift.stops[1] - 64 - cameraY
        local bottomY = lift.stops[#lift.stops] - cameraY
        if ex > -120 and ex < screenWidth + 120 then
            love.graphics.setColor(0.24, 0.32, 0.44, 0.85)
            love.graphics.rectangle("fill", ex - lift.w * 0.5 + 2, topY, 4, bottomY - topY)
            love.graphics.rectangle("fill", ex + lift.w * 0.5 - 6, topY, 4, bottomY - topY)

            if assets.props and assets.props.platform then
                local platStrip = assets.props.platform
                local frame = (math.floor(time * 10) % platStrip.n) + 1
                love.graphics.setColor(1, 1, 1, 1)
                for seg = -1, 1 do
                    love.graphics.draw(platStrip.img, platStrip.quads[frame], ex + seg * 32, ey - 2, 0, 1, 1, 16, 0)
                end
            else
                love.graphics.setColor(0.30, 0.38, 0.50, 1)
                love.graphics.rectangle("fill", ex - lift.w * 0.5, ey - 2, lift.w, 12, 2, 2)
                love.graphics.setColor(0.96, 0.82, 0.28, 0.85 * pulse)
                love.graphics.rectangle("fill", ex - lift.w * 0.5 + 6, ey + 2, lift.w - 12, 4)
            end

            love.graphics.setColor(0.45, 0.58, 0.72, 0.9)
            love.graphics.rectangle("fill", ex - lift.w * 0.5 + 2, ey - 28, 4, 26)
            love.graphics.rectangle("fill", ex + lift.w * 0.5 - 6, ey - 28, 4, 26)
        end
    end

    -- Terminals and friendly NPCs
    for _, terminal in ipairs(world.terminals or {}) do
        local sx = worldToScreenX(terminal.x, cameraX, screenWidth)
        local sy = terminal.y - cameraY
        if sx > -120 and sx < screenWidth + 120 then
            if terminal.npc then
                local npcX = sx + (terminal.npcDx or 0)
                local npcFace = terminal.npcFace or 1
                love.graphics.setColor(0, 0, 0, 0.28)
                love.graphics.ellipse("fill", npcX, sy + 1, 14, 4)
                local npcPose = SkeletonRig.solveHumanoid({
                    x = npcX, y = sy, scale = 0.98,
                    facing = npcFace, vx = 0, vy = 0, onGround = true,
                    aimAngle = npcFace == 1 and 0 or math.pi,
                    idleTime = time + sx * 0.01,
                    hasWeapon = false,
                })
                SkeletonRenderer.drawHumanoid(npcPose, terminal.npc)
            end

            if assets.props and assets.props.screen then
                local screenStrip = assets.props.screen
                local frame = (math.floor(time * 6) % screenStrip.n) + 1
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.draw(screenStrip.img, screenStrip.quads[frame], sx, sy, 0, 1.25, 1.25, 16, 42)
            else
                love.graphics.setColor(0.24, 0.30, 0.40, 1)
                love.graphics.rectangle("fill", sx - 16, sy - 30, 32, 30, 3, 3)
                love.graphics.setColor(0.10, 0.14, 0.22, 1)
                love.graphics.rectangle("fill", sx - 14, sy - 48, 28, 20, 3, 3)
                love.graphics.setColor(terminal.col[1], terminal.col[2], terminal.col[3], 0.82 * pulse)
                love.graphics.rectangle("fill", sx - 12, sy - 46, 24, 16, 2, 2)
            end

            love.graphics.setColor(terminal.col[1], terminal.col[2], terminal.col[3], 0.98)
            love.graphics.printf(terminal.title, sx - 64, sy - 74, 128, "center")
        end
    end
end

local function drawPortals(ctx, cameraX, cameraY, screenWidth, time)
    for _, portal in ipairs(ctx.world.portals or {}) do
        local sx = worldToScreenX(portal.x, cameraX, screenWidth)
        local sy = portal.y - cameraY
        if sx > -80 and sx < screenWidth + 80 then
            local isUnlocked = ctx.unlocked[portal.id]
            local col = isUnlocked and { 0.20, 0.88, 1.0 } or { 0.95, 0.65, 0.20 }
            local pulse = 0.68 + 0.32 * math.sin(time * 4.5)

            -- Stone/steel portal archway with beveled trim
            love.graphics.setColor(0.20, 0.26, 0.34, 1)
            love.graphics.rectangle("fill", sx - 28, sy - 10, 56, 10, 2, 2)
            love.graphics.rectangle("fill", sx - 28, sy - 68, 9, 58, 2, 2)
            love.graphics.rectangle("fill", sx + 19, sy - 68, 9, 58, 2, 2)
            love.graphics.rectangle("fill", sx - 28, sy - 74, 56, 9, 2, 2)
            love.graphics.setColor(col[1], col[2], col[3], 0.85 * pulse)
            love.graphics.rectangle("fill", sx - 24, sy - 71, 48, 3)

            -- Swirling multi-layer energy field
            love.graphics.setColor(col[1], col[2], col[3], 0.36 * pulse)
            love.graphics.rectangle("fill", sx - 19, sy - 65, 38, 55, 4, 4)
            love.graphics.setColor(col[1], col[2], col[3], 0.62 * pulse)
            love.graphics.ellipse("line", sx, sy - 37, 13 + 3 * math.sin(time * 5), 22)
            love.graphics.setColor(1, 1, 1, 0.55 * pulse)
            love.graphics.ellipse("fill", sx, sy - 37, 6 + 2 * math.cos(time * 6), 14)
        end
    end
end

local function drawChests(ctx, assets, cameraX, cameraY, screenWidth)
    for _, chest in ipairs(ctx.world.chests or {}) do
        local sx = worldToScreenX(chest.x, cameraX, screenWidth)
        local sy = chest.y - cameraY
        if sx > -48 and sx < screenWidth + 48 then
            love.graphics.setColor(0, 0, 0, 0.28)
            love.graphics.ellipse("fill", sx, sy + 1, 16, 4)
            if assets.props and assets.props.chest then
                local strip = assets.props.chest
                local animVal = chest.anim or (chest.opened and 1 or 0)
                local frame = math.max(1, math.min(strip.n, 1 + math.floor(animVal * (strip.n - 1) + 0.5)))
                if chest.kind == "boss" then
                    love.graphics.setColor(1.0, 0.92, 0.52, 1)
                elseif chest.kind == "vault" then
                    love.graphics.setColor(0.88, 0.72, 1.0, 1)
                else
                    love.graphics.setColor(1, 1, 1, 1)
                end
                love.graphics.draw(strip.img, strip.quads[frame], sx, sy, 0, 1.25, 1.25, 16, 32)
            else
                local boxColor = chest.kind == "boss" and { 0.96, 0.72, 0.18 }
                    or (chest.kind == "vault" and { 0.65, 0.42, 0.96 } or { 0.72, 0.48, 0.22 })
                local boxH = chest.opened and 12 or 20
                love.graphics.setColor(boxColor)
                love.graphics.rectangle("fill", sx - 14, sy - boxH, 28, boxH)
                love.graphics.setColor(0.22, 0.22, 0.28, 1)
                love.graphics.rectangle("line", sx - 14, sy - boxH, 28, boxH)
                if not chest.opened then
                    love.graphics.setColor(1, 0.95, 0.5, 1)
                    love.graphics.rectangle("fill", sx - 3, sy - 12, 6, 5)
                end
            end
        end
    end
end

local function drawLootDrops(ctx, cameraX, cameraY, screenWidth)
    for _, drop in ipairs(ctx.loot) do
        local sx = worldToScreenX(drop.x, cameraX, screenWidth)
        local sy = drop.y - cameraY + math.sin(drop.bob) * 4 - 8
        if sx > -40 and sx < screenWidth + 40 then
            if drop.onGround then
                love.graphics.setColor(0, 0, 0, 0.24)
                love.graphics.ellipse("fill", sx, drop.y - cameraY + 1, 8, 2.5)
            end
            if drop.payload.kind == "pixels" then
                love.graphics.setColor(0.32, 0.95, 0.52, 0.30)
                love.graphics.circle("fill", sx, sy, 8)
                love.graphics.setColor(0.32, 0.95, 0.52, 1)
                love.graphics.circle("fill", sx, sy, 5)
            elseif drop.payload.kind == "stim" then
                love.graphics.setColor(1.0, 0.35, 0.45, 1)
                love.graphics.rectangle("fill", sx - 5, sy - 6, 10, 12, 2, 2)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.rectangle("fill", sx - 1, sy - 4, 2, 8)
                love.graphics.rectangle("fill", sx - 4, sy - 1, 8, 2)
            elseif drop.payload.kind == "fuel" then
                local fc = Fuels.COLOR
                love.graphics.setColor(fc[1], fc[2], fc[3], 0.28)
                love.graphics.circle("fill", sx, sy, 12)
                love.graphics.setColor(fc)
                love.graphics.rectangle("fill", sx - 7, sy - 9, 14, 18, 2, 2)
                love.graphics.setColor(1, 1, 1, 0.9)
                love.graphics.rectangle("line", sx - 7, sy - 9, 14, 18, 2, 2)
            else
                local itemColor = ItemsData.itemColor(drop.payload.item)
                love.graphics.setColor(itemColor[1], itemColor[2], itemColor[3], 0.36)
                love.graphics.circle("fill", sx, sy, 15)
                love.graphics.setColor(itemColor)
                love.graphics.rectangle("fill", sx - 8, sy - 8, 16, 16, 3, 3)
                love.graphics.setColor(1, 1, 1, 0.85)
                love.graphics.rectangle("line", sx - 8, sy - 8, 16, 16, 3, 3)
            end
        end
    end
end

local function drawSingleEnemy(enemy, assets, sx, sy, time)
    -- Soft ground contact shadow for grounded enemies
    if not enemy.flying and enemy.onGround then
        love.graphics.setColor(0, 0, 0, 0.30)
        love.graphics.ellipse("fill", sx, sy + 1, enemy.w * 0.65, 4.5)
    end

    local statusTint = nil
    if enemy.hitFlash > 0 then
        statusTint = { 1.0, 0.45, 0.45 }
    elseif enemy.slowTimer > 0 then
        statusTint = { 0.55, 0.88, 1.0 }
    end

    if not statusTint and enemy.tint then
        statusTint = enemy.tint
    end

    local recovFrac = math.min(1, (enemy.shootAnimTimer or 0) / math.max(0.05, enemy.shootAnimTotal or 0.26))
    local windupFrac = ((enemy.windupTimer or 0) > 0 and (enemy.windupTotal or 0) > 0)
        and math.max(0, math.min(1, 1 - (enemy.windupTimer / enemy.windupTotal))) or 0
    local aim = enemy.aimAngle or (enemy.facing == 1 and 0 or math.pi)
    local rig = enemy.visualRig or enemy.kind

    if rig == "raider" then
        local wpn = { kind = "ranged", sub = "rifle", elemColor = { 1.0, 0.32, 0.24 } }
        local pose = SkeletonRig.solveHumanoid({
            x = sx, y = sy, scale = 1.0, facing = enemy.facing,
            vx = enemy.vx, vy = enemy.vy, onGround = enemy.onGround,
            crouching = enemy.crouching,
            aimAngle = aim, animTime = enemy.animTime, idleTime = time or 0,
            windupFrac = windupFrac, recoveryFrac = recovFrac, hasWeapon = true, weapon = wpn,
        })
        SkeletonRenderer.drawHumanoid(pose, "raider", {
            tint = statusTint, armorWeightRoll = 2.4, weapon = wpn, muzzleFlash = recovFrac > 0.65 and 0.06 or 0,
        })
    elseif rig == "guardian" then
        love.graphics.setColor(1.0, 0.82, 0.42, 0.20)
        love.graphics.circle("fill", sx, sy - 34, 32)
        local wpn = { kind = "ranged", sub = "scatter", elemColor = { 1.0, 0.76, 0.22 } }
        local pose = SkeletonRig.solveHumanoid({
            x = sx, y = sy, scale = 1.16, facing = enemy.facing,
            vx = enemy.vx, vy = enemy.vy, onGround = enemy.onGround,
            crouching = enemy.crouching,
            aimAngle = aim, animTime = enemy.animTime, idleTime = time or 0,
            windupFrac = windupFrac, recoveryFrac = recovFrac, hasWeapon = true, weapon = wpn,
        })
        SkeletonRenderer.drawHumanoid(pose, "guardian", {
            tint = statusTint, armorWeightRoll = 4.2, weapon = wpn, muzzleFlash = recovFrac > 0.65 and 0.07 or 0,
        })
    elseif rig == "boss" then
        local pose = SkeletonRig.solveArchitectBoss({
            x = sx, y = sy, facing = enemy.facing, vx = enemy.vx, vy = enemy.vy,
            onGround = enemy.onGround, aimAngle = aim, animTime = enemy.animTime,
            shootAnimTimer = enemy.shootAnimTimer, phase = enemy.phase,
        }, time or 0)
        SkeletonRenderer.drawArchitectBoss(pose, statusTint, time or 0)
    elseif rig == "stalker" then
        local pose = SkeletonRig.solveQuadruped({
            x = sx, y = sy, facing = enemy.facing, vx = enemy.vx, vy = enemy.vy,
            onGround = enemy.onGround, animTime = enemy.animTime,
        })
        SkeletonRenderer.drawQuadruped(pose, statusTint)
    else
        local pose = SkeletonRig.solveDrone({
            x = sx, y = sy, facing = enemy.facing, vx = enemy.vx, vy = enemy.vy,
            animTime = enemy.animTime, aimAngle = aim,
        })
        SkeletonRenderer.drawDrone(pose, statusTint)
    end

    -- Readable pre-shot windup telegraph glint
    if windupFrac > 0 then
        local tx = sx + math.cos(aim) * 20
        local ty = sy - (enemy.crouching and 20 or 32) + math.sin(aim) * 16
        love.graphics.setColor(1.0, 0.45, 0.22, 0.35 + 0.55 * windupFrac)
        love.graphics.circle("line", tx, ty, 3 + 7 * (1 - windupFrac))
        love.graphics.circle("fill", tx, ty, 2 + 2.5 * windupFrac)
    end

    -- Elemental status shimmer (cryo frost ring)
    if (enemy.slowTimer or 0) > 0 then
        love.graphics.setColor(0.35, 0.88, 1.0, 0.45)
        love.graphics.circle("line", sx, sy - enemy.h * 0.5, enemy.w * 0.7)
    end

    if not enemy.isBoss then
        love.graphics.setColor(0.88, 0.92, 0.98, 0.85)
        love.graphics.printf("Lv." .. tostring(enemy.level or 1), sx - 24, sy - enemy.h - 26, 48, "center")
        if enemy.hp < enemy.maxHP then
            local barWidth = 36
            love.graphics.setColor(0, 0, 0, 0.7)
            love.graphics.rectangle("fill", sx - barWidth * 0.5, sy - enemy.h - 12, barWidth, 5)
            love.graphics.setColor(0.95, 0.28, 0.28, 1)
            love.graphics.rectangle("fill", sx - barWidth * 0.5, sy - enemy.h - 12, barWidth * math.max(0, enemy.hp / enemy.maxHP), 5)
        end
    end
end

local function drawProjectilesAndEffects(ctx, assets, cameraX, cameraY, screenWidth)
    -- Glowing projectiles with stretched velocity trails
    for _, proj in ipairs(ctx.projectiles) do
        local sx = worldToScreenX(proj.x, cameraX, screenWidth)
        local sy = proj.y - cameraY
        if sx > -32 and sx < screenWidth + 32 then
            local col = proj.color or { 1, 1, 1 }
            local r = proj.r or 4
            local speed = math.sqrt((proj.vx or 0) ^ 2 + (proj.vy or 0) ^ 2)
            local energyRatio = 1.0
            if proj.projectileType == "energy" and proj.launchSpeed and proj.launchSpeed > 0 then
                local ratio = speed / proj.launchSpeed
                energyRatio = math.max(0.22, math.min(1.0, ratio * ratio))
            end

            if speed > 80 then
                local tailLen = math.min(28, speed * (proj.projectileType == "energy" and 0.032 or 0.025))
                local tailX = sx - (proj.vx / speed) * tailLen
                local tailY = sy - (proj.vy / speed) * tailLen
                love.graphics.setLineWidth(r * (proj.projectileType == "energy" and 1.1 or 1.3))
                love.graphics.setColor(col[1], col[2], col[3], 0.45 * energyRatio)
                love.graphics.line(sx, sy, tailX, tailY)
                love.graphics.setLineWidth(1)
            end

            love.graphics.setColor(col[1], col[2], col[3], 0.35 * energyRatio)
            love.graphics.circle("fill", sx, sy, r * 1.9)
            love.graphics.setColor(col[1], col[2], col[3], energyRatio)
            love.graphics.circle("fill", sx, sy, r)
            love.graphics.setColor(1, 1, 1, 0.85 * energyRatio)
            love.graphics.circle("fill", sx, sy, math.max(1.5, r * 0.45))
        end
    end

    for _, particle in ipairs(ctx.particles) do
        local sx = worldToScreenX(particle.x, cameraX, screenWidth)
        local sy = particle.y - cameraY
        if sx > -20 and sx < screenWidth + 20 then
            love.graphics.setColor(particle.color[1], particle.color[2], particle.color[3], math.max(0, particle.life * 2))
            love.graphics.rectangle("fill", sx, sy, particle.size, particle.size)
        end
    end

    local anims = assets.anims
    for _, fx in ipairs(ctx.fx or {}) do
        local strip = anims and anims[fx.kind]
        if strip then
            local sx = worldToScreenX(fx.x, cameraX, screenWidth)
            local sy = fx.y - cameraY
            if sx > -96 and sx < screenWidth + 96 then
                local progress = math.min(0.999, fx.t / fx.dur)
                local frame = math.floor(progress * strip.n) + 1
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.draw(strip.img, strip.quads[frame], sx, sy, 0, fx.scale, fx.scale, strip.fw * 0.5, strip.fh * 0.5)
            end
        end
    end

    for _, text in ipairs(ctx.texts) do
        local sx = worldToScreenX(text.x, cameraX, screenWidth)
        local sy = text.y - cameraY
        love.graphics.setColor(0, 0, 0, math.min(0.65, text.life * 1.4))
        love.graphics.printf(text.text, sx - 59, sy + 1, 120, "center")
        love.graphics.setColor(text.color[1], text.color[2], text.color[3], math.min(1, text.life * 2))
        love.graphics.printf(text.text, sx - 60, sy, 120, "center")
    end
end


local function drawSingleGuard(guard, sx, sy, time)
    if guard.onGround then
        love.graphics.setColor(0, 0, 0, 0.30)
        love.graphics.ellipse("fill", sx, sy + 1, guard.w * 0.65, 4.5)
    end
    local statusTint = (guard.hitFlash or 0) > 0 and { 1.0, 0.55, 0.55 } or (guard.tint or { 0.38, 0.88, 1.0 })
    local recovFrac = math.min(1, (guard.shootAnimTimer or 0) / math.max(0.05, guard.shootAnimTotal or 0.26))
    local windupFrac = ((guard.windupTimer or 0) > 0 and (guard.windupTotal or 0) > 0)
        and math.max(0, math.min(1, 1 - (guard.windupTimer / guard.windupTotal))) or 0
    local aim = guard.aimAngle or (guard.facing == 1 and 0 or math.pi)
    local wpn = guard.weapon or { kind = "ranged", sub = "gun", elemColor = { 0.40, 0.94, 1.0 } }
    if guard.tether then
        local tdx = WorldGrid.shortestHorizontalDistance(guard.tether.anchorX, guard.x)
        local tdy = guard.tether.anchorY - (guard.y + (guard.tether.offsetY or -34))
        love.graphics.setLineWidth(2)
        love.graphics.setColor(0.42, 0.94, 1.0, 0.85)
        love.graphics.line(sx, sy + (guard.tether.offsetY or -34), sx + tdx, sy + (guard.tether.offsetY or -34) + tdy)
        love.graphics.setLineWidth(1)
    end
    if guard.jetpacking then
        love.graphics.setColor(1.0, 0.62, 0.18, 0.85)
        love.graphics.polygon("fill", sx - guard.facing * 8, sy - 20, sx - guard.facing * 14, sy - 4, sx - guard.facing * 4, sy - 6)
    end
    local pose = SkeletonRig.solveHumanoid({
        x = sx, y = sy, scale = 1.0, facing = guard.facing,
        vx = guard.vx, vy = guard.vy, onGround = guard.onGround,
        crouching = guard.crouching,
        aimAngle = aim, animTime = guard.animTime or 0, idleTime = time or 0,
        windupFrac = windupFrac, recoveryFrac = recovFrac, hasWeapon = true, weapon = wpn,
    })
    SkeletonRenderer.drawHumanoid(pose, "raider", {
        tint = statusTint,
        armorWeightRoll = (guard.armor and guard.armor.weightRoll) or 2.8,
        weapon = wpn,
        muzzleFlash = recovFrac > 0.65 and 0.06 or 0,
    })

    -- Friendly Guard badge & cyan HP bar
    local barW = 34
    local bx = sx - barW * 0.5
    local by = sy - guard.h - 14
    local hpRatio = math.max(0, math.min(1, (guard.hp or 0) / math.max(1, guard.maxHP or 1)))
    love.graphics.setColor(0.05, 0.09, 0.15, 0.85)
    love.graphics.rectangle("fill", bx - 1, by - 1, barW + 2, 6, 2, 2)
    love.graphics.setColor(0.24, 0.92, 0.96, 0.95)
    love.graphics.rectangle("fill", bx, by, barW * hpRatio, 4, 1, 1)
    love.graphics.setColor(0.58, 0.96, 1.0, 0.95)
    love.graphics.printf("GUARD Lv." .. tostring(guard.level or 1), sx - 44, by - 13, 88, "center")
end

function WorldObjectsRenderer.drawAll(ctx, assets, cameraX, cameraY, screenWidth, screenHeight, time)
    FloatingPlatforms.drawAll(ctx.world, cameraX, cameraY, screenWidth, screenHeight, time)
    if ctx.world.isHub or ctx.world.isTestArena then
        drawHubInterior(ctx.world, assets, cameraX, cameraY, screenWidth, time)
    end
    drawPortals(ctx, cameraX, cameraY, screenWidth, time)
    drawChests(ctx, assets, cameraX, cameraY, screenWidth)
    drawLootDrops(ctx, cameraX, cameraY, screenWidth)

    for _, guard in ipairs(ctx.guards or {}) do
        local sx = worldToScreenX(guard.x, cameraX, screenWidth)
        local sy = guard.y - cameraY
        if sx > -120 and sx < screenWidth + 120 then
            drawSingleGuard(guard, sx, sy, time)
        end
    end

    for _, enemy in ipairs(ctx.enemies) do
        local sx = worldToScreenX(enemy.x, cameraX, screenWidth)
        local sy = enemy.y - cameraY
        if sx > -120 and sx < screenWidth + 120 then
            drawSingleEnemy(enemy, assets, sx, sy, time)
        end
    end

    drawProjectilesAndEffects(ctx, assets, cameraX, cameraY, screenWidth)
end

return WorldObjectsRenderer
