-- Required imports
local Blitbuffer = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local Button = require("ui/widget/button")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local Screen = Device.screen
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local GestureRange = require("ui/gesturerange")
local TextWidget = require("ui/widget/textwidget")
local TileGrid = require("tilegrid")
local Font = require("ui/font")
local BD = require("ui/bidi")

local TileGridMenu = InputContainer:extend {
    title = "My Tile Menu",
    tiles = {},
    cols = 2,
    items_per_page = 6,
    page = 1,
    width = nil,
    height = nil,
    close_callback = nil,
}

function TileGridMenu:init()
    self.dimen = Geom:new {
        w = self.width or Screen:getWidth(),
        h = self.height or Screen:getHeight(),
    }

    self.border_size = 0
    self.inner_dimen = Geom:new {
        w = self.dimen.w - 2 * self.border_size,
        h = self.dimen.h - 2 * self.border_size,
    }

    -- Create title bar (extracted from Menu:init())
    self.title_bar = TitleBar:new {
        width = self.dimen.w,
        fullscreen = true,
        align = "center",
        with_bottom_line = true,
        bottom_line_color = Blitbuffer.COLOR_DARK_GRAY,
        title = self.title,
        left_icon = "appbar.menu",
        left_icon_tap_callback = function() self:onLeftButtonTap() end,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }

    -- Create pagination controls (extracted from Menu:init())
    local chevron_left = "chevron.left"
    local chevron_right = "chevron.right"
    local chevron_first = "chevron.first"
    local chevron_last = "chevron.last"

    self.page_info_left_chev = Button:new {
        icon = chevron_left,
        callback = function() self:onPrevPage() end,
        bordersize = 0,
        show_parent = self,
    }
    self.page_info_right_chev = Button:new {
        icon = chevron_right,
        callback = function() self:onNextPage() end,
        bordersize = 0,
        show_parent = self,
    }
    self.page_info_first_chev = Button:new {
        icon = chevron_first,
        callback = function() self:onFirstPage() end,
        bordersize = 0,
        show_parent = self,
    }
    self.page_info_last_chev = Button:new {
        icon = chevron_last,
        callback = function() self:onLastPage() end,
        bordersize = 0,
        show_parent = self,
    }

    -- Create tile grid
    self.tile_grid = TileGrid:new {
        tiles = self:getCurrentPageTiles(),
        cols = self.cols,
        show_parent = self,
    }

    -- Build layout structure (similar to Menu's layout)
    self:buildLayout()
    self:updatePageInfo()
end

function TileGridMenu:buildLayout()
    -- Create page info text
    self.page_info_text = TextWidget:new {
        text = string.format("%d / %d", self.page, self:getPageCount()),
        face = Font:getFace("cfont", 14),
    }

    -- Create page info horizontal group
    self.page_info = HorizontalGroup:new {
        self.page_info_first_chev,
        self.page_info_left_chev,
        HorizontalSpan:new { width = Screen:scaleBySize(32) },
        self.page_info_text,
        HorizontalSpan:new { width = Screen:scaleBySize(32) },
        self.page_info_right_chev,
        self.page_info_last_chev,
    }

    -- Layout structure similar to Menu
    local header = self.title_bar
    local body = self.tile_grid
    local footer = BottomContainer:new {
        dimen = self.inner_dimen:copy(),
        self.page_info,
    }

    self.content_group = VerticalGroup:new {
        align = "left",
        header,
        body,
    }

    local content = OverlapGroup:new {
        allow_mirroring = false,
        dimen = self.inner_dimen:copy(),
        self.content_group,
        footer,
    }

    self[1] = FrameContainer:new {
        background = Blitbuffer.COLOR_WHITE,
        bordersize = self.border_size,
        padding = 0,
        margin = 0,
        content
    }

    -- Set up gesture handling
    self.ges_events = {
        Swipe = {
            GestureRange:new {
                ges = "swipe",
                range = self.dimen,
            }
        }
    }
end

function TileGridMenu:getCurrentPageTiles()
    local start_idx = (self.page - 1) * self.items_per_page + 1
    local end_idx = math.min(start_idx + self.items_per_page - 1, #self.tiles)
    local page_tiles = {}

    for i = start_idx, end_idx do
        table.insert(page_tiles, self.tiles[i])
    end

    return page_tiles
end

function TileGridMenu:getPageCount()
    return math.ceil(#self.tiles / self.items_per_page)
end

function TileGridMenu:updatePageInfo()
    self.page_info_text:setText(string.format("%d / %d", self.page, self:getPageCount()))

    -- Show/hide pagination buttons based on page count
    local page_count = self:getPageCount()
    self.page_info_left_chev:show()
    self.page_info_right_chev:show()
    self.page_info_first_chev:show()
    self.page_info_last_chev:show()

    if page_count <= 1 then
        self.page_info_left_chev:hide()
        self.page_info_right_chev:hide()
        self.page_info_first_chev:hide()
        self.page_info_last_chev:hide()
    end
end

function TileGridMenu:updateTiles()
    self.tile_grid.tiles = self:getCurrentPageTiles()
    self.tile_grid:buildGrid()
    self:updatePageInfo()

    UIManager:setDirty(self, "ui", self.dimen)
end

-- Pagination methods
function TileGridMenu:onNextPage()
    if self.page < self:getPageCount() then
        self.page = self.page + 1
        self:updateTiles()
    end
    return true
end

function TileGridMenu:onPrevPage()
    if self.page > 1 then
        self.page = self.page - 1
        self:updateTiles()
    end
    return true
end

function TileGridMenu:onFirstPage()
    self.page = 1
    self:updateTiles()
    return true
end

function TileGridMenu:onLastPage()
    self.page = self:getPageCount()
    self:updateTiles()
    return true
end

function TileGridMenu:onSwipe(arg, ges_ev)
    local direction = BD.flipDirectionIfMirroredUILayout(ges_ev.direction)
    if direction == "west" then
        self:onNextPage()
    elseif direction == "east" then
        self:onPrevPage()
    end
    return true
end

function TileGridMenu:onLeftButtonTap()
    -- Override this method for left button functionality
end

function TileGridMenu:onClose()
    if self.close_callback then
        self.close_callback()
    end
    UIManager:close(self)
    return true
end

function TileGridMenu:updateItems(target_page, target_item_id)
    -- Calculate pagination
    local total_tiles = #self.tiles
    if total_tiles == 0 then return end

    self.perpage = self.items_per_page
    self.page_num = math.ceil(total_tiles / self.perpage)

    -- Handle target page or item
    if target_item_id then
        for i, tile in ipairs(self.tiles) do
            if tile.id == target_item_id then
                target_page = math.floor((i - 1) / self.perpage) + 1
                break
            end
        end
    end

    self.page = target_page or self.page
    if self.page > self.page_num then
        self.page = self.page_num
    elseif self.page < 1 then
        self.page = 1
    end

    -- Calculate which tiles to show
    local start_idx = (self.page - 1) * self.perpage + 1
    local end_idx = math.min(start_idx + self.perpage - 1, total_tiles)

    -- Get tiles for current page
    local current_tiles = {}
    for i = start_idx, end_idx do
        table.insert(current_tiles, self.tiles[i])
    end

    -- IMPORTANT: Clear and rebuild the widget hierarchy
    if self.tile_grid then
        self.tile_grid:free()
    end

    -- Create new tile grid with current page tiles
    self.tile_grid = TileGrid:new {
        tiles = current_tiles,
        cols = self.cols,
        show_parent = self.show_parent,
    }

    -- Replace the tile grid in the content group
    self.content_group[2] = self.tile_grid -- Assuming tile_grid is at index 2

    -- Update pagination controls
    self:updatePagination()

    -- Refresh UI
    UIManager:setDirty(self.show_parent, function()
        return "ui", self.dimen
    end)
end

function TileGridMenu:updatePagination()
    -- Update page info text
    if self.page_num > 1 then
        self.page_info_text:setText(string.format("Page %d of %d", self.page, self.page_num))
    else
        self.page_info_text:setText("")
    end

    -- Show/hide and enable/disable pagination buttons
    self.page_info_left_chev:showHide(self.page_num > 1)
    self.page_info_right_chev:showHide(self.page_num > 1)
    self.page_info_first_chev:showHide(self.page_num > 1)
    self.page_info_last_chev:showHide(self.page_num > 1)

    self.page_info_left_chev:enableDisable(self.page > 1)
    self.page_info_right_chev:enableDisable(self.page < self.page_num)
    self.page_info_first_chev:enableDisable(self.page > 1)
    self.page_info_last_chev:enableDisable(self.page < self.page_num)
end

return TileGridMenu
