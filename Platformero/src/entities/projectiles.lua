-- =============================================================================
-- PROJECTILES (v0.30.0 — SWEPT ANTI-TUNNELING + EXPLOSIVES, ROCKETS, HOMING,
-- MINES, RICOCHET DISKS & SHOOTABLE WARHEAD INTERCEPTION)
-- Regular bullets: world gravity + BALLISTIC_DRAG_COEFF (pure quadratic, inverse-mass scaled).
-- Plasma bolts: zero gravity + LASER_DRAG_COEFF (despawn at PROJECTILE_MIN_SPEED = 50 px/s).
-- Ricochet / Grenade: bounce off ALL solid walls (with restitution & maxBounces/fuse).
-- Rocket / Homing: onboard Newtonian thrust under full gravity + finite lateral steering.
-- Mines: stick to solid surfaces, arm, proximity-trigger, shootable, max 4 per owner.
-- =============================================================================

local Constants = require("src.config.constants")
local Formulas = require("src.config.formulas")
local Factions = require("src.config.factions")
local Tiles = require("src.config.tiles")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local AIPerception = require("src.entities.ai_perception")
local PlayerCombat = require("src.player.player_combat")
local CreatureAI = require("src.entities.creature_ai")
local GuardAI = require("src.entities.guard_ai")
local Explosions = require("src.entities.explosions")

local Projectiles = {}

local SWEEP_STEP_PX = 10
local MAX_SWEEP_STEPS = 512

local function hitSolidWall(ctx, proj)
    Effects.spawnParticles(ctx, proj.x, proj.y, proj.color or { 1, 1, 1 }, 4, 90)
end

local function detonateProjectile(ctx, gameState, player, proj, assets)
    local totalEnergy = proj.warheadEnergy or proj.dmg or 0
    local blastR = proj.blastRadius or proj.blast or Constants.BLAST_BASE_RADIUS
    if proj.accelRocket then
        local spd = math.sqrt((proj.vx or 0) ^ 2 + (proj.vy or 0) ^ 2)
        local spdScale = Formulas.rocketSpeedDamageScale(spd)
        totalEnergy = totalEnergy * spdScale
        blastR = blastR * Formulas.rocketBlastRadiusScale(spdScale)
    end
    Explosions.detonate(ctx, gameState, player, {
        x = proj.x,
        y = proj.y,
        totalDamageEnergy = totalEnergy,
        pen = proj.pen or Constants.PENETRATION_BASE,
        radius = blastR,
        blastRadiusScale = proj.blastRadiusScale or 1.0,
        owner = proj.owner,
        faction = proj.faction,
        elem = proj.elem,
        color = proj.color or { 1.0, 0.58, 0.22 },
        isCrit = proj.isCrit,
        critMult = proj.critMult,
        sourceProj = proj,
    }, assets)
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

local function hasHostileInRadius(ctx, player, proj, radius)
    local world = ctx.world
    local rSq = radius * radius

    local function checkTarget(t)
        if not t or (t.hp or 0) <= 0 or not Factions.canDamage(proj, t) then return false end
        local tx = t.x or 0
        local ty = (t.y or 0) - (t.h or 32) * 0.5
        local dx = WorldGrid.shortestHorizontalDistance(tx, proj.x, world)
        local dy = ty - proj.y
        if dx * dx + dy * dy <= rSq then
            if dx * dx + dy * dy <= 64 or AIPerception.hasLineOfSight(world, proj.x, proj.y, tx, ty) then
                return true
            end
        end
        return false
    end

    if ctx.enemies then
        for i = 1, #ctx.enemies do
            if checkTarget(ctx.enemies[i]) then return true end
        end
    end
    if ctx.guards then
        for i = 1, #ctx.guards do
            if checkTarget(ctx.guards[i]) then return true end
        end
    end
    if ctx.players and #ctx.players > 0 then
        for i = 1, #ctx.players do
            if checkTarget(ctx.players[i].player) then return true end
        end
    elseif player then
        if checkTarget(player) then return true end
    end
    return false
end

local function findHomingTarget(ctx, player, proj)
    local world = ctx.world
    local speed = math.sqrt(proj.vx * proj.vx + proj.vy * proj.vy)
    if speed < 1e-3 then return nil end
    local fx, fy = proj.vx / speed, proj.vy / speed
    local maxRange = Constants.HOMING_LOCK_RANGE
    local maxRangeSq = maxRange * maxRange
    local cosMin = Constants.HOMING_LOCK_COS_MIN
    local bestTarget, bestDistSq = nil, maxRangeSq

    local function consider(t)
        if not t or (t.hp or 0) <= 0 or not Factions.canDamage(proj, t) then return end
        local tx = t.x or 0
        local ty = (t.y or 0) - (t.h or 32) * 0.5
        local dx = WorldGrid.shortestHorizontalDistance(tx, proj.x, world)
        local dy = ty - proj.y
        local dSq = dx * dx + dy * dy
        if dSq < 1 or dSq > bestDistSq then return end
        local d = math.sqrt(dSq)
        local dot = (dx * fx + dy * fy) / d
        if dot >= cosMin and AIPerception.hasLineOfSight(world, proj.x, proj.y, tx, ty) then
            bestDistSq = dSq
            bestTarget = t
        end
    end

    if ctx.enemies then
        for i = 1, #ctx.enemies do consider(ctx.enemies[i]) end
    end
    if ctx.guards then
        for i = 1, #ctx.guards do consider(ctx.guards[i]) end
    end
    if ctx.players and #ctx.players > 0 then
        for i = 1, #ctx.players do consider(ctx.players[i].player) end
    elseif player then
        consider(player)
    end
    return bestTarget
end

local function checkHitShootableWarhead(ctx, proj)
    if proj.isMine or not ctx.projectiles then return false end
    local world = ctx.world
    for i = 1, #ctx.projectiles do
        local other = ctx.projectiles[i]
        if other and other ~= proj and other.shootable and not other.forceDetonate then
            local isHostileWarhead = Factions.canDamage(proj, other)
            local isOwnArmedMine = (other.owner == proj.owner) and other.isMine and ((other.armTimer or 0) <= 0)
            if isHostileWarhead or isOwnArmedMine then
                local dx = WorldGrid.shortestHorizontalDistance(proj.x, other.x, world)
                local dy = proj.y - other.y
                local rSum = (proj.r or 4) + (other.r or 5) + 4
                if dx * dx + dy * dy <= rSum * rSum then
                    other.forceDetonate = true
                    return not proj.pierce
                end
            end
        end
    end
    return false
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
                if proj.explosive and (proj.detonateOnCreature or proj.detonateOnSolid) then
                    detonateProjectile(ctx, gameState, player, proj, assets)
                    return true
                end
                if proj.pierce then
                    proj.hitIds = proj.hitIds or {}
                    proj.hitIds[enemy] = true
                end
                local impactDmg, knockX, knockY = computeProjectileImpact(proj, enemy)
                if enemy.brain and proj.owner then enemy.brain:notifyDamagedBy(proj.owner) end
                CreatureAI.damageCreature(ctx, gameState, player, enemy, impactDmg, knockX, knockY, proj.elem, assets, proj.pen, proj.projMass, proj.isCrit, proj.owner)
                if not proj.pierce then
                    return true
                end
            end
        end
    end
    return false
end

local function checkHitPlayers(ctx, gameState, player, proj, assets)
    local entries = (ctx and ctx.players and #ctx.players > 0) and ctx.players
        or (player and gameState and { { player = player, state = gameState } } or nil)
    if not entries then return false end
    for i = 1, #entries do
        local entry = entries[i]
        local p = entry.player
        local pState = entry.state
        if p and pState and (p.hp or 0) > 0 and Factions.canDamage(proj, p) and not (proj.hitIds and proj.hitIds[p]) then
            local dx = WorldGrid.shortestHorizontalDistance(proj.x, p.x, ctx.world)
            local dy = proj.y - (p.y - p.h * 0.5)
            if math.abs(dx) < p.w * 0.5 + proj.r and math.abs(dy) < p.h * 0.5 + proj.r then
                if proj.explosive and (proj.detonateOnCreature or proj.detonateOnSolid) then
                    detonateProjectile(ctx, gameState, player, proj, assets)
                    return true
                end
                if proj.pierce then
                    proj.hitIds = proj.hitIds or {}
                    proj.hitIds[p] = true
                end
                local impactDmg, knockX, knockY = computeProjectileImpact(proj, p)
                PlayerCombat.damagePlayer(ctx, pState, p, impactDmg, assets, knockX, knockY, proj.pen, proj.projMass or Constants.BALLISTIC_MASS)
                if not proj.pierce then
                    return true
                end
            end
        end
    end
    return false
end

local function checkHitGuards(ctx, gameState, player, proj, assets)
    local guards = ctx.guards
    if not guards then return false end
    for i = 1, #guards do
        local guard = guards[i]
        if guard.hp > 0 and Factions.canDamage(proj, guard) and not (proj.hitIds and proj.hitIds[guard]) then
            local dx = WorldGrid.shortestHorizontalDistance(proj.x, guard.x, ctx.world)
            local dy = proj.y - (guard.y - guard.h * 0.5)
            if math.abs(dx) < guard.w * 0.5 + proj.r and math.abs(dy) < guard.h * 0.5 + proj.r then
                if proj.explosive and (proj.detonateOnCreature or proj.detonateOnSolid) then
                    detonateProjectile(ctx, gameState, player, proj, assets)
                    return true
                end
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

        -- 1. Immediate forced detonation (chain reactions, shot mid-air, mine cap)
        if proj.forceDetonate then
            detonateProjectile(ctx, gameState, player, proj, assets)
            isDead = true
        elseif proj.isMine and proj.planted then
            -- Planted sticky proximity mine
            proj.vx = 0
            proj.vy = 0
            if (proj.armTimer or 0) > 0 then
                proj.armTimer = math.max(0, proj.armTimer - dt)
            elseif hasHostileInRadius(ctx, player, proj, proj.triggerRadius or Constants.MINE_BASE_TRIGGER_RADIUS) then
                detonateProjectile(ctx, gameState, player, proj, assets)
                isDead = true
            end
            if proj.life <= 0 then
                isDead = true
            end
        else
            -- 2. Grenade fuse countdown
            if proj.fuse then
                proj.fuse = proj.fuse - dt
                if proj.fuse <= 0 then
                    detonateProjectile(ctx, gameState, player, proj, assets)
                    isDead = true
                end
            end
        end

        if not isDead and not (proj.isMine and proj.planted) then
            -- 3. Onboard Newtonian rocket thrust, gyro fin lift & finite lateral homing steering
            if (proj.rocketFuel or 0) > 0 and (proj.rocketThrust or 0) > 0 then
                proj.rocketFuel = math.max(0, proj.rocketFuel - dt)
                local spdNow = math.sqrt(proj.vx * proj.vx + proj.vy * proj.vy)
                local dirX = spdNow > 1e-3 and (proj.vx / spdNow) or 1
                local dirY = spdNow > 1e-3 and (proj.vy / spdNow) or 0
                if proj.stabilized then
                    proj.vy = proj.vy - (proj.grav or 0) * (proj.gyroLiftRatio or Constants.ROCKET_GYRO_LIFT_RATIO) * dt
                end
                local tDirX = (not proj.homing and not proj.bouncesAllSolids and proj.stabilized and proj.thrustDirX) or dirX
                local tDirY = (not proj.homing and not proj.bouncesAllSolids and proj.stabilized and proj.thrustDirY) or dirY
                proj.vx = proj.vx + tDirX * proj.rocketThrust * dt
                proj.vy = proj.vy + tDirY * proj.rocketThrust * dt
                if proj.accelRocket and ctx and ctx.particles and math.random() < 0.45 then
                    Effects.spawnParticles(ctx, proj.x - tDirX * 8, proj.y - tDirY * 8, { 1.0, 0.72, 0.25 }, 1, 55)
                end

                if proj.homing then
                    if (proj.armTimer or 0) > 0 then
                        proj.armTimer = math.max(0, proj.armTimer - dt)
                    else
                        local target = findHomingTarget(ctx, player, proj)
                        if target then
                            local tx = target.x or 0
                            local ty = (target.y or 0) - (target.h or 32) * 0.5
                            local dx = WorldGrid.shortestHorizontalDistance(tx, proj.x, ctx.world)
                            local dy = ty - proj.y
                            local tDist = math.sqrt(dx * dx + dy * dy)
                            if tDist > 1 then
                                local latX, latY = -dirY, dirX
                                local latDot = (dx / tDist) * latX + (dy / tDist) * latY
                                local maxTurnDV = (proj.turnAccel or Constants.HOMING_BASE_TURN_ACCEL) * dt
                                local desiredDV = spdNow * latDot
                                local turnDV = math.max(-maxTurnDV, math.min(maxTurnDV, desiredDV))
                                proj.vx = proj.vx + latX * turnDV
                                proj.vy = proj.vy + latY * turnDV
                            end
                        end
                    end
                end
            end

            -- 4. Gravity + tile gravity push/pull fields + pure Newtonian quadratic air drag
            proj.vy = proj.vy + (proj.grav or 0) * dt
            if (proj.grav or 0) > 0 and ctx.world then
                local gax, gay = Physics.sampleGravityFieldAccel(ctx.world, proj.x, proj.y)
                proj.vx = proj.vx + gax * dt
                proj.vy = proj.vy + gay * dt
            end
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
            local hasPersistentLife = proj.isMine or proj.fuse ~= nil or (proj.rocketFuel or 0) > 0
            local despawnSlow = (not hasPersistentLife) and ((proj.grav or 0) == 0) and (newSpeed <= minSpeed)

            if proj.life <= 0 or newSpeed ~= newSpeed or newSpeed == math.huge or despawnSlow then
                isDead = true
            else
                -- 5. Continuous swept ray/segment stepping so uncapped fast rounds never tunnel
                local dispX = proj.vx * dt
                local dispY = proj.vy * dt
                local dist = newSpeed * dt
                local steps = math.min(MAX_SWEEP_STEPS, math.max(1, math.ceil(dist / SWEEP_STEP_PX)))
                local subDx = dispX / steps
                local subDy = dispY / steps

                for _ = 1, steps do
                    proj.x = WorldGrid.wrapPixelX(proj.x + subDx, ctx.world)
                    proj.y = proj.y + subDy

                    if checkHitShootableWarhead(ctx, proj) then
                        isDead = true
                        break
                    end

                    if (not proj.isMine) or proj.detonateOnCreature then
                        if checkHitEnemies(ctx, gameState, player, proj, assets)
                            or checkHitPlayers(ctx, gameState, player, proj, assets)
                            or checkHitGuards(ctx, gameState, player, proj, assets) then
                            isDead = true
                            break
                        end
                    end

                    local tileX = math.floor(proj.x / Constants.TILE_SIZE)
                    local tileY = math.floor(proj.y / Constants.TILE_SIZE)
                    if WorldGrid.isSolid(ctx.world, tileX, tileY) then
                        local tid = WorldGrid.getTile(ctx.world, tileX, tileY)
                        local speedSq = proj.vx * proj.vx + proj.vy * proj.vy
                        local projKE = 0.5 * (proj.projMass or Constants.BALLISTIC_MASS) * speedSq
                        if Physics.tryShatterTile(ctx.world, tileX, tileY, projKE, nil) then
                            Effects.spawnParticles(ctx, (tileX + 0.5) * Constants.TILE_SIZE, (tileY + 0.5) * Constants.TILE_SIZE, { 0.65, 0.55, 0.44 }, 10, 160)
                            if ctx.world and ctx.world.isTestArena then
                                ctx.brittleRestoreQueue = ctx.brittleRestoreQueue or {}
                                ctx.brittleRestoreQueue[#ctx.brittleRestoreQueue + 1] = { tx = tileX, ty = tileY, timer = Constants.TEST_ARENA_BRITTLE_RESPAWN_SECONDS }
                            end
                            if proj.explosive and proj.detonateOnSolid then
                                detonateProjectile(ctx, gameState, player, proj, assets)
                            end
                            isDead = true
                            break
                        elseif proj.sticksToSolid and tid ~= Tiles.ID.BOUNCY_WALL then
                            proj.x = WorldGrid.wrapPixelX(proj.x - subDx, ctx.world)
                            proj.y = proj.y - subDy
                            proj.vx = 0
                            proj.vy = 0
                            proj.grav = 0
                            proj.planted = true
                            break
                        elseif proj.explosive and proj.detonateOnSolid and not proj.bouncesAllSolids then
                            detonateProjectile(ctx, gameState, player, proj, assets)
                            isDead = true
                            break
                        elseif proj.bouncesAllSolids then
                            local maxB = proj.maxBounces
                            if maxB and (proj.bounces or 0) >= maxB then
                                hitSolidWall(ctx, proj)
                                isDead = true
                                break
                            end
                            local prevX = WorldGrid.wrapPixelX(proj.x - subDx, ctx.world)
                            local prevY = proj.y - subDy
                            local prevTx = math.floor(prevX / Constants.TILE_SIZE)
                            local prevTy = math.floor(prevY / Constants.TILE_SIZE)
                            local effE = (tid == Tiles.ID.BOUNCY_WALL) and 1.0 or (proj.restitution or Constants.RICOCHET_RESTITUTION)
                            proj.x = prevX
                            proj.y = prevY
                            if prevTx ~= tileX then proj.vx = -proj.vx * effE end
                            if prevTy ~= tileY then
                                proj.vy = -proj.vy * effE
                                if proj.fuse and math.abs(proj.vy) < 35 then
                                    proj.vy = 0
                                    proj.vx = proj.vx * 0.90
                                end
                            end
                            if prevTx == tileX and prevTy == tileY then
                                proj.vx = -proj.vx * effE
                                proj.vy = -proj.vy * effE
                            end
                            proj.bounces = (proj.bounces or 0) + 1
                            Effects.spawnParticles(ctx, proj.x, proj.y, proj.color or { 0.85, 0.95, 1.0 }, 4, 95)
                            break
                        elseif tid == Tiles.ID.BOUNCY_WALL and (proj.bounces or 0) < Constants.PROJECTILE_MAX_BOUNCES then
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
                                if proj.explosive and proj.detonateOnSolid and not proj.bouncesAllSolids then
                                    detonateProjectile(ctx, gameState, player, proj, assets)
                                else
                                    hitSolidWall(ctx, proj)
                                end
                                isDead = true
                                break
                            end
                        end
                        if isDead then break end
                    end
                end
            end
        end

        if isDead then
            table.remove(ctx.projectiles, index)
        end
    end
end

return Projectiles
