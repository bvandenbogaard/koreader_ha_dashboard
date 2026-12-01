--[[
A picture filling its box, as Home Assistant's picture cards show one: scaled
to cover the box and cut to it (centered), inside rounded corners when it
reaches a tile's edges. With `caption_left` and `caption_right` (a picture
entity card's name and state, a picture glance card's title), those go over its
bottom in white, on a darkened band; with `icons` (a picture glance card's
entities), so do their icons, as in Home Assistant: after the title the ones
that don't toggle, on the right the ones that do, spread out over the band;
white when on, gray when off, with the state under them if asked. targetAt()
tells which icon a tap is on. Without a file (not downloaded yet), the box is
light gray.

Decoding a photo takes a moment on an e-reader, so the scaled picture is kept
for the next redraw (a poll redraws the dashboard) until its file changes.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local IconWidget = require("iconwidget")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")
local logger = require("logger")

-- Scaled pictures by file: { key, bb }.
local scaled = {}

---@class PictureWidget
local PictureWidget = Widget:extend {
    width = nil,
    height = nil,
    file = nil,          -- the image's file; nil for none (yet)
    stamp = nil,         -- when the file was downloaded: a new one is decoded again
    corner_radius = 0,
    caption_left = nil,  -- white text over the bottom, on the left
    caption_right = nil, -- and on the right
    icons = nil,         -- { { icon, on, toggle, state, callback, hold_callback } }
    font_size = 18,
}

function PictureWidget:getSize()
    return Geom:new { w = self.width, h = self.height }
end

--- The picture scaled to cover width × height, cut to it and flattened onto
--- white (a PNG may be transparent); nil when it can't be decoded.
---@private
---@return table|nil "A Blitbuffer"
function PictureWidget:_picture()
    local w, h = self.width, self.height
    local key = table.concat({ tostring(self.stamp), w, h }, " ")
    local cached = scaled[self.file]
    if cached and cached.key == key then
        return cached.bb
    end
    if cached then
        cached.bb:free()
        scaled[self.file] = nil
    end
    local RenderImage = require("ui/renderimage")
    local ok, image = pcall(RenderImage.renderImageFile, RenderImage, self.file, false)
    if not ok or not image then
        logger.warn("PictureWidget: can't decode", self.file)
        return nil
    end
    local iw, ih = image:getWidth(), image:getHeight()
    local scale = math.max(w / iw, h / ih)
    local sw, sh = math.max(w, math.ceil(iw * scale)), math.max(h, math.ceil(ih * scale))
    image = RenderImage:scaleBlitBuffer(image, sw, sh)
    local bb = Blitbuffer.new(w, h, Screen:isColorEnabled() and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ox, oy = math.floor((sw - w) / 2), math.floor((sh - h) / 2)
    local type_ = image:getType()
    if type_ == Blitbuffer.TYPE_BB8A or type_ == Blitbuffer.TYPE_BBRGB32 then
        bb:pmulalphablitFrom(image, 0, 0, ox, oy, w, h)
    else
        bb:blitFrom(image, 0, 0, ox, oy, w, h)
    end
    image:free()
    scaled[self.file] = { key = key, bb = bb }
    return bb
end

--- How far in from the sides row `row` (0 to height - 1) starts, to stay inside
--- the rounded corners.
---@private
function PictureWidget:_inset(row)
    local r = self.corner_radius
    local from_edge = math.min(row, self.height - 1 - row)
    if r <= 0 or from_edge >= r then
        return 0
    end
    local dy = r - (from_edge + 0.5)
    return math.floor(r - math.sqrt(r * r - dy * dy) + 0.5)
end

function PictureWidget:paintTo(bb, x, y)
    self.dimen = Geom:new { x = x, y = y, w = self.width, h = self.height }
    local w, h = self.width, self.height
    local picture = self.file and self:_picture()
    for row = 0, h - 1 do
        local inset = self:_inset(row)
        local span = w - 2 * inset
        if span > 0 then
            if not picture then
                bb:paintRect(x + inset, y + row, span, 1, Blitbuffer.COLOR_LIGHT_GRAY)
            elseif Screen.sw_dithering then
                bb:ditherblitFrom(picture, x + inset, y + row, inset, row, span, 1)
            else
                bb:blitFrom(picture, x + inset, y + row, inset, row, span, 1)
            end
        end
    end
    self:_paintCaption(bb, x, y)
end

-- An icon's color on the band, as Home Assistant's: white when on, gray when off.
local ICON_ON = Blitbuffer.COLOR_WHITE
local ICON_OFF = Blitbuffer.Color8(0xA9)

--- Paint an icon (black on white, as KOReader draws them) in `color`: each
--- pixel blended in by how dark the icon is there, so what's under it shows
--- through around its edges.
local function paintIconIn(bb, icon, x, y, size, color)
    local widget = IconWidget:new { icon = icon, width = size, height = size }
    local mask = Blitbuffer.new(size, size, Blitbuffer.TYPE_BB8)
    mask:fill(Blitbuffer.COLOR_WHITE)
    widget:paintTo(mask, 0, 0)
    for j = 0, size - 1 do
        for i = 0, size - 1 do
            local alpha = 255 - mask:getPixel(i, j):getColor8().a
            if alpha >= 255 then
                bb:setPixel(x + i, y + j, color)
            elseif alpha > 0 then
                bb:setPixelAdd(x + i, y + j, color, alpha)
            end
        end
    end
    mask:free()
    widget:free()
end

--- The icon a tap at `pos` is on, if any (after the widget was painted).
---@param pos table "The gesture's position"
---@return table|nil "One of `icons`"
function PictureWidget:targetAt(pos)
    for _, target in ipairs(self.targets or {}) do
        if pos.x >= target.x and pos.x < target.x + target.w and pos.y >= target.y and pos.y < target.y + target.h then
            return target.icon
        end
    end
end

--- The band over the bottom: white text and icons on a darkened band, as Home
--- Assistant's (whose band is lighter: e-ink shows less contrast).
---@private
function PictureWidget:_paintCaption(bb, x, y)
    self.targets = {}
    local left = self.caption_left ~= "" and self.caption_left or nil
    local right = self.caption_right ~= "" and self.caption_right or nil
    local icons = self.icons or {}
    if not left and not right and #icons == 0 then
        return
    end
    local face = Font:getFace("cfont", self.font_size)
    local small = Font:getFace("cfont", math.floor(self.font_size * 0.75))
    local pad = Screen:scaleBySize(10)
    local icon_size = Screen:scaleBySize(28)
    local cell = icon_size + 2 * pad -- an icon with room for a finger
    local inner = self.width - 2 * pad
    local widgets = {}
    local function text(s, text_face, bold, max_width)
        local widget = TextWidget:new {
            text = s, face = text_face, bold = bold, fgcolor = Blitbuffer.COLOR_WHITE, padding = 0,
            max_width = math.max(1, max_width), truncate_with_ellipsis = true,
        }
        table.insert(widgets, widget)
        return widget
    end

    -- The parts from left to right: the title, the icons that don't toggle, the
    -- ones that do, and the state on the right; spread out with equal gaps.
    local groups = { {}, {} }
    local has_state = false
    for _, icon in ipairs(icons) do
        table.insert(groups[icon.toggle and 2 or 1], icon)
        has_state = has_state or icon.state ~= nil
    end
    local icons_width = #icons * cell
    local right_widget = right and text(right, face, false, left and math.floor(inner / 2) or inner)
    local right_width = right_widget and right_widget:getSize().w or 0
    local left_widget = left and text(left, face, true,
        inner - icons_width - (right_width > 0 and right_width + pad or 0))
    local line = (left_widget or right_widget or text("Ag", face, true, inner)):getSize().h
    local state_line = has_state and text("Ag", small, false, cell):getSize().h or 0
    local content = math.max(line, #icons > 0 and icon_size + state_line or 0)
    local band = content + 2 * pad
    local top = self.height - band
    for row = math.max(0, top), self.height - 1 do
        local inset = self:_inset(row)
        bb:darkenRect(x + inset, y + row, self.width - 2 * inset, 1, 0.6)
    end

    local parts = {}
    if left_widget then
        table.insert(parts, { w = left_widget:getSize().w, widget = left_widget })
    end
    for _, group in ipairs(groups) do
        if #group > 0 then
            -- The icons' cells reach the band's sides: no extra padding there.
            table.insert(parts, { w = #group * cell, icons = group })
        end
    end
    if right_widget then
        table.insert(parts, { w = right_width, widget = right_widget })
    end
    local total = 0
    for _, part in ipairs(parts) do total = total + part.w end
    local gap = #parts > 1 and (inner - total) / (#parts - 1) or 0
    local px = x + pad
    for i, part in ipairs(parts) do
        local first, last = i == 1, i == #parts
        local left_x = math.floor(px + 0.5)
        if part.icons then
            -- At the band's sides, the cell's own padding takes the band's place.
            if first then left_x = left_x - pad elseif last then left_x = left_x + pad end
            for k, icon in ipairs(part.icons) do
                local cx = left_x + (k - 1) * cell
                local icon_y = y + top + pad + math.floor((content - icon_size - (icon.state and state_line or 0)) / 2)
                if icon.icon then
                    paintIconIn(bb, icon.icon, cx + pad, icon_y, icon_size, icon.on and ICON_ON or ICON_OFF)
                end
                if icon.state then
                    local state = text(icon.state, small, false, cell)
                    local sw = state:getSize().w
                    state:paintTo(bb, cx + math.floor((cell - sw) / 2), icon_y + icon_size)
                end
                table.insert(self.targets, { x = cx, y = y + top, w = cell, h = band, icon = icon })
            end
        else
            part.widget:paintTo(bb, left_x, y + top + pad + math.floor((content - line) / 2))
        end
        px = px + part.w + gap
    end
    for _, widget in ipairs(widgets) do
        widget:free()
    end
end

return PictureWidget
