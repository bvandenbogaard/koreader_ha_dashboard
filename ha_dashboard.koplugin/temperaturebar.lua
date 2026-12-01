--[[
A tile card's target temperature feature, as Home Assistant draws it: minus,
the target and plus, on a light gray bar with the rounded corners of the tile's
buttons; for a range, one such bar for each end, side by side. A tap on minus
or plus steps the target (see HAClimate), shows it at once and calls
`on_change(values)`. Dimmed (unavailable), and at a limit, the buttons do nothing.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Drawing = require("drawing")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HAClimate = require("ha_climate")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

---@class TemperatureBar
local TemperatureBar = InputContainer:extend {
    width = nil,
    height = nil,
    targets = nil,  -- from HAClimate.targets
    format = nil,   -- format(value, with_unit)
    enabled = true,
    on_change = nil, -- on_change(values)
    show_parent = nil,
}

function TemperatureBar:init()
    self.height = self.height or Screen:scaleBySize(36)
    self.dimen = Geom:new { w = self.width, h = self.height }
    self.ges_events = {
        TapTemperatureBar = { GestureRange:new { ges = "tap", range = function() return self:_tapArea() end } },
    }
end

--- Where a tap counts: the bar, and a little above and below it, as a finger
--- on e-ink lands less precisely than it aims (rather than opening the tile).
---@private
function TemperatureBar:_tapArea()
    local room = Size.padding.large
    return Geom:new { x = self.dimen.x, y = self.dimen.y - room, w = self.dimen.w, h = self.dimen.h + 2 * room }
end

function TemperatureBar:getSize()
    return Geom:new { w = self.width, h = self.height }
end

--- The bars: { which, x, w } relative to the widget, one per end.
---@private
function TemperatureBar:_segments()
    if self.targets.kind == "range" then
        local gap = Size.padding.large
        local w = math.floor((self.width - gap) / 2)
        return { { which = "low", x = 0, w = w }, { which = "high", x = self.width - w, w = w } }
    elseif self.targets.kind == "single" then
        return { { which = "temperature", x = 0, w = self.width } }
    end
    return {}
end

--- Whether a step that way changes the value.
---@private
function TemperatureBar:_can(which, direction)
    local value = self.targets.values and self.targets.values[which]
    return self.enabled and value ~= nil and HAClimate.stepped(value, direction, self.targets) ~= value
end

function TemperatureBar:paintTo(bb, x, y)
    -- In place: the tap range (GestureRange) holds this very table.
    self.dimen.x, self.dimen.y, self.dimen.w, self.dimen.h = x, y, self.width, self.height
    local h = self.height
    local radius = math.min(Size.radius.button, math.floor(h / 2))
    local face = Font:getFace("cfont", 18)
    for _, segment in ipairs(self:_segments()) do
        local sx = x + segment.x
        Drawing.roundedRect(bb, sx, y, segment.w, h, Blitbuffer.COLOR_LIGHT_GRAY, radius)
        for _, direction in ipairs({ -1, 1 }) do
            local color = self:_can(segment.which, direction) and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
            local bx = direction < 0 and sx + h / 2 or sx + segment.w - h / 2
            Drawing.sign(bb, bx, y + h / 2, math.floor(h * 0.4), math.max(2, math.floor(h / 14)), direction > 0, color)
        end
        local text = TextWidget:new {
            text = self.format(self.targets.values[segment.which], true), face = face, padding = 0,
            fgcolor = self.enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
            max_width = math.max(1, segment.w - 2 * h),
        }
        local size = text:getSize()
        text:paintTo(bb, math.floor(sx + (segment.w - size.w) / 2), math.floor(y + (h - size.h) / 2))
        text:free()
    end
end

--- Gesture: a tap on minus or plus steps that end's target.
---@param ges table|nil
---@return boolean "true: the tap is handled"
function TemperatureBar:onTapTemperatureBar(_, ges)
    if not (ges and ges.pos and self.dimen.x and ges.pos:intersectWith(self:_tapArea())) then
        return false -- a tap elsewhere on the tile it's in
    end
    local px = ges.pos.x - self.dimen.x
    for _, segment in ipairs(self:_segments()) do
        if px >= segment.x and px < segment.x + segment.w then
            -- The outer thirds of a bar are its buttons, as wide as a finger needs.
            local third = segment.w / 3
            local direction = px < segment.x + third and -1 or px >= segment.x + segment.w - third and 1 or nil
            if direction and self:_can(segment.which, direction) then
                self.targets.values = HAClimate.change(self.targets, segment.which, direction)
                if self.show_parent then
                    UIManager:setDirty(self.show_parent, "ui", self.dimen)
                    UIManager:forceRePaint()
                end
                if self.on_change then
                    self.on_change(self.targets.values)
                end
            end
        end
    end
    return true
end

return TemperatureBar
