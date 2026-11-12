--[[
Helpers without any user interface, shared by the plugin's dialogs: entity
names, states and icons, the tiles saved in the settings, and the tile dialog's
input. Kept free of KOReader widgets, so they can be unit-tested.
]]

local domain_icons = require("domain_icons")
local _ = require("ha_gettext")

local HAUtil = {}

--- Text without leading and trailing spaces; "" for nil.
---@param text string|nil
---@return string
local function trim(text)
    return text and text:match("^%s*(.-)%s*$") or ""
end

--- Home Assistant's URL as entered, cleaned up: trimmed, and without trailing
--- slashes or "/api", as the client adds the API paths itself.
---@param url string|nil
---@return string "e.g. http://homeassistant.local:8123"
function HAUtil.cleanBaseUrl(url)
    return (trim(url):gsub("/+$", ""):gsub("/api$", ""):gsub("/+$", ""))
end

--- The domain part of an entity ID, e.g. "binary_sensor" for "binary_sensor.door".
---@param entity_id string|nil
---@return string|nil
function HAUtil.domainOf(entity_id)
    return entity_id and entity_id:match("^([^.%s]+)%.[^.%s]+$")
end

--- An entity's display name: its friendly name, or else its ID.
---@param entity table "Entity state object from the Home Assistant API"
---@return string
function HAUtil.entityName(entity)
    return entity.attributes and entity.attributes.friendly_name or entity.entity_id
end

--- Home Assistant entity states the plugin treats specially. Entities can have
--- many other states (e.g. "idle", "home", "20.5"), which are shown as they come.
---@enum EntityState
HAUtil.State = {
    UNKNOWN = "unknown",         -- Home Assistant doesn't know the state
    UNAVAILABLE = "unavailable", -- the device can't be reached
    ON = "on",
    OFF = "off",
    CLOSED = "closed",
}

-- States KOReader ships a translation for, with the same meaning and spelling
-- ("on" -> "aan" in Dutch).
local TRANSLATED_STATES = {
    [HAUtil.State.ON] = true,
    [HAUtil.State.OFF] = true,
    [HAUtil.State.CLOSED] = true,
}

--- An entity's state with its unit, e.g. "on" or "12.5 °C", translated where KOReader can.
---@param entity table "Entity state object from the Home Assistant API"
---@return string
function HAUtil.formatState(entity)
    local state = entity.state
    if state == nil then
        return _("Unknown")
    end
    local unit = entity.attributes and entity.attributes.unit_of_measurement
    -- A unit only makes sense next to an actual value.
    if unit and unit ~= "" and state ~= HAUtil.State.UNKNOWN and state ~= HAUtil.State.UNAVAILABLE then
        return state .. " " .. unit
    end
    if TRANSLATED_STATES[state] then
        return _(state)
    end
    return state
end

--- An MDI icon from Home Assistant ("mdi:lightbulb") as a plugin icon name ("mdi/lightbulb").
---@param mdi string|nil
---@return string|nil
local function iconName(mdi)
    return type(mdi) == "string" and (mdi:gsub("^mdi:", "mdi/")) or nil
end

--- The icons an entity's tile could show, best first: Home Assistant's own icon
--- for the entity, then its domain's. Either may be missing (nil).
---@param entity table "Entity state object from the Home Assistant API"
---@param domain string|nil "Domain to use instead of the one in the entity ID"
---@return table "{ own icon or nil, domain icon or nil }"
function HAUtil.entityIconCandidates(entity, domain)
    return {
        iconName(entity.attributes and entity.attributes.icon),
        iconName(domain_icons[domain or HAUtil.domainOf(entity.entity_id) or ""]),
    }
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

--- The entities whose name or entity ID contains the query (ignoring case),
--- sorted by name; an empty query matches all.
---@param states table|nil "Entity states indexed by entity ID"
---@param query string|nil
---@return table "List of entity states"
function HAUtil.filterEntities(states, query)
    query = (query or ""):lower()
    local found = {}
    for _, entity in pairs(states or {}) do
        local name = HAUtil.entityName(entity) or ""
        if query == ""
            or name:lower():find(query, 1, true)
            or (entity.entity_id or ""):lower():find(query, 1, true) then
            table.insert(found, entity)
        end
    end
    table.sort(found, function(a, b)
        local name_a, name_b = HAUtil.entityName(a):lower(), HAUtil.entityName(b):lower()
        if name_a ~= name_b then
            return name_a < name_b
        end
        return a.entity_id < b.entity_id
    end)
    return found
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


--- Build a dashboard tile, as saved in the settings, from what the user entered in the tile dialog.
--- Extra service data saved earlier is kept, but always targets the given entity.
---@param entity_id string|nil "Entity ID as typed, e.g. `light.living_room`"
---@param label string|nil "Text shown on the tile; empty for the entity's friendly name"
---@param service string|nil "Service a tap calls, e.g. `toggle`; nil or "" for none (the tile only shows the state)"
---@param data table|nil "Previously saved service data"
---@param icon string|nil "Icon chosen for the tile, e.g. `mdi/lamp`; nil or "" for the entity's own"
---@return table|nil "{ id = ..., label = ..., icon = ..., action = { domain, service, data } }, or nil when invalid"
---@return string|nil "Why the input is invalid"
function HAUtil.buildTile(entity_id, label, service, data, icon)
    entity_id = trim(entity_id)
    local domain = HAUtil.domainOf(entity_id)
    if not domain then
        return nil, _("Please enter an entity ID such as light.living_room.")
    end
    label = trim(label)
    if service == "" then
        service = nil -- no service: the tile only shows the state
    end

    local action_data = {}
    for k, v in pairs(data or {}) do
        action_data[k] = v
    end
    action_data.entity_id = entity_id

    return {
        id = entity_id,
        label = label ~= "" and label or nil,
        icon = icon ~= "" and icon or nil,
        action = { domain = domain, service = service, data = action_data },
    }
end

--- Add a dashboard tile, or replace the one with the same entity ID, in place.
--- Any further entries for that entity are removed, so there is only ever one.
---@param tiles table "List of tiles { id = ..., label = ..., action = ... } from the settings"
---@param entry table "The tile to store"
---@return boolean "True when an existing entry was replaced"
function HAUtil.upsertTile(tiles, entry)
    local replaced = false
    local i = 1
    while i <= #tiles do
        if tiles[i].id == entry.id then
            if replaced then
                table.remove(tiles, i)
            else
                tiles[i] = entry
                replaced = true
                i = i + 1
            end
        else
            i = i + 1
        end
    end
    if not replaced then
        table.insert(tiles, entry)
    end
    return replaced
end

--- Remove an entity's tile from the dashboard tiles, in place, duplicates included.
---@param tiles table "List of tiles { id = ..., label = ..., action = ... } from the settings"
---@param entity_id string
---@return number "How many entries were removed"
function HAUtil.removeTile(tiles, entity_id)
    local removed = 0
    for i = #tiles, 1, -1 do
        if tiles[i].id == entity_id then
            table.remove(tiles, i)
            removed = removed + 1
        end
    end
    return removed
end

--- Remove duplicate dashboard tiles, in place. Older versions appended an entry
--- on every edit, so the last one for an entity is the newest; it takes the place
--- of the first.
---@param tiles table "List of tiles { id = ..., label = ..., action = ... } from the settings"
---@return number "How many duplicates were removed"
function HAUtil.dedupeTiles(tiles)
    local newest = {}
    for _, entry in ipairs(tiles) do
        newest[entry.id] = entry
    end
    local before = #tiles
    local seen = {}
    local i = 1
    while i <= #tiles do
        local id = tiles[i].id
        if seen[id] then
            table.remove(tiles, i)
        else
            seen[id] = true
            tiles[i] = newest[id]
            i = i + 1
        end
    end
    return before - #tiles
end

--- Settings used to keep the dashboard's tiles under "entities"; they're now under
--- "tiles". Moves old ones over in place (merged, with "tiles" winning for an entity
--- in both), so only "tiles" is saved from now on, and makes sure "tiles" exists.
---@param data table "The plugin's settings"
---@return boolean "True when the settings changed and should be saved"
function HAUtil.migrateTiles(data)
    local old = data.entities
    local changed = old ~= nil or type(data.tiles) ~= "table"
    data.entities = nil
    if type(data.tiles) ~= "table" then
        data.tiles = {}
    end
    if type(old) == "table" and #old > 0 then
        local merged = {}
        -- Old first: dedupeTiles keeps the last entry for an entity, i.e. the one from "tiles".
        for _, tile in ipairs(old) do table.insert(merged, tile) end
        for _, tile in ipairs(data.tiles) do table.insert(merged, tile) end
        HAUtil.dedupeTiles(merged)
        data.tiles = merged
    end
    return changed
end

return HAUtil
