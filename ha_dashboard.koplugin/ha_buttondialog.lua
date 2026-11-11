local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local Button = require("ui/widget/button")
local UIManager = require("ui/uimanager")
local HAClient = require("ha_client")
local _ = require("gettext")

local HADashboardDialog = {}
HADashboardDialog.__index = HADashboardDialog

function HADashboardDialog:new(settings)
    local obj = {
        settings = settings or {},
        dialog = nil,
    }
    setmetatable(obj, self)
    obj:createDialog()
    return obj
end

function HADashboardDialog:createDialog()
    self.client = HAClient:new {
        base_url = self.settings.base_url,
        token = self.settings.token,
    }

    self:_loadStatesAsync()
end

function HADashboardDialog:_loadStatesAsync()
    local loading_msg = InfoMessage:new {
        text = _("Loading Home Assistant data..."),
        duration = 0,
    }
    UIManager:show(loading_msg)

    UIManager:scheduleIn(0, function()
        local all_states, err = self.client:getAllStates()

        UIManager:close(loading_msg)

        if not all_states then
            UIManager:show(InfoMessage:new {
                text = _("Error loading states: ") .. (err or "?"),
                duration = 3,
            })
            return
        end

        local filtered = self:_filterStates(all_states)
        self:_renderUI(filtered)
    end)
end

function HADashboardDialog:_filterStates(all_states)
    local filtered = {}
    for _, entity in ipairs(self.settings.entities or {}) do
        if all_states[entity.id] then
            filtered[entity.id] = all_states[entity.id]
        end
    end
    return filtered
end

function HADashboardDialog:_renderUI(entity_states)
    if self.dialog then
        UIManager:close(self.dialog)
        self.dialog = nil
    end

    local buttons = {}

    for _, entity in ipairs(self.settings.entities or {}) do
        table.insert(buttons, self:_buildButton(entity, entity_states))
    end

    table.insert(buttons, Button:new {
        text = _("Close"),
        callback = function() UIManager:close(self.dialog) end,
    })

    self.dialog = ButtonDialog:new {
        title = _("HA Dashboard"),
        buttons = buttons,
    }

    UIManager:show(self.dialog)
end

function HADashboardDialog:_buildButton(entity, entity_states)
    local callback

    if entity.action and entity.action.domain and entity.action.service and entity.action.data then
        callback = function()
            UIManager:close(self.dialog)

            local service_response = self.client:callService(
                entity.action.domain,
                entity.action.service,
                entity.action.data
            )

            if type(service_response) == "table" then
                for _, resp in ipairs(service_response) do
                    if resp.entity_id then
                        entity_states[resp.entity_id] = resp
                    end
                end
            end

            self:_renderUI(entity_states)
        end
    end

    local state = entity_states[entity.id] or {}
    local name = state.attributes and state.attributes.friendly_name or entity.id
    local value = state.state or "unknown"

    return Button:new {
        text = string.format("%s (%s)", name, value),
        callback = callback,
    }
end

return HADashboardDialog
