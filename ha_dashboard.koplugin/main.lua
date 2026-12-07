--[[
Home Assistant Dashboard plugin for KOReader: shows a dashboard made in Home
Assistant as tiles with their state, which run the card's tap action when tapped.

This is the plugin's entry point. It adds the menu entries, owns the settings
(ha_dashboard.lua in KOReader's settings folder) and the Home Assistant client,
and passes KOReader's network and sleep events on to the open dashboard.
]]

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local InfoMessage = require("ui/widget/infomessage")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local HADashboardDialog = require("ha_dashboard_dialog")
local HASettingsDialog = require("ha_settings_dialog")
local HAClient = require("ha_client")
local HAIcons = require("ha_icons")
local HAStates = require("ha_states")
local HACalendar = require("ha_calendar")
local HAHistory = require("ha_history")
local HAImages = require("ha_images")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local _ = require("ha_gettext")

-- The settings on first start, before a settings file exists.
local DEFAULT_SETTINGS = {
    base_url = "",               -- Home Assistant's URL, e.g. http://homeassistant.local:8123
    token = "",                  -- long-lived access token
    settings_are_valid = false,  -- whether base_url and token passed the connection test
    -- Not set by default:
    --   dashboard        url_path of the Home Assistant dashboard shown; nil for the default one
    --   view             path (or position) of its view shown; nil for the first one
    --   dashboard_cache  that view as last loaded, to show without the network (see HADashboardDialog)
}

---@class HADashboard : WidgetContainer
---@field settings_file string "Path to the settings file"
---@field settings table "LuaSettings; its data holds base_url, token, settings_are_valid, dashboard, view and dashboard_cache"
---@field updated boolean|nil "The settings changed and still need saving"
---@field client HAClient "Client for the configured Home Assistant"
---@field icons HAIcons "Tile icons, fetched from that Home Assistant"
---@field states HAStates "How that Home Assistant shows states: its translations and display precision"
---@field history HAHistory "Sensor history for the graphs"
---@field calendars HACalendar "Events for the calendar cards"
---@field images HAImages "Pictures for the picture cards"
---@field user_id string|nil "The Home Assistant user of the token, once asked for"
---@field dashboard_dialog HADashboardDialog|nil "The open dashboard, if any"
---@field show_welcome_message boolean "There was no settings file: welcome the user first"
local HADashboard = WidgetContainer:extend {
    name = "ha_dashboard",
    settings_file = DataStorage:getSettingsDir() .. "/ha_dashboard.lua",
    show_welcome_message = false,
}

--- Set up the plugin when KOReader loads it.
function HADashboard:init()
    self:loadSettings()
    self:_connect()
    self.ui.menu:registerToMainMenu(self)
    logger.dbg("HADashboard: initialized")
end

--- Add the dashboard and its settings to KOReader's main menu.
---@param menu_items table "KOReader's menu items, to add ours to"
function HADashboard:addToMainMenu(menu_items)
    menu_items.ha_dashboard = {
        text = _("Home Assistant Dashboard"),
        sorting_hint = "main",
        callback = function() self:openDashboard() end,
    }
    menu_items.ha_dashboard_settings = {
        text = _("Home Assistant Dashboard settings"),
        sorting_hint = "main",
        callback = function() self:openSettings() end,
    }
end

--- Create the client and the icon store for the configured Home Assistant.
---@private
function HADashboard:_connect()
    self.client = HAClient:new {
        base_url = self.settings.data.base_url,
        token = self.settings.data.token,
    }
    self.icons = HAIcons:new { client = self.client }
    self.states = HAStates:new { client = self.client }
    self.history = HAHistory:new { client = self.client }
    self.calendars = HACalendar:new { client = self.client }
    self.images = HAImages:new { client = self.client }
    self.user_id = nil -- asked for when a dashboard has cards only some users see
end

--- Load the settings file, or the defaults when there is none yet. Settings
--- missing from the file get their default.
function HADashboard:loadSettings()
    logger.dbg("HADashboard: Looking for settings file at " .. self.settings_file)

    self.settings = LuaSettings:open(self.settings_file)
    if next(self.settings.data) == nil then
        logger.dbg("HADashboard: No settings file found, using default settings")
        self.updated = true
        -- A copy, so the defaults themselves never change.
        self.settings.data = util.tableDeepCopy(DEFAULT_SETTINGS)
        self.show_welcome_message = true
    end
    -- A settings file written by hand may hold only the URL and token; the
    -- defaults fill in the rest.
    for key, value in pairs(DEFAULT_SETTINGS) do
        if self.settings.data[key] == nil then
            self.settings.data[key] = util.tableDeepCopy({ value })[1]
        end
    end
    -- Tiles made on the reader by earlier versions (`tiles`) are left in the file
    -- but not used: the dashboard comes from Home Assistant now.
end

--- Write the settings to their file if they changed. KOReader also calls this
--- when it saves its own settings, e.g. before sleeping or quitting.
function HADashboard:onFlushSettings()
    if self.updated then
        self.settings:flush()
        self.updated = nil
        logger.dbg("HADashboard: Settings flushed")
    end
end

--- Mark the settings as changed and write them now.
---@private
function HADashboard:_save()
    self.updated = true
    self:onFlushSettings()
end

--- Store new connection settings and reconnect with them.
---@param base_url string "Home Assistant's URL"
---@param token string "Long-lived access token"
---@param settings_are_valid boolean "Whether they passed the connection test"
function HADashboard:saveConnection(base_url, token, settings_are_valid)
    if base_url ~= self.settings.data.base_url then
        -- Another Home Assistant has other dashboards.
        self.settings.data.dashboard = nil
        self.settings.data.view = nil
        self.settings.data.dashboard_cache = nil
    end
    self.settings.data.base_url = base_url
    self.settings.data.token = token
    self.settings.data.settings_are_valid = settings_are_valid
    self:_save()
    self:_connect()
    logger.info("HADashboard: Settings updated")
end

--- Show another Home Assistant dashboard or view, and load it on the open dashboard.
---@param url_path string|nil "The dashboard's url_path; nil for the default one"
---@param view string|number|nil "The view's path or position; nil for the first one"
function HADashboard:chooseView(url_path, view)
    self.settings.data.dashboard = url_path
    self.settings.data.view = view
    self.settings.data.dashboard_cache = nil
    self:_save()
    logger.info("HADashboard: Showing dashboard", url_path or "(default)", "view", view or "(first)")
    if self.dashboard_dialog then
        self.dashboard_dialog:refresh()
    end
end

--- Which calendars the Calendar page leaves out, as chosen with its picker.
---@param hidden table "Set of calendar entity IDs"
function HADashboard:saveHiddenCalendars(hidden)
    self.settings.data.hidden_calendars = hidden
    self:_save()
end

--- Keep the view as last loaded, to show it while Home Assistant can't be reached.
---@param definition table "See HADashboardDialog"
function HADashboard:saveDashboardCache(definition)
    self.settings.data.dashboard_cache = definition
    self:_save()
end

--- KOReader event: the network is back. The dashboard refreshes and resumes polling.
function HADashboard:onNetworkConnected()
    if self.dashboard_dialog then
        self.dashboard_dialog:onNetworkConnected()
    end
end

--- KOReader event: the network went down. The dashboard pauses polling.
function HADashboard:onNetworkDisconnected()
    if self.dashboard_dialog then
        self.dashboard_dialog:onNetworkDisconnected()
    end
end

--- KOReader event: the device is going to sleep. The dashboard pauses polling.
function HADashboard:onSuspend()
    if self.dashboard_dialog then
        self.dashboard_dialog:onSuspend()
    end
end

--- KOReader event: the device woke up. The dashboard refreshes once online.
function HADashboard:onResume()
    if self.dashboard_dialog then
        self.dashboard_dialog:onResume()
    end
end

--- Welcome the user and open the settings when the plugin isn't set up yet: on
--- the first start, or while the saved settings haven't passed the connection test.
---@private
---@return boolean "True when the welcome is shown, so nothing else should open"
function HADashboard:_welcomeIfNotSetUp()
    local text
    if self.show_welcome_message then
        self.show_welcome_message = false
        text = _("Welcome to the Home Assistant Dashboard!\nPlease set your Home Assistant URL and token in the settings dialog.")
    elseif not self.settings.data.settings_are_valid then
        text = _("Welcome to the Home Assistant Dashboard!\nPlease confirm your Home Assistant URL and token in the settings dialog.")
    else
        return false
    end
    UIManager:show(InfoMessage:new {
        text = text,
        dismiss_callback = function() self:_showSettingsDialog() end,
    })
    return true
end

--- Show the settings dialog; saving it stores and uses the new settings.
---@private
function HADashboard:_showSettingsDialog()
    HASettingsDialog:new(self, function(base_url, token, settings_are_valid)
        self:saveConnection(base_url, token, settings_are_valid)
    end)
end

--- Open the dashboard (or the welcome and settings first, when not set up yet).
function HADashboard:openDashboard()
    if self:_welcomeIfNotSetUp() then
        return
    end
    self.dashboard_dialog = HADashboardDialog:new(self)
end

--- Open the settings (after the welcome, when not set up yet).
function HADashboard:openSettings()
    if self:_welcomeIfNotSetUp() then
        return
    end
    self:_showSettingsDialog()
end

return HADashboard
