-- Required imports
local Blitbuffer      = require("ffi/blitbuffer")
local LeftContainer   = require("ui/widget/container/leftcontainer")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local GestureRange    = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local IconWidget      = require("iconwidget")
local InputContainer  = require("ui/widget/container/inputcontainer")
local Size            = require("ui/size")
local TextWidget      = require("ui/widget/textwidget")
local VerticalGroup   = require("ui/widget/verticalgroup")
local logger = require("logger")

local IconTextButton  = InputContainer:extend {
    top_text = nil,    -- Bold text on top right
    bottom_text = nil, -- Regular text below
    icon = nil,
    callback = nil,
    width = nil,
    height = nil,
    text_font_face = "cfont",
    text_font_size = 20,
    padding = Size.padding.buttontable,
    show_parent = nil,
    background = Blitbuffer.COLOR_WHITE,
}

function IconTextButton:init()
    -- Create icon widget
    logger.info("Initializing IconTextButton with icon: " .. tostring(self.icon))
    self.icon_widget = IconWidget:new {
        icon = self.icon
    }

    -- Ensure text content exists
    if not self.top_text or not self.bottom_text then
        error("IconTextButton requires both top_text and bottom_text")
    end

    -- Calculate available width for text
    local available_text_width = self.width -
        (4 * self.padding) - self.icon_widget.width - (4 * self.padding)

    -- Create top text widget (bold) with explicit font face
    self.top_text_widget = TextWidget:new {
        text = tostring(self.top_text), -- Ensure it's a string
        face = Font:getFace(self.font_face, self.text_font_size),
        bold = true,
        max_width = available_text_width,
        truncate_with_ellipsis = true,
        padding = 0,
    }

    -- Create bottom text widget (regular) with explicit font face
    self.bottom_text_widget = TextWidget:new {
        text = tostring(self.bottom_text), -- Ensure it's a string
        face = Font:getFace(self.font_face, self.text_font_size),
        max_width = available_text_width,
        truncate_with_ellipsis = true,
        padding = 0,
    }

    -- Stack texts vertically on the right side
    local text_vertical_group = VerticalGroup:new {
        align = "left",
        self.top_text_widget,
        self.bottom_text_widget,
    }

    -- Horizontal layout: icon on left, texts on right
    local content = HorizontalGroup:new {
        HorizontalSpan:new { width = 2 * self.padding },
        self.icon_widget,
        HorizontalSpan:new { width = 2 * self.padding },
        text_vertical_group,
        HorizontalSpan:new { width = 2 * self.padding },
    }

    -- Calculate content size first
    local content_size = content:getSize()

    -- Set dimensions based on content
    self.dimen = Geom:new {
        w = self.width or content_size.w,
        h = content_size.h + 2 * self.padding,
    }

    -- Use LeftContainer with calculated dimensions
    local aligned_content = LeftContainer:new {
        dimen = self.dimen,
        content,
    }

    -- Wrap in frame container
    self[1] = FrameContainer:new {
        bordersize = Size.border.button,
        padding = Size.padding.button,
        margin = Size.margin.button,
        background = self.background,
        radius = Size.radius.button,
        aligned_content,
    }

    -- Set up gesture handling
    self.ges_events = {
        TapSelectButton = {
            GestureRange:new {
                ges = "tap",
                range = self.dimen,
            },
        },
    }
end

function IconTextButton:onTapSelectButton()
    if self.callback then
        self.callback()
    end
    return true
end

return IconTextButton
