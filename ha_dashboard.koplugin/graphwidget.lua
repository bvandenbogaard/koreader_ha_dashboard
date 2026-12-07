--[[
A line graph of sensor values over time, drawn straight onto the screen buffer
(KOReader has no chart widget), as Home Assistant's graphs: round values on the
left, each with a light line across, round hours or days below (see
HAHistory.valueTicks and timeTicks), and a 2-pixel line per series, each value
held until the next one as in Home Assistant's history graph (HAHistory.steps),
solid, dashed or dotted to tell them apart on a grayscale screen. With `legend`,
the series' names below, each after a sample of its line. With `bare`, as a
sensor card's graph: only a smooth line (HAHistory.smooth) with the area under it shaded.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Drawing = require("drawing")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local HAHistory = require("ha_history")
local HAUtil = require("ha_util")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")

-- The dash patterns, by series: drawn steps out of every `period` (pixels along the line).
local STYLES = {
    { on = 1, period = 1 },  -- solid
    { on = 6, period = 10 }, -- dashed
    { on = 2, period = 6 },  -- dotted
}

---@class GraphWidget
local GraphWidget = Widget:extend {
    width = nil,
    height = nil,
    series = nil,   -- { { points = { { t, v } }, name } }
    t0 = nil,       -- start of the period, seconds since 1970
    t1 = nil,       -- end of the period
    unit = nil,     -- shown with the lowest and highest value
    language = "en",
    legend = false, -- names of the series below the graph
    bare = false,   -- only the line with the area under it shaded, no scales (a sensor card's graph)
    points = nil,   -- bare: how many averaged points; nil for one per 5 pixels
    limits = nil,   -- bare: { min, max }, values the graph shows at least
    corner_radius = 0, -- bare: the bottom corners' rounding, for a graph reaching a tile's edges
    font_size = 14,
}

function GraphWidget:getSize()
    return Geom:new { w = self.width, h = self.height }
end

--- A value on the scale, with as many decimals as the step between them needs.
local function label(value, step, unit, language)
    local decimals = step >= 1 and 0 or step >= 0.1 and 1 or 2
    local text = HAUtil.formatNumber(string.format("%." .. decimals .. "f", value), nil, language)
    if unit and unit ~= "" then
        text = text .. HAUtil.blankBeforeUnit(unit, language) .. unit
    end
    return text
end

--- Draw a line of `thickness` from (x0, y0) to (x1, y1), in the series' dash
--- pattern (a legend's sample of a series' line).
local function drawLine(bb, x0, y0, x1, y1, style, thickness)
    local dx, dy = x1 - x0, y1 - y0
    local steps = math.max(math.abs(dx), math.abs(dy), 1)
    local step = 0
    for i = 0, steps do
        if step % style.period < style.on then
            bb:paintRect(math.floor(x0 + dx * i / steps + 0.5), math.floor(y0 + dy * i / steps + 0.5),
                thickness, thickness, Blitbuffer.COLOR_BLACK)
        end
        step = step + 1
    end
end

--- Draw a series' line (values per column, see HAHistory.smooth and steps) over
--- `columns` pixels from `left`, a value's top at yOf(v); nothing where
--- `clip(px, py)` says no.
local function drawCurve(bb, values, left, columns, yOf, style, thickness, clip)
    -- The line, its middle half its thickness below the value's top.
    local ys = {}
    for column = 1, columns do
        ys[column] = values[column] and yOf(values[column]) + thickness / 2
    end
    Drawing.curve(bb, left, ys, columns, thickness, Blitbuffer.COLOR_BLACK, style.period > 1 and style or nil, clip)
end

--- A sensor card's graph, as Home Assistant draws it (see HAHistory.sensorScale):
--- the line over the whole box, the area under it shaded, no scales. Reaching
--- the edges of the tile it's in, it stays inside its rounded corners.
function GraphWidget:paintBare(bb, x, y)
    local one = (self.series or {})[1]
    if not one or #(one.points or {}) == 0 then
        return
    end
    local w, h, r = self.width, self.height, self.corner_radius
    -- Averaged as Home Assistant does: as many points as the card asks for, else one per 5 pixels.
    local hours = (self.t1 - self.t0) / 3600
    local values = HAHistory.smooth(one.points, self.t0, self.t1, w,
        self.points or math.max(10, math.floor(w / 5), math.floor(hours)))
    local low, high, origin = HAHistory.sensorScale(values, self.limits)
    local thickness = math.max(2, Screen:scaleBySize(2))
    -- Highest value at the top, lowest at the bottom, the line's thickness kept inside.
    local function yOf(v)
        return y + (h - thickness) * (high - v) / (high - low)
    end
    -- How far down each column may go: the bottom, curving up in the corners.
    local function floorAt(column) -- 1 to width
        local cx = column - 0.5
        local dx = math.max(r - cx, cx - (w - r), 0)
        if dx <= 0 then
            return h
        end
        return h - r + math.sqrt(math.max(0, r * r - dx * dx))
    end
    -- The shading: between the line and the axis (the bottom, or zero when there are negative values).
    local axis = origin == low and y + h or yOf(origin) + thickness / 2
    for column = 1, w do
        local v = values[column]
        if v then
            local line = yOf(v) + thickness / 2
            local top = math.floor(math.min(line, axis))
            local bottom = math.min(math.floor(math.max(line, axis)), y + math.floor(floorAt(column)))
            if bottom > top then
                bb:paintRect(x + column - 1, top, 1, bottom - top, Blitbuffer.COLOR_LIGHT_GRAY)
            end
        end
    end
    drawCurve(bb, values, x, w, yOf, STYLES[1], thickness,
        function(px, py) return py + 0.5 - y <= floorAt(px - x + 1) end)
end

function GraphWidget:paintTo(bb, x, y)
    self.dimen = Geom:new { x = x, y = y, w = self.width, h = self.height }
    if self.bare then
        self:paintBare(bb, x, y)
        return
    end
    local face = Font:getFace("cfont", self.font_size)
    local thickness = math.max(2, Screen:scaleBySize(2))
    local texts = {}
    local function text(s)
        local widget = TextWidget:new { text = s, face = face, padding = 0 }
        table.insert(texts, widget)
        return widget
    end

    local series = self.series or {}
    local low, high = HAHistory.range(series)
    local line_height = text("Ag"):getSize().h
    local legend_height = self.legend and #series > 0 and (line_height + thickness * 2) or 0
    local bottom = y + self.height - line_height - legend_height - thickness * 2 -- the time labels go below
    local top = y + math.floor(line_height / 2)

    if not low then
        local none = text("—")
        none:paintTo(bb, x + math.floor((self.width - none:getSize().w) / 2), y + math.floor((self.height - line_height) / 2))
    else
        -- The scale: round values, as many as fit, each with a light line across.
        local ticks, step = HAHistory.valueTicks(low, high, math.max(1, math.floor((bottom - top) / (line_height * 1.2))))
        local axis_low, axis_high = ticks[1], ticks[#ticks]
        local labels, label_width = {}, 0
        for i, value in ipairs(ticks) do
            labels[i] = text(label(value, step, self.unit, self.language))
            label_width = math.max(label_width, labels[i]:getSize().w)
        end
        local gap = thickness * 3
        local left = x + label_width + gap
        local right = x + self.width - thickness
        local function middle(v) -- where a value's line runs through
            return bottom - (bottom - top) * (v - axis_low) / (axis_high - axis_low)
        end
        for i, value in ipairs(ticks) do
            local ly = math.floor(middle(value) + 0.5)
            bb:paintRect(left, ly, right - left, 1, i == 1 and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_LIGHT_GRAY)
            labels[i]:paintTo(bb, left - gap - labels[i]:getSize().w, ly - math.floor(line_height / 2))
        end

        -- The times below: round hours or days, as many as fit side by side, each
        -- centered under its time (kept inside the graph's width).
        local sample = text("00:00"):getSize().w
        local span = math.max(1, self.t1 - self.t0)
        local times = HAHistory.timeTicks(self.t0, self.t1,
            math.max(1, math.floor((right - left) / (sample * 1.6 + gap))), self.language)
        local after = left - gap -- right of the last label drawn
        for _, tick in ipairs(times) do
            local time_label = text(tick.label)
            local w = time_label:getSize().w
            local tx = left + (right - left) * (tick.t - self.t0) / span
            local lx = math.max(left, math.min(right - w, math.floor(tx - w / 2)))
            if lx >= after + gap then
                time_label:paintTo(bb, lx, bottom + thickness * 2)
                after = lx + w
            end
        end

        local function yOf(v) -- the line's top
            return middle(v) - thickness / 2
        end
        for i, one in ipairs(series) do
            local columns = right - left - thickness
            drawCurve(bb, HAHistory.steps(one.points or {}, self.t0, self.t1, columns), left, columns, yOf,
                STYLES[(i - 1) % #STYLES + 1], thickness)
        end
    end

    if legend_height > 0 then
        local lx = x
        local ly = y + self.height - line_height
        local sample = Screen:scaleBySize(24)
        for i, one in ipairs(series) do
            local style = STYLES[(i - 1) % #STYLES + 1]
            drawLine(bb, lx, ly + math.floor(line_height / 2), lx + sample, ly + math.floor(line_height / 2), style, thickness)
            local name = text(one.name or "")
            name:paintTo(bb, lx + sample + thickness * 2, ly)
            lx = lx + sample + name:getSize().w + thickness * 8
        end
    end

    for _, widget in ipairs(texts) do
        widget:free()
    end
end

return GraphWidget
