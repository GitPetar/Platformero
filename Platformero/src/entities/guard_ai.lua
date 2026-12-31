-- =============================================================================
-- LANDING-PAD GUARD AI (src/entities/guard_ai.lua)
-- Friendly humanoid security guards posted near a planet's starting platform.
-- They use real GearedCreature stats (level ~ planetLevel + GUARD_LEVEL_BONUS)
-- with full randomized level-matched gear (weapon, armor, grapple, pack),
-- real Newtonian physics, weapon recoil, and fight off approaching enemies.
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local PlayerCombat = require("src.player.player_combat")
local AIPerception = require("src.entities.ai_perception")
local AIBrain = require("src.entities.ai_brain")
local AIController = require("src.entities.ai_controller")
local NNTrainer = require("src.ai.nn_trainer")

local GuardAI = {}

local function ensureGuardBrain(guard)
    if not guard.brain then
        guard.brain = AIBrain.new("guard")
    end
    return guard.brain
end

function GuardAI.damageGuard(ctx, guard, rawDmg, knockX, knockY, assets, pen, impactMass, opts)
    if not guard or guard.hp <= 0 then return 0 end
    local applied = guard:takeDamage(rawDmg, pen or Constants.PENETRATION_BASE, knockX, knockY, impactMass, opts)
    if applied > 0 and ctx and not (opts and opts.noPopup) then
        Effects.spawnText(ctx, guard.x, guard.y - guard.h - 10, string.format("-%d", math.max(1, math.floor(applied + 0.5))), { 0.45, 0.92, 1.0 })
    end
    if guard.hp <= 0 then
        PlayerCombat.clearContinuousBeam(guard)
        if ctx then
            Effects.spawnParticles(ctx, guard.x, guard.y - 24, { 0.35, 0.92, 1.0 }, 16, 180)
            if not (opts and opts.silent) then
                AssetLoader.playSound(assets, "death")
            end
        end
    end
    return applied
end

local function fireGuardWeapon(ctx, guard, aimAngle, assets)
    local wpn = guard.weapon
    if not wpn then return false end
    return PlayerCombat.fireWeaponForCreature(ctx, guard, wpn, aimAngle, assets, {
        fromPlayer = true,
        fromGuard = true,
    })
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
            if guard._isPostRegenerating and ctx and math.random() < dt * 4.0 then
                Effects.spawnParticles(ctx, guard.x + (math.random() - 0.5) * 16, guard.y - 24, { 0.35, 1.0, 0.55 }, 1, 35)
            end

            local brain = ensureGuardBrain(guard)
            local target, hasLOS, dx, dy, dist = brain:updatePerception(guard, ctx, nil, dt)
            local contact
            if NNTrainer.campaignEnabled and NNTrainer.campaignWeights then
                local nnCmd
                nnCmd, contact = NNTrainer.resolveCampaignStep(ctx, guard, nil, target, hasLOS, dx, dy, dist, dt)
                guard.cmd = nnCmd
                if guard.weapon and guard.weapon.continuous then
                    guard.windupTimer = 0
                    if nnCmd.fire then
                        PlayerCombat.updateContinuousBeam(ctx, nil, guard, guard.weapon, dt, guard.aimAngle, assets, nil)
                    else
                        PlayerCombat.clearContinuousBeam(guard)
                    end
                else
                    PlayerCombat.clearContinuousBeam(guard)
                    local fireRate = (guard.weapon and guard.weapon.rate) or Constants.TARGET_HIT_INTERVAL
                    AIController.updateWeaponWindup(guard, nnCmd.fire, dt, fireRate, function()
                        return fireGuardWeapon(ctx, guard, guard.aimAngle, assets)
                    end)
                end
            else
            local goal = brain:decide(guard, ctx.world)
            local G = AIBrain.GOALS
            local postX = (guard.leashPost and guard.leashPost.x) or guard.postX or guard.x
            local leashRange = (guard.leashPost and guard.leashPost.range) or Constants.GUARD_LEASH_RANGE
            local distFromPost = WorldGrid.shortestHorizontalDistance(guard.x, postX, ctx.world)
            local cmd = AIController.newCommand()
            cmd.sepVx = AIBrain.computeAllySeparationX(guard, guards, ctx.world)

            -- Priority 1: keep allies alive -> intercept any threat endangering an ally
            local ally, allyHpRatio, _, allyThreat, allyThreatDist = AIController.findEndangeredAlly(guard, ctx, ctx.world)
            local protectingAlly = (ally ~= nil and allyThreat ~= nil
                and (allyThreatDist < Constants.GUARD_ALLY_PROTECT_RANGE or allyHpRatio < 0.85))
            if protectingAlly then
                target = allyThreat
                dx = WorldGrid.shortestHorizontalDistance(target.x, guard.x, ctx.world)
                dy = (target.y - (target.h or 52) * 0.5) - (guard.y - (guard.h or 52) * 0.5)
                dist = math.sqrt(dx * dx + dy * dy)
                hasLOS = AIPerception.hasLineOfSight(ctx.world, guard.x, guard.y - (guard.h or 52) * 0.5, target.x, target.y - (target.h or 52) * 0.5)
            end
            local selfHpRatio = (guard.hp or 0) / math.max(1, guard.maxHP or 1)
            local selfPreserve = (not protectingAlly) and (selfHpRatio <= Constants.GUARD_SELF_PRESERVE_HP_RATIO)

            if (goal == G.ENGAGE or goal == G.REPOSITION_FOR_LOS or goal == G.RECHARGE_COVER or protectingAlly) and target then
                guard.facing = dx >= 0 and 1 or -1
                guard.aimAngle = AIController.solveWeaponAim(guard, target, guard.x, guard.y + AIController.shoulderOffsetY(guard), dx, dy, ctx.world)
                cmd.aimAngle = guard.aimAngle

                local gMuzzleY = guard.y + AIController.shoulderOffsetY(guard)
                local unsafeExplosive = AIController.isWeaponUnsafeClose(guard, dist, ctx.world, guard.x, gMuzzleY, guard.aimAngle)
                local absDx = math.abs(dx)
                if protectingAlly and not unsafeExplosive then
                    -- Step between endangered ally and its attacker
                    local midX = WorldGrid.wrapPixelX(ally.x + WorldGrid.shortestHorizontalDistance(target.x, ally.x, ctx.world) * 0.45, ctx.world)
                    local toMid = WorldGrid.shortestHorizontalDistance(midX, guard.x, ctx.world)
                    if math.abs(toMid) > 20 then
                        local wantDir = toMid > 0 and 1 or -1
                        if math.abs(distFromPost + wantDir * 24) <= leashRange then
                            cmd.moveDir = wantDir
                        end
                    end
                elseif goal == G.RECHARGE_COVER or selfPreserve then
                    if math.abs(distFromPost - guard.facing * 24) <= leashRange then
                        cmd.moveDir = -guard.facing
                    end
                    cmd.speedScale = 0.85
                elseif unsafeExplosive and goal == G.ENGAGE then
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
                cmd.fire = (not unsafeExplosive) and ((goal == G.ENGAGE or protectingAlly) and hasLOS)
            elseif goal == G.INVESTIGATE_LAST_SEEN and brain.lastSeenX ~= nil then
                local invDx = WorldGrid.shortestHorizontalDistance(brain.lastSeenX, guard.x, ctx.world)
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

            AIController.updateStuckRecovery(guard, brain, cmd, dt, ctx.world)
            cmd.crouch = cmd.crouch or AIController.shouldCrouch(guard, ctx, cmd, cmd.fire)
            contact = AIController.executeGround(ctx.world, guard, cmd, dt, 1.0, Constants.CREATURE_GROUND_ACCEL)
            if guard.weapon and guard.weapon.continuous then
                guard.windupTimer = 0
                if cmd.fire then
                    PlayerCombat.updateContinuousBeam(ctx, nil, guard, guard.weapon, dt, guard.aimAngle, assets, nil)
                else
                    PlayerCombat.clearContinuousBeam(guard)
                end
            else
                PlayerCombat.clearContinuousBeam(guard)
                local fireRate = (guard.weapon and guard.weapon.rate) or Constants.TARGET_HIT_INTERVAL
                AIController.updateWeaponWindup(guard, cmd.fire, dt, fireRate, function()
                    return fireGuardWeapon(ctx, guard, guard.aimAngle, assets)
                end)
            end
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
