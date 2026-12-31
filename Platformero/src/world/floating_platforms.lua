-- =============================================================================
-- REAL-PHYSICS FLOATING PLATFORMS (v0.23.0)
-- Dynamic rigid bodies suspended by spring-buoyancy antigrav thrusters:
--   F_y = k * (homeY - y) - c * vy
--   F_x = k_h * (homeX - x) - c_h * vx
-- Landing transfers downward momentum, standing applies real gravitational
-- weight (m_body * g) onto the platform, and jumping off kicks it downward
-- by Newton's 3rd Law!
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")

local FloatingPlatforms = {}

-- Creates a real-physics floating platform.
-- Plain English: `levelScale` (2^((planetLevel-1)/10)) scales platform mass and thruster
-- springs together so heavy high-level armor doesn't sink the platform to the ground.
function FloatingPlatforms.new(spec)
    local scale = math.max(1.0, spec.levelScale or 1.0)
    return {
        x = spec.x,
        y = spec.y,
        homeX = spec.x,
        homeY = spec.y,
        w = spec.w or Constants.FLOAT_PLAT_WIDTH,
        h = spec.h or Constants.FLOAT_PLAT_HEIGHT,
        vx = spec.vx or 0,
        vy = spec.vy or 0,
        mass = (spec.mass or Constants.FLOAT_PLAT_DEFAULT_MASS) * scale,
        kSpring = (spec.kSpring or Constants.FLOAT_PLAT_SPRING_K) * scale,
        cDamp = (spec.cDamp or Constants.FLOAT_PLAT_DAMPING) * scale,
        kHoriz = (spec.kHoriz or Constants.FLOAT_PLAT_HORIZ_SPRING_K) * scale,
        cHoriz = (spec.cHoriz or Constants.FLOAT_PLAT_HORIZ_DAMPING) * scale,
        restitution = spec.restitution or Constants.FLOAT_PLAT_RESTITUTION,
    }
end

function FloatingPlatforms.updateAll(world, dt)
    local plats = world and world.floatingPlatforms
    if not plats or dt <= 0 then return end
    for i = 1, #plats do
        local plat = plats[i]
        local invM = 1 / math.max(1, plat.mass)
        local dx = WorldGrid.shortestHorizontalDistance(plat.homeX, plat.x, world)
        local dy = plat.homeY - plat.y
        local fx = plat.kHoriz * dx - plat.cHoriz * plat.vx
        local fy = plat.kSpring * dy - plat.cDamp * plat.vy
        plat.vx = plat.vx + fx * invM * dt
        plat.vy = plat.vy + fy * invM * dt
        plat.x = WorldGrid.wrapPixelX(plat.x + plat.vx * dt, world)
        plat.y = plat.y + plat.vy * dt
    end
end

function FloatingPlatforms.resolveBody(world, body, dt, dropThroughPlatforms, jumpHeld)
    body._standingPlatform = nil
    if not world or not world.floatingPlatforms or dropThroughPlatforms then
        return false
    end
    local bMass = Physics.getMass(body)
    local halfW = (body.w or 24) * 0.5
    local prevBottom = (body.y or 0) - (body.vy or 0) * dt

    local plats = world.floatingPlatforms
    for i = 1, #plats do
        local plat = plats[i]
        local dx = math.abs(WorldGrid.shortestHorizontalDistance(body.x, plat.x, world))
        if dx <= (plat.w * 0.5 + halfW - 4) then
            local liftingOff = (body.tether and (body.tether.reelSpeed or 0) > 0) or (body.jetpacking == true)
            local landTol = liftingOff and 0 or Constants.FLOAT_PLAT_LAND_TOLERANCE_VY
            if (body.vy or 0) >= (plat.vy or 0) - landTol and prevBottom <= plat.y + Constants.FLOAT_PLAT_SNAP_ABOVE and body.y >= plat.y - 2 and body.y <= plat.y + plat.h + Constants.FLOAT_PLAT_SNAP_BELOW then
                local pMass = math.max(1, plat.mass)
                local relVy = (body.vy or 0) - (plat.vy or 0)
                local jv = body.jumpVel or 0

                -- Transfer landing impulse into platform (Newton's 3rd Law)
                if relVy > 0 then
                    local impulse = relVy * (bMass * pMass) / (bMass + pMass)
                    plat.vy = plat.vy + impulse / pMass
                end

                if jumpHeld and jv > 0 and relVy > Constants.FLOAT_PLAT_BOUNCE_MIN_VY then
                    local effE = Physics.combineRestitution(body.restitution or 0, plat.restitution)
                    local rebound = relVy * effE
                    local launchVy = -math.sqrt(rebound * rebound + jv * jv)
                    -- Exact Newton's 3rd Law: platform absorbs the full velocity change imparted to the jumper.
                    local kickImpulse = bMass * math.abs(launchVy - (body.vy or 0))
                    plat.vy = plat.vy + kickImpulse / pMass
                    body.vy = launchVy
                    body.y = plat.y
                    return true
                end

                -- Stand on platform: apply body's gravitational weight onto platform
                body.y = plat.y
                body.vy = plat.vy
                body.x = WorldGrid.wrapPixelX(body.x + plat.vx * dt, world)
                body.onGround = true
                body._standingPlatform = plat
                local effGrav = (world and world.gravity) or Constants.GRAVITY
                plat.vy = plat.vy + (bMass * effGrav / pMass) * dt
                return true
            end
        end
    end
    return false
end

function FloatingPlatforms.drawAll(world, cameraX, cameraY, screenWidth, screenHeight, time)
    if not world or not world.floatingPlatforms then return end
    local centerX = cameraX + screenWidth * 0.5
    local halfW = screenWidth * 0.5

    local plats = world.floatingPlatforms
    for i = 1, #plats do
        local plat = plats[i]
        local sx = WorldGrid.shortestHorizontalDistance(plat.x, centerX, world) + halfW
        local sy = plat.y - cameraY
        if sx > -plat.w and sx < screenWidth + plat.w and sy > -64 and sy < screenHeight + 64 then
            local left = sx - plat.w * 0.5
            local compression = math.max(0, (plat.y - plat.homeY) / 24)
            local glow = math.min(1, 0.55 + compression * 0.45 + 0.12 * math.sin((time or 0) * 7 + plat.homeX))

            -- Antigrav thruster plumes underneath
            local plumeH = 8 + compression * 14
            love.graphics.setColor(0.24, 0.88, 1.0, 0.35 * glow)
            love.graphics.polygon("fill", left + 10, sy + plat.h, left + 22, sy + plat.h, left + 16, sy + plat.h + plumeH)
            love.graphics.polygon("fill", left + plat.w - 22, sy + plat.h, left + plat.w - 10, sy + plat.h, left + plat.w - 16, sy + plat.h + plumeH)

            -- Metallic deck body
            love.graphics.setColor(0.24, 0.30, 0.40, 0.98)
            love.graphics.rectangle("fill", left, sy, plat.w, plat.h, 3, 3)
            love.graphics.setColor(0.32, 0.90, 1.0, 0.85 * glow)
            love.graphics.rectangle("fill", left + 4, sy + plat.h - 4, plat.w - 8, 3)
            love.graphics.setColor(0.75, 0.85, 0.96, 0.95)
            love.graphics.rectangle("fill", left + 2, sy + 1, plat.w - 4, 3)
            love.graphics.setColor(0.10, 0.14, 0.22, 1)
            love.graphics.rectangle("line", left, sy, plat.w, plat.h, 3, 3)
        end
    end
    love.graphics.setColor(1, 1, 1, 1)
end

return FloatingPlatforms
