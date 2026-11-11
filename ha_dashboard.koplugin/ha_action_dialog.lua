local MultiInputDialog = require("ui/widget/multiinputdialog")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local RadioButtonTable = require("ui/widget/radiobuttontable")
local TextWidget = require("ui/widget/textwidget")
local Font = require("ui/font")
local HAUtil = require("ha_util")

local _ = require("gettext")

local HAActionDialog = {}
HAActionDialog.__index = HAActionDialog

---@class HAActionDialog
---@field settings table "Settings for the dialog"
---@field services string[] "Service names to choose from"
---@field dialog any "Dialog instance"
---@field radio_table any "Service picker, nil when there are no services"
---@field onActionAddedCallback function "Callback function when an action is added"

--- Constructor for HAActionDialog.
---@param settings table "Settings containing entity_id, domain, service, and data"
---@param services string[]|nil "Service names for the entity's domain"
---@param onActionAddedCallback function "Callback function to be called when an action is added"
---@return HAActionDialog "New instance of HAActionDialog"
function HAActionDialog:new(settings, services, onActionAddedCallback)
    local obj = {
        settings = settings or {},
        services = services or {},
        dialog = nil,
        radio_table = nil,
        onActionAddedCallback = onActionAddedCallback,
    }
    setmetatable(obj, self)
    obj:createDialog()
    return obj
end

--- Create and show the action dialog.
function HAActionDialog:createDialog()
    self.dialog = MultiInputDialog:new {
        title = _("Action settings"),
        fields = {
            {
                description = _("Entity ID"),
                text = self.settings.entity_id or "",
                hint = "light.living_room, switch.kitchen",
            }
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(self.dialog)
                    end,
                },
                {
                    text = _("Save"),
                    callback = function()
                        self:useSettings()
                    end,
                },
            },
        },
    }

    local radio_buttons = {}
    for _, service in ipairs(self.services) do
        table.insert(radio_buttons,
            { { text = service, provider = service, checked = self.settings.service == service } })
    end

    -- Add label before radio buttons
    self.dialog:addWidget(TextWidget:new {
        text = #radio_buttons > 0 and _("Service") or _("No services available for this entity."),
        width = self.dialog:getAddedWidgetAvailableWidth(),
        face = Font:getFace("cfont", 20),
    })

    -- RadioButtonTable crashes on an empty list, so only add it when there is something to pick.
    if #radio_buttons > 0 then
        self.radio_table = RadioButtonTable:new {
            radio_buttons = radio_buttons,
            width = self.dialog:getAddedWidgetAvailableWidth(),
            parent = self.dialog,
        }
        self.dialog:addWidget(self.radio_table)
    end

    UIManager:show(self.dialog)
    self.dialog:onShowKeyboard()
end

--- The service picked in the dialog; the picker falls back to the first one.
---@return string|nil
function HAActionDialog:getSelectedService()
    local button = self.radio_table and self.radio_table.checked_button
    return button and button.provider
end

--- Save the action from the dialog, or explain what is missing.
function HAActionDialog:useSettings()
    local action, err = HAUtil.buildAction(self.dialog:getFields()[1], self:getSelectedService(), self.settings.data)
    if not action then
        UIManager:show(InfoMessage:new { text = err })
        return
    end

    UIManager:close(self.dialog)

    if self.onActionAddedCallback then
        self.onActionAddedCallback(action.entity_id, action.domain, action.service, action.data)
    end
end

return HAActionDialog
