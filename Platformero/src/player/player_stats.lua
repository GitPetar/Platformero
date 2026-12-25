-- =============================================================================
-- PLAYER STATS, POWER PROGRESSION & SYMMETRIC 2x2 ATTRIBUTES (v0.8.0)
-- Every level-up grants +1 Stat Point multiplying one dimension by 2^(1/10):
--   EHP: Vitality (HP)            | Strength (Move & Jump Energy -> Armor Mass)
--   DPS: Battery (Shot Energy)    | Accuracy (Crit Rating -> Avg Mult = CR + 1)
-- Decoupled Pure % Mitigation (zero flat soak):
--   DamageShare = (Pen / (Pen + ArmorQuality)) * (BaseMass / TotalMass)
-- Penetration acts strictly against ArmorQuality (mass-independent);
-- Armor Mass independently cushions damage linearly via BaseMass / TotalMass.
-- =============================================================================

local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local ItemFactory = require("src.items.item_factory")
local Effects = require("src.entities.effects")

local PlayerStats = {}

-- Exact exponential per-level attribute multiplier: 2^(points / 10).
-- Every 10 points cleanly doubles that dimension!
function PlayerStats.attributeMultiplier(points)
    return math.pow(Constants.LEVEL_POWER_STEP, math.max(0, points or 0))
end

-- Decoupled pure percentage damage share (zero flat soak):
--   DamageShare = (Pen / (Pen + ArmorQuality)) * (BaseMass / TotalMass)
function PlayerStats.damageShare(penetration, targetQuality, totalMass, baseMass)
    local pen = math.max(1, penetration or Constants.BASE_PENETRATION)
    local quality = math.max(0, targetQuality or 0)
    local qualityShare = pen / (pen + quality)
    local mBase = math.max(0.1, baseMass or Constants.PLAYER_MASS)
    local mTotal = math.max(mBase, totalMass or mBase)
    local massShare = mBase / mTotal
    return qualityShare * massShare
end

-- Exact Accuracy Crit formulas:
--   Crit Chance = CR / (CR + 1)
--   Crit Damage = Damage * (CR + 2)
--   Expected Average Multiplier = (1 - p)*1 + p*(CR + 2) = CR + 1 = 2^(acc / 10)
function PlayerStats.critChance(critRating)
    local cr = math.max(0, critRating or 0)
    return cr / (cr + 1)
end

function PlayerStats.critDamageMultiplier(critRating)
    local cr = math.max(0, critRating or 0)
    return cr + 2
end

function PlayerStats.recalculate(gameState, player)
    local stats = gameState.stats
    local armor = gameState.equipped.armor
    local tech = gameState.equipped.tech

    local vitMult = PlayerStats.attributeMultiplier(stats.vit)
    local strMult = PlayerStats.attributeMultiplier(stats.str)
    local batMult = PlayerStats.attributeMultiplier(stats.bat)
    local accMult = PlayerStats.attributeMultiplier(stats.acc)

    -- 1. Decoupled Armor Quality & Armor Mass:
    --    DamageShare = (Pen / (Pen + ArmorQuality)) * (BaseMass / TotalMass)
    local armorMassSum = armor and (armor.mass or 25) or 0
    local armorQualitySum = 0
    if armor then
        armorQualitySum = ItemFactory.armorQualityFromValue(armor.value or Constants.GEAR_BASE_VALUE)
    end
    local baseMass = Constants.PLAYER_MASS
    local totalMass = baseMass + armorMassSum
    local armorQuality = Constants.BASE_ARMOR_QUALITY + armorQualitySum
    local massCushion = baseMass / totalMass
    local armorRating = armorQuality * (totalMass / baseMass)

    -- Mitigation % shown against baseline enemy penetration
    local baseShare = PlayerStats.damageShare(Constants.BASE_PENETRATION, armorQuality, totalMass, baseMass)
    local mitigationPct = (1.0 - baseShare) * 100

    -- 2. Energy-derived Walk, Jump & Dash Speed: v = sqrt(2 * Energy / TotalMass) (zero hard floors)
    local moveEnergy = Constants.PLAYER_BASE_MOVE_ENERGY * strMult
    local jumpEnergy = Constants.PLAYER_BASE_JUMP_ENERGY * strMult
    local walkSpeed = math.sqrt((2 * moveEnergy) / totalMass)
    local jumpSpeed = math.sqrt((2 * jumpEnergy) / totalMass)

    if tech and tech.techId == "magboots" then
        walkSpeed = walkSpeed * Constants.MAGBOOTS_SPEED_MULTIPLIER
        jumpSpeed = jumpSpeed * Constants.MAGBOOTS_JUMP_MULTIPLIER
    end

    local speedRatio = walkSpeed / Constants.PLAYER_BASE_WALK_SPEED
    local dashSpeed = Constants.PLAYER_DASH_SPEED * math.sqrt((Constants.PLAYER_MASS * strMult) / totalMass)

    -- 3. Vitals, Battery (STRICTLY maxEnergy & energyRegen), and Accuracy (Crit Rating)
    local maxHP = math.floor((Constants.PLAYER_BASE_HP + (armor and armor.maxHP or 0)) * vitMult + 0.5)
    local maxEnergy = math.floor((Constants.PLAYER_BASE_ENERGY + (armor and armor.maxEnergy or 0)) * batMult + 0.5)
    local energyRegen = Constants.PLAYER_BASE_ENERGY_REGEN * batMult
    local critRating = math.max(0, accMult - 1.0)

    player.maxHP = maxHP
    player.maxEnergy = maxEnergy
    player.energyRegen = energyRegen
    player.baseMass = baseMass
    player.mass = totalMass
    player.massCushion = massCushion
    player.armorQuality = armorQuality
    player.armorRating = armorRating
    player.defense = armorRating -- Compatibility alias
    player.damageShare = baseShare
    player.mitigationPct = mitigationPct
    player.batteryMult = batMult
    player.dmgMult = 1.0 -- Weapon damage derives strictly from weapon energy cost (not Battery)
    player.critRating = critRating
    player.critChance = PlayerStats.critChance(critRating)
    player.critMult = PlayerStats.critDamageMultiplier(critRating)
    player.speed = walkSpeed
    player.dashSpeed = dashSpeed
    player.speedRatio = speedRatio
    player.jumpVel = jumpSpeed
    player.strengthMult = strMult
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
        h = Constants.PLAYER_STANDING_HEIGHT, -- Hitbox inside 64x64 humanoid visual frame
        facing = 1,
        crouching = false,
        recoilLockTimer = 0,
        windupTimer = 0,
        windupTotal = 0,
        recoveryTimer = 0,
        recoveryTotal = 0,
        pendingFireWeapon = nil,
        pendingAimAngle = 0,
        hp = Constants.PLAYER_BASE_HP,
        maxHP = Constants.PLAYER_BASE_HP,
        energy = Constants.PLAYER_BASE_ENERGY,
        maxEnergy = Constants.PLAYER_BASE_ENERGY,
        energyRegen = Constants.PLAYER_BASE_ENERGY_REGEN,
        energyDelay = 0,
        baseMass = Constants.PLAYER_MASS,
        massCushion = 1.0,
        armorQuality = Constants.BASE_ARMOR_QUALITY,
        armorRating = Constants.BASE_ARMOR_QUALITY,
        defense = Constants.BASE_ARMOR_QUALITY,
        damageShare = 0.5,
        mitigationPct = 50,
        batteryMult = 1.0,
        dmgMult = 1.0,
        critRating = 0.0,
        critChance = 0.0,
        critMult = 2.0,
        speed = Constants.PLAYER_BASE_WALK_SPEED,
        dashSpeed = Constants.PLAYER_DASH_SPEED,
        speedRatio = 1.0,
        strengthMult = 1.0,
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
    player.windupTimer = 0
    player.windupTotal = 0
    player.recoveryTimer = 0
    player.recoveryTotal = 0
    player.pendingFireWeapon = nil
    AssetLoader.playSound(assets, "swap")
    return true
end

-- Each level-up grants +1 Stat Point (one 2^(1/10) Power multiplier pick).
-- XP threshold scales as 2^((level - 1) / 5) so Power grows linearly with time.
function PlayerStats.grantExperience(gameState, player, amount, ctx, assets)
    gameState.xp = gameState.xp + amount
    while gameState.xp >= gameState.xpNext do
        gameState.xp = gameState.xp - gameState.xpNext
        gameState.level = gameState.level + 1
        gameState.statPoints = gameState.statPoints + 1
        gameState.xpNext = math.floor(100 * math.pow(2, (gameState.level - 1) / 5) + 0.5)
        PlayerStats.recalculate(gameState, player)
        player.hp = player.maxHP
        player.energy = player.maxEnergy
        if ctx then
            Effects.spawnText(ctx, player.x, player.y - 68, "LEVEL UP! +1 Stat Pt", { 1.0, 0.88, 0.25 })
            Effects.spawnParticles(ctx, player.x, player.y - 30, { 1.0, 0.88, 0.25 }, 18, 220)
        end
        AssetLoader.playSound(assets, "levelup")
        if ctx and ctx.onAutoSave then
            ctx.onAutoSave()
        end
    end
end

return PlayerStats
