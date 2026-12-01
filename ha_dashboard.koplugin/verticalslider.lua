--[[
The big vertical controls of Home Assistant's more-info dialog, drawn for e-ink:

VerticalSlider: a tall rounded track filled from the bottom up to `position`
of `count` steps (a light's brightness or color temperature), with small marks
between the steps. Dragging it, as in Home Assistant, would lag behind a
finger on e-ink, so a tap sets the step under it: it fills up to there at once
and calls `callback(step)`. Dimmed, it ignores taps. With `step_colors` (a
light's hue, on a color screen), each step is a band of its color instead, and
the chosen one is outlined.

VerticalToggle: the same track with a knob that's at the top and filled while
on, at the bottom and outlined while off (Home Assistant's switch in the
dialog). A tap on the top half calls `on_callback`, on the bottom half
`off_callback`.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Drawing = require("drawing")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

--- The default size: about as Home Assistant's, scaled for the screen.
local function defaultSize(self)
    self.width = self.width or Screen:scaleBySize(110)
    self.height = self.height or Screen:scaleBySize(260)
end

local function radiusOf(self)
    return math.floor(self.width * 0.28)
end

---@class VerticalSlider
local VerticalSlider = InputContainer:extend {
    width = nil,
    height = nil,
    count = 10,
    position = 0,
    enabled = true,
    callback = nil, -- callback(step), 1 to count
    step_colors = nil, -- { color per step }: bands of color, the chosen one outlined
    show_parent = nil,
}

function VerticalSlider:init()
    defaultSize(self)
    self.dimen = Geom:new { w = self.width, h = self.height }
    self.ges_events = { TapVerticalSlider = { GestureRange:new { ges = "tap", range = self.dimen } } }
end

function VerticalSlider:getSize()
    return Geom:new { w = self.width, h = self.height }
end

function VerticalSlider:paintTo(bb, x, y)
    -- In place: the tap range (GestureRange) holds this very table.
    self.dimen.x, self.dimen.y, self.dimen.w, self.dimen.h = x, y, self.width, self.height
    local w, h, r = self.width, self.height, radiusOf(self)
    local color = self.enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
    Drawing.roundedRect(bb, x, y, w, h, Blitbuffer.COLOR_LIGHT_GRAY, r)
    if self.step_colors then
        -- Bands of color, between the rounded ends; the chosen one outlined.
        local m = math.floor(w * 0.15)
        local top, bottom = y + math.floor(r / 2), y + h - math.floor(r / 2)
        local function band(step)
            local y0 = math.floor(bottom - (bottom - top) * step / self.count + 0.5)
            local y1 = math.floor(bottom - (bottom - top) * (step - 1) / self.count + 0.5)
            return y0, y1 - y0
        end
        for step = 1, self.count do
            local by, bh = band(step)
            bb:paintRect(x + m, by, w - 2 * m, bh, self.step_colors[step] or Blitbuffer.COLOR_GRAY)
        end
        if self.position > 0 then
            local by, bh = band(self.position)
            local line = math.max(2, Screen:scaleBySize(3))
            Drawing.border(bb, x + m - line, by - line, w - 2 * m + 2 * line, bh + 2 * line, line, color, line)
        end
        return
    end
    if self.position > 0 then
        -- Never lower than its rounded corners, so a low step still shows.
        local filled = math.max(2 * r, math.floor(h * self.position / self.count + 0.5))
        Drawing.roundedRect(bb, x, y + h - filled, w, filled, color, r)
    end
    -- Marks between the steps, in the unfilled part.
    local mark = math.max(2, Screen:scaleBySize(2))
    for step = math.max(1, self.position + 1), self.count - 1 do
        local my = y + h - math.floor(h * step / self.count) - math.floor(mark / 2)
        if my > y + r and my < y + h - r then
            bb:paintRect(x + math.floor(w * 0.4), my, w - 2 * math.floor(w * 0.4), mark, Blitbuffer.COLOR_DARK_GRAY)
        end
    end
end

--- Gesture: a tap sets the step under it.
function VerticalSlider:onTapVerticalSlider(_, ges)
    if not (ges and ges.pos and self.dimen.x and ges.pos:intersectWith(self.dimen)) then
        return false
    end
    if not self.enabled or not self.callback then
        return true
    end
    local from_bottom = self.dimen.y + self.height - ges.pos.y
    local step = math.max(1, math.min(self.count, math.floor(from_bottom / self.height * self.count) + 1))
    self.position = step
    if self.show_parent then
        UIManager:setDirty(self.show_parent, "ui", self.dimen)
        UIManager:forceRePaint()
    end
    self.callback(step)
    return true
end

---@class VerticalToggle
local VerticalToggle = InputContainer:extend {
    width = nil,
    height = nil,
    on = false,
    enabled = true,
    on_callback = nil,
    off_callback = nil,
}

function VerticalToggle:init()
    defaultSize(self)
    self.dimen = Geom:new { w = self.width, h = self.height }
    self.ges_events = { TapVerticalToggle = { GestureRange:new { ges = "tap", range = self.dimen } } }
end

function VerticalToggle:getSize()
    return Geom:new { w = self.width, h = self.height }
end

function VerticalToggle:paintTo(bb, x, y)
    -- In place: the tap range (GestureRange) holds this very table.
    self.dimen.x, self.dimen.y, self.dimen.w, self.dimen.h = x, y, self.width, self.height
    local w, h, r = self.width, self.height, radiusOf(self)
    local color = self.enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
    Drawing.roundedRect(bb, x, y, w, h, Blitbuffer.COLOR_LIGHT_GRAY, r)
    -- The knob: half the track, inside a small margin.
    local m = math.max(3, math.floor(w * 0.06))
    local kh = math.floor(h / 2) - m
    local ky = self.on and y + m or y + h - m - kh
    local kr = math.max(1, r - m)
    if self.on then
        Drawing.roundedRect(bb, x + m, ky, w - 2 * m, kh, color, kr)
    else
        Drawing.roundedRect(bb, x + m, ky, w - 2 * m, kh, Blitbuffer.COLOR_WHITE, kr)
        Drawing.border(bb, x + m, ky, w - 2 * m, kh, math.max(2, Screen:scaleBySize(2)), color, kr)
    end
end

--- Gesture: the top half turns it on, the bottom half off.
function VerticalToggle:onTapVerticalToggle(_, ges)
    if not (ges and ges.pos and self.dimen.x and ges.pos:intersectWith(self.dimen)) then
        return false
    end
    if not self.enabled then
        return true
    end
    local top = ges.pos.y < self.dimen.y + self.height / 2
    local callback = top and self.on_callback or self.off_callback
    if callback and top ~= self.on then
        callback()
    end
    return true
end

return { VerticalSlider = VerticalSlider, VerticalToggle = VerticalToggle }
