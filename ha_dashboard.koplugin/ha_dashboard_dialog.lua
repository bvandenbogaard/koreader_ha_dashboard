local InfoMessage = require("ui/widget/infomessage")
---local Menu = require("ui/widget/menu")
local Menu = require("tilemenu")
local CenterContainer = require("ui/widget/container/centercontainer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local HAActionDialog = require("ha_action_dialog")
local HAEntitySelectionDialog = require("ha_entity_selection_dialog")
local HAUtil = require("ha_util")
local _ = require("gettext")
local T = require("ffi/util").template
local logger = require("logger")
local domain_icons = require("domain_icons")

local HADashboardDialog = {}
HADashboardDialog.__index = HADashboardDialog

---@class HADashboardDialog
---@field main HADashboard "Reference to the main HADashboard instance"
---@field dialog any "Dialog instance"
---@field onActionAddedCallback fun() "Callback function when an action is added"
---@field pollerFunctionObject function|nil "Scheduled refresh function, kept so it can be unscheduled"
---@field pollerInterval number "Seconds between state refreshes"
---@field networkWarning any "Popup shown while the network is disconnected"
---@field errorMessage any "Popup shown when Home Assistant can't be reached"

--- Constructor for HADashboardDialog.
---@param main HADashboard "Reference to the main HADashboard instance"
---@param onActionAddedCallback function "Callback function when an action is added"
---@return HADashboardDialog
function HADashboardDialog:new(main, onActionAddedCallback)
    local obj = {
        main = main,
        dialog = nil,
        pollerFunctionObject = nil,
        pollerInterval = 30, -- Poll every 30 seconds
        onActionAddedCallback = onActionAddedCallback,
        networkWarning = nil,
        errorMessage = nil,
    }
    setmetatable(obj, self)
    obj:createDialog()
    return obj
end

--- Close the network warning popup, if shown.
---@private
function HADashboardDialog:_closeNetworkWarning()
    if self.networkWarning then
        UIManager:close(self.networkWarning)
        self.networkWarning = nil
    end
end

--- Close the "offline" error popup, if shown.
---@private
function HADashboardDialog:_closeErrorMessage()
    if self.errorMessage then
        UIManager:close(self.errorMessage)
        self.errorMessage = nil
    end
end

function HADashboardDialog:onNetworkConnected()
    self:_closeNetworkWarning()
end

function HADashboardDialog:onNetworkDisconnected()
    self:_closeNetworkWarning()

    self.networkWarning = InfoMessage:new {
        text = _("HA Dashboard offline: network disconnected, please check your connection."),
        icon = "notice-warning"
    }
    UIManager:show(self.networkWarning)
end

--- Create and show the dashboard menu and start polling entity states.
function HADashboardDialog:createDialog()
    self.menu_container = CenterContainer:new {
        dimen = Screen:getSize(),
    }

    self.dialog = Menu:new {
        title = _("Home Assistant dashboard"),
        item_table = {},
        show_parent = self.menu_container,
        is_borderless = true,
        title_bar_left_icon = "plus",
        onLeftButtonTap = function()
            HAEntitySelectionDialog:new(self.main, self.onActionAddedCallback)
        end,
        close_callback = function()
            if self.pollerFunctionObject then
                UIManager:unschedule(self.pollerFunctionObject)
            end
            self:_closeNetworkWarning()
            self:_closeErrorMessage()
            UIManager:close(self.menu_container)
            -- Stop receiving network events once the dashboard is gone.
            if self.main.dashboard_dialog == self then
                self.main.dashboard_dialog = nil
            end
        end,
    }

    self.menu_container[1] = self.dialog

    UIManager:show(self.menu_container)

    local loading_msg = InfoMessage:new {
        text = _("Loading Home Assistant data..."),
    }
    UIManager:show(loading_msg)

    self.pollerFunctionObject = function()
        self:_refreshStates()
        UIManager:close(loading_msg)
    end

    UIManager:scheduleIn(0, self.pollerFunctionObject)
end

--- Load entity states asynchronously and updates the UI.
--- @private
function HADashboardDialog:_refreshStates()
    local all_states, err = self.main.client:getAllStates()

    -- Replace any previous error popup instead of stacking a new one every poll.
    self:_closeErrorMessage()

    if all_states == nil then
        self.errorMessage = InfoMessage:new {
            text = T(_("HA Dashboard offline: %1"), err or _("unknown error")),
            timeout = self.pollerInterval,
            icon = "notice-warning",
            dismiss_callback = function()
                self.errorMessage = nil
            end,
        }
        UIManager:show(self.errorMessage)
    else
        local filtered = self:_filterStates(all_states)
        self:_updateStates(filtered)
    end

    self.pollerFunctionObject = function()
        self:_refreshStates()
    end

    UIManager:scheduleIn(self.pollerInterval, self.pollerFunctionObject)
end

--- Keep only the states of entities the user added to the dashboard.
---@private
---@param all_states table "All entity states indexed by entity ID"
---@return table "Entity states indexed by entity ID"
function HADashboardDialog:_filterStates(all_states)
    local filtered = {}
    for _, entity in ipairs(self.main.settings.data.entities or {}) do
        if all_states[entity.id] then
            filtered[entity.id] = all_states[entity.id]
        end
    end
    return filtered
end

--- Rebuild the menu items from the given states and redraw.
---@private
---@param entity_states table "Entity states indexed by entity ID"
function HADashboardDialog:_updateStates(entity_states)
    if not self.dialog then
        return
    end

    local item_table = self:_buildEntityItems(entity_states)

    self.dialog.tiles = item_table
    self.dialog:updateItems()
    UIManager:setDirty(self.dialog, "ui")
end

--- Build the items for the entity dialog.
---@private
---@param entity_states table "Table containing entity states"
---@return table "Table of items for the entity dialog"
function HADashboardDialog:_buildEntityItems(entity_states)
    local item_table = {}

    local function findById(t, id)
        for _, v in ipairs(t) do
            if v.id == id then
                return v
            end
        end
        return nil
    end

    for _, entity in pairs(entity_states) do
        local state = entity.state or "unknown"
        local unit = entity.attributes and entity.attributes.unit_of_measurement or ""
        local sep = (unit ~= "" and state ~= "unknown" and state ~= "unavailable") and " " or ""

        if sep ~= "" and unit ~= "" then
            state = _(state)
        end

        local icon = "appbar.settings"
        local entity_settings = findById(self.main.settings.data.entities, entity.entity_id)
        
        if entity.attributes and entity.attributes.icon then
            icon = entity.attributes.icon:gsub("mdi:", "mdi/")
        elseif entity_settings and entity_settings.action and entity_settings.action.domain and domain_icons[entity_settings.action.domain] then
            icon = domain_icons[entity_settings.action.domain]:gsub("mdi:", "mdi/")
        end

        table.insert(item_table, {
            icon = icon,
            top_text = entity.attributes and entity.attributes.friendly_name or entity.entity_id,
            bottom_text = string.format("%s%s%s", state, sep, unit),
            callback = function()
                coroutine.wrap(function()
                    if entity_settings and entity_settings.action and entity_settings.action.domain and entity_settings.action.service then
                        local service_response = self.main.client:callService(
                            entity_settings.action.domain,
                            entity_settings.action.service,
                            entity_settings.action.data
                        )

                        if type(service_response) == "table" then
                            for _, resp in ipairs(service_response) do
                                if resp.entity_id then
                                    entity_states[resp.entity_id] = resp
                                end
                            end
                        end

                        self:_updateStates(entity_states)
                    end
                end)()
            end,
            hold_callback = function()
                local action = entity_settings and entity_settings.action or {}
                local domain = action.domain or entity.entity_id:match("^([^.]+)%.")
                local services, err = self.main.client:getServiceNames(domain)
                if not services then
                    logger.err("Failed to get services: " .. tostring(err))
                end
                HAActionDialog:new({
                    entity_id = entity.entity_id,
                    domain = domain,
                    service = action.service,
                    data = action.data,
                }, services, self.onActionAddedCallback)
            end,
        })
    end

    return HAUtil.sortItemsByText(item_table, "top_text")
end

return HADashboardDialog
