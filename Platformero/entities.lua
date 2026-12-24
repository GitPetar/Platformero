local Data = require("data")
local World = require("world")
local Galaxy = require("galaxy")

local Entities = {}

Entities.SWAP_DURATION = 1.50 -- Tactile 1.5-second holster/draw animation
Entities.GRAVITY = 1080

-- Compute derived player stats from RPG allocations + Armor + Tech
function Entities.recalcStats(state, player)
    local st = state.stats
    local armor = state.equipped.armor
    local tech = state.equipped.tech
    local maxHP = 100 + st.vit * 18 + (armor and armor.maxHP or 0)
    local maxEN = 100 + st.cap * 16 + (armor and armor.maxEnergy or 0)
    local def = st.vit * 1 + (armor and armor.defense or 0)
    local dmgMult = 1.0 + st.pwr * 0.08
    local spd = 250 * (1.0 + st.agi * 0.03)
    if tech and tech.techId == "magboots" then spd = spd * 1.22 end
    local jumpVel = (tech and tech.techId == "magboots") and 525 or 470

    player.maxHP = maxHP
    player.maxEnergy = maxEN
    player.defense = def
    player.dmgMult = dmgMult
    player.speed = spd
    player.jumpVel = jumpVel
    player.techId = tech and tech.techId or nil
    if player.hp > maxHP then player.hp = maxHP end
    if player.energy > maxEN then player.energy = maxEN end
end

function Entities.newPlayer(state)
    local p = {
        x = 0, y = 0, vx = 0, vy = 0,
        w = 24, h = 52, -- hitbox inside 64x64 humanoid visual frame
        facing = 1,
        hp = 100, maxHP = 100,
        energy = 100, maxEnergy = 100,
        energyDelay = 0,
        defense = 0, dmgMult = 1, speed = 250, jumpVel = 470,
        onGround = false,
        coyote = 0,
        jumpsUsed = 0,
        dashTimer = 0, dashCd = 0, dashDir = 1,
        invuln = 0,
        parryTimer = 0,
        -- Active weapon slot (1..state.maxWeaponSlots) + 1.5s swap timer
        activeSlot = 1,
        pendingSlot = nil,
        swapTimer = 0,
        attackCd = 0,
        altCd = 0,
        slashTimer = 0, slashAngle = 0, slashReach = 64, slashArc = 2, slashCol = {1, 1, 1},
        animTime = 0,
        dropTimer = 0,
    }
    Entities.recalcStats(state, p)
    p.hp = p.maxHP
    p.energy = p.maxEnergy
    return p
end

-- Request swapping to weapon slot (triggers 1.5s animation!)
function Entities.requestSwap(state, player, targetSlot, assets)
    if targetSlot < 1 or targetSlot > state.maxWeaponSlots then return false end
    if targetSlot == player.activeSlot and player.swapTimer <= 0 then return false end
    player.pendingSlot = targetSlot
    player.swapTimer = Entities.SWAP_DURATION
    player.attackCd = 0
    Data.playSfx(assets, "swap")
    return true
end

function Entities.activeWeapon(state, player)
    return state.weaponSlots[player.activeSlot]
end

-- Spawn enemies for the active planet & vault boss arena
function Entities.populatePlanet(world, node)
    local enemies = {}
    local rng = Data.newRng(node.planetSeed + 777)
    local tm = 1 + (node.threat - 1) * 0.52

    for _, m in ipairs(world.spawnMarkers) do
        local e = {
            x = m.x, y = m.y, vx = 0, vy = 0,
            kind = m.kind,
            facing = rng:next() < 0.5 and 1 or -1,
            aiTimer = rng:next() * 1.5,
            shootCd = 0.6 + rng:next() * 1.4,
            patrolDir = rng:next() < 0.5 and 1 or -1,
            burnTimer = 0, burnDps = 0,
            slowTimer = 0,
            hitFlash = 0,
            animTime = rng:next() * 10,
            variant = rng:int(0, 1),
            onGround = false,
        }
        if m.kind == "raider" then
            e.w, e.h = 24, 52
            e.hp = math.floor(42 * tm)
            e.dmg = math.floor(11 * tm)
            e.speed = 118
            e.xp = 24 * node.threat
        elseif m.kind == "stalker" then
            e.w, e.h = 34, 28
            e.hp = math.floor(34 * tm)
            e.dmg = math.floor(13 * tm)
            e.speed = 158
            e.xp = 20 * node.threat
        else -- drone
            e.w, e.h = 30, 24
            e.hp = math.floor(28 * tm)
            e.dmg = math.floor(10 * tm)
            e.speed = 105
            e.flying = true
            e.baseY = m.y - 44
            e.xp = 22 * node.threat
        end
        e.maxHP = e.hp
        enemies[#enemies + 1] = e
    end

    -- Spawn Vault Guardian Mini-Boss OR The Sovereign Architect Final Boss!
    local bs = world.bossSpawn
    if bs then
        if bs.isOmega then
            enemies[#enemies + 1] = {
                x = bs.x, y = bs.y, vx = 0, vy = 0,
                w = 68, h = 112,
                kind = "boss",
                name = "THE SOVEREIGN ARCHITECT",
                isBoss = true, isOmega = true,
                hp = 1650, maxHP = 1650,
                dmg = 34, speed = 135,
                phase = 1,
                facing = -1, aiTimer = 0, shootCd = 1.6, slamCd = 4.2,
                burnTimer = 0, burnDps = 0, slowTimer = 0, hitFlash = 0, animTime = 0,
                xp = 500,
            }
        else
            enemies[#enemies + 1] = {
                x = bs.x, y = bs.y, vx = 0, vy = 0,
                w = 34, h = 58,
                kind = "guardian",
                name = "Vault Guardian Mk." .. node.threat,
                isBoss = true, isOmega = false,
                hp = math.floor(165 * tm), maxHP = math.floor(165 * tm),
                dmg = math.floor(20 * tm), speed = 112,
                facing = -1, aiTimer = 0, shootCd = 1.3, patrolDir = -1,
                burnTimer = 0, burnDps = 0, slowTimer = 0, hitFlash = 0, animTime = 0,
                xp = 95 * node.threat,
            }
        end
    end

    return enemies
end

local function spawnText(ctx, x, y, text, color)
    ctx.texts[#ctx.texts + 1] = { x = x, y = y, vy = -52, text = text, color = color or {1, 1, 1}, life = 0.85 }
end

local function spawnParticles(ctx, x, y, color, count, speed)
    count = count or 6
    speed = speed or 140
    for _ = 1, count do
        local a = math.random() * math.pi * 2
        local s = speed * (0.4 + math.random() * 0.7)
        ctx.particles[#ctx.particles + 1] = {
            x = x, y = y,
            vx = math.cos(a) * s, vy = math.sin(a) * s - 40,
            color = color, life = 0.25 + math.random() * 0.28, size = 2 + math.random() * 3,
        }
    end
end

local function spawnFx(ctx, kind, x, y, dur, scale)
    ctx.fx = ctx.fx or {}
    ctx.fx[#ctx.fx + 1] = { kind = kind, x = x, y = y, t = 0, dur = dur or 0.36, scale = scale or 1.4 }
end

local function addLootDrop(ctx, x, y, payload)
    ctx.loot[#ctx.loot + 1] = {
        x = x, y = y - 16, vx = (math.random() - 0.5) * 90, vy = -180 - math.random() * 80,
        payload = payload,
        bob = math.random() * 6,
    }
end

function Entities.grantXP(state, player, amount, ctx, assets)
    state.xp = state.xp + amount
    while state.xp >= state.xpNext do
        state.xp = state.xp - state.xpNext
        state.level = state.level + 1
        state.statPoints = state.statPoints + 2
        state.xpNext = math.floor(state.xpNext * 1.38 + 40)
        Entities.recalcStats(state, player)
        player.hp = player.maxHP
        player.energy = player.maxEnergy
        if ctx then
            spawnText(ctx, player.x, player.y - 68, "LEVEL UP! +2 Stat Pts", {1.0, 0.88, 0.25})
            spawnParticles(ctx, player.x, player.y - 30, {1.0, 0.88, 0.25}, 18, 220)
        end
        Data.playSfx(assets, "levelup")
        if ctx and ctx.onAutoSave then ctx.onAutoSave() end
    end
end

function Entities.damageEnemy(ctx, state, player, e, dmg, knockX, knockY, elem, assets)
    if e.hp <= 0 then return end
    e.hp = e.hp - dmg
    e.hitFlash = 0.12
    local kbMult = e.isBoss and (e.isOmega and 0.08 or 0.35) or 1.0
    e.vx = e.vx + (knockX or 0) * kbMult
    e.vy = e.vy + (knockY or 0) * kbMult

    local ec = {1, 0.95, 0.8}
    if elem == "plasma" then
        e.burnTimer = 3.0; e.burnDps = math.max(e.burnDps or 0, dmg * 0.22)
        ec = {1.0, 0.50, 0.20}
    elseif elem == "cryo" then
        e.slowTimer = 3.0
        ec = {0.35, 0.88, 1.0}
    elseif elem == "volt" then
        ec = {0.98, 0.95, 0.28}
        -- Chain spark to 1 nearby enemy
        for _, o in ipairs(ctx.enemies) do
            if o ~= e and o.hp > 0 then
                local dx = World.shortestDX(o.x, e.x)
                local dy = o.y - e.y
                if dx * dx + dy * dy < 150 * 150 then
                    local cd = math.max(2, math.floor(dmg * 0.45))
                    o.hp = o.hp - cd
                    o.hitFlash = 0.1
                    spawnText(ctx, o.x, o.y - o.h, tostring(cd), ec)
                    break
                end
            end
        end
    end

    spawnText(ctx, e.x + (math.random() - 0.5) * 14, e.y - e.h - 4, tostring(dmg), ec)
    spawnParticles(ctx, e.x, e.y - e.h * 0.5, ec, 5, 130)
    Data.playSfx(assets, "hit")

    if e.hp <= 0 then
        local th = ctx.world.node.threat
        local pxVal = math.floor((e.isOmega and 1200 or (e.isBoss and 180 or 18)) * (1 + (th - 1) * 0.45))
        addLootDrop(ctx, e.x, e.y, { kind = "pixels", amount = pxVal })
        Entities.grantXP(state, player, e.xp or 20, ctx, assets)
        spawnParticles(ctx, e.x, e.y - e.h * 0.5, {1.0, 0.55, 0.22}, e.isBoss and 28 or 12, e.isBoss and 260 or 180)
        spawnFx(ctx, "fxExplode", e.x, e.y - e.h * 0.5, e.isBoss and 0.52 or 0.36, e.isBoss and 2.6 or 1.55)
        Data.playSfx(assets, "explosion")

        -- Loot rolls
        local roll = math.random()
        if e.isOmega then
            state.victory = true
            state.bossDefeated = true
            addLootDrop(ctx, e.x - 20, e.y, { kind = "item", item = Data.makeWeapon(math.random(1, 999999), 5, 5) })
            addLootDrop(ctx, e.x + 20, e.y, { kind = "fuel", fuelId = "antimatter" })
            if ctx.onToast then ctx.onToast("VICTORY! THE SOVEREIGN ARCHITECT DEFEATED!") end
            if ctx.onAutoSave then ctx.onAutoSave() end
        elseif e.isBoss then
            addLootDrop(ctx, e.x - 16, e.y, { kind = "item", item = Data.makeWeapon(math.random(1, 999999), th, math.min(5, math.max(3, th))) })
            addLootDrop(ctx, e.x + 16, e.y, { kind = "fuel", fuelId = th >= 3 and "antimatter" or "refined" })
            if ctx.onToast then ctx.onToast("Vault Guardian defeated! Boss Cache unlocked.") end
        elseif roll < 0.20 then
            local seed = math.random(1, 999999)
            local item = math.random() < 0.72 and Data.makeWeapon(seed, th) or (math.random() < 0.6 and Data.makeArmor(seed, th) or Data.makeTech(seed, th))
            addLootDrop(ctx, e.x, e.y, { kind = "item", item = item })
        elseif roll < 0.38 then
            local fid = (th >= 4 and math.random() < 0.35) and "antimatter" or ((th >= 2 and math.random() < 0.55) and "refined" or "crude")
            addLootDrop(ctx, e.x, e.y, { kind = "fuel", fuelId = fid })
        elseif roll < 0.52 then
            addLootDrop(ctx, e.x, e.y, { kind = "stim", amount = 1 })
        end
    end
end

local function explode(ctx, state, player, x, y, rad, dmg, elem, color, assets)
    spawnParticles(ctx, x, y, color or {1, 0.5, 0.15}, 18, rad * 2.2)
    spawnFx(ctx, "fxExplode", x, y, 0.40, math.max(1.5, rad / 42))
    Data.playSfx(assets, "explosion")
    for _, e in ipairs(ctx.enemies) do
        if e.hp > 0 then
            local dx = World.shortestDX(e.x, x)
            local dy = (e.y - e.h * 0.5) - y
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= rad + e.w * 0.5 then
                local inv = d > 1 and (1 / d) or 1
                Entities.damageEnemy(ctx, state, player, e, dmg, dx * inv * 240, -160, elem, assets)
            end
        end
    end
end

local function firePrimary(ctx, state, player, w, angle, assets)
    local dmg = math.max(1, math.floor(w.damage * player.dmgMult))
    local ox = player.x + math.cos(angle) * 24
    local oy = player.y - 34 + math.sin(angle) * 24

    if w.kind == "ranged" then
        if player.energy < w.energy then
            if ctx.onToast then ctx.onToast("Low Energy!") end
            player.attackCd = 0.2
            return
        end
        player.energy = player.energy - w.energy
        player.energyDelay = 0.65
        player.attackCd = w.rate
        for _ = 1, w.pellets do
            local a = angle + (math.random() - 0.5) * w.spread
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = ox, y = oy,
                vx = math.cos(a) * w.speed, vy = math.sin(a) * w.speed,
                fromPlayer = true, dmg = dmg, elem = w.element, color = w.elemColor,
                pierce = w.pierce, blast = w.blast or 0, grav = w.sub == "launcher" and 360 or 0,
                life = 1.4, r = w.sub == "launcher" and 7 or (w.pierce and 4 or 4),
            }
        end
        Data.playSfx(assets, "shoot")
    else
        player.attackCd = w.rate
        player.slashTimer = 0.16
        player.meleeAnimTimer = 0.32
        player.slashAngle = angle
        player.slashReach = w.reach
        player.slashArc = w.arc
        player.slashCol = w.elemColor
        Data.playSfx(assets, "melee")

        for _, e in ipairs(ctx.enemies) do
            if e.hp > 0 then
                local dx = World.shortestDX(e.x, player.x)
                local dy = (e.y - e.h * 0.5) - (player.y - 30)
                local d = math.sqrt(dx * dx + dy * dy)
                if d <= w.reach + e.w * 0.5 then
                    local ea = math.atan2(dy, dx)
                    local da = math.abs(((ea - angle + math.pi) % (math.pi * 2)) - math.pi)
                    if da <= w.arc * 0.55 then
                        Entities.damageEnemy(ctx, state, player, e, dmg, math.cos(angle) * w.knock, -120, w.element, assets)
                    end
                end
            end
        end
    end
end

local function fireAlt(ctx, state, player, w, angle, assets)
    if player.altCd > 0 or player.energy < w.altEnergy then return end
    player.energy = player.energy - w.altEnergy
    player.energyDelay = 0.75
    player.altCd = w.altCd
    local dmg = math.max(4, math.floor(w.damage * player.dmgMult))
    Data.playSfx(assets, "alt")

    if w.altId == "grenade" then
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = player.x + math.cos(angle) * 22, y = player.y - 34,
            vx = math.cos(angle) * 440, vy = math.sin(angle) * 440 - 150,
            fromPlayer = true, dmg = math.floor(dmg * 2.2), elem = "plasma",
            color = {1, 0.55, 0.15}, blast = 105, grav = 780, life = 1.6, r = 7,
        }
    elseif w.altId == "burst" then
        for i = 0, 3 do
            local a = angle + (i - 1.5) * 0.06
            ctx.projectiles[#ctx.projectiles + 1] = {
                x = player.x + math.cos(a) * 24, y = player.y - 34 + math.sin(a) * 24,
                vx = math.cos(a) * (w.speed or 800) * 1.15, vy = math.sin(a) * (w.speed or 800) * 1.15,
                fromPlayer = true, dmg = math.floor(dmg * 0.9), elem = w.element, color = w.elemColor,
                life = 1.3, r = 4,
            }
        end
    elseif w.altId == "emp" then
        explode(ctx, state, player, player.x, player.y - 26, 155, math.floor(dmg * 1.6), "cryo", {0.35, 0.92, 1.0}, assets)
    elseif w.altId == "recoil" then
        ctx.projectiles[#ctx.projectiles + 1] = {
            x = player.x + math.cos(angle) * 24, y = player.y - 34,
            vx = math.cos(angle) * 1050, vy = math.sin(angle) * 1050,
            fromPlayer = true, dmg = math.floor(dmg * 2.6), elem = w.element, color = {1, 0.95, 0.3},
            pierce = true, life = 1.1, r = 6,
        }
        player.vx = -math.cos(angle) * 420
        player.vy = math.min(player.vy, -190)
    elseif w.altId == "parry" then
        player.parryTimer = 0.65
        spawnText(ctx, player.x, player.y - 68, "AEGIS PARRY", {0.35, 0.92, 1.0})
    elseif w.altId == "blink" then
        player.invuln = 0.30
        local ox = player.x
        player.x = World.wrapX(player.x + math.cos(angle) * 150)
        player.y = player.y + math.sin(angle) * 35
        for _, e in ipairs(ctx.enemies) do
            if e.hp > 0 then
                local dx = World.shortestDX(e.x, ox)
                if math.abs(dx) < 170 and math.abs(e.y - player.y) < 68 then
                    Entities.damageEnemy(ctx, state, player, e, math.floor(dmg * 1.8), math.cos(angle) * 240, -100, w.element, assets)
                end
            end
        end
        spawnParticles(ctx, player.x, player.y - 26, w.elemColor, 14, 180)
    elseif w.altId == "slam" then
        explode(ctx, state, player, player.x, player.y - 12, 145, math.floor(dmg * 1.9), w.element, w.elemColor, assets)
    elseif w.altId == "whirlwind" then
        player.slashTimer = 0.28
        player.meleeAnimTimer = 0.38
        player.slashAngle = angle
        player.slashReach = (w.reach or 72) + 22
        player.slashArc = math.pi * 2
        player.slashCol = w.elemColor
        explode(ctx, state, player, player.x, player.y - 26, (w.reach or 72) + 22, math.floor(dmg * 1.7), w.element, w.elemColor, assets)
    end
end

-- Damage player & trigger Hospital + Reclamation Impound + Debt workflow on death!
function Entities.damagePlayer(ctx, state, player, rawDmg, assets)
    if player.invuln > 0 then return end
    if player.parryTimer > 0 then
        player.parryTimer = 0
        spawnText(ctx, player.x, player.y - 66, "PARRIED!", {0.35, 0.95, 1.0})
        Data.playSfx(assets, "alt")
        return
    end
    local dmg = math.max(1, math.floor(rawDmg - player.defense * 0.55))
    player.hp = player.hp - dmg
    player.invuln = 0.65
    spawnText(ctx, player.x, player.y - 60, "-" .. dmg, {1.0, 0.30, 0.28})
    spawnParticles(ctx, player.x, player.y - 28, {1.0, 0.25, 0.25}, 8, 150)
    Data.playSfx(assets, "hit")

    if player.hp <= 0 then
        Entities.handleDeath(state, player, ctx and ctx.onDeath, assets)
    end
end

-- Warp to nearest Hospital, charge flat healing bill (puts you in Debt!), impound gear at 50% + distance fee
function Entities.handleDeath(state, player, onDeathCb, assets)
    local curNode = Galaxy.getNodeByKey(state.seed, state.currentNodeKey)
    local hub, distLY = Galaxy.nearestHub(state.seed, curNode.x, curNode.y)
    local medFee = 150
    local impoundedCount = 0

    -- Charge flat medical bill; shortfall becomes corporate Debt!
    if state.pixels >= medFee then
        state.pixels = state.pixels - medFee
    else
        local shortfall = medFee - state.pixels
        state.pixels = 0
        state.debt = state.debt + shortfall
    end

    local function impoundItem(item)
        if not item then return end
        if item.isLoaner then return end -- Loaners auto-return to armory
        local deliverFee = math.ceil(distLY * 3.5 * (item.bulk or 1))
        local buyback = math.floor((item.value or 40) * 0.50) + deliverFee
        state.impound[#state.impound + 1] = {
            item = item,
            originName = curNode.name,
            distLY = distLY,
            baseHalf = math.floor((item.value or 40) * 0.50),
            deliveryFee = deliverFee,
            reclaimCost = buyback,
        }
        impoundedCount = impoundedCount + 1
    end

    for i = 1, 3 do
        impoundItem(state.weaponSlots[i])
        state.weaponSlots[i] = nil
    end
    impoundItem(state.equipped.armor)
    state.equipped.armor = nil
    impoundItem(state.equipped.tech)
    state.equipped.tech = nil

    for i = #state.backpack, 1, -1 do
        local entry = state.backpack[i]
        if entry.kind == "item" then
            impoundItem(entry.item)
            table.remove(state.backpack, i)
        end
    end

    -- Reset player & ship at nearest Hospital Hub
    state.currentNodeKey = hub.key
    state.location = "hub"
    state.gameTime = state.gameTime + 30 -- Hospital transit ticks half an interest cycle
    Entities.recalcStats(state, player)
    player.hp = player.maxHP
    player.energy = player.maxEnergy
    player.activeSlot = 1
    player.swapTimer = 0
    player.pendingSlot = nil
    player.invuln = 1.0

    local report = {
        hubName = hub.name,
        originName = curNode.name,
        distLY = distLY,
        medFee = medFee,
        impoundedCount = impoundedCount,
        debtNow = state.debt,
    }
    state.lastDeathReport = report
    Data.playSfx(assets, "portal")
    if onDeathCb then onDeathCb(report) end
    return report
end

-- Helper for player backpack Bulk math
function Entities.backpackUsedBulk(state)
    local b = 0
    for _, e in ipairs(state.backpack) do
        if e.kind == "item" then
            b = b + (e.item.bulk or 1)
        elseif e.kind == "fuel" then
            local def = Data.FUEL_BY_ID[e.fuelId]
            b = b + (def and def.bulk or 1)
        end
    end
    return b
end

function Entities.tryAddToBackpack(state, entry)
    local bulk = 1
    if entry.kind == "item" then
        bulk = entry.item.bulk or 1
    elseif entry.kind == "fuel" then
        local def = Data.FUEL_BY_ID[entry.fuelId]
        bulk = def and def.bulk or 1
    end
    if Entities.backpackUsedBulk(state) + bulk > state.maxBackpackBulk then
        return false, "Backpack full (" .. Entities.backpackUsedBulk(state) .. "/" .. state.maxBackpackBulk .. " Bulk)"
    end
    state.backpack[#state.backpack + 1] = entry
    return true
end

function Entities.update(ctx, state, player, dt, input, assets)
    local world = ctx.world

    -- Timers
    player.invuln = math.max(0, player.invuln - dt)
    player.parryTimer = math.max(0, player.parryTimer - dt)
    player.attackCd = math.max(0, player.attackCd - dt)
    player.altCd = math.max(0, player.altCd - dt)
    player.dashCd = math.max(0, player.dashCd - dt)
    player.slashTimer = math.max(0, player.slashTimer - dt)
    player.meleeAnimTimer = math.max(0, (player.meleeAnimTimer or 0) - dt)
    player.idleTime = (player.idleTime or 0) + dt
    player.dropTimer = math.max(0, player.dropTimer - dt)

    -- 1.5s Weapon Swap timer
    if player.swapTimer > 0 then
        player.swapTimer = player.swapTimer - dt
        if player.swapTimer <= 0 then
            player.swapTimer = 0
            if player.pendingSlot then
                player.activeSlot = player.pendingSlot
                player.pendingSlot = nil
            end
        end
    end

    -- Energy regeneration (classic Starbound pause before regen)
    if player.energyDelay > 0 then
        player.energyDelay = player.energyDelay - dt
    else
        player.energy = math.min(player.maxEnergy, player.energy + (28 + state.stats.cap * 3.5) * dt)
    end

    -- Movement input
    local mx = (input.right and 1 or 0) - (input.left and 1 or 0)
    if input.dash and player.dashCd <= 0 and (player.techId == "dash" or player.techId == "magboots") then
        player.dashTimer = 0.16
        player.dashDir = mx ~= 0 and mx or player.facing
        player.dashCd = 1.0
        player.invuln = math.max(player.invuln, 0.22)
        spawnParticles(ctx, player.x, player.y - 28, {0.35, 0.90, 1.0}, 10, 160)
        Data.playSfx(assets, "jump")
    end

    if player.dashTimer > 0 then
        player.dashTimer = player.dashTimer - dt
        player.vx = player.dashDir * 680
        player.vy = 0
    else
        player.vx = mx * player.speed
        player.vy = math.min(820, player.vy + Entities.GRAVITY * dt)
    end

    if player.onGround then
        player.coyote = 0.10
        player.jumpsUsed = 0
    else
        player.coyote = math.max(0, player.coyote - dt)
    end

    -- Drop through one-way catwalks (S + Space)
    if input.down and input.jumpPressed then
        player.dropTimer = 0.24
    elseif input.jumpPressed then
        if player.coyote > 0 then
            player.vy = -player.jumpVel
            player.coyote = 0
            player.jumpsUsed = 1
            Data.playSfx(assets, "jump")
        elseif player.techId == "doublejump" and player.jumpsUsed < 2 then
            player.vy = -player.jumpVel * 0.92
            player.jumpsUsed = 2
            spawnParticles(ctx, player.x, player.y, {0.8, 0.95, 1.0}, 8, 90)
            Data.playSfx(assets, "jump")
        end
    end

    -- Grav-Hover Tech (Hold Space while falling)
    if player.techId == "hover" and input.jumpHeld and player.vy > 40 and player.energy > 5 then
        player.vy = math.max(40, player.vy - 950 * dt)
        player.energy = player.energy - 18 * dt
        player.energyDelay = 0.25
    end

    local hitHaz = World.moveAndCollide(world, player, dt, player.dropTimer > 0)
    if hitHaz then
        Entities.damagePlayer(ctx, state, player, 12 + world.node.threat * 4, assets)
        player.vy = -340
    end
    if state.location ~= "planet" and not world.isHub then return end

    player.facing = math.cos(input.aimAngle) >= 0 and 1 or -1
    if math.abs(player.vx) > 15 and player.onGround then
        player.animTime = player.animTime + dt * 9
    else
        player.animTime = 0
    end

    -- Attacks blocked during 1.5s weapon swap animation!
    local activeW = Entities.activeWeapon(state, player)
    if activeW and player.swapTimer <= 0 then
        if input.fire and player.attackCd <= 0 then
            firePrimary(ctx, state, player, activeW, input.aimAngle, assets)
        elseif input.alt then
            fireAlt(ctx, state, player, activeW, input.aimAngle, assets)
        end
    end

    -- Update projectiles
    for i = #ctx.projectiles, 1, -1 do
        local pr = ctx.projectiles[i]
        pr.life = pr.life - dt
        pr.vy = pr.vy + (pr.grav or 0) * dt
        pr.x = World.wrapX(pr.x + pr.vx * dt)
        pr.y = pr.y + pr.vy * dt
        local dead = pr.life <= 0

        if not dead and World.isSolid(world, math.floor(pr.x / World.TILE), math.floor(pr.y / World.TILE)) then
            if pr.blast and pr.blast > 0 then
                explode(ctx, state, player, pr.x, pr.y, pr.blast, pr.dmg, pr.elem, pr.color, assets)
            else
                spawnParticles(ctx, pr.x, pr.y, pr.color or {1, 1, 1}, 4, 90)
            end
            dead = true
        end

        if not dead and pr.fromPlayer then
            for _, e in ipairs(ctx.enemies) do
                if e.hp > 0 then
                    local dx = World.shortestDX(pr.x, e.x)
                    local dy = pr.y - (e.y - e.h * 0.5)
                    if math.abs(dx) < e.w * 0.5 + pr.r and math.abs(dy) < e.h * 0.5 + pr.r then
                        if pr.blast and pr.blast > 0 then
                            explode(ctx, state, player, pr.x, pr.y, pr.blast, pr.dmg, pr.elem, pr.color, assets)
                            dead = true
                        else
                            Entities.damageEnemy(ctx, state, player, e, pr.dmg, pr.vx > 0 and 100 or -100, -40, pr.elem, assets)
                            if not pr.pierce then dead = true end
                        end
                        break
                    end
                end
            end
        elseif not dead and not pr.fromPlayer then
            local dx = World.shortestDX(pr.x, player.x)
            local dy = pr.y - (player.y - player.h * 0.5)
            if math.abs(dx) < player.w * 0.5 + pr.r and math.abs(dy) < player.h * 0.5 + pr.r then
                if player.parryTimer > 0 then
                    pr.fromPlayer = true
                    pr.vx = -pr.vx * 1.4
                    pr.vy = -pr.vy * 1.4
                    pr.dmg = pr.dmg * 2
                    pr.color = {0.35, 0.95, 1.0}
                    spawnText(ctx, player.x, player.y - 68, "REFLECT!", {0.35, 0.95, 1.0})
                    Data.playSfx(assets, "alt")
                else
                    Entities.damagePlayer(ctx, state, player, pr.dmg, assets)
                    dead = true
                end
            end
        end

        if dead then table.remove(ctx.projectiles, i) end
    end

    -- Update enemies (only simulate actively when within ~1100 px horizontally for max efficiency!)
    for i = #ctx.enemies, 1, -1 do
        local e = ctx.enemies[i]
        if e.hp <= 0 then
            table.remove(ctx.enemies, i)
        else
            e.hitFlash = math.max(0, e.hitFlash - dt)
            if e.burnTimer > 0 then
                e.burnTimer = e.burnTimer - dt
                if math.floor((e.burnTimer + dt) * 2) ~= math.floor(e.burnTimer * 2) then
                    Entities.damageEnemy(ctx, state, player, e, math.max(2, math.floor(e.burnDps)), 0, 0, nil, assets)
                end
            end
            local slowMult = 1
            if e.slowTimer > 0 then e.slowTimer = e.slowTimer - dt; slowMult = 0.55 end

            local dx = World.shortestDX(player.x, e.x)
            local dy = (player.y - 26) - (e.y - e.h * 0.5)
            local dist = math.sqrt(dx * dx + dy * dy)

            if dist < 860 then
                e.animTime = e.animTime + dt * 6
                if e.flying then
                    local tx = dist > 180 and (dx > 0 and 1 or -1) or (dist < 110 and (dx > 0 and -1 or 1) or 0)
                    e.vx = tx * e.speed * slowMult
                    local wantY = player.y - 105 + math.sin(e.animTime) * 22
                    e.vy = math.max(-140, math.min(140, (wantY - e.y) * 2.5))
                    e.x = World.wrapX(e.x + e.vx * dt)
                    e.y = e.y + e.vy * dt
                    e.shootCd = e.shootCd - dt
                    if e.shootCd <= 0 and dist < 520 then
                        e.shootCd = 2.0
                        local a = math.atan2(dy, dx)
                        ctx.projectiles[#ctx.projectiles + 1] = {
                            x = e.x, y = e.y - 12,
                            vx = math.cos(a) * 340, vy = math.sin(a) * 340,
                            fromPlayer = false, dmg = e.dmg, color = {1, 0.35, 0.25}, life = 2.2, r = 5,
                        }
                    end
                elseif e.kind == "boss" then
                    -- FINAL BOSS: THE SOVEREIGN ARCHITECT (3 phases!)
                    e.phase = e.hp < e.maxHP * 0.35 and 3 or (e.hp < e.maxHP * 0.70 and 2 or 1)
                    e.facing = dx >= 0 and 1 or -1
                    e.vx = (math.abs(dx) > 130 and e.facing or 0) * e.speed * (0.9 + e.phase * 0.12) * slowMult
                    e.vy = math.min(820, e.vy + Entities.GRAVITY * dt)
                    World.moveAndCollide(world, e, dt, false)

                    e.shootCd = e.shootCd - dt
                    e.slamCd = (e.slamCd or 4) - dt
                    if e.shootCd <= 0 and dist < 700 then
                        e.shootCd = e.phase == 3 and 0.95 or (e.phase == 2 and 1.3 or 1.7)
                        local a = math.atan2(dy, dx)
                        local shots = e.phase == 1 and 3 or 5
                        for k = 1, shots do
                            local sa = a + (k - (shots + 1) * 0.5) * 0.16
                            ctx.projectiles[#ctx.projectiles + 1] = {
                                x = e.x, y = e.y - 56,
                                vx = math.cos(sa) * (360 + e.phase * 40), vy = math.sin(sa) * (360 + e.phase * 40),
                                fromPlayer = false, dmg = e.dmg, color = {1.0, 0.25, 0.92}, life = 2.6, r = 7,
                            }
                        end
                    end
                    if e.slamCd <= 0 and dist < 520 then
                        e.slamCd = e.phase == 3 and 2.8 or 4.2
                        -- Radial plasma ring nova
                        for k = 0, 11 do
                            local sa = (k / 12) * math.pi * 2
                            ctx.projectiles[#ctx.projectiles + 1] = {
                                x = e.x, y = e.y - 52,
                                vx = math.cos(sa) * 260, vy = math.sin(sa) * 260,
                                fromPlayer = false, dmg = math.floor(e.dmg * 0.8), color = {1.0, 0.65, 0.15}, life = 2.2, r = 6,
                            }
                        end
                        Data.playSfx(assets, "explosion")
                    end
                else
                    -- Ground enemies (raider, stalker, guardian)
                    local chase = dist < 440
                    if chase then
                        e.facing = dx >= 0 and 1 or -1
                        if e.kind == "raider" and dist < 240 then
                            e.vx = (dist < 120 and -e.facing or 0) * e.speed * 0.4 * slowMult
                        else
                            e.vx = e.facing * e.speed * slowMult
                        end
                        if e.onGround and (e.kind == "stalker" and dist < 170 or (dy < -48 and math.abs(dx) < 160)) then
                            e.vy = -370
                        end
                    else
                        e.aiTimer = e.aiTimer - dt
                        if e.aiTimer <= 0 then e.aiTimer = 2.2; e.patrolDir = -(e.patrolDir or 1) end; e.patrolDir = e.patrolDir or 1
                        e.facing = e.patrolDir
                        e.vx = e.patrolDir * e.speed * 0.45 * slowMult
                    end
                    e.vy = math.min(820, e.vy + Entities.GRAVITY * dt)
                    World.moveAndCollide(world, e, dt, false)

                    if (e.kind == "raider" or e.kind == "guardian") and chase and dist < 480 then
                        e.shootCd = e.shootCd - dt
                        if e.shootCd <= 0 then
                            e.shootCd = e.kind == "guardian" and 1.25 or 1.85
                            local a = math.atan2(dy, dx)
                            local pellets = e.kind == "guardian" and 3 or 1
                            for k = 1, pellets do
                                local sa = a + (k - (pellets + 1) * 0.5) * 0.18
                                ctx.projectiles[#ctx.projectiles + 1] = {
                                    x = e.x, y = e.y - 32,
                                    vx = math.cos(sa) * 350, vy = math.sin(sa) * 350,
                                    fromPlayer = false, dmg = e.dmg, color = e.kind == "guardian" and {1, 0.72, 0.2} or {1, 0.3, 0.25}, life = 2.0, r = 5,
                                }
                            end
                        end
                    end
                end

                -- Contact damage
                if math.abs(dx) < (e.w + player.w) * 0.45 and math.abs(dy) < (e.h + player.h) * 0.45 then
                    Entities.damagePlayer(ctx, state, player, e.dmg, assets)
                end
            end
        end
    end

    -- Loot drops physics & auto-pickup for Pixels/Stims
    for i = #ctx.loot, 1, -1 do
        local l = ctx.loot[i]
        l.bob = l.bob + dt * 4
        l.vy = math.min(600, l.vy + 720 * dt)
        l.x = World.wrapX(l.x + l.vx * dt)
        l.vx = l.vx * 0.92
        local ty = math.floor(l.y / World.TILE)
        if World.isSolid(world, math.floor(l.x / World.TILE), ty) or World.isPlatform(world, math.floor(l.x / World.TILE), ty) then
            l.y = ty * World.TILE
            l.vy = 0
        else
            l.y = l.y + l.vy * dt
        end

        local dx = World.shortestDX(l.x, player.x)
        local dy = l.y - (player.y - 16)
        if math.abs(dx) < 34 and math.abs(dy) < 42 then
            if l.payload.kind == "pixels" then
                state.pixels = state.pixels + l.payload.amount
                spawnText(ctx, player.x, player.y - 54, "+" .. l.payload.amount .. " px", {0.42, 0.96, 0.56})
                spawnFx(ctx, "fxPickup", l.x, l.y - 8, 0.28, 1.3)
                Data.playSfx(assets, "cash")
                table.remove(ctx.loot, i)
            elseif l.payload.kind == "stim" then
                state.stims = state.stims + (l.payload.amount or 1)
                spawnText(ctx, player.x, player.y - 54, "+1 Health Stim", {1, 0.45, 0.55})
                spawnFx(ctx, "fxPickup", l.x, l.y - 8, 0.28, 1.3)
                Data.playSfx(assets, "cash")
                table.remove(ctx.loot, i)
            end
        end
    end

    -- Chest open animations & active combat FX strips
    for _, c in ipairs(ctx.world.chests or {}) do
        if c.opened and (c.anim or 0) < 1 then
            c.anim = math.min(1, (c.anim or 0) + dt * 5.0)
        end
    end
    ctx.fx = ctx.fx or {}
    for i = #ctx.fx, 1, -1 do
        local f = ctx.fx[i]
        f.t = f.t + dt
        if f.t >= f.dur then table.remove(ctx.fx, i) end
    end

    -- Particles & Floating texts
    for i = #ctx.particles, 1, -1 do
        local pt = ctx.particles[i]
        pt.life = pt.life - dt
        pt.x = World.wrapX(pt.x + pt.vx * dt)
        pt.y = pt.y + pt.vy * dt
        pt.vy = pt.vy + 220 * dt
        if pt.life <= 0 then table.remove(ctx.particles, i) end
    end
    for i = #ctx.texts, 1, -1 do
        local tx = ctx.texts[i]
        tx.life = tx.life - dt
        tx.y = tx.y + tx.vy * dt
        if tx.life <= 0 then table.remove(ctx.texts, i) end
    end
end

-- Draw chest contents generator
function Entities.openChest(ctx, state, chest, assets)
    if chest.opened then return end
    chest.opened = true
    chest.anim = 0.01
    local th = chest.tier or ctx.world.node.threat
    Data.playSfx(assets, "portal")
    spawnParticles(ctx, chest.x, chest.y - 16, {1.0, 0.85, 0.25}, 16, 170)
    spawnFx(ctx, "fxPickup", chest.x, chest.y - 22, 0.34, 1.8)

    local forceR = chest.kind == "boss" and math.min(5, math.max(3, th + 1)) or (chest.kind == "vault" and math.max(2, th) or nil)
    local seed = math.random(1, 999999)
    addLootDrop(ctx, chest.x - 10, chest.y, { kind = "pixels", amount = math.floor((60 + th * 45) * (chest.kind == "boss" and 2.5 or 1)) })
    local item = math.random() < 0.65 and Data.makeWeapon(seed, th, forceR) or (math.random() < 0.55 and Data.makeArmor(seed, th, forceR) or Data.makeTech(seed, th, forceR))
    addLootDrop(ctx, chest.x + 10, chest.y, { kind = "item", item = item })
    if math.random() < (chest.kind == "boss" and 1.0 or 0.65) then
        local fid = (th >= 4 and math.random() < 0.45) and "antimatter" or ((th >= 2 and math.random() < 0.65) and "refined" or "crude")
        addLootDrop(ctx, chest.x, chest.y - 8, { kind = "fuel", fuelId = fid })
    end
    addLootDrop(ctx, chest.x + 2, chest.y - 12, { kind = "stim", amount = 1 })
end

-- Draw Player (64x64 humanoid frame), aim arm/weapon, 1.5s swap bar, slash arcs
function Entities.drawPlayer(player, state, assets, sx, sy, aimAngle)
    local frameIdx = 0
    if not player.onGround then frameIdx = 3
    elseif math.abs(player.vx) > 15 then frameIdx = (math.floor(player.animTime) % 2) + 1 end

    if player.invuln > 0 and math.floor(player.invuln * 18) % 2 == 0 then
        love.graphics.setColor(1, 0.55, 0.55, 0.78)
    else
        love.graphics.setColor(1, 1, 1, 1)
    end
    local anims = assets.anims
    if anims and anims.playerIdle then
        local strip, fidx
        if (player.meleeAnimTimer or 0) > 0 and anims.playerAttack then
            strip = anims.playerAttack
            local p = 1 - math.max(0, math.min(1, player.meleeAnimTimer / 0.34))
            fidx = math.min(strip.n, math.max(1, math.floor(p * strip.n) + 1))
        elseif player.invuln > 0.35 and anims.playerHurt then
            strip, fidx = anims.playerHurt, 1
        elseif not player.onGround and player.vy < 0 and anims.playerJump then
            strip = anims.playerJump
            fidx = (math.floor((player.idleTime or 0) * 10) % strip.n) + 1
        elseif not player.onGround and anims.playerFall then
            strip = anims.playerFall
            fidx = (math.floor((player.idleTime or 0) * 8) % strip.n) + 1
        elseif math.abs(player.vx) > 15 and anims.playerRun then
            strip = anims.playerRun
            fidx = (math.floor(player.animTime * 1.35) % strip.n) + 1
        else
            strip = anims.playerIdle
            fidx = (math.floor((player.idleTime or 0) * 6) % strip.n) + 1
        end
        love.graphics.draw(strip.img, strip.quads[fidx], sx, sy, 0, player.facing * 1.42, 1.42, 62, 95)
    else
        local img = assets.humanoid.player[frameIdx]
        love.graphics.draw(img, sx, sy - 60, 0, player.facing, 1, 32, 0)
    end

    -- Articulated aiming weapon arm
    local w = Entities.activeWeapon(state, player)
    local armX, armY = sx, sy - 34
    if player.swapTimer > 0 then
        -- Holster/draw animation during 1.5s swap!
        local p = 1 - (player.swapTimer / Entities.SWAP_DURATION)
        love.graphics.setColor(0.95, 0.80, 0.25, 1)
        love.graphics.rectangle("fill", sx - 28, sy - 74, 56, 7)
        love.graphics.setColor(0.12, 0.14, 0.18, 1)
        love.graphics.rectangle("fill", sx - 27, sy - 73, 54, 5)
        love.graphics.setColor(1.0, 0.82, 0.22, 1)
        love.graphics.rectangle("fill", sx - 27, sy - 73, 54 * p, 5)
        love.graphics.printf(string.format("SWAP %.1fs", player.swapTimer), sx - 44, sy - 90, 88, "center")
    elseif w then
        love.graphics.push()
        love.graphics.translate(armX, armY)
        love.graphics.rotate(aimAngle)
        love.graphics.setColor(w.elemColor or {0.85, 0.9, 1})
        if w.kind == "ranged" then
            love.graphics.rectangle("fill", 2, -4, w.sub == "railgun" and 28 or (w.sub == "pistol" and 16 or 22), 7)
            love.graphics.setColor(0.25, 0.28, 0.34, 1)
            love.graphics.rectangle("fill", 0, -2, 8, 6)
        else
            love.graphics.rectangle("fill", 4, -2, 26, 4)
            love.graphics.setColor(0.9, 0.85, 0.4, 1)
            love.graphics.rectangle("fill", 2, -5, 4, 10)
        end
        love.graphics.pop()
    end

    -- Parry shield glow
    if player.parryTimer > 0 then
        love.graphics.setColor(0.30, 0.92, 1.0, 0.65)
        love.graphics.arc("line", sx, sy - 30, 38, aimAngle - 1.0, aimAngle + 1.0)
    end

    -- Melee swing arc
    if player.slashTimer > 0 then
        love.graphics.setColor(player.slashCol[1], player.slashCol[2], player.slashCol[3], player.slashTimer * 4.2)
        love.graphics.arc("fill", sx, sy - 30, player.slashReach, player.slashAngle - player.slashArc * 0.5, player.slashAngle + player.slashArc * 0.5)
    end
end

function Entities.drawWorldObjects(ctx, assets, camX, camY, sw, sh, time)
    local function toScreenX(wx)
        return World.shortestDX(wx, camX + sw * 0.5) + sw * 0.5
    end

    -- Hub Station interior props (signs, docked starship, turbolift cab, terminals & NPCs)
    if ctx.world.isHub then
        local w = ctx.world
        local pulse = 0.72 + 0.28 * math.sin(time * 4)

        -- Room signs / plaques
        local font = love.graphics.getFont()
        for _, sg in ipairs(w.signs or {}) do
            local sx, sy = toScreenX(sg.x), sg.y - camY
            if sx > -260 and sx < sw + 260 then
                local tw = math.max(96, font:getWidth(sg.text) + 18)
                love.graphics.setColor(0.06, 0.09, 0.16, 0.88)
                love.graphics.rectangle("fill", sx - tw * 0.5, sy - 11, tw, 22, 4, 4)
                love.graphics.setColor(sg.col[1], sg.col[2], sg.col[3], 0.75)
                love.graphics.rectangle("line", sx - tw * 0.5, sy - 11, tw, 22, 4, 4)
                love.graphics.setColor(sg.col[1], sg.col[2], sg.col[3], 1)
                love.graphics.printf(sg.text, sx - tw * 0.5, sy - 7, tw, "center")
            end
        end

        -- Docked Starship in Hangar Bay
        if w.shipVisual then
            local sx, sy = toScreenX(w.shipVisual.x), w.shipVisual.y - camY
            if sx > -260 and sx < sw + 260 then
                -- Landing struts
                love.graphics.setColor(0.28, 0.34, 0.42, 1)
                love.graphics.rectangle("fill", sx - 68, sy - 20, 8, 20)
                love.graphics.rectangle("fill", sx + 48, sy - 20, 8, 20)
                love.graphics.rectangle("fill", sx - 76, sy - 4, 24, 4)
                love.graphics.rectangle("fill", sx + 40, sy - 4, 24, 4)
                -- Pulsing thruster glow
                love.graphics.setColor(0.26, 0.86, 1.0, 0.65 * pulse)
                love.graphics.ellipse("fill", sx - 112, sy - 42, 18 * pulse, 10)
                -- Fuselage
                love.graphics.setColor(0.46, 0.54, 0.66, 1)
                love.graphics.polygon("fill", sx - 102, sy - 26, sx - 90, sy - 66, sx + 56, sy - 68, sx + 108, sy - 40, sx + 88, sy - 20, sx - 96, sy - 20)
                love.graphics.setColor(0.22, 0.28, 0.38, 1)
                love.graphics.polygon("line", sx - 102, sy - 26, sx - 90, sy - 66, sx + 56, sy - 68, sx + 108, sy - 40, sx + 88, sy - 20, sx - 96, sy - 20)
                -- Accent stripe
                love.graphics.setColor(0.92, 0.68, 0.22, 1)
                love.graphics.rectangle("fill", sx - 82, sy - 38, 148, 6)
                -- Cockpit canopy
                love.graphics.setColor(0.26, 0.88, 1.0, 0.88)
                love.graphics.polygon("fill", sx + 22, sy - 64, sx + 54, sy - 64, sx + 82, sy - 45, sx + 22, sy - 45)
                -- Engine nacelle
                love.graphics.setColor(0.32, 0.38, 0.48, 1)
                love.graphics.rectangle("fill", sx - 108, sy - 54, 24, 24, 3, 3)
            end
        end

        -- Animated Blast Doors (8-frame Entry.png)
        if assets.props and assets.props.door then
            local dst = assets.props.door
            for _, d in ipairs(w.doors or {}) do
                local sx = toScreenX((d.tx + 0.5) * World.TILE)
                local sy = (d.tyTop + d.h) * World.TILE - camY
                if sx > -80 and sx < sw + 80 then
                    local fidx = 1 + math.floor((d.anim or 0) * 4 + 0.5)
                    fidx = math.max(1, math.min(dst.n, fidx))
                    love.graphics.setColor(1, 1, 1, 1)
                    love.graphics.draw(dst.img, dst.quads[fidx], sx, sy, 0, 1.1, 1.5, 16, 64)
                end
            end
        end

        -- Turbolift shaft rails & animated moving cab
        if w.elevator then
            local el = w.elevator
            local ex, ey = toScreenX(el.x), el.y - camY
            local topY = el.stops[1] - 64 - camY
            local botY = el.stops[#el.stops] - camY
            if ex > -120 and ex < sw + 120 then
                love.graphics.setColor(0.24, 0.32, 0.44, 0.85)
                love.graphics.rectangle("fill", ex - el.w * 0.5 + 2, topY, 4, botY - topY)
                love.graphics.rectangle("fill", ex + el.w * 0.5 - 6, topY, 4, botY - topY)
                if assets.props and assets.props.platform then
                    local ps = assets.props.platform
                    local pf = (math.floor(time * 10) % ps.n) + 1
                    love.graphics.setColor(1, 1, 1, 1)
                    for seg = -1, 1 do
                        love.graphics.draw(ps.img, ps.quads[pf], ex + seg * 32, ey - 2, 0, 1, 1, 16, 0)
                    end
                else
                    love.graphics.setColor(0.30, 0.38, 0.50, 1)
                    love.graphics.rectangle("fill", ex - el.w * 0.5, ey - 2, el.w, 12, 2, 2)
                    love.graphics.setColor(0.96, 0.82, 0.28, 0.85 * pulse)
                    love.graphics.rectangle("fill", ex - el.w * 0.5 + 6, ey + 2, el.w - 12, 4)
                end
                love.graphics.setColor(0.45, 0.58, 0.72, 0.9)
                love.graphics.rectangle("fill", ex - el.w * 0.5 + 2, ey - 28, 4, 26)
                love.graphics.rectangle("fill", ex + el.w * 0.5 - 6, ey - 28, 4, 26)
            end
        end

        -- Interactive room terminals & friendly breathing NPCs
        local npcTints = {
            med   = {0.82, 0.98, 1.00},
            depot = {1.00, 0.88, 0.68},
            qol   = {0.88, 0.78, 1.00},
        }
        for _, tm in ipairs(w.terminals or {}) do
            local sx, sy = toScreenX(tm.x), tm.y - camY
            if sx > -120 and sx < sw + 120 then
                -- NPC standing beside console (animated breathing strip)
                if tm.npc then
                    local tc = npcTints[tm.npc] or {1, 1, 1}
                    love.graphics.setColor(tc[1], tc[2], tc[3], 1)
                    if assets.anims and assets.anims.hfIdle then
                        local ni = assets.anims.hfIdle
                        local nf = (math.floor(time * 5 + sx * 0.01) % ni.n) + 1
                        love.graphics.draw(ni.img, ni.quads[nf], sx + (tm.npcDx or 0), sy, 0, (tm.npcFace or 1) * 1.28, 1.28, 33, 63)
                    elseif assets.humanoid[tm.npc] and assets.humanoid[tm.npc][0] then
                        love.graphics.draw(assets.humanoid[tm.npc][0], sx + (tm.npcDx or 0), sy - 60, 0, tm.npcFace or 1, 1, 32, 0)
                    end
                end
                -- Animated Console Screen
                if assets.props and assets.props.screen then
                    local scs = assets.props.screen
                    local sf = (math.floor(time * 6) % scs.n) + 1
                    love.graphics.setColor(1, 1, 1, 1)
                    love.graphics.draw(scs.img, scs.quads[sf], sx, sy, 0, 1.25, 1.25, 16, 42)
                else
                    love.graphics.setColor(0.24, 0.30, 0.40, 1)
                    love.graphics.rectangle("fill", sx - 16, sy - 30, 32, 30, 3, 3)
                    love.graphics.setColor(0.10, 0.14, 0.22, 1)
                    love.graphics.rectangle("fill", sx - 14, sy - 48, 28, 20, 3, 3)
                    love.graphics.setColor(tm.col[1], tm.col[2], tm.col[3], 0.82 * pulse)
                    love.graphics.rectangle("fill", sx - 12, sy - 46, 24, 16, 2, 2)
                end
                love.graphics.setColor(tm.col[1], tm.col[2], tm.col[3], 0.98)
                love.graphics.printf(tm.title, sx - 64, sy - 74, 128, "center")
            end
        end
    end

    -- Beam Portals
    for _, p in ipairs(ctx.world.portals) do
        local sx, sy = toScreenX(p.x), p.y - camY
        if sx > -80 and sx < sw + 80 then
            local unlocked = ctx.unlocked[p.id]
            love.graphics.setColor(0.24, 0.30, 0.38, 1)
            love.graphics.rectangle("fill", sx - 26, sy - 10, 52, 10)
            love.graphics.rectangle("fill", sx - 26, sy - 66, 8, 56)
            love.graphics.rectangle("fill", sx + 18, sy - 66, 8, 56)
            love.graphics.rectangle("fill", sx - 26, sy - 72, 52, 8)
            local pulse = 0.65 + 0.35 * math.sin(time * 4)
            if unlocked then
                love.graphics.setColor(0.20, 0.88, 1.0, 0.68 * pulse)
            else
                love.graphics.setColor(0.95, 0.65, 0.20, 0.52 * pulse)
            end
            love.graphics.rectangle("fill", sx - 18, sy - 64, 36, 54)
        end
    end

    -- Chests (8-frame animated Chest.png)
    for _, c in ipairs(ctx.world.chests) do
        local sx, sy = toScreenX(c.x), c.y - camY
        if sx > -48 and sx < sw + 48 then
            if assets.props and assets.props.chest then
                local cs = assets.props.chest
                local fidx = 1 + math.floor((c.anim or (c.opened and 1 or 0)) * (cs.n - 1) + 0.5)
                fidx = math.max(1, math.min(cs.n, fidx))
                if c.kind == "boss" then love.graphics.setColor(1.0, 0.92, 0.52, 1)
                elseif c.kind == "vault" then love.graphics.setColor(0.88, 0.72, 1.0, 1)
                else love.graphics.setColor(1, 1, 1, 1) end
                love.graphics.draw(cs.img, cs.quads[fidx], sx, sy, 0, 1.25, 1.25, 16, 32)
            else
                love.graphics.setColor(c.kind == "boss" and {0.96, 0.72, 0.18} or (c.kind == "vault" and {0.65, 0.42, 0.96} or {0.72, 0.48, 0.22}))
                love.graphics.rectangle("fill", sx - 14, sy - (c.opened and 12 or 20), 28, c.opened and 12 or 20)
                love.graphics.setColor(0.22, 0.22, 0.28, 1)
                love.graphics.rectangle("line", sx - 14, sy - (c.opened and 12 or 20), 28, c.opened and 12 or 20)
                if not c.opened then
                    love.graphics.setColor(1, 0.95, 0.5, 1)
                    love.graphics.rectangle("fill", sx - 3, sy - 12, 6, 5)
                end
            end
        end
    end

    -- Loot Drops
    for _, l in ipairs(ctx.loot) do
        local sx, sy = toScreenX(l.x), l.y - camY + math.sin(l.bob) * 4 - 8
        if sx > -40 and sx < sw + 40 then
            if l.payload.kind == "pixels" then
                love.graphics.setColor(0.32, 0.95, 0.52, 1)
                love.graphics.circle("fill", sx, sy, 5)
            elseif l.payload.kind == "stim" then
                love.graphics.setColor(1.0, 0.35, 0.45, 1)
                love.graphics.rectangle("fill", sx - 5, sy - 6, 10, 12)
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.rectangle("fill", sx - 1, sy - 4, 2, 8)
                love.graphics.rectangle("fill", sx - 4, sy - 1, 8, 2)
            elseif l.payload.kind == "fuel" then
                local fd = Data.FUEL_BY_ID[l.payload.fuelId]
                love.graphics.setColor(fd.color)
                love.graphics.rectangle("fill", sx - 7, sy - 9, 14, 18)
                love.graphics.setColor(1, 1, 1, 0.9)
                love.graphics.rectangle("line", sx - 7, sy - 9, 14, 18)
            else
                local rc = Data.RARITIES[l.payload.item.rarity].color
                love.graphics.setColor(rc[1], rc[2], rc[3], 0.32)
                love.graphics.circle("fill", sx, sy, 14)
                love.graphics.setColor(rc)
                love.graphics.rectangle("fill", sx - 8, sy - 8, 16, 16)
                love.graphics.setColor(1, 1, 1, 0.85)
                love.graphics.rectangle("line", sx - 8, sy - 8, 16, 16)
            end
        end
    end

    -- Enemies (multi-frame animated pixel-art sprites)
    local anims = assets.anims
    for _, e in ipairs(ctx.enemies) do
        local sx, sy = toScreenX(e.x), e.y - camY
        if sx > -120 and sx < sw + 120 then
            if e.hitFlash > 0 then love.graphics.setColor(1, 0.45, 0.45, 1)
            elseif e.slowTimer > 0 then love.graphics.setColor(0.55, 0.88, 1.0, 1)
            else love.graphics.setColor(1, 1, 1, 1) end

            if e.kind == "raider" then
                if anims and anims.raider then
                    local st = anims.raider
                    local f = (math.floor(e.animTime * 1.4) % st.n) + 1
                    love.graphics.draw(st.img, st.quads[f], sx, sy, 0, e.facing * 1.15, 1.15, 40, 63)
                else
                    local f = math.abs(e.vx) > 10 and (math.floor(e.animTime) % 2) + 1 or 0
                    love.graphics.draw(assets.humanoid.raider[f], sx, sy - 60, 0, e.facing, 1, 32, 0)
                end
            elseif e.kind == "guardian" then
                if anims and anims.hfIdle and anims.hfRun then
                    local moving = math.abs(e.vx) > 10
                    local st = moving and anims.hfRun or anims.hfIdle
                    local f = (math.floor(e.animTime * (moving and 1.8 or 1.0)) % st.n) + 1
                    love.graphics.setColor(1.0, 0.82, 0.42, 0.25)
                    love.graphics.circle("fill", sx, sy - 42, 34)
                    if e.hitFlash > 0 then love.graphics.setColor(1, 0.45, 0.45, 1)
                    elseif e.slowTimer > 0 then love.graphics.setColor(0.55, 0.88, 1.0, 1)
                    else love.graphics.setColor(1.0, 0.90, 0.72, 1) end
                    love.graphics.draw(st.img, st.quads[f], sx, sy, 0, e.facing * 1.50, 1.50, moving and 45 or 33, moving and 66 or 63)
                else
                    local f = math.abs(e.vx) > 10 and 1 or 0
                    love.graphics.draw(assets.humanoid.guardian[f], sx, sy - 68, 0, e.facing * 1.15, 1.15, 32, 0)
                end
            elseif e.kind == "boss" then
                love.graphics.draw(assets.bossImg, sx, sy - 122, 0, e.facing, 1, 64, 0)
            elseif e.kind == "stalker" then
                if (e.variant or 0) == 1 and anims and anims.fox then
                    local st = anims.fox
                    local f = (math.floor(e.animTime * 1.8) % st.n) + 1
                    love.graphics.draw(st.img, st.quads[f], sx, sy, 0, e.facing * 1.35, 1.35, 36, 47)
                elseif anims and anims.boarRun and anims.boarIdle then
                    local moving = math.abs(e.vx) > 10
                    local st = moving and anims.boarRun or anims.boarIdle
                    local f = (math.floor(e.animTime * (moving and 1.8 or 1.0)) % st.n) + 1
                    -- Source boar faces left (-1), so flip sign
                    love.graphics.draw(st.img, st.quads[f], sx, sy, 0, -e.facing * 1.55, 1.55, 24, 31)
                else
                    love.graphics.setColor(e.hitFlash > 0 and {1, 0.6, 0.6} or {0.72, 0.28, 0.48})
                    love.graphics.rectangle("fill", sx - 16, sy - 22, 32, 18)
                    love.graphics.rectangle("fill", sx + (e.facing * 12) - 4, sy - 28, 10, 10)
                    love.graphics.setColor(1, 0.9, 0.2, 1)
                    love.graphics.rectangle("fill", sx + (e.facing * 15) - 2, sy - 25, 4, 3)
                end
            else -- drone / forest wasp
                if anims and anims.beeFly then
                    local st = anims.beeFly
                    local f = (math.floor(e.animTime * 2.4) % st.n) + 1
                    -- Source bee faces left (-1), so flip sign
                    love.graphics.draw(st.img, st.quads[f], sx, sy - 8, 0, -e.facing * 1.15, 1.15, 32, 28)
                else
                    love.graphics.setColor(e.hitFlash > 0 and {1, 0.6, 0.6} or {0.38, 0.46, 0.56})
                    love.graphics.circle("fill", sx, sy - 12, 14)
                    love.graphics.setColor(1, 0.28, 0.22, 1)
                    love.graphics.circle("fill", sx + e.facing * 6, sy - 12, 4)
                end
            end

            -- Health bar (non-bosses)
            if not e.isBoss and e.hp < e.maxHP then
                local bw = 36
                love.graphics.setColor(0, 0, 0, 0.7)
                love.graphics.rectangle("fill", sx - bw * 0.5, sy - e.h - 14, bw, 5)
                love.graphics.setColor(0.95, 0.28, 0.28, 1)
                love.graphics.rectangle("fill", sx - bw * 0.5, sy - e.h - 14, bw * math.max(0, e.hp / e.maxHP), 5)
            end
        end
    end

    -- Projectiles
    for _, pr in ipairs(ctx.projectiles) do
        local sx, sy = toScreenX(pr.x), pr.y - camY
        if sx > -20 and sx < sw + 20 then
            love.graphics.setColor(pr.color or {1, 1, 1})
            love.graphics.circle("fill", sx, sy, pr.r or 4)
        end
    end

    -- Particles
    for _, pt in ipairs(ctx.particles) do
        local sx, sy = toScreenX(pt.x), pt.y - camY
        if sx > -20 and sx < sw + 20 then
            love.graphics.setColor(pt.color[1], pt.color[2], pt.color[3], math.max(0, pt.life * 2))
            love.graphics.rectangle("fill", sx, sy, pt.size, pt.size)
        end
    end

    -- Animated sprite FX (explosions, pickups)
    for _, f in ipairs(ctx.fx or {}) do
        local st = anims and anims[f.kind]
        if st then
            local sx, sy = toScreenX(f.x), f.y - camY
            if sx > -96 and sx < sw + 96 then
                local p = math.min(0.999, f.t / f.dur)
                local idx = math.floor(p * st.n) + 1
                love.graphics.setColor(1, 1, 1, 1)
                love.graphics.draw(st.img, st.quads[idx], sx, sy, 0, f.scale, f.scale, st.fw * 0.5, st.fh * 0.5)
            end
        end
    end

    -- Floating damage/pickup text
    for _, tx in ipairs(ctx.texts) do
        local sx, sy = toScreenX(tx.x), tx.y - camY
        love.graphics.setColor(tx.color[1], tx.color[2], tx.color[3], math.min(1, tx.life * 2))
        love.graphics.printf(tx.text, sx - 60, sy, 120, "center")
    end
end

return Entities
