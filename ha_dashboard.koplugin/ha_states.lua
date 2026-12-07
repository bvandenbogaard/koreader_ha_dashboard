--[[
Entity states as Home Assistant shows them (see HAUtil.formatState), with what
that needs from Home Assistant itself:
  - its translations of states, in KOReader's language, for the integrations of
    the entities on the dashboard (WebSocket frontend/get_translations);
  - each entity's integration, translation key and display precision (WebSocket
    config/entity_registry/list_for_display);
  - its unit for temperatures (REST /api/config), for climate entities.
These are asked for once a session, when the dashboard loads (prepare), and kept
in KOReader's cache folder, so states read the same while Home Assistant can't
be reached. Until they're known, states show as before: KOReader's own
translation of on, off and closed, else as they are.
]]

local json = require("json")
local logger = require("logger")
local HAUtil = require("ha_util")

local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
if not ok_lfs then
    lfs = require("lfs") -- outside KOReader, e.g. in tests
end

---@class HAStates
---@field client HAClient|nil
---@field cache_dir string
local HAStates = {}
HAStates.__index = HAStates

--- Where the translations and display settings are kept: KOReader's cache folder.
function HAStates.defaultCacheDir()
    return require("datastorage"):getDataDir() .. "/cache/ha_dashboard"
end

--- Create the store.
---@param o table "client (HAClient), and optionally cache_dir and koreader_language (e.g. nl_NL; default: KOReader's)"
---@return HAStates
function HAStates:new(o)
    o = o or {}
    o.cache_dir = o.cache_dir or HAStates.defaultCacheDir()
    return setmetatable(o, self)
end

--- Home Assistant's code for the language states are shown in: KOReader's.
---@return string
function HAStates:language()
    local lang = self.koreader_language
    if lang == nil then
        local ok, GetText = pcall(require, "gettext")
        lang = ok and GetText.current_lang or nil
    end
    return HAUtil.haLanguage(lang)
end

local function readJson(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local ok, data = pcall(json.decode, text)
    return ok and type(data) == "table" and data or nil
end

--- The saved data for the current language, loaded once (and again after a language change).
---@private
function HAStates:_load()
    local language = self:language()
    if self.loaded_language == language then
        return
    end
    self.loaded_language = language
    self.cache_path = string.format("%s/states-%s.json", self.cache_dir, language)
    local saved = readJson(self.cache_path) or {}
    self.translations = type(saved.translations) == "table" and saved.translations or {}
    self.display = type(saved.display) == "table" and saved.display or {} -- entity ID -> { tk, pl, dp }
    self.temperature_unit = type(saved.temperature_unit) == "string" and saved.temperature_unit or self.temperature_unit
    self.locale = type(saved.locale) == "table" and saved.locale or self.locale
    self.fresh = {} -- integrations whose translations were asked for this session
end

--- Keep what's known for next time.
---@private
function HAStates:_save()
    local sofar = self.cache_dir:sub(1, 1) == "/" and "" or "."
    for segment in self.cache_dir:gmatch("[^/]+") do
        sofar = sofar .. "/" .. segment
        if lfs.attributes(sofar, "mode") ~= "directory" then
            lfs.mkdir(sofar)
        end
    end
    local file = io.open(self.cache_path, "w")
    if file then
        file:write(json.encode({ translations = self.translations, display = self.display,
            temperature_unit = self.temperature_unit, locale = self.locale }))
        file:close()
    end
end

--- Ask Home Assistant for what's needed to show these entities' states, unless
--- already done this session. Blocks while it asks; call it when the dashboard loads.
---@param entity_ids string[]
function HAStates:prepare(entity_ids)
    self:_load()
    if not self.client then
        return
    end
    local changed = false

    if not self.display_fetched then
        local entries, err = self.client:getEntityDisplay()
        if entries then
            self.display_fetched = true
            self.display = {}
            for _, entry in ipairs(entries) do
                if type(entry) == "table" and type(entry.ei) == "string" then
                    self.display[entry.ei] = { tk = entry.tk, pl = entry.pl, dp = entry.dp }
                end
            end
            changed = true
        else
            logger.warn("HAStates: couldn't get the entity registry:", err)
        end
    end

    if not self.unit_fetched then
        local unit, err = self.client:getTemperatureUnit()
        if unit then
            self.unit_fetched = true
            changed = changed or unit ~= self.temperature_unit
            self.temperature_unit = unit
        else
            logger.warn("HAStates: couldn't get the temperature unit:", err)
        end
    end

    if not self.locale_fetched and self.client.getLocalePreferences then
        local locale, err = self.client:getLocalePreferences()
        if locale then
            self.locale_fetched = true
            self.locale = locale
            changed = true
        else
            logger.warn("HAStates: couldn't get the language and region settings:", err)
        end
    end

    -- The domains of the entities, and the integrations they belong to.
    local wanted, missing = {}, {}
    for _, entity_id in ipairs(entity_ids) do
        local domain = HAUtil.domainOf(entity_id)
        if domain then wanted[domain] = true end
        local display = self.display[entity_id]
        if display and type(display.pl) == "string" then wanted[display.pl] = true end
    end
    for integration in pairs(wanted) do
        if not self.fresh[integration] then
            table.insert(missing, integration)
        end
    end
    if #missing > 0 then
        table.sort(missing)
        local translations, err = self.client:getTranslations(self:language(), missing)
        if translations then
            for key, text in pairs(translations) do
                self.translations[key] = text
            end
            for _, integration in ipairs(missing) do
                self.fresh[integration] = true
            end
            changed = true
        else
            logger.warn("HAStates: couldn't get the translations:", err)
        end
    end

    if changed then
        self:_save()
    end
end

--- What HAUtil.formatState needs for an entity.
---@private
function HAStates:_context(entity_id)
    self:_load()
    return { translations = self.translations, display = self.display[entity_id], language = self.loaded_language }
end

--- An entity's state as Home Assistant shows it.
---@param entity table "Entity state object from the Home Assistant API"
---@param unit string|nil "A card's own unit, instead of the entity's"
---@return string "As shown, e.g. "21,4 °C""
---@return string|nil "For a number: the number alone"
---@return string|nil "For a number with a unit: the unit"
function HAStates:text(entity, unit)
    local context = self:_context(entity.entity_id)
    context.unit = unit
    return HAUtil.formatState(entity, context)
end

--- Home Assistant's unit for temperatures (°C until known).
---@return string
--- The day weeks start on for the token's user (see HAUtil.firstWeekday).
---@return number "As os.date's wday: 1 for Sunday, 2 for Monday, ..."
function HAStates:firstWeekday()
    self:_load()
    return HAUtil.firstWeekday(self.locale, self:language())
end

--- Whether the token's user wants a 12-hour clock (see HAUtil.twelveHourClock).
---@return boolean
function HAStates:twelveHourClock()
    self:_load()
    local system = G_reader_settings ~= nil and G_reader_settings:isTrue("twelve_hour_clock")
    return HAUtil.twelveHourClock(self.locale, self:language(), system)
end

function HAStates:temperatureUnit()
    self:_load()
    return self.temperature_unit or "°C"
end

--- A temperature as Home Assistant's thermostat shows it: with as many decimals
--- as `decimals`, the language's decimal sign, and the unit.
---@param value number
---@param decimals number
---@param with_unit boolean|nil
---@return string
function HAStates:temperatureText(value, decimals, with_unit)
    self:_load()
    local text = HAUtil.formatNumber(string.format("%." .. decimals .. "f", value), nil, self.loaded_language)
    if with_unit then
        local unit = self:temperatureUnit()
        text = text .. HAUtil.blankBeforeUnit(unit, self.loaded_language) .. unit
    end
    return text
end

--- An attribute's name as Home Assistant shows it, e.g. "Effect".
---@param entity table
---@param attribute string
---@return string
function HAStates:attributeName(entity, attribute)
    return HAUtil.attributeName(entity, attribute, self:_context(entity.entity_id).translations)
end

--- An attribute's value as Home Assistant's entity card shows it, with the card's unit.
---@param entity table
---@param attribute string
---@param unit string|nil
---@return string
function HAStates:attributeText(entity, attribute, unit)
    return HAUtil.formatAttribute(entity, attribute, unit, self:_context(entity.entity_id))
end

--- An entity's attributes as Home Assistant's more-info dialog lists them (see HAUtil.attributeLines).
---@param entity table
---@return table "Lines of text"
function HAStates:attributeLines(entity)
    return HAUtil.attributeLines(entity, self:_context(entity.entity_id))
end

return HAStates
