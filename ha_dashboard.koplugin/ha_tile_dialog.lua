--[[
Tile settings: the entity, an optional label, the icon and the tap action (the
Home Assistant service a tap calls). Opened from "Add tile" and by long-pressing
a tile. The icon and tap action are chosen in dialogs of their own, so this one
stays small enough to fit above the keyboard.
]]

local ButtonTable = require("ui/widget/buttontable")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local RadioButtonWidget = require("ui/widget/radiobuttonwidget")
local UIManager = require("ui/uimanager")
local HAIcons = require("ha_icons")
local HASearch = require("ha_search")
local HAUtil = require("ha_util")
local TileGridMenu = require("tilemenu")
local _ = require("ha_gettext")
local T = require("ffi/util").template

-- Radio button value for "None": the tile shows the state but tapping does nothing.
local NO_SERVICE = ""

--- The buttons that open a choice dialog, by their id in the button row.
---@enum ChoiceButton
local ChoiceButton = {
    ICON = "icon",
    TAP_ACTION = "tap_action",
}

---@class HATileDialog
---@field opts table "The tile being edited and its context, see HATileDialog:new"
---@field services string[] "Services the tap action can call"
---@field dialog any "The MultiInputDialog"
---@field icon string|nil "Chosen icon, nil for the entity's own"
---@field service string|nil "Chosen tap action, nil for None"
---@field choice_buttons any "Row with the Icon and Tap action buttons"
---@field on_saved function "Called with the tile to save"
---@field on_deleted function|nil "Called with the entity ID to delete its tile; nil hides Delete"
local HATileDialog = {}
HATileDialog.__index = HATileDialog

--- Show the tile settings.
---@param opts table "entity_id; name (friendly name); label, icon, service and data of the tile so far; default_icon (shown for Default); icons (HAIcons)"
---@param services string[]|nil "Services the tap action can call"
---@param on_saved function "Called with { id, label, icon, action = { domain, service, data } }"
---@param on_deleted function|nil "Called to delete the tile; only given for an existing tile"
---@return HATileDialog
function HATileDialog:new(opts, services, on_saved, on_deleted)
    local obj = setmetatable({
        opts = opts,
        services = services or {},
        on_saved = on_saved,
        on_deleted = on_deleted,
    }, self)
    obj:_show()
    return obj
end

--- Create and show the dialog.
---@private
function HATileDialog:_show()
    local buttons = {
        {
            text = _("Cancel"),
            id = "close",
            callback = function() UIManager:close(self.dialog) end,
        },
    }
    if self.on_deleted then
        table.insert(buttons, {
            text = _("Delete"),
            callback = function() self:confirmDelete() end,
        })
    end
    table.insert(buttons, {
        text = _("Save"),
        callback = function() self:save() end,
    })

    self.dialog = MultiInputDialog:new {
        title = _("Tile settings"),
        fields = {
            {
                description = _("Entity ID"),
                text = self.opts.entity_id or "",
                hint = "light.living_room, switch.kitchen",
            },
            {
                -- Empty means the tile shows the entity's friendly name.
                description = _("Label"),
                text = self.opts.label or "",
                hint = self.opts.name or _("Name shown on the tile"),
            },
        },
        buttons = { buttons },
    }

    -- The icon (the entity's own unless one is chosen) and the tap action: a saved
    -- service Home Assistant no longer offers counts as None.
    self.icon = self.opts.icon
    for _, service in ipairs(self.services) do
        if service == self.opts.service then
            self.service = service
        end
    end

    self.choice_buttons = ButtonTable:new {
        width = self.dialog:getAddedWidgetAvailableWidth(),
        buttons = {
            {
                {
                    id = ChoiceButton.ICON,
                    text = self:_iconButtonText(),
                    callback = function() self:chooseIcon() end,
                },
                {
                    id = ChoiceButton.TAP_ACTION,
                    text = self:_serviceButtonText(),
                    callback = function() self:chooseService() end,
                },
            },
        },
        show_parent = self.dialog,
    }
    self.dialog:addWidget(self.choice_buttons)

    UIManager:show(self.dialog)
    self.dialog:onShowKeyboard()
end

--- Hide the keyboard: the text fields aren't being edited while a choice dialog
--- is open. Tapping a field brings it back.
---@private
function HATileDialog:_hideKeyboard()
    if self.dialog:isKeyboardVisible() then
        self.dialog:onCloseKeyboard()
    end
end

--- Show a choice on its button in the dialog.
---@private
---@param id ChoiceButton
---@param text string
function HATileDialog:_updateChoiceButton(id, text)
    local button = self.choice_buttons:getButtonById(id)
    button:setText(text, button.width)
    UIManager:setDirty(self.dialog, "ui")
end

--- Text of the tap action button, e.g. "Tap action: toggle" or "Tap action: None".
---@private
---@return string
function HATileDialog:_serviceButtonText()
    return T(_("Tap action: %1"), self.service or _("None"))
end

--- Let the user pick the tap action (a service), or None.
function HATileDialog:chooseService()
    self:_hideKeyboard()
    local radio_buttons = {
        { { text = _("None"), provider = NO_SERVICE, checked = self.service == nil } },
    }
    for _, service in ipairs(self.services) do
        table.insert(radio_buttons, { { text = service, provider = service, checked = self.service == service } })
    end

    UIManager:show(RadioButtonWidget:new {
        title_text = _("Tap action"),
        width_factor = 0.8,
        radio_buttons = radio_buttons,
        callback = function(radio)
            self.service = radio.provider ~= NO_SERVICE and radio.provider or nil
            self:_updateChoiceButton(ChoiceButton.TAP_ACTION, self:_serviceButtonText())
        end,
    })
end

--- Text of the icon button, e.g. "Icon: lamp" or "Icon: Default".
---@private
---@return string
function HATileDialog:_iconButtonText()
    return T(_("Icon: %1"), self.icon and self.icon:match("[^:]+$") or _("Default"))
end

--- Let the user pick the icon, from tiles: Default, Search, and every icon already
--- on the device. Search finds any of Home Assistant's icons by name or keyword.
function HATileDialog:chooseIcon()
    self:_hideKeyboard()
    local icons = self.opts.icons
    local picker

    local function choose(icon)
        self.icon = icon
        UIManager:close(picker)
        self:_updateChoiceButton(ChoiceButton.ICON, self:_iconButtonText())
    end

    local function tilesFor(names)
        local tiles = {
            {
                icon = self.opts.default_icon or HAIcons.DEFAULT_ICON,
                top_text = _("Default"),
                bottom_text = "",
                callback = function() choose(nil) end,
            },
            {
                icon = "appbar.search",
                top_text = _("Search"),
                bottom_text = "",
                callback = function()
                    self:_searchIcons(icons, function(results)
                        picker.page = 1
                        picker:setTiles(tilesFor(results))
                    end)
                end,
            },
        }
        for _, icon in ipairs(names) do
            if icons:isAvailable(icon) then
                table.insert(tiles, {
                    icon = icon,
                    top_text = icon:match("[^:]+$"),
                    bottom_text = "",
                    callback = function() choose(icon) end,
                })
            end
        end
        return tiles
    end

    picker = TileGridMenu:new {
        title = _("Choose icon"),
        tiles = tilesFor(icons:availableIcons()),
    }
    UIManager:show(picker)
end

--- Ask for a search word, then find and download matching icons from Home Assistant.
---@private
---@param icons HAIcons
---@param show_results function "Called with the icon names found"
function HATileDialog:_searchIcons(icons, show_results)
    HASearch.ask("lamp, fan, door", function(query)
        if query == "" then
            return -- nothing to search for
        end

        local loading = InfoMessage:new { text = _("Loading…") }
        UIManager:show(loading)
        UIManager:forceRePaint()
        local results = icons:search(query)
        if results then
            icons:fetch(results)
        end
        UIManager:close(loading)

        if results and #results > 0 then
            show_results(results)
        else
            UIManager:show(InfoMessage:new { text = T(_("No results for: %1"), query) })
        end
    end)
end

--- Ask before deleting the tile from the dashboard.
function HATileDialog:confirmDelete()
    self:_hideKeyboard()
    local name = self.opts.label or self.opts.name or self.opts.entity_id
    UIManager:show(ConfirmBox:new {
        text = T(_("Remove %1 from the dashboard?"), name),
        ok_text = _("Delete"),
        ok_callback = function()
            UIManager:close(self.dialog)
            self.on_deleted(self.opts.entity_id)
        end,
    })
end

--- Save the tile from the dialog, or explain what is missing.
function HATileDialog:save()
    local fields = self.dialog:getFields()
    local tile, err = HAUtil.buildTile(fields[1], fields[2], self.service, self.opts.data, self.icon)
    if not tile then
        UIManager:show(InfoMessage:new { text = err })
        return
    end
    UIManager:close(self.dialog)
    self.on_saved(tile)
end

return HATileDialog
