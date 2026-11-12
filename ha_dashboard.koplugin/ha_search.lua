--[[
The search box of the tile views (Add tile, Choose icon): asks for a word and
hands it, trimmed, to the caller.
]]

local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local _ = require("ha_gettext")

local HASearch = {}

--- Ask for a search word with the keyboard.
---@param hint string "Example search words shown in the empty field"
---@param on_search function "Called with the search word; may be empty"
function HASearch.ask(hint, on_search)
    local input
    input = InputDialog:new {
        title = _("Search"),
        input_hint = hint,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(input) end,
                },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local query = input:getInputText():match("^%s*(.-)%s*$")
                        UIManager:close(input)
                        on_search(query)
                    end,
                },
            },
        },
    }
    UIManager:show(input)
    input:onShowKeyboard()
end

return HASearch
