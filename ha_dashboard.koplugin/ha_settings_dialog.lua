--[[
Settings dialog: Home Assistant's URL and a long-lived access token. "Test and
save" checks that Home Assistant answers and accepts the token before saving;
if it doesn't, the user can still save the settings, marked as untested. "Log
in" gets a new token with a username and password instead (ha_login_dialog.lua).
]]

local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local UIManager = require("ui/uimanager")
local HAClient = require("ha_client")
local HALoginDialog = require("ha_login_dialog")
local HAUtil = require("ha_util")
local _ = require("ha_gettext")
local T = require("ffi/util").template

---@class HASettingsDialog
---@field main HADashboard "The plugin, for the current settings"
---@field dialog any "The MultiInputDialog"
---@field on_saved function "Called with base_url, token and whether they passed the test"
local HASettingsDialog = {}
HASettingsDialog.__index = HASettingsDialog

--- Show the settings dialog.
---@param main HADashboard "The plugin, for the current settings"
---@param on_saved function "Called with base_url, token and whether they passed the test"
---@return HASettingsDialog
function HASettingsDialog:new(main, on_saved)
    local obj = setmetatable({ main = main, on_saved = on_saved }, self)
    obj:_show()
    return obj
end

--- Create and show the dialog with the current settings filled in.
---@private
function HASettingsDialog:_show()
    self.dialog = MultiInputDialog:new {
        title = _("Home Assistant Dashboard settings"),
        fields = {
            {
                -- Wording shared with KOReader, so it's translated.
                description = _("Server URL"),
                text = self.main.settings.data.base_url or "",
                hint = "http://homeassistant.local:8123",
            },
            {
                description = _("Long-lived access token"),
                text = self.main.settings.data.token or "",
            },
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(self.dialog) end,
                },
                {
                    text = _("Log in"),
                    callback = function() self:logIn() end,
                },
                {
                    text = _("Test and save"),
                    callback = function() self:testAndSave() end,
                },
            },
        },
    }
    UIManager:show(self.dialog)
    self.dialog:onShowKeyboard()
end

--- The URL and token as entered, cleaned up; nil (with a message) when one is empty.
---@private
---@return string|nil "Home Assistant's URL"
---@return string|nil "The token"
function HASettingsDialog:_readFields()
    local fields = self.dialog:getFields()
    local base_url = HAUtil.cleanBaseUrl(fields[1])
    local token = (fields[2] or ""):match("^%s*(.-)%s*$")
    if base_url == "" or token == "" then
        UIManager:show(InfoMessage:new { text = _("Please fill in all fields.") })
        return nil
    end
    return base_url, token
end

--- Whether Home Assistant answers at its URL and accepts the token.
---@param client HAClient
---@return boolean
---@return string|nil "What went wrong"
function HASettingsDialog.testConnection(client)
    local ok, err = client:getHostStatus()
    if ok then
        ok, err = client:getAPIStatus()
    end
    return ok ~= nil, err
end

--- Close the dialog and hand the settings to the plugin.
---@private
function HASettingsDialog:_save(base_url, token, settings_are_valid)
    UIManager:close(self.dialog)
    self.on_saved(base_url, token, settings_are_valid)
end

--- Log in with a username and password for a new token, instead of entering one.
function HASettingsDialog:logIn()
    local base_url = HAUtil.cleanBaseUrl(self.dialog:getFields()[1])
    if base_url == "" then
        UIManager:show(InfoMessage:new { text = _("Please enter the server URL first.") })
        return
    end
    if self.dialog:isKeyboardVisible() then
        self.dialog:onCloseKeyboard()
    end
    HALoginDialog:new(base_url, function(token, valid_for)
        -- Home Assistant just accepted the login, so the settings are tested.
        self:_save(base_url, token, true)
        UIManager:show(InfoMessage:new {
            text = T(_("Logged in and saved. The token is valid for %1; after that, log in again."), valid_for),
        })
    end)
end

--- Test the entered settings and save them; when the test fails, offer to save anyway.
function HASettingsDialog:testAndSave()
    local base_url, token = self:_readFields()
    if not base_url then
        return
    end

    local testing = InfoMessage:new { text = _("Testing settings…") }
    UIManager:show(testing)

    -- In the next UI tick, so "Testing settings…" shows while the requests run.
    UIManager:scheduleIn(0, function()
        local ok, err = HASettingsDialog.testConnection(HAClient:new { base_url = base_url, token = token })
        UIManager:close(testing)

        if ok then
            self:_save(base_url, token, true)
            UIManager:show(InfoMessage:new { text = _("Settings are correct and saved!") })
            return
        end
        UIManager:show(ConfirmBox:new {
            text = T(_("Test failed: %1\nUse settings anyway?"), err or _("Unspecified error")),
            ok_text = _("Yes"),
            cancel_text = _("No"),
            ok_callback = function() self:_save(base_url, token, false) end,
        })
    end)
end

return HASettingsDialog
