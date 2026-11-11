local InfoMessage = require("ui/widget/infomessage")
local TileGridMenu = require("tilemenu")
local CenterContainer = require("ui/widget/container/centercontainer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local HAActionDialog = require("ha_action_dialog")
local HAEntitySelectionDialog = require("ha_entity_selection_dialog")
local HAUtil = require("ha_util")
local _ = require("gettext")
local T = require("ffi/util").template
local logger = require("logger")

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

    self.dialog = TileGridMenu:new {
        title = _("Home Assistant dashboard"),
        show_parent = self.menu_container,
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

    self.dialog:setTiles(self:_buildEntityItems(entity_states))
end

--- The saved settings of a dashboard entity, if any.
---@private
---@param entity_id string
---@return table|nil "{ id = ..., action = { domain, service, data } }"
function HADashboardDialog:_findEntitySettings(entity_id)
    for _, entry in ipairs(self.main.settings.data.entities or {}) do
        if entry.id == entity_id then
            return entry
        end
    end
end

--- Call a tile's saved service and show the states Home Assistant sends back.
---@private
---@param action table "{ domain, service, data }"
---@param entity_states table "Entity states indexed by entity ID; updated in place"
function HADashboardDialog:_runAction(action, entity_states)
    coroutine.wrap(function()
        local changed = self.main.client:callService(action.domain, action.service, action.data)
        if type(changed) == "table" then
            for _, state in ipairs(changed) do
                if state.entity_id then
                    entity_states[state.entity_id] = state
                end
            end
        end
        self:_updateStates(entity_states)
    end)()
end

--- Open the action dialog to change which service a tile calls.
---@private
---@param entity_id string
---@param action table "Saved action, may be empty"
function HADashboardDialog:_editAction(entity_id, action)
    local domain = action.domain or HAUtil.domainOf(entity_id)
    local services, err = self.main.client:getServiceNames(domain)
    if not services then
        logger.err("HADashboard: failed to get services:", err)
    end
    HAActionDialog:new({
        entity_id = entity_id,
        domain = domain,
        service = action.service,
        data = action.data,
    }, services, self.onActionAddedCallback)
end

--- Build the tiles for the dashboard, sorted by name.
---@private
---@param entity_states table "Entity states indexed by entity ID"
---@return table "List of tiles for TileGridMenu"
function HADashboardDialog:_buildEntityItems(entity_states)
    local tiles = {}

    for _, entity in pairs(entity_states) do
        local entity_settings = self:_findEntitySettings(entity.entity_id)
        local action = entity_settings and entity_settings.action or {}

        table.insert(tiles, {
            icon = HAUtil.entityIcon(entity, action.domain),
            top_text = HAUtil.entityName(entity),
            bottom_text = HAUtil.formatState(entity),
            callback = function()
                if action.domain and action.service then
                    self:_runAction(action, entity_states)
                end
            end,
            hold_callback = function()
                self:_editAction(entity.entity_id, action)
            end,
        })
    end

    return HAUtil.sortItemsByText(tiles, "top_text")
end

return HADashboardDialog
