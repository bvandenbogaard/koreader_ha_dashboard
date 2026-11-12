--[[
KOReader's IconWidget, but icon names are first looked up among the plugin's
icons: the ones fetched from Home Assistant into KOReader's cache, and any custom
ones in the plugin's icons/ folder (see ha_icons.lua), e.g. "mdi:lightbulb".
Anything not found there falls back to KOReader's icons, and then to its
"icon not found" image.
]]

local HAIcons = require("ha_icons")
local IconWidget = require("ui/widget/iconwidget")

-- Only for looking up files; fetching is done by the dashboard's own HAIcons.
local icons = HAIcons:new {}

-- icon name -> file path; misses aren't remembered, as icons can be fetched later
local icon_paths = {}

local PluginIconWidget = IconWidget:extend {}

--- Find the icon's file among the plugin's icons, then set up as KOReader's IconWidget.
function PluginIconWidget:init()
    if not self.image and not self.file and self.icon then
        icon_paths[self.icon] = icon_paths[self.icon] or icons:path(self.icon)
        self.file = icon_paths[self.icon]
    end
    IconWidget.init(self)
end

return PluginIconWidget
