local InputContainer = require("ui/widget/container/inputcontainer")
local Geom = require("ui/geometry")
local TitleBar = require("ui/widget/titlebar")
local Screen = require("device").screen
local Blitbuffer = require("ui/blitbuffer")

local ActionMenu = InputContainer:extend {
    title = "My Action Menu",
    close_callback = nil,
}

function ActionMenu:init()
    self.dimen = Geom:new {
        w = self.width or Screen:getWidth(),
        h = self.height or Screen:getHeight(),
    }

    self.border_size = 0
    self.inner_dimen = Geom:new {
        w = self.dimen.w - 2 * self.border_size,
        h = self.dimen.h - 2 * self.border_size,
    }

    -- Create title bar
    self.title_bar = TitleBar:new {
        width = self.dimen.w,
        fullscreen = true,
        align = "center",
        with_bottom_line = true,
        bottom_line_color = Blitbuffer.COLOR_DARK_GRAY,
        title = self.title,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }
end