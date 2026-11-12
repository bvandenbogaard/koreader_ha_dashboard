-- The plugin's name, description and version, as KOReader's plugin list shows them.

-- KOReader may read this file before the plugin folder is on the module path,
-- so load the plugin's translations by file path (falling back to KOReader's own).
local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")
local ok, _ = pcall(dofile, (plugin_dir or ".") .. "/ha_gettext.lua")
if not ok then
    _ = require("gettext")
end
return {
    name = "ha_dashboard",
    fullname = _("Home Assistant Dashboard"),
    description = _("A plugin for KOReader that allows you to control devices connected to Home Assistant."),
    version = "0.1.0",
}
