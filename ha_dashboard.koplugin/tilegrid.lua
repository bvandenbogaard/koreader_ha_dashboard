--[[
One page of the dashboard: rows of IconTextButton tiles of mixed widths on a grid
of 12 columns, and title rows (see TileLayout for how items become rows and
pages). Tiles in a row are equally tall; narrow tiles (a quarter or third of the
width) and tiles marked vertical have their icon above their name. A tile's
graph goes inside it, under its name and value, and its feature buttons under
it; a tile with `graph_card` is a tall box with only a graph, with scales (a
history graph card); a tile with `picture` is only its picture, reaching its
edges, as tall as the picture is for its width (a picture card); one with
`thermostat` is a thermostat card's dial, and one with `media` a media control
card: what's playing with its artwork on the right, the controls under it and a
progress bar at the bottom; one with `calendar` a calendar card's month (see
CalendarWidget).
Used by TileGridMenu, which also asks it how tall rows are to cut pages.
]]

local Blitbuffer = require("ffi/blitbuffer")
local CalendarWidget = require("calendarwidget")
local Drawing = require("drawing")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GraphWidget = require("graphwidget")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconTextButton = require("icontextbutton")
local IconWidget = require("iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LevelBar = require("levelbar")
local PictureWidget = require("picturewidget")
local TemperatureBar = require("temperaturebar")
local ThermostatWidget = require("thermostatwidget")
local Screen = require("device").screen
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TileLayout = require("tilelayout")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")

-- Same gap around the grid, between tiles and between rows.
local MARGIN = Size.padding.large
local SPACING = Size.padding.large
-- Tiles this narrow (in columns of 12) or narrower put their icon above their name.
local VERTICAL_MAX_SPAN = 4
local HEADING_FONT_SIZE = 22

---@class TileGrid
local TileGrid = InputContainer:extend {
    rows = nil,  -- the rows of one page, from TileLayout
    width = nil, -- defaults to the screen width
}

--- Build the grid for the initial rows.
function TileGrid:init()
    self.rows = self.rows or {}
    self:buildGrid()
end

--- Replace the rows and rebuild the grid.
---@param rows table "One page of rows, from TileLayout.pages"
function TileGrid:setRows(rows)
    self.rows = rows or {}
    self:buildGrid()
end

--- Width of a tile `span` columns wide, so tiles and the gaps between them line
--- up across rows: two half tiles are as wide as one full tile.
---@param span number
---@return number
function TileGrid:getTileWidth(span)
    local available = (self.width or Screen:getWidth()) - 2 * MARGIN
    local column = (available + SPACING) / TileLayout.COLUMNS
    return math.floor(column * span - SPACING)
end

--- Whether a tile puts its icon above its name.
local function isVertical(tile)
    return tile.vertical or TileLayout.span(tile) <= VERTICAL_MAX_SPAN
end

--- A title row: its text, after its icon if it has one. The icon is as tall as
--- the text, so a title row is as tall with an icon as without.
---@param text string
---@param width number|nil "Width it may take; nil to measure"
---@param icon string|nil "An icon that's available now (see HAIcons)"
local function headingWidget(text, width, icon)
    local face = Font:getFace("cfont", HEADING_FONT_SIZE)
    local function title(max_width)
        return TextWidget:new {
            text = tostring(text),
            face = face,
            bold = true,
            max_width = max_width,
            truncate_with_ellipsis = true,
        }
    end
    if not icon then
        return title(width)
    end
    local probe = title()
    local size = probe:getSize().h
    probe:free()
    local gap = Size.padding.default
    return HorizontalGroup:new {
        align = "center",
        IconWidget:new { icon = icon, width = size, height = size },
        HorizontalSpan:new { width = gap },
        title(width and (width - size - gap)),
    }
end

--- The natural height of a tile with two lines, side by side or icon above name.
--- Measures a sample tile once, so it follows the font and icon sizes.
---@param vertical boolean
---@return number
function TileGrid:getTileHeight(vertical)
    self.tile_heights = self.tile_heights or {}
    local key = vertical and "vertical" or "horizontal"
    if not self.tile_heights[key] then
        local sample = IconTextButton:new {
            icon = "appbar.settings", -- one of KOReader's own, as big as any
            top_text = "Ag",
            bottom_text = "Ag",
            vertical = vertical,
            width = self:getTileWidth(vertical and 3 or 6),
        }
        self.tile_heights[key] = sample:getSize().h
        sample:free()
    end
    return self.tile_heights[key]
end

--- How tall the row of buttons under a tile with features is (an icon-only tile).
---@return number
function TileGrid:getFeatureBarHeight()
    if not self.feature_bar_height then
        local sample = IconTextButton:new { icon = "appbar.settings", width = self:getTileWidth(3) }
        self.feature_bar_height = sample:getSize().h
        sample:free()
    end
    return self.feature_bar_height
end

--- How tall the top of a tile laid out as a sensor card is (name and large value).
---@return number
function TileGrid:getSensorHeaderHeight()
    if not self.sensor_header_height then
        local sample = IconTextButton:new {
            icon = "appbar.settings",
            top_text = "Ag",
            bottom_text = "Ag",
            unit = "Ag",
            large_value = true,
            width = self:getTileWidth(6),
        }
        self.sensor_header_height = sample:getSize().h
        sample:free()
    end
    return self.sensor_header_height
end

--- How tall a sensor card's graph is for its width: as Home Assistant's, five
--- times as wide as high, but at most most of the card, as it's drawn behind
--- the name and value along the card's bottom.
---@param width number
---@return number
function TileGrid:getGraphHeight(width)
    return math.min(math.floor(width / 5 + 0.5), math.floor(self:getGraphTileHeight() * 0.7))
end

--- How tall a tile with only a graph (a history graph card) is: three tiles and
--- the gaps between them, for its title and legend too.
---@return number
function TileGrid:getGraphCardHeight()
    return 3 * self:getTileHeight(false) + 2 * SPACING
end

--- How tall a light's brightness bar is.
---@return number
function TileGrid:getLevelBarHeight()
    if not self.level_bar_height then
        self.level_bar_height = LevelBar:new { width = 1 }:getSize().h
    end
    return self.level_bar_height
end

--- How tall the features at the bottom of a tile are (a vacuum's buttons, a
--- light's brightness), if it has any; each with a gap under it.
---@param tile table
---@return number
function TileGrid:getBelowHeight(tile)
    local height = 0
    if tile.feature_buttons and #tile.feature_buttons > 0 then
        height = height + self:getFeatureBarHeight() + SPACING
    end
    if tile.level_bar then
        height = height + self:getLevelBarHeight() + SPACING
    end
    if tile.temperature_bar then
        height = height + self:getLevelBarHeight() + SPACING
    end
    return height
end

--- A tile's features, to go at the bottom inside it as in Home Assistant's tile
--- card: a row of buttons and a brightness bar, indented like the tile's text.
---@param tile table
---@param width number "Inside the tile's frame"
---@return table|nil "A widget, getBelowHeight(tile) tall; nil without features"
function TileGrid:features(tile, width)
    local group = VerticalGroup:new { align = "left" }
    local inner = width - 2 * SPACING
    if tile.feature_buttons and #tile.feature_buttons > 0 then
        table.insert(group, self:featureBar(tile.feature_buttons, inner))
        table.insert(group, VerticalSpan:new { width = SPACING })
    end
    if tile.level_bar then
        local bar = tile.level_bar
        table.insert(group, LevelBar:new {
            width = inner,
            count = bar.count,
            position = bar.position,
            enabled = bar.enabled,
            callback = bar.callback,
            show_parent = self.show_parent,
        })
        table.insert(group, VerticalSpan:new { width = SPACING })
    end
    if tile.temperature_bar then
        local bar = tile.temperature_bar
        table.insert(group, TemperatureBar:new {
            width = inner,
            height = self:getLevelBarHeight(),
            targets = bar.targets,
            format = bar.format,
            enabled = bar.enabled,
            on_change = bar.on_change,
            show_parent = self.show_parent,
        })
        table.insert(group, VerticalSpan:new { width = SPACING })
    end
    if #group == 0 then
        return nil
    end
    return HorizontalGroup:new { HorizontalSpan:new { width = SPACING }, group }
end

--- How tall a tile with a graph is: its sensor-card top, and a little room
--- under the value where only the graph is, as in Home Assistant's sensor card.
---@return number
function TileGrid:getGraphTileHeight()
    return self:getSensorHeaderHeight() + math.floor(self:getTileHeight(false) / 2)
end

--- How tall a picture tile is, frame included: its picture's height for the
--- tile's width, at most 3/5 of the screen so a tall picture fits on a page.
---@param tile table "A tile with `picture` = { ratio }"
---@return number
function TileGrid:getPictureTileHeight(tile)
    local frame = 2 * (Size.border.button + Size.margin.button)
    local width = self:getTileWidth(TileLayout.span(tile)) - frame
    local height = math.floor(width * (tile.picture.ratio or 9 / 16) + 0.5)
    return math.min(height, math.floor(Screen:getHeight() * 3 / 5)) + frame
end

--- How tall a thermostat tile is, frame included: its name and its dial.
---@param tile table
---@return number
function TileGrid:getThermostatTileHeight(tile)
    local frame = 2 * (Size.border.button + Size.margin.button)
    return ThermostatWidget.heightFor(self:getTileWidth(TileLayout.span(tile)) - frame) + frame
end

--- How tall a calendar tile is, frame included: its month, at most 4/5 of the screen.
---@param tile table
---@return number
function TileGrid:getCalendarTileHeight(tile)
    local frame = 2 * (Size.border.button + Size.margin.button)
    local height = CalendarWidget.heightFor(self:getTileWidth(TileLayout.span(tile)) - frame, tile.top_text ~= nil)
    return math.min(height + frame, math.floor(Screen:getHeight() * 4 / 5))
end

--- A media control tile's texts: the player's name small, the title bold and
--- the artist, each one line.
---@param media table "{ name, title, description }"
---@param width number
---@return table "{ widgets }"
local function mediaTexts(media, width)
    local texts = {}
    for _, line in ipairs({
        { media.name, 16, false, Blitbuffer.COLOR_DARK_GRAY },
        { media.title, 22, true },
        { media.description, 18, false },
    }) do
        table.insert(texts, TextWidget:new {
            text = line[1] or " ", face = Font:getFace("cfont", line[2]), bold = line[3],
            fgcolor = line[4] or Blitbuffer.COLOR_BLACK, max_width = math.max(1, width),
            truncate_with_ellipsis = true,
        })
    end
    return texts
end

-- The height of a media tile's progress bar.
local function progressHeight()
    return math.max(4, Screen:scaleBySize(5))
end

--- How tall a media control tile is, frame included: the texts (as tall as the
--- artwork beside them), the controls and the progress bar.
---@param tile table "With `media`"
---@return number
function TileGrid:getMediaTileHeight(tile)
    if not self.media_header_height then
        local height = 0
        for _, text in ipairs(mediaTexts({ name = "Ag", title = "Ag", description = "Ag" }, 100)) do
            height = height + text:getSize().h
            text:free()
        end
        self.media_header_height = height
    end
    local media = tile.media
    local height = 2 * (Size.border.button + Size.margin.button) + 2 * SPACING + self.media_header_height
    if #media.controls > 0 then
        height = height + SPACING + self:getFeatureBarHeight()
    end
    if media.progress then
        height = height + SPACING + progressHeight()
    end
    return height
end

--- A media control tile's inside: what's playing, the artwork on the right,
--- the controls, and how far it is.
---@param tile table "With `media`"
---@param width number "Inside the frame"
---@return table "Widget"
function TileGrid:mediaContent(tile, width)
    local media = tile.media
    local inner = width - 2 * SPACING
    local art = media.artwork and self.media_header_height
    local group = VerticalGroup:new { align = "left" }
    local text_width = inner - (art and art + SPACING or 0)
    local texts = VerticalGroup:new { align = "left" }
    for _, text in ipairs(mediaTexts(media, text_width)) do
        table.insert(texts, text)
    end
    local header = HorizontalGroup:new { align = "top",
        LeftContainer:new { dimen = Geom:new { w = text_width, h = self.media_header_height }, texts } }
    if art then
        table.insert(header, HorizontalSpan:new { width = SPACING })
        table.insert(header, PictureWidget:new {
            width = art, height = art, file = media.artwork.file, stamp = media.artwork.stamp,
            corner_radius = Size.radius.button,
        })
    end
    table.insert(group, header)
    if #media.controls > 0 then
        table.insert(group, VerticalSpan:new { width = SPACING })
        table.insert(group, self:featureBar(media.controls, inner))
    end
    if media.progress then
        table.insert(group, VerticalSpan:new { width = SPACING })
        local bar = Widget:new { dimen = Geom:new { w = inner, h = progressHeight() } }
        local progress = media.progress
        function bar:paintTo(bb, x, y)
            local h = self.dimen.h
            Drawing.roundedRect(bb, x, y, inner, h, Blitbuffer.COLOR_LIGHT_GRAY, math.floor(h / 2))
            local filled = math.floor(inner * progress + 0.5)
            if filled > 0 then
                Drawing.roundedRect(bb, x, y, math.max(filled, h), h, Blitbuffer.COLOR_BLACK, math.floor(h / 2))
            end
        end
        table.insert(group, bar)
    end
    return FrameContainer:new { bordersize = 0, padding = SPACING, group }
end

--- How tall the ordinary tiles of a row are, without the buttons under them;
--- tiles with a graph and graph cards don't count, so tiles beside one aren't stretched.
---@param row table "A row of tiles from TileLayout.rows"
---@return number
function TileGrid:getTilesHeight(row)
    local height = 0
    for _, tile in ipairs(row.tiles) do
        if not tile.graph_card and not tile.graph and not tile.picture and not tile.thermostat
            and not tile.media and not tile.calendar then
            height = math.max(height, self:getTileHeight(isVertical(tile)))
        end
    end
    return height
end

--- How tall a row is: a title row's text, or its tallest tile with what's under it.
---@param row table "A row from TileLayout.rows"
---@return number
function TileGrid:getRowHeight(row)
    if row.heading then
        if not self.heading_height then
            local sample = headingWidget("Ag")
            self.heading_height = sample:getSize().h + SPACING -- a little room above it
            sample:free()
        end
        return self.heading_height
    end
    local tiles_height, height = self:getTilesHeight(row), 0
    for _, tile in ipairs(row.tiles) do
        if tile.graph_card then
            height = math.max(height, self:getGraphCardHeight())
        elseif tile.picture then
            height = math.max(height, self:getPictureTileHeight(tile))
        elseif tile.thermostat then
            height = math.max(height, self:getThermostatTileHeight(tile))
        elseif tile.calendar then
            height = math.max(height, self:getCalendarTileHeight(tile))
        elseif tile.media then
            height = math.max(height, self:getMediaTileHeight(tile))
        elseif tile.graph then
            height = math.max(height, self:getGraphTileHeight() + self:getBelowHeight(tile))
        else
            height = math.max(height, tiles_height + self:getBelowHeight(tile))
        end
    end
    return height
end

--- A framed box, like a tile's, around a graph (and the title above it, if any).
---@param graph table "{ series, t0, t1, unit, language }"
---@param width number
---@param height number
---@param title string|nil
---@return table "Widget"
function TileGrid:graphBox(graph, width, height, title)
    local frame_size = 2 * (Size.border.button + Size.padding.button + Size.margin.button)
    local pad = Size.padding.small
    local inner_width, inner_height = width - frame_size - 2 * pad, height - frame_size - 2 * pad
    local content = VerticalGroup:new { align = "left" }
    if title then
        local title_widget = TextWidget:new {
            text = title,
            face = Font:getFace("cfont", 20),
            bold = true,
            max_width = inner_width,
            truncate_with_ellipsis = true,
        }
        table.insert(content, title_widget)
        inner_height = inner_height - title_widget:getSize().h
    end
    table.insert(content, GraphWidget:new {
        width = inner_width,
        height = inner_height,
        series = graph.series,
        t0 = graph.t0,
        t1 = graph.t1,
        unit = graph.unit,
        language = graph.language,
        legend = graph.legend,
    })
    return FrameContainer:new {
        bordersize = Size.border.button,
        padding = Size.padding.button + pad,
        margin = Size.margin.button,
        radius = Size.radius.button,
        background = Blitbuffer.COLOR_WHITE,
        content,
    }
end

--- A tile's buttons, side by side across its width, e.g. a vacuum's start and stop.
---@param buttons table "{ { icon, enabled, callback } }"
---@param width number "The tile's width"
---@return table "Widget"
function TileGrid:featureBar(buttons, width)
    local gap = SPACING
    local button_width = math.floor((width - gap * (#buttons - 1)) / #buttons)
    local bar = HorizontalGroup:new { align = "top" }
    for i, button in ipairs(buttons) do
        if i > 1 then
            table.insert(bar, HorizontalSpan:new { width = gap })
        end
        table.insert(bar, IconTextButton:new {
            icon = button.icon,
            enabled = button.enabled,
            callback = button.callback,
            selected = button.selected, -- e.g. a light's mode: shown filled
            width = button_width,
            height = self:getFeatureBarHeight(),
            show_parent = self.show_parent,
        })
    end
    return bar
end

--- The items in pages that fit `height` (see TileLayout).
---@param items table "Tiles, title rows and section starts"
---@param height number "Height available for the grid"
---@return table "Pages of rows"
function TileGrid:paginate(items, height)
    return TileLayout.pages(TileLayout.rows(items), function(row)
        return self:getRowHeight(row)
    end, height - 2 * MARGIN, SPACING)
end

--- (Re)build the grid from `self.rows`, left-aligned. Frees the previous grid's widgets.
function TileGrid:buildGrid()
    if self[1] then
        self[1]:free()
    end

    local width = self.width or Screen:getWidth()
    local inner_width = width - 2 * MARGIN
    local group = VerticalGroup:new { align = "left" }

    for i, row in ipairs(self.rows) do
        if i > 1 then
            table.insert(group, VerticalSpan:new { width = SPACING })
        end
        local row_height = self:getRowHeight(row)
        local content
        if row.heading then
            content = headingWidget(row.heading, inner_width, row.icon)
        else
            content = HorizontalGroup:new { align = "top" }
            -- Tiles are as tall as the tallest in the row, plus their graph and features inside them.
            local tiles_height = self:getTilesHeight(row)
            for j, tile in ipairs(row.tiles) do
                if j > 1 then
                    table.insert(content, HorizontalSpan:new { width = SPACING })
                end
                local tile_width = self:getTileWidth(TileLayout.span(tile))
                local widget
                if tile.graph_card then
                    widget = self:graphBox(tile.graph_card, tile_width, self:getGraphCardHeight(), tile.top_text)
                elseif tile.media then
                    local frame = 2 * (Size.border.button + Size.margin.button)
                    self:getMediaTileHeight(tile) -- measures the texts once
                    widget = IconTextButton:new {
                        cover = self:mediaContent(tile, tile_width - frame),
                        callback = tile.callback,
                        hold_callback = tile.hold_callback,
                        width = tile_width,
                        show_parent = self.show_parent,
                    }
                elseif tile.thermostat then
                    local frame = 2 * (Size.border.button + Size.margin.button)
                    local dial = tile.thermostat
                    widget = IconTextButton:new {
                        cover = ThermostatWidget:new {
                            width = tile_width - frame,
                            height = self:getThermostatTileHeight(tile) - frame,
                            name = tile.show_name ~= false and tile.top_text or nil,
                            label = dial.label,
                            mode = dial.mode,
                            targets = dial.targets,
                            format = dial.format,
                            unit = dial.unit,
                            current_text = dial.current_text,
                            current_icon = dial.current_icon,
                            enabled = dial.enabled,
                            selected = dial.selected,
                            on_change = dial.on_change,
                            on_select = dial.on_select,
                            show_parent = self.show_parent,
                        },
                        callback = tile.callback,
                        hold_callback = tile.hold_callback,
                        width = tile_width,
                        show_parent = self.show_parent,
                    }
                elseif tile.calendar then
                    local frame = 2 * (Size.border.button + Size.margin.button)
                    local month = tile.calendar
                    widget = IconTextButton:new {
                        cover = CalendarWidget:new {
                            width = tile_width - frame,
                            height = self:getCalendarTileHeight(tile) - frame,
                            title = tile.top_text,
                            month_label = month.month_label,
                            today_label = month.today_label,
                            weekdays = month.weekdays,
                            days = month.days,
                            on_day = month.on_day,
                            on_today = month.on_today,
                            on_prev = month.on_prev,
                            on_next = month.on_next,
                            on_pick = month.on_pick,
                            pick_label = month.pick_label,
                        },
                        width = tile_width,
                        show_parent = self.show_parent,
                    }
                elseif tile.picture then
                    local frame = 2 * (Size.border.button + Size.margin.button)
                    widget = IconTextButton:new {
                        cover = PictureWidget:new {
                            width = tile_width - frame,
                            height = self:getPictureTileHeight(tile) - frame,
                            file = tile.picture.file,
                            stamp = tile.picture.stamp,
                            corner_radius = Size.radius.button - Size.border.button,
                            caption_left = tile.show_name ~= false and tile.top_text or nil,
                            caption_right = tile.bottom_text,
                            icons = tile.picture.icons,
                        },
                        callback = tile.callback,
                        hold_callback = tile.hold_callback,
                        width = tile_width,
                        show_parent = self.show_parent,
                    }
                else
                    -- A sensor's graph goes inside its tile, along the bottom behind the
                    -- name and value, without scales, as in Home Assistant's sensor card.
                    -- Its features too, at the bottom, as in Home Assistant's tile card.
                    local frame_size = 2 * (Size.border.button + Size.padding.button + Size.margin.button)
                    -- A graph reaches the tile's sides and bottom, inside its border, as in Home Assistant.
                    local edge_width = tile_width - 2 * (Size.border.button + Size.margin.button)
                    local graph
                    if tile.graph then
                        graph = GraphWidget:new {
                            bare = true,
                            corner_radius = Size.radius.button - Size.border.button,
                            width = edge_width,
                            height = self:getGraphHeight(edge_width),
                            series = tile.graph.series,
                            t0 = tile.graph.t0,
                            t1 = tile.graph.t1,
                            points = tile.graph.points,
                            limits = tile.graph.limits,
                        }
                    end
                    local features = self:features(tile, graph and edge_width or tile_width - frame_size)
                    widget = VerticalGroup:new {
                        align = "left",
                        IconTextButton:new {
                            icon = tile.icon, -- nil: no icon
                            top_text = tile.show_name ~= false and tile.top_text or nil,
                            bottom_text = tile.bottom_text,
                            callback = tile.callback,
                            hold_callback = tile.hold_callback,
                            vertical = not graph and isVertical(tile),
                            large_value = tile.large_value,
                            unit = tile.unit,
                            switch = tile.switch,
                            switch_enabled = tile.switch_enabled,
                            switch_callback = tile.switch_callback,
                            icon_callback = tile.icon_callback,
                            icon_circle = tile.icon_circle,
                            width = tile_width,
                            height = (graph and self:getGraphTileHeight() or tiles_height) + self:getBelowHeight(tile),
                            -- The graph along the bottom behind the name and value, as in
                            -- Home Assistant's sensor card; features under it all.
                            behind = graph,
                            below = features,
                            below_to_edge = graph ~= nil,
                            show_parent = self.show_parent,
                        },
                    }
                end
                table.insert(content, widget)
            end
        end
        -- A title sits at the bottom of its row, close to the tiles it's about.
        table.insert(group, LeftContainer:new {
            dimen = Geom:new { w = inner_width, h = row_height },
            row.heading and VerticalGroup:new {
                VerticalSpan:new { width = row_height - content:getSize().h },
                content,
            } or content,
        })
    end

    self[1] = FrameContainer:new {
        width = width,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = MARGIN,
        group,
    }
    self.dimen = self[1]:getSize()
end

return TileGrid
