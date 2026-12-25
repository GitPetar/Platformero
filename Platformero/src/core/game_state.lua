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
        -- DPS: bat (Battery -> Shot Energy), acc (Accuracy -> Crit Rating)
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
            [1] = ItemFactory.makeWeapon(seed + 11, 1, 1, false, "ranged", "pistol"),
        },
        equipped = {
            armor = ItemFactory.makeArmor(seed + 22, 1, 1, "light"),
            tech = ItemFactory.makeTech(seed + 33, 1, 1),
            grapple = ItemFactory.makeGrappleHook(seed + 55, 1, 1, false, "cable"),
        },
        backpack = {
            { kind = "item", item = ItemFactory.makeWeapon(seed + 44, 1, 1, false, "melee", "sword") },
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

-- Ensures loaded saves have all expected fields, migrated v0.8.0 stats, and synced item IDs.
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
    state.stats.bat = state.stats.bat ~= nil and state.stats.bat or (state.stats.pwr or state.stats.cap or 0)
    state.stats.acc = state.stats.acc ~= nil and state.stats.acc or 0

    Keybinds.ensure(state)
    if state.grappleMigrated == nil then
        state.grappleMigrated = true
        if not state.equipped.grapple then
            state.equipped.grapple = ItemFactory.makeGrappleHook((state.seed or 1) + 55, 1, 1, false, "cable")
        end
    end

    for i = 1, 3 do
        if state.weaponSlots[i] then
            ItemIds.syncAtLeast(state.weaponSlots[i].id)
        end
    end
    for _, slotName in ipairs({ "armor", "tech", "grapple" }) do
        if state.equipped[slotName] then
            ItemIds.syncAtLeast(state.equipped[slotName].id)
        end
    end
    for _, entry in ipairs(state.backpack) do
        if entry.kind == "item" and entry.item then
            ItemIds.syncAtLeast(entry.item.id)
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
