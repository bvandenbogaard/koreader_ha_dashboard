-- Required imports
local Blitbuffer = require("ffi/blitbuffer")
local VerticalSpan = require("ui/widget/verticalspan")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local Size = require("ui/size")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = Device.screen
local VerticalGroup = require("ui/widget/verticalgroup")
local IconTextButton = require("icontextbutton")
local LeftContainer = require("ui/widget/container/leftcontainer")

local TileGrid = InputContainer:extend {
    title = "My Tile Grid",
    tiles = {},
    cols = 2,
}

function TileGrid:init()
    self.dimen = Geom:new {
        w = Screen:getWidth(),
        h = Screen:getHeight(),
    }

    self:buildGrid()
end

-- KOReader native button sizing calculation
function TileGrid:calculateOptimalButtonSize(available_width, num_buttons, spacing)
    -- Minimum touch target size (ButtonTable pattern)
    local min_width = Screen:scaleBySize(100)
    local total_spacing = spacing * (num_buttons - 1)
    local calculated_width = math.floor((available_width - total_spacing) / num_buttons)

    return math.max(min_width, calculated_width)
end

function TileGrid:buildGrid()
    local vertical_group = VerticalGroup:new {}
    local current_row = HorizontalGroup:new {}

    -- Calculate dimensions with margins handled by FrameContainer
    local grid_margin = Size.padding.default
    local grid_spacing = Size.padding.small
    local available_width = self.dimen.w - 2 * grid_margin

    -- Use KOReader native calculation for button width
    local button_width = self:calculateOptimalButtonSize(available_width, self.cols, grid_spacing)

    for i, tile in ipairs(self.tiles) do
        local button = IconTextButton:new {
            top_text = tile.top_text,
            bottom_text = tile.bottom_text,
            icon = tile.icon,
            callback = tile.callback,
            width = button_width,
            show_parent = self,
        }

        table.insert(current_row, button)

        if i % self.cols == 0 then
            -- Wrap row in LeftContainer for left alignment
            local row_container = LeftContainer:new {
                dimen = Geom:new {
                    w = current_row:getSize().w + 2,--self.dimen.w - 2 * grid_margin,
                    h = current_row:getSize().h
                },
                current_row
            }
            table.insert(vertical_group, row_container)
            table.insert(vertical_group, VerticalSpan:new { width = grid_spacing })
            current_row = HorizontalGroup:new {}
        end
    end

    -- Add any remaining tiles
    if #current_row > 0 then
        -- Wrap final row in LeftContainer for left alignment
        local row_container = LeftContainer:new {
            dimen = Geom:new {
                w = self.dimen.w - 2 * grid_margin,
                h = current_row:getSize().h
            },
            current_row
        }
        table.insert(vertical_group, row_container)
    end

    self[1] = FrameContainer:new {
        width = self.dimen.w,
        height = self.dimen.h,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0, -- Remove the border
        padding = grid_margin,
        vertical_group,
    }
end

-- Return the TileGrid class for module loading
return TileGrid
