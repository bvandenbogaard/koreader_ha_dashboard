--[[
A level to tap, drawn like Home Assistant's slider: a track with the rounded
corners and border of the tile's buttons, filled from the left up to `position`
of `count` steps, with small marks between the steps. Instead of dragging, which on e-ink lags behind a finger, a tap sets
the level of the step under it: it fills up to there right away and calls
`callback(step)`. Dimmed, it ignores taps.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Drawing = require("drawing")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

---@class LevelBar
local LevelBar = InputContainer:extend {
    width = nil,
    height = nil, -- default: about as tall as a finger is wide
    count = 10,
    position = 0,
    enabled = true,
    callback = nil, -- callback(step), 1 to count
}

function LevelBar:init()
    self.height = self.height or Screen:scaleBySize(36)
    self.dimen = Geom:new { w = self.width, h = self.height }
    self.ges_events = {
        TapLevelBar = { GestureRange:new { ges = "tap", range = function() return self:_tapArea() end } },
    }
end

--- Where a tap counts: the bar, and a little above and below it, as a finger
--- on e-ink lands less precisely than it aims (rather than opening the tile).
---@private
function LevelBar:_tapArea()
    local room = Size.padding.large
    return Geom:new { x = self.dimen.x, y = self.dimen.y - room, w = self.dimen.w, h = self.dimen.h + 2 * room }
end

function LevelBar:getSize()
    return Geom:new { w = self.width, h = self.height }
end

function LevelBar:paintTo(bb, x, y)
    -- In place: the tap range (GestureRange) holds this very table.
    self.dimen.x, self.dimen.y, self.dimen.w, self.dimen.h = x, y, self.width, self.height
    local w, h = self.width, self.height
    local radius = math.min(Size.radius.button, math.floor(h / 2))
    local border = Size.border.button
    local color = self.enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
    Drawing.roundedRect(bb, x, y, w, h, Blitbuffer.COLOR_LIGHT_GRAY, radius)
    -- The filled part: never narrower than its rounded corners, so a low level still shows.
    if self.position > 0 then
        local filled = math.max(2 * radius, math.floor(w * self.position / self.count + 0.5))
        Drawing.roundedRect(bb, x, y, filled, h, color, radius)
    end
    -- Marks between the steps, in the unfilled part.
    local mark = math.max(2, Screen:scaleBySize(2))
    for step = math.max(1, self.position + 1), self.count - 1 do
        local mx = x + math.floor(w * step / self.count) - math.floor(mark / 2)
        if mx > x + radius and mx < x + w - radius then
            bb:paintRect(mx, y + math.floor(h / 3), mark, h - 2 * math.floor(h / 3), Blitbuffer.COLOR_DARK_GRAY)
        end
    end
    Drawing.border(bb, x, y, w, h, border, color, radius)
end

--- Gesture: a tap on the bar sets the level of the step under it.
---@param ges table|nil
---@return boolean|nil "true: the tap is handled"
function LevelBar:onTapLevelBar(_, ges)
    if not (ges and ges.pos and self.dimen.x and ges.pos:intersectWith(self:_tapArea())) then
        return false -- a tap elsewhere on the tile it's in
    end
    if not self.enabled or not self.callback then
        return true
    end
    local step = math.max(1, math.min(self.count, math.floor((ges.pos.x - self.dimen.x) / self.width * self.count) + 1))
    -- Show the new level first, as the call to Home Assistant takes a moment.
    self.position = step
    if self.show_parent then
        UIManager:setDirty(self.show_parent, "fast", self.dimen)
        UIManager:forceRePaint()
    end
    self.callback(step)
    return true
end

return LevelBar
