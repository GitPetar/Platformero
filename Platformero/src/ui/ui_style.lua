-- =============================================================================
-- UI STYLE & TYPOGRAPHY HELPERS (src/ui/ui_style.lua)
-- Lazy-cached font ladder (with safe headless fallback), frosted glass panels,
-- crisp keycap badges, and stage progress indicators.
-- =============================================================================

local UIStyle = {}

local FONT_SIZES = {
    tiny = 11,
    small = 12,
    body = 14,
    heading = 16,
    title = 22,
    hero = 28,
}

local fontCache = {}
local baseFont = nil

local function hasGraphics()
    return love ~= nil and love.graphics ~= nil and love.graphics.newFont ~= nil
end

function UIStyle.getFont(name)
    if not hasGraphics() then return nil end
    if not baseFont and love.graphics.getFont then
        baseFont = love.graphics.getFont()
    end
    local key = name or "small"
    if fontCache[key] then return fontCache[key] end
    local size = FONT_SIZES[key] or FONT_SIZES.small
    local ok, font = pcall(love.graphics.newFont, size)
    if ok and font then
        fontCache[key] = font
        return font
    end
    return baseFont
end

function UIStyle.setFont(name)
    if not hasGraphics() then return end
    local f = UIStyle.getFont(name)
    if f and love.graphics.setFont then
        love.graphics.setFont(f)
    end
end

function UIStyle.resetFont()
    if not hasGraphics() or not love.graphics.setFont then return end
    if baseFont then
        love.graphics.setFont(baseFont)
    end
end

function UIStyle.drawGlassPanel(x, y, w, h, accentCol, alpha)
    if not hasGraphics() then return end
    local a = alpha or 0.90
    local ac = accentCol or { 0.34, 0.88, 0.92 }
    -- Outer subtle drop shadow
    love.graphics.setColor(0, 0, 0, 0.32 * a)
    love.graphics.rectangle("fill", x + 2, y + 3, w, h, 8, 8)
    -- Frosted dark navy fill
    love.graphics.setColor(0.05, 0.08, 0.14, a)
    love.graphics.rectangle("fill", x, y, w, h, 8, 8)
    -- Top glass sheen strip
    love.graphics.setColor(1, 1, 1, 0.05 * a)
    love.graphics.rectangle("fill", x + 2, y + 2, w - 4, math.max(4, math.floor(h * 0.36)), 6, 6)
    -- Accent border
    love.graphics.setColor(ac[1], ac[2], ac[3], 0.72 * a)
    love.graphics.rectangle("line", x, y, w, h, 8, 8)
end

function UIStyle.drawKeycap(cx, cy, label, accentCol, alpha)
    if not hasGraphics() then return end
    local a = alpha or 0.95
    local ac = accentCol or { 0.38, 0.94, 0.88 }
    local prevFont = love.graphics.getFont and love.graphics.getFont() or nil
    local f = UIStyle.getFont("tiny")
    if f and love.graphics.setFont then love.graphics.setFont(f) end
    local font = f or prevFont
    local textW = font and font:getWidth(label) or (#label * 7)
    local textH = font and font:getHeight() or 12
    local w = math.max(24, textW + 14)
    local h = math.max(20, textH + 8)
    local x = math.floor(cx - w * 0.5)
    local y = math.floor(cy - h * 0.5)

    -- 3D keycap base bevel
    love.graphics.setColor(0.03, 0.05, 0.09, 0.88 * a)
    love.graphics.rectangle("fill", x, y + 2, w, h, 5, 5)
    -- Keycap face
    love.graphics.setColor(0.11, 0.16, 0.25, 0.96 * a)
    love.graphics.rectangle("fill", x, y, w, h, 5, 5)
    love.graphics.setColor(ac[1], ac[2], ac[3], 0.90 * a)
    love.graphics.rectangle("line", x, y, w, h, 5, 5)
    -- Crisp label
    love.graphics.setColor(0.95, 0.98, 1.0, a)
    love.graphics.printf(label, x, y + math.floor((h - textH) * 0.5), w, "center")

    if prevFont and love.graphics.setFont then love.graphics.setFont(prevFont) end
    return w, h
end

function UIStyle.drawProgressDots(cx, y, current, total, accentCol)
    if not hasGraphics() then return end
    local ac = accentCol or { 0.34, 0.96, 0.80 }
    local n = math.max(1, total or 1)
    local gap = 16
    local startX = cx - ((n - 1) * gap) * 0.5
    -- Connecting track line
    love.graphics.setColor(0.24, 0.34, 0.46, 0.70)
    love.graphics.rectangle("fill", startX, y - 1, (n - 1) * gap, 2)
    -- Filled progress line
    local doneSpan = math.max(0, math.min(n - 1, (current or 1) - 1)) * gap
    if doneSpan > 0 then
        love.graphics.setColor(ac[1], ac[2], ac[3], 0.88)
        love.graphics.rectangle("fill", startX, y - 1, doneSpan, 2)
    end
    for i = 1, n do
        local px = startX + (i - 1) * gap
        if i < current then
            love.graphics.setColor(ac[1], ac[2], ac[3], 0.96)
            love.graphics.circle("fill", px, y, 4.2)
        elseif i == current then
            love.graphics.setColor(ac[1], ac[2], ac[3], 0.32)
            love.graphics.circle("fill", px, y, 7.2)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.circle("fill", px, y, 4.4)
        else
            love.graphics.setColor(0.14, 0.20, 0.30, 0.95)
            love.graphics.circle("fill", px, y, 3.8)
            love.graphics.setColor(0.38, 0.50, 0.64, 0.85)
            love.graphics.circle("line", px, y, 3.8)
        end
    end
end

return UIStyle
