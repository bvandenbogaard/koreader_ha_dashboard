local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local InfoMessage = require("ui/widget/infomessage")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local HADashboardDialog = require("ha_dashboard_dialog")
local HASettingsDialog = require("ha_settings_dialog")
local HAClient = require("ha_client")
local UIManager = require("ui/uimanager")
local TileGrid = require("tilegrid")
local IconWidget = require("ui/widget/iconwidget")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

--- Home Assistant Dashboard plugin for Koreader.
--- Provides a dashboard interface to interact with Home Assistant entities and actions.
---@class HADashboard : WidgetContainer
---@field settings_file string "Path to the settings file"
local HADashboard = WidgetContainer:extend {
    name = "ha_dashboard",
    settings_file = DataStorage:getSettingsDir() .. "/ha_dashboard.lua",
    client = nil,
    show_welcome_message = false,
    dashboard_dialog = nil,
}

--- Add the dashboard to the main menu.
---@param menu_items table "Table to add menu items to"
function HADashboard:addToMainMenu(menu_items)
    menu_items.ha_dashboard_test = {
        text = _("Home Assistant Dashboard UI Test"),
        sorting_hint = "main",
        callback = function()
            local tile_grid = TileGrid:new {
                tiles = {
                    {
                        top_text = "File Browser",
                        bottom_text = "Browse files",
                        icon = "appbar.filebrowser",
                        callback = function() print("File Browser tapped") end
                    },
                    {
                        top_text = "Settings",
                        bottom_text = "Configure app",
                        icon = "appbar.settings",
                        callback = function() print("Settings tapped") end
                    },
                    {
                        top_text = "Tools",
                        bottom_text = "Utilities",
                        icon = "appbar.tools",
                        callback = function() print("Tools tapped") end
                    },
                    {
                        top_text = "Search",
                        bottom_text = "Find content",
                        icon = "appbar.search",
                        callback = function() print("Search tapped") end
                    },
                    {
                        top_text = "Navigation",
                        bottom_text = "Navigate docs",
                        icon = "appbar.navigation",
                        callback = function() print("Navigation tapped") end
                    },
                    {
                        top_text = "Typeset",
                        bottom_text = "Text layout",
                        icon = "appbar.typeset",
                        callback = function() print("Typeset tapped") end
                    },
                    {
                        top_text = "Bookmark",
                        bottom_text = "Save position",
                        icon = "bookmark",
                        callback = function() print("Bookmark tapped") end
                    },
                    {
                        top_text = "Info",
                        bottom_text = "Information",
                        icon = "notice-info",
                        callback = function() print("Info tapped") end
                    },
                },
                cols = 2,
            }

            UIManager:show(tile_grid)
        end,
    }
    menu_items.ha_dashboard = {
        text = _("Home Assistant Dashboard"),
        sorting_hint = "main",
        callback = function()
            self:open(false)
        end,
    }
    menu_items.ha_dashboard_settings = {
        text = _("Home Assistant Dashboard settings"),
        sorting_hint = "main",
        callback = function()
            self:open(true)
        end,
    }
end

--- Initialize the HADashboard plugin.
function HADashboard:init()
    self:loadSettings()
    self.ui.menu:registerToMainMenu(self)

    self.client = HAClient:new {
        base_url = self.settings.data.base_url,
        token = self.settings.data.token,
    }

    logger.dbg("HADashboard: initialized")
end

--- Clean up the dashboard resources.
function HADashboard:cleanup()
    self.client = nil

    logger.dbg("HADashboard: cleaned up")
end

--- Load the settings from the settings file.
function HADashboard:loadSettings()
    logger.dbg("HADashboard: Looking for settings file at " .. self.settings_file)

    self.settings = LuaSettings:open(self.settings_file)
    if next(self.settings.data) == nil then
        logger.dbg("HADashboard: No settings file found, using default settings")
        self.updated = true
        -- Copy so we never mutate the cached module table.
        self.settings.data = util.tableDeepCopy(require("ha_dashboard_defaults"))
        self.show_welcome_message = true
    else
        logger.dbg("HADashboard: Settings file found, using existing settings")
    end

    -- A hand-written config file may omit keys; make sure the ones we rely on exist.
    self.settings.data.entities = self.settings.data.entities or {}

    logger.dbg("HADashboard: Using Home Assistant base url " .. tostring(self.settings.data.base_url))
end

--- Flush the settings to the file if they have been updated.
function HADashboard:onFlushSettings()
    if self.updated then
        self.settings:flush()
        self.updated = nil
        logger.info("HADashboard: Settings flushed")
    end
end

--- Persist the current settings and rebuild the client so new URL/token take effect.
function HADashboard:applySettings()
    self.updated = true
    self:onFlushSettings()

    self.client = HAClient:new {
        base_url = self.settings.data.base_url,
        token = self.settings.data.token,
    }

    logger.info("HADashboard: Settings updated")
end

function HADashboard:onNetworkConnected()
    if self.dashboard_dialog then
        self.dashboard_dialog:onNetworkConnected()
    end
end

function HADashboard:onNetworkDisconnected()
    if self.dashboard_dialog then
        self.dashboard_dialog:onNetworkDisconnected()
    end
end

--- Open the Home Assistant Dashboard.
--- @param settings boolean "If true, open the settings dialog instead of the dashboard"
function HADashboard:open(settings)
    logger.dbg("HADashboard: opened")

    local function onSettingsUpdated(base_url, token, settings_are_valid)
        self.settings.data.base_url = base_url
        self.settings.data.settings_are_valid = settings_are_valid
        self.settings.data.token = token
        self:applySettings()
    end

    local function onActionAdded(entity_id, domain, service, data)
        local entities = self.settings.data.entities
        local new_entry = {
            id = entity_id,
            action = {
                domain = domain,
                service = service,
                data = data,
            }
        }

        -- Replace the existing entry when editing, otherwise append a new one.
        local replaced = false
        for i, entry in ipairs(entities) do
            if entry.id == entity_id then
                entities[i] = new_entry
                replaced = true
                break
            end
        end
        if not replaced then
            table.insert(entities, new_entry)
        end

        self.updated = true
        self:onFlushSettings()

        logger.info("HADashboard: Action " .. (replaced and "updated" or "added") .. " for entity_id: " .. entity_id)
    end

    local function openSettings()
        HASettingsDialog:new(self,
            onSettingsUpdated)
    end

    if self.show_welcome_message or not self.settings.data.settings_are_valid then
        local welcome_text

        if self.show_welcome_message then
            welcome_text = _("Welcome to the Home Assistant Dashboard!\n"
                .. "Please set your Home Assistant URL and token in the settings dialog.")
            self.show_welcome_message = false
        elseif not self.settings.data.settings_are_valid then
            welcome_text = _("Welcome to the Home Assistant Dashboard!\n"
                .. "Please confirm your Home Assistant URL and token in the settings dialog.")
        end

        local welcome_msg = InfoMessage:new {
            text = welcome_text,
            dismiss_callback = openSettings
        }
        UIManager:show(welcome_msg)
    elseif settings then
        openSettings()
    else
        self.dashboard_dialog = HADashboardDialog:new(self, onActionAdded)
    end
end

return HADashboard
