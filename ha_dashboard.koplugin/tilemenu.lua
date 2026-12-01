--[[
Full-screen menu that shows tiles in a paged grid, styled after KOReader's Menu:
a title bar on top, the tile grid below it and page controls at the bottom.

Tiles are tables with `icon`, `top_text`, `bottom_text`, `callback`,
`hold_callback`, and optionally `span` (width in columns of 12) and `vertical`;
between them can be title rows { heading = text } and section starts
{ section = true } (see TileLayout). Pages are cut to fit the screen's height.
Set `tiles` (or call setTiles) and `updateItems()` to redraw.
]]

local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local Button = require("ui/widget/button")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local TileGrid = require("tilegrid")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local _ = require("ha_gettext")
local T = require("ffi/util").template

---@class TileGridMenu
local TileGridMenu = InputContainer:extend {
    title = "",
    tiles = nil,               -- list of tiles, see the header comment
    page = 1,
    width = nil,               -- defaults to the screen size
    height = nil,
    title_bar_left_icon = nil, -- e.g. "appbar.menu"; tapping it calls onLeftButtonTap
    close_callback = nil,
    show_parent = nil,
}

--- Build the title bar, the grid and the page controls, and show the first page.
function TileGridMenu:init()
    self.tiles = self.tiles or {}
    self.show_parent = self.show_parent or self
    self.dimen = Geom:new {
        x = 0,
        y = 0,
        w = self.width or Screen:getWidth(),
        h = self.height or Screen:getHeight(),
    }

    self.title_bar = TitleBar:new {
        width = self.dimen.w,
        fullscreen = true,
        align = "center",
        with_bottom_line = true,
        bottom_line_color = Blitbuffer.COLOR_DARK_GRAY,
        title = self.title,
        left_icon = self.title_bar_left_icon,
        left_icon_tap_callback = function() self:onLeftButtonTap() end,
        close_callback = function() self:onClose() end,
        show_parent = self.show_parent,
    }

    local function chevron(icon, handler)
        return Button:new {
            icon = icon,
            callback = function() handler(self) end,
            bordersize = 0,
            show_parent = self.show_parent,
        }
    end
    self.page_info_first_chev = chevron("chevron.first", self.onFirstPage)
    self.page_info_left_chev = chevron("chevron.left", self.onPrevPage)
    self.page_info_right_chev = chevron("chevron.right", self.onNextPage)
    self.page_info_last_chev = chevron("chevron.last", self.onLastPage)

    self.page_info_text = TextWidget:new {
        text = "",
        face = Font:getFace("cfont", 14),
    }

    self.page_info = HorizontalGroup:new {
        self.page_info_first_chev,
        self.page_info_left_chev,
        HorizontalSpan:new { width = Screen:scaleBySize(32) },
        self.page_info_text,
        HorizontalSpan:new { width = Screen:scaleBySize(32) },
        self.page_info_right_chev,
        self.page_info_last_chev,
    }

    self.tile_grid = TileGrid:new {
        width = self.dimen.w,
        show_parent = self.show_parent,
    }
    -- Pages fill the space between the title bar and the page controls.
    self.grid_height = self.dimen.h - self.title_bar:getHeight() - self.page_info:getSize().h
    self.pages = nil -- cut by updateItems

    self.content_group = VerticalGroup:new {
        align = "left",
        self.title_bar,
        self.tile_grid,
    }

    self[1] = FrameContainer:new {
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        margin = 0,
        OverlapGroup:new {
            allow_mirroring = false,
            dimen = self.dimen:copy(),
            self.content_group,
            BottomContainer:new {
                dimen = self.dimen:copy(),
                self.page_info,
            },
        },
    }

    self.ges_events = {
        Swipe = {
            GestureRange:new {
                ges = "swipe",
                range = self.dimen,
            },
        },
    }

    self:updateItems()
end

--- Number of pages; an empty menu still has one (empty) page.
---@return number
function TileGridMenu:getPageCount()
    return self.pages and #self.pages or 1
end

--- Replace the tiles and redraw, staying on the current page where possible.
---@param tiles table
function TileGridMenu:setTiles(tiles)
    self.tiles = tiles or {}
    self.pages = nil -- cut again
    self:updateItems()
end

--- Change the text in the title bar.
---@param title string
function TileGridMenu:setTitle(title)
    if title ~= self.title then
        self.title = title
        self.title_bar:setTitle(title)
    end
end

--- Redraw the tiles of the given page (default: the current one).
---@param target_page number|nil
function TileGridMenu:updateItems(target_page)
    if not self.pages then
        self.pages = self.tile_grid:paginate(self.tiles, self.grid_height)
    end
    self.page_num = self:getPageCount()
    self.page = math.min(math.max(target_page or self.page, 1), self.page_num)

    self.tile_grid:setRows(self.pages[self.page])
    -- The grid's height changed; VerticalGroup caches its layout.
    self.content_group:resetLayout()

    self:updatePagination()
    -- "partial", like a page turn in the reader: KOReader turns every Nth one into
    -- a flashing refresh ("Full refresh rate"). With "ui" it never would, and on
    -- e-ink the ghosting of repeated redraws slowly turns the dashboard gray.
    -- Pictures look best dithered (on devices that can): ask for that while one shows.
    local dithered = false
    for _, row in ipairs(self.pages[self.page] or {}) do
        for _, tile in ipairs(row.tiles or {}) do
            dithered = dithered or tile.picture ~= nil or (tile.media and tile.media.artwork) ~= nil
        end
    end
    if self.show_parent then
        self.show_parent.dithered = dithered or nil
    end
    UIManager:setDirty(self.show_parent, function()
        return "partial", self.dimen, dithered
    end)
end

--- Update the page text and which page buttons are shown and enabled.
function TileGridMenu:updatePagination()
    local paged = self.page_num > 1
    self.page_info_text:setText(paged and T(_("Page %1 of %2"), self.page, self.page_num) or "")
    -- The text's width changed; HorizontalGroup caches its layout.
    self.page_info:resetLayout()

    for _, chev in ipairs({ self.page_info_first_chev, self.page_info_left_chev }) do
        chev:showHide(paged)
        chev:enableDisable(self.page > 1)
    end
    for _, chev in ipairs({ self.page_info_right_chev, self.page_info_last_chev }) do
        chev:showHide(paged)
        chev:enableDisable(self.page < self.page_num)
    end
end

--- Go to a page if it exists and isn't the current one.
---@param page number
function TileGridMenu:goToPage(page)
    if page ~= self.page and page >= 1 and page <= self:getPageCount() then
        self:updateItems(page)
    end
    return true
end

--- Page button or key: show the next page.
function TileGridMenu:onNextPage() return self:goToPage(self.page + 1) end

--- Page button or key: show the previous page.
function TileGridMenu:onPrevPage() return self:goToPage(self.page - 1) end

--- Page button: show the first page.
function TileGridMenu:onFirstPage() return self:goToPage(1) end

--- Page button: show the last page.
function TileGridMenu:onLastPage() return self:goToPage(self:getPageCount()) end

--- Gesture: swipe left for the next page, right for the previous one
--- (mirrored for right-to-left languages).
---@return boolean|nil "true when the swipe turned the page"
function TileGridMenu:onSwipe(_arg, ges_ev)
    local direction = BD.flipDirectionIfMirroredUILayout(ges_ev.direction)
    if direction == "west" then
        return self:onNextPage()
    elseif direction == "east" then
        return self:onPrevPage()
    end
end

--- Called when the title bar's left icon is tapped; pass your own on creation.
function TileGridMenu:onLeftButtonTap() end

--- Close the menu (title bar ✕), calling close_callback first if given.
---@return boolean "true: the close is handled"
function TileGridMenu:onClose()
    if self.close_callback then
        self.close_callback()
    end
    UIManager:close(self)
    return true
end

return TileGridMenu
