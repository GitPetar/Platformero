-- =============================================================================
-- KEYBINDS
-- Centralizes customizable keyboard controls, pretty key labels, and live
-- polling helpers. Stored inside state.keybinds so remappings persist in saves.
-- =============================================================================

local Keybinds = {}

-- Ordered list of remappable actions shown in the Pause -> Controls menu.
Keybinds.ACTIONS = {
    { id = "left",      label = "Move Left",        default = "a" },
    { id = "right",     label = "Move Right",       default = "d" },
    { id = "up",        label = "Up / Reel In",     default = "w" },
    { id = "down",      label = "Down / Reel Out",  default = "s" },
    { id = "jump",      label = "Jump / Slingshot", default = "space" },
    { id = "grapple",   label = "Grappling Hook",   default = "f" },
    { id = "dash",      label = "Suit Tech / Dash", default = "lshift" },
    { id = "interact",  label = "Interact / Loot",  default = "e" },
    { id = "heal",      label = "Use Health Stim",  default = "h" },
    { id = "inventory", label = "Cargo / Gear",     default = "tab" },
    { id = "swap",      label = "Cycle Weapon",     default = "q" },
    { id = "mute",      label = "Toggle Music",     default = "m" },
}

-- Secondary arrow-key fallbacks so directional arrows always work alongside WASD.
local ARROW_FALLBACKS = {
    left  = "left",
    right = "right",
    up    = "up",
    down  = "down",
}

local PRETTY_NAMES = {
    space  = "SPACE",
    lshift = "L-SHIFT",
    rshift = "R-SHIFT",
    lctrl  = "L-CTRL",
    rctrl  = "R-CTRL",
    lalt   = "L-ALT",
    ralt   = "R-ALT",
    tab    = "TAB",
    ["return"] = "ENTER",
    backspace  = "BKSP",
}

function Keybinds.defaults()
    local map = {}
    for _, entry in ipairs(Keybinds.ACTIONS) do
        map[entry.id] = entry.default
    end
    return map
end

function Keybinds.ensure(state)
    if not state then return Keybinds.defaults() end
    state.keybinds = state.keybinds or {}
    for _, entry in ipairs(Keybinds.ACTIONS) do
        if type(state.keybinds[entry.id]) ~= "string" or state.keybinds[entry.id] == "" then
            state.keybinds[entry.id] = entry.default
        end
    end
    return state.keybinds
end

function Keybinds.resetToDefaults(state)
    if not state then return end
    state.keybinds = Keybinds.defaults()
end

function Keybinds.getKey(state, actionId)
    local binds = Keybinds.ensure(state)
    return binds[actionId] or ""
end

function Keybinds.setKey(state, actionId, newKey)
    if not state or not actionId or not newKey then return end
    local binds = Keybinds.ensure(state)
    binds[actionId] = newKey
end

function Keybinds.label(state, actionId)
    local key = Keybinds.getKey(state, actionId)
    if PRETTY_NAMES[key] then
        return PRETTY_NAMES[key]
    end
    return string.upper(key)
end

function Keybinds.isActionKey(state, actionId, pressedKey)
    if pressedKey == Keybinds.getKey(state, actionId) then
        return true
    end
    local arrow = ARROW_FALLBACKS[actionId]
    if arrow and pressedKey == arrow then
        return true
    end
    if actionId == "inventory" and pressedKey == "i" then
        return true
    end
    return false
end

function Keybinds.isActionDown(state, actionId)
    local key = Keybinds.getKey(state, actionId)
    if key ~= "" and love.keyboard.isDown(key) then
        return true
    end
    local arrow = ARROW_FALLBACKS[actionId]
    if arrow and love.keyboard.isDown(arrow) then
        return true
    end
    if actionId == "dash" and key == "lshift" and love.keyboard.isDown("rshift") then
        return true
    end
    return false
end

return Keybinds
