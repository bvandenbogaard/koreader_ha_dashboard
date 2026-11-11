local InfoMessage = require("ui/widget/infomessage")
local Menu = require("ui/widget/menu")
local CenterContainer = require("ui/widget/container/centercontainer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local HAActionDialog = require("ha_action_dialog")
local HAUtil = require("ha_util")
local _ = require("gettext")
local T = require("ffi/util").template
local logger = require("logger")

local HAEntitySelectionDialog = {}
HAEntitySelectionDialog.__index = HAEntitySelectionDialog

---@class HAEntitySelectionDialog
---@field main HADashboard "Reference to the main HADashboard instance"
---@field dialog any "Dialog instance"
---@field onActionAddedCallback fun() "Callback function when an action is added"

--- Constructor for HAEntitySelectionDialog.
---@param main HADashboard "Reference to the main HADashboard instance"
---@param onActionAddedCallback function "Callback function when an action is added"
---@return HAEntitySelectionDialog
function HAEntitySelectionDialog:new(main, onActionAddedCallback)
    local obj = {
        dialog = nil,
        onActionAddedCallback = onActionAddedCallback,
        main = main
    }
    setmetatable(obj, self)
    obj:createDialog()
    return obj
end

--- Create the container and start loading entities; the menu is shown once they arrive.
function HAEntitySelectionDialog:createDialog()
    self.menu_container = CenterContainer:new {
        dimen = Screen:getSize(),
    }

    self:_loadStatesAsync()
end

--- Load entity states asynchronously and render the UI.
--- @private
function HAEntitySelectionDialog:_loadStatesAsync()
    local loading_msg = InfoMessage:new {
        text = _("Loading Home Assistant data..."),
    }
    UIManager:show(loading_msg)

    UIManager:scheduleIn(0, function()
        coroutine.wrap(function()
            local entity_states, err = self.main.client:getAllStates()
            UIManager:close(loading_msg)

            if not entity_states then
                UIManager:show(InfoMessage:new {
                    text = T(_("Error loading states: %1"), err or _("unknown error")),
                    timeout = 3,
                })
                return
            end

            self:_renderUI(entity_states)
        end)()
    end)
end

--- Render the UI with the given entity states.
---@private
---@param entity_states table "Table containing entity states"
function HAEntitySelectionDialog:_renderUI(entity_states)
    local item_table = self:_buildEntityItems(entity_states)

    self.dialog = Menu:new {
        title = _("Add entity"),
        subtitle = _("Please select an entity to add to the dashboard."),
        item_table = item_table,
        show_parent = self.menu_container,
        is_borderless = true,
        close_callback = function()
            UIManager:close(self.menu_container)
        end,
    }

    self.menu_container[1] = self.dialog

    UIManager:show(self.menu_container)
end

function HAEntitySelectionDialog:_getDefaultServiceForDomain(domain)
    local services, err = self.main.client:getServices()
    if not services then
        logger.err("Failed to get services: " .. tostring(err))
        return {}
    end

    for _, service in ipairs(services) do
        if (service.domain and service.domain == domain and service.services) then
            for service_name, _ in pairs(service.services) do
                return service_name
            end
        end
    end

    return ""
end

function HAEntitySelectionDialog:_getAvailableServicesForDomain(domain)
    local names, err = self.main.client:getServiceNames(domain)
    if not names then
        logger.err("Failed to get services: " .. tostring(err))
        return {}
    end
    return names
end

--- Build the items for the entity selection dialog.
---@private
---@param entity_states table "Table containing entity states"
---@return table "Table of items for the entity selection dialog"
function HAEntitySelectionDialog:_buildEntityItems(entity_states)
    local item_table = {}

    for _, entity in pairs(entity_states) do
        table.insert(item_table, {
            text = HAUtil.formatEntityText(entity),
            callback = function()
                local domain = entity.entity_id:match("^([^.]+)%.")
                local services = self:_getAvailableServicesForDomain(domain)

                HAActionDialog:new({
                    entity_id = entity.entity_id,
                    domain = domain,
                }, services, self.onActionAddedCallback)
            end,
        })
    end

    return HAUtil.sortItemsByText(item_table)
end

return HAEntitySelectionDialog
