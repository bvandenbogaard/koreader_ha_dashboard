--[[
Grid of IconTextButton tiles, filled row by row, left-aligned.
Used by TileGridMenu for one page of tiles.
]]

local Blitbuffer = require("ffi/blitbuffer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconTextButton = require("icontextbutton")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local Screen = require("device").screen
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

-- Tiles never get narrower than this, so they stay easy to tap.
local MIN_TILE_WIDTH = Screen:scaleBySize(100)

---@class TileGrid
local TileGrid = InputContainer:extend {
    tiles = nil, -- list of { icon, top_text, bottom_text, callback, hold_callback }
    cols = 2,
    width = nil, -- defaults to the screen width
}

function TileGrid:init()
    self.tiles = self.tiles or {}
    self:buildGrid()
end

--- Replace the tiles and rebuild the grid.
---@param tiles table
function TileGrid:setTiles(tiles)
    self.tiles = tiles or {}
    self:buildGrid()
end

--- Width of one tile so `cols` tiles and their spacing fill the available width.
local function tileWidth(available_width, cols, spacing)
    local width = math.floor((available_width - spacing * (cols - 1)) / cols)
    return math.max(MIN_TILE_WIDTH, width)
end

function TileGrid:buildGrid()
    if self[1] then
        self[1]:free()
    end

    local width = self.width or Screen:getWidth()
    -- Same gap around the grid, between tiles and between rows.
    local margin = Size.padding.large
    local spacing = Size.padding.large
    local tile_width = tileWidth(width - 2 * margin, self.cols, spacing)

    local rows = VerticalGroup:new {}
    local row = HorizontalGroup:new {}

    local function addRow()
        if #rows > 0 then
            table.insert(rows, VerticalSpan:new { width = spacing })
        end
        local size = row:getSize()
        table.insert(rows, LeftContainer:new {
            dimen = Geom:new { w = size.w, h = size.h },
            row,
        })
        row = HorizontalGroup:new {}
    end

    for i, tile in ipairs(self.tiles) do
        if #row > 0 then
            table.insert(row, HorizontalSpan:new { width = spacing })
        end
        table.insert(row, IconTextButton:new {
            icon = tile.icon,
            top_text = tile.top_text,
            bottom_text = tile.bottom_text,
            callback = tile.callback,
            hold_callback = tile.hold_callback,
            width = tile_width,
            show_parent = self.show_parent,
        })
        if i % self.cols == 0 then
            addRow()
        end
    end
    if #row > 0 then
        addRow()
    end

    self[1] = FrameContainer:new {
        width = width,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = margin,
        rows,
    }
    self.dimen = self[1]:getSize()
end

return TileGrid
