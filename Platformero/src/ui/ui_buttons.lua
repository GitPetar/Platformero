-- =============================================================================
-- UI BUTTONS
-- Immediate-mode button registry cleared each frame before drawing UI.
-- =============================================================================

local UIButtons = {}

local activeButtons = {}

function UIButtons.clear()
    activeButtons = {}
end

function UIButtons.draw(id, x, y, width, height, label, onClick, bgColor, isEnabled)
    local enabled = (isEnabled ~= false)
    local mx, my = love.mouse.getPosition()
    local isHovered = enabled and mx >= x and mx <= x + width and my >= y and my <= y + height

    local fill = bgColor or { 0.16, 0.22, 0.34 }
    if not enabled then
        love.graphics.setColor(0.14, 0.16, 0.20, 0.72)
    elseif isHovered then
        love.graphics.setColor(math.min(1, fill[1] + 0.12), math.min(1, fill[2] + 0.12), math.min(1, fill[3] + 0.14), 0.98)
    else
        love.graphics.setColor(fill[1], fill[2], fill[3], 0.94)
    end
    love.graphics.rectangle("fill", x, y, width, height, 5, 5)

    if isHovered then
        love.graphics.setColor(0.55, 0.88, 1.0, 1)
    elseif enabled then
        love.graphics.setColor(0.36, 0.56, 0.76, 0.9)
    else
        love.graphics.setColor(0.26, 0.30, 0.36, 0.7)
    end
    love.graphics.rectangle("line", x, y, width, height, 5, 5)

    love.graphics.setColor(enabled and { 0.95, 0.97, 1.0, 1 } or { 0.55, 0.58, 0.65, 1 })
    local fontHeight = love.graphics.getFont():getHeight()
    love.graphics.printf(label, x + 4, y + math.floor((height - fontHeight) * 0.5), width - 8, "center")

    if enabled and onClick then
        activeButtons[#activeButtons + 1] = {
            id = id,
            x = x,
            y = y,
            w = width,
            h = height,
            onClick = onClick,
        }
    end
end

function UIButtons.handleClick(mouseX, mouseY)
    for _, btn in ipairs(activeButtons) do
        if mouseX >= btn.x and mouseX <= btn.x + btn.w and mouseY >= btn.y and mouseY <= btn.y + btn.h then
            btn.onClick()
            return true
        end
    end
    return false
end

return UIButtons
