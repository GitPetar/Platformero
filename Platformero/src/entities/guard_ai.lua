-- =============================================================================
-- LANDING-PAD GUARD AI (src/entities/guard_ai.lua)
-- Friendly humanoid security guards posted near a planet's starting platform.
-- They use real GearedCreature stats (level ~ planetLevel + GUARD_LEVEL_BONUS)
-- with full randomized level-matched gear (weapon, armor, grapple, pack),
-- real Newtonian physics, weapon recoil, and fight off approaching enemies.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local Formulas = require("src.config.formulas")
local CreatureMod = require("src.entities.creature")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local PlayerCombat = require("src.player.player_combat")
local AIPerception = require("src.entities.ai_perception")
local AIBrain = require("src.entities.ai_brain")
local AIController = require("src.entities.ai_controller")
local NNEngine = require("src.ai.nn_engine")
local NNTrainer = require("src.ai.nn_trainer")

local GuardAI = {}

local function ensureGuardBrain(guard)
    if not guard.brain then
        guard.brain = AIBrain.new("guard")
    end
    return guard.brain
end

function GuardAI.damageGuard(ctx, guard, rawDmg, knockX, knockY, assets, pen, impactMass)
    if not guard or guard.hp <= 0 then return 0 end
    local applied = guard:takeDamage(rawDmg, pen or Constants.PENETRATION_BASE, knockX, knockY, impactMass)
    if applied > 0 and ctx then
        Effects.spawnText(ctx, guard.x, guard.y - guard.h - 10, string.format("-%d", math.max(1, math.floor(applied + 0.5))), { 0.45, 0.92, 1.0 })
    end
    if guard.hp <= 0 and ctx then
        Effects.spawnParticles(ctx, guard.x, guard.y - 24, { 0.35, 0.92, 1.0 }, 16, 180)
        AssetLoader.playSound(assets, "death")
    end
    return applied
end

local function fireGuardWeapon(ctx, guard, aimAngle, assets)
    local wpn = guard.weapon
    if not wpn then return end
    if not guard:spendEnergy(wpn.energy or Constants.WEAPON_CHARGE_PER_SEC, 0) then
        return
    end

    local isLaser = (wpn.sub == "laser")
    local projMass = wpn.projMass or (isLaser and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
    local shotDmg = wpn.energyPerShot or (wpn.energy * Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
    local totalShotKE = shotDmg / Constants.DAMAGE_PER_JOULE
    local braceImpulse = PlayerCombat.computeGroundBraceImpulse(guard)
    local launchSpeed, recoilJx, recoilJy = Formulas.solveShotRecoilAndSpeed(
        totalShotKE, projMass, Physics.getMass(guard), aimAngle, guard.onGround, braceImpulse
    )
    local dirX, dirY = math.cos(aimAngle), math.sin(aimAngle)
    local muzzleX = WorldGrid.wrapPixelX(guard.x + dirX * 22)
    local muzzleY = guard.y + AIController.shoulderOffsetY(guard) + dirY * 18

    local finalShotDmg, isCrit, critMult = CreatureMod.Creature.rollCrit(shotDmg, guard.critRating)

    ctx.projectiles[#ctx.projectiles + 1] = {
        x = muzzleX,
        y = muzzleY,
        vx = (guard.vx or 0) * Constants.PROJECTILE_INHERIT_VELOCITY + dirX * launchSpeed,
        vy = (guard.vy or 0) * Constants.PROJECTILE_INHERIT_VELOCITY + dirY * launchSpeed,
        launchSpeed = launchSpeed,
        fromPlayer = true,
        fromGuard = true,
        owner = guard,
        faction = Factions.get(guard),
        projectileType = isLaser and "energy" or "ballistic",
        kineticSpeedDamage = true,
        dmg = finalShotDmg,
        pen = guard.penetration or (Constants.PENETRATION_BASE + (wpn.penetration or 0)),
        projMass = projMass,
        elem = wpn.element or (isLaser and "energy" or "kinetic"),
        color = isLaser and { 0.35, 0.96, 1.0 } or { 0.95, 0.88, 0.45 },
        grav = isLaser and 0 or Constants.GRAVITY,
        drag = isLaser and Constants.LASER_DRAG_COEFF or Constants.BALLISTIC_DRAG_COEFF,
        linearDrag = 0,
        minSpeed = Constants.PROJECTILE_MIN_SPEED,
        life = Constants.PROJECTILE_MAX_LIFE,
        r = isLaser and 3.5 or 4.0,
        isCrit = isCrit,
        critMult = critMult,
    }

    PlayerCombat.applyWeaponRecoil(ctx, guard, aimAngle, nil, recoilJx, recoilJy)

    AssetLoader.playSound(assets, isLaser and "laser" or "shoot")
    return true
end

function GuardAI.updateAll(ctx, dt, assets)
    local guards = ctx and ctx.guards
    if not guards or #guards == 0 then return end

    for i = #guards, 1, -1 do
        local guard = guards[i]
        if (guard.hp or 0) <= 0 then
            table.remove(guards, i)
        else
            guard.animTime = (guard.animTime or 0) + dt
            guard:tickTimers(dt)

            local brain = ensureGuardBrain(guard)
            local target, hasLOS, dx, dy, dist = brain:updatePerception(guard, ctx, nil, dt)
            local contact
            if NNTrainer.campaignEnabled and NNTrainer.campaignWeights then
                if not guard.nnBrain or guard.nnBrain.weights ~= NNTrainer.campaignWeights then
                    guard.nnBrain = NNEngine.newBrain(NNTrainer.campaignWeights)
                    NNEngine.resetBrain(guard.nnBrain)
                end
                local nnTarget, nnHasLOS, nnDx, nnDy, nnDist = target, hasLOS, dx, dy, dist
                if not nnTarget and ctx.enemies then
                    for ei = 1, #ctx.enemies do
                        local en = ctx.enemies[ei]
                        if en and (en.hp or 0) > 0 and Factions.isHostile(guard, en) then
                            local eDx = WorldGrid.shortestHorizontalDistance(en.x, guard.x, ctx.world)
                            local eDy = (en.y - (en.h or 52) * 0.5) - (guard.y - (guard.h or 52) * 0.5)
                            if math.abs(eDx) <= Constants.NN_SIGHT_HALF_W and math.abs(eDy) <= Constants.NN_SIGHT_HALF_H then
                                nnTarget = en
                                nnDx, nnDy = eDx, eDy
                                nnDist = math.sqrt(eDx * eDx + eDy * eDy)
                                nnHasLOS = AIPerception.hasLineOfSight(ctx.world, guard.x, guard.y - (guard.h or 52) * 0.5, en.x, en.y - (en.h or 52) * 0.5)
                                break
                            end
                        end
                    end
                end
                local nnCmd
                nnCmd, contact = NNTrainer.stepActorWithNN(ctx.world, guard, ctx, nnTarget, nnHasLOS, nnDx, nnDy, nnDist, guard.nnBrain, dt, { skipTimers = true, skipDamage = true })
                guard.cmd = nnCmd
                local fireRate = (guard.weapon and guard.weapon.rate) or Constants.TARGET_HIT_INTERVAL
                AIController.updateWeaponWindup(guard, nnCmd.fire, dt, fireRate, function()
                    return fireGuardWeapon(ctx, guard, guard.aimAngle, assets)
                end)
            else
            local goal = brain:decide(guard)
            local G = AIBrain.GOALS
            local postX = (guard.leashPost and guard.leashPost.x) or guard.postX or guard.x
            local leashRange = (guard.leashPost and guard.leashPost.range) or Constants.GUARD_LEASH_RANGE
            local distFromPost = WorldGrid.shortestHorizontalDistance(guard.x, postX)
            local cmd = AIController.newCommand()
            cmd.sepVx = AIBrain.computeAllySeparationX(guard, guards)

            if (goal == G.ENGAGE or goal == G.REPOSITION_FOR_LOS or goal == G.RECHARGE_COVER) and target then
                guard.facing = dx >= 0 and 1 or -1
                local wpn = guard.weapon
                local isLaser = wpn and (wpn.sub == "laser" or wpn.projectileType == "energy")
                local projMass = (wpn and wpn.projMass) or (isLaser and Constants.LASER_MASS or Constants.BALLISTIC_MASS)
                local shotDmg = wpn and (wpn.energyPerShot or ((wpn.energy or Constants.WEAPON_CHARGE_PER_SEC) * Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)) or 20
                local launchSpeed = Physics.projectileSpeedFromEnergy(shotDmg, projMass)
                local projGrav = isLaser and 0 or Constants.GRAVITY
                guard.aimAngle = AIPerception.solveAimAngle(guard.x, guard.y + AIController.shoulderOffsetY(guard), target, launchSpeed, projGrav)
                cmd.aimAngle = guard.aimAngle

                local absDx = math.abs(dx)
                if goal == G.RECHARGE_COVER then
                    if math.abs(distFromPost - guard.facing * 24) <= leashRange then
                        cmd.moveDir = -guard.facing
                    end
                    cmd.speedScale = 0.85
                elseif goal == G.REPOSITION_FOR_LOS then
                    if math.abs(distFromPost + guard.facing * 24) <= leashRange then
                        cmd.moveDir = guard.facing
                    end
                else
                    if absDx > Constants.GUARD_PREFERRED_RANGE and math.abs(distFromPost + guard.facing * 24) <= leashRange then
                        cmd.moveDir = guard.facing
                    elseif absDx < Constants.GUARD_PREFERRED_RANGE * 0.55 and math.abs(distFromPost - guard.facing * 24) <= leashRange then
                        cmd.moveDir = -guard.facing
                    end
                end

                local navActive, navKind = false, nil
                if goal == G.ENGAGE or goal == G.REPOSITION_FOR_LOS then
                    navActive, navKind = AIController.followNavPath(ctx.world, guard, brain, target.x, target.y, dt, cmd)
                    if navActive and cmd.moveDir ~= 0 and math.abs(distFromPost + cmd.moveDir * 24) > leashRange then
                        cmd.moveDir = 0
                        navActive = false
                    end
                end
                local terrain = AIPerception.senseGroundTerrain(ctx.world, guard, cmd.moveDir)
                local allowCliff = terrain.gapJumpable or (navActive and (navKind == "jump" or navKind == "drop" or navKind == "grapple"))
                if terrain.hazardAhead or (terrain.cliffAhead and not allowCliff) then
                    cmd.moveDir = 0
                elseif terrain.cliffAhead and terrain.gapJumpable then
                    cmd.jump = true
                elseif terrain.crouchUnder then
                    cmd.crouch = true
                elseif terrain.wallAhead and terrain.wallClearable then
                    cmd.jump = true
                end
                if terrain.onCatwalk and dy > 42 then
                    cmd.dropThrough = true
                end
                if dy < -96 or (terrain.wallAhead and not terrain.wallClearable) then
                    cmd.wantClimb = true
                    cmd.climbTargetX = target.x
                    cmd.climbTargetY = target.y - (target.h or 32)
                end
                cmd.fire = (goal == G.ENGAGE and hasLOS)
            elseif goal == G.INVESTIGATE_LAST_SEEN and brain.lastSeenX ~= nil then
                local invDx = WorldGrid.shortestHorizontalDistance(brain.lastSeenX, guard.x)
                local invDir = invDx >= 0 and 1 or -1
                if math.abs(distFromPost + invDir * 24) <= leashRange then
                    cmd.moveDir = invDir
                end
                cmd.speedScale = 0.75
                local terrain = AIPerception.senseGroundTerrain(ctx.world, guard, cmd.moveDir)
                if terrain.hazardAhead or terrain.cliffAhead then
                    cmd.moveDir = 0
                elseif terrain.wallAhead and terrain.wallClearable then
                    cmd.jump = true
                end
                guard.facing = invDir
                guard.aimAngle = invDir == 1 and 0 or math.pi
            else
                -- HOLD_POST / PATROL: return cleanly to post
                if math.abs(distFromPost) > 18 then
                    local backDir = distFromPost > 0 and -1 or 1
                    local terrain = AIPerception.senseGroundTerrain(ctx.world, guard, backDir)
                    if terrain.wallAhead and terrain.wallClearable then
                        cmd.jump = true
                    end
                    guard.facing = backDir
                    guard.aimAngle = backDir == 1 and 0 or math.pi
                    if not terrain.hazardAhead and not terrain.cliffAhead then
                        cmd.moveDir = backDir
                        cmd.speedScale = 0.8
                    end
                    local postY = (guard.leashPost and guard.leashPost.y) or guard.postY or guard.y
                    if (guard.y - postY) > 72 then
                        cmd.wantClimb = true
                        cmd.climbTargetX = postX
                        cmd.climbTargetY = postY - 40
                    end
                else
                    guard.facing = guard.postFacing or 1
                    guard.aimAngle = guard.facing == 1 and 0 or math.pi
                end
            end

            AIController.updateStuckRecovery(guard, brain, cmd, dt)
            cmd.crouch = cmd.crouch or AIController.shouldCrouch(guard, ctx, cmd, cmd.fire)
            contact = AIController.executeGround(ctx.world, guard, cmd, dt, 1.0, Constants.CREATURE_GROUND_ACCEL)
            local fireRate = (guard.weapon and guard.weapon.rate) or Constants.TARGET_HIT_INTERVAL
            AIController.updateWeaponWindup(guard, cmd.fire, dt, fireRate, function()
                return fireGuardWeapon(ctx, guard, guard.aimAngle, assets)
            end)
            end
            -- Universal creature physics symmetry: Guards take identical fall, wall, ceiling & hazard damage.
            local guardMass = Physics.getMass(guard)
            local guardCushion = guard:getCollisionCushionSpeed()
            if guard.hp > 0 and contact.hitWall and math.abs(contact.impactVx) > 0 then
                local rawWall = Physics.computeImpactDamage(guardMass, Constants.TILE_WALL_MASS, contact.impactVx, guardCushion, contact.wallRestitution)
                local wallDmg = guard:takeCollisionDamage(rawWall)
                if wallDmg > 0 then
                    Effects.spawnText(ctx, guard.x, guard.y - guard.h - 14, "WALL -" .. math.floor(wallDmg + 0.5), { 1.0, 0.78, 0.25 })
                end
            end
            if guard.hp > 0 and contact.impactVy > 0 then
                local rawFall = Physics.computeImpactDamage(guardMass, Constants.TILE_WALL_MASS, contact.impactVy, guardCushion, contact.floorRestitution)
                local fallDmg = guard:takeCollisionDamage(rawFall)
                if fallDmg > 0 then
                    Effects.spawnText(ctx, guard.x, guard.y - guard.h - 14, "FALL -" .. math.floor(fallDmg + 0.5), { 1.0, 0.78, 0.25 })
                end
            end
            if guard.hp > 0 and contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
                local rawCeil = Physics.computeImpactDamage(guardMass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
                local ceilDmg = guard:takeCollisionDamage(rawCeil)
                if ceilDmg > 0 then
                    Effects.spawnText(ctx, guard.x, guard.y - guard.h - 14, "CEIL -" .. math.floor(ceilDmg + 0.5), { 1.0, 0.78, 0.25 })
                end
            end
            if guard.hp > 0 and contact.touchedHazard then
                local hazardDmg = guard:applyHazardContact(ctx.world, contact)
                if hazardDmg > 0 then
                    Effects.spawnParticles(ctx, guard.x, guard.y - guard.h * 0.5, { 1.0, 0.28, 0.25 }, 8, 160)
                    Effects.spawnText(ctx, guard.x, guard.y - guard.h - 14, "HAZARD -" .. math.floor(hazardDmg + 0.5), { 1.0, 0.35, 0.25 })
                end
            end
            if guard.hp > 0 and contact.hitWall and guard.onGround and target and not guard.crouching then
                guard.vy = -(guard.jumpVel or Constants.JUMP_SPEED_BASE)
                guard.onGround = false
            end
        end
    end
end

return GuardAI
