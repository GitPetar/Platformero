-- =============================================================================
-- PHYSICS BODY
-- Real 2D Newtonian physics helpers shared by the player, enemies, loot drops,
-- bouncing grenades, and debris:
--   - Mass (kg) & inverse mass
--   - Forces (F = m * a) & Impulses (deltaV = J / m)
--   - Gravity & Aerodynamic Drag (quadratic + linear, numerically stable)
--   - Ground Friction & Restitution (bouncing)
-- =============================================================================

local Constants = require("src.config.constants")

local PhysicsBody = {}

function PhysicsBody.getMass(body)
    local mass = body.mass or 50
    return mass > 0.1 and mass or 0.1
end

-- Applies a continuous force (Newtons) over dt seconds: a = F / m.
function PhysicsBody.applyForce(body, forceX, forceY, dt)
    local invMass = 1 / PhysicsBody.getMass(body)
    body.vx = (body.vx or 0) + (forceX * invMass) * dt
    body.vy = (body.vy or 0) + (forceY * invMass) * dt
end

-- Applies an instant momentum impulse (kg*px/s): deltaV = J / m.
function PhysicsBody.applyImpulse(body, impulseX, impulseY)
    local invMass = 1 / PhysicsBody.getMass(body)
    body.vx = (body.vx or 0) + impulseX * invMass
    body.vy = (body.vy or 0) + impulseY * invMass
end

-- Smoothly accelerates horizontal speed toward a target without snapping.
function PhysicsBody.accelerateTowardsX(body, targetVx, accelRate, dt)
    local currentVx = body.vx or 0
    local maxStep = accelRate * dt
    if currentVx < targetVx then
        body.vx = math.min(targetVx, currentVx + maxStep)
    elseif currentVx > targetVx then
        body.vx = math.max(targetVx, currentVx - maxStep)
    end
end

-- Applies ground friction to slow horizontal sliding smoothly to zero.
function PhysicsBody.applyGroundFriction(body, frictionDecel, dt)
    local vx = body.vx or 0
    local stopStep = frictionDecel * dt
    if math.abs(vx) <= stopStep then
        body.vx = 0
    elseif vx > 0 then
        body.vx = vx - stopStep
    else
        body.vx = vx + stopStep
    end
end

-- Applies gravity and aerodynamic drag (linear + quadratic Cd * v * |v|).
-- Uses implicit denominator (1 + dragFactor * dt) so high speeds NEVER explode.
function PhysicsBody.integrateForces(body, dt, gravityOverride)
    local gravity = gravityOverride or Constants.GRAVITY_PER_SECOND
    local gravityScale = body.gravityScale
    if gravityScale == nil then gravityScale = 1.0 end

    body.vx = body.vx or 0
    body.vy = body.vy or 0

    -- 1. Gravity
    body.vy = body.vy + gravity * gravityScale * dt

    -- 2. Aerodynamic drag: F_drag = -(linearDrag + drag * |v|) * v
    local dragCoeff = body.drag or 0
    local linearDrag = body.linearDrag or 0
    if dragCoeff > 0 or linearDrag > 0 then
        local speed = math.sqrt(body.vx * body.vx + body.vy * body.vy)
        local damping = 1 / (1 + (linearDrag + dragCoeff * speed) * dt)
        body.vx = body.vx * damping
        body.vy = body.vy * damping
    end

    -- 3. Safe terminal velocity clamps (prevents tile tunneling)
    local maxX = Constants.MAX_HORIZONTAL_SPEED
    local maxY = Constants.MAX_FALL_SPEED
    if body.vx > maxX then body.vx = maxX
    elseif body.vx < -maxX then body.vx = -maxX end
    if body.vy > maxY then body.vy = maxY
    elseif body.vy < -maxY then body.vy = -maxY end
end

return PhysicsBody
