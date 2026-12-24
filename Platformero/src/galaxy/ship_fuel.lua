-- Ship Fuel Bay helpers: bulk capacity, total jump power, loading, and burning fuel.
local Fuels = require("src.config.fuels")

local ShipFuel = {}

function ShipFuel.usedBulk(ship)
    local totalBulk = 0
    for _, canister in ipairs(ship.fuelBay) do
        local fuelDef = Fuels.BY_ID[canister.id]
        if fuelDef then
            totalBulk = totalBulk + fuelDef.bulk
        end
    end
    return totalBulk
end

function ShipFuel.totalPower(ship)
    local totalPower = 0
    for _, canister in ipairs(ship.fuelBay) do
        totalPower = totalPower + (canister.rem or 0)
    end
    return math.floor(totalPower * 10 + 0.5) / 10
end

function ShipFuel.addToBay(ship, fuelId)
    local fuelDef = Fuels.BY_ID[fuelId]
    if not fuelDef then
        return false, "Unknown fuel"
    end
    local used = ShipFuel.usedBulk(ship)
    if used + fuelDef.bulk > ship.maxFuelBulk then
        return false, "Fuel Bay full (" .. used .. "/" .. ship.maxFuelBulk .. " Bulk)"
    end
    ship.fuelBay[#ship.fuelBay + 1] = { id = fuelId, rem = fuelDef.power }
    return true
end

function ShipFuel.consumeForJump(ship, distanceLY)
    if ShipFuel.totalPower(ship) + 0.001 < distanceLY then
        return false
    end

    -- Burn bulky low-grade fuel first so valuable Bulk space frees up cleanly.
    table.sort(ship.fuelBay, function(a, b)
        local defA = Fuels.BY_ID[a.id]
        local defB = Fuels.BY_ID[b.id]
        return (defA and defA.bulk or 1) > (defB and defB.bulk or 1)
    end)

    local needed = distanceLY
    local index = 1
    while needed > 0.001 and index <= #ship.fuelBay do
        local canister = ship.fuelBay[index]
        if canister.rem <= needed + 0.001 then
            needed = needed - canister.rem
            table.remove(ship.fuelBay, index)
        else
            canister.rem = canister.rem - needed
            needed = 0
        end
    end
    return true
end

return ShipFuel
