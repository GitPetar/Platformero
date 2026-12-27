-- =============================================================================
-- PROJECTILES (SWEPT RAY/SEGMENT ANTI-TUNNELING + BALLISTIC & ENERGY DRAG)
-- Regular bullets: affected by gravity + PROJECTILE_AIR_DRAG.
-- Energy/Laser bullets: zero gravity + higher ENERGY_BULLET_AIR_DRAG + linear
-- atmospheric dissipation. Both despawn ONLY on hit (wall/creature) or when
-- their speed drops to negligible PROJECTILE_MIN_SPEED (50 px/s).
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local PlayerCombat = require("src.player.player_combat")
local CreatureAI = require("src.entities.creature_ai")
local GuardAI = require("src.entities.guard_ai")

local Projectiles = {}

local SWEEP_STEP_PX = 10
local MAX_SWEEP_STEPS = 512

local function hitSolidWall(ctx, proj)
    Effects.spawnParticles(ctx, proj.x, proj.y, proj.color or { 1, 1, 1 }, 4, 90)
end

local function computeProjectileImpact(proj, target)
    local relVx = (proj.vx or 0) - (target.vx or 0)
    local relVy = (proj.vy or 0) - (target.vy or 0)
    local impactDmg = proj.dmg
    if proj.kineticSpeedDamage and (proj.projMass or 0) > 0 then
        local impactSpeed = math.sqrt(relVx * relVx + relVy * relVy)
        impactDmg = Physics.projectileEnergyFromSpeed(impactSpeed, proj.projMass) * (proj.critMult or 1.0)
    end
    local knockX, knockY = relVx, relVy
    if knockX == 0 and knockY == 0 then
        knockX = proj.vx or 0
        knockY = proj.vy or 0
    end
    if knockX == 0 and knockY == 0 then knockX = 1 end
    return impactDmg, knockX, knockY
end

local function checkHitEnemies(ctx, gameState, player, proj, assets)
    local enemies = ctx.enemies
    if not enemies then return false end
    for i = 1, #enemies do
        local enemy = enemies[i]
        if enemy.hp > 0 and Factions.canDamage(proj, enemy) and not (proj.hitIds and proj.hitIds[enemy]) then
            local dx = WorldGrid.shortestHorizontalDistance(proj.x, enemy.x, ctx.world)
            local dy = proj.y - (enemy.y - enemy.h * 0.5)
            if math.abs(dx) < enemy.w * 0.5 + proj.r and math.abs(dy) < enemy.h * 0.5 + proj.r then
                if proj.pierce then
                    proj.hitIds = proj.hitIds or {}
                    proj.hitIds[enemy] = true
                end
                local impactDmg, knockX, knockY = computeProjectileImpact(proj, enemy)
                if enemy.brain and proj.owner then enemy.brain:notifyDamagedBy(proj.owner) end
                CreatureAI.damageCreature(ctx, gameState, player, enemy, impactDmg, knockX, knockY, proj.elem, assets, proj.pen, proj.projMass, proj.isCrit)
                if not proj.pierce then
                    return true
                end
            end
        end
    end
    return false
end

local function checkHitPlayer(ctx, gameState, player, proj, assets)
    if not player or (player.hp or 0) <= 0 or not Factions.canDamage(proj, player) or (proj.hitIds and proj.hitIds[player]) then
        return false
    end
    local dx = WorldGrid.shortestHorizontalDistance(proj.x, player.x, ctx.world)
    local dy = proj.y - (player.y - player.h * 0.5)
    if math.abs(dx) >= player.w * 0.5 + proj.r or math.abs(dy) >= player.h * 0.5 + proj.r then
        return false
    end
    if proj.pierce then
        proj.hitIds = proj.hitIds or {}
        proj.hitIds[player] = true
    end
    local impactDmg, knockX, knockY = computeProjectileImpact(proj, player)
    PlayerCombat.damagePlayer(ctx, gameState, player, impactDmg, assets, knockX, knockY, proj.pen, proj.projMass or Constants.BALLISTIC_MASS)
    return not proj.pierce
end

local function checkHitGuards(ctx, proj, assets)
    local guards = ctx.guards
    if not guards then return false end
    for i = 1, #guards do
        local guard = guards[i]
        if guard.hp > 0 and Factions.canDamage(proj, guard) and not (proj.hitIds and proj.hitIds[guard]) then
            local dx = WorldGrid.shortestHorizontalDistance(proj.x, guard.x, ctx.world)
            local dy = proj.y - (guard.y - guard.h * 0.5)
            if math.abs(dx) < guard.w * 0.5 + proj.r and math.abs(dy) < guard.h * 0.5 + proj.r then
                if proj.pierce then
                    proj.hitIds = proj.hitIds or {}
                    proj.hitIds[guard] = true
                end
                local impactDmg, knockX, knockY = computeProjectileImpact(proj, guard)
                if guard.brain and proj.owner then guard.brain:notifyDamagedBy(proj.owner) end
                GuardAI.damageGuard(ctx, guard, impactDmg, knockX, knockY, assets, proj.pen, proj.projMass or Constants.BALLISTIC_MASS)
                if not proj.pierce then
                    return true
                end
            end
        end
    end
    return false
end

function Projectiles.updateAll(ctx, gameState, player, dt, assets)
    for index = #ctx.projectiles, 1, -1 do
        local proj = ctx.projectiles[index]
        proj.life = (proj.life or Constants.PROJECTILE_MAX_LIFE) - dt

        local isDead = false

        -- Gravity + tile gravity push/pull fields + pure Newtonian quadratic air drag
        proj.vy = proj.vy + (proj.grav or 0) * dt
        if (proj.grav or 0) > 0 and ctx.world then
            local gax, gay = Physics.sampleGravityFieldAccel(ctx.world, proj.x, proj.y)
            proj.vx = proj.vx + gax * dt
            proj.vy = proj.vy + gay * dt
        end
        -- Newton's 2nd Law for air drag: a_drag = F_drag / projMass.
        -- Anchored at baseline slug/bolt mass (BALLISTIC_MASS / LASER_MASS) so heavier slugs keep more momentum.
        local speed = math.sqrt(proj.vx * proj.vx + proj.vy * proj.vy)
        local quadDrag = proj.drag ~= nil and proj.drag or Constants.BALLISTIC_DRAG_COEFF
        local baseProjMass = (proj.projectileType == "energy") and Constants.LASER_MASS or Constants.BALLISTIC_MASS
        local projMass = math.max(0.1, proj.projMass or baseProjMass)
        local dragMassScale = baseProjMass / projMass
        local damping = 1 / (1 + (quadDrag * speed * dragMassScale) * dt)
        proj.vx = proj.vx * damping
        proj.vy = proj.vy * damping

        local newSpeed = speed * damping
        local minSpeed = proj.minSpeed ~= nil and proj.minSpeed or Constants.PROJECTILE_MIN_SPEED

        if proj.life <= 0 or newSpeed ~= newSpeed or newSpeed == math.huge or newSpeed <= minSpeed then
            isDead = true
        else
            -- Continuous swept ray/segment stepping so uncapped fast rounds never tunnel
            local dispX = proj.vx * dt
            local dispY = proj.vy * dt
            local dist = newSpeed * dt
            local steps = math.min(MAX_SWEEP_STEPS, math.max(1, math.ceil(dist / SWEEP_STEP_PX)))
            local subDx = dispX / steps
            local subDy = dispY / steps

            for _ = 1, steps do
                proj.x = WorldGrid.wrapPixelX(proj.x + subDx, ctx.world)
                proj.y = proj.y + subDy

                if checkHitEnemies(ctx, gameState, player, proj, assets)
                    or checkHitPlayer(ctx, gameState, player, proj, assets)
                    or checkHitGuards(ctx, proj, assets) then
                    isDead = true
                    break
                end

                local tileX = math.floor(proj.x / Constants.TILE_SIZE)
                local tileY = math.floor(proj.y / Constants.TILE_SIZE)
                if WorldGrid.isSolid(ctx.world, tileX, tileY) then
                    local tid = WorldGrid.getTile(ctx.world, tileX, tileY)
                    local speedSq = proj.vx * proj.vx + proj.vy * proj.vy
                    local projKE = 0.5 * (proj.projMass or Constants.BALLISTIC_MASS) * speedSq
                    if Physics.tryShatterTile(ctx.world, tileX, tileY, projKE, nil) then
                        Effects.spawnParticles(ctx, (tileX + 0.5) * Constants.TILE_SIZE, (tileY + 0.5) * Constants.TILE_SIZE, { 0.65, 0.55, 0.44 }, 10, 160)
                        isDead = true
                        break
                    elseif tid == Tiles.ID.BOUNCY_WALL and (proj.bounces or 0) < Constants.PROJECTILE_MAX_BOUNCES then
                        -- Perfectly elastic ricochet off Bouncy Wall
                        local prevX = WorldGrid.wrapPixelX(proj.x - subDx, ctx.world)
                        local prevY = proj.y - subDy
                        local prevTx = math.floor(prevX / Constants.TILE_SIZE)
                        local prevTy = math.floor(prevY / Constants.TILE_SIZE)
                        proj.x = prevX
                        proj.y = prevY
                        if prevTx ~= tileX then proj.vx = -proj.vx end
                        if prevTy ~= tileY then proj.vy = -proj.vy end
                        if prevTx == tileX and prevTy == tileY then proj.vx = -proj.vx; proj.vy = -proj.vy end
                        proj.bounces = (proj.bounces or 0) + 1
                        Effects.spawnParticles(ctx, proj.x, proj.y, { 0.25, 0.96, 0.74 }, 5, 110)
                        break
                    end
                    hitSolidWall(ctx, proj)
                    isDead = true
                    break
                end
                -- Dynamic floating platform momentum transfer
                if ctx.world and ctx.world.floatingPlatforms then
                    for _, plat in ipairs(ctx.world.floatingPlatforms) do
                        local pdx = WorldGrid.shortestHorizontalDistance(proj.x, plat.x, ctx.world)
                        if math.abs(pdx) <= plat.w * 0.5 and proj.y >= plat.y and proj.y <= plat.y + plat.h then
                            local pm = proj.projMass or Constants.BALLISTIC_MASS
                            local invPlatM = 1 / math.max(1, plat.mass or Constants.FLOAT_PLAT_DEFAULT_MASS)
                            plat.vx = (plat.vx or 0) + proj.vx * pm * invPlatM
                            plat.vy = (plat.vy or 0) + proj.vy * pm * invPlatM
                            hitSolidWall(ctx, proj)
                            isDead = true
                            break
                        end
                    end
                    if isDead then break end
                end
            end
        end

        if isDead then
            table.remove(ctx.projectiles, index)
        end
    end
end

return Projectiles
