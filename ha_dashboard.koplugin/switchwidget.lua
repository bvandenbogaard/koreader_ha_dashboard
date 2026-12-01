--[[
A switch as Home Assistant shows it for something that turns on and off: a
rounded track with a round knob. On: the track filled black, a large white knob
on the right. Off: an outlined track, a smaller knob on the left. Disabled
(unavailable): the same in gray. Only drawn; the tile it's on handles taps.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Drawing = require("drawing")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local Widget = require("ui/widget/widget")

---@class SwitchWidget
local SwitchWidget = Widget:extend {
    on = false,
    enabled = true,
    width = nil,  -- default: 52 by 32, as Home Assistant's switch, scaled for the screen
    height = nil,
}

function SwitchWidget:init()
    self.height = self.height or Screen:scaleBySize(26)
    self.width = self.width or math.floor(self.height * 52 / 32)
end

function SwitchWidget:getSize()
    return Geom:new { w = self.width, h = self.height }
end

function SwitchWidget:paintTo(bb, x, y)
    self.dimen = Geom:new { x = x, y = y, w = self.width, h = self.height }
    local w, h = self.width, self.height
    local radius = math.floor(h / 2)
    local color = self.enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
    local border = math.max(2, Screen:scaleBySize(2))
    local center_y = y + radius
    if self.on then
        Drawing.roundedRect(bb, x, y, w, h, color, radius)
        local knob = radius - 2 * border
        Drawing.circle(bb, x + w - radius, center_y, knob, Blitbuffer.COLOR_WHITE)
    else
        Drawing.roundedRect(bb, x, y, w, h, Blitbuffer.COLOR_WHITE, radius)
        Drawing.border(bb, x, y, w, h, border, color, radius)
        local knob = math.floor(radius / 2)
        Drawing.circle(bb, x + radius, center_y, knob, color)
    end
end

return SwitchWidget
