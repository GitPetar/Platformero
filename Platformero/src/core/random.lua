-- Deterministic 32-bit hash and fast seeded random number generator.
local bit = require("bit")
local bxor = bit.bxor
local band = bit.band
local rshift = bit.rshift
local lshift = bit.lshift

local Random = {}

-- Mixes a seed and up to 3 numbers into a consistent positive integer.
function Random.makeHash(seed, first, second, third)
    local value = bxor(tonumber(seed) or 1337, 0x9e3779b9)
    value = bxor(value, (tonumber(first) or 0) * 374761393)
    value = bxor(value, (tonumber(second) or 0) * 668265263)
    value = bxor(value, (tonumber(third) or 0) * 2147483647)
    value = bxor(value, rshift(value, 13))
    value = value * 1274126177
    value = bxor(value, rshift(value, 16))
    return band(value, 0x7fffffff)
end

-- Creates a tiny seeded RNG with :next(), :int(min, max), and :pick(list).
function Random.new(seed)
    local state = band(tonumber(seed) or 12345, 0x7fffffff)
    if state == 0 then
        state = 12345
    end

    local rng = { state = state }

    function rng:next()
        local x = self.state
        x = bxor(x, lshift(x, 13))
        x = bxor(x, rshift(x, 17))
        x = bxor(x, lshift(x, 5))
        x = band(x, 0x7fffffff)
        self.state = x
        return x / 0x7fffffff
    end

    function rng:int(minValue, maxValue)
        return minValue + math.floor(self:next() * (maxValue - minValue + 1))
    end

    function rng:pick(list)
        return list[self:int(1, #list)]
    end

    return rng
end

return Random
