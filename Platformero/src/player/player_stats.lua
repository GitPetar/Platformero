-- =============================================================================
-- PLAYER STATS, POWER PROGRESSION & SYMMETRIC 2x2 ATTRIBUTES (v0.21.0)
-- Player is a GearedCreature subclass (src/entities/creature.lua).
-- All core stat formulas, mitigation, crits, and movement energy math live in
-- Creature so Player and Enemies obey ONE unified OOP implementation.
-- Backpack item mass is passed as encumbrance (physics mass only, never AR).
-- =============================================================================

local Constants = require("src.config.constants")
local Creatures = require("src.config.creatures")
local Factions = require("src.config.factions")
local AssetLoader = require("src.assets.asset_loader")
local Effects = require("src.entities.effects")
local Inventory = require("src.items.inventory")
local CreatureMod = require("src.entities.creature")

local Creature = CreatureMod.Creature
local GearedCreature = CreatureMod.GearedCreature

local PlayerStats = {}

-- Thin delegates to the canonical Creature base class (zero duplicated formulas).
PlayerStats.attributeMultiplier = Creature.attributeMultiplier
PlayerStats.damageShare = Creature.damageShare
PlayerStats.critChance = Creature.critChance
PlayerStats.critDamageMultiplier = Creature.critDamageMultiplier

function PlayerStats.activeWeapon(gameState, player)
    return gameState.weaponSlots[player.activeSlot]
end

function PlayerStats.recalculate(gameState, player)
    player.level = gameState.level or 1
    player.playerId = gameState.playerId or player.playerId
    player.playerName = gameState.playerName or player.playerName
    player.partyId = gameState.partyId
    player.guildId = gameState.guildId
    player.friends = gameState.friends
    player.wantedLevel = gameState.wantedLevel or 0
    player.grappleTargetMode = player.grappleTargetMode or "hostile"
    player.stats = gameState.stats
    player.weapon = PlayerStats.activeWeapon(gameState, player)
    player.armor = gameState.equipped and gameState.equipped.armor or nil
    -- Every carried item has real weight:
    --   1. backpackMass = all backpack items + all carried Health Stims (STIM_MASS each).
    --   2. nonArmorEquipmentMass = active weapon + holstered hotbar weapons + pack + grapple.
    --   3. ONLY nakedPlusArmorMass (baseMass + equipped armor) counts toward Armor Rating (AR).
    local backpackMass = Inventory.backpackMass(gameState)
    local holsteredWeaponsMass = Inventory.inactiveWeaponSlotsMass(gameState, player.activeSlot)
    local equippedPackMass = (gameState.equipped and gameState.equipped.pack and gameState.equipped.pack.mass) or 0
    local equippedGrappleMass = (gameState.equipped and gameState.equipped.grapple and gameState.equipped.grapple.mass) or 0
    local extraNonArmorMass = holsteredWeaponsMass + equippedPackMass + equippedGrappleMass
    player:recalculateStats(player.weapon, player.armor, backpackMass, extraNonArmorMass)
end

function PlayerStats.newPlayer(gameState)
    local def = Creatures.get("humanoid")
    local player = GearedCreature.new({
        isPlayer = true,
        faction = Factions.ID.CORPORATE,
        tags = def.tags or { humanoid = true, canWalk = true, canJump = true, canCrouch = true },
        components = def.components,
        level = gameState.level or 1,
        stats = gameState.stats,
        w = def.w or 24,
        h = def.h or Constants.HUMANOID_STANDING_HEIGHT,
        baseMass = Constants.MASS_BASE * (def.massMult or 1.0),
        baseHP = Constants.HP_BASE * (def.hpMult or 1.0),
        baseEnergy = Constants.CHARGE_BASE * (def.chargeMult or 1.0),
        baseEnergyRegen = Constants.CHARGE_REGEN_BASE * (def.chargeMult or 1.0),
        baseWalkSpeed = Constants.WALK_SPEED_BASE * (def.walkSpeedMult or 1.0),
        baseJumpSpeed = Constants.JUMP_SPEED_BASE * (def.jumpSpeedMult or 1.0),
        groundAccelMult = def.groundAccelMult or 1.0,
        drag = Constants.BODY_QUADRATIC_DRAG,
        linearDrag = Constants.BODY_STOKES_DRAG,
        gravityScale = 1.0,
        restitution = Constants.BODY_RESTITUTION,
    })
    player.kind = def.id
    player.def = def
    player.visualRig = def.visualRig

    player.playerId = gameState.playerId
    player.playerName = gameState.playerName
    player.partyId = gameState.partyId
    player.guildId = gameState.guildId
    player.friends = gameState.friends
    player.wantedLevel = gameState.wantedLevel or 0
    player.grappleTargetMode = "hostile"

    -- Player-specific controller, animation & grappling state
    player.crouching = false
    player.recoilLockTimer = 0
    player.windupTimer = 0
    player.windupTotal = 0
    player.recoveryTimer = 0
    player.recoveryTotal = 0
    player.pendingFireWeapon = nil
    player.pendingAimAngle = 0
    player.coyote = 0
    player.jumpsUsed = 0
    player.activeSlot = 1
    player.pendingSlot = nil
    player.swapTimer = 0
    player.attackCd = 0
    player.muzzleFlash = 0
    player.animTime = 0
    player.idleTime = 0
    player.dropTimer = 0
    player.trail = {}
    player.grapple = {
        state = "idle", -- "idle" | "shooting" | "latched" | "retracting"
        tipX = 0,
        tipY = 0,
        dirX = 1,
        dirY = 0,
        ropeLength = 0,
        isTaut = false,
        cooldown = 0,
        traveled = 0,
    }

    PlayerStats.recalculate(gameState, player)
    player.hp = player.maxHP
    player.energy = player.maxEnergy
    return player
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
