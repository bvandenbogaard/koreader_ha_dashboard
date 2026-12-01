--[[
The reader's version of Home Assistant's "more info" dialog for an entity,
which a tap opens (a card's more-info action) or a long-press: full screen, as
Home Assistant shows it on a phone, with
  - the entity's name in the title bar, and a close button;
  - its state large, and when it last changed;
  - controls for its domain, as Home Assistant's: a tall switch for something
    that turns on and off, a light's tall slider (brightness, color
    temperature or color, picked with the buttons under it), a thermostat's dial, a media
    player's controls, a cover's, lock's or vacuum's buttons, a scene's or
    script's run button;
  - for a number, a graph of the last 24 hours with its scales;
  - its attributes, as Home Assistant names and shows them, scrolling if long.
The dashboard builds `spec` (see HADashboardDialog:_moreInfoSpec) and calls
update() with a new one when the entity's state changes, so a tapped control
shows its effect here too.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local ThermostatWidget = require("thermostatwidget")
local TileGrid = require("tilegrid")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local Vertical = require("verticalslider")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("ha_gettext")
local Screen = Device.screen

--- A widget that takes taps on itself: the button its child has there
--- (child:targetAt, as a thermostat's dial has), else `callback`.
local Tappable = InputContainer:extend {
    callback = nil,
}

function Tappable:init()
    self.dimen = Geom:new { w = self[1]:getSize().w, h = self[1]:getSize().h }
    self.ges_events = { TapTappable = { GestureRange:new { ges = "tap", range = self.dimen } } }
end

function Tappable:paintTo(bb, x, y)
    local size = self[1]:getSize()
    -- In place: the tap range (GestureRange) holds this very table.
    self.dimen.x, self.dimen.y, self.dimen.w, self.dimen.h = x, y, size.w, size.h
    self[1]:paintTo(bb, x, y)
end

function Tappable:onTapTappable(_, ges)
    if not (ges and ges.pos and self.dimen.x and ges.pos:intersectWith(self.dimen)) then
        return false
    end
    local target = self[1].targetAt and self[1]:targetAt(ges.pos)
    if target then
        if target.callback then target.callback() end
    elseif self.callback then
        self.callback()
    end
    return true
end

---@class MoreInfo
local MoreInfo = InputContainer:extend {
    spec = nil,     -- what to show, see the header comment
    on_close = nil, -- called when closed
    covers_fullscreen = true,
}

function MoreInfo:init()
    self.dimen = Geom:new { x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:_build()
end

--- Show what's in `spec` now, e.g. after the entity's state changed.
---@param spec table
function MoreInfo:update(spec)
    self.spec = spec
    if self[1] then
        self[1]:free()
    end
    self:_build()
    UIManager:setDirty(self, "ui")
end

---@private
function MoreInfo:_build()
    local spec = self.spec
    local width, height = self.dimen.w, self.dimen.h
    local pad = Size.padding.large
    local inner = width - 4 * pad
    local grid = TileGrid:new { width = width, show_parent = self } -- for the tiles' own controls
    self.grid = grid

    local title_bar = TitleBar:new {
        width = width,
        fullscreen = true,
        title = spec.title or "",
        with_bottom_line = true,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }
    local body = VerticalGroup:new { align = "center" }
    local function add(widget, gap)
        table.insert(body, VerticalSpan:new { width = gap or 2 * pad })
        table.insert(body, widget)
        body:resetLayout() -- it's measured in between, which keeps its layout
    end

    -- The state, large, and when it changed.
    add(TextWidget:new { text = spec.state or "", face = Font:getFace("cfont", 34), max_width = inner,
        truncate_with_ellipsis = true })
    if spec.changed then
        add(TextWidget:new { text = spec.changed, face = Font:getFace("cfont", 16), max_width = inner,
            truncate_with_ellipsis = true }, pad)
    end

    -- The controls for its domain.
    self.dithered = nil
    if spec.thermostat then
        local dial = spec.thermostat
        add(Tappable:new { ThermostatWidget:new {
            width = inner, height = ThermostatWidget.heightFor(inner),
            label = dial.label, mode = dial.mode, targets = dial.targets, format = dial.format, unit = dial.unit,
            current_text = dial.current_text, current_icon = dial.current_icon, enabled = dial.enabled,
            selected = dial.selected, on_change = dial.on_change, on_select = dial.on_select, show_parent = self,
        } })
    end
    if spec.media then
        local tile = { media = spec.media }
        grid:getMediaTileHeight(tile) -- measures its texts
        add(grid:mediaContent(tile, inner))
        self.dithered = spec.media.artwork and true or nil
    end
    -- Home Assistant's tall controls, as tall as leaves room for a little more.
    local tall = math.min(Screen:scaleBySize(260), math.floor(height * 0.4))
    if spec.toggle then
        local toggle = spec.toggle
        add(Vertical.VerticalToggle:new { height = tall, on = toggle.on, enabled = toggle.enabled,
            on_callback = toggle.on_callback, off_callback = toggle.off_callback })
    end
    if spec.light then
        local slider = spec.light.slider
        add(Vertical.VerticalSlider:new { height = tall, count = slider.count, position = slider.position,
            enabled = slider.enabled, step_colors = slider.step_colors, callback = slider.callback,
            show_parent = self })
        local buttons = spec.light.buttons
        add(grid:featureBar(buttons, math.min(inner, #buttons * Screen:scaleBySize(80))))
    end
    if spec.buttons and #spec.buttons > 0 then
        add(grid:featureBar(spec.buttons, inner))
    end

    -- The history, and the attributes in what's left.
    local title_height = title_bar:getSize().h
    local left = height - title_height - body:getSize().h - 2 * pad
    if spec.graph and left > grid:getTileHeight(false) * 3 then
        local graph_height = math.min(grid:getGraphCardHeight(), math.floor(left / 2))
        add(grid:graphBox(spec.graph, inner, graph_height, nil))
        left = height - title_height - body:getSize().h - 2 * pad
    end
    if spec.attributes and #spec.attributes > 0 then
        local heading = TextWidget:new { text = _("Attributes"), face = Font:getFace("cfont", 18), bold = true }
        left = left - heading:getSize().h - 3 * pad
        if left > heading:getSize().h * 2 then
            local holder = VerticalGroup:new { align = "left" }
            table.insert(holder, heading)
            table.insert(holder, VerticalSpan:new { width = pad })
            table.insert(holder, ScrollTextWidget:new {
                text = table.concat(spec.attributes, "\n"),
                face = Font:getFace("cfont", 18),
                width = inner,
                height = left,
                dialog = self,
            })
            add(holder)
        else
            heading:free()
        end
    end

    self[1] = FrameContainer:new {
        width = width,
        height = height,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        VerticalGroup:new { align = "center", title_bar, body },
    }
end

function MoreInfo:onClose()
    UIManager:close(self)
    if self.on_close then
        self.on_close()
    end
    return true
end

function MoreInfo:onCloseWidget()
    -- Flashing, as KOReader's own full-screen windows close: a "ui" refresh
    -- only redraws pixels the e-ink controller thinks changed, and right after
    -- the window's own quick refreshes (a slider tap) it can leave parts of the
    -- window on screen over the dashboard.
    UIManager:setDirty(nil, function()
        return "flashui", self.dimen
    end)
end

return MoreInfo
