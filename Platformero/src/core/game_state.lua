-- Creates a fresh game state, upgrades old saves safely, and ticks debt interest.
local Constants = require("src.config.constants")
local Keybinds = require("src.core.keybinds")
local ItemFactory = require("src.items.item_factory")
local ItemIds = require("src.items.item_ids")

local GameState = {}

function GameState.new(seed)
    seed = seed or (os.time() % 999999)
    return {
        seed = seed,
        currentNodeKey = "0,0",
        location = "hub", -- "hub" | "ship" | "planet"
        pixels = 180,
        debt = 0,
        gameTime = 0,
        nextInterestTime = Constants.DEBT_INTEREST_INTERVAL,
        level = 1,
        xp = 0,
        xpNext = 100,
        statPoints = 0,
        -- Symmetric 2x2 Power Attributes (each point multiplies its dimension by 2^(1/10)):
        -- EHP: vit (HP), str (Move/Jump Energy -> Armor Mass)
        -- DPS: bat (Max EN & Regen), acc (Accuracy -> Crit Rating)
        stats = { vit = 0, str = 0, bat = 0, acc = 0 },
        maxWeaponSlots = 1,
        maxBackpackBulk = 14,
        stims = 2,
        hasScanner = false,
        backpackTier = 0,
        fuelBayTier = 0,
        ship = {
            maxFuelBulk = 12,
            fuelBay = {
                { id = "refined", rem = 18 },
                { id = "refined", rem = 18 },
                { id = "crude", rem = 14 },
            },
        },
        weaponSlots = {
            [1] = ItemFactory.makeWeapon(seed + 11, 1, 1, false, "ranged", "gun", 1, 3.0),
        },
        equipped = {
            armor = ItemFactory.makeArmor(seed + 22, 1, 1, "light", 1, 1.4),
            grapple = ItemFactory.makeGrappleHook(seed + 55, 1, 1, false, "cable", 1),
        },
        backpack = {
            { kind = "item", item = ItemFactory.makeWeapon(seed + 44, 1, 1, false, "ranged", "laser", 1, 3.0) },
        },
        impound = {},
        vendorStocks = {},
        unlockedPortals = {},
        visited = { ["0,0"] = true },
        keybinds = Keybinds.defaults(),
        grappleMigrated = true,
        victory = false,
        bossDefeated = false,
        lastDeathReport = nil,
    }
end

-- Ensures loaded saves have all expected fields, migrated v0.17.0 items, and synced item IDs.
function GameState.normalizeLoaded(state)
    state.equipped = state.equipped or {}
    state.weaponSlots = state.weaponSlots or {}
    state.backpack = state.backpack or {}
    state.impound = state.impound or {}
    state.vendorStocks = state.vendorStocks or {}
    state.unlockedPortals = state.unlockedPortals or {}
    state.visited = state.visited or {}
    state.stats = state.stats or {}

    -- Migrate legacy (vit, cap, pwr, agi) saves seamlessly to (vit, str, bat, acc)
    state.stats.vit = state.stats.vit or 0
    state.stats.str = state.stats.str ~= nil and state.stats.str or (state.stats.agi or 0)
    state.stats.bat = state.stats.bat ~= nil and state.stats.bat or ((state.stats.pwr or 0) + (state.stats.cap or 0))
    state.stats.acc = state.stats.acc ~= nil and state.stats.acc or 0

    -- Remove deprecated thruster/tech slot cleanly on load
    state.equipped.tech = nil

    Keybinds.ensure(state)
    if state.grappleMigrated == nil then
        state.grappleMigrated = true
        if not state.equipped.grapple then
            state.equipped.grapple = ItemFactory.makeGrappleHook((state.seed or 1) + 55, 1, 1, false, "cable")
        end
    end

    local function migrateItem(item)
        if not item then return nil end
        if item.slotType == "tech" then
            return nil
        end
        ItemIds.syncAtLeast(item.id)
        if not item.power then
            item.power = item.value and item.value > 0 and math.max(1.0, math.sqrt(item.value / Constants.GEAR_BASE_VALUE)) or 1.0
        end
        if not item.level then
            item.level = ItemFactory.levelFromPower(item.power)
        end
        if not item.powerScale then
            item.powerScale = item.power
        end
        if item.slotType == "armor" and item.value and item.value > 0 then
            item.armorQuality = ItemFactory.armorQualityFromValue(item.value)
        elseif item.slotType == "grapple" then
            if not item.pullForce then
                local pQuarter = ItemFactory.statScaleFromPower(item.power)
                item.pullForce = math.floor(Constants.GRAPPLE_BASE_PULL_FORCE * pQuarter + 0.5)
            end
        elseif item.slotType == "weapon" then
            if item.kind == "melee" then
                return nil
            end
            item.kind = "ranged"
            item.altId = nil
            item.altName = nil
            item.altEnergy = nil
            item.altCd = nil
            item.altDesc = nil
            if item.sub ~= "gun" and item.sub ~= "laser" then
                item.sub = "gun"
            end
            if item.sub == "laser" then
                item.projectileType = "energy"
                item.gravityScale = 0.0
                item.drag = Constants.ENERGY_BULLET_AIR_DRAG
                item.linearDrag = 0
                item.projMass = item.projMass or Constants.ENERGY_BULLET_MASS
            else
                item.projectileType = "ballistic"
                item.gravityScale = 1.0
                item.drag = Constants.PROJECTILE_AIR_DRAG
                item.linearDrag = 0
                item.projMass = item.projMass or Constants.GUN_BULLET_MASS
            end
            local targetShotE = item.energyPerShot or (Constants.BATTERY_BASE_POWER * (item.rate or 0.5) * (item.powerScale or 1.0))
            item.energy = math.max(1, math.floor(targetShotE / Constants.DAMAGE_PER_ENERGY + 0.5))
            item.energyPerShot = item.energy * Constants.DAMAGE_PER_ENERGY
            local pellets = math.max(1, item.pellets or 1)
            item.energyPerProj = item.energyPerShot / pellets
            item.damage = math.max(1, math.floor(item.energyPerProj + 0.5))
        end
        return item
    end

    for i = 1, 3 do
        state.weaponSlots[i] = migrateItem(state.weaponSlots[i])
    end
    if not state.weaponSlots[1] then
        state.weaponSlots[1] = ItemFactory.makeWeapon((state.seed or 1) + 11, 1, 1, false, "ranged", "gun", 1, 3.0)
    end
    for _, slotName in ipairs({ "armor", "grapple" }) do
        state.equipped[slotName] = migrateItem(state.equipped[slotName])
    end
    for i = #state.backpack, 1, -1 do
        local entry = state.backpack[i]
        if entry.kind == "item" then
            local migrated = migrateItem(entry.item)
            if not migrated then
                table.remove(state.backpack, i)
            else
                entry.item = migrated
            end
        end
    end
    for i = #state.impound, 1, -1 do
        local entry = state.impound[i]
        if entry and entry.item then
            local migrated = migrateItem(entry.item)
            if not migrated then
                table.remove(state.impound, i)
            else
                entry.item = migrated
            end
        end
    end
    return state
end

-- Applies 5% compound corporate debt interest every 60 seconds of in-game time.
function GameState.applyDebtInterest(state, onToast, onSound)
    while state.gameTime >= state.nextInterestTime do
        state.nextInterestTime = state.nextInterestTime + Constants.DEBT_INTEREST_INTERVAL
        if state.debt > 0 then
            local addedInterest = math.max(5, math.ceil(state.debt * Constants.DEBT_INTEREST_RATE))
            state.debt = state.debt + addedInterest
            if onToast then
                onToast("CORP CREDIT: +5% Interest (+" .. addedInterest .. " px Debt)")
            end
            if onSound then
                onSound("cash")
            end
        end
    end
end

return GameState
