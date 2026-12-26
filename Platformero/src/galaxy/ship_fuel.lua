-- Ship Fuel Tank helpers: single unified fuel pool measured in Light-Years (LY).
local Constants = require("src.config.constants")

local ShipFuel = {}

function ShipFuel.maxPower(ship)
    return math.max(1, (ship and ship.maxFuel) or Constants.SHIP_MAX_FUEL_BASE or 40)
end

function ShipFuel.totalPower(ship)
    local f = math.max(0, (ship and ship.fuel) or 0)
    return math.floor(f * 10 + 0.5) / 10
end

function ShipFuel.freeSpace(ship)
    return math.max(0, ShipFuel.maxPower(ship) - ((ship and ship.fuel) or 0))
end

function ShipFuel.costForAmount(amountLY)
    local amt = math.max(0, amountLY or 0)
    return math.max(1, math.floor(amt * Constants.BASE_FUEL_COST * Constants.GLOBAL_CASH_MULTIPLIER + 0.5))
end

-- Instantly adds up to `amountLY` into the ship tank (clamped to free tank space).
-- Returns: addedLY, tankFullBool
function ShipFuel.addFuel(ship, amountLY)
    if not ship then return 0, true end
    local amt = math.max(0, amountLY or 0)
    local space = ShipFuel.freeSpace(ship)
    if space <= 0.001 then
        return 0, true
    end
    local added = math.min(amt, space)
    ship.fuel = math.min(ShipFuel.maxPower(ship), (ship.fuel or 0) + added)
    return math.floor(added * 10 + 0.5) / 10, (ShipFuel.freeSpace(ship) <= 0.001)
end

function ShipFuel.consumeForJump(ship, distanceLY)
    if not ship then return false end
    local dist = math.max(0, distanceLY or 0)
    if (ship.fuel or 0) + 0.001 < dist then
        return false
    end
    ship.fuel = math.max(0, (ship.fuel or 0) - dist)
    return true
end

return ShipFuel
