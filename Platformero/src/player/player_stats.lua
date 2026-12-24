-- Player creation, derived stat math (with mass, drag, reduced speed & jump), weapon swap, and XP leveling.
local Constants = require("src.config.constants")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")

local PlayerStats = {}

function PlayerStats.recalculate(gameState, player)
    local stats = gameState.stats
    local armor = gameState.equipped.armor
    local tech = gameState.equipped.tech

    local maxHP = 100 + stats.vit * 18 + (armor and armor.maxHP or 0)
    local maxEnergy = 100 + stats.cap * 16 + (armor and armor.maxEnergy or 0)
    local defense = stats.vit * 1 + (armor and armor.defense or 0)
    local damageMult = 1.0 + stats.pwr * 0.08

    -- Reduced base walk speed & jump velocity for deliberate platforming
    local walkSpeed = Constants.PLAYER_BASE_WALK_SPEED * (1.0 + stats.agi * 0.03)
    local jumpSpeed = Constants.PLAYER_BASE_JUMP_SPEED
    if tech and tech.techId == "magboots" then
        walkSpeed = walkSpeed * Constants.MAGBOOTS_SPEED_MULTIPLIER
        jumpSpeed = Constants.MAGBOOTS_JUMP_SPEED
    end

    -- Heavier armor adds real physical mass (more knockback resistance!)
    local armorMass = armor and ((armor.defense or 0) * 1.4 + (armor.bulk or 1) * 4) or 0

    player.maxHP = maxHP
    player.maxEnergy = maxEnergy
    player.defense = defense
    player.dmgMult = damageMult
    player.speed = walkSpeed
    player.jumpVel = jumpSpeed
    player.mass = Constants.PLAYER_MASS + armorMass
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
        dmgMult = 1,
        speed = Constants.PLAYER_BASE_WALK_SPEED,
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
        slashTimer = 0,
        slashAngle = 0,
        slashReach = 64,
        slashArc = 2,
        slashCol = { 1, 1, 1 },
        meleeAnimTimer = 0,
        animTime = 0,
        idleTime = 0,
        dropTimer = 0,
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
        gameState.xpNext = math.floor(gameState.xpNext * 1.38 + 40)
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
