-- Creates a fresh game state, upgrades old saves safely, and ticks debt interest.
local Constants = require("src.config.constants")
local ItemsData = require("src.config.items_data")
local WeaponComponents = require("src.config.weapon_components")
local Keybinds = require("src.core.keybinds")
local ItemFactory = require("src.items.item_factory")
local ItemIds = require("src.items.item_ids")

local GameState = {}

local LEGACY_FUEL_POWER = {
    crude = 10,
    refined = 22,
    antimatter = 48,
}

-- Issues physical starter equipment. When isRespawn == true, starter items have
-- value = 0 and isStarter = true so they remain physical/droppable without allowing
-- infinite suicide-farming for virtual pixels.
function GameState.grantStarterGear(state, seed, isRespawn)
    local s = seed or state.seed or 1
    local gun = ItemFactory.makeWeapon(s + 11, 1, 1, false, "ranged", "gun", 1, 3.0)
    local armor = ItemFactory.makeArmor(s + 22, 1, 1, "light", 1, 1.4)
    local grapple = ItemFactory.makeGrappleHook(s + 55, 1, 1, false, "cable", 1, 3.0)
    local laser = ItemFactory.makeWeapon(s + 44, 1, 1, false, "ranged", "plasma", 1, 3.0)
    if isRespawn then
        for _, it in ipairs({ gun, armor, grapple, laser }) do
            it.value = 0
            it.isStarter = true
        end
    end
    state.weaponSlots = { [1] = gun }
    state.equipped = { armor = armor, grapple = grapple }
    state.backpack = { { kind = "item", item = laser } }
    state.stims = 2
end

function GameState.new(seed)
    seed = seed or (os.time() % 999999)
    local state = {
        seed = seed,
        playerId = "local_" .. tostring(seed),
        playerName = "Drifter",
        partyId = nil,
        guildId = nil,
        friends = {},
        wantedLevel = 0,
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
        weaponSlots = {},
        equipped = {},
        backpack = {},
        banks = {},
        vendorStocks = {},
        unlockedPortals = {},
        visited = { ["0,0"] = true },
        keybinds = Keybinds.defaults(),
        grappleMigrated = true,
        campaignGuideStep = 1,
        victory = false,
        bossDefeated = false,
        lastDeathReport = nil,
    }
    GameState.grantStarterGear(state, seed, false)
    return state
end

-- Ensures loaded saves have all expected fields, migrated items/fuel, and synced item IDs.
function GameState.normalizeLoaded(state)
    state.equipped = state.equipped or {}
    state.weaponSlots = state.weaponSlots or {}
    state.backpack = state.backpack or {}
    state.banks = state.banks or {}
    state.friends = state.friends or {}
    state.playerId = state.playerId or ("local_" .. tostring(state.seed or 1))
    state.playerName = state.playerName or "Drifter"
    state.wantedLevel = state.wantedLevel or 0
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

    if state.campaignGuideStep == nil then
        local visitedCount = 0
        for _ in pairs(state.visited) do visitedCount = visitedCount + 1 end
        if (state.level or 1) > 1 or visitedCount > 1 then
            state.campaignGuideStep = 0
        else
            state.campaignGuideStep = 1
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
            local weightScale = (item.weightRoll or Constants.GEAR_RANDOM_ROLL_MEAN) / Constants.GEAR_RANDOM_ROLL_MEAN
            item.mass = (levelScale * Constants.MASS_BASE - Constants.MASS_BASE) * weightScale
            item.armorQuality = levelScale * Constants.ARMOR_QUALITY_BASE - Constants.ARMOR_QUALITY_BASE
            item.bonusArmorQuality = item.armorQuality
        elseif item.slotType == "grapple" then
            if not item.pullForce then
                local pQuarter = ItemFactory.statScaleFromPower(item.power)
                item.pullForce = math.floor(Constants.GRAPPLE_BASE_PULL_FORCE * pQuarter + 0.5)
            end
            if not item.mass or item.mass <= 0 then
                item.mass = (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK
            end
            if not item.hookMass or item.hookMass <= 0 then
                item.hookMass = math.max(Constants.GRAPPLE_HOOK_MIN_MASS, item.mass * Constants.GRAPPLE_HOOK_MASS_RATIO)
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
            if item.sub == "laser" then
                item.sub = "plasma"
            end
            local VALID_SUBS = {
                gun = true, plasma = true, laser_beam = true, ricochet = true,
                grenade = true, rocket = true, homing = true, mine = true,
            }
            if not VALID_SUBS[item.sub] then
                item.sub = "gun"
            end
            local level = math.max(1, item.level or 1)
            local levelScale = math.pow(2, level / 10)
            local tmpl = ItemsData.RANGED_BY_SUB and ItemsData.RANGED_BY_SUB[item.sub]
            if tmpl and not item.components then
                item.components = WeaponComponents.cloneComponents(tmpl.components)
                item.weaponTags = WeaponComponents.cloneTags(tmpl.weaponTags)
            end
            if item.sub == "laser_beam" then
                local drawScale = (item.drawRoll or Constants.GEAR_RANDOM_ROLL_MEAN) / Constants.GEAR_RANDOM_ROLL_MEAN
                local focusScale = (item.focusRoll or Constants.GEAR_RANDOM_ROLL_MEAN) / Constants.GEAR_RANDOM_ROLL_MEAN
                item.projectileType = "beam"
                item.continuous = true
                item.gravityScale = 0.0
                item.drag = 0
                item.linearDrag = 0
                item.projMass = 0
                item.chargePerSec = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * Constants.LASER_BEAM_CHARGE_MULT * levelScale * drawScale
                item.energy = item.chargePerSec
                item.chargeCost = item.energy
                item.energyPerShot = item.chargePerSec * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE) * Constants.LASER_BEAM_EFFICIENCY
                item.muzzleDamage = item.energyPerShot
                item.energyPerProj = item.energyPerShot
                item.damage = item.energyPerShot
                item.beamWindup = Constants.LASER_BEAM_WINDUP
                item.beamAtten = Constants.LASER_BEAM_ATTENUATION / focusScale
                item.penetration = levelScale * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE
                item.bonusPenetration = item.penetration
                if not item.mass or item.mass <= 0 then
                    item.mass = (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK
                end
            elseif item.sub == "plasma" then
                local drawScale = (item.drawRoll or Constants.GEAR_RANDOM_ROLL_MEAN) / Constants.GEAR_RANDOM_ROLL_MEAN
                local projMassScale = (item.projMassRoll or Constants.GEAR_RANDOM_ROLL_MEAN) / Constants.GEAR_RANDOM_ROLL_MEAN
                item.projectileType = "energy"
                item.gravityScale = 0.0
                item.drag = Constants.LASER_DRAG_COEFF
                item.linearDrag = 0
                item.projMass = Constants.LASER_MASS * levelScale * projMassScale
                local rate = math.max(0.1, item.rate or Constants.TARGET_HIT_INTERVAL)
                local pellets = math.max(1, item.pellets or 1)
                item.windupFraction = Constants.WEAPON_WINDUP_FRACTION
                item.recoveryFraction = Constants.WEAPON_RECOVERY_FRACTION
                item.energy = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * rate * levelScale * drawScale
                item.chargeCost = item.energy
                item.energyPerShot = item.energy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
                item.muzzleDamage = item.energyPerShot
                item.energyPerProj = item.energyPerShot / pellets
                item.damage = item.energyPerProj
                item.penetration = levelScale * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE
                item.bonusPenetration = item.penetration
                if not item.mass or item.mass <= 0 then
                    item.mass = (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK
                end
            elseif item.sub == "gun" then
                local drawScale = (item.drawRoll or Constants.GEAR_RANDOM_ROLL_MEAN) / Constants.GEAR_RANDOM_ROLL_MEAN
                local projMassScale = (item.projMassRoll or Constants.GEAR_RANDOM_ROLL_MEAN) / Constants.GEAR_RANDOM_ROLL_MEAN
                item.projectileType = "ballistic"
                item.gravityScale = 1.0
                item.drag = Constants.BALLISTIC_DRAG_COEFF
                item.linearDrag = 0
                item.projMass = Constants.BALLISTIC_MASS * levelScale * projMassScale
                local rate = math.max(0.1, item.rate or Constants.TARGET_HIT_INTERVAL)
                local pellets = math.max(1, item.pellets or 1)
                item.windupFraction = item.windupFraction or Constants.WEAPON_WINDUP_FRACTION
                item.recoveryFraction = item.recoveryFraction or Constants.WEAPON_RECOVERY_FRACTION
                item.energy = (Constants.CHARGE_BASE / Constants.AVERAGE_FIGHT_DURATION) * rate * levelScale * drawScale
                item.chargeCost = item.energy
                item.energyPerShot = item.energy * (Constants.JOULES_PER_CHARGE * Constants.DAMAGE_PER_JOULE)
                item.muzzleDamage = item.energyPerShot
                item.energyPerProj = item.energyPerShot / pellets
                item.damage = item.energyPerProj
                item.penetration = levelScale * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE
                item.bonusPenetration = item.penetration
                if not item.mass or item.mass <= 0 then
                    item.mass = (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK
                end
            else
                -- Preserve randomized physics properties on ricochet / grenade / rocket / homing / mine
                if tmpl then
                    item.windupFraction = item.windupFraction or tmpl.windupFraction
                    item.recoveryFraction = item.recoveryFraction or tmpl.recoveryFraction
                    item.tradeoffMassMult = item.tradeoffMassMult or tmpl.tradeoffMassMult
                    if tmpl.components and tmpl.components.thruster then
                        item.launchEnergyShare = item.launchEnergyShare or tmpl.components.thruster.launchShare
                        item.gyroLiftRatio = item.gyroLiftRatio or tmpl.components.thruster.gyroLiftRatio
                        item.accelRocket = (tmpl.components.thruster.accelSpeedScaling == true) or nil
                    end
                    if tmpl.components and tmpl.components.explosive then
                        item.detonateOnSolid = (item.detonateOnSolid ~= nil) and item.detonateOnSolid or tmpl.detonateOnSolid
                        item.detonateOnCreature = (item.detonateOnCreature ~= nil) and item.detonateOnCreature or tmpl.detonateOnCreature
                        item.shootable = (item.shootable ~= nil) and item.shootable or tmpl.shootable
                    end
                end
                if item.sub == "rocket" then
                    item.gravityScale = 0.0
                    item.drag = 0
                    item.spread = 0.008
                end
                item.penetration = levelScale * Constants.PENETRATION_BASE - Constants.PENETRATION_BASE
                if not item.mass or item.mass <= 0 then
                    item.mass = (item.bulk or 2) * Constants.ITEM_MASS_PER_BULK
                end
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
    -- Migrate any legacy impound entries into Aegis Central Hub Bank ("0,0") and remove impound.
    if state.impound then
        state.banks["0,0"] = state.banks["0,0"] or {}
        for i = 1, #state.impound do
            local entry = state.impound[i]
            if entry and entry.item then
                local migrated = migrateItem(entry.item)
                if migrated then
                    state.banks["0,0"][#state.banks["0,0"] + 1] = { kind = "item", item = migrated }
                end
            end
        end
        state.impound = nil
    end
    for _, entries in pairs(state.banks) do
        for i = #entries, 1, -1 do
            local entry = entries[i]
            if entry and entry.kind == "item" then
                local migrated = migrateItem(entry.item)
                if not migrated then
                    table.remove(entries, i)
                else
                    entry.item = migrated
                end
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
