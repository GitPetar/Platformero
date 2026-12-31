-- =============================================================================
-- SHARED CREATURE AI BRAIN (src/entities/ai_brain.lua — v0.24.1 Chunk 2)
-- Single brain architecture shared by ALL AI-controlled creatures (Enemies,
-- Landing-Pad Guards, Bosses, and future Factions).
-- Stages implemented:
--   - Stage 1 (Sensors): unified faction-aware perception & LOS (AIPerception)
--   - Stage 2 (Memory): last-seen target position & recent attacker threat memory
--   - Stage 3 (Utility Decision Maker): scored tactical goals with hysteresis
--     (ENGAGE, REPOSITION_FOR_LOS, INVESTIGATE_LAST_SEEN, RECHARGE_COVER,
--      HOLD_POST, PATROL)
--   - Soft behavioral ally separation so same-faction allies flank instead of
--     stacking now that ally collision is disabled.
-- =============================================================================

local Constants = require("src.config.constants")
local Factions = require("src.config.factions")
local WorldGrid = require("src.world.world_grid")
local AIPerception = require("src.entities.ai_perception")

local AIBrain = {}
AIBrain.__index = AIBrain

AIBrain.GOALS = {
    ENGAGE = "engage",
    REPOSITION_FOR_LOS = "reposition_for_los",
    INVESTIGATE_LAST_SEEN = "investigate",
    RECHARGE_COVER = "recharge_cover",
    HOLD_POST = "hold_post",
    PATROL = "patrol",
}

AIBrain.PROFILES = {
    raider = {
        detectRange = Constants.AI_CREATURE_DETECT_RANGE,
        preferredRange = 220,
        retreatRange = 120,
        aggression = 0.72,
        caution = 0.48,
        leashWeight = 0.0,
    },
    stalker = {
        detectRange = Constants.AI_CREATURE_DETECT_RANGE,
        preferredRange = 28,
        retreatRange = 0,
        aggression = 1.00,
        caution = 0.12,
        leashWeight = 0.0,
    },
    drone = {
        detectRange = Constants.AI_CREATURE_DETECT_RANGE,
        preferredRange = 180,
        retreatRange = 110,
        aggression = 0.78,
        caution = 0.52,
        leashWeight = 0.0,
    },
    bomber_probe = {
        detectRange = Constants.AI_CREATURE_DETECT_RANGE,
        preferredRange = 20,
        retreatRange = 0,
        aggression = 1.00,
        caution = 0.05,
        leashWeight = 0.0,
    },
    guard = {
        detectRange = Constants.GUARD_DETECT_RANGE,
        preferredRange = Constants.GUARD_PREFERRED_RANGE,
        retreatRange = Constants.GUARD_PREFERRED_RANGE * 0.55,
        aggression = 0.82,
        caution = 0.35,
        leashWeight = 0.85,
    },
    guardian = {
        detectRange = Constants.NN_SIGHT_RADIUS,
        preferredRange = 240,
        retreatRange = 110,
        aggression = 0.88,
        caution = 0.25,
        leashWeight = 0.0,
    },
    boss = {
        detectRange = Constants.NN_SIGHT_RADIUS,
        preferredRange = 260,
        retreatRange = 130,
        aggression = 0.96,
        caution = 0.08,
        leashWeight = 0.0,
    },
}

AIBrain.PROFILES.humanoid = AIBrain.PROFILES.raider

function AIBrain.new(profileName)
    local profile = AIBrain.PROFILES[profileName] or AIBrain.PROFILES.raider
    return setmetatable({
        profileName = profileName or "raider",
        profile = profile,
        state = AIBrain.GOALS.PATROL,
        scores = {},
        recharging = false,
        target = nil,
        hasLOS = false,
        dx = 0,
        dy = 0,
        dist = math.huge,
        lastSeenX = nil,
        lastSeenY = nil,
        memoryTimer = 0,
        lastAttacker = nil,
        attackerTimer = 0,
        navPath = nil,
        navIndex = 1,
        navTimer = 0,
        navGoalX = nil,
        navGoalY = nil,
        stuckTimer = 0,
        lastProgressX = nil,
        lastProgressY = nil,
        unstickTimer = 0,
        unstickDir = 0,
        strafeDir = 1,
        strafeTimer = 0,
    }, AIBrain)
end

-- Records an incoming hostile hit so the creature reacts to whoever shot it
-- (e.g., an enemy shot by a Landing-Pad Guard immediately turns to fight the Guard).
function AIBrain:notifyDamagedBy(attacker)
    if not attacker then
        return
    end
    self.lastAttacker = attacker
    self.attackerTimer = Constants.AI_THREAT_MEMORY_DURATION
    self.lastSeenX = attacker.x
    self.lastSeenY = attacker.y
    self.memoryTimer = math.max(self.memoryTimer or 0, Constants.AI_THREAT_MEMORY_DURATION)
end

-- Runs Stage 1 (Sensors) & Stage 2 (Memory) for any creature.
function AIBrain:updatePerception(actor, ctx, player, dt)
    self.memoryTimer = math.max(0, (self.memoryTimer or 0) - dt)
    self.attackerTimer = math.max(0, (self.attackerTimer or 0) - dt)
    if self.attackerTimer <= 0 or (self.lastAttacker and (self.lastAttacker.hp or 0) <= 0) then
        self.lastAttacker = nil
    end

    local detectRange = (self.profile and self.profile.detectRange) or Constants.AI_CREATURE_DETECT_RANGE
    local target, hasLOS, dx, dy, dist = AIPerception.acquireTarget(actor, ctx, player, detectRange)

    self.target = target
    self.hasLOS = hasLOS
    self.dx = dx
    self.dy = dy
    self.dist = dist

    if target and hasLOS then
        self.lastSeenX = target.x
        self.lastSeenY = target.y
        self.memoryTimer = Constants.AI_MEMORY_DURATION
    elseif self.memoryTimer <= 0 then
        self.lastSeenX = nil
        self.lastSeenY = nil
    end

    return target, hasLOS, dx, dy, dist
end

local function isRangedActor(actor)
    if not actor then return false end
    if actor.aiBehavior == "flying_bomber" or actor.kind == "bomber_probe" then return false end
    if actor.weapon ~= nil or actor.flying then return true end
    return (actor.baseShootCd or 0) > 0
end

-- Runs Stage 3 (Utility Decision Maker): scores all tactical goals in [0, ~1.2]
-- using the creature's personality profile, Charge/HP state, LOS, memory, and leashPost.
-- Applies hysteresis (AI_STATE_SWITCH_BONUS) to avoid rapid state flickering.
function AIBrain:decide(actor, world)
    local profile = self.profile or AIBrain.PROFILES.raider
    local G = AIBrain.GOALS
    local phaseBoost = (actor and actor.isOmega and (actor.phase or 1) > 1) and ((actor.phase - 1) * 0.08) or 0
    local agg = math.min(1.0, (profile.aggression or 0.7) + phaseBoost)
    local caut = math.max(0.0, (profile.caution or 0.35) - phaseBoost)

    local maxEn = (actor and actor.maxEnergy) or 0
    local energyRatio = maxEn > 0 and ((actor.energy or 0) / maxEn) or 1.0
    local maxHP = (actor and actor.maxHP) or 0
    local hpRatio = maxHP > 0 and ((actor.hp or 0) / maxHP) or 1.0

    -- Charge recharge hysteresis for ranged creatures
    if isRangedActor(actor) then
        if energyRatio <= Constants.AI_LOW_CHARGE_RATIO then
            self.recharging = true
        elseif energyRatio >= Constants.AI_RECHARGE_RESUME_RATIO then
            self.recharging = false
        end
    else
        self.recharging = false
    end

    -- Clear investigation memory once creature physically arrives at lastSeenX
    if not self.target and self.lastSeenX ~= nil and actor then
        local remX = math.abs(WorldGrid.shortestHorizontalDistance(self.lastSeenX, actor.x or 0, world))
        if remX <= Constants.AI_INVESTIGATE_ARRIVE_PX then
            self.lastSeenX = nil
            self.lastSeenY = nil
            self.memoryTimer = 0
        end
    end

    local scores = {
        [G.ENGAGE] = 0,
        [G.REPOSITION_FOR_LOS] = 0,
        [G.INVESTIGATE_LAST_SEEN] = 0,
        [G.RECHARGE_COVER] = 0,
        [G.HOLD_POST] = 0,
        [G.PATROL] = 0.25,
    }

    if self.target then
        if self.hasLOS then
            scores[G.ENGAGE] = (0.62 + 0.35 * agg) - (self.recharging and 0.45 or 0)
        else
            scores[G.REPOSITION_FOR_LOS] = (0.58 + 0.30 * agg) - (self.recharging and 0.40 or 0)
        end

        local lowHPNeed = (hpRatio <= Constants.AI_LOW_HP_RATIO and caut >= 0.35)
        if self.recharging or lowHPNeed then
            scores[G.RECHARGE_COVER] = 0.52 + 0.55 * caut + (self.recharging and 0.25 or 0)
        end
    elseif (self.memoryTimer or 0) > 0 and self.lastSeenX ~= nil then
        local freshness = math.min(1.0, self.memoryTimer / math.max(0.1, Constants.AI_MEMORY_DURATION))
        scores[G.INVESTIGATE_LAST_SEEN] = 0.52 + 0.22 * freshness
    end

    if actor and actor.leashPost then
        local distFromPost = math.abs(WorldGrid.shortestHorizontalDistance(actor.x or 0, actor.leashPost.x or 0, world))
        local leashRange = math.max(1, actor.leashPost.range or Constants.GUARD_LEASH_RANGE)
        local ratio = distFromPost / leashRange
        local lw = profile.leashWeight or 0.85
        if ratio > 1.0 then
            scores[G.HOLD_POST] = 0.96 + 0.20 * math.min(1.0, ratio - 1.0)
        elseif not self.target and scores[G.INVESTIGATE_LAST_SEEN] <= 0 then
            scores[G.HOLD_POST] = 0.45 + 0.35 * lw
        else
            scores[G.HOLD_POST] = 0.15 * ratio * lw
        end
    end

    -- Apply commitment hysteresis to current state if still viable
    local current = self.state
    local bestGoal = G.PATROL
    local bestScore = -math.huge
    for goal, rawScore in pairs(scores) do
        local effective = rawScore
        if goal == current and rawScore > 0 then
            effective = effective + Constants.AI_STATE_SWITCH_BONUS
        end
        if effective > bestScore then
            bestScore = effective
            bestGoal = goal
        end
    end

    self.scores = scores
    self.state = bestGoal
    return bestGoal, scores
end

-- Soft behavioral horizontal separation so same-faction allies spread out and flank
-- instead of overlapping into one sprite now that same-faction collision is off.
function AIBrain.computeAllySeparationX(actor, allies, world)
    if not actor or not allies or #allies <= 1 then
        return 0
    end
    local radius = Constants.AI_SEPARATION_RADIUS
    local push = 0
    for _, other in ipairs(allies) do
        if other ~= actor and (other.hp or 0) > 0 and Factions.isSameFaction(actor, other) then
            local dy = math.abs((other.y or 0) - (actor.y or 0))
            if dy < 64 then
                local dx = WorldGrid.shortestHorizontalDistance(actor.x or 0, other.x or 0, world)
                local absDx = math.abs(dx)
                if absDx < radius then
                    local weight = 1.0 - (absDx / radius)
                    if absDx < 1e-3 then
                        push = push + ((tostring(actor) > tostring(other)) and 1 or -1) * weight
                    else
                        push = push + (dx > 0 and 1 or -1) * weight
                    end
                end
            end
        end
    end
    if push > 1 then push = 1 elseif push < -1 then push = -1 end
    return push * (actor.speed or Constants.WALK_SPEED_BASE) * Constants.AI_SEPARATION_SPEED_RATIO
end

return AIBrain
