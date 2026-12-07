--[[
Tile button: an icon on the left, a bold top line and a regular bottom line
on the right, in a rounded frame; or, `vertical`, the icon above the two lines,
centered, for narrow tiles; or, `large_value`, as Home Assistant's sensor card
(name, large value, icon on the right); with `behind` (a sensor card's graph)
along the bottom behind the text, reaching the frame's sides and bottom; with `below` (a tile's graph) under
it all, in the same frame. Tap calls `callback` (after briefly inverting the
tile as feedback), long-press `hold_callback`. With `switch` (true for on, false
for off), a switch on the right (not on vertical tiles); a tap on it calls
`switch_callback`. With `cover` (a picture or a thermostat's dial), only that,
filling the frame; a tap or hold on one of its icons or buttons
(cover:targetAt) calls their callbacks; with `no_flash`, without the tile
flashing first (the cover shows the tap itself).
]]

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Drawing         = require("drawing")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local GestureRange    = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local IconWidget      = require("iconwidget")
local InputContainer  = require("ui/widget/container/inputcontainer")
local LeftContainer   = require("ui/widget/container/leftcontainer")
local OverlapGroup    = require("ui/widget/overlapgroup")
local Size            = require("ui/size")
local SwitchWidget    = require("switchwidget")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local Widget          = require("ui/widget/widget")

--- An icon on a light gray disc, as on Home Assistant's tile card: the disc as
--- big as a plain icon, the icon two thirds of that (24 in 36 pixels there).
local IconCircle = Widget:extend {
    icon = nil, -- the IconWidget
    width = nil, -- the disc's diameter
}

function IconCircle:getSize()
    return Geom:new { w = self.width, h = self.width }
end

function IconCircle:paintTo(bb, x, y)
    self.dimen = Geom:new { x = x, y = y, w = self.width, h = self.width }
    local r = math.floor(self.width / 2)
    Drawing.circle(bb, x + r, y + r, r, Blitbuffer.COLOR_LIGHT_GRAY)
    local size = self.icon:getSize()
    self.icon:paintTo(bb, x + math.floor((self.width - size.w) / 2), y + math.floor((self.width - size.h) / 2))
end

function IconCircle:free()
    self.icon:free()
end

---@class IconTextButton
local IconTextButton  = InputContainer:extend {
    top_text = nil,    -- bold first line; nil or "" for none
    bottom_text = nil, -- regular second line; nil or "" for none
    icon = nil,        -- nil for none
    callback = nil,
    hold_callback = nil,
    width = nil,
    height = nil,      -- at least this tall, e.g. to match the other tiles in a row
    vertical = false,  -- icon above the text instead of beside it
    enabled = true,    -- false: dimmed, and taps do nothing
    below_to_edge = false, -- `below` reaches the frame's sides and bottom: no padding there
    below = nil,       -- a widget under the icon and text, inside the frame (e.g. a graph)
    behind = nil,      -- a widget along the bottom, drawn first, the text over it (a sensor card's graph)
    cover = nil,       -- a widget filling the frame instead of icon and text (a picture)
    large_value = false, -- as Home Assistant's sensor card: the name, then bottom_text large
                         -- with `unit` small after it, and the icon on the right
    unit = nil,
    switch = nil,      -- true: a switch that's on on the right; false: one that's off; nil: none
    switch_enabled = true,
    switch_callback = nil, -- a tap on the switch
    icon_callback = nil, -- a tap on the icon, when it does something else than the tile (a tile card's)
    icon_circle = false, -- the icon on a light gray disc, as on Home Assistant's tile card
    selected = false,  -- black with a white icon, as Home Assistant's chosen button (for icon-only buttons)
    large_font_size = 44,
    text_font_face = "cfont",
    text_font_size = 20,
    padding = Size.padding.buttontable,
    show_parent = nil,
    background = Blitbuffer.COLOR_WHITE,
}

--- Build the tile: icon on the left, the two lines of text on the right (a single
--- line is centered vertically), or all of it stacked when `vertical`, in a frame
--- of exactly `width` and at least `height`. Each part may be missing: without a
--- top line the bottom one moves up, and a tile with only its icon centers it.
function IconTextButton:init()
    if self.icon then
        if self.icon_circle then
            local size = IconWidget.width
            local icon_size = math.floor(size * 2 / 3 + 0.5)
            self.icon_widget = IconCircle:new {
                width = size,
                -- With its transparency, so the disc shows around the icon's lines.
                icon = IconWidget:new { icon = self.icon, dim = not self.enabled, alpha = true,
                    width = icon_size, height = icon_size },
            }
        else
            self.icon_widget = IconWidget:new { icon = self.icon, dim = not self.enabled, invert = self.selected or nil }
        end
    end
    if self.selected then
        self.background = Blitbuffer.COLOR_BLACK
    end
    if self.switch ~= nil and not self.vertical and not self.large_value then
        self.switch_widget = SwitchWidget:new { on = self.switch, enabled = self.switch_enabled }
    end

    -- `width` is the tile's total width; the frame's border, padding and margin come out of it.
    local frame_size = 2 * (Size.border.button + Size.padding.button + Size.margin.button)
    local inner_width = self.width and (self.width - frame_size)

    local gap = 2 * self.padding
    local face = Font:getFace(self.text_font_face, self.text_font_size)
    local text_width
    if self.vertical or not self.icon_widget then
        text_width = inner_width and (inner_width - 2 * gap)
    else
        text_width = inner_width and (inner_width - 4 * gap - self.icon_widget.width)
    end
    if text_width and self.switch_widget then
        text_width = text_width - gap - self.switch_widget.width
    end

    local lines = {}
    for _, part in ipairs({ { self.top_text, true }, { self.bottom_text, false } }) do
        if part[1] ~= nil and part[1] ~= "" then
            table.insert(lines, TextWidget:new {
                text = tostring(part[1]),
                face = face,
                bold = part[2],
                max_width = text_width,
                truncate_with_ellipsis = true,
                padding = 0,
            })
        end
    end

    if self.cover then
        self:_frame(self.cover, true)
        return
    end

    local content, centered
    if self.large_value then
        content = self:_sensorHeader(inner_width, gap)
    elseif self.vertical or #lines == 0 then
        -- Icon, name and state stacked and centered.
        content = VerticalGroup:new { align = "center" }
        if self.icon_widget then
            table.insert(content, self.icon_widget)
        end
        for _, line in ipairs(lines) do
            table.insert(content, line)
        end
        centered = true
    else
        content = self:_sideBySide(lines, gap, inner_width)
    end
    local content_size = content:getSize()
    local below_height = self.below and self.below:getSize().h or 0
    -- Reaching the edges, `below` leaves out the frame's padding at the sides and bottom.
    local to_edge = (self.below and self.below_to_edge) or self.behind ~= nil
    local edge_padding = to_edge and Size.padding.button or 0
    local Container = centered and CenterContainer or LeftContainer
    local full_height = math.max(content_size.h + 2 * self.padding,
        (self.height or 0) - frame_size + edge_padding - below_height)
    local container = Container:new {
        dimen = Geom:new {
            w = inner_width or content_size.w,
            -- With a graph behind it, the text stays at the top: only the graph fills the height.
            h = self.behind and content_size.h + 2 * self.padding or full_height,
        },
        content,
    }
    if to_edge then
        container = HorizontalGroup:new {
            HorizontalSpan:new { width = edge_padding }, container, HorizontalSpan:new { width = edge_padding },
        }
    end
    if self.behind then
        -- First the graph at the bottom, then the text over it.
        local width = container:getSize().w
        local behind_height = self.behind:getSize().h
        container = OverlapGroup:new {
            dimen = Geom:new { w = width, h = full_height },
            VerticalGroup:new {
                align = "left",
                VerticalSpan:new { width = math.max(0, full_height - behind_height) },
                self.behind,
            },
            container,
        }
    end
    if self.below then
        container = VerticalGroup:new { align = "left", container, self.below }
    end

    self:_frame(container, false, to_edge)
end

--- Put the tile's content in its rounded frame, and take taps and holds on it.
---@private
---@param content table "Widget"
---@param no_padding boolean "Content reaching the border all around (a picture)"
---@param to_edge boolean|nil "Content reaching the sides and bottom"
function IconTextButton:_frame(content, no_padding, to_edge)
    local edge = no_padding or to_edge
    self[1] = FrameContainer:new {
        bordersize = Size.border.button,
        padding = no_padding and 0 or Size.padding.button,
        padding_left = edge and 0 or nil,
        padding_right = edge and 0 or nil,
        padding_bottom = edge and 0 or nil,
        margin = Size.margin.button,
        background = self.background,
        radius = Size.radius.button,
        content,
    }

    -- Taps and holds anywhere on the tile, frame included, count.
    local size = self[1]:getSize()
    self.dimen = Geom:new { w = size.w, h = size.h }

    self.ges_events = {
        TapSelectButton = {
            GestureRange:new { ges = "tap", range = self.dimen },
        },
        HoldSelectButton = {
            GestureRange:new { ges = "hold", range = self.dimen },
        },
    }
end

--- The top of a tile laid out as Home Assistant's sensor card: the name,
--- under it the value large with its unit small, and the icon in the top right.
---@private
---@param inner_width number|nil
---@param gap number
function IconTextButton:_sensorHeader(inner_width, gap)
    local icon_width = self.icon_widget and self.icon_widget.width or 0
    local text_width = inner_width and (inner_width - 3 * gap - icon_width)
    local block = VerticalGroup:new { align = "left" }
    if self.top_text and self.top_text ~= "" then
        table.insert(block, TextWidget:new {
            text = tostring(self.top_text),
            face = Font:getFace(self.text_font_face, self.text_font_size),
            max_width = text_width,
            truncate_with_ellipsis = true,
            padding = 0,
        })
    end
    if self.bottom_text and self.bottom_text ~= "" then
        local unit
        if self.unit and self.unit ~= "" then
            unit = TextWidget:new {
                text = tostring(self.unit),
                face = Font:getFace(self.text_font_face, math.floor(self.large_font_size / 2)),
                padding = 0,
            }
        end
        local unit_width = unit and (unit:getSize().w + gap) or 0
        local value = TextWidget:new {
            text = tostring(self.bottom_text),
            face = Font:getFace(self.text_font_face, self.large_font_size),
            max_width = text_width and (text_width - unit_width),
            truncate_with_ellipsis = true,
            padding = 0,
        }
        local value_line = HorizontalGroup:new { align = "top", value }
        if unit then
            -- The unit on the value's baseline: moved down by the difference of their baselines.
            table.insert(value_line, HorizontalSpan:new { width = gap })
            table.insert(value_line, VerticalGroup:new {
                align = "left",
                VerticalSpan:new { width = math.max(0, value:getBaseline() - unit:getBaseline()) },
                unit,
            })
        end
        table.insert(block, value_line)
    end
    local content = HorizontalGroup:new { align = "top", HorizontalSpan:new { width = gap }, block }
    if self.icon_widget then
        -- Whatever room is left goes between the text and the icon, pushing it right.
        local room = inner_width and (inner_width - 3 * gap - block:getSize().w - icon_width) or 0
        table.insert(content, HorizontalSpan:new { width = gap + math.max(0, room) })
        table.insert(content, self.icon_widget)
    end
    table.insert(content, HorizontalSpan:new { width = gap })
    return content
end

--- The inside of a tile with its icon (if any) on the left and the text beside it.
---@private
---@param lines table "One or two TextWidgets"
---@param gap number
---@param inner_width number|nil "Room inside the frame, for the switch on the right"
function IconTextButton:_sideBySide(lines, gap, inner_width)
    local text_group
    if #lines == 1 then
        -- One line: centered in the height of two lines, so the tile is as
        -- tall as the others in its grid.
        local line_size = lines[1]:getSize()
        text_group = LeftContainer:new {
            dimen = Geom:new { w = line_size.w, h = 2 * line_size.h },
            lines[1],
        }
    else
        text_group = VerticalGroup:new { align = "left", lines[1], lines[2] }
    end

    local content = HorizontalGroup:new { HorizontalSpan:new { width = gap } }
    if self.icon_widget then
        table.insert(content, self.icon_widget)
        table.insert(content, HorizontalSpan:new { width = gap })
    end
    table.insert(content, text_group)
    if self.switch_widget then
        -- Whatever room is left goes between the text and the switch, pushing it right.
        local room = inner_width and (inner_width - content:getSize().w - 2 * gap - self.switch_widget.width) or 0
        table.insert(content, HorizontalSpan:new { width = gap + math.max(0, room) })
        table.insert(content, self.switch_widget)
        content:resetLayout() -- measured above with fewer parts
    end
    table.insert(content, HorizontalSpan:new { width = gap })
    return content
end

--- Whether a gesture is on this tile. A tile's tap or hold is also handed to
--- the widgets inside it, such as a feature's buttons, which leave it alone then.
---@private
---@param ges table|nil
---@return boolean
function IconTextButton:_isOn(ges)
    local dimen = self[1] and self[1].dimen
    if not (ges and ges.pos and dimen and dimen.x) then
        return true
    end
    return ges.pos:intersectWith(dimen)
end

--- The icon on the picture (`cover`) a gesture is on, if any.
---@private
---@param ges table|nil
---@return table|nil "{ callback, hold_callback }"
function IconTextButton:_coverTarget(ges)
    if self.cover and self.cover.targetAt and ges and ges.pos then
        return self.cover:targetAt(ges.pos)
    end
end

--- Invert the tile, or undo that, and paint it right away.
---@private
---@param inverted boolean
function IconTextButton:_setInverted(inverted)
    local frame = self[1]
    frame.invert = inverted
    UIManager:widgetInvert(frame, frame.dimen.x, frame.dimen.y)
    UIManager:setDirty(nil, "fast", frame.dimen)
end

--- Gesture: the tile was tapped. Like KOReader's own buttons, it flashes
--- inverted first (unless "Flash buttons and menu items" is off), so a tap
--- shows even when the callback takes a moment or changes nothing on screen.
---@param ges table|nil "The tap; one on the switch (or right of it) calls switch_callback"
---@return boolean "true: the tap is handled"
function IconTextButton:onTapSelectButton(_, ges)
    if not self:_isOn(ges) then
        return false
    end
    local callback, enabled = self.callback, self.enabled
    local target = self:_coverTarget(ges)
    if target then
        callback, enabled = target.callback, true
        if target.no_flash then
            if callback then callback() end
            return true
        end
    end
    local switch = self.switch_widget
    if switch and switch.dimen and switch.dimen.x and ges and ges.pos then
        local room = 2 * self.padding -- a little room around the switch, for a finger
        if ges.pos.x >= switch.dimen.x - room and ges.pos.y <= switch.dimen.y + switch.dimen.h + room then
            callback, enabled = self.switch_callback, self.switch_enabled
        end
    end
    local icon = self.icon_widget
    if self.icon_callback and icon and icon.dimen and icon.dimen.x and ges and ges.pos then
        -- The icon, with a little room around it for a finger.
        local room = 2 * self.padding
        local d = icon.dimen
        if ges.pos.x >= d.x - room and ges.pos.x < d.x + d.w + room
                and ges.pos.y >= d.y - room and ges.pos.y < d.y + d.h + room then
            callback, enabled = self.icon_callback, self.enabled
        end
    end
    if not callback or not enabled then
        return true
    end
    if G_reader_settings:isFalse("flash_ui") or not self[1].dimen then
        callback()
        return true
    end

    self:_setInverted(true)
    UIManager:forceRePaint() -- show the highlight on its own, before the callback
    UIManager:yieldToEPDC()
    -- Undo it before the callback, so whatever the callback shows is drawn on top.
    self:_setInverted(false)
    callback()
    UIManager:forceRePaint()
    return true
end

--- Gesture: the tile was long-pressed.
---@return boolean "true: the hold is handled"
function IconTextButton:onHoldSelectButton(_, ges)
    if not self:_isOn(ges) then
        return false
    end
    local target = self:_coverTarget(ges)
    local hold_callback = target and target.hold_callback or self.hold_callback
    if hold_callback then
        hold_callback()
    end
    return true
end

return IconTextButton
