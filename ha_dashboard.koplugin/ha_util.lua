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

local function set(list)
    local result = {}
    for _, item in ipairs(list) do result[item] = true end
    return result
end

-- Domains whose state is a number even without a unit (Home Assistant's frontend).
local NUMERIC_DOMAINS = set { "counter", "input_number", "number" }
-- Domains whose state is the time something last happened, e.g. a scene's last activation.
local TIMESTAMP_DOMAINS = set { "button", "input_button", "scene", "event", "notify", "image" }
-- Languages that write a decimal comma (21,4), as Home Assistant's frontend formats numbers.
local DECIMAL_COMMA = set {
    "bg", "ca", "cs", "da", "de", "el", "es", "et", "eu", "fi", "fr", "gl", "hr", "hu", "id", "is",
    "it", "lt", "lv", "nb", "nl", "nn", "pl", "pt", "pt-BR", "ro", "ru", "sk", "sl", "sr", "sv", "tr", "uk", "vi",
}
-- Languages with a space before "%" (Home Assistant's blankBeforePercent).
local SPACE_BEFORE_PERCENT = set { "cs", "de", "fi", "fr", "sk", "sv" }

--- Home Assistant's language code for KOReader's language: nl_NL -> nl, pt_BR -> pt-BR,
--- zh_CN -> zh-Hans, zh_TW -> zh-Hant; English for none.
---@param lang string|nil "KOReader's language, e.g. nl_NL, or C"
---@return string
function HAUtil.haLanguage(lang)
    if not lang or lang == "C" or lang == "" then
        return "en"
    end
    local special = { pt_BR = "pt-BR", zh_CN = "zh-Hans", zh_TW = "zh-Hant", zh_HK = "zh-Hant" }
    return special[lang] or (lang:match("^(%a+)") or "en"):lower()
end

-- Where weeks start on Sunday or Saturday (the Unicode CLDR's week data, which
-- browsers use for Home Assistant's "use language setting"); elsewhere on Monday.
local SUNDAY_REGIONS = {}
for region in ("AG AS BD BR BS BT BW BZ CA CN CO DM DO ET GT GU HK HN ID IL IN JM JP KE KH KR LA MH MM MO MT "
    .. "MX MZ NI NP PA PE PH PK PR PT PY SA SG SV TH TT TW UM US VE VI WS YE ZA ZW"):gmatch("%u%u") do
    SUNDAY_REGIONS[region] = true
end
local SATURDAY_REGIONS = {}
for region in ("AE AF BH DJ DZ EG IQ IR JO KW LY OM QA SD SY"):gmatch("%u%u") do
    SATURDAY_REGIONS[region] = true
end
-- Where a 12-hour clock is usual (10:00 PM rather than 22:00).
local TWELVE_HOUR_REGIONS = {}
for region in ("US CA AU NZ IN PH PK BD EG SA AE JO KW QA BH OM IQ SY KR TW HK MX CO VE"):gmatch("%u%u") do
    TWELVE_HOUR_REGIONS[region] = true
end
-- The region a language without one means, as browsers take it (en is en-US).
local LANGUAGE_REGIONS = {
    en = "US", pt = "BR", zh = "CN", ja = "JP", ko = "KR", he = "IL", hi = "IN", th = "TH", ar = "EG", fa = "IR",
    id = "ID", bn = "BD", ur = "PK", my = "MM", km = "KH", lo = "LA", ne = "NP", am = "ET",
}
local WEEKDAYS = { sunday = 1, monday = 2, tuesday = 3, wednesday = 4, thursday = 5, friday = 6, saturday = 7 }

--- A language tag's base language and region, e.g. "en-GB" -> en, GB; "zh-Hant" -> zh, TW.
local function languageRegion(language)
    local tag = tostring(language or "en"):gsub("_", "-")
    local base = (tag:match("^(%a+)") or "en"):lower()
    local region
    for part in tag:gmatch("%-(%w+)") do
        if part:match("^%a%a$") then
            region = part:upper()
        elseif part:lower() == "hant" and not region then
            region = "TW"
        end
    end
    return base, region or LANGUAGE_REGIONS[base]
end

--- The day weeks start on, as Home Assistant's frontend takes it: the user's
--- "First day of the week", or with "use language setting" (the default) the
--- one usual for their language and region.
---@param locale table|nil "The user's settings, see HAClient:getLocalePreferences"
---@param fallback_language string|nil "Without a language in them, e.g. KOReader's"
---@return number "As os.date's wday: 1 for Sunday, 2 for Monday, ... 7 for Saturday"
function HAUtil.firstWeekday(locale, fallback_language)
    locale = type(locale) == "table" and locale or {}
    local fixed = WEEKDAYS[locale.first_weekday]
    if fixed then
        return fixed
    end
    local _, region = languageRegion(type(locale.language) == "string" and locale.language or fallback_language)
    return SUNDAY_REGIONS[region] and 1 or SATURDAY_REGIONS[region] and 7 or 2
end

--- Whether times show with a 12-hour clock, as Home Assistant's frontend takes
--- it: the user's "Time format" (12 or 24 hours), with "use system setting" the
--- device's (KOReader's own setting), with "use language setting" (the default)
--- the one usual for their language and region.
---@param locale table|nil "The user's settings, see HAClient:getLocalePreferences"
---@param fallback_language string|nil "Without a language in them, e.g. KOReader's"
---@param system_twelve boolean|nil "The device's own setting"
---@return boolean
function HAUtil.twelveHourClock(locale, fallback_language, system_twelve)
    locale = type(locale) == "table" and locale or {}
    if locale.time_format == "12" or locale.time_format == "24" then
        return locale.time_format == "12"
    end
    if locale.time_format == "system" then
        return system_twelve == true
    end
    local base, region = languageRegion(type(locale.language) == "string" and locale.language or fallback_language)
    return TWELVE_HOUR_REGIONS[region] == true and base ~= "fr"
end

--- A time of day with the clock the user wants, e.g. "14:30" or "2:30 PM".
---@param t number "Seconds since 1970"
---@param twelve boolean "A 12-hour clock"
---@return string
function HAUtil.clockText(t, twelve)
    if twelve then
        return (os.date("%I:%M %p", t):gsub("^0", ""))
    end
    return os.date("%H:%M", t)
end

--- A number as Home Assistant shows it: rounded to `precision` decimals when given,
--- with a decimal comma in languages that use one.
---@param value string|number "e.g. "21.437""
---@param precision number|nil "Decimals, e.g. the sensor's display precision"
---@param language string "Home Assistant's language code"
---@return string
function HAUtil.formatNumber(value, precision, language)
    local text = tostring(value)
    local number = tonumber(value)
    if number and tonumber(precision) then
        text = string.format("%." .. math.max(0, math.floor(tonumber(precision))) .. "f", number)
        if text:match("^%-0[.0]*$") then text = text:sub(2) end -- no "-0.0"
    end
    if DECIMAL_COMMA[language] then
        text = text:gsub("%.", ",")
    end
    return text
end

--- What goes between a number and its unit: nothing before "°", and before "%"
--- only in some languages; else a space.
---@param unit string
---@param language string "Home Assistant's language code"
---@return string
function HAUtil.blankBeforeUnit(unit, language)
    if unit == "°" or (unit == "%" and not SPACE_BEFORE_PERCENT[language]) then
        return ""
    end
    return " "
end

--- Days since 1970-01-01 of a date in the (proleptic) Gregorian calendar.
local function daysFromCivil(y, m, d)
    y = m <= 2 and y - 1 or y
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

--- The moment an ISO 8601 time from Home Assistant stands for, e.g.
--- "2026-11-30T10:20:31.123+00:00", as seconds since 1970 (UTC); nil if it isn't one.
---@param text any
---@return number|nil
function HAUtil.parseTime(text)
    if type(text) ~= "string" then
        return nil
    end
    local y, mo, d, h, mi, s, rest = text:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):?(%d*)(.*)$")
    if not y then
        return nil
    end
    local offset = 0
    local sign, oh, om = rest:match("([+-])(%d%d):?(%d%d)$")
    if sign then
        offset = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == "-" and -1 or 1)
    elseif not rest:match("Z$") and not rest:match("^[.%d]*$") then
        return nil
    end
    return daysFromCivil(tonumber(y), tonumber(mo), tonumber(d)) * 86400
        + tonumber(h) * 3600 + tonumber(mi) * 60 + (tonumber(s) or 0) - offset
end

--- A moment in the device's own time zone, e.g. "2026-11-30 11:20".
---@param seconds number "Since 1970, UTC"
---@return string
function HAUtil.formatTime(seconds)
    return os.date("%Y-%m-%d %H:%M", seconds)
end

--- An entity's state as Home Assistant's frontend shows it: "Unknown" and
--- "Unavailable"; a number rounded to the sensor's display precision with its
--- unit; a time in the device's time zone; or the state translated for its
--- integration (translation key), device class or domain ("Closed" for a door
--- that's "off"). Without Home Assistant's translations (`context` empty) it
--- falls back to KOReader's own for on, off and closed, else the state as it is.
---@param entity table "Entity state object from the Home Assistant API"
---@param context table|nil "{ translations, display = { tk, pl, dp }, language, unit = a card's own unit } (see HAStates)"
---@return string "The state as shown, e.g. "21,4 °C""
---@return string|nil "For a number: the number alone, e.g. "21,4""
---@return string|nil "For a number with a unit: the unit, e.g. "°C""
function HAUtil.formatState(entity, context)
    context = context or {}
    local state = entity.state
    if state == nil or state == HAUtil.State.UNKNOWN then
        return _("Unknown")
    elseif state == HAUtil.State.UNAVAILABLE then
        return _("Unavailable")
    end
    local translations = context.translations or {}
    local display = context.display or {}
    local language = context.language or "en"
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local domain = HAUtil.domainOf(entity.entity_id) or ""
    -- The entity's own translations, from its integration, if it has a translation key.
    local own = display.tk and display.pl
        and string.format("component.%s.entity.%s.%s.", display.pl, domain, display.tk)

    if tonumber(state) and (attributes.unit_of_measurement or attributes.state_class or NUMERIC_DOMAINS[domain]) then
        local text = HAUtil.formatNumber(state, display.dp, language)
        local unit = context.unit or own and translations[own .. "unit_of_measurement"]
            or attributes.unit_of_measurement
        if type(unit) == "string" and unit ~= "" then
            return text .. HAUtil.blankBeforeUnit(unit, language) .. unit, text, unit
        end
        return text, text
    end
    if TIMESTAMP_DOMAINS[domain] or (domain == "sensor" and attributes.device_class == "timestamp") then
        local moment = HAUtil.parseTime(state)
        if moment then
            return HAUtil.formatTime(moment)
        end
    end
    local translated = own and translations[own .. "state." .. state]
        or attributes.device_class
            and translations[string.format("component.%s.entity_component.%s.state.%s", domain, attributes.device_class, state)]
        or translations[string.format("component.%s.entity_component._.state.%s", domain, state)]
    if translated then
        return translated
    end
    if TRANSLATED_STATES[state] then
        return _(state)
    end
    return state
end

--- An attribute's value as Home Assistant's entity card shows it: translated for
--- the domain where Home Assistant has a translation, a number with a decimal
--- comma where the language uses one, and the card's unit after it.
---@param entity table "Entity state object from the Home Assistant API"
---@param attribute string "e.g. "current_temperature""
---@param unit string|nil "The card's unit"
---@param context table|nil "As for formatState"
---@return string
function HAUtil.formatAttribute(entity, attribute, unit, context)
    context = context or {}
    local value = type(entity.attributes) == "table" and entity.attributes[attribute]
    -- JSON's null comes as a function or userdata (KOReader's json.null).
    if value == nil or type(value) == "table" or type(value) == "function" or type(value) == "userdata" then
        return _("Unknown")
    end
    local language = context.language or "en"
    local text
    if type(value) == "number" then
        text = HAUtil.formatNumber(value, nil, language)
    else
        local domain = HAUtil.domainOf(entity.entity_id) or ""
        local device_class = type(entity.attributes.device_class) == "string" and entity.attributes.device_class or "_"
        local translations = context.translations or {}
        local key = "component.%s.entity_component.%s.state_attributes.%s.state.%s"
        text = translations[key:format(domain, device_class, attribute, tostring(value))]
            or translations[key:format(domain, "_", attribute, tostring(value))]
            or tostring(value)
    end
    if type(unit) == "string" and unit ~= "" then
        return text .. HAUtil.blankBeforeUnit(unit, language) .. unit
    end
    return text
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

-- Attributes Home Assistant's more-info dialog leaves out (its frontend's
-- STATE_ATTRIBUTES): shown elsewhere, or only for its own use.
local HIDDEN_ATTRIBUTES = {
    entity_id = true, assumed_state = true, attribution = true, custom_ui_more_info = true,
    custom_ui_state_card = true, device_class = true, editable = true, emulated_hue_name = true,
    emulated_hue = true, entity_picture = true, event_types = true, friendly_name = true, haaska_hidden = true,
    haaska_name = true, icon = true, initial_state = true, last_reset = true, restored = true, state_class = true,
    supported_features = true, unit_of_measurement = true, available_tones = true, access_token = true,
}

-- Attributes Home Assistant's more-info dialog leaves out for a domain, as its
-- controls show them (its more-info-light, -climate, -cover and -media_player).
local DOMAIN_HIDDEN_ATTRIBUTES = {
    light = {
        brightness = true, color_temp = true, color_temp_kelvin = true, white_value = true, effect_list = true,
        effect = true, hs_color = true, rgb_color = true, rgbw_color = true, rgbww_color = true, xy_color = true,
        min_mireds = true, max_mireds = true, min_color_temp_kelvin = true, max_color_temp_kelvin = true,
        supported_color_modes = true, color_mode = true,
    },
    climate = {
        hvac_mode = true, hvac_modes = true, hvac_action = true, current_temperature = true, temperature = true,
        target_temp_high = true, target_temp_low = true, target_temp_step = true, min_temp = true, max_temp = true,
        current_humidity = true, humidity = true, min_humidity = true, max_humidity = true, fan_mode = true,
        fan_modes = true, preset_mode = true, preset_modes = true, swing_mode = true, swing_modes = true,
        aux_heat = true,
    },
    cover = { current_position = true, current_tilt_position = true },
    media_player = {
        volume_level = true, is_volume_muted = true, source_list = true, sound_mode_list = true,
        group_members = true, entity_picture_local = true, ["repeat"] = true, shuffle = true, app_name = true,
    },
}

--- An attribute's name as Home Assistant shows it: its translation, else the
--- name with spaces and a capital, e.g. "Current temperature".
---@param entity table
---@param attribute string
---@param translations table
---@return string
function HAUtil.attributeName(entity, attribute, translations)
    translations = translations or {}
    local domain = HAUtil.domainOf(entity.entity_id) or ""
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local device_class = type(attributes.device_class) == "string" and attributes.device_class or "_"
    local key = "component.%s.entity_component.%s.state_attributes.%s.name"
    local translated = translations[key:format(domain, device_class, attribute)]
        or translations[key:format(domain, "_", attribute)]
    if translated then
        return translated
    end
    local name = attribute:gsub("_", " ")
    return name:sub(1, 1):upper() .. name:sub(2)
end

--- An entity's attributes as Home Assistant's more-info dialog lists them,
--- "Name: value", by name: values as the entity card shows them (translated,
--- numbers with the language's decimal sign), lists joined, the attributes it
--- leaves out left out.
---@param entity table "Entity state object from the Home Assistant API"
---@param context table|nil "As for formatState"
---@return table "Lines of text"
function HAUtil.attributeLines(entity, context)
    context = context or {}
    local translations = context.translations or {}
    local domain = HAUtil.domainOf(entity.entity_id)
    local domain_hidden = DOMAIN_HIDDEN_ATTRIBUTES[domain] or {}
    local rows = {}
    for attribute, value in pairs(type(entity.attributes) == "table" and entity.attributes or {}) do
        -- What a media player is playing shows above, with its controls.
        if domain_hidden[attribute] or (domain == "media_player" and tostring(attribute):match("^media_")) then
            value = nil
        end
        -- JSON's null comes as a function or userdata (KOReader's json.null): no value to show.
        local plain = value ~= nil and type(value) ~= "function" and type(value) ~= "userdata"
        if not HIDDEN_ATTRIBUTES[attribute] and type(attribute) == "string" and plain then
            local text
            if type(value) == "table" then
                text = attributeText(value)
            elseif type(value) == "boolean" then
                text = tostring(value)
            else
                text = HAUtil.formatAttribute(entity, attribute, nil, context)
            end
            if text then
                table.insert(rows, { HAUtil.attributeName(entity, attribute, translations), text })
            end
        end
    end
    table.sort(rows, function(a, b) return a[1] < b[1] end)
    local lines = {}
    for i, row in ipairs(rows) do
        lines[i] = row[1] .. ": " .. row[2]
    end
    return lines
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
