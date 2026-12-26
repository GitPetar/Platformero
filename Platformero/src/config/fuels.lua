-- Single unified Ship Fuel definition (no tiers; measured directly in Light-Years).
local Constants = require("src.config.constants")

local Fuels = {
    NAME = "Jump Fuel",
    UNIT = "LY",
    COLOR = { 0.26, 0.88, 0.98 },
    COST_PER_LY = Constants.BASE_FUEL_COST * Constants.GLOBAL_CASH_MULTIPLIER,
    SELL_RATIO = Constants.FUEL_SELL_RATIO,
}

return Fuels
