--[[
Helpers without any user interface, shared by the plugin's dialogs: entity
names, states, details and icons, and the settings' server URL. Kept free of
KOReader widgets, so they can be unit-tested.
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

--- An attribute value as text: lists joined with commas, other tables left out.
local function attributeText(value)
    if type(value) ~= "table" then
        return tostring(value)
    end
    local parts = {}
    for _, item in ipairs(value) do
        if type(item) ~= "table" then
            table.insert(parts, tostring(item))
        end
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

--- An entity's state, when it last changed and its attributes, one per line:
--- the reader's stand-in for Home Assistant's "more info" dialog.
---@param entity table "Entity state object from the Home Assistant API"
---@return string
function HAUtil.entityDetails(entity)
    local lines = {
        _("State") .. ": " .. HAUtil.formatState(entity),
    }
    if type(entity.last_changed) == "string" then
        -- e.g. 2026-11-30T10:20:31.123+00:00 -> 2026-11-30 10:20 (UTC, as Home Assistant sends it)
        local date, time = entity.last_changed:match("^(%d+%-%d+%-%d+)T(%d+:%d+)")
        table.insert(lines, _("Last changed") .. ": " .. (date and (date .. " " .. time .. " UTC") or entity.last_changed))
    end
    table.insert(lines, entity.entity_id or "")

    local names = {}
    for name in pairs(type(entity.attributes) == "table" and entity.attributes or {}) do
        if name ~= "friendly_name" then
            table.insert(names, name)
        end
    end
    table.sort(names)
    if #names > 0 then
        table.insert(lines, "")
    end
    for _, name in ipairs(names) do
        local text = attributeText(entity.attributes[name])
        if text then
            table.insert(lines, name .. ": " .. text)
        end
    end
    return table.concat(lines, "\n")
end

--- The icon an icon rule gives for a state: { default = icon, state = { [state] = icon } }.
---@param rule table|nil
---@param state string|nil
---@return string|nil
local function ruleIcon(rule, state)
    if type(rule) ~= "table" then return nil end
    local by_state = type(rule.state) == "table" and rule.state[state]
    if type(by_state) == "string" then return by_state end
    return type(rule.default) == "string" and rule.default or nil
end

--- The icons an entity's tile could show, best first, like "mdi:lamp"; any may be nil:
---   1. the entity's own icon, set in Home Assistant;
---   2. Home Assistant's icon for its device class in its current state (e.g. an
---      open door: "mdi:door-open");
---   3. Home Assistant's icon for its domain in its current state (a light that's
---      off: "mdi:lightbulb-off");
---   4. the plugin's own icon for its domain, for when Home Assistant's rules
---      aren't known (yet).
---@param entity table "Entity state object from the Home Assistant API"
---@param domain string|nil "Domain to use instead of the one in the entity ID"
---@param rules table|nil "Home Assistant's icon rules: { domain = { device_class or "_" = rule } }"
---@return table "The four candidates, as a list with holes"
function HAUtil.entityIconCandidates(entity, domain, rules)
    local attributes = entity.attributes or {}
    domain = domain or HAUtil.domainOf(entity.entity_id) or ""
    local domain_rules = type(rules) == "table" and rules[domain] or {}
    if type(domain_rules) ~= "table" then domain_rules = {} end
    local device_class = attributes.device_class
    return {
        type(attributes.icon) == "string" and attributes.icon or nil,
        device_class and ruleIcon(domain_rules[device_class], entity.state) or nil,
        ruleIcon(domain_rules["_"], entity.state),
        domain_icons[domain],
    }
end

--- How many candidates entityIconCandidates returns.
HAUtil.ICON_CANDIDATES = 4

return HAUtil
