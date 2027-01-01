-- =============================================================================
-- CREATURE AI & COMBAT (UNIFIED OOP CREATURE COMBAT & 8-WEAPON PARITY)
-- Delegates energy regeneration, energy spending, mitigation, crits, inelastic
-- damage/knockback, and collision damage directly to Creature methods.
-- Multi-pellet enemy volleys divide total shotEnergy across pellets so spread
-- patterns never silently multiply enemy DPS.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local Formulas = require("src.config.formulas")
local AssetLoader = require("src.assets.asset_loader")
local LootBudget = require("src.items.loot_budget")
local WorldGrid = require("src.world.world_grid")
local Physics = require("src.world.physics")
local Effects = require("src.entities.effects")
local Explosions = require("src.entities.explosions")
local CreatureMod = require("src.entities.creature")
local PlayerStats = require("src.player.player_stats")
local PlayerCombat = require("src.player.player_combat")
local AIPerception = require("src.entities.ai_perception")
local AIBrain = require("src.entities.ai_brain")
local AIController = require("src.entities.ai_controller")
local NNTrainer = require("src.ai.nn_trainer")

local Creature = CreatureMod.Creature

local CreatureAI = {}

local function elementalPopupColor(element)
    if element == "plasma" then
        return { 1.0, 0.55, 0.25 }
    elseif element == "cryo" then
        return { 0.35, 0.88, 1.0 }
    elseif element == "volt" then
        return { 0.98, 0.95, 0.28 }
    end
    return { 1, 0.95, 0.8 }
end

local function findPlayerEntry(ctx, playerId, fallbackPlayer, fallbackState)
    if ctx and ctx.players then
        for i = 1, #ctx.players do
            local entry = ctx.players[i]
            if entry and entry.player and playerId and entry.player.playerId == playerId then
                return entry
            end
        end
    end
    if fallbackPlayer and fallbackState then
        return { player = fallbackPlayer, state = fallbackState }
    end
    return nil
end

local function detonateBomberProbe(ctx, gameState, player, enemy, assets, killer)
    if not enemy or enemy._detonated then return end
    enemy._detonated = true
    enemy.hp = 0
    enemy.detonateTimer = nil
    enemy.activeBeam = nil
    local payload = (enemy.shotEnergy or enemy.dmg or Constants.WEAPON_RAW_DPS_BASE) * Constants.BOMBER_PROBE_BLAST_MULT
    local creditOwner = (type(killer) == "table" and killer)
        or (type(enemy.lastDamager) == "table" and enemy.lastDamager)
        or enemy
    Explosions.detonate(ctx, gameState, player, {
        x = enemy.x,
        y = enemy.y - (enemy.h or 24) * 0.5,
        totalDamageEnergy = payload,
        pen = enemy.penetration or Constants.PENETRATION_BASE,
        radius = Constants.BOMBER_PROBE_BLAST_RADIUS,
        blastRadiusScale = 1.0,
        owner = creditOwner,
        sourceEntity = enemy,
        damageAll = true,
        elem = "plasma",
        color = { 1.0, 0.36, 0.16 },
    }, assets)
end

local function handleEnemyDeath(ctx, gameState, player, enemy, assets, killer)
    PlayerCombat.clearContinuousBeam(enemy)
    if enemy.isTargetDummy then
        if enemy._targetSpec then
            ctx.respawnQueue = ctx.respawnQueue or {}
            ctx.respawnQueue[#ctx.respawnQueue + 1] = {
                targetSpec = enemy._targetSpec,
                timer = Constants.TEST_ARENA_TARGET_RESPAWN_SECONDS,
                respawnCount = 0,
            }
        end
        Effects.spawnText(ctx, enemy.x, enemy.y - (enemy.h or 48) - 18, "TARGET DESTROYED!", { 1.0, 0.86, 0.32 })
        Effects.spawnParticles(ctx, enemy.x, enemy.y - (enemy.h or 48) * 0.5, { 1.0, 0.82, 0.34 }, 14, 190)
        AssetLoader.playSound(assets, "target_hit", 1.1)
        return
    end
    if (enemy.aiBehavior == "flying_bomber" or enemy.kind == "bomber_probe") and not enemy._detonated then
        detonateBomberProbe(ctx, gameState, player, enemy, assets, killer)
    end
    local threat = (ctx.world and ctx.world.node and ctx.world.node.threat) or 1
    local payout = LootBudget.settleKill(enemy, threat)

    -- Spawn physical drops (gear/stims/fuel) — currency (Pixels) is virtual!
    for idx, entry in ipairs(payout.drops) do
        local offsetX = (#payout.drops > 1) and ((idx - 1.5) * 28) or 0
        Effects.spawnLootDrop(ctx, enemy.x + offsetX, enemy.y, entry.payload)
    end

    -- Queue persistent MMO zone & Tutorial Playground respawn for non-Omega enemies with spawn metadata
    if ctx and ctx.world and not ctx.world.isHub and not enemy.isOmega
        and (enemy._spawnMarker or enemy._bossSpawn) then
        ctx.respawnQueue = ctx.respawnQueue or {}
        local respawnTimer = ctx.world.isTestArena and Constants.TEST_ARENA_RESPAWN_SECONDS
            or (enemy.isBoss and (Constants.ZONE_CREATURE_RESPAWN_SECONDS * 3) or Constants.ZONE_CREATURE_RESPAWN_SECONDS)
        ctx.respawnQueue[#ctx.respawnQueue + 1] = {
            marker = enemy._spawnMarker,
            bossSpawn = enemy._bossSpawn,
            timer = respawnTimer,
            respawnCount = 0,
        }
    end

    -- Determine whether a player/party killed or tagged the enemy vs a non-player kill (guard/env/NPC)
    local taggerEntry = enemy.tagPlayerId and findPlayerEntry(ctx, enemy.tagPlayerId, player, gameState) or nil
    if not taggerEntry and killer and type(killer) == "table" and killer.isPlayer then
        taggerEntry = findPlayerEntry(ctx, killer.playerId, killer, gameState)
    end
    local nonPlayerKill = (taggerEntry == nil)
        and ((killer ~= nil and not (type(killer) == "table" and killer.isPlayer))
            or (enemy.lastDamager ~= nil and not (type(enemy.lastDamager) == "table" and enemy.lastDamager.isPlayer)))

    local totalXP = payout.xp or enemy.xp or 20
    local totalPixels = payout.pixelsNow or 0

    if nonPlayerKill then
        -- Non-player kill (guard, environment, NPC): drop a physical XP orb!
        Effects.spawnLootDrop(ctx, enemy.x, enemy.y, { kind = "xp_orb", amount = totalXP })
    else
        -- Player / Party kill: WoW-style virtual XP & virtual Pixel split
        local eligible = {}
        local tagPlayer = taggerEntry and taggerEntry.player or player
        local tagState = taggerEntry and taggerEntry.state or gameState
        local partyId = enemy.tagPartyId or (tagPlayer and tagPlayer.partyId)

        if ctx and ctx.players and #ctx.players > 0 then
            for i = 1, #ctx.players do
                local e = ctx.players[i]
                local p = e and e.player
                if p and e.state and (p.hp or 0) > 0 then
                    local isTagger = (tagPlayer and p == tagPlayer)
                    local inParty = (partyId ~= nil and p.partyId == partyId)
                    if isTagger then
                        eligible[#eligible + 1] = e
                    elseif inParty then
                        local dx = WorldGrid.shortestHorizontalDistance(p.x, enemy.x, ctx.world)
                        local dy = p.y - enemy.y
                        if dx * dx + dy * dy <= Constants.PARTY_XP_SHARE_RANGE * Constants.PARTY_XP_SHARE_RANGE then
                            eligible[#eligible + 1] = e
                        end
                    end
                end
            end
        end
        if #eligible == 0 and tagPlayer and tagState then
            eligible[1] = { player = tagPlayer, state = tagState }
        end

        local n = #eligible
        if n > 0 then
            local xpShare = math.max(1, math.ceil(totalXP / n))
            local pxShare = math.floor(totalPixels / n)
            local pxRemainder = totalPixels - pxShare * n
            for i = 1, n do
                local e = eligible[i]
                PlayerStats.grantExperience(e.state, e.player, xpShare, ctx, assets)
                local gainPx = pxShare + ((i == 1) and pxRemainder or 0)
                if gainPx > 0 then
                    e.state.pixels = (e.state.pixels or 0) + gainPx
                    Effects.spawnText(ctx, e.player.x, e.player.y - 54, "+" .. gainPx .. " px", { 0.42, 0.96, 0.56 })
                end
            end
        end

        if enemy.isOmega and tagState then
            tagState.victory = true
            tagState.bossDefeated = true
            if ctx.onToast then ctx.onToast("VICTORY! THE SOVEREIGN ARCHITECT DEFEATED!") end
            if ctx.onAutoSave then ctx.onAutoSave() end
        elseif enemy.isBoss then
            if ctx.onToast then ctx.onToast("Vault Guardian defeated! Boss Cache unlocked.") end
        end
    end

    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.55, 0.22 }, enemy.isBoss and 30 or 14, enemy.isBoss and 280 or 190)
    Effects.spawnSpriteFx(ctx, "fxExplode", enemy.x, enemy.y - enemy.h * 0.5, enemy.isBoss and 0.52 or 0.36, enemy.isBoss and 2.6 or 1.55)
    if ctx.onShake then ctx.onShake(enemy.isBoss and 8.5 or 3.5, enemy.isBoss and 0.24 or 0.10) end
    AssetLoader.playSound(assets, "explosion")
end

-- Routes enemy damage + inelastic knockback through Creature:takeDamage().
function CreatureAI.damageCreature(ctx, gameState, player, enemy, damage, knockX, knockY, element, assets, penetration, projMass, isCrit, attacker, opts)
    local finalDamage = enemy:takeDamage(damage, penetration, knockX, knockY, projMass, opts)
    if finalDamage <= 0 then return 0 end

    if attacker ~= nil then
        enemy.lastDamager = attacker
        if type(attacker) == "table" and attacker.isPlayer then
            enemy.tagPlayerId = enemy.tagPlayerId or attacker.playerId or "local"
            enemy.tagPartyId = enemy.tagPartyId or attacker.partyId
        end
    end

    if enemy.isTargetDummy then
        enemy._dpsHits = enemy._dpsHits or {}
        enemy._dpsHits[#enemy._dpsHits + 1] = { t = enemy._dpsClock or 0, dmg = finalDamage }
        enemy._idleRepairTimer = 0
        enemy._hitWobble = 0.25
        if not (opts and opts.noPopup) then
            enemy._lastHitDmg = math.max(1, math.floor(finalDamage + 0.5))
        end
    end

    if not (opts and opts.noPopup) then
        local textColor = elementalPopupColor(element)
        local shown = math.floor(finalDamage + 0.5)
        local label = isCrit and (tostring(shown) .. " CRIT!") or tostring(shown)
        local labelColor = isCrit and { 1.0, 0.90, 0.22 } or textColor
        Effects.spawnText(ctx, enemy.x + (math.random() - 0.5) * 14, enemy.y - enemy.h - 4, label, labelColor)
        Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, labelColor, isCrit and 10 or 6, isCrit and 190 or 150)
    end
    if not (opts and opts.silent) then
        AssetLoader.playSound(assets, enemy.isTargetDummy and "target_hit" or "hit")
    end

    if enemy.hp <= 0 then
        handleEnemyDeath(ctx, gameState, player, enemy, assets, attacker)
    end
    return finalDamage
end

-- Routes enemy kinetic collision damage through Creature:takeCollisionDamage().
local function applyEnemyCollisionDamage(ctx, gameState, player, enemy, rawDamage, label, assets, incomingPenetration, attacker)
    local finalDamage = enemy:takeCollisionDamage(rawDamage, incomingPenetration)
    if finalDamage <= 0 then
        return 0
    end
    if attacker ~= nil then
        enemy.lastDamager = attacker
        if type(attacker) == "table" and attacker.isPlayer then
            enemy.tagPlayerId = enemy.tagPlayerId or attacker.playerId or "local"
            enemy.tagPartyId = enemy.tagPartyId or attacker.partyId
        end
    end
    Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.82, 0.32 }, 10, 180)
    Effects.spawnText(ctx, enemy.x, enemy.y - enemy.h - 18, label .. " -" .. math.floor(finalDamage + 0.5), { 1.0, 0.78, 0.25 })
    if ctx.onShake then ctx.onShake(4.2, 0.11) end
    AssetLoader.playSound(assets, "hit")

    if enemy.hp <= 0 then
        handleEnemyDeath(ctx, gameState, player, enemy, assets, attacker)
    end
    return finalDamage
end

-- Unified tile collision damage (Wall Slam, Fall/Ground Slam, Ceiling Slam).
local function handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)
    if enemy.hp <= 0 then return end
    local enemyMass = Physics.getMass(enemy)
    local cushionSpeed = enemy:getCollisionCushionSpeed()
    if contact.hitWall and math.abs(contact.impactVx) > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.impactVx, cushionSpeed, contact.wallRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "WALL SLAM!", assets, nil, "environment")
    end
    if enemy.hp > 0 and contact.impactVy > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.impactVy, cushionSpeed, contact.floorRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "FALL!", assets, nil, "environment")
    end
    if enemy.hp > 0 and contact.hitCeiling and (contact.ceilingImpactVy or 0) > 0 then
        local raw = Physics.computeImpactDamage(enemyMass, Constants.TILE_WALL_MASS, contact.ceilingImpactVy, 0, contact.ceilingRestitution)
        applyEnemyCollisionDamage(ctx, gameState, player, enemy, raw, "CEILING SLAM!", assets, nil, "environment")
    end
    -- Universal hazard damage: enemies take the exact same scaled hazard damage & repulsion as the Player.
    if enemy.hp > 0 and contact.touchedHazard then
        local hazardDamage = enemy:applyHazardContact(ctx.world, contact)
        if hazardDamage > 0 then
            enemy.lastDamager = "environment"
            Effects.spawnParticles(ctx, enemy.x, enemy.y - enemy.h * 0.5, { 1.0, 0.28, 0.25 }, 10, 175)
            Effects.spawnText(ctx, enemy.x, enemy.y - enemy.h - 18, "HAZARD -" .. math.floor(hazardDamage + 0.5), { 1.0, 0.35, 0.25 })
            AssetLoader.playSound(assets, "hit")
            if enemy.hp <= 0 then
                handleEnemyDeath(ctx, gameState, player, enemy, assets, "environment")
            end
        end
    end
end

-- Unified ranged attack firing for ALL enemies (Geared & Gearless).
-- Spends from enemy:spendEnergy(), divides total shotEnergy evenly across pellets
-- so multi-shot patterns never multiply DPS, and derives bullet physics from the
-- enemy's equipped weapon (or energy defaults for Gearless Drones).
local function fireEnemyVolley(ctx, enemy, muzzleX, muzzleY, aimAngle, pellets, spreadStep, colorOverride, isRing)
    if enemy.weapon ~= nil and not isRing then
        return PlayerCombat.fireWeaponForCreature(ctx, enemy, enemy.weapon, aimAngle, nil, {
            pellets = pellets,
            spread = spreadStep,
            colorOverride = colorOverride,
            fromPlayer = false,
        })
    end
    local count = math.max(1, pellets or 1)
    local energyCost = enemy.attackEnergyCost or 8
    if not enemy:spendEnergy(energyCost, 0) then
        return false
    end

    local world = ctx and ctx.world
    muzzleX = WorldGrid.wrapPixelX(muzzleX, world)
    local weapon = enemy.weapon
    local isEnergy = weapon and (weapon.projectileType == "energy" or weapon.sub == "laser") or (not enemy.hasGear)
    local baseProjMass = isEnergy and Constants.LASER_MASS or Constants.BALLISTIC_MASS
    local projMass = (weapon and weapon.projMass) or (baseProjMass * (enemy.batteryMult or 1.0))
    local worldGrav = (world and world.gravity) or Constants.GRAVITY
    local gravScale = (weapon and weapon.gravityScale ~= nil) and weapon.gravityScale or (isEnergy and 0.0 or 1.0)
    local projGrav = worldGrav * gravScale
    local projDrag = (weapon and weapon.drag) or (isEnergy and Constants.LASER_DRAG_COEFF or Constants.BALLISTIC_DRAG_COEFF)
    local projLinearDrag = 0

    local totalShotEnergy = enemy.shotEnergy or enemy.dmg or 16
    local projEnergy = totalShotEnergy / count
    local launchSpeed, recoilJx, recoilJy
    if isRing then
        -- Symmetric 360-degree ring volley cancels net recoil momentum to zero
        launchSpeed = Physics.projectileSpeedFromEnergy(projEnergy, projMass)
        recoilJx, recoilJy = 0, 0
    else
        local totalShotKE = totalShotEnergy / Constants.DAMAGE_PER_JOULE
        local enemyMass = Physics.getMass(enemy)
        local braceImpulse = enemy:computeGroundBraceImpulse()
        launchSpeed, recoilJx, recoilJy = Formulas.solveShotRecoilAndSpeed(
            totalShotKE, count * projMass, enemyMass, aimAngle, enemy.onGround and not enemy.flying, braceImpulse
        )
    end
    local inherit = Constants.PROJECTILE_INHERIT_VELOCITY
    local baseColor = colorOverride or (weapon and weapon.elemColor) or { 1.0, 0.35, 0.25 }

    for k = 1, count do
        local shotAngle
        if isRing then
            shotAngle = ((k - 1) / count) * math.pi * 2
        else
            shotAngle = aimAngle + (k - (count + 1) * 0.5) * (spreadStep or 0.16)
        end
        local shotDmg, isCrit, critMult = Creature.rollCrit(projEnergy, enemy.critRating)
        local vx = math.cos(shotAngle) * launchSpeed + (enemy.vx or 0) * inherit
        local vy = math.sin(shotAngle) * launchSpeed + (enemy.vy or 0) * inherit
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = muzzleX,
            y = muzzleY,
            vx = vx,
            vy = vy,
            launchSpeed = math.sqrt(vx * vx + vy * vy),
            fromPlayer = false,
            owner = enemy,
            faction = Factions.get(enemy),
            projectileType = isEnergy and "energy" or "ballistic",
            dmg = shotDmg,
            isCrit = isCrit,
            critMult = critMult,
            kineticSpeedDamage = true,
            pen = enemy.penetration or Constants.PENETRATION_BASE,
            projMass = projMass,
            elem = weapon and weapon.element or nil,
            pierce = (weapon and weapon.pierce) or false,
            hitIds = (weapon and weapon.pierce) and {} or nil,
            blast = (weapon and weapon.blast) or 0,
            grav = projGrav,
            drag = projDrag,
            linearDrag = projLinearDrag,
            minSpeed = Constants.PROJECTILE_MIN_SPEED,
            color = isCrit and { 1.0, 0.94, 0.30 } or baseColor,
            life = Constants.PROJECTILE_MAX_LIFE,
            r = isCrit and 6 or (enemy.isOmega and 7 or 4.5),
        }
    end
    if recoilJx ~= 0 or recoilJy ~= 0 then
        enemy:applyRecoilImpulse(recoilJx, recoilJy)
    end
    return true
end

local function solveEnemyAim(enemy, target, muzzleX, muzzleY, fallbackDx, fallbackDy, world)
    return AIController.solveWeaponAim(enemy, target, muzzleX, muzzleY, fallbackDx, fallbackDy, world)
end

local function tickBomberFuse(ctx, gameState, player, enemy, target, hasLOS, dist, dt, assets, neuralArmFlag)
    if not enemy or (enemy.hp or 0) <= 0 or enemy._detonated then return false end
    local shouldArm = (enemy.detonateTimer ~= nil)
    if not shouldArm then
        if neuralArmFlag ~= nil then
            shouldArm = (neuralArmFlag == true)
        elseif target and (target.hp or 0) > 0 and hasLOS and dist <= Constants.BOMBER_PROBE_TRIGGER_DIST then
            local _, _, allyTooClose, enemiesInBlast = AIController.computeBomberDiveGoal(ctx.world, enemy, ctx, target)
            -- Hold voluntary fuse to flank past a nearby ally unless multi-kill or critically damaged
            if allyTooClose and enemiesInBlast < 2 and (enemy.hp or 0) >= (enemy.maxHP or 100) * 0.35 then
                return false
            end
            shouldArm = true
        end
    end
    if not shouldArm then return false end
    if enemy.detonateTimer == nil then
        enemy.detonateTimer = Constants.BOMBER_PROBE_FUSE
        Effects.spawnText(ctx, enemy.x, enemy.y - (enemy.h or 24) - 16, "ARMED!", { 1.0, 0.34, 0.16 })
        Effects.spawnParticles(ctx, enemy.x, enemy.y - (enemy.h or 24) * 0.5, { 1.0, 0.45, 0.16 }, 8, 120)
    end
    enemy.detonateTimer = enemy.detonateTimer - dt
    if enemy.detonateTimer <= 0 then
        detonateBomberProbe(ctx, gameState, player, enemy, assets, enemy)
        handleEnemyDeath(ctx, gameState, player, enemy, assets, enemy)
        return true
    end
    return false
end

local function updateFlyingEnemy(ctx, gameState, enemy, player, target, hasLOS, goal, dx, dy, dist, slowMult, dt, assets, sepVx)
    local isBomber = (enemy.aiBehavior == "flying_bomber" or enemy.kind == "bomber_probe")
    if NNTrainer.campaignEnabled and NNTrainer.hasCampaignPolicy() then
        local cmd, contact, nnTarget, nnHasLOS, _, _, nnDist = NNTrainer.resolveCampaignStep(ctx, enemy, player, target, hasLOS, dx, dy, dist, dt)
        handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)
        if isBomber then
            local neuralArm = enemy.nnComposite and (cmd.fire == true) or nil
            tickBomberFuse(ctx, gameState, player, enemy, nnTarget, nnHasLOS, nnDist, dt, assets, neuralArm)
            return
        end
        local fireRate = (enemy.baseShootCd and enemy.baseShootCd > 0) and enemy.baseShootCd or Constants.TARGET_HIT_INTERVAL
        AIController.updateWeaponWindup(enemy, cmd.fire, dt, fireRate, function()
            return fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 12, enemy.aimAngle, enemy.pellets or 1, 0.16, { 1.0, 0.35, 0.25 }, false)
        end)
        return
    end
    local G = AIBrain.GOALS
    local brain = enemy.brain
    enemy.maxFuel = enemy.maxFuel or Constants.FLY_FUEL_MAX
    if enemy.fuel == nil then enemy.fuel = enemy.maxFuel end
    if enemy.fuel <= enemy.maxFuel * Constants.FLY_FUEL_LAND_RATIO then
        enemy.refueling = true
    end

    if brain then
        brain.strafeTimer = (brain.strafeTimer or 0) - dt
        if brain.strafeTimer <= 0 then
            brain.strafeTimer = Constants.AI_FLY_STRAFE_INTERVAL
            brain.strafeDir = -((brain.strafeDir or 1))
        end
    end

    local bomberGoalX, bomberGoalY = nil, nil
    if isBomber and (goal == G.ENGAGE or goal == G.REPOSITION_FOR_LOS) and target then
        bomberGoalX, bomberGoalY = AIController.computeBomberDiveGoal(ctx.world, enemy, ctx, target)
    end
    local targetDirX = 0
    if bomberGoalX ~= nil then
        local bdx = WorldGrid.shortestHorizontalDistance(bomberGoalX, enemy.x, ctx.world)
        targetDirX = bdx >= 0 and 1 or -1
    elseif goal == G.RECHARGE_COVER and target then
        targetDirX = dx >= 0 and -1 or 1
    elseif goal == G.REPOSITION_FOR_LOS and target then
        targetDirX = dx >= 0 and 1 or -1
    elseif goal == G.ENGAGE and target then
        if dist > 210 then
            targetDirX = dx > 0 and 1 or -1
        elseif dist < 120 then
            targetDirX = dx > 0 and -1 or 1
        else
            targetDirX = (brain and brain.strafeDir or 1) * 0.55
        end
    elseif goal == G.INVESTIGATE_LAST_SEEN and brain and brain.lastSeenX ~= nil then
        local invDx = WorldGrid.shortestHorizontalDistance(brain.lastSeenX, enemy.x, ctx.world)
        targetDirX = invDx >= 0 and 1 or -1
    else
        enemy.aiTimer = (enemy.aiTimer or 0) - dt
        enemy.patrolDir = enemy.patrolDir or 1
        if enemy.aiTimer <= 0 then
            enemy.aiTimer = 2.6
            enemy.patrolDir = -enemy.patrolDir
        end
        targetDirX = enemy.patrolDir * 0.55
    end

    local avoidX, avoidY, blockedAhead, climbDirY = AIPerception.senseFlyingAvoidance(ctx.world, enemy, targetDirX)
    if blockedAhead and goal == G.PATROL then
        enemy.patrolDir = -(enemy.patrolDir or 1)
        targetDirX = enemy.patrolDir * 0.55
        blockedAhead = false
    end

    local horizScale = blockedAhead and 0.25 or 1.0
    local dodgeDirY = isBomber and 0 or AIController.senseFlyingThreatDodge(enemy, ctx)
    local refY = target and target.y or ((goal == G.INVESTIGATE_LAST_SEEN and brain and brain.lastSeenY) or enemy.baseY or enemy.y)
    local extraLift = (goal == G.RECHARGE_COVER) and -55 or 0
    local desiredY
    if bomberGoalY ~= nil then
        desiredY = bomberGoalY + avoidY * 50
    else
        desiredY = refY - 105 + extraLift + math.sin(enemy.animTime) * 22 + avoidY * 70
    end
    if goal == G.REPOSITION_FOR_LOS and target then
        local losY = AIPerception.findFlyingLOSAltitude(ctx.world, enemy, target)
        if losY then
            desiredY = losY
        end
    end
    local maxVy = Constants.CREATURE_FLY_MAX_VY
    local targetVy
    if dodgeDirY ~= 0 then
        targetVy = dodgeDirY * math.max(maxVy, Constants.AI_PROBE_DODGE_VEL)
    elseif blockedAhead and climbDirY ~= 0 then
        targetVy = climbDirY * maxVy
    else
        targetVy = math.max(-maxVy, math.min(maxVy, (desiredY - enemy.y) * Constants.CREATURE_FLY_Y_GAIN))
    end

    local cmd = AIController.newCommand()
    cmd.moveDir = targetDirX * horizScale + avoidX * 0.75
    cmd.speedScale = 1.0
    cmd.sepVx = sepVx or 0
    cmd.targetVy = targetVy
    cmd.refuelResumeRatio = (goal == G.PATROL) and 0.90 or Constants.FLY_FUEL_RESUME_RATIO

    local contact = AIController.executeFlying(ctx.world, enemy, cmd, dt, slowMult)
    handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)

    enemy.aimAngle = solveEnemyAim(enemy, target, enemy.x, enemy.y - 12, dx, dy, ctx.world)
    if isBomber then
        tickBomberFuse(ctx, gameState, player, enemy, target, hasLOS, dist, dt, assets)
        return
    end
    local wantFire = (goal == G.ENGAGE and target ~= nil and hasLOS and (dist <= Constants.NN_SIGHT_RADIUS or (brain and target == brain.lastAttacker)))
    local fireRate = (enemy.baseShootCd and enemy.baseShootCd > 0) and enemy.baseShootCd or Constants.TARGET_HIT_INTERVAL
    AIController.updateWeaponWindup(enemy, wantFire, dt, fireRate, function()
        local pellets = enemy.pellets or 1
        return fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 12, enemy.aimAngle, pellets, 0.16, { 1.0, 0.35, 0.25 }, false)
    end)
end

local function updateOmegaBoss(ctx, gameState, player, enemy, target, hasLOS, dx, dy, dist, slowMult, dt, assets)
    enemy.phase = enemy.hp < enemy.maxHP * 0.35 and 3 or (enemy.hp < enemy.maxHP * 0.70 and 2 or 1)
    if target then
        enemy.facing = dx >= 0 and 1 or -1
    end
    local motorRatio = enemy.motorMassRatio or ((enemy.baseMass or Constants.MASS_BASE) / Physics.getMass(enemy))
    local targetVx = (target and math.abs(dx) > 130 and enemy.facing or 0) * enemy.speed * (0.9 + enemy.phase * 0.12) * slowMult
    Physics.accelerateTowardsX(enemy, targetVx, Constants.CREATURE_GROUND_ACCEL * (enemy.groundAccelMult or 1.0) * motorRatio, dt)
    local contact = Physics.step(ctx.world, enemy, dt)
    handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)

    enemy.shootCd = enemy.shootCd - dt
    enemy.slamCd = (enemy.slamCd or 4) - dt
    enemy.aimAngle = solveEnemyAim(enemy, target, enemy.x, enemy.y - 56, dx, dy, ctx.world)

    if target and hasLOS and enemy.shootCd <= 0 and dist <= Constants.NN_SIGHT_RADIUS then
        local shotCount = enemy.phase == 1 and 3 or 5
        if fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 56, enemy.aimAngle, shotCount, 0.16, { 1.0, 0.25, 0.92 }, false) then
            enemy.shootCd = enemy.phase == 3 and 0.95 or (enemy.phase == 2 and 1.3 or 1.65)
            enemy.shootAnimTimer = 0.28
        else
            enemy.shootCd = 0.25
        end
    end

    if target and enemy.slamCd <= 0 and dist < 520 then
        if fireEnemyVolley(ctx, enemy, enemy.x, enemy.y - 52, 0, 12, 0, { 1.0, 0.65, 0.15 }, true) then
            enemy.slamCd = enemy.phase == 3 and 2.8 or 4.2
            if ctx.onShake then ctx.onShake(6.5, 0.18) end
            AssetLoader.playSound(assets, "explosion")
        else
            enemy.slamCd = 0.35
        end
    end
end

local function updateGroundEnemy(ctx, gameState, player, enemy, target, hasLOS, goal, dx, dy, dist, slowMult, dt, assets, sepVx)
    if NNTrainer.campaignEnabled and NNTrainer.hasCampaignPolicy() and not enemy.isOmega then
        local cmd, contact = NNTrainer.resolveCampaignStep(ctx, enemy, player, target, hasLOS, dx, dy, dist, dt)
        handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)
        if not (enemy.aiBehavior == "melee_leap" or enemy.kind == "stalker") then
            if enemy.weapon and enemy.weapon.continuous then
                if cmd.fire then
                    PlayerCombat.updateContinuousBeam(ctx, gameState, enemy, enemy.weapon, dt, enemy.aimAngle, assets, CreatureAI.damageCreature)
                else
                    PlayerCombat.clearContinuousBeam(enemy)
                end
            else
                PlayerCombat.clearContinuousBeam(enemy)
                local muzzleY = enemy.y + AIController.shoulderOffsetY(enemy)
                local fireRate = (enemy.weapon and enemy.weapon.rate) or ((enemy.baseShootCd and enemy.baseShootCd > 0) and enemy.baseShootCd or Constants.TARGET_HIT_INTERVAL)
                AIController.updateWeaponWindup(enemy, cmd.fire, dt, fireRate, function()
                    local color = enemy.isBoss and { 1.0, 0.72, 0.2 } or { 1.0, 0.3, 0.25 }
                    return fireEnemyVolley(ctx, enemy, enemy.x, muzzleY, enemy.aimAngle, enemy.pellets or (enemy.isBoss and 3 or 1), 0.18, color, false)
                end)
            end
        end
        return
    end
    local G = AIBrain.GOALS
    local brain = enemy.brain
    local cmd = AIController.newCommand()
    cmd.sepVx = sepVx or 0
    local behavior = enemy.aiBehavior or (enemy.kind == "stalker" and "melee_leap" or "ranged_kite")
    local canShoot = (enemy.aiBehavior == "ranged_kite" or enemy.aiBehavior == "boss_guardian") or ((enemy.baseShootCd or 0) > 0 and not enemy.flying)
    enemy.pounceCd = math.max(0, (enemy.pounceCd or 0) - dt)

    local groundMuzzleY = enemy.y + AIController.shoulderOffsetY(enemy)
    local preAim = target and solveEnemyAim(enemy, target, enemy.x, groundMuzzleY, dx, dy, ctx.world) or enemy.aimAngle
    local unsafeExplosive = (target ~= nil) and AIController.isWeaponUnsafeClose(enemy, dist, ctx.world, enemy.x, groundMuzzleY, preAim)
    if (goal == G.ENGAGE or goal == G.REPOSITION_FOR_LOS or goal == G.RECHARGE_COVER) and target then
        enemy.facing = dx >= 0 and 1 or -1
        if goal == G.RECHARGE_COVER then
            cmd.moveDir = -enemy.facing
            cmd.speedScale = 0.85
        elseif unsafeExplosive and goal == G.ENGAGE then
            cmd.moveDir = -enemy.facing
            cmd.speedScale = 0.85
        elseif goal == G.REPOSITION_FOR_LOS then
            cmd.moveDir = enemy.facing
        elseif (behavior == "ranged_kite" or behavior == "boss_guardian") and dist < 240 then
            cmd.moveDir = (dist < 120) and -enemy.facing or 0
            cmd.speedScale = 0.4
        else
            cmd.moveDir = enemy.facing
        end

        local navActive, navKind = false, nil
        if goal == G.ENGAGE or goal == G.REPOSITION_FOR_LOS then
            navActive, navKind = AIController.followNavPath(ctx.world, enemy, brain, target.x, target.y, dt, cmd)
        end
        local terrain = AIPerception.senseGroundTerrain(ctx.world, enemy, cmd.moveDir)
        local allowCliff = (behavior == "melee_leap") or terrain.gapJumpable or (navActive and (navKind == "jump" or navKind == "drop" or navKind == "grapple"))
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
        -- Stalker coiled ballistic pounce signature (readable windup -> Newtonian intercept leap)
        if behavior == "melee_leap" and goal == G.ENGAGE and enemy.onGround then
            if (enemy.pounceWindup or 0) > 0 then
                cmd.moveDir = 0
                enemy.pounceWindup = enemy.pounceWindup - dt
                if enemy.pounceWindup <= 0 then
                    enemy.pounceWindup = 0
                    enemy.pounceCd = Constants.AI_POUNCE_COOLDOWN
                    local jv = enemy.jumpVel or Constants.JUMP_SPEED_BASE
                    local effGrav = math.max(100, (ctx.world and ctx.world.gravity) or Constants.GRAVITY)
                    local tAir = math.max(0.25, (2 * jv) / effGrav)
                    local maxLeapVx = (enemy.speed or Constants.WALK_SPEED_BASE) * 1.45
                    local wantVx = math.max(-maxLeapVx, math.min(maxLeapVx, dx / tAir))
                    enemy.vx = wantVx
                    enemy.vy = -jv
                    enemy.onGround = false
                end
            elseif enemy.pounceCd <= 0 and dist >= Constants.AI_POUNCE_MIN_DIST and dist <= Constants.AI_POUNCE_MAX_DIST then
                enemy.pounceWindup = Constants.AI_POUNCE_WINDUP
                cmd.moveDir = 0
            elseif dy < -48 and math.abs(dx) < 160 then
                cmd.jump = true
            end
        elseif goal ~= G.RECHARGE_COVER and (dy < -48 and math.abs(dx) < 160) then
            cmd.jump = true
        end
        if dy < -96 or (terrain.wallAhead and not terrain.wallClearable) then
            cmd.wantClimb = true
            cmd.climbTargetX = target.x
            cmd.climbTargetY = target.y - (target.h or 32)
        end
        cmd.fire = (not unsafeExplosive) and (canShoot and goal == G.ENGAGE and hasLOS and (dist <= Constants.NN_SIGHT_RADIUS or (brain and target == brain.lastAttacker)))
    elseif goal == G.INVESTIGATE_LAST_SEEN and brain and brain.lastSeenX ~= nil then
        local invDx = WorldGrid.shortestHorizontalDistance(brain.lastSeenX, enemy.x, ctx.world)
        cmd.moveDir = invDx >= 0 and 1 or -1
        cmd.speedScale = 0.75
        enemy.facing = cmd.moveDir
        local navActive, navKind = false, nil
        if brain.lastSeenY ~= nil then
            navActive, navKind = AIController.followNavPath(ctx.world, enemy, brain, brain.lastSeenX, brain.lastSeenY, dt, cmd)
        end
        local terrain = AIPerception.senseGroundTerrain(ctx.world, enemy, cmd.moveDir)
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
        if terrain.onCatwalk and brain.lastSeenY and (brain.lastSeenY - enemy.y) > 42 then
            cmd.dropThrough = true
        end
    else
        enemy.aiTimer = (enemy.aiTimer or 0) - dt
        enemy.patrolDir = enemy.patrolDir or 1
        local terrain = AIPerception.senseGroundTerrain(ctx.world, enemy, enemy.patrolDir)
        if enemy.aiTimer <= 0 or terrain.hazardAhead or terrain.cliffAhead or (terrain.wallAhead and not terrain.wallClearable) then
            enemy.aiTimer = 2.2
            enemy.patrolDir = -enemy.patrolDir
        end
        enemy.facing = enemy.patrolDir
        cmd.moveDir = enemy.patrolDir
        cmd.speedScale = 0.45
    end

    AIController.updateStuckRecovery(enemy, brain, cmd, dt, ctx.world)
    cmd.crouch = cmd.crouch or AIController.shouldCrouch(enemy, ctx, cmd, cmd.fire)
    local contact = AIController.executeGround(ctx.world, enemy, cmd, dt, slowMult, Constants.CREATURE_GROUND_ACCEL)
    handleTileCollisionDamage(ctx, gameState, player, enemy, contact, assets)

    local muzzleY = enemy.y + AIController.shoulderOffsetY(enemy)
    if cmd.fire or (enemy.windupTimer or 0) > 0 then
        enemy.aimAngle = solveEnemyAim(enemy, target, enemy.x, muzzleY, dx, dy, ctx.world)
    end
    if enemy.weapon and enemy.weapon.continuous then
        if cmd.fire then
            PlayerCombat.updateContinuousBeam(ctx, gameState, enemy, enemy.weapon, dt, enemy.aimAngle, assets, CreatureAI.damageCreature)
        else
            PlayerCombat.clearContinuousBeam(enemy)
        end
    else
        PlayerCombat.clearContinuousBeam(enemy)
        local fireRate = (enemy.weapon and enemy.weapon.rate) or ((enemy.baseShootCd and enemy.baseShootCd > 0) and enemy.baseShootCd or Constants.TARGET_HIT_INTERVAL)
        AIController.updateWeaponWindup(enemy, cmd.fire, dt, fireRate, function()
            local pellets = enemy.pellets or (enemy.isBoss and 3 or 1)
            local color = enemy.isBoss and { 1.0, 0.72, 0.2 } or { 1.0, 0.3, 0.25 }
            return fireEnemyVolley(ctx, enemy, enemy.x, muzzleY, enemy.aimAngle, pellets, 0.18, color, false)
        end)
    end
end

function CreatureAI.updateAll(ctx, gameState, player, dt, assets)
    local playerEntries = (ctx and ctx.players and #ctx.players > 0) and ctx.players
        or (player and gameState and { { player = player, state = gameState } } or {})

    for index = #ctx.enemies, 1, -1 do
        local enemy = ctx.enemies[index]
        if enemy.hp <= 0 then
            table.remove(ctx.enemies, index)
        elseif enemy.isTargetDummy then
            enemy:tickTimers(dt)
            enemy._dpsClock = (enemy._dpsClock or 0) + dt
            enemy._hitWobble = math.max(0, (enemy._hitWobble or 0) - dt)
            local hits = enemy._dpsHits or {}
            local cutoff = enemy._dpsClock - 2.0
            local sum, oldestT = 0, enemy._dpsClock
            for hi = #hits, 1, -1 do
                if hits[hi].t < cutoff then
                    table.remove(hits, hi)
                else
                    sum = sum + hits[hi].dmg
                    if hits[hi].t < oldestT then oldestT = hits[hi].t end
                end
            end
            if #hits > 0 then
                local span = math.max(0.25, math.min(2.0, enemy._dpsClock - oldestT))
                enemy._liveDps = sum / span
            else
                enemy._liveDps = 0
            end
            enemy._idleRepairTimer = (enemy._idleRepairTimer or 0) + dt
            if enemy._idleRepairTimer >= 4.0 and enemy.hp < enemy.maxHP then
                enemy.hp = enemy.maxHP
                enemy._dpsHits = {}
                enemy._liveDps = 0
                enemy._lastHitDmg = 0
            end
            if enemy.dummyMode == "patrol" and enemy.minX and enemy.maxX then
                enemy.patrolDir = enemy.patrolDir or 1
                if enemy.x <= enemy.minX then
                    enemy.patrolDir = 1
                elseif enemy.x >= enemy.maxX then
                    enemy.patrolDir = -1
                end
                local targetVx = enemy.patrolDir * (enemy.patrolSpeed or 130)
                Physics.accelerateTowardsX(enemy, targetVx, Constants.CREATURE_GROUND_ACCEL, dt)
            else
                local m = Physics.getMass(enemy)
                local dxAnchor = (enemy.anchorX or enemy.x) - enemy.x
                Physics.addForce(enemy, dxAnchor * m * 24 - (enemy.vx or 0) * m * 8, 0)
            end
            Physics.step(ctx.world, enemy, dt)
        else
            local slowMult = (enemy.slowTimer or 0) > 0 and Constants.CREATURE_SLOW_SPEED_MULT or 1.0
            enemy:tickTimers(dt)

            enemy.burnTimer = 0
            enemy.burnDps = 0

            local dist = math.huge
            local nearestPlayer = player
            for pi = 1, #playerEntries do
                local p = playerEntries[pi].player
                if p and (p.hp or 0) > 0 then
                    local dx = WorldGrid.shortestHorizontalDistance(p.x, enemy.x, ctx.world)
                    local dy = (p.y - 26) - (enemy.y - enemy.h * 0.5)
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d < dist then
                        dist = d
                        nearestPlayer = p
                    end
                end
            end

            if not enemy.brain then
                enemy.brain = AIBrain.new(enemy.kind or "humanoid")
            end
            local target, hasLOS, tDx, tDy, tDist = enemy.brain:updatePerception(enemy, ctx, nearestPlayer, dt)
            local goal = enemy.brain:decide(enemy, ctx.world)

            local wakeDist = math.max(Constants.NN_SIGHT_RADIUS, 1150)
            local recentlyHit = (enemy.brain and (enemy.brain.attackerTimer or 0) > 0)
            if dist <= wakeDist or target ~= nil or goal == AIBrain.GOALS.INVESTIGATE_LAST_SEEN or recentlyHit then
                enemy.animTime = enemy.animTime + dt * 6
                local sepVx = AIBrain.computeAllySeparationX(enemy, ctx.enemies, ctx.world)
                if enemy.flying then
                    updateFlyingEnemy(ctx, gameState, enemy, nearestPlayer, target, hasLOS, goal, tDx, tDy, tDist, slowMult, dt, assets, sepVx)
                elseif enemy.isOmega or enemy.aiBehavior == "boss_omega" then
                    updateOmegaBoss(ctx, gameState, nearestPlayer, enemy, target, hasLOS, tDx, tDy, tDist, slowMult, dt, assets)
                else
                    updateGroundEnemy(ctx, gameState, nearestPlayer, enemy, target, hasLOS, goal, tDx, tDy, tDist, slowMult, dt, assets, sepVx)
                end

                -- Universal hostile creature-to-creature body collision, stomping & melee biting.
                -- Runs identically against ALL Players AND against opposing Hub Guards (Player == Creature policy).
                local function resolveHostileBodyContact(other, otherState)
                    if not other or (other.hp or 0) <= 0 or enemy.hp <= 0 or not Factions.canCollide(other, enemy) then
                        return
                    end
                    local cdx = WorldGrid.shortestHorizontalDistance(other.x, enemy.x, ctx.world)
                    local cdy = (other.y - (other.h or 52) * 0.5) - (enemy.y - enemy.h * 0.5)
                    if math.abs(cdx) >= (enemy.w + (other.w or 24)) * Constants.BODY_COLLISION_OVERLAP_RATIO
                        or math.abs(cdy) >= (enemy.h + (other.h or 52)) * Constants.BODY_COLLISION_OVERLAP_RATIO then
                        return
                    end
                    local relVx = (other.vx or 0) - (enemy.vx or 0)
                    local relVy = (other.vy or 0) - (enemy.vy or 0)
                    local relSpeed = math.sqrt(relVx * relVx + relVy * relVy)
                    local enemyRammed = false
                    if relSpeed > 0 then
                        local oMass = Physics.getMass(other)
                        local eMass = Physics.getMass(enemy)
                        local pairE = Physics.combineRestitution(other.restitution, enemy.restitution)
                        local nx, ny = -cdx, -cdy
                        if nx == 0 and ny == 0 then nx = (relVx >= 0 and 1 or -1) end
                        local nLen = math.sqrt(nx * nx + ny * ny)
                        local uy = nLen > 0 and (ny / nLen) or 0
                        local isStomp = uy >= Constants.STOMP_NORMAL_MIN_Y
                        local impulseMag, closingSpeed = Physics.resolvePairCollision(other, enemy, nx, ny, pairE)
                        if closingSpeed > 0 then
                            if impulseMag > 0 and closingSpeed > Constants.RAM_MIN_CLOSING_SPEED then
                                enemyRammed = true
                            end
                            local isOtherOverhead = uy <= -Constants.STOMP_NORMAL_MIN_Y
                            local enemySafe = isStomp and 0 or enemy:getCollisionCushionSpeed()
                            local otherSafe = isOtherOverhead and 0 or (other.getCollisionCushionSpeed and other:getCollisionCushionSpeed() or ((other.jumpVel or Constants.JUMP_SPEED_BASE) * Constants.SAFE_LANDING_JUMP_MULT))
                            local enemyRaw = Physics.computeImpactDamage(eMass, oMass, closingSpeed, enemySafe, pairE)
                            local label = isStomp and "STOMP!" or "RAM!"
                            local dealtToEnemy = applyEnemyCollisionDamage(ctx, otherState or gameState, other, enemy, enemyRaw, label, assets, Physics.collisionPenetrationFromMass(oMass), other)
                            if dealtToEnemy > 0 or isStomp then enemyRammed = true end
                            local otherRaw = Physics.computeImpactDamage(oMass, eMass, closingSpeed, otherSafe, pairE)
                            if other.isPlayer and otherState then
                                PlayerCombat.applyCollisionDamage(ctx, otherState, other, otherRaw, "IMPACT", assets, Physics.collisionPenetrationFromMass(eMass))
                            else
                                local oDmg = other:takeCollisionDamage(otherRaw, Physics.collisionPenetrationFromMass(eMass))
                                if oDmg > 0 then
                                    Effects.spawnText(ctx, other.x, other.y - (other.h or 52) - 14, "IMPACT -" .. math.floor(oDmg + 0.5), { 1.0, 0.52, 0.24 })
                                end
                            end
                            if isStomp and other._jumpHeld and (other.jumpVel or 0) > 0 then
                                local jv = other.jumpVel
                                local prevVy = other.vy or 0
                                local newVy = -math.sqrt(prevVy * prevVy + jv * jv)
                                local deltaVy = prevVy - newVy
                                other.vy = newVy
                                enemy.vy = (enemy.vy or 0) + (oMass * deltaVy) / math.max(1, eMass)
                            end
                        end
                    end
                    local isMeleeCreature = (enemy.aiBehavior == "melee_leap" or enemy.kind == "stalker")
                    if isMeleeCreature and enemy.hp > 0 and not enemyRammed and (enemy.attackCd or 0) <= 0 and Factions.canDamage(enemy, other) then
                        if enemy:spendEnergy(enemy.attackEnergyCost or 0, 0) then
                            enemy.attackCd = enemy.attackInterval or Constants.TARGET_HIT_INTERVAL
                            local hitDmg = Creature.rollCrit(enemy.shotEnergy or enemy.dmg, enemy.critRating)
                            local knockX = cdx >= 0 and 1 or -1
                            if other.isPlayer and otherState then
                                PlayerCombat.damagePlayer(ctx, otherState, other, hitDmg, assets, knockX, 0, enemy.penetration, Physics.getMass(enemy))
                            else
                                local dealt = other:takeDamage(hitDmg, enemy.penetration, knockX, 0, Physics.getMass(enemy))
                                if dealt > 0 then
                                    if other.brain then other.brain:notifyDamagedBy(enemy) end
                                    Effects.spawnText(ctx, other.x, other.y - (other.h or 52) - 10, "-" .. math.max(1, math.floor(dealt + 0.5)), { 1.0, 0.30, 0.28 })
                                    AssetLoader.playSound(assets, "hit")
                                end
                            end
                        end
                    end
                end

                for pi = 1, #playerEntries do
                    resolveHostileBodyContact(playerEntries[pi].player, playerEntries[pi].state)
                end
                if ctx.guards then
                    for gi = 1, #ctx.guards do
                        resolveHostileBodyContact(ctx.guards[gi], nil)
                    end
                end
            end
        end
    end
end

return CreatureAI
