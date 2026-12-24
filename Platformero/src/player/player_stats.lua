-- =============================================================================
-- PLAYER STATS & ARMOR ENCUMBRANCE
-- Exponent 0.5 (square-root) stat progression, Newtonian armor mass trade-off
-- (heavier armor slows speed & boosts % mitigation), weapon swap, and XP curve.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")

local PlayerStats = {}

-- Sub-linear exponent 0.5 stat growth: returns 0 at 0 pts, 0.41 at 1 pt, 1.0 at 3 pts, 2.0 at 8 pts.
function PlayerStats.statCurve(points)
    return math.pow(1 + math.max(0, points or 0), Constants.PROGRESSION_EXPONENT) - 1
end

-- Pure percentage damage share (no flat damage soak): Ref / (Ref + EffectiveDefense).
function PlayerStats.damageShare(effectiveDefense)
    local ref = Constants.ARMOR_MITIGATION_REF
    local def = math.max(0, effectiveDefense or 0)
    return ref / (ref + def)
end

function PlayerStats.recalculate(gameState, player)
    local stats = gameState.stats
    local armor = gameState.equipped.armor
    local tech = gameState.equipped.tech

    local vitScale = PlayerStats.statCurve(stats.vit)
    local capScale = PlayerStats.statCurve(stats.cap)
    local pwrScale = PlayerStats.statCurve(stats.pwr)
    local agiScale = PlayerStats.statCurve(stats.agi)

    -- Newtonian armor mass & encumbrance ratio (TotalMass / BaseMass)
    local armorMass = 0
    if armor then
        armorMass = armor.mass or ((armor.defense or 0) * 2.0 + (armor.bulk or 1) * 8)
    end
    local totalMass = Constants.PLAYER_MASS + armorMass
    local encumbrance = totalMass / Constants.PLAYER_MASS
    local speedRatio = math.max(Constants.ARMOR_MIN_SPEED_RATIO, 1.0 / encumbrance)

    -- Derived vitals (exponent 0.5 stat growth + armor bonuses)
    local maxHP = math.floor(100 + vitScale * 45 + (armor and armor.maxHP or 0) + 0.5)
    local maxEnergy = math.floor(100 + capScale * 40 + (armor and armor.maxEnergy or 0) + 0.5)
    local damageMult = 1.0 + pwrScale * 0.22

    -- Protection: heavier armor mass amplifies effective defense -> higher % mitigation (zero flat soak)
    local innateDefense = vitScale * 4.0
    local armorDefense = (armor and armor.defense or 0) * encumbrance
    local effectiveDefense = innateDefense + armorDefense
    local share = PlayerStats.damageShare(effectiveDefense)
    local mitigationPct = (1.0 - share) * 100

    -- Speed: heavier armor mass slows walk speed and dash speed proportionally (BaseSpeed / Encumbrance)
    local baseWalkSpeed = Constants.PLAYER_BASE_WALK_SPEED * (1.0 + agiScale * 0.10)
    local jumpSpeed = Constants.PLAYER_BASE_JUMP_SPEED
    if tech and tech.techId == "magboots" then
        baseWalkSpeed = baseWalkSpeed * Constants.MAGBOOTS_SPEED_MULTIPLIER
        jumpSpeed = Constants.MAGBOOTS_JUMP_SPEED
    end

    local walkSpeed = baseWalkSpeed * speedRatio
    local dashSpeed = Constants.PLAYER_DASH_SPEED * speedRatio

    player.maxHP = maxHP
    player.maxEnergy = maxEnergy
    player.defense = effectiveDefense
    player.damageShare = share
    player.mitigationPct = mitigationPct
    player.dmgMult = damageMult
    player.speed = walkSpeed
    player.dashSpeed = dashSpeed
    player.speedRatio = speedRatio
    player.encumbrance = encumbrance
    player.jumpVel = jumpSpeed
    player.mass = totalMass
    player.techId = tech and tech.techId or nil

    if player.hp > maxHP then player.hp = maxHP end
    if player.energy > maxEnergy then player.energy = maxEnergy end
end

function PlayerStats.newPlayer(gameState)
    local player = {
        x = 0,
        y = 0,
        vx = 0,
        vy = 0,
        w = 24,
        h = 52, -- Hitbox inside 64x64 humanoid visual frame
        facing = 1,
        hp = 100,
        maxHP = 100,
        energy = 100,
        maxEnergy = 100,
        energyDelay = 0,
        defense = 0,
        damageShare = 1.0,
        mitigationPct = 0,
        dmgMult = 1,
        speed = Constants.PLAYER_BASE_WALK_SPEED,
        dashSpeed = Constants.PLAYER_DASH_SPEED,
        speedRatio = 1.0,
        encumbrance = 1.0,
        jumpVel = Constants.PLAYER_BASE_JUMP_SPEED,

        -- Real physical body properties
        mass = Constants.PLAYER_MASS,
        drag = Constants.PLAYER_AIR_DRAG,
        linearDrag = Constants.PLAYER_LINEAR_DRAG,
        gravityScale = 1.0,
        restitution = 0.0,
        knockbackTimer = 0,

        onGround = false,
        coyote = 0,
        jumpsUsed = 0,
        dashTimer = 0,
        dashCd = 0,
        dashDir = 1,
        invuln = 0,
        parryTimer = 0,
        activeSlot = 1,
        pendingSlot = nil,
        swapTimer = 0,
        attackCd = 0,
        altCd = 0,
        muzzleFlash = 0,
        slashTimer = 0,
        slashAngle = 0,
        slashReach = 64,
        slashArc = 2,
        slashCol = { 1, 1, 1 },
        meleeAnimTimer = 0,
        animTime = 0,
        idleTime = 0,
        dropTimer = 0,
        trail = {},
        grapple = {
            state = "idle", -- "idle" | "shooting" | "latched" | "retracting"
            tipX = 0,
            tipY = 0,
            dirX = 1,
            dirY = 0,
            ropeLength = 0,
            isTaut = false,
            cooldown = 0,
            traveled = 0,
        },
    }

    PlayerStats.recalculate(gameState, player)
    player.hp = player.maxHP
    player.energy = player.maxEnergy
    return player
end

function PlayerStats.activeWeapon(gameState, player)
    return gameState.weaponSlots[player.activeSlot]
end

function PlayerStats.requestWeaponSwap(gameState, player, targetSlot, assets)
    if targetSlot < 1 or targetSlot > gameState.maxWeaponSlots then
        return false
    end
    if targetSlot == player.activeSlot and player.swapTimer <= 0 then
        return false
    end
    player.pendingSlot = targetSlot
    player.swapTimer = Constants.WEAPON_SWAP_DURATION
    player.attackCd = 0
    AssetLoader.playSound(assets, "swap")
    return true
end

function PlayerStats.grantExperience(gameState, player, amount, ctx, assets)
    gameState.xp = gameState.xp + amount
    while gameState.xp >= gameState.xpNext do
        gameState.xp = gameState.xp - gameState.xpNext
        gameState.level = gameState.level + 1
        gameState.statPoints = gameState.statPoints + 2
        gameState.xpNext = math.floor(100 * math.pow(gameState.level, Constants.PROGRESSION_EXPONENT) + 0.5)
        PlayerStats.recalculate(gameState, player)
        player.hp = player.maxHP
        player.energy = player.maxEnergy
        if ctx then
            Effects.spawnText(ctx, player.x, player.y - 68, "LEVEL UP! +2 Stat Pts", { 1.0, 0.88, 0.25 })
            Effects.spawnParticles(ctx, player.x, player.y - 30, { 1.0, 0.88, 0.25 }, 18, 220)
        end
        AssetLoader.playSound(assets, "levelup")
        if ctx and ctx.onAutoSave then
            ctx.onAutoSave()
        end
    end
end

return PlayerStats
