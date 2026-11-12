--[[
Log in with a Home Assistant username and password instead of typing a token.
The plugin then creates a long-lived access token for itself, valid for as long
as the user chooses, and only that token is saved; it shows up in the user's
Home Assistant profile, where it can be revoked. Opened from the settings dialog.
]]

local ButtonTable = require("ui/widget/buttontable")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local RadioButtonWidget = require("ui/widget/radiobuttonwidget")
local UIManager = require("ui/uimanager")
local HAClient = require("ha_client")
local _ = require("ha_gettext")
local T = require("ffi/util").template

--- How long the token can stay valid; Home Assistant's own profile page offers 10 years.
local LIFESPANS = {
    { days = 30, text = _("1 month") },
    { days = 365, text = _("1 year") },
    { days = 1825, text = _("5 years") },
    { days = 3650, text = _("10 years") },
}
local DEFAULT_LIFESPAN = 4

---@class HALoginDialog
---@field base_url string "Home Assistant's URL"
---@field client HAClient "A client without token, for logging in"
---@field lifespan number "Index into LIFESPANS"
---@field dialog any "The MultiInputDialog"
---@field on_logged_in function "Called with the new token and how long it's valid (text)"
local HALoginDialog = {}
HALoginDialog.__index = HALoginDialog

--- Show the login dialog.
---@param base_url string "Home Assistant's URL, from the settings dialog"
---@param on_logged_in function "Called with the new token and its validity, e.g. "10 years""
---@return HALoginDialog
function HALoginDialog:new(base_url, on_logged_in)
    local obj = setmetatable({
        base_url = base_url,
        client = HAClient:new { base_url = base_url },
        lifespan = DEFAULT_LIFESPAN,
        on_logged_in = on_logged_in,
    }, self)
    obj:_show()
    return obj
end

--- Text of the validity button, e.g. "Token valid for: 10 years".
---@private
function HALoginDialog:_lifespanText()
    return T(_("Token valid for: %1"), LIFESPANS[self.lifespan].text)
end

--- Create and show the dialog.
---@private
function HALoginDialog:_show()
    self.dialog = MultiInputDialog:new {
        title = _("Log in to Home Assistant"),
        fields = {
            { description = _("Username"), text = "" },
            { description = _("Password"), text = "", text_type = "password" },
        },
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(self.dialog) end,
            },
            {
                text = _("Log in"),
                callback = function() self:logIn() end,
            },
        } },
    }
    self.lifespan_button = ButtonTable:new {
        width = self.dialog:getAddedWidgetAvailableWidth(),
        buttons = { { {
            id = "lifespan",
            text = self:_lifespanText(),
            callback = function() self:chooseLifespan() end,
        } } },
        show_parent = self.dialog,
    }
    self.dialog:addWidget(self.lifespan_button)
    UIManager:show(self.dialog)
    self.dialog:onShowKeyboard()
end

--- Let the user choose how long the token stays valid.
function HALoginDialog:chooseLifespan()
    if self.dialog:isKeyboardVisible() then
        self.dialog:onCloseKeyboard()
    end
    local radio_buttons = {}
    for i, lifespan in ipairs(LIFESPANS) do
        table.insert(radio_buttons, { { text = lifespan.text, provider = i, checked = i == self.lifespan } })
    end
    UIManager:show(RadioButtonWidget:new {
        title_text = _("Token valid for"),
        info_text = _("When the token expires, log in again for a new one."),
        width_factor = 0.6,
        radio_buttons = radio_buttons,
        callback = function(radio)
            self.lifespan = radio.provider
            local button = self.lifespan_button:getButtonById("lifespan")
            button:setText(self:_lifespanText(), button.width)
            UIManager:setDirty(self.dialog, "ui")
        end,
    })
end

--- Run a step that talks to Home Assistant, with a message showing meanwhile.
---@private
function HALoginDialog:_busy(work)
    local busy = InfoMessage:new { text = _("Logging in…") }
    UIManager:show(busy)
    -- In the next UI tick, so the message shows while the requests run.
    UIManager:scheduleIn(0, function()
        local ok, err = pcall(work)
        UIManager:close(busy)
        if not ok then
            self:_fail(tostring(err))
        end
    end)
end

--- Show why logging in didn't work; the dialog stays open to try again.
---@private
function HALoginDialog:_fail(message)
    UIManager:show(InfoMessage:new { text = message })
end

--- Start logging in with the username and password entered.
function HALoginDialog:logIn()
    local fields = self.dialog:getFields()
    local username = (fields[1] or ""):match("^%s*(.-)%s*$")
    local password = fields[2] or ""
    if username == "" or password == "" then
        UIManager:show(InfoMessage:new { text = _("Please fill in all fields.") })
        return
    end
    self:_busy(function()
        local flow, err = self.client:startLogin()
        if not (flow and flow.flow_id) then
            return self:_fail(err or _("Invalid response"))
        end
        self.flow_id = flow.flow_id
        self:_next(self.client:loginStep(self.flow_id, { username = username, password = password }))
    end)
end

--- Go on from the login's latest step: ask for a two-factor code, or create the token.
---@private
---@param step table|nil "Home Assistant's answer"
---@param err string|nil "Error, when there's no answer"
function HALoginDialog:_next(step, err)
    if not step then
        return self:_fail(err or _("Invalid response"))
    end
    local errors = type(step.errors) == "table" and step.errors or {}

    if step.type == "create_entry" and type(step.result) == "string" then
        return self:_createToken(step.result)
    elseif step.type ~= "form" then
        -- For instance a login that took too long ("login_expired").
        return self:_fail(T(_("Login failed: %1"), tostring(step.reason or step.type)))
    elseif errors.base == "invalid_auth" then
        return self:_fail(_("Wrong username or password."))
    elseif step.step_id == "select_mfa_module" then
        -- More than one kind of two-factor authentication: use the first.
        local field = type(step.data_schema) == "table" and step.data_schema[1] or {}
        local option = type(field.options) == "table" and field.options[1]
        local module = type(option) == "table" and option[1] or option
        return self:_next(self.client:loginStep(self.flow_id, { [field.name or "multi_factor_auth_module"] = module }))
    elseif step.step_id == "mfa" then
        return self:_askCode(errors.base == "invalid_code")
    end
    return self:_fail(T(_("Login failed: %1"), tostring(step.step_id)))
end

--- Ask for the code of the user's two-factor authentication app.
---@private
---@param retry boolean "The last code was wrong"
function HALoginDialog:_askCode(retry)
    local code_dialog
    code_dialog = InputDialog:new {
        title = retry and _("Wrong code, please try again") or _("Two-factor authentication code"),
        input_type = "number",
        buttons = { {
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(code_dialog) end,
            },
            {
                text = _("Log in"),
                is_enter_default = true,
                callback = function()
                    local code = code_dialog:getInputText():gsub("%s", "")
                    UIManager:close(code_dialog)
                    self:_busy(function()
                        self:_next(self.client:loginStep(self.flow_id, { code = code }))
                    end)
                end,
            },
        } },
    }
    UIManager:show(code_dialog)
    code_dialog:onShowKeyboard()
end

--- Create the long-lived token, close the dialog and hand the token on.
---@private
---@param code string "The login's authorization code"
function HALoginDialog:_createToken(code)
    local lifespan = LIFESPANS[self.lifespan]
    -- Names must be unique among the user's tokens; the date and time make it so.
    local name = "KOReader dashboard " .. os.date("%Y-%m-%d %H:%M:%S")
    local token, err = self.client:createToken(code, name, lifespan.days)
    if not token then
        return self:_fail(err)
    end
    UIManager:close(self.dialog)
    self.on_logged_in(token, lifespan.text)
end

return HALoginDialog
