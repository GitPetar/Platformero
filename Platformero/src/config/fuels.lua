-- Ship fuel tiers: each has a different Bulk size, jump power (LY), and Pixel price.
local Constants = require("src.config.constants")

local Fuels = {}

Fuels.LIST = {
    {
        id = "crude",
        name = "Crude Slurry Drum",
        short = "Crude Drum",
        bulk = 4,
        power = 14,
        color = { 0.78, 0.58, 0.24 },
        desc = "Bulky low-grade fuel (3.5 LY/bulk)",
    },
    {
        id = "refined",
        name = "Refined Erchius Rod",
        short = "Refined Rod",
        bulk = 2,
        power = 18,
        color = { 0.26, 0.88, 0.98 },
        desc = "Balanced ship fuel (9.0 LY/bulk)",
    },
    {
        id = "antimatter",
        name = "Antimatter Micro-Core",
        short = "Antimatter Core",
        bulk = 1,
        power = 26,
        color = { 0.92, 0.36, 1.00 },
        desc = "Ultra-dense fuel (26.0 LY/bulk)",
    },
}

Fuels.BY_ID = {}

for _, fuel in ipairs(Fuels.LIST) do
    local rawPrice = fuel.power * Constants.BASE_FUEL_COST * Constants.GLOBAL_CASH_MULTIPLIER / math.sqrt(fuel.bulk)
    fuel.cost = math.floor(rawPrice + 0.5)
    fuel.sellValue = math.floor(fuel.cost * Constants.FUEL_SELL_RATIO)
    Fuels.BY_ID[fuel.id] = fuel
end

return Fuels
