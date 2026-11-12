--[[
Tile button: an icon on the left, a bold top line and a regular bottom line
on the right, in a rounded frame. Tap calls `callback` (after briefly inverting
the tile as feedback), long-press `hold_callback`.
]]

local Blitbuffer      = require("ffi/blitbuffer")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local GestureRange    = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local IconWidget      = require("iconwidget")
local InputContainer  = require("ui/widget/container/inputcontainer")
local LeftContainer   = require("ui/widget/container/leftcontainer")
local Size            = require("ui/size")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")

---@class IconTextButton
local IconTextButton  = InputContainer:extend {
    top_text = nil,    -- bold first line
    bottom_text = nil, -- regular second line
    icon = nil,
    callback = nil,
    hold_callback = nil,
    width = nil,
    text_font_face = "cfont",
    text_font_size = 20,
    padding = Size.padding.buttontable,
    show_parent = nil,
    background = Blitbuffer.COLOR_WHITE,
}

--- Build the tile: icon on the left, the two lines of text on the right (a title
--- without a second line is centered vertically), in a frame of exactly `width`.
function IconTextButton:init()
    self.icon_widget = IconWidget:new {
        icon = self.icon,
    }

    -- `width` is the tile's total width; the frame's border, padding and margin come out of it.
    local frame_size = 2 * (Size.border.button + Size.padding.button + Size.margin.button)
    local inner_width = self.width and (self.width - frame_size)

    local gap = 2 * self.padding
    local face = Font:getFace(self.text_font_face, self.text_font_size)
    local text_width = inner_width and (inner_width - 4 * gap - self.icon_widget.width)

    local title = TextWidget:new {
        text = tostring(self.top_text or ""),
        face = face,
        bold = true,
        max_width = text_width,
        truncate_with_ellipsis = true,
        padding = 0,
    }

    local text_group
    if self.bottom_text == nil or self.bottom_text == "" then
        -- Only a title: centered in the height of two lines, so the tile is as
        -- tall as the others in its grid.
        local title_size = title:getSize()
        text_group = LeftContainer:new {
            dimen = Geom:new { w = title_size.w, h = 2 * title_size.h },
            title,
        }
    else
        text_group = VerticalGroup:new {
            align = "left",
            title,
            TextWidget:new {
                text = tostring(self.bottom_text),
                face = face,
                max_width = text_width,
                truncate_with_ellipsis = true,
                padding = 0,
            },
        }
    end

    local content = HorizontalGroup:new {
        HorizontalSpan:new { width = gap },
        self.icon_widget,
        HorizontalSpan:new { width = gap },
        text_group,
        HorizontalSpan:new { width = gap },
    }

    local content_size = content:getSize()

    self[1] = FrameContainer:new {
        bordersize = Size.border.button,
        padding = Size.padding.button,
        margin = Size.margin.button,
        background = self.background,
        radius = Size.radius.button,
        LeftContainer:new {
            dimen = Geom:new {
                w = inner_width or content_size.w,
                h = content_size.h + 2 * self.padding,
            },
            content,
        },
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
---@return boolean "true: the tap is handled"
function IconTextButton:onTapSelectButton()
    if not self.callback then
        return true
    end
    if G_reader_settings:isFalse("flash_ui") or not self[1].dimen then
        self.callback()
        return true
    end

    self:_setInverted(true)
    UIManager:forceRePaint() -- show the highlight on its own, before the callback
    UIManager:yieldToEPDC()
    -- Undo it before the callback, so whatever the callback shows is drawn on top.
    self:_setInverted(false)
    self.callback()
    UIManager:forceRePaint()
    return true
end

--- Gesture: the tile was long-pressed.
---@return boolean "true: the hold is handled"
function IconTextButton:onHoldSelectButton()
    if self.hold_callback then
        self.hold_callback()
    end
    return true
end

return IconTextButton
