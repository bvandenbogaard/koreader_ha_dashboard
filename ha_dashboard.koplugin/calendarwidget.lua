--[[
A calendar card as Home Assistant's month view draws it: the card's title, a
header with the month and today, previous and next buttons, the names of the
weekdays, and six weeks of days. A day has its number (today's in a black
circle, other months' gray) and as many of its events as fit: those lasting
whole days on a gray bar, the others after their start time, and "+2" for
those that don't fit.

Tapping a day calls `on_day(index)` (its events in full); the buttons call
`on_today`, `on_prev` and `on_next`, and with `on_pick` a button left of them
(Home Assistant's Calendar page: which calendars show) calls that. targetAt() tells the tile which one a tap
is on, as the thermostat's dial does.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Drawing = require("drawing")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local IconWidget = require("iconwidget")
local Screen = require("device").screen
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")

local WEEKS = 6

---@class CalendarWidget
local CalendarWidget = Widget:extend {
    width = nil,
    height = nil,
    title = nil,       -- the card's title, on top; nil for none
    month_label = "",  -- e.g. "December 2026"
    today_label = "",  -- the today button's text
    weekdays = nil,    -- the 7 weekdays' short names, in the grid's order
    days = nil,        -- 42 days: { day, in_month, today, events = { { text, all_day } } }
    on_day = nil,      -- on_day(index): a day was tapped
    on_today = nil,    -- nil while the month with today shows
    on_prev = nil,
    on_next = nil,
    on_pick = nil,     -- nil for no calendar picker button
    pick_label = "",   -- its text
}

local function pad()
    return Size.padding.large
end

local function titleFace() return Font:getFace("cfont", 20) end
local function monthFace() return Font:getFace("cfont", 20) end
local function smallFace() return Font:getFace("cfont", 14) end
local function eventFace() return Font:getFace("cfont", 12) end

local function textHeight(face)
    local sample = TextWidget:new { text = "Ag", face = face, padding = 0 }
    local h = sample:getSize().h
    sample:free()
    return h
end

local function buttonHeight()
    return Screen:scaleBySize(36)
end

--- How tall the header is: the title (if any), the month with its buttons, the weekdays.
local function headerHeight(with_title)
    local h = pad() + math.max(textHeight(monthFace()), buttonHeight()) + pad() + textHeight(smallFace()) + pad() / 2
    if with_title then
        h = h + textHeight(titleFace()) + pad() / 2
    end
    return h
end

--- How tall a calendar this wide is: its header, and six weeks of days about
--- as tall as they're wide, with room for at least a few events.
---@param width number
---@param with_title boolean
---@return number
function CalendarWidget.heightFor(width, with_title)
    local cell = math.floor((width - 2 * pad()) / 7)
    local least = textHeight(smallFace()) + 3 * textHeight(eventFace()) + 4
    return headerHeight(with_title) + WEEKS * math.max(cell, least) + pad()
end

function CalendarWidget:getSize()
    return Geom:new { w = self.width, h = self.height }
end

--- A piece of text in a box, cut off with an ellipsis when it's wider.
local function paintText(bb, text, face, x, y, max_width, color, bold)
    local widget = TextWidget:new {
        text = text, face = face, bold = bold, padding = 0, fgcolor = color,
        max_width = math.max(1, max_width), truncate_with_ellipsis = true,
    }
    widget:paintTo(bb, x, y)
    local size = widget:getSize()
    widget:free()
    return size
end

function CalendarWidget:paintTo(bb, x, y)
    self.dimen = Geom:new { x = x, y = y, w = self.width, h = self.height }
    self.hits = {}
    local p = pad()
    local left, right = x + p, x + self.width - p
    local top = y + p

    if self.title then
        local size = paintText(bb, self.title, titleFace(), left, top, right - left, Blitbuffer.COLOR_BLACK, true)
        top = top + size.h + math.floor(p / 2)
    end

    -- The month on the left; today, previous and next on the right.
    local bh = buttonHeight()
    local row = math.max(textHeight(monthFace()), bh)
    local bx = right
    local border = Size.border.button
    local function button(w, draw, callback)
        bx = bx - w
        local by = top + math.floor((row - bh) / 2)
        local color = callback and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
        Drawing.border(bb, bx, by, w, bh, border, color, Size.radius.button)
        draw(bx, by, w, color)
        if callback then
            table.insert(self.hits, { x = bx, y = by, w = w, h = bh, target = { callback = callback, no_flash = true } })
        end
        bx = bx - p
    end
    local function chevron(name)
        return function(cx, cy, w)
            local size = math.floor(bh * 0.7)
            local icon = IconWidget:new { icon = name, width = size, height = size, alpha = true }
            icon:paintTo(bb, cx + math.floor((w - size) / 2), cy + math.floor((bh - size) / 2))
            icon:free()
        end
    end
    button(bh, chevron("chevron.right"), self.on_next)
    button(bh, chevron("chevron.left"), self.on_prev)
    local function textButton(label, callback)
        local measure = TextWidget:new { text = label, face = smallFace(), padding = 0 }
        local w = measure:getSize().w + 2 * p
        measure:free()
        button(w, function(cx, cy, bw, color)
            local th = textHeight(smallFace())
            paintText(bb, label, smallFace(), cx + p, cy + math.floor((bh - th) / 2), bw - 2 * p, color)
        end, callback)
    end
    textButton(self.today_label, self.on_today)
    if self.on_pick then
        textButton(self.pick_label, self.on_pick)
    end
    local mh = textHeight(monthFace())
    paintText(bb, self.month_label, monthFace(), left, top + math.floor((row - mh) / 2), bx - left,
        Blitbuffer.COLOR_BLACK, true)
    top = top + row + p

    -- The weekdays, then the weeks.
    local function columnX(i) -- left edge of column i (0 to 7)
        return left + math.floor((right - left) * i / 7 + 0.5)
    end
    local sh = textHeight(smallFace())
    for i, name in ipairs(self.weekdays or {}) do
        local cx0, cx1 = columnX(i - 1), columnX(i)
        local widget = TextWidget:new { text = name, face = smallFace(), padding = 0, fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            max_width = math.max(1, cx1 - cx0 - 2), truncate_with_ellipsis = true }
        widget:paintTo(bb, cx0 + math.floor((cx1 - cx0 - widget:getSize().w) / 2), top)
        widget:free()
    end
    top = top + sh + math.floor(p / 2)
    local bottom = y + self.height - p
    local function rowY(i) -- top edge of week i (0 to 6)
        return top + math.floor((bottom - top) * i / WEEKS + 0.5)
    end

    -- Light lines between the days, as in Home Assistant.
    local line = math.max(1, math.floor(Size.line.medium or 1))
    for i = 0, 7 do
        bb:paintRect(math.min(columnX(i), right - line), top, line, bottom - top, Blitbuffer.COLOR_LIGHT_GRAY)
    end
    for i = 0, WEEKS do
        bb:paintRect(left, math.min(rowY(i), bottom - line), right - left, line, Blitbuffer.COLOR_LIGHT_GRAY)
    end

    local eh = textHeight(eventFace())
    local m = math.max(2, math.floor(p / 3)) -- inside a day
    for index, day in ipairs(self.days or {}) do
        local col, week = (index - 1) % 7, math.floor((index - 1) / 7)
        local cx0, cx1, cy0, cy1 = columnX(col), columnX(col + 1), rowY(week), rowY(week + 1)
        local inner = cx1 - cx0 - 2 * m
        -- The day's number, today's white in a black circle.
        local number = TextWidget:new { text = tostring(day.day), face = smallFace(), padding = 0,
            fgcolor = day.today and Blitbuffer.COLOR_WHITE
                or (day.in_month and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY),
            bold = day.today or nil }
        local nsize = number:getSize()
        local ny = cy0 + line + m
        if day.today then
            local r = math.floor(math.max(nsize.w, nsize.h) / 2) + 2
            Drawing.circle(bb, cx0 + m + r, ny + math.floor(nsize.h / 2), r, Blitbuffer.COLOR_BLACK)
            number:paintTo(bb, cx0 + m + r - math.floor(nsize.w / 2), ny)
            ny = ny + math.max(nsize.h, 2 * r - 2)
        else
            number:paintTo(bb, cx0 + m + 1, ny)
            ny = ny + nsize.h
        end
        number:free()

        -- Its events, as many as fit; the last line says how many more there are.
        local events = day.events or {}
        local room = math.max(0, math.floor((cy1 - ny - m) / (eh + 1)))
        local shown = #events <= room and #events or math.max(0, room - 1)
        local ey = ny + 1
        for i = 1, shown do
            local event = events[i]
            if event.all_day then
                Drawing.roundedRect(bb, cx0 + line + 1, ey, cx1 - cx0 - line - 2, eh, Blitbuffer.COLOR_LIGHT_GRAY,
                    math.floor(eh / 4))
            end
            paintText(bb, event.text, eventFace(), cx0 + m, ey, inner,
                day.in_month and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY)
            ey = ey + eh + 1
        end
        if shown < #events then
            paintText(bb, "+" .. (#events - shown), eventFace(), cx0 + m, ey, inner, Blitbuffer.COLOR_DARK_GRAY, true)
        end
        if self.on_day then
            table.insert(self.hits, { x = cx0, y = cy0, w = cx1 - cx0, h = cy1 - cy0,
                target = { callback = function() self.on_day(index) end, no_flash = true } })
        end
    end
end

--- The button or day a tap is on, if any: { callback, no_flash }.
---@param pos table "The tap's position"
---@return table|nil
function CalendarWidget:targetAt(pos)
    for _, hit in ipairs(self.hits or {}) do
        if pos.x >= hit.x and pos.x < hit.x + hit.w and pos.y >= hit.y and pos.y < hit.y + hit.h then
            return hit.target
        end
    end
end

return CalendarWidget
