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

--- Sort menu items alphabetically by a text field, in place.
---@param item_table table "List of menu items"
---@param field string|nil "Field to sort on (default: `text`; dashboard tiles use `top_text`)"
---@return table "The same, now sorted, item table"
function HAUtil.sortItemsByText(item_table, field)
    field = field or "text"
    table.sort(item_table, function(a, b)
        return (a[field] or "") < (b[field] or "")
    end)
    return item_table
end

--- List the service names Home Assistant offers for one domain, sorted.
---@param services table "Response of /api/services: a list of { domain = ..., services = { name = ... } }"
---@param domain string|nil "Domain such as `light` or `switch`"
---@return table "Sorted list of service names; empty when the domain is unknown"
function HAUtil.serviceNamesForDomain(services, domain)
    local names = {}
    for _, entry in ipairs(services or {}) do
        if entry.domain == domain and type(entry.services) == "table" then
            for name in pairs(entry.services) do
                table.insert(names, name)
            end
        end
    end
    table.sort(names)
    return names
end

--- Build the tile action for an entity from what the user picked in the action dialog.
--- Extra service data saved earlier is kept, but always targets the given entity.
---@param entity_id string|nil "Entity ID as typed, e.g. `light.living_room`"
---@param service string|nil "Chosen service, e.g. `toggle`"
---@param data table|nil "Previously saved service data"
---@return table|nil "{ domain = ..., service = ..., data = ... }, or nil when invalid"
---@return string|nil "Why the input is invalid"
function HAUtil.buildAction(entity_id, service, data)
    entity_id = entity_id and entity_id:match("^%s*(.-)%s*$") or ""
    local domain = entity_id:match("^([^.%s]+)%.[^.%s]+$")
    if not domain then
        return nil, _("Please enter an entity ID such as light.living_room.")
    end
    if not service or service == "" then
        return nil, _("Please choose a service.")
    end

    local action_data = {}
    for k, v in pairs(data or {}) do
        action_data[k] = v
    end
    action_data.entity_id = entity_id

    return { entity_id = entity_id, domain = domain, service = service, data = action_data }
end

return HAUtil
