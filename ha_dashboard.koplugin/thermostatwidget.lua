--[[
A thermostat card as Home Assistant draws it: the name on top, then a dial
(an arc of 270°, open at the bottom) with the target temperature large in the
middle, what the thermostat is doing above it and the current temperature below
it, and minus and plus buttons in the dial's opening. The arc is filled up to
the target while heating, from it while cooling, and between both targets of a
range, which show side by side; a tap on one picks it for the buttons. A dot on
the arc marks the current temperature.

Dragging the dial, as in Home Assistant, would lag behind a finger on e-ink;
the buttons step the target instead (see HAClimate). A tap shows the new target
at once and calls `on_change(values)`, which sends it a moment after the last tap.
targetAt() tells the tile which button a tap is on.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Drawing = require("drawing")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local HAClimate = require("ha_climate")
local IconWidget = require("iconwidget")
local Screen = require("device").screen
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")

-- The dial's arc: from bottom left, clockwise over the top, to bottom right.
local ARC_FROM, ARC_SPAN = 135, 270

---@class ThermostatWidget
local ThermostatWidget = Widget:extend {
    width = nil,
    height = nil,
    name = nil,         -- the card's name, on top
    label = nil,        -- what it's doing (heating, idle, ...), above the target
    mode = nil,         -- the entity's state: heat, cool, heat_cool, off, ...
    targets = nil,      -- from HAClimate.targets
    format = nil,       -- format(value, with_unit): a temperature as text
    unit = nil,         -- the temperature unit, small after a single target
    current_text = nil, -- the current temperature, with its unit
    current_icon = nil, -- an icon before it (a thermometer)
    enabled = true,     -- false: unavailable, the buttons do nothing
    selected = "low",   -- which end of a range the buttons change
    on_change = nil,    -- on_change(values)
    on_select = nil,    -- on_select(which): a range's end was picked
    show_parent = nil,
}

local function padding()
    return Size.padding.large
end

-- Font sizes are in KOReader's scaled points; this turns pixels into them.
local function points(pixels)
    return math.max(8, math.floor(pixels * 1000 / Screen:scaleBySize(1000)))
end

local function nameFace()
    return Font:getFace("cfont", 20)
end

--- How tall the widget is for a width: its name, and a dial as wide as fits
--- (at most a little over a third of the screen's height).
---@param width number
---@return number
function ThermostatWidget.heightFor(width)
    local name = TextWidget:new { text = "Ag", face = nameFace(), bold = true }
    local name_height = name:getSize().h
    name:free()
    local dial = math.min(width - 2 * padding(), Screen:scaleBySize(280), math.floor(Screen:getHeight() * 0.38))
    return name_height + dial + 3 * padding()
end

function ThermostatWidget:getSize()
    return Geom:new { w = self.width, h = self.height }
end

--- Where a temperature is on the arc, in degrees.
---@private
function ThermostatWidget:_angle(value)
    local t = self.targets
    local f = t.max > t.min and (value - t.min) / (t.max - t.min) or 0
    return ARC_FROM + ARC_SPAN * math.max(0, math.min(1, f))
end

--- A text widget, freed after painting.
---@private
function ThermostatWidget:_text(text, size, bold, color)
    local widget = TextWidget:new {
        text = text, face = Font:getFace("cfont", size), bold = bold, padding = 0,
        fgcolor = color or Blitbuffer.COLOR_BLACK, max_width = self.width,
    }
    table.insert(self.texts, widget)
    return widget
end

--- Paint a text centered on x, its top at y.
local function centered(bb, widget, x, y)
    widget:paintTo(bb, math.floor(x - widget:getSize().w / 2), math.floor(y))
end

function ThermostatWidget:paintTo(bb, x, y)
    self.dimen = Geom:new { x = x, y = y, w = self.width, h = self.height }
    self.targets_hit = {}
    self.texts = {}
    local pad = padding()
    local t = self.targets
    local enabled = self.enabled and t.kind ~= "none"

    local name = self:_text(self.name or "", 20, true)
    centered(bb, name, x + self.width / 2, y + pad)
    local top = y + 2 * pad + name:getSize().h
    local dial = math.min(self.width - 2 * pad, self.height - (top - y) - pad)
    local cx, cy = x + self.width / 2, top + dial / 2
    local thickness = math.max(4, math.floor(dial * 0.06))
    local handle = math.floor(thickness * 0.9)
    local r = dial / 2 - handle - 1

    -- The arc: the track, the part the target fills, the current temperature, the handles.
    Drawing.arc(bb, cx, cy, r, thickness, ARC_FROM, ARC_FROM + ARC_SPAN, Blitbuffer.COLOR_LIGHT_GRAY)
    local values = t.values or {}
    local fill_from, fill_to
    if t.kind == "range" then
        fill_from, fill_to = self:_angle(values.low), self:_angle(values.high)
    elseif t.kind == "single" and self.mode == "cool" then
        fill_from, fill_to = self:_angle(values.temperature), ARC_FROM + ARC_SPAN
    elseif t.kind == "single" and self.mode ~= "off" then
        fill_from, fill_to = ARC_FROM, self:_angle(values.temperature)
    end
    if fill_from and self.enabled then
        Drawing.arc(bb, cx, cy, r, thickness, fill_from, fill_to, Blitbuffer.COLOR_DARK_GRAY)
    end
    local rad = math.pi / 180
    local function onArc(value)
        local a = self:_angle(value) * rad
        return cx + r * math.cos(a), cy + r * math.sin(a)
    end
    if t.current then
        local dx, dy = onArc(t.current)
        Drawing.circle(bb, math.floor(dx + 0.5), math.floor(dy + 0.5), math.max(2, math.floor(thickness / 4)),
            Blitbuffer.COLOR_BLACK)
    end
    local ends = t.kind == "range" and { "low", "high" } or t.kind == "single" and { "temperature" } or {}
    for _, which in ipairs(ends) do
        local hx, hy = onArc(values[which])
        hx, hy = math.floor(hx + 0.5), math.floor(hy + 0.5)
        Drawing.circle(bb, hx, hy, handle, Blitbuffer.COLOR_WHITE)
        local ring = (t.kind == "range" and which == self.selected) and 2 * Size.border.button or Size.border.button
        Drawing.border(bb, hx - handle, hy - handle, 2 * handle, 2 * handle, ring,
            self.enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY, handle)
    end

    -- In the middle: what it's doing, the target(s) large, the current temperature.
    local big = points(dial * 0.2)
    local small = points(dial * 0.065)
    -- Without a target (e.g. off), what it's doing goes in the middle instead.
    local label = self:_text(t.kind ~= "none" and self.label or "", small, false, Blitbuffer.COLOR_DARK_GRAY)
    local label_h = label:getSize().h
    centered(bb, label, cx, cy - r * 0.5)
    local value_top = cy - r * 0.5 + label_h
    if t.kind == "single" then
        local number = self:_text(self.format(values.temperature), big, false)
        local unit = self:_text(self.unit or "", math.floor(big * 0.35), false)
        local nw, uw = number:getSize().w, unit:getSize().w
        local left = cx - (nw + uw) / 2
        number:paintTo(bb, math.floor(left), math.floor(value_top))
        unit:paintTo(bb, math.floor(left + nw), math.floor(value_top + number:getSize().h * 0.12))
    elseif t.kind == "range" then
        -- Both ends side by side; the one the buttons change in black.
        local size = math.floor(big * 0.7)
        local low = self:_text(self.format(values.low, true), size, false,
            self.selected == "low" and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY)
        local high = self:_text(self.format(values.high, true), size, false,
            self.selected == "high" and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY)
        local gap = pad * 2
        local lw, hw, h = low:getSize().w, high:getSize().w, low:getSize().h
        local left = cx - (lw + gap + hw) / 2
        local ty = value_top + (self:_text("0", big):getSize().h - h) / 2
        low:paintTo(bb, math.floor(left), math.floor(ty))
        high:paintTo(bb, math.floor(left + lw + gap), math.floor(ty))
        -- A tap on one picks it.
        for which, area in pairs({ low = { left - gap / 2, lw + gap }, high = { left + lw + gap / 2, hw + gap } }) do
            table.insert(self.targets_hit, { x = area[1], y = ty - pad, w = area[2], h = h + 2 * pad, target = {
                no_flash = true,
                callback = self.enabled and function() self:_select(which) end or nil,
            } })
        end
    else
        local state = self:_text(self.label or "", points(dial * 0.12), false)
        centered(bb, state, cx, value_top)
    end
    if self.current_text then
        local current = self:_text(self.current_text, small, false)
        local cw, ch = current:getSize().w, current:getSize().h
        local icon_size = self.current_icon and ch or 0
        local left = cx - (icon_size + cw) / 2
        local cy_text = cy + r * 0.2
        if self.current_icon then
            local icon = IconWidget:new { icon = self.current_icon, width = icon_size, height = icon_size }
            icon:paintTo(bb, math.floor(left), math.floor(cy_text))
            icon:free()
        end
        current:paintTo(bb, math.floor(left + icon_size), math.floor(cy_text))
    end

    -- The buttons, in the dial's opening.
    local button_r = math.floor(r * 0.19)
    for _, button in ipairs({ { -1, cx - r * 0.3 }, { 1, cx + r * 0.3 } }) do
        local direction, bx = button[1], math.floor(button[2] + 0.5)
        local by = math.floor(cy + r * 0.78 + 0.5)
        local which = t.kind == "range" and self.selected or "temperature"
        local value = values[which]
        local can = enabled and value ~= nil and HAClimate.stepped(value, direction, t) ~= value
        local color = can and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
        Drawing.border(bb, bx - button_r, by - button_r, 2 * button_r, 2 * button_r, Size.border.button, color,
            button_r)
        Drawing.sign(bb, bx, by, math.floor(button_r * 0.8), math.max(2, math.floor(button_r / 7)), direction > 0,
            color)
        local reach = button_r + pad
        table.insert(self.targets_hit, { x = bx - reach, y = by - reach, w = 2 * reach, h = 2 * reach, target = {
            no_flash = true,
            callback = function()
                if can then self:_step(which, direction) end
            end,
        } })
    end

    for _, widget in ipairs(self.texts) do
        widget:free()
    end
    self.texts = nil
end

--- Repaint the tile with the new state right away.
---@private
function ThermostatWidget:_refresh()
    if self.show_parent and self.dimen then
        UIManager:setDirty(self.show_parent, "ui", self.dimen)
        UIManager:forceRePaint()
    end
end

---@private
function ThermostatWidget:_step(which, direction)
    self.targets.values = HAClimate.change(self.targets, which, direction)
    self:_refresh()
    if self.on_change then
        self.on_change(self.targets.values)
    end
end

---@private
function ThermostatWidget:_select(which)
    if self.selected ~= which then
        self.selected = which
        self:_refresh()
        if self.on_select then
            self.on_select(which)
        end
    end
end

--- The button (or range end) a tap at `pos` is on, if any (after painting).
---@param pos table
---@return table|nil "{ callback, no_flash }"
function ThermostatWidget:targetAt(pos)
    for _, hit in ipairs(self.targets_hit or {}) do
        if pos.x >= hit.x and pos.x < hit.x + hit.w and pos.y >= hit.y and pos.y < hit.y + hit.h then
            return hit.target
        end
    end
end

return ThermostatWidget
