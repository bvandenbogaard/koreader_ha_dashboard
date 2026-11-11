--[[
KOReader's IconWidget, but icon names are first looked up in this plugin's
own `icons/` folder (e.g. "mdi/lightbulb" -> icons/mdi/lightbulb.svg).
Anything not found there falls back to KOReader's icons, and then to its
"icon not found" image.
]]

local IconWidget = require("ui/widget/iconwidget")
local lfs = require("libs/libkoreader-lfs")

local PLUGIN_ICONS_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/icons"
local ICON_EXTS = { ".svg", ".png" }

-- icon name -> file path, or false when the plugin doesn't ship it
local plugin_icon_paths = {}

local function findPluginIcon(name)
    if plugin_icon_paths[name] == nil then
        plugin_icon_paths[name] = false
        for _, ext in ipairs(ICON_EXTS) do
            local path = PLUGIN_ICONS_DIR .. "/" .. name .. ext
            if lfs.attributes(path, "mode") == "file" then
                plugin_icon_paths[name] = path
                break
            end
        end
    end
    return plugin_icon_paths[name] or nil
end

local PluginIconWidget = IconWidget:extend {}

function PluginIconWidget:init()
    if not self.image and not self.file and self.icon then
        self.file = findPluginIcon(self.icon)
    end
    IconWidget.init(self)
end

return PluginIconWidget
