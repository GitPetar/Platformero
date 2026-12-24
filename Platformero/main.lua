local Data = require("data")
local Galaxy = require("galaxy")
local World = require("world")
local Entities = require("entities")

local assets, state, player, ctx
local uiTab = "map" -- "map" | "cargo" | "hub" | "qol"
local invOpen = false
local pauseOpen = false
local deathModal = false
local titleOpen = false
local hubOverlay = nil -- nil | "map" | "med" | "depot" | "qol"
local savedPreview = nil
local toastMsg, toastTimer = "", 0
local saveTimer = 0
local smokeMode, smokeFrames, shotMode, previewMode, noSave = false, 0, false, false, false
local musicMuted, activeMusicKey = false, nil

-- UI & Hub interaction layout constants (zero magic numbers)
local STAR_BG_COUNT = 70
local TITLE_PANEL_W, TITLE_PANEL_H = 460, 350
local TITLE_BTN_W, TITLE_BTN_H, TITLE_BTN_GAP = 320, 38, 48
local PAUSE_PANEL_W, PAUSE_PANEL_H = 300, 346
local PAUSE_BTN_W, PAUSE_BTN_H, PAUSE_BTN_GAP = 200, 34, 42
local HUB_TERM_DX, HUB_TERM_DY = 54, 64
local HUB_DOOR_DX, HUB_DOOR_DY = 52, 64
local HUB_LIFT_CALL_DX = 76
local HUB_PLAYER_HALF_PAD = 14
local HUB_LIFT_STAND_TOL = 14
local STIM_COST = 55
local CRATE_COST = 240

-- Star map camera
local mapCX, mapCY, mapZoom = 0, 0, 5.2
local selectedNode = nil
local mapDragging, dragLastX, dragLastY = false, 0, 0
local buttons = {}

local function updateMusic()
    if not assets or not assets.music or not love.audio then return end
    local want = (not musicMuted and state and state.location == "planet" and not titleOpen) and "world" or (not musicMuted and "hub" or nil)
    if want == activeMusicKey then return end
    if activeMusicKey and assets.music[activeMusicKey] then
        assets.music[activeMusicKey]:stop()
    end
    activeMusicKey = want
    if want and assets.music[want] then
        assets.music[want]:play()
    end
end

local function toast(msg)
    toastMsg = msg
    toastTimer = 3.2
end

-- Simple pure-Lua serializer for tiny auto-save files (< 4 KB!)
local function serialize(v, indent)
    local t = type(v)
    if t == "number" then return tostring(v)
    elseif t == "boolean" then return v and "true" or "false"
    elseif t == "string" then return string.format("%q", v)
    elseif t == "table" then
        local out = { "{" }
        local nextI = 1
        local isArr = true
        for k, _ in pairs(v) do
            if k ~= nextI then isArr = false break end
            nextI = nextI + 1
        end
        if isArr then
            for i = 1, #v do out[#out + 1] = serialize(v[i]) .. "," end
        else
            for k, val in pairs(v) do
                if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                    out[#out + 1] = k .. "=" .. serialize(val) .. ","
                else
                    out[#out + 1] = "[" .. serialize(k) .. "]=" .. serialize(val) .. ","
                end
            end
        end
        out[#out + 1] = "}"
        return table.concat(out)
    end
    return "nil"
end

local function saveGame()
    if not love.filesystem or smokeMode or noSave then return false end -- never touch the real save in test/smoke/shot runs
    local ok = love.filesystem.write("savegame.lua", "return " .. serialize(state))
    return ok
end

local function loadGame()
    if not love.filesystem or not love.filesystem.getInfo("savegame.lua") then return nil end
    local str = love.filesystem.read("savegame.lua")
    if not str then return nil end
    local fn = load(str, "savegame", "t", {})
    if not fn then return nil end
    local ok, tbl = pcall(fn)
    if ok and type(tbl) == "table" and tbl.seed then return tbl end
    return nil
end

local function newGameState(seed)
    seed = seed or (os.time() % 999999)
    local s = {
        seed = seed,
        currentNodeKey = "0,0",
        location = "hub", -- "hub" | "ship" | "planet"
        pixels = 180,
        debt = 0,
        gameTime = 0,
        nextInterestTime = 60,
        level = 1, xp = 0, xpNext = 100, statPoints = 0,
        stats = { vit = 0, cap = 0, pwr = 0, agi = 0 },
        maxWeaponSlots = 1, -- Start with 1 weapon slot; buy up to 3!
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
            [1] = Data.makeWeapon(seed + 11, 1, 1, false, "ranged", "pistol"),
        },
        equipped = {
            armor = Data.makeArmor(seed + 22, 1, 1),
            tech = Data.makeTech(seed + 33, 1, 1),
        },
        backpack = {
            { kind = "item", item = Data.makeWeapon(seed + 44, 1, 1, false, "melee", "sword") },
        },
        impound = {},
        unlockedPortals = {}, -- [nodeKey] = { surf_1 = true, ... }
        victory = false,
        bossDefeated = false,
        lastDeathReport = nil,
    }
    return s
end

local function inWalkableWorld()
    return ctx ~= nil and (state.location == "planet" or (state.location == "hub" and hubOverlay == nil))
end

local function enterHub(spawnMode)
    local node = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    local w = World.generateHub(node, assets)
    ctx = {
        world = w,
        enemies = {},
        projectiles = {},
        particles = {},
        texts = {},
        loot = {},
        unlocked = {},
        onToast = toast,
        onAutoSave = saveGame,
    }
    Entities.recalcStats(state, player)
    local sp = (spawnMode == "med" and w.medSpawn) or w.dockSpawn
    player.x = sp.x
    player.y = sp.y
    player.vx, player.vy = 0, 0
    player.hp = player.maxHP
    player.energy = player.maxEnergy
    player.facing = 1
    state.location = "hub"
    hubOverlay = nil
    invOpen = false
    mapCX, mapCY = node.x, node.y
    selectedNode = node
end

local function activateState(s, shouldSave)
    state = s
    if state.weaponSlots[1] then Data.syncNextId(state.weaponSlots[1].id) end
    player = Entities.newPlayer(state)
    ctx = nil
    invOpen, pauseOpen, deathModal, titleOpen = false, false, false, false
    hubOverlay = nil
    uiTab = "map"
    local cur = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    mapCX, mapCY = cur.x, cur.y
    selectedNode = cur
    if cur.kind == "hub" then
        enterHub("dock")
    else
        state.location = "ship"
    end
    if shouldSave then saveGame() end
end

local function applyInterestTick()
    while state.gameTime >= state.nextInterestTime do
        state.nextInterestTime = state.nextInterestTime + 60
        if state.debt > 0 then
            local add = math.max(5, math.ceil(state.debt * 0.05))
            state.debt = state.debt + add
            toast("CORP CREDIT: +5% Interest (+" .. add .. " px Debt)")
            Data.playSfx(assets, "cash")
        end
    end
end

local function beamDown(portalId)
    local node = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    if node.kind ~= "planet" then toast("Cannot beam down to a station."); return end
    local w = World.generate(node, assets)
    state.unlockedPortals[node.key] = state.unlockedPortals[node.key] or {}
    state.unlockedPortals[node.key]["surf_1"] = true

    local spawn = w.portals[1]
    if portalId then
        for _, p in ipairs(w.portals) do
            if p.id == portalId and state.unlockedPortals[node.key][p.id] then
                spawn = p
                break
            end
        end
    end

    ctx = {
        world = w,
        enemies = Entities.populatePlanet(w, node),
        projectiles = {},
        particles = {},
        texts = {},
        loot = {},
        unlocked = state.unlockedPortals[node.key],
        onToast = toast,
        onAutoSave = saveGame,
        onDeath = function(report)
            enterHub("med")
            deathModal = true
            saveGame()
        end,
    }
    Entities.recalcStats(state, player)
    player.x = spawn.x
    player.y = spawn.y - 2
    player.vx, player.vy = 0, 0
    player.hp = player.maxHP
    player.energy = player.maxEnergy
    state.location = "planet"
    invOpen = false
    deathModal = false
    Data.playSfx(assets, "portal")
    toast("Beamed down to " .. node.name .. " (" .. spawn.label .. ")")
    saveGame()
end

local function beamUp()
    if state.location ~= "planet" then return end
    local node = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    state.location = node.kind == "hub" and "hub" or "ship"
    ctx = nil
    invOpen = false
    uiTab = "map"
    mapCX, mapCY = node.x, node.y
    selectedNode = node
    Data.playSfx(assets, "portal")
    toast("Beamed up to Ship Orbit.")
    saveGame()
end

local function warpTo(node)
    if not node then return end
    local cur = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    if node.key == cur.key then toast("Already at " .. node.name); return end
    local d = Galaxy.dist(cur.x, cur.y, node.x, node.y)
    if not Galaxy.consumeFuel(state.ship, d) then
        toast(string.format("Insufficient Fuel! Need %.1f LY, have %.1f LY.", d, Galaxy.fuelBayPower(state.ship)))
        return
    end
    state.currentNodeKey = node.key
    state.gameTime = state.gameTime + d * 4.0 -- Travel advances in-game time -> ticks debt interest!
    applyInterestTick()
    mapCX, mapCY = node.x, node.y
    selectedNode = node
    if node.kind == "hub" then
        enterHub("dock")
    else
        state.location = "ship"
        ctx = nil
        hubOverlay = nil
        uiTab = "map"
    end
    Data.playSfx(assets, "portal")
    toast(string.format("Warped %.1f LY to %s", d, node.name))
    saveGame()
end

local function emergencyTow()
    local cur = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    local hub, d = Galaxy.nearestHub(state.seed, cur.x, cur.y)
    local fee = math.floor(100 + d * 10)
    state.debt = state.debt + fee
    state.currentNodeKey = hub.key
    state.gameTime = state.gameTime + d * 6.0 + 30
    applyInterestTick()
    enterHub("dock")
    Data.playSfx(assets, "cash")
    toast(string.format("Emergency Tow to %s! +%d px added to Debt.", hub.name, fee))
    saveGame()
end

-- Simple UI button registry (cleared each draw)
local function addBtn(id, x, y, w, h, label, fn, bg, enabled)
    if enabled == nil then enabled = true end
    buttons[#buttons + 1] = { id = id, x = x, y = y, w = w, h = h, fn = enabled and fn or nil }
    local mx, my = love.mouse.getPosition()
    local hover = enabled and mx >= x and mx <= x + w and my >= y and my <= y + h
    if bg then
        love.graphics.setColor(bg[1], bg[2], bg[3], enabled and (hover and 1 or 0.85) or 0.35)
    else
        love.graphics.setColor(hover and {0.26, 0.42, 0.58, 0.95} or {0.16, 0.24, 0.34, 0.9})
    end
    love.graphics.rectangle("fill", x, y, w, h, 4, 4)
    love.graphics.setColor(enabled and {0.58, 0.78, 0.94, 0.9} or {0.4, 0.4, 0.45, 0.6})
    love.graphics.rectangle("line", x, y, w, h, 4, 4)
    love.graphics.setColor(enabled and {0.95, 0.98, 1, 1} or {0.55, 0.58, 0.62, 1})
    love.graphics.printf(label, x + 4, y + math.floor(h * 0.5) - 7, w - 8, "center")
end

-- Automated Headless Test Suite (--test)
local function runSelfTests()
    local function assertT(cond, msg)
        if not cond then error("TEST FAIL: " .. msg) end
    end
    print("STARSTRIDER headless self-test starting...")

    -- 1. Galaxy superposition & landmarks
    local hub = Galaxy.collapseCell(1234, 0, 0)
    assertT(hub.kind == "hub" and hub.isCentral, "Central Hub missing")
    local omega = Galaxy.collapseCell(1234, 8, 6)
    assertT(omega.isOmega and omega.threat == 5, "Omega Final Boss world missing")
    local nh, dist = Galaxy.nearestHub(1234, 68, 51)
    assertT(nh and nh.kind == "hub" and dist > 0, "nearestHub failed")

    -- 2. 3 Fuel types & Bulk capacity
    local ship = { maxFuelBulk = 6, fuelBay = {} }
    assertT(Galaxy.addFuelToBay(ship, "crude") == true, "crude should fit (4/6)")
    assertT(Galaxy.addFuelToBay(ship, "crude") == false, "second crude must overflow (8/6)")
    assertT(Galaxy.addFuelToBay(ship, "refined") == true, "refined should fit (6/6)")
    assertT(Galaxy.fuelBayPower(ship) == 32, "fuel power sum mismatch")
    assertT(Galaxy.consumeFuel(ship, 20) == true, "consumeFuel failed")
    assertT(Galaxy.fuelBayPower(ship) == 12, "remaining power mismatch after burn")

    -- 3. Procedural weapons + 1.5s swap + 1..3 slots
    state = newGameState(4242)
    player = Entities.newPlayer(state)
    assertT(state.maxWeaponSlots == 1, "Must start with 1 weapon slot")
    state.maxWeaponSlots = 3
    state.weaponSlots[2] = Data.makeWeapon(99, 2, 3, false, "melee", "sword")
    assertT(Entities.requestSwap(state, player, 2, nil) == true, "Swap to slot 2 failed")
    assertT(player.swapTimer == 1.50, "Swap timer must be 1.5s")

    -- 4. Wrapping planet generation & math
    local w = World.generate(omega, nil)
    assertT(#w.portals >= 6, "Expected surface + mid + deep portals")
    assertT(w.bossSpawn and w.bossSpawn.isOmega, "Omega boss spawn missing")
    assertT(math.abs(World.shortestDX(10, World.PIX_W - 10) - 20) < 0.01, "Wrapping shortestDX bug")
    local enemies = Entities.populatePlanet(w, omega)
    local foundBoss = false
    for _, e in ipairs(enemies) do if e.isOmega then foundBoss = true end end
    assertT(foundBoss, "Sovereign Architect final boss did not spawn")

    -- 5. Death -> Hospital -> Debt -> 50% Reclamation Impound + distance fee + Loaner weapon
    state.currentNodeKey = omega.key
    state.pixels = 20
    local origVal = state.weaponSlots[1].value
    local rep = Entities.handleDeath(state, player, nil, nil)
    assertT(rep.distLY > 0, "Death distance should be > 0")
    assertT(state.debt >= 130, "Medical shortfall should put player in debt")
    assertT(#state.impound >= 1, "Lost gear must move to impound")
    assertT(state.impound[1].baseHalf == math.floor(origVal * 0.5), "Reclamation must be 50% base value")
    assertT(state.impound[1].deliveryFee > 0, "Delivery fee must scale with distance")
    local loaner = Data.makeWeapon(555, 1, 1, true, "ranged", "pistol")
    assertT(loaner.isLoaner and loaner.value == 0, "Loaner weapon flag invalid")

    -- 6. Debt interest tick
    local beforeDebt = state.debt
    state.gameTime = state.nextInterestTime + 1
    applyInterestTick()
    assertT(state.debt > beforeDebt, "Debt interest did not tick")

    -- 7. XP level-up
    Entities.grantXP(state, player, 250, nil, nil)
    assertT(state.level >= 2 and state.statPoints >= 2, "XP level-up failed")

    -- 8. Auto-save serializer roundtrip
    local raw = "return " .. serialize(state)
    local fn = load(raw, "rt", "t", {})
    assertT(fn ~= nil, "Serialized save failed to parse")
    local loaded = fn()
    assertT(loaded.seed == state.seed and loaded.debt == state.debt and loaded.level == state.level, "Save roundtrip mismatch")

    -- 9. Hub multi-room interior, door toggle, and diagonal stair collision
    local hw = World.generateHub(hub0, nil)
    assertT(hw.isHub and #hw.doors == 7 and #hw.terminals == 5 and hw.elevator ~= nil, "Hub interior structure invalid")
    local d0 = hw.doors[1]
    assertT(World.isSolid(hw, d0.tx, d0.tyTop), "Hub door should start closed/solid")
    World.toggleDoor(hw, d0)
    assertT(not World.isSolid(hw, d0.tx, d0.tyTop), "Hub door should be non-solid when open")
    World.toggleDoor(hw, d0)
    assertT(World.isSolid(hw, d0.tx, d0.tyTop), "Hub door should be solid when closed again")
    local se = { x = (158 + 0.8) * World.TILE, y = 34 * World.TILE, vx = -220, vy = 0, w = 24, h = 52, onGround = false }
    for _ = 1, 10 do World.moveAndCollide(hw, se, 0.05, false) end
    assertT(se.y < 33 * World.TILE and se.onGround, "Stair climb failed on STAIR_L")

    print("ALL TESTS PASSED")
    love.event.quit(0)
end

function love.load(arg)
    local isTest = false
    for _, v in ipairs(arg or {}) do
        if v == "--test" then isTest = true; noSave = true end
        if v == "--smoke-render" then smokeMode = true end; if v == "--shot" then smokeMode = true; shotMode = true end
        if v == "--preview-shots" then smokeMode = true; previewMode = true; noSave = true end
    end

    if isTest then
        runSelfTests()
        return
    end

    assets = Data.buildAssets()
    savedPreview = loadGame()
    if smokeMode then
        local initState = savedPreview or newGameState()
        initState.currentNodeKey = "0,0"
        initState.location = "hub"
        activateState(initState, false)
        if shotMode then hubOverlay = "map" end
    else
        state = nil
        titleOpen = true
    end
end

function love.quit()
    if state and not titleOpen then saveGame() end
end

local origErrHandler = love.errorhandler
function love.errorhandler(msg)
    if smokeMode then
        io.stderr:write(debug.traceback("SMOKE ERROR: " .. tostring(msg), 2) .. "\n")
        return function() return 1 end
    end
    return origErrHandler(msg)
end

local function findNearestHubStop(el, py)
    local best, bd = 1, math.huge
    for i, sy in ipairs(el.stops) do
        local d = math.abs(py - sy)
        if d < bd then best, bd = i, d end
    end
    return best, bd
end

local function handleInteract()
    if not inWalkableWorld() or invOpen then return end

    -- Hub Station interactions: doors, turbolift, and room terminals
    if ctx.world.isHub then
        local w = ctx.world
        for _, d in ipairs(w.doors or {}) do
            local dcx = (d.tx + 0.5) * World.TILE
            local dcy = (d.tyTop + 1.5) * World.TILE
            if math.abs(player.x - dcx) < HUB_DOOR_DX and math.abs((player.y - 24) - dcy) < HUB_DOOR_DY then
                if d.open and math.abs(player.x - dcx) < player.w * 0.5 + HUB_PLAYER_HALF_PAD then
                    toast("Step clear of the doorway to close it.")
                else
                    World.toggleDoor(w, d)
                    Data.playSfx(assets, "swap")
                end
                return
            end
        end

        if w.elevator then
            local el = w.elevator
            if math.abs(player.x - el.x) <= el.w * 0.5 and math.abs(player.y - el.y) <= HUB_LIFT_STAND_TOL then
                el.stopIdx = (el.stopIdx % #el.stops) + 1
                Data.playSfx(assets, "swap")
                toast("Turbolift -> " .. el.names[el.stopIdx])
                return
            end
            local ns, nd = findNearestHubStop(el, player.y)
            if math.abs(player.x - el.x) <= el.w * 0.5 + HUB_LIFT_CALL_DX and nd < 40 then
                el.stopIdx = ns
                Data.playSfx(assets, "swap")
                toast("Calling Turbolift to " .. el.names[ns] .. "...")
                return
            end
        end

        for _, t in ipairs(w.terminals or {}) do
            if math.abs(player.x - t.x) < HUB_TERM_DX and math.abs(player.y - t.y) < HUB_TERM_DY then
                if t.id == "cargo" then
                    invOpen = true
                elseif t.id == "med" then
                    player.hp = player.maxHP
                    player.energy = player.maxEnergy
                    hubOverlay = "med"
                    toast("Vitals restored to 100%.")
                else
                    hubOverlay = t.id
                end
                Data.playSfx(assets, "portal")
                return
            end
        end
        return
    end

    -- Nearby loot pickup
    for i = #ctx.loot, 1, -1 do
        local l = ctx.loot[i]
        local dx = World.shortestDX(l.x, player.x)
        if math.abs(dx) < 48 and math.abs(l.y - (player.y - 16)) < 56 then
            if l.payload.kind == "item" then
                local ok, err = Entities.tryAddToBackpack(state, l.payload)
                if ok then
                    toast("Picked up: " .. l.payload.item.name)
                    Data.playSfx(assets, "cash")
                    table.remove(ctx.loot, i)
                else toast(err) end
                return
            elseif l.payload.kind == "fuel" then
                local ok, err = Entities.tryAddToBackpack(state, l.payload)
                if ok then
                    local fd = Data.FUEL_BY_ID[l.payload.fuelId]
                    toast("Picked up: " .. fd.short .. " (" .. fd.bulk .. " Bulk)")
                    Data.playSfx(assets, "cash")
                    table.remove(ctx.loot, i)
                else toast(err) end
                return
            end
        end
    end

    -- Chests
    for _, c in ipairs(ctx.world.chests) do
        if not c.opened and math.abs(World.shortestDX(c.x, player.x)) < 48 and math.abs(c.y - player.y) < 52 then
            Entities.openChest(ctx, state, c, assets)
            toast("Opened Supply Cache!")
            return
        end
    end

    -- Beam Portals
    for _, p in ipairs(ctx.world.portals) do
        if math.abs(World.shortestDX(p.x, player.x)) < 52 and math.abs(p.y - player.y) < 76 then
            if not ctx.unlocked[p.id] then
                ctx.unlocked[p.id] = true
                Data.playSfx(assets, "portal")
                toast("Portal Unlocked: " .. p.label .. " (Press E again to Beam Up)")
                saveGame()
            else
                beamUp()
            end
            return
        end
    end
end

function love.keypressed(key)
    if titleOpen then
        if key == "escape" and state then titleOpen = false end
        return
    end
    if key == "m" then
        musicMuted = not musicMuted
        updateMusic()
        toast("Music: " .. (musicMuted and "OFF" or "ON"))
        return
    end
    if key == "f5" then
        saveGame(); toast("Game Saved."); return
    end
    if key == "escape" then
        if invOpen then invOpen = false
        elseif hubOverlay then hubOverlay = nil
        elseif deathModal then deathModal = false
        else pauseOpen = not pauseOpen end
        return
    end
    if pauseOpen then return end

    if key == "tab" or key == "i" then
        if state.location == "planet" or state.location == "hub" then
            if not invOpen then hubOverlay = nil end
            invOpen = not invOpen
        else
            uiTab = uiTab == "cargo" and "map" or "cargo"
        end
        return
    end

    if inWalkableWorld() and not invOpen then
        if ctx.world.isHub and ctx.world.elevator then
            local el = ctx.world.elevator
            if math.abs(player.x - el.x) <= el.w * 0.5 and math.abs(player.y - el.y) <= HUB_LIFT_STAND_TOL then
                if key == "w" or key == "up" then
                    if el.stopIdx > 1 then
                        el.stopIdx = el.stopIdx - 1
                        Data.playSfx(assets, "swap")
                        toast("Turbolift -> " .. el.names[el.stopIdx])
                    end
                    return
                elseif key == "s" or key == "down" then
                    if el.stopIdx < #el.stops then
                        el.stopIdx = el.stopIdx + 1
                        Data.playSfx(assets, "swap")
                        toast("Turbolift -> " .. el.names[el.stopIdx])
                    end
                    return
                end
            end
        end
        if key == "e" then handleInteract()
        elseif key == "h" then
            if state.stims > 0 and player.hp < player.maxHP then
                state.stims = state.stims - 1
                player.hp = math.min(player.maxHP, player.hp + math.floor(player.maxHP * 0.45))
                toast("Used Health Stim!")
                Data.playSfx(assets, "cash")
            end
        elseif key == "1" then Entities.requestSwap(state, player, 1, assets)
        elseif key == "2" then Entities.requestSwap(state, player, 2, assets)
        elseif key == "3" then Entities.requestSwap(state, player, 3, assets)
        elseif key == "q" and state.maxWeaponSlots > 1 then
            local nxt = (player.pendingSlot or player.activeSlot) % state.maxWeaponSlots + 1
            Entities.requestSwap(state, player, nxt, assets)
        elseif key == "space" or key == "w" or key == "up" then
            player._jumpQueued = true
        end
    end
end

function love.mousepressed(x, y, btn)
    if btn == 1 then
        for _, b in ipairs(buttons) do
            if x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then
                if b.fn then b.fn() end
                return
            end
        end
        if titleOpen or not state then return end
        -- Star Map selection & drag
        local mapActive = (state.location == "ship" and uiTab == "map") or (state.location == "hub" and hubOverlay == "map")
        if mapActive and not pauseOpen and not deathModal and not invOpen then
            local sw, sh = love.graphics.getDimensions()
            local rx, ry, rw, rh = 24, 118, sw - 390, sh - 148
            if x >= rx and x <= rx + rw and y >= ry and y <= ry + rh then
                local cx, cy = rx + rw * 0.5, ry + rh * 0.5
                local wx = mapCX + (x - cx) / mapZoom
                local wy = mapCY + (y - cy) / mapZoom
                local nodes = Galaxy.queryRegion(state.seed, wx - 12, wy - 12, wx + 12, wy + 12)
                local best, bd = nil, 2.8
                for _, n in ipairs(nodes) do
                    local d = Galaxy.dist(n.x, n.y, wx, wy)
                    if d < bd then best, bd = n, d end
                end
                if best then selectedNode = best end
                mapDragging, dragLastX, dragLastY = true, x, y
            end
        end
    end
end

function love.mousereleased(x, y, btn)
    if btn == 1 then mapDragging = false end
end

function love.mousemoved(x, y)
    if mapDragging then
        mapCX = mapCX - (x - dragLastX) / mapZoom
        mapCY = mapCY - (y - dragLastY) / mapZoom
        dragLastX, dragLastY = x, y
    end
end

function love.wheelmoved(wx, wy)
    if titleOpen or not state then return end
    local mapActive = (state.location == "ship" and uiTab == "map") or (state.location == "hub" and hubOverlay == "map")
    if mapActive and not pauseOpen and not deathModal and not invOpen then
        mapZoom = math.max(1.8, math.min(14, mapZoom * (wy > 0 and 1.15 or 0.87)))
    end
end

function love.update(dt)
    dt = math.min(0.05, dt)
    if toastTimer > 0 then toastTimer = toastTimer - dt end
    if not smokeMode then updateMusic() end
    if titleOpen or not state then return end

    if not pauseOpen and not deathModal then
        state.gameTime = state.gameTime + dt
        applyInterestTick()
        saveTimer = saveTimer + dt
        if saveTimer >= 25 then saveTimer = 0; saveGame() end
    end

    if inWalkableWorld() and not invOpen and not pauseOpen and not deathModal then
        if ctx.world.isHub then World.updateHub(ctx.world, player, dt) end
        local sw, sh = love.graphics.getDimensions()
        local mx, my = love.mouse.getPosition()
        local aimAngle = math.atan2(my - (sh * 0.5 - 8), mx - sw * 0.5)
        local input = {
            left = love.keyboard.isDown("a", "left"),
            right = love.keyboard.isDown("d", "right"),
            down = love.keyboard.isDown("s", "down"),
            jumpPressed = player._jumpQueued,
            jumpHeld = love.keyboard.isDown("space", "w", "up"),
            dash = love.keyboard.isDown("lshift", "rshift"),
            fire = not ctx.world.isHub and love.mouse.isDown(1),
            alt = not ctx.world.isHub and love.mouse.isDown(2),
            aimAngle = aimAngle,
        }
        player._jumpQueued = false
        Entities.update(ctx, state, player, dt, input, assets)
    end

    if smokeMode then
        smokeFrames = smokeFrames + 1
        if previewMode then
            if smokeFrames == 2 then
                love.graphics.captureScreenshot("preview_hub.png")
            elseif smokeFrames == 4 then
                -- Find a sunny Emerald Meadow planet (biomeIdx == 1)
                local targetNode = nil
                local nearby = Galaxy.queryRegion(state.seed, -40, -40, 40, 40)
                for _, n in ipairs(nearby) do
                    if n.kind == "planet" and n.biomeIdx == 1 then targetNode = n; break end
                end
                targetNode = targetNode or Galaxy.collapseCell(state.seed, 1, 0)
                state.currentNodeKey = targetNode.key
                beamDown("surf_1")
            elseif smokeFrames == 6 then
                love.graphics.captureScreenshot("preview_planet.png")
            elseif smokeFrames >= 8 then
                print("PREVIEW SHOTS OK")
                love.event.quit(0)
            end
            return
        end
        if shotMode then
            hubOverlay = "map"
            local z = ({ 5.2, 8, 11 })[smokeFrames]
            if z then mapZoom = z; love.graphics.captureScreenshot("map_" .. z .. ".png")
            elseif smokeFrames > 5 then love.event.quit(0) end
            return
        end
        if smokeFrames == 2 then hubOverlay = "map"
        elseif smokeFrames == 3 then hubOverlay = "med"
        elseif smokeFrames == 4 then hubOverlay = "depot"
        elseif smokeFrames == 5 then hubOverlay = "qol"
        elseif smokeFrames == 6 then hubOverlay = nil; invOpen = true
        elseif smokeFrames == 7 then
            invOpen = false
            local om = Galaxy.collapseCell(state.seed, 8, 6)
            state.currentNodeKey = om.key
            beamDown("surf_1")
        elseif smokeFrames >= 13 then
            print("SMOKE RENDER OK")
            love.event.quit(0)
        end
    end
end

-- Reusable Cargo / Inventory / Stats Panel
local function drawCargoPanel(x, y, w, h)
    love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
    love.graphics.rectangle("fill", x, y, w, h, 8, 8)
    love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
    love.graphics.rectangle("line", x, y, w, h, 8, 8)

    local col1 = x + 18
    local col2 = x + math.floor(w * 0.44)

    -- Left Column: RPG Stats & Equipped Loadout
    love.graphics.setColor(0.95, 0.85, 0.35, 1)
    love.graphics.print(string.format("LVL %d  |  XP %d/%d  |  STAT PTS: %d", state.level, state.xp, state.xpNext, state.statPoints), col1, y + 16)
    local statKeys = { { "vit", "Vitality (+HP/DEF)" }, { "cap", "Capacitor (+EN)" }, { "pwr", "Firepower (+8% DMG)" }, { "agi", "Agility (+Speed)" } }
    for i, sk in ipairs(statKeys) do
        local sy = y + 44 + (i - 1) * 30
        love.graphics.setColor(0.86, 0.92, 0.98, 1)
        love.graphics.print(string.format("%s: %d", sk[2], state.stats[sk[1]]), col1, sy + 4)
        addBtn("st_" .. sk[1], col1 + 215, sy, 34, 24, "+", function()
            if state.statPoints > 0 then
                state.statPoints = state.statPoints - 1
                state.stats[sk[1]] = state.stats[sk[1]] + 1
                Entities.recalcStats(state, player)
                saveGame()
            end
        end, nil, state.statPoints > 0)
    end

    -- Active Weapon Slots (1..3)
    local ey = y + 180
    love.graphics.setColor(0.42, 0.88, 1.0, 1)
    love.graphics.print(string.format("EQUIPPED WEAPON SLOTS (%d/%d unlocked, 1.5s swap)", state.maxWeaponSlots, 3), col1, ey)
    for i = 1, 3 do
        local sy = ey + 24 + (i - 1) * 44
        local locked = i > state.maxWeaponSlots
        local wp = state.weaponSlots[i]
        love.graphics.setColor(locked and {0.14, 0.14, 0.18, 0.8} or {0.12, 0.16, 0.24, 0.95})
        love.graphics.rectangle("fill", col1, sy, 360, 38, 4, 4)
        if locked then
            love.graphics.setColor(0.55, 0.55, 0.62, 1)
            love.graphics.print("Slot " .. i .. " [LOCKED - Buy Holster Upgrade at Hub]", col1 + 10, sy + 11)
        elseif wp then
            love.graphics.setColor(Data.RARITIES[wp.rarity].color)
            love.graphics.print(string.format("[%d] %s", i, wp.name), col1 + 10, sy + 4)
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(Data.describeItem(wp), col1 + 10, sy + 20)
            if state.location ~= "planet" then
                addBtn("unw_" .. i, col1 + 292, sy + 7, 62, 24, "Store", function()
                    if Entities.tryAddToBackpack(state, { kind = "item", item = wp }) then
                        state.weaponSlots[i] = nil
                    else toast("Backpack full!") end
                end)
            end
        else
            love.graphics.setColor(0.55, 0.62, 0.70, 1)
            love.graphics.print("Slot " .. i .. " [EMPTY]", col1 + 10, sy + 11)
        end
    end

    -- Armor & Tech
    local ay = ey + 162
    for idx, slot in ipairs({ "armor", "tech" }) do
        local it = state.equipped[slot]
        local sy = ay + (idx - 1) * 42
        love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
        love.graphics.rectangle("fill", col1, sy, 360, 36, 4, 4)
        love.graphics.setColor(it and Data.RARITIES[it.rarity].color or {0.55, 0.6, 0.68})
        love.graphics.print(string.upper(slot) .. ": " .. (it and it.name or "NONE"), col1 + 10, sy + 4)
        if it then
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(Data.describeItem(it), col1 + 10, sy + 19)
        end
    end

    -- Ship Fuel Bay Summary + Sell/Drop
    local fy = ay + 96
    local fUsed = Galaxy.fuelBayUsedBulk(state.ship)
    local fPow = Galaxy.fuelBayPower(state.ship)
    local atHub = state.location == "hub"
    love.graphics.setColor(0.95, 0.68, 0.28, 1)
    love.graphics.print(string.format("SHIP FUEL BAY: %d/%d Bulk  |  %.1f LY Power", fUsed, state.ship.maxFuelBulk, fPow), col1, fy)
    local bayRow = 0
    for _, fd in ipairs(Data.FUELS) do
        local qty, remSum, lastIdx = 0, 0, nil
        for ci, c in ipairs(state.ship.fuelBay) do
            if c.id == fd.id then
                qty = qty + 1
                remSum = remSum + (c.rem or fd.power)
                lastIdx = ci
            end
        end
        if qty > 0 and lastIdx then
            local ry = fy + 22 + bayRow * 30
            bayRow = bayRow + 1
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", col1, ry, 360, 26, 4, 4)
            love.graphics.setColor(fd.color)
            love.graphics.print(string.format("%s x%d (%.1f LY | %dB)", fd.short, qty, remSum, fd.bulk * qty), col1 + 8, ry + 6)
            if atHub then
                local c = state.ship.fuelBay[lastIdx]
                local baseSv = fd.sellValue or math.floor(fd.cost * Data.FUEL_SELL_RATIO)
                local sv = math.floor(baseSv * ((c.rem or fd.power) / fd.power) + 0.5)
                local removeIdx = lastIdx
                addBtn("sellbay_" .. fd.id, col1 + 216, ry + 3, 76, 20, "Sell +" .. sv, function()
                    if state.ship.fuelBay[removeIdx] and state.ship.fuelBay[removeIdx].id == fd.id then
                        table.remove(state.ship.fuelBay, removeIdx)
                        state.pixels = state.pixels + sv
                        toast("Sold " .. fd.short .. " for " .. sv .. " px")
                        Data.playSfx(assets, "cash")
                        saveGame()
                    end
                end, {0.42, 0.24, 0.16})
            end
            local dropIdx = lastIdx
            addBtn("dropbay_" .. fd.id, col1 + 298, ry + 3, 56, 20, "Drop", function()
                if state.ship.fuelBay[dropIdx] and state.ship.fuelBay[dropIdx].id == fd.id then
                    table.remove(state.ship.fuelBay, dropIdx)
                    toast("Discarded " .. fd.short .. " from Ship Bay")
                    saveGame()
                end
            end, {0.38, 0.16, 0.18})
        end
    end

    -- Right Column: Backpack (Bulk Space Units)
    local bUsed = Entities.backpackUsedBulk(state)
    love.graphics.setColor(0.42, 0.95, 0.62, 1)
    love.graphics.print(string.format("BACKPACK: %d / %d Bulk  |  Stims: %d", bUsed, state.maxBackpackBulk, state.stims), col2, y + 16)
    local by = y + 44
    for i, entry in ipairs(state.backpack) do
        if i <= 10 then
            local ry = by + (i - 1) * 42
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", col2, ry, w - (col2 - x) - 20, 36, 4, 4)
            if entry.kind == "fuel" then
                local fd = Data.FUEL_BY_ID[entry.fuelId]
                love.graphics.setColor(fd.color)
                love.graphics.print(string.format("%s [%d Bulk | +%.0f LY]", fd.name, fd.bulk, fd.power), col2 + 10, ry + 10)
                addBtn("loadf_" .. i, x + w - 268, ry + 6, 86, 24, "Load Ship", function()
                    local ok, err = Galaxy.addFuelToBay(state.ship, entry.fuelId)
                    if ok then table.remove(state.backpack, i); toast("Loaded " .. fd.short .. " into Ship!"); saveGame()
                    else toast(err) end
                end)
                if atHub then
                    local sv = fd.sellValue or math.floor(fd.cost * Data.FUEL_SELL_RATIO)
                    addBtn("sellf_" .. i, x + w - 176, ry + 6, 86, 24, "Sell +" .. sv, function()
                        state.pixels = state.pixels + sv
                        table.remove(state.backpack, i)
                        toast("Sold " .. fd.short .. " for " .. sv .. " px")
                        Data.playSfx(assets, "cash")
                        saveGame()
                    end, {0.42, 0.24, 0.16})
                end
                addBtn("dropf_" .. i, x + w - 84, ry + 6, 58, 24, "Drop", function()
                    table.remove(state.backpack, i)
                    toast("Discarded " .. fd.short)
                    saveGame()
                end, {0.38, 0.16, 0.18})
            elseif entry.kind == "item" then
                local it = entry.item
                love.graphics.setColor(Data.RARITIES[it.rarity].color)
                love.graphics.print(it.name, col2 + 10, ry + 4)
                love.graphics.setColor(0.75, 0.82, 0.9, 1)
                love.graphics.print(Data.describeItem(it), col2 + 10, ry + 19)
                addBtn("eq_" .. i, x + w - 180, ry + 6, 70, 24, "Equip", function()
                    if it.slotType == "weapon" then
                        local target = state.maxWeaponSlots == 1 and 1 or (player.activeSlot)
                        local old = state.weaponSlots[target]
                        state.weaponSlots[target] = it
                        table.remove(state.backpack, i)
                        if old and not old.isLoaner then state.backpack[#state.backpack + 1] = { kind = "item", item = old } end
                        if state.location == "planet" then
                            player.swapTimer = Entities.SWAP_DURATION
                            player.pendingSlot = target
                        end
                    else
                        local old = state.equipped[it.slotType]
                        state.equipped[it.slotType] = it
                        table.remove(state.backpack, i)
                        if old then state.backpack[#state.backpack + 1] = { kind = "item", item = old } end
                        Entities.recalcStats(state, player)
                    end
                    saveGame()
                end)
                if not it.isLoaner then
                    local sv = math.max(10, math.floor((it.value or 20) * 0.4))
                    addBtn("sv_" .. i, x + w - 104, ry + 6, 78, 24, "Salv +" .. sv, function()
                        state.pixels = state.pixels + sv
                        table.remove(state.backpack, i)
                        Data.playSfx(assets, "cash")
                        saveGame()
                    end, {0.42, 0.24, 0.16})
                end
            end
        end
    end
end

local function drawBridgeUI()
    local sw, sh = love.graphics.getDimensions()
    local cur = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)

    -- Space background
    love.graphics.setColor(0.03, 0.04, 0.08, 1)
    love.graphics.rectangle("fill", 0, 0, sw, sh)
    for i = 1, STAR_BG_COUNT do
        local sx = (Data.hash(7, i, 1) % sw)
        local sy = (Data.hash(7, i, 2) % sh)
        love.graphics.setColor(0.85, 0.90, 1.0, 0.35 + (i % 4) * 0.15)
        love.graphics.rectangle("fill", sx, sy, 2, 2)
    end

    -- Top Status Bar
    love.graphics.setColor(0.08, 0.11, 0.18, 0.95)
    love.graphics.rectangle("fill", 0, 0, sw, 56)
    love.graphics.setColor(0.45, 0.88, 1.0, 1)
    love.graphics.print("STARSTRIDER // " .. cur.name .. (cur.kind == "hub" and " [MED-HUB]" or (" [THREAT " .. cur.threat .. "]")), 20, 10)
    love.graphics.setColor(0.95, 0.88, 0.45, 1)
    love.graphics.print(string.format("Pixels: %d px   |   LVL %d   |   Fuel: %.1f LY (%d/%d Bulk)",
        state.pixels, state.level, Galaxy.fuelBayPower(state.ship), Galaxy.fuelBayUsedBulk(state.ship), state.ship.maxFuelBulk), 20, 31)

    local intIn = math.max(0, math.ceil(state.nextInterestTime - state.gameTime))
    love.graphics.setColor(state.debt > 0 and {1.0, 0.36, 0.34} or {0.5, 0.9, 0.6})
    love.graphics.printf(state.debt > 0 and string.format("DEBT: %d px (5%% in %ds)", state.debt, intIn) or "DEBT: 0 px (Clear)", sw - 310, 19, 290, "right")

    -- Nav Tabs
    addBtn("tab_map",   20,  68, 170, 36, "Star Map (Superpos.)", function() uiTab = "map" end, uiTab == "map" and {0.22, 0.48, 0.72} or nil)
    addBtn("tab_cargo", 200, 68, 170, 36, "Cargo / Gear / Stats", function() uiTab = "cargo" end, uiTab == "cargo" and {0.22, 0.48, 0.72} or nil)
    addBtn("tab_hub",   380, 68, 190, 36, "Hospital & Depot", function() uiTab = "hub" end, uiTab == "hub" and {0.22, 0.48, 0.72} or nil, cur.kind == "hub")
    addBtn("tab_qol",   580, 68, 170, 36, "QoL Upgrades", function() uiTab = "qol" end, uiTab == "qol" and {0.22, 0.48, 0.72} or nil, cur.kind == "hub")

    if cur.kind == "planet" then
        addBtn("beam_down", sw - 220, 68, 200, 36, "BEAM DOWN TO PLANET", function() beamDown("surf_1") end, {0.18, 0.62, 0.40})
    elseif cur.kind == "hub" then
        addBtn("enter_hub", sw - 220, 68, 200, 36, "ENTER HUB STATION", function() enterHub("dock") end, {0.18, 0.62, 0.40})
    end

    -- TAB 1: SUPERPOSITION STAR MAP
    if uiTab == "map" then
        local rx, ry, rw, rh = 24, 118, sw - 390, sh - 148
        love.graphics.setColor(0.05, 0.07, 0.12, 0.96)
        love.graphics.rectangle("fill", rx, ry, rw, rh, 8, 8)
        love.graphics.setColor(0.28, 0.48, 0.68, 0.9)
        love.graphics.rectangle("line", rx, ry, rw, rh, 8, 8)
        love.graphics.setScissor(rx + 2, ry + 2, rw - 4, rh - 4)

        local cx, cy = rx + rw * 0.5, ry + rh * 0.5
        -- Subtle grid & threat rings around (0,0)
        for r = 20, 100, 20 do
            love.graphics.setColor(0.22, 0.34, 0.48, 0.25)
            love.graphics.circle("line", cx + (0 - mapCX) * mapZoom, cy + (0 - mapCY) * mapZoom, r * mapZoom)
        end

        local spanX, spanY = (rw * 0.5) / mapZoom, (rh * 0.5) / mapZoom
        local nodes = Galaxy.queryRegion(state.seed, mapCX - spanX, mapCY - spanY, mapCX + spanX, mapCY + spanY)
        local labels = {}
        for _, n in ipairs(nodes) do
            local sx = cx + (n.x - mapCX) * mapZoom
            local sy = cy + (n.y - mapCY) * mapZoom
            if n.key == cur.key then
                love.graphics.setColor(0.30, 0.98, 0.65, 0.9)
                love.graphics.circle("line", sx, sy, 13)
            end
            if selectedNode and n.key == selectedNode.key then
                love.graphics.setColor(1, 1, 1, 0.95)
                love.graphics.circle("line", sx, sy, 10)
            end
            if n.kind == "hub" then
                love.graphics.setColor(0.32, 0.88, 1.0, 1)
                love.graphics.rectangle("fill", sx - 6, sy - 6, 12, 12)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.rectangle("fill", sx - 1, sy - 4, 2, 8)
                love.graphics.rectangle("fill", sx - 4, sy - 1, 8, 2)
            elseif n.isOmega then
                love.graphics.setColor(1.0, 0.24, 0.92, 1)
                love.graphics.circle("fill", sx, sy, 8)
            else
                love.graphics.setColor(Data.BIOMES[n.biomeIdx].planetCol)
                love.graphics.circle("fill", sx, sy, 5 + n.threat * 0.6)
            end
            local pr = (n.key == cur.key or (selectedNode and n.key == selectedNode.key)) and 0 or (n.isOmega and 1 or (n.kind == "hub" and 2 or 3))
            labels[#labels + 1] = { t = n.isOmega and "[OMEGA BOSS]" or n.name, x = sx + 10, y = sy - 6, p = pr }
        end
        -- Label declutter: place by priority, skip any that overlap an already placed label
        table.sort(labels, function(a, b) return a.p < b.p end)
        local font, placed = love.graphics.getFont(), {}
        for _, l in ipairs(labels) do placed[#placed + 1] = { l.x - 24, l.y - 2, 16, 16, true } end -- icons block labels too
        love.graphics.setColor(0.88, 0.92, 0.98, 0.85)
        local maxP = mapZoom >= 10 and 3 or (mapZoom >= 7 and 2 or 1) -- zoom gates which label tiers show
        for _, l in ipairs(labels) do
            local w, h, ok = font:getWidth(l.t), font:getHeight(), l.p <= maxP
            for _, r in ipairs(placed) do
                if not (r[5] and l.p <= 1) and l.x < r[1] + r[3] + 4 and r[1] < l.x + w + 4 and l.y < r[2] + r[4] and r[2] < l.y + h then ok = false; break end
            end
            if ok then placed[#placed + 1] = { l.x, l.y, w, h }; love.graphics.print(l.t, l.x, l.y) end
        end
        love.graphics.setScissor()

        -- Compass pointer toward Omega Boss (68, 51)
        local omA = math.atan2(Galaxy.OMEGA_POS.y - mapCY, Galaxy.OMEGA_POS.x - mapCX)
        love.graphics.setColor(1.0, 0.30, 0.92, 0.95)
        love.graphics.print(string.format("[OMEGA SIGNAL: 68,51 | %.1f LY from Ship]  (Drag map / Scroll zoom)", Galaxy.dist(cur.x, cur.y, 68, 51)), rx + 12, ry + rh - 24)

        -- Right Sidebar: Selected Star & Warp Controls
        local px, py, pw, ph = sw - 350, 118, 326, sh - 148
        love.graphics.setColor(0.08, 0.11, 0.18, 0.95)
        love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
        love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
        love.graphics.rectangle("line", px, py, pw, ph, 8, 8)

        local sn = selectedNode or cur
        local d = Galaxy.dist(cur.x, cur.y, sn.x, sn.y)
        local nh, hd = Galaxy.nearestHub(state.seed, sn.x, sn.y)
        love.graphics.setColor(sn.isOmega and {1, 0.3, 0.92} or (sn.kind == "hub" and {0.35, 0.9, 1} or {0.95, 0.95, 1}))
        love.graphics.print(sn.name, px + 16, py + 16)
        love.graphics.setColor(0.78, 0.84, 0.92, 1)
        love.graphics.print(sn.kind == "hub" and "Type: Hospital & Reclamation Hub" or ("Biome: " .. Data.BIOMES[sn.biomeIdx].name), px + 16, py + 40)
        love.graphics.print(string.format("Threat Tier: %d / 5", sn.threat), px + 16, py + 60)
        love.graphics.print(string.format("Coords: (%.1f, %.1f)  |  Dist: %.1f LY", sn.x, sn.y, d), px + 16, py + 80)
        love.graphics.print(string.format("Nearest Hub: %s (%.1f LY)", nh.name, hd), px + 16, py + 100)
        love.graphics.print(string.format("Fuel Power: %.1f / %.1f needed", Galaxy.fuelBayPower(state.ship), d), px + 16, py + 124)

        if sn.key ~= cur.key then
            addBtn("warp_go", px + 16, py + 154, pw - 32, 40, string.format("WARP JUMP (%.1f LY)", d), function() warpTo(sn) end,
                Galaxy.fuelBayPower(state.ship) + 0.001 >= d and {0.18, 0.56, 0.78} or {0.35, 0.2, 0.2},
                Galaxy.fuelBayPower(state.ship) + 0.001 >= d)
        elseif cur.kind == "planet" then
            love.graphics.setColor(0.45, 0.92, 0.72, 1)
            love.graphics.print("UNLOCKED BEAM PORTALS:", px + 16, py + 160)
            local ul = state.unlockedPortals[cur.key] or { surf_1 = true }
            local row = 0
            local labels = { surf_1 = "Surface Landing", surf_2 = "Far Side Relay", mid_1 = "Cavern Relay A", mid_2 = "Cavern Relay B", deep_1 = "Vault Gate Alpha", deep_2 = "Vault Gate Omega" }
            for pid, isOn in pairs(ul) do
                if isOn and row < 6 then
                    addBtn("bp_" .. pid, px + 16, py + 186 + row * 38, pw - 32, 32, "Beam -> " .. (labels[pid] or pid), function() beamDown(pid) end, {0.18, 0.58, 0.40})
                    row = row + 1
                end
            end
        end

        if cur.kind == "planet" then
            addBtn("tow_btn", px + 16, py + ph - 58, pw - 32, 38, "Emergency Tow to Hub (Debt)", emergencyTow, {0.58, 0.22, 0.22})
        end
        if state.victory then
            love.graphics.setColor(1.0, 0.86, 0.25, 1)
            love.graphics.printf("VICTORY! FINAL BOSS DEFEATED", px + 16, py + ph - 98, pw - 32, "center")
        end

    elseif uiTab == "cargo" then
        drawCargoPanel(24, 118, sw - 48, sh - 144)

    -- TAB 3: HOSPITAL, RECLAMATION IMPOUND, LOANER ARMORY & FUEL DEPOT
    elseif uiTab == "hub" then
        local px, py, pw, ph = 24, 118, sw - 48, sh - 144
        love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
        love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
        love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
        love.graphics.rectangle("line", px, py, pw, ph, 8, 8)

        -- Left: Debt & Reclamation Impound
        love.graphics.setColor(1.0, 0.45, 0.42, 1)
        love.graphics.print(string.format("HOSPITAL & RECLAMATION  |  DEBT: %d px (5%% interest / 60s)", state.debt), px + 18, py + 16)
        addBtn("pay_100", px + 18, py + 44, 140, 30, "Pay 100 px Debt", function()
            local amt = math.min(100, math.min(state.pixels, state.debt))
            state.pixels = state.pixels - amt; state.debt = state.debt - amt; saveGame()
        end, nil, state.pixels > 0 and state.debt > 0)
        addBtn("pay_all", px + 168, py + 44, 150, 30, "Pay Off Max Debt", function()
            local amt = math.min(state.pixels, state.debt)
            state.pixels = state.pixels - amt; state.debt = state.debt - amt; saveGame()
        end, nil, state.pixels > 0 and state.debt > 0)

        love.graphics.setColor(0.95, 0.80, 0.35, 1)
        love.graphics.print(string.format("IMPOUNDED GEAR (%d items - 50%% value + delivery fee)", #state.impound), px + 18, py + 92)
        for i, entry in ipairs(state.impound) do
            if i <= 7 then
                local ry = py + 118 + (i - 1) * 48
                love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
                love.graphics.rectangle("fill", px + 18, ry, 580, 42, 4, 4)
                love.graphics.setColor(Data.RARITIES[entry.item.rarity].color)
                love.graphics.print(entry.item.name, px + 28, ry + 5)
                love.graphics.setColor(0.75, 0.82, 0.9, 1)
                love.graphics.print(string.format("50%%:%d + Ship(%.1f LY):%d = %d px", entry.baseHalf, entry.distLY, entry.deliveryFee, entry.reclaimCost), px + 28, ry + 22)
                addBtn("rec_" .. i, px + 390, ry + 7, 94, 28, "Buy Back", function()
                    if state.pixels >= entry.reclaimCost then
                        local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = entry.item })
                        if ok then
                            state.pixels = state.pixels - entry.reclaimCost
                            table.remove(state.impound, i)
                            Data.playSfx(assets, "cash"); saveGame()
                        else toast(err) end
                    else toast("Need more Pixels (or Finance on Debt)") end
                end)
                addBtn("recd_" .. i, px + 492, ry + 7, 96, 28, "On Debt", function()
                    local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = entry.item })
                    if ok then
                        state.debt = state.debt + entry.reclaimCost
                        table.remove(state.impound, i)
                        toast("Financed on Debt! +" .. entry.reclaimCost .. " px")
                        Data.playSfx(assets, "cash"); saveGame()
                    else toast(err) end
                end, {0.52, 0.24, 0.24})
            end
        end

        -- Right: Loaner Armory & 3-Tier Fuel Depot
        local rx = px + 640
        love.graphics.setColor(0.38, 0.92, 1.0, 1)
        love.graphics.print("LOANER ARMORY (charged to Pixels or Debt)", rx, py + 16)
        for i, lc in ipairs(Data.LOANER_CATALOG) do
            local ry = py + 44 + (i - 1) * 44
            addBtn("loan_" .. i, rx, ry, 520, 36, string.format("Rent %s (%d px | returns on death)", lc.name, lc.rent), function()
                local lw = Data.makeWeapon(math.random(1, 999999), 1, 1, true, lc.kind, lc.sub)
                local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = lw })
                if ok then
                    if state.pixels >= lc.rent then state.pixels = state.pixels - lc.rent
                    else state.debt = state.debt + (lc.rent - state.pixels); state.pixels = 0 end
                    toast("Rented " .. lc.name .. "!")
                    Data.playSfx(assets, "cash"); saveGame()
                else toast(err) end
            end)
        end

        love.graphics.setColor(0.95, 0.72, 0.28, 1)
        love.graphics.print(string.format("FUEL DEPOT (Ship Bay %d/%d Bulk)", Galaxy.fuelBayUsedBulk(state.ship), state.ship.maxFuelBulk), rx, py + 196)
        for i, fd in ipairs(Data.FUELS) do
            local ry = py + 224 + (i - 1) * 58
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", rx, ry, 520, 50, 4, 4)
            love.graphics.setColor(fd.color)
            love.graphics.print(string.format("%s — %d px", fd.name, fd.cost), rx + 12, ry + 6)
            love.graphics.setColor(0.76, 0.84, 0.92, 1)
            love.graphics.print(string.format("%d Bulk | +%.0f LY | %s", fd.bulk, fd.power, fd.desc), rx + 12, ry + 26)
            addBtn("buyf_" .. fd.id, rx + 390, ry + 11, 118, 28, "Buy -> Ship", function()
                if state.pixels >= fd.cost then
                    local ok, err = Galaxy.addFuelToBay(state.ship, fd.id)
                    if ok then state.pixels = state.pixels - fd.cost; Data.playSfx(assets, "cash"); saveGame()
                    else toast(err) end
                else toast("Not enough Pixels!") end
            end)
        end

        addBtn("buy_stim", rx, py + 414, 250, 38, "Buy Health Stim (55 px)", function()
            if state.pixels >= 55 then state.pixels = state.pixels - 55; state.stims = state.stims + 1; Data.playSfx(assets, "cash"); saveGame()
            else toast("Not enough Pixels!") end
        end)
        addBtn("buy_crate", rx + 268, py + 414, 252, 38, "Roll Rare+ Weapon Crate (240 px)", function()
            if state.pixels >= 240 then
                local w = Data.makeWeapon(math.random(1, 999999), math.max(1, cur.threat + 1), math.random(3, 5))
                local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = w })
                if ok then state.pixels = state.pixels - 240; toast("Unboxed: " .. w.name); Data.playSfx(assets, "levelup"); saveGame()
                else toast(err) end
            else toast("Not enough Pixels!") end
        end, {0.32, 0.24, 0.56})

    -- TAB 4: QoL & SHIP UPGRADES (Weapon Slots 2 & 3, Backpack, Fuel Bay, Scanner)
    elseif uiTab == "qol" then
        local px, py, pw, ph = 24, 118, sw - 48, sh - 144
        love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
        love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
        love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
        love.graphics.rectangle("line", px, py, pw, ph, 8, 8)

        love.graphics.setColor(0.45, 0.92, 1.0, 1)
        love.graphics.print("QUALITY-OF-LIFE & SHIP UPGRADES", px + 22, py + 18)

        local upgrades = {
            {
                id = "holster2", name = "Weapon Holster Mk.II (Unlocks Slot 2)",
                desc = "Carry 2 weapons simultaneously. 1.5s swap animation [1/2/Q].",
                cost = 400, done = state.maxWeaponSlots >= 2,
                apply = function() state.maxWeaponSlots = 2 end,
            },
            {
                id = "holster3", name = "Weapon Holster Mk.III (Unlocks Slot 3)",
                desc = "Carry 3 weapons simultaneously. 1.5s swap animation [1/2/3/Q].",
                cost = 1100, done = state.maxWeaponSlots >= 3, req = state.maxWeaponSlots >= 2,
                apply = function() state.maxWeaponSlots = 3 end,
            },
            {
                id = "bp_up", name = "Backpack Exo-Frame (+8 Bulk)",
                desc = "Current: " .. state.maxBackpackBulk .. " Bulk (Tier " .. state.backpackTier .. "/3).",
                cost = 220 + state.backpackTier * 200, done = state.backpackTier >= 3,
                apply = function() state.backpackTier = state.backpackTier + 1; state.maxBackpackBulk = state.maxBackpackBulk + 8 end,
            },
            {
                id = "fuel_up", name = "Ship Fuel Bay Expansion (+8 Fuel Bulk)",
                desc = "Current: " .. state.ship.maxFuelBulk .. " Bulk (Tier " .. state.fuelBayTier .. "/3).",
                cost = 260 + state.fuelBayTier * 220, done = state.fuelBayTier >= 3,
                apply = function() state.fuelBayTier = state.fuelBayTier + 1; state.ship.maxFuelBulk = state.ship.maxFuelBulk + 8 end,
            },
            {
                id = "scanner", name = "Portal & Vault Boss Telemetry Scanner",
                desc = "Displays on-planet HUD compass arrows pointing to nearest Portal & Vault Boss.",
                cost = 300, done = state.hasScanner,
                apply = function() state.hasScanner = true end,
            },
        }
        for i, u in ipairs(upgrades) do
            local ry = py + 58 + (i - 1) * 82
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", px + 22, ry, pw - 44, 68, 6, 6)
            love.graphics.setColor(u.done and {0.42, 0.95, 0.56} or {0.95, 0.96, 1})
            love.graphics.print(u.name, px + 38, ry + 12)
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(u.desc, px + 38, ry + 34)
            local canBuy = (not u.done) and (u.req == nil or u.req) and state.pixels >= u.cost
            addBtn("up_" .. u.id, px + pw - 210, ry + 17, 170, 34, u.done and "OWNED" or ("BUY  " .. u.cost .. " px"), function()
                if state.pixels >= u.cost then
                    state.pixels = state.pixels - u.cost
                    u.apply()
                    Data.playSfx(assets, "levelup")
                    saveGame()
                end
            end, u.done and {0.18, 0.42, 0.26} or nil, canBuy)
        end
    end

    -- Death / Hospital Arrival Summary Modal
    if deathModal and state.lastDeathReport then
        local r = state.lastDeathReport
        love.graphics.setColor(0, 0, 0, 0.72)
        love.graphics.rectangle("fill", 0, 0, sw, sh)
        local mw, mh = 540, 260
        local mx, my = (sw - mw) * 0.5, (sh - mh) * 0.5
        love.graphics.setColor(0.10, 0.12, 0.18, 0.98)
        love.graphics.rectangle("fill", mx, my, mw, mh, 10, 10)
        love.graphics.setColor(1.0, 0.36, 0.36, 1)
        love.graphics.rectangle("line", mx, my, mw, mh, 10, 10)
        love.graphics.printf("RESUSCITATED AT " .. string.upper(r.hubName), mx, my + 24, mw, "center")
        love.graphics.setColor(0.92, 0.94, 0.98, 1)
        love.graphics.printf(string.format(
            "Origin: %s (%.1f LY away)\n\nFlat Healing Bill: %d px\nGear Impounded: %d item(s) at 50%% value + distance fee\nCurrent Corporate Debt: %d px (5%% interest / 60s)\n\nTip: Visit Hospital & Depot to reclaim gear or rent a Loaner Weapon.",
            r.originName, r.distLY, r.medFee, r.impoundedCount, r.debtNow
        ), mx + 26, my + 60, mw - 52, "left")
        addBtn("dm_ok", mx + mw * 0.5 - 90, my + mh - 54, 180, 36, "Go to Hospital Counter", function() deathModal = false; uiTab = "hub" end, {0.22, 0.52, 0.74})
    end
end

local function drawPlanetHUD(sw, sh, world, aimAngle)
    -- Top Left: HP, Energy, XP & Level
    love.graphics.setColor(0.06, 0.08, 0.14, 0.84)
    love.graphics.rectangle("fill", 14, 14, 290, 92, 6, 6)
    -- HP bar
    love.graphics.setColor(0.24, 0.08, 0.08, 1)
    love.graphics.rectangle("fill", 26, 26, 200, 16, 3, 3)
    love.graphics.setColor(0.94, 0.26, 0.28, 1)
    love.graphics.rectangle("fill", 26, 26, 200 * math.max(0, player.hp / player.maxHP), 16, 3, 3)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("HP %d/%d", math.ceil(player.hp), player.maxHP), 32, 27)
    -- Energy bar
    love.graphics.setColor(0.06, 0.16, 0.26, 1)
    love.graphics.rectangle("fill", 26, 48, 200, 14, 3, 3)
    love.graphics.setColor(0.24, 0.82, 1.0, 1)
    love.graphics.rectangle("fill", 26, 48, 200 * math.max(0, player.energy / player.maxEnergy), 14, 3, 3)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("EN %d/%d", math.floor(player.energy), player.maxEnergy), 32, 48)
    -- Pixels & Debt
    love.graphics.setColor(0.95, 0.88, 0.42, 1)
    love.graphics.print(string.format("LVL %d | %d px | Stims:%d [H]", state.level, state.pixels, state.stims), 26, 68)
    if state.debt > 0 then
        love.graphics.setColor(1.0, 0.36, 0.34, 1)
        love.graphics.print(string.format("DEBT: %d px", state.debt), 26, 86)
    end
    love.graphics.setColor(0.42, 0.92, 0.72, 1)
    love.graphics.print(string.format("XP\n%d%%", math.floor((state.xp / state.xpNext) * 100)), 238, 28)
    if state.statPoints > 0 then
        love.graphics.setColor(1, 0.85, 0.22, 1)
        love.graphics.print("+" .. state.statPoints .. " PTS", 236, 68)
    end

    -- Bottom Center: 1..3 Weapon Slots Hotbar
    local slotW, gap = 220, 10
    local totalW = slotW * state.maxWeaponSlots + gap * (state.maxWeaponSlots - 1)
    local sx0 = (sw - totalW) * 0.5
    local sy0 = sh - 82
    for i = 1, state.maxWeaponSlots do
        local bx = sx0 + (i - 1) * (slotW + gap)
        local wp = state.weaponSlots[i]
        local isAct = i == player.activeSlot
        love.graphics.setColor(0.06, 0.08, 0.14, 0.88)
        love.graphics.rectangle("fill", bx, sy0, slotW, 54, 5, 5)
        love.graphics.setColor(isAct and {0.98, 0.82, 0.25} or {0.32, 0.42, 0.56})
        love.graphics.rectangle("line", bx, sy0, slotW, 54, 5, 5)
        if wp then
            love.graphics.setColor(Data.RARITIES[wp.rarity].color)
            love.graphics.print(string.format("[%d] %s", i, wp.name), bx + 8, sy0 + 6)
            love.graphics.setColor(0.78, 0.86, 0.94, 1)
            love.graphics.print(string.format("RMB: %s %s", wp.altName, player.altCd > 0 and string.format("(%.1fs)", player.altCd) or "[RDY]"), bx + 8, sy0 + 28)
        else
            love.graphics.setColor(0.55, 0.60, 0.68, 1)
            love.graphics.print("[" .. i .. "] EMPTY", bx + 8, sy0 + 18)
        end
    end

    -- Boss HP Bar if close to Boss/Guardian
    for _, e in ipairs(ctx.enemies) do
        if e.isBoss and math.abs(World.shortestDX(e.x, player.x)) < 680 and math.abs(e.y - player.y) < 420 then
            local bw = 480
            local bx = (sw - bw) * 0.5
            love.graphics.setColor(0.06, 0.04, 0.10, 0.88)
            love.graphics.rectangle("fill", bx, 18, bw, 36, 5, 5)
            love.graphics.setColor(e.isOmega and {0.96, 0.24, 0.88} or {0.96, 0.66, 0.18})
            love.graphics.rectangle("fill", bx + 4, 34, (bw - 8) * math.max(0, e.hp / e.maxHP), 14, 3, 3)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.printf(e.name .. string.format("  (%d / %d)", math.max(0, math.ceil(e.hp)), e.maxHP), bx, 19, bw, "center")
            break
        end
    end

    -- Portal & Boss Telemetry Scanner (QoL upgrade!)
    if state.hasScanner then
        local nearestP, nd = nil, 999999
        for _, p in ipairs(world.portals) do
            local dx = World.shortestDX(p.x, player.x)
            local dy = p.y - player.y
            local d = math.sqrt(dx * dx + dy * dy)
            if d < nd then nearestP, nd = { p = p, dx = dx, dy = dy }, d end
        end
        if nearestP then
            love.graphics.setColor(0.32, 0.92, 1.0, 0.9)
            love.graphics.printf(string.format("PORTAL: %s  (%dm %s/%s)", nearestP.p.label, math.floor(nd / 32), nearestP.dx > 0 and "E" or "W", nearestP.dy > 0 and "DOWN" or "UP"), sw - 330, 18, 316, "right")
        end
        if world.bossSpawn then
            local bdx = World.shortestDX(world.bossSpawn.x, player.x)
            local bdy = world.bossSpawn.y - player.y
            local bd = math.sqrt(bdx * bdx + bdy * bdy)
            love.graphics.setColor(1.0, 0.42, 0.88, 0.9)
            love.graphics.printf(string.format("VAULT BOSS: %dm %s/%s", math.floor(bd / 32), bdx > 0 and "E" or "W", bdy > 0 and "DOWN" or "UP"), sw - 330, 38, 316, "right")
        end
    end

    -- Context interaction prompt ([E])
    local prompt = nil
    if world.isHub then
        love.graphics.setColor(0.06, 0.11, 0.18, 0.88)
        love.graphics.rectangle("fill", sw - 330, 14, 316, 28, 5, 5)
        love.graphics.setColor(0.38, 0.92, 1.0, 1)
        love.graphics.printf("SAFE STATION: " .. world.node.name, sw - 322, 21, 300, "center")

        for _, d in ipairs(world.doors or {}) do
            local dcx = (d.tx + 0.5) * World.TILE
            local dcy = (d.tyTop + 1.5) * World.TILE
            if math.abs(player.x - dcx) < HUB_DOOR_DX and math.abs((player.y - 24) - dcy) < HUB_DOOR_DY then
                prompt = string.format("[E] %s %s", d.open and "Close" or "Open", d.label)
                break
            end
        end
        if not prompt and world.elevator then
            local el = world.elevator
            if math.abs(player.x - el.x) <= el.w * 0.5 and math.abs(player.y - el.y) <= HUB_LIFT_STAND_TOL then
                prompt = "[W/S] Select Deck  |  [E] Next Deck (" .. el.names[el.stopIdx] .. ")"
            else
                local ns, nd = findNearestHubStop(el, player.y)
                if math.abs(player.x - el.x) <= el.w * 0.5 + HUB_LIFT_CALL_DX and nd < 40 then
                    prompt = "[E] Call Turbolift (" .. el.names[ns] .. ")"
                end
            end
        end
        if not prompt then
            for _, t in ipairs(world.terminals or {}) do
                if math.abs(player.x - t.x) < HUB_TERM_DX and math.abs(player.y - t.y) < HUB_TERM_DY then
                    prompt = t.prompt
                    break
                end
            end
        end
    else
        for _, l in ipairs(ctx.loot) do
            if (l.payload.kind == "item" or l.payload.kind == "fuel") and math.abs(World.shortestDX(l.x, player.x)) < 48 and math.abs(l.y - (player.y - 16)) < 56 then
                if l.payload.kind == "item" then prompt = "[E] Loot " .. l.payload.item.name .. " (" .. Data.describeItem(l.payload.item) .. ")"
                else local fd = Data.FUEL_BY_ID[l.payload.fuelId]; prompt = "[E] Loot " .. fd.name .. " (" .. fd.bulk .. " Bulk)" end
                break
            end
        end
        if not prompt then
            for _, c in ipairs(world.chests) do
                if not c.opened and math.abs(World.shortestDX(c.x, player.x)) < 48 and math.abs(c.y - player.y) < 52 then
                    prompt = "[E] Open Supply Cache"; break
                end
            end
        end
        if not prompt then
            for _, p in ipairs(world.portals) do
                if math.abs(World.shortestDX(p.x, player.x)) < 52 and math.abs(p.y - player.y) < 76 then
                    prompt = ctx.unlocked[p.id] and ("[E] Beam Up to Ship (" .. p.label .. ")") or ("[E] Unlock Portal: " .. p.label)
                    break
                end
            end
        end
    end
    if prompt then
        love.graphics.setColor(0.05, 0.08, 0.14, 0.88)
        love.graphics.rectangle("fill", sw * 0.5 - 240, sh - 120, 480, 28, 4, 4)
        love.graphics.setColor(1.0, 0.90, 0.36, 1)
        love.graphics.printf(prompt, sw * 0.5 - 236, sh - 113, 472, "center")
    end

    love.graphics.setColor(0.75, 0.82, 0.9, 0.72)
    if world.isHub then
        love.graphics.print("[A/D] Walk  [Space] Jump  [W/S] Turbolift  [E] Door / Lift / Console  [Tab] Cargo  [Esc] Pause", 14, sh - 20)
    else
        love.graphics.print("[A/D] Move  [Space] Jump  [S+Space] Drop  [Shift] Tech  [LMB] Fire  [RMB] Alt  [Tab] Cargo  [E] Use", 14, sh - 20)
    end
end

local function drawHubOverlay(sw, sh)
    local cur = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    love.graphics.setColor(0, 0, 0, 0.68)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    -- Top Status Bar + Return button
    love.graphics.setColor(0.08, 0.11, 0.18, 0.96)
    love.graphics.rectangle("fill", 0, 0, sw, 56)
    love.graphics.setColor(0.45, 0.88, 1.0, 1)
    love.graphics.print("STARSTRIDER // " .. cur.name .. " [MED-HUB]", 20, 10)
    love.graphics.setColor(0.95, 0.88, 0.45, 1)
    love.graphics.print(string.format("Pixels: %d px   |   Debt: %d px   |   Fuel: %.1f LY (%d/%d Bulk)",
        state.pixels, state.debt, Galaxy.fuelBayPower(state.ship), Galaxy.fuelBayUsedBulk(state.ship), state.ship.maxFuelBulk), 20, 31)
    addBtn("hub_ret", sw - 250, 10, 230, 36, "RETURN TO STATION [Esc]", function() hubOverlay = nil end, {0.18, 0.58, 0.38})

    local px, py, pw, ph = 24, 72, sw - 48, sh - 96

    if hubOverlay == "map" then
        local rx, ry, rw, rh = 24, 72, sw - 390, sh - 96
        love.graphics.setColor(0.05, 0.07, 0.12, 0.96)
        love.graphics.rectangle("fill", rx, ry, rw, rh, 8, 8)
        love.graphics.setColor(0.28, 0.48, 0.68, 0.9)
        love.graphics.rectangle("line", rx, ry, rw, rh, 8, 8)
        love.graphics.setScissor(rx + 2, ry + 2, rw - 4, rh - 4)

        local cx, cy = rx + rw * 0.5, ry + rh * 0.5
        for r = 20, 100, 20 do
            love.graphics.setColor(0.22, 0.34, 0.48, 0.25)
            love.graphics.circle("line", cx + (0 - mapCX) * mapZoom, cy + (0 - mapCY) * mapZoom, r * mapZoom)
        end

        local spanX, spanY = (rw * 0.5) / mapZoom, (rh * 0.5) / mapZoom
        local nodes = Galaxy.queryRegion(state.seed, mapCX - spanX, mapCY - spanY, mapCX + spanX, mapCY + spanY)
        local labels = {}
        for _, n in ipairs(nodes) do
            local sx = cx + (n.x - mapCX) * mapZoom
            local sy = cy + (n.y - mapCY) * mapZoom
            if n.key == cur.key then
                love.graphics.setColor(0.30, 0.98, 0.65, 0.9)
                love.graphics.circle("line", sx, sy, 13)
            end
            if selectedNode and n.key == selectedNode.key then
                love.graphics.setColor(1, 1, 1, 0.95)
                love.graphics.circle("line", sx, sy, 10)
            end
            if n.kind == "hub" then
                love.graphics.setColor(0.32, 0.88, 1.0, 1)
                love.graphics.rectangle("fill", sx - 6, sy - 6, 12, 12)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.rectangle("fill", sx - 1, sy - 4, 2, 8)
                love.graphics.rectangle("fill", sx - 4, sy - 1, 8, 2)
            elseif n.isOmega then
                love.graphics.setColor(1.0, 0.24, 0.92, 1)
                love.graphics.circle("fill", sx, sy, 8)
            else
                love.graphics.setColor(Data.BIOMES[n.biomeIdx].planetCol)
                love.graphics.circle("fill", sx, sy, 5 + n.threat * 0.6)
            end
            local pr = (n.key == cur.key or (selectedNode and n.key == selectedNode.key)) and 0 or (n.isOmega and 1 or (n.kind == "hub" and 2 or 3))
            labels[#labels + 1] = { t = n.isOmega and "[OMEGA BOSS]" or n.name, x = sx + 10, y = sy - 6, p = pr }
        end
        table.sort(labels, function(a, b) return a.p < b.p end)
        local font, placed = love.graphics.getFont(), {}
        for _, l in ipairs(labels) do placed[#placed + 1] = { l.x - 24, l.y - 2, 16, 16, true } end
        love.graphics.setColor(0.88, 0.92, 0.98, 0.85)
        local maxP = mapZoom >= 10 and 3 or (mapZoom >= 7 and 2 or 1)
        for _, l in ipairs(labels) do
            local w, h, ok = font:getWidth(l.t), font:getHeight(), l.p <= maxP
            for _, r in ipairs(placed) do
                if not (r[5] and l.p <= 1) and l.x < r[1] + r[3] + 4 and r[1] < l.x + w + 4 and l.y < r[2] + r[4] and r[2] < l.y + h then ok = false; break end
            end
            if ok then placed[#placed + 1] = { l.x, l.y, w, h }; love.graphics.print(l.t, l.x, l.y) end
        end
        love.graphics.setScissor()
        love.graphics.setColor(1.0, 0.30, 0.92, 0.95)
        love.graphics.print(string.format("[OMEGA SIGNAL: 68,51 | %.1f LY from Ship]  (Drag map / Scroll zoom)", Galaxy.dist(cur.x, cur.y, 68, 51)), rx + 12, ry + rh - 24)

        local sx, sy, spw, sph = sw - 350, 72, 326, sh - 96
        love.graphics.setColor(0.08, 0.11, 0.18, 0.96)
        love.graphics.rectangle("fill", sx, sy, spw, sph, 8, 8)
        love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
        love.graphics.rectangle("line", sx, sy, spw, sph, 8, 8)
        local sn = selectedNode or cur
        local d = Galaxy.dist(cur.x, cur.y, sn.x, sn.y)
        local nh, hd = Galaxy.nearestHub(state.seed, sn.x, sn.y)
        love.graphics.setColor(sn.isOmega and {1, 0.3, 0.92} or (sn.kind == "hub" and {0.35, 0.9, 1} or {0.95, 0.95, 1}))
        love.graphics.print(sn.name, sx + 16, sy + 16)
        love.graphics.setColor(0.78, 0.84, 0.92, 1)
        love.graphics.print(sn.kind == "hub" and "Type: Hospital & Reclamation Hub" or ("Biome: " .. Data.BIOMES[sn.biomeIdx].name), sx + 16, sy + 40)
        love.graphics.print(string.format("Threat Tier: %d / 5", sn.threat), sx + 16, sy + 60)
        love.graphics.print(string.format("Coords: (%.1f, %.1f)  |  Dist: %.1f LY", sn.x, sn.y, d), sx + 16, sy + 80)
        love.graphics.print(string.format("Nearest Hub: %s (%.1f LY)", nh.name, hd), sx + 16, sy + 100)
        love.graphics.print(string.format("Fuel Power: %.1f / %.1f needed", Galaxy.fuelBayPower(state.ship), d), sx + 16, sy + 124)
        if sn.key ~= cur.key then
            local canJump = Galaxy.fuelBayPower(state.ship) + 0.001 >= d
            addBtn("hub_warp", sx + 16, sy + 154, spw - 32, 40, string.format("WARP JUMP (%.1f LY)", d), function() warpTo(sn) end,
                canJump and {0.18, 0.56, 0.78} or {0.35, 0.2, 0.2}, canJump)
        else
            love.graphics.setColor(0.45, 0.92, 0.72, 1)
            love.graphics.printf("Currently Docked Inside\n" .. cur.name, sx + 16, sy + 162, spw - 32, "center")
            addBtn("hub_back_in", sx + 16, sy + 206, spw - 32, 38, "Return to Station Interior", function() hubOverlay = nil end, {0.18, 0.58, 0.38})
        end
        return
    end

    love.graphics.setColor(0.07, 0.09, 0.14, 0.96)
    love.graphics.rectangle("fill", px, py, pw, ph, 8, 8)
    love.graphics.setColor(0.32, 0.52, 0.72, 0.9)
    love.graphics.rectangle("line", px, py, pw, ph, 8, 8)

    if hubOverlay == "med" then
        local leftW = math.min(340, math.floor(pw * 0.36))
        love.graphics.setColor(0.35, 0.95, 1.0, 1)
        love.graphics.print("HOSPITAL & RECLAMATION MED-BAY", px + 20, py + 18)
        love.graphics.setColor(0.42, 0.95, 0.65, 1)
        love.graphics.print("Vitals restored to 100%.", px + 20, py + 44)
        love.graphics.setColor(state.debt > 0 and {1.0, 0.45, 0.42} or {0.5, 0.9, 0.6})
        love.graphics.print(string.format("Corporate Debt: %d px (5%% / 60s)", state.debt), px + 20, py + 76)
        addBtn("hm_p100", px + 20, py + 104, 150, 32, "Pay 100 px Debt", function()
            local amt = math.min(100, math.min(state.pixels, state.debt))
            state.pixels = state.pixels - amt; state.debt = state.debt - amt; saveGame()
        end, nil, state.pixels > 0 and state.debt > 0)
        addBtn("hm_pall", px + 180, py + 104, 150, 32, "Pay Off Max Debt", function()
            local amt = math.min(state.pixels, state.debt)
            state.pixels = state.pixels - amt; state.debt = state.debt - amt; saveGame()
        end, nil, state.pixels > 0 and state.debt > 0)
        addBtn("hm_stim", px + 20, py + 154, 240, 36, string.format("Buy Health Stim (%d px)", STIM_COST), function()
            if state.pixels >= STIM_COST then
                state.pixels = state.pixels - STIM_COST; state.stims = state.stims + 1
                Data.playSfx(assets, "cash"); saveGame()
            else toast("Not enough Pixels!") end
        end)

        local ix = px + leftW + 30
        local iw = pw - leftW - 50
        love.graphics.setColor(0.95, 0.80, 0.35, 1)
        love.graphics.print(string.format("IMPOUNDED GEAR (%d items - 50%% value + delivery fee)", #state.impound), ix, py + 18)
        for i, entry in ipairs(state.impound) do
            if i <= 7 then
                local ry = py + 48 + (i - 1) * 48
                love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
                love.graphics.rectangle("fill", ix, ry, iw, 42, 4, 4)
                love.graphics.setColor(Data.RARITIES[entry.item.rarity].color)
                love.graphics.print(entry.item.name, ix + 10, ry + 5)
                love.graphics.setColor(0.75, 0.82, 0.9, 1)
                love.graphics.print(string.format("50%%:%d + Ship(%.1f LY):%d = %d px", entry.baseHalf, entry.distLY, entry.deliveryFee, entry.reclaimCost), ix + 10, ry + 22)
                addBtn("hm_rec_" .. i, ix + iw - 204, ry + 7, 94, 28, "Buy Back", function()
                    if state.pixels >= entry.reclaimCost then
                        local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = entry.item })
                        if ok then
                            state.pixels = state.pixels - entry.reclaimCost
                            table.remove(state.impound, i)
                            Data.playSfx(assets, "cash"); saveGame()
                        else toast(err) end
                    else toast("Need more Pixels (or Finance on Debt)") end
                end)
                addBtn("hm_recd_" .. i, ix + iw - 102, ry + 7, 94, 28, "On Debt", function()
                    local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = entry.item })
                    if ok then
                        state.debt = state.debt + entry.reclaimCost
                        table.remove(state.impound, i)
                        toast("Financed on Debt! +" .. entry.reclaimCost .. " px")
                        Data.playSfx(assets, "cash"); saveGame()
                    else toast(err) end
                end, {0.52, 0.24, 0.24})
            end
        end

    elseif hubOverlay == "depot" then
        local leftW = math.floor(pw * 0.44)
        local rx = px + leftW + 30
        local rw = pw - leftW - 50

        love.graphics.setColor(0.38, 0.92, 1.0, 1)
        love.graphics.print("LOANER ARMORY (charged to Pixels or Debt)", px + 20, py + 18)
        for i, lc in ipairs(Data.LOANER_CATALOG) do
            local ry = py + 48 + (i - 1) * 44
            addBtn("hd_loan_" .. i, px + 20, ry, leftW - 20, 36, string.format("Rent %s (%d px | returns on death)", lc.name, lc.rent), function()
                local lw = Data.makeWeapon(math.random(1, 999999), 1, 1, true, lc.kind, lc.sub)
                local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = lw })
                if ok then
                    if state.pixels >= lc.rent then state.pixels = state.pixels - lc.rent
                    else state.debt = state.debt + (lc.rent - state.pixels); state.pixels = 0 end
                    toast("Rented " .. lc.name .. "!")
                    Data.playSfx(assets, "cash"); saveGame()
                else toast(err) end
            end)
        end
        addBtn("hd_crate", px + 20, py + 208, leftW - 20, 40, string.format("Roll Rare+ Weapon Crate (%d px)", CRATE_COST), function()
            if state.pixels >= CRATE_COST then
                local w = Data.makeWeapon(math.random(1, 999999), math.max(1, cur.threat + 1), math.random(3, 5))
                local ok, err = Entities.tryAddToBackpack(state, { kind = "item", item = w })
                if ok then state.pixels = state.pixels - CRATE_COST; toast("Unboxed: " .. w.name); Data.playSfx(assets, "levelup"); saveGame()
                else toast(err) end
            else toast("Not enough Pixels!") end
        end, {0.32, 0.24, 0.56})

        love.graphics.setColor(0.95, 0.72, 0.28, 1)
        love.graphics.print(string.format("FUEL DEPOT (Ship Bay %d/%d Bulk)", Galaxy.fuelBayUsedBulk(state.ship), state.ship.maxFuelBulk), rx, py + 18)
        for i, fd in ipairs(Data.FUELS) do
            local ry = py + 48 + (i - 1) * 58
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", rx, ry, rw, 50, 4, 4)
            love.graphics.setColor(fd.color)
            love.graphics.print(string.format("%s — %d px", fd.name, fd.cost), rx + 12, ry + 6)
            love.graphics.setColor(0.76, 0.84, 0.92, 1)
            love.graphics.print(string.format("%d Bulk | +%.0f LY | Sell: %d px", fd.bulk, fd.power, fd.sellValue), rx + 12, ry + 26)
            addBtn("hd_buyf_" .. fd.id, rx + rw - 128, ry + 11, 118, 28, "Buy -> Ship", function()
                if state.pixels >= fd.cost then
                    local ok, err = Galaxy.addFuelToBay(state.ship, fd.id)
                    if ok then state.pixels = state.pixels - fd.cost; Data.playSfx(assets, "cash"); saveGame()
                    else toast(err) end
                else toast("Not enough Pixels!") end
            end)
        end

        love.graphics.setColor(0.95, 0.68, 0.28, 1)
        love.graphics.print("SHIP FUEL BAY (Sell 25% / Drop)", rx, py + 236)
        local bayRow = 0
        for _, fd in ipairs(Data.FUELS) do
            local qty, remSum, lastIdx = 0, 0, nil
            for ci, c in ipairs(state.ship.fuelBay) do
                if c.id == fd.id then qty = qty + 1; remSum = remSum + (c.rem or fd.power); lastIdx = ci end
            end
            if qty > 0 and lastIdx then
                local ry = py + 262 + bayRow * 32
                bayRow = bayRow + 1
                love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
                love.graphics.rectangle("fill", rx, ry, rw, 28, 4, 4)
                love.graphics.setColor(fd.color)
                love.graphics.print(string.format("%s x%d (%.1f LY | %dB)", fd.short, qty, remSum, fd.bulk * qty), rx + 10, ry + 7)
                local c = state.ship.fuelBay[lastIdx]
                local baseSv = fd.sellValue or math.floor(fd.cost * Data.FUEL_SELL_RATIO)
                local sv = math.floor(baseSv * ((c.rem or fd.power) / fd.power) + 0.5)
                local rmIdx = lastIdx
                addBtn("hd_sellb_" .. fd.id, rx + rw - 148, ry + 4, 76, 20, "Sell +" .. sv, function()
                    if state.ship.fuelBay[rmIdx] and state.ship.fuelBay[rmIdx].id == fd.id then
                        table.remove(state.ship.fuelBay, rmIdx); state.pixels = state.pixels + sv
                        toast("Sold " .. fd.short .. " for " .. sv .. " px"); Data.playSfx(assets, "cash"); saveGame()
                    end
                end, {0.42, 0.24, 0.16})
                addBtn("hd_dropb_" .. fd.id, rx + rw - 66, ry + 4, 58, 20, "Drop", function()
                    if state.ship.fuelBay[rmIdx] and state.ship.fuelBay[rmIdx].id == fd.id then
                        table.remove(state.ship.fuelBay, rmIdx); toast("Discarded " .. fd.short); saveGame()
                    end
                end, {0.38, 0.16, 0.18})
            end
        end

    elseif hubOverlay == "qol" then
        love.graphics.setColor(0.45, 0.92, 1.0, 1)
        love.graphics.print("QUALITY-OF-LIFE & SHIP UPGRADES", px + 22, py + 18)
        local upgrades = {
            {
                id = "holster2", name = "Weapon Holster Mk.II (Unlocks Slot 2)",
                desc = "Carry 2 weapons simultaneously. 1.5s swap animation [1/2/Q].",
                cost = 400, done = state.maxWeaponSlots >= 2,
                apply = function() state.maxWeaponSlots = 2 end,
            },
            {
                id = "holster3", name = "Weapon Holster Mk.III (Unlocks Slot 3)",
                desc = "Carry 3 weapons simultaneously. 1.5s swap animation [1/2/3/Q].",
                cost = 1100, done = state.maxWeaponSlots >= 3, req = state.maxWeaponSlots >= 2,
                apply = function() state.maxWeaponSlots = 3 end,
            },
            {
                id = "bp_up", name = "Backpack Exo-Frame (+8 Bulk)",
                desc = "Current: " .. state.maxBackpackBulk .. " Bulk (Tier " .. state.backpackTier .. "/3).",
                cost = 220 + state.backpackTier * 200, done = state.backpackTier >= 3,
                apply = function() state.backpackTier = state.backpackTier + 1; state.maxBackpackBulk = state.maxBackpackBulk + 8 end,
            },
            {
                id = "fuel_up", name = "Ship Fuel Bay Expansion (+8 Fuel Bulk)",
                desc = "Current: " .. state.ship.maxFuelBulk .. " Bulk (Tier " .. state.fuelBayTier .. "/3).",
                cost = 260 + state.fuelBayTier * 220, done = state.fuelBayTier >= 3,
                apply = function() state.fuelBayTier = state.fuelBayTier + 1; state.ship.maxFuelBulk = state.ship.maxFuelBulk + 8 end,
            },
            {
                id = "scanner", name = "Portal & Vault Boss Telemetry Scanner",
                desc = "Displays on-planet HUD compass arrows pointing to nearest Portal & Vault Boss.",
                cost = 300, done = state.hasScanner,
                apply = function() state.hasScanner = true end,
            },
        }
        for i, u in ipairs(upgrades) do
            local ry = py + 58 + (i - 1) * 76
            love.graphics.setColor(0.12, 0.16, 0.24, 0.95)
            love.graphics.rectangle("fill", px + 22, ry, pw - 44, 66, 6, 6)
            love.graphics.setColor(u.done and {0.42, 0.95, 0.56} or {0.95, 0.96, 1})
            love.graphics.print(u.name, px + 38, ry + 11)
            love.graphics.setColor(0.75, 0.82, 0.9, 1)
            love.graphics.print(u.desc, px + 38, ry + 33)
            local canBuy = (not u.done) and (u.req == nil or u.req) and state.pixels >= u.cost
            addBtn("hq_" .. u.id, px + pw - 210, ry + 16, 170, 34, u.done and "OWNED" or ("BUY  " .. u.cost .. " px"), function()
                if state.pixels >= u.cost then
                    state.pixels = state.pixels - u.cost
                    u.apply()
                    Data.playSfx(assets, "levelup")
                    saveGame()
                end
            end, u.done and {0.18, 0.42, 0.26} or nil, canBuy)
        end
    end
end

local function drawTitleScreen(sw, sh)
    love.graphics.setColor(0.03, 0.04, 0.08, 1)
    love.graphics.rectangle("fill", 0, 0, sw, sh)
    for i = 1, STAR_BG_COUNT do
        local sx = (Data.hash(7, i, 1) % sw)
        local sy = (Data.hash(7, i, 2) % sh)
        love.graphics.setColor(0.85, 0.90, 1.0, 0.35 + (i % 4) * 0.15)
        love.graphics.rectangle("fill", sx, sy, 2, 2)
    end

    local panelH = state and (TITLE_PANEL_H + TITLE_BTN_GAP) or TITLE_PANEL_H
    local px = math.floor((sw - TITLE_PANEL_W) * 0.5)
    local py = math.floor((sh - panelH) * 0.5)
    love.graphics.setColor(0.07, 0.10, 0.17, 0.96)
    love.graphics.rectangle("fill", px, py, TITLE_PANEL_W, panelH, 8, 8)
    love.graphics.setColor(0.42, 0.72, 0.95, 1)
    love.graphics.rectangle("line", px, py, TITLE_PANEL_W, panelH, 8, 8)

    love.graphics.setColor(0.45, 0.88, 1.0, 1)
    love.graphics.printf("STARSTRIDER // CORPORATE FRONTIER", px, py + 24, TITLE_PANEL_W, "center")
    love.graphics.setColor(0.75, 0.82, 0.92, 0.9)
    love.graphics.printf("Select Session", px, py + 50, TITLE_PANEL_W, "center")

    love.graphics.setColor(0.11, 0.15, 0.24, 0.92)
    love.graphics.rectangle("fill", px + 36, py + 78, TITLE_PANEL_W - 72, 54, 5, 5)
    if savedPreview then
        local sn = Galaxy.getNodeByKey(savedPreview.seed, savedPreview.currentNodeKey)
        love.graphics.setColor(0.92, 0.96, 1.0, 0.95)
        love.graphics.printf(
            string.format("Saved Game: LVL %d  |  %d px  |  Debt: %d px\nLocation: %s",
                savedPreview.level or 1, savedPreview.pixels or 0, savedPreview.debt or 0, sn.name),
            px + 44, py + 88, TITLE_PANEL_W - 88, "center"
        )
    else
        love.graphics.setColor(0.65, 0.70, 0.80, 0.9)
        love.graphics.printf("No saved game found.", px + 44, py + 97, TITLE_PANEL_W - 88, "center")
    end

    local bx = math.floor((sw - TITLE_BTN_W) * 0.5)
    local by = py + 150
    if state ~= nil then
        addBtn("t_resume", bx, by, TITLE_BTN_W, TITLE_BTN_H, "Resume Current Session", function()
            titleOpen = false
        end)
        by = by + TITLE_BTN_GAP
    end
    addBtn("t_load", bx, by, TITLE_BTN_W, TITLE_BTN_H, "Load Saved Game", function()
        local s = loadGame() or savedPreview
        if s then
            activateState(s, false)
            toast("Saved game loaded.")
        else
            toast("No valid save found.")
        end
    end, {0.18, 0.48, 0.34}, savedPreview ~= nil)
    by = by + TITLE_BTN_GAP
    addBtn("t_new", bx, by, TITLE_BTN_W, TITLE_BTN_H, "Start New Game", function()
        activateState(newGameState(), true)
        savedPreview = state
        toast("New game started at Aegis Central Hub!")
    end, {0.22, 0.42, 0.64})
    by = by + TITLE_BTN_GAP
    addBtn("t_quit", bx, by, TITLE_BTN_W, TITLE_BTN_H, "Quit", function()
        love.event.quit(0)
    end, {0.38, 0.18, 0.20})
end

function love.draw()
    buttons = {}
    local sw, sh = love.graphics.getDimensions()

    if titleOpen or not state then
        drawTitleScreen(sw, sh)
        if toastTimer > 0 then
            love.graphics.setColor(0.06, 0.10, 0.18, math.min(0.95, toastTimer * 1.4))
            love.graphics.rectangle("fill", sw * 0.5 - 230, 62, 460, 30, 5, 5)
            love.graphics.setColor(1.0, 0.92, 0.45, math.min(1, toastTimer * 1.5))
            love.graphics.printf(toastMsg, sw * 0.5 - 222, 70, 444, "center")
        end
        return
    end

    if ctx ~= nil and (state.location == "planet" or state.location == "hub") then
        local camX = player.x - sw * 0.5
        local camY = player.y - 34 - sh * 0.5
        local mx, my = love.mouse.getPosition()
        local aimAngle = math.atan2(my - (sh * 0.5 - 8), mx - sw * 0.5)
        local t = state.gameTime

        World.drawBackground(ctx.world, camX, camY, sw, sh, t, assets)
        World.drawDecor(ctx.world, assets, camX, camY, sw, sh, t)
        World.drawTiles(ctx.world, assets, camX, camY, sw, sh, t)
        Entities.drawWorldObjects(ctx, assets, camX, camY, sw, sh, t)
        Entities.drawPlayer(player, state, assets, sw * 0.5, sh * 0.5 + 34, aimAngle)
        World.drawLighting(ctx.world, assets, camX, camY, sw, sh, player, aimAngle, ctx.projectiles)
        drawPlanetHUD(sw, sh, ctx.world, aimAngle)

        if invOpen then
            love.graphics.setColor(0, 0, 0, 0.65)
            love.graphics.rectangle("fill", 0, 0, sw, sh)
            drawCargoPanel(60, 48, sw - 120, sh - 96)
            addBtn("close_inv", sw - 160, 56, 86, 26, "Close", function() invOpen = false end)
        elseif state.location == "hub" and hubOverlay ~= nil then
            drawHubOverlay(sw, sh)
        end

        if deathModal and state.lastDeathReport then
            local r = state.lastDeathReport
            love.graphics.setColor(0, 0, 0, 0.72)
            love.graphics.rectangle("fill", 0, 0, sw, sh)
            local mw, mh = 540, 260
            local mx0, my0 = (sw - mw) * 0.5, (sh - mh) * 0.5
            love.graphics.setColor(0.10, 0.12, 0.18, 0.98)
            love.graphics.rectangle("fill", mx0, my0, mw, mh, 10, 10)
            love.graphics.setColor(1.0, 0.36, 0.36, 1)
            love.graphics.rectangle("line", mx0, my0, mw, mh, 10, 10)
            love.graphics.printf("RESUSCITATED AT " .. string.upper(r.hubName), mx0, my0 + 24, mw, "center")
            love.graphics.setColor(0.92, 0.94, 0.98, 1)
            love.graphics.printf(string.format(
                "Origin: %s (%.1f LY away)\n\nFlat Healing Bill: %d px\nGear Impounded: %d item(s) at 50%% value + distance fee\nCurrent Corporate Debt: %d px (5%% interest / 60s)\n\nTip: Speak with Dr. Vance right beside you to reclaim gear.",
                r.originName, r.distLY, r.medFee, r.impoundedCount, r.debtNow
            ), mx0 + 26, my0 + 60, mw - 52, "left")
            addBtn("dm_ok", mx0 + mw * 0.5 - 100, my0 + mh - 54, 200, 36, "Wake Up in Med-Bay", function() deathModal = false end, {0.22, 0.52, 0.74})
        end
    else
        drawBridgeUI()
    end

    if pauseOpen then
        love.graphics.setColor(0, 0, 0, 0.72)
        love.graphics.rectangle("fill", 0, 0, sw, sh)
        local mx = math.floor((sw - PAUSE_PANEL_W) * 0.5)
        local my = math.floor((sh - PAUSE_PANEL_H) * 0.5)
        local bx = mx + math.floor((PAUSE_PANEL_W - PAUSE_BTN_W) * 0.5)
        local hasSave = love.filesystem and love.filesystem.getInfo("savegame.lua") ~= nil
        love.graphics.setColor(0.08, 0.11, 0.18, 0.98)
        love.graphics.rectangle("fill", mx, my, PAUSE_PANEL_W, PAUSE_PANEL_H, 8, 8)
        love.graphics.setColor(0.42, 0.72, 0.95, 1)
        love.graphics.rectangle("line", mx, my, PAUSE_PANEL_W, PAUSE_PANEL_H, 8, 8)
        love.graphics.printf("PAUSED", mx, my + 20, PAUSE_PANEL_W, "center")
        addBtn("p_res", bx, my + 56, PAUSE_BTN_W, PAUSE_BTN_H, "Resume", function() pauseOpen = false end)
        addBtn("p_sav", bx, my + 56 + PAUSE_BTN_GAP, PAUSE_BTN_W, PAUSE_BTN_H, "Save Game", function()
            saveGame(); savedPreview = state; toast("Saved!"); pauseOpen = false
        end)
        addBtn("p_load", bx, my + 56 + PAUSE_BTN_GAP * 2, PAUSE_BTN_W, PAUSE_BTN_H, "Load Saved Game", function()
            local s = loadGame()
            if s then activateState(s, false); toast("Saved game loaded.")
            else toast("No valid save found.") end
        end, {0.18, 0.48, 0.34}, hasSave)
        addBtn("p_new", bx, my + 56 + PAUSE_BTN_GAP * 3, PAUSE_BTN_W, PAUSE_BTN_H, "Start New Game", function()
            activateState(newGameState(), true)
            savedPreview = state
            toast("New game started at Aegis Central Hub!")
        end, {0.52, 0.22, 0.22})
        addBtn("p_menu", bx, my + 56 + PAUSE_BTN_GAP * 4, PAUSE_BTN_W, PAUSE_BTN_H, "Main Menu", function()
            pauseOpen = false
            savedPreview = loadGame()
            titleOpen = true
        end)
        addBtn("p_mus", bx, my + 56 + PAUSE_BTN_GAP * 5, PAUSE_BTN_W, PAUSE_BTN_H, "Music: " .. (musicMuted and "OFF [M]" or "ON [M]"), function()
            musicMuted = not musicMuted
            updateMusic()
        end)
    end

    if toastTimer > 0 then
        love.graphics.setColor(0.06, 0.10, 0.18, math.min(0.95, toastTimer * 1.4))
        love.graphics.rectangle("fill", sw * 0.5 - 230, 62, 460, 30, 5, 5)
        love.graphics.setColor(1.0, 0.92, 0.45, math.min(1, toastTimer * 1.5))
        love.graphics.printf(toastMsg, sw * 0.5 - 222, 70, 444, "center")
    end
end
