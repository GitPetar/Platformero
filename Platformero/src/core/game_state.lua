-- Creates a fresh game state, upgrades old saves safely, and ticks debt interest.
local Constants = require("src.config.constants")
local Keybinds = require("src.core.keybinds")
local ItemFactory = require("src.items.item_factory")
local ItemIds = require("src.items.item_ids")

local GameState = {}

local LEGACY_FUEL_POWER = {
    crude = 10,
    refined = 22,
    antimatter = 48,
}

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
        -- EHP: vit (HP), str (Move/Jump Work -> Armor & Encumbrance Mass)
        -- DPS: bat (Max Charge & Regen), acc (Accuracy -> Crit Rating)
        stats = { vit = 0, str = 0, bat = 0, acc = 0 },
        maxWeaponSlots = 1,
        stims = 2,
        hasScanner = false,
        fuelBayTier = 0,
        ship = {
            fuel = Constants.SHIP_FUEL_START,
            maxFuel = Constants.SHIP_MAX_FUEL_BASE,
        },
        weaponSlots = {
            [1] = ItemFactory.makeWeapon(seed + 11, 1, 1, false, "ranged", "gun", 1, 3.0),
        },
        equipped = {
            armor = ItemFactory.makeArmor(seed + 22, 1, 1, "light", 1, 1.4),
            grapple = ItemFactory.makeGrappleHook(seed + 55, 1, 1, false, "cable", 1, 3.0),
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

-- Ensures loaded saves have all expected fields, migrated items/fuel, and synced item IDs.
function GameState.normalizeLoaded(state)
    state.equipped = state.equipped or {}
    state.weaponSlots = state.weaponSlots or {}
    state.backpack = state.backpack or {}
    state.impound = state.impound or {}
    state.vendorStocks = state.vendorStocks or {}
    state.unlockedPortals = state.unlockedPortals or {}
    state.visited = state.visited or {}
    state.stats = state.stats or {}
    state.fuelBayTier = state.fuelBayTier or 0

    -- Remove deprecated backpack bulk limit fields cleanly
    state.maxBackpackBulk = nil
    state.backpackTier = nil

    -- Migrate legacy 3-tier ship.fuelBay to unified LY tank (ship.fuel / ship.maxFuel)
    state.ship = state.ship or {}
    local defaultMaxFuel = Constants.SHIP_MAX_FUEL_BASE + state.fuelBayTier * Constants.SHIP_FUEL_TANK_UPGRADE_STEP
    state.ship.maxFuel = math.max(Constants.SHIP_MAX_FUEL_BASE, state.ship.maxFuel or defaultMaxFuel)
    if state.ship.fuel == nil then
        local migratedLY = 0
        if type(state.ship.fuelBay) == "table" then
            for _, cell in ipairs(state.ship.fuelBay) do
                migratedLY = migratedLY + (cell.rem or LEGACY_FUEL_POWER[cell.id] or 10)
            end
        else
            migratedLY = Constants.SHIP_FUEL_START
        end
        state.ship.fuel = math.min(state.ship.maxFuel, math.max(0, migratedLY))
    end
    state.ship.fuelBay = nil
    state.ship.maxFuelBulk = nil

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
        if item.slotType == "armor" then
            local level = math.max(1, item.level or 1)
            local levelScale = math.pow(2, level / 10)
            item.mass = levelScale * Constants.MASS_BASE - Constants.MASS_BASE
            item.armorQuality = levelScale * Constants.ARMOR_QUALITY_BASE - Constants.ARMOR_QUALITY_BASE
        elseif item.slotType == "grapple" then
            if not item.pullForce then
                local pQuarter = ItemFactory.statScaleFromPower(item.power)
                item.pullForce = math.floor(Constants.GRAPPLE_BASE_PULL_FORCE * pQuarter + 0.5)
            end
            if not item.mass or item.mass <= 0 then
                item.mass = (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK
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
            local level = math.max(1, item.level or 1)
            local levelScale = math.pow(2, level / 10)
            if item.sub == "laser" then
                item.projectileType = "energy"
                item.gravityScale = 0.0
                item.drag = Constants.LASER_DRAG_COEFF
                item.linearDrag = 0
                item.projMass = Constants.LASER_MASS * levelScale
            else
                item.projectileType = "ballistic"
                item.gravityScale = 1.0
                item.drag = Constants.BALLISTIC_DRAG_COEFF
                item.linearDrag = 0
                item.projMass = Constants.BALLISTIC_MASS * levelScale
            end
            local rate = math.max(0.1, item.rate or Constants.TARGET_HIT_INTERVAL)
            local pellets = math.max(1, item.pellets or 1)
            item.energy = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * rate * levelScale
            item.energyPerShot = item.energy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
            item.energyPerProj = item.energyPerShot / pellets
            item.damage = item.energyPerProj
            item.penetration = levelScale * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE
            if not item.mass or item.mass <= 0 then
                item.mass = (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK
            end
        end
        return item
    end

    for i = 1, 3 do
        state.weaponSlots[i] = migrateItem(state.weaponSlots[i])
    end
    if not state.weaponSlots[1] then
        state.weaponSlots[1] = ItemFactory.makeWeapon((state.seed or 1) + 11, 1, 1, false, "ranged", "gun", 1, 3.0)
    end
    for _, slotName in ipairs({ "armor", "grapple", "pack" }) do
        state.equipped[slotName] = migrateItem(state.equipped[slotName])
    end
    for i = #state.backpack, 1, -1 do
        local entry = state.backpack[i]
        if entry.kind == "fuel" then
            -- Convert legacy backpack fuel canisters straight into ship tank
            local ly = entry.amount or LEGACY_FUEL_POWER[entry.fuelId] or 10
            state.ship.fuel = math.min(state.ship.maxFuel, (state.ship.fuel or 0) + ly)
            table.remove(state.backpack, i)
        elseif entry.kind == "item" then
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
