local _ = require("gettext")

--- Small helpers shared by the dashboard dialogs.
local HAUtil = {}

--- Format an entity state for display, e.g. "Living room (on)" or "Outside (12.5 °C)".
---@param entity table "Entity state object from the Home Assistant API"
---@return string "Formatted entity text"
function HAUtil.formatEntityText(entity)
    local name = entity.attributes and entity.attributes.friendly_name or entity.entity_id
    local state = entity.state or _("unknown")
    local unit = entity.attributes and entity.attributes.unit_of_measurement
    -- A unit only makes sense next to an actual value.
    if unit and unit ~= "" and entity.state ~= nil and state ~= "unknown" and state ~= "unavailable" then
        return string.format("%s (%s %s)", name, state, unit)
    end
    return string.format("%s (%s)", name, state)
end

--- Sort menu items alphabetically by their text, in place.
---@param item_table table "List of menu items with a `text` field"
---@return table "The same, now sorted, item table"
function HAUtil.sortItemsByText(item_table)
    table.sort(item_table, function(a, b)
        return a.text < b.text
    end)
    return item_table
end

return HAUtil
