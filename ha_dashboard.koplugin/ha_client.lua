--[[
Client for Home Assistant's REST API (https://developers.home-assistant.io/docs/api/rest/):
states and service calls, plus the public files of its web frontend used for
icons, and (over the WebSocket API, see ha_websocket.lua) the dashboards and the
rules for which icon an entity gets. Every call returns its result, or nil and a translated error
message; requests time out quickly so an unreachable server doesn't freeze KOReader.
]]

local http = require("socket.http")
local ltn12 = require("ltn12")
local socket_url = require("socket.url")
local json = require("json")
local logger = require("logger")
local socketutil = require("socketutil")
local HALovelace = require("ha_lovelace")
local HAUtil = require("ha_util")
local HAWebSocket = require("ha_websocket")
local _ = require("ha_gettext")
local T = require("ffi/util").template

-- Keep requests short so an unreachable Home Assistant doesn't freeze the UI.
local BLOCK_TIMEOUT = 5   -- seconds without receiving any data
local TOTAL_TIMEOUT = 20  -- seconds for the whole request
-- A tapped tile stays inverted and KOReader waits while its service call runs, so
-- that gets less time. Home Assistant only answers once the service has finished,
-- which takes a second or two for slow (e.g. cloud) devices.
local SERVICE_TIMEOUT = 5 -- seconds, both without data and for the whole request

---@class HAClient
---@field base_url string "Home Assistant's URL, e.g. http://homeassistant.local:8123"
---@field token string "Long-lived access token"
local HAClient = {}
HAClient.__index = HAClient

--- Create a client for one Home Assistant.
---@param settings table "{ base_url = ..., token = ... }"
---@return HAClient
function HAClient:new(settings)
    local obj = {
        base_url = settings.base_url,
        token = settings.token,
    }
    setmetatable(obj, self)
    return obj
end

--- Perform an HTTP request to the Home Assistant API.
---@private
---@param method string "HTTP method (GET, POST, etc.)"
---@param path string "API endpoint path, or a whole URL"
---@param use_token boolean|nil "Whether to send the token"
---@param body string|nil "Request body, if applicable"
---@param content_type string|nil "The body's type (default: JSON)"
---@param timeout number|nil "Seconds for the whole request (default: BLOCK_TIMEOUT without data, TOTAL_TIMEOUT in all)"
---@return number|string "HTTP status code, or the connection error (e.g. \"timeout\")"
---@return string "HTTP response body"
function HAClient:_request(method, path, use_token, body, content_type, timeout)
    local url = path:match("^https?://") and path or string.format("%s%s", self.base_url, path)
    local response = {}
    local headers = {}

    if use_token and self.token then
        headers["Authorization"] = "Bearer " .. self.token
    end

    if body then
        headers["Content-Length"] = tostring(#body)
        headers["Content-Type"] = content_type or "application/json"
    end

    local params = {
        url = url,
        method = method,
        headers = headers,
        sink = ltn12.sink.table(response),
    }

    if body then
        params.source = ltn12.source.string(body)
    end

    socketutil:set_timeout(math.min(BLOCK_TIMEOUT, timeout or BLOCK_TIMEOUT), timeout or TOTAL_TIMEOUT)
    local ok, result, status = pcall(http.request, params)
    socketutil:reset_timeout()

    if not ok then
        -- http.request raised an error; pcall puts the message in `result`
        return tostring(result), ""
    end
    -- On a connection failure http.request returns nil plus an error string (e.g. "timeout")
    return status, table.concat(response)
end

--- Handle the response from the Home Assistant API.
---@private
---@param status number "HTTP status code"
---@param body string "Response body"
---@param success_callback function|nil "Optional callback for successful responses"
---@return table|nil "Parsed response data or nil if an error occurred"
---@return string|nil "Error message if an error occurred"
function HAClient:_handleResponse(status, body, success_callback)
    if status == 200 then
        local ok, data = pcall(json.decode, body)
        if ok and type(data) == "table" then
            return success_callback and success_callback(data) or data
        else
            logger.err("HAClient: Failed to parse JSON or response invalid")
            return nil, _("Invalid response")
        end
    elseif status == 401 then
        logger.err("HAClient: Token not accepted, check your token")
        return nil, _("Token not accepted, check your token")
    elseif status == 403 then
        logger.err("HAClient: Unexpected API response, check your URL")
        return nil, _("Unexpected API response, check your URL")
    elseif status == 404 then
        logger.err("HAClient: API not found, check your URL")
        return nil, _("API not found, check your URL")
    elseif type(status) ~= "number" then
        logger.err("HAClient: Connection failed: " .. tostring(status))
        -- "Connection failed" is shared with KOReader, so it's translated.
        return nil, _("Connection failed") .. ": " .. tostring(status)
    else
        logger.err("HAClient: Request failed with status " .. tostring(status))
        return nil, T(_("Request failed with status %1"), status)
    end
end

--- Check the availability of the Home Assistant host.
---@return string|nil "Host response or nil if not available"
---@return string|nil "Error message if the host is not available"
function HAClient:getHostStatus()
    logger.info("HAClient: Checking the availability of the Home Assistant host")
    local status, body = self:_request("GET", "/", false)
    if status == 200 then
        return body
    else
        logger.err("HAClient: Host response was not OK, check your URL")
        return nil, _("Host response was not OK, check your URL")
    end
end

--- Check the availability of the Home Assistant API.
---@return table|nil "API status or nil if not available"
---@return string|nil "Error message if the API is not available"
function HAClient:getAPIStatus()
    logger.info("HAClient: Checking the availability of the Home Assistant API")
    local status, body = self:_request("GET", "/api/", true)
    return self:_handleResponse(status, body)
end

--- Get all states from Home Assistant.
---@return table|nil "Table of entity states indexed by entity ID or nil if not available"
---@return string|nil "Error message if the request fails"
function HAClient:getAllStates()
    -- Runs on every poll, so only at debug level.
    logger.dbg("HAClient: Getting all states")
    local status, body = self:_request("GET", "/api/states", true)
    return self:_handleResponse(status, body, function(data)
        local states_by_id = {}
        for _, entity in ipairs(data) do
            if entity.entity_id then
                states_by_id[entity.entity_id] = entity
            end
        end
        return states_by_id
    end)
end

--- The dashboards this user can open, from Home Assistant's frontend panels (WebSocket API).
---@return table|nil "{ { title, url_path } }, the default dashboard first (see HALovelace.dashboards)"
---@return string|nil "What went wrong, for the log"
function HAClient:getDashboards()
    logger.dbg("HAClient: Getting the dashboards")
    local panels, err = HAWebSocket.command(self.base_url, self.token, { type = "get_panels" })
    if type(panels) ~= "table" then
        return nil, err or "no panels in the answer"
    end
    return HALovelace.dashboards(panels)
end

--- The numeric states of some entities over a period, from Home Assistant's
--- history (REST /api/history/period): only the states, as numbers, with when
--- they began. States that aren't numbers (unavailable, ...) are left out.
---@param entity_ids string[]
---@param start_time number "Seconds since 1970 (UTC)"
---@param end_time number "Seconds since 1970 (UTC)"
---@return table|nil "{ [entity_id] = { { t = seconds, v = number }, ... } }"
---@return string|nil "Error message if the request fails"
function HAClient:getHistory(entity_ids, start_time, end_time)
    local function iso(seconds)
        return socket_url.escape(os.date("!%Y-%m-%dT%H:%M:%S", seconds) .. "+00:00")
    end
    local path = string.format("/api/history/period/%s?filter_entity_id=%s&end_time=%s&minimal_response&no_attributes",
        iso(start_time), table.concat(entity_ids, ","), iso(end_time))
    logger.dbg("HAClient: Getting history for", table.concat(entity_ids, ","))
    local status, body = self:_request("GET", path, true)
    return self:_handleResponse(status, body, function(data)
        local history = {}
        for _, states in ipairs(data) do
            -- With minimal_response, only the first state has its entity_id.
            local entity_id = type(states) == "table" and type(states[1]) == "table" and states[1].entity_id
            if entity_id then
                local points = {}
                for _, item in ipairs(states) do
                    local t = HAUtil.parseTime(item.last_changed or item.last_updated)
                    local v = tonumber(item.state)
                    if t and v then
                        table.insert(points, { t = t, v = v })
                    end
                end
                history[entity_id] = points
            end
        end
        return history
    end)
end

--- A calendar's events between two moments (Home Assistant's calendar API), as
--- Home Assistant sends them: { summary, start, end, description, location },
--- start and end each { dateTime = "2026-12-01T10:00:00+01:00" } or, for an
--- event lasting whole days, { date = "2026-12-01" } (the end day not included).
---@param entity_id string "A calendar entity, e.g. calendar.family"
---@param start_time number "Seconds since 1970 (UTC)"
---@param end_time number "Seconds since 1970 (UTC)"
---@return table|nil "The events"
---@return string|nil "Error message if the request fails"
function HAClient:getCalendarEvents(entity_id, start_time, end_time)
    local function iso(seconds)
        return socket_url.escape(os.date("!%Y-%m-%dT%H:%M:%S", seconds) .. "+00:00")
    end
    -- An entity ID needs no escaping (letters, digits, _ and one dot), as in getHistory.
    local path = string.format("/api/calendars/%s?start=%s&end=%s", entity_id, iso(start_time), iso(end_time))
    logger.dbg("HAClient: Getting events of", entity_id)
    local status, body = self:_request("GET", path, true)
    return self:_handleResponse(status, body, function(data)
        local events = {}
        for _, event in ipairs(type(data) == "table" and data or {}) do
            if type(event) == "table" then
                table.insert(events, event)
            end
        end
        return events
    end)
end

--- An image, e.g. a picture card's (/local/...) or a camera's snapshot
--- (an entity's entity_picture). Only a path on Home Assistant gets the token;
--- other addresses are asked without. The address isn't logged: an entity's
--- picture has an access token in it.
---@param path string "A path on Home Assistant, or a whole URL"
---@return string|nil "The image's bytes"
---@return string|nil "What went wrong, for the log"
function HAClient:getImage(path)
    local absolute = path:match("^https?://") ~= nil
    local own = not absolute or path:sub(1, #self.base_url + 1) == self.base_url .. "/"
    local status, body = self:_request("GET", path, own)
    if status == 200 and body ~= "" then
        return body
    end
    return nil, type(status) == "number" and ("status " .. status) or tostring(status)
end

--- Long-term statistics of some entities over a period, e.g. hourly means
--- (WebSocket recorder/statistics_during_period), as used by statistics graphs.
---@param entity_ids string[]
---@param start_time number "Seconds since 1970 (UTC)"
---@param end_time number "Seconds since 1970 (UTC)"
---@param period string "5minute, hour, day, week or month"
---@param stat_type string "mean, min, max, state, sum or change"
---@return table|nil "{ [entity_id] = { { t = start of the period, seconds, v = number }, ... } }"
---@return string|nil "What went wrong, for the log"
function HAClient:getStatistics(entity_ids, start_time, end_time, period, stat_type)
    local function iso(seconds)
        return os.date("!%Y-%m-%dT%H:%M:%S", seconds) .. "+00:00"
    end
    local result, err = HAWebSocket.command(self.base_url, self.token, {
        type = "recorder/statistics_during_period",
        start_time = iso(start_time),
        end_time = iso(end_time),
        statistic_ids = entity_ids,
        period = period,
        types = { stat_type },
    })
    if type(result) ~= "table" then
        return nil, err or "no statistics in the answer"
    end
    local statistics = {}
    for entity_id, rows in pairs(result) do
        local points = {}
        for _, row in ipairs(type(rows) == "table" and rows or {}) do
            -- start is in milliseconds.
            local t, v = tonumber(row.start), tonumber(row[stat_type])
            if t and v then
                table.insert(points, { t = t / 1000, v = v })
            end
        end
        statistics[entity_id] = points
    end
    return statistics
end

--- Home Assistant's translations of entity states (and their attributes and units)
--- for some integrations: the "entity_component" texts per domain and device
--- class, and the "entity" texts of integrations' own entities (WebSocket API).
---@param language string "Home Assistant's language code, e.g. "nl""
---@param integrations string[] "Domains and integrations, e.g. { "light", "hue" }"
---@return table|nil "{ ["component.binary_sensor.entity_component.door.state.on"] = "Open", ... }"
---@return string|nil "What went wrong, for the log"
function HAClient:getTranslations(language, integrations)
    logger.dbg("HAClient: Getting translations for", language, table.concat(integrations, ", "))
    local resources = {}
    for _, category in ipairs({ "entity_component", "entity" }) do
        local result, err = HAWebSocket.command(self.base_url, self.token, {
            type = "frontend/get_translations",
            language = language,
            category = category,
            integration = integrations,
        })
        if type(result) ~= "table" or type(result.resources) ~= "table" then
            return nil, err or "no translations in the answer"
        end
        for key, text in pairs(result.resources) do
            if type(text) == "string" then
                resources[key] = text
            end
        end
    end
    return resources
end

--- Home Assistant's unit for temperatures, °C or °F (REST /api/config), which
--- climate entities' temperatures are in.
---@return string|nil
---@return string|nil "What went wrong, for the log"
function HAClient:getTemperatureUnit()
    local status, body = self:_request("GET", "/api/config", true)
    local config, err = self:_handleResponse(status, body)
    local unit_system = config and type(config.unit_system) == "table" and config.unit_system or {}
    if type(unit_system.temperature) ~= "string" then
        return nil, err or "no unit in the answer"
    end
    return unit_system.temperature
end

--- How Home Assistant shows entities, from its entity registry (WebSocket API
--- config/entity_registry/list_for_display): per entity { ei = entity ID,
--- pl = integration, tk = translation key, dp = a sensor's display precision, ... }.
---@return table|nil "List of entries"
---@return string|nil "What went wrong, for the log"
function HAClient:getEntityDisplay()
    logger.dbg("HAClient: Getting the entity registry for display")
    local result, err = HAWebSocket.command(self.base_url, self.token,
        { type = "config/entity_registry/list_for_display" })
    if type(result) ~= "table" or type(result.entities) ~= "table" then
        return nil, err or "no entities in the answer"
    end
    return result.entities
end

--- The language and region settings of the token's user, as Home Assistant's
--- profile page keeps them (WebSocket API frontend/get_user_data, key
--- "language"): { language, number_format, time_format, date_format,
--- first_weekday, time_zone }; empty when the user never changed them.
---@return table|nil
---@return string|nil "What went wrong, for the log"
function HAClient:getLocalePreferences()
    local result, err = HAWebSocket.command(self.base_url, self.token,
        { type = "frontend/get_user_data", key = "language" })
    if type(result) ~= "table" then
        return nil, err or "no answer"
    end
    return type(result.value) == "table" and result.value or {}
end

--- The ID of the Home Assistant user the token belongs to (WebSocket API auth/current_user).
---@return string|nil
---@return string|nil "What went wrong, for the log"
function HAClient:getCurrentUserId()
    local result, err = HAWebSocket.command(self.base_url, self.token, { type = "auth/current_user" })
    if type(result) ~= "table" or type(result.id) ~= "string" then
        return nil, err or "no user in the answer"
    end
    return result.id
end

--- A dashboard's configuration: its views and cards (WebSocket API lovelace/config).
---@param url_path string|nil "The dashboard's url_path; nil or "lovelace" for the default one"
---@return table|nil "The configuration, or nil on failure"
---@return string|nil "What went wrong, for the log"
---@return string|nil "Home Assistant's error code; "config_not_found" for a dashboard it generates itself"
function HAClient:getDashboardConfig(url_path)
    logger.dbg("HAClient: Getting dashboard", url_path)
    local result, err, code = HAWebSocket.command(self.base_url, self.token,
        { type = "lovelace/config", url_path = HALovelace.configUrlPath(url_path) })
    if type(result) ~= "table" then
        return nil, err or "no configuration in the answer", code
    end
    return result
end

--- Gets a JSON file of Home Assistant's web frontend, such as its icon data.
--- These files are public, so the token isn't sent.
---@param path string "e.g. /static/mdi/iconMetadata.json"
---@return table|nil "Parsed JSON, or nil on failure"
---@return string|nil "Error message if the request fails"
function HAClient:getFrontendJson(path)
    logger.dbg("HAClient: Getting", path)
    local status, body = self:_request("GET", path, false)
    return self:_handleResponse(status, body)
end

--- Gets Home Assistant's rules for the icon of entities without one of their own,
--- per domain and device class, by state (see HAIcons:entityIcons). Only its
--- WebSocket API offers these.
---@return table|nil "{ domain = { device_class or "_" = { default, state } } }, or nil on failure"
---@return string|nil "What went wrong, for the log"
function HAClient:getEntityIcons()
    logger.dbg("HAClient: Getting the icon rules")
    local result, err = HAWebSocket.command(self.base_url, self.token,
        { type = "frontend/get_icons", category = "entity_component" })
    if type(result) == "table" and type(result.resources) == "table" then
        return result.resources
    end
    return nil, err or "no icon rules in the answer"
end

--[[
Logging in with a username and password, to create a long-lived access token
without typing one (https://developers.home-assistant.io/docs/auth_api/):
  1. startLogin: begin a login flow for Home Assistant's own user accounts;
  2. loginStep: send the username and password, then any two-factor code it asks
     for, until the flow ends with an authorization code;
  3. createToken: trade that code for a short-lived session, use the session to
     create a long-lived token (WebSocket API), and end the session again.
The password and session are never stored; only the long-lived token is.
]]

--- The client ID and redirect URI the login flow uses: this Home Assistant's own
--- address, which it accepts without any registration.
---@private
function HAClient:_loginClient()
    return self.base_url .. "/", self.base_url .. "/?auth_callback=1"
end

--- Decode a login answer; Home Assistant answers its errors as JSON too.
---@private
function HAClient:_loginResponse(status, body)
    local ok, data = pcall(json.decode, body)
    if status == 200 and ok and type(data) == "table" then
        return data
    end
    if ok and type(data) == "table" and type(data.message) == "string" then
        logger.err("HAClient: Login failed: " .. data.message)
        return nil, data.message
    end
    return self:_handleResponse(status, body)
end

--- Start logging in with a username and password.
---@return table|nil "The flow's first step: { flow_id, type = "form", step_id = "init" }"
---@return string|nil "Error message"
function HAClient:startLogin()
    logger.info("HAClient: Starting a login")
    local client_id, redirect_uri = self:_loginClient()
    -- Written out, as the JSON libraries spell null differently.
    local body = string.format('{"client_id":%s,"handler":["homeassistant",null],"redirect_uri":%s}',
        json.encode(client_id), json.encode(redirect_uri))
    return self:_loginResponse(self:_request("POST", "/auth/login_flow", false, body))
end

--- Answer the current step of a login: { username, password } first, then
--- { code } when Home Assistant asks for a two-factor code.
---@param flow_id string
---@param answers table
---@return table|nil "The next step (type "form", with step_id and errors), or the end (type "create_entry", result = authorization code)"
---@return string|nil "Error message"
function HAClient:loginStep(flow_id, answers)
    local data = { client_id = (self:_loginClient()) }
    for k, v in pairs(answers) do data[k] = v end
    return self:_loginResponse(self:_request("POST", "/auth/login_flow/" .. flow_id, false, json.encode(data)))
end

--- Form-encode a table, for Home Assistant's token endpoints.
local function formEncode(fields)
    local parts = {}
    for k, v in pairs(fields) do
        table.insert(parts, socket_url.escape(k) .. "=" .. socket_url.escape(v))
    end
    return table.concat(parts, "&")
end

--- Create a long-lived access token with the authorization code a login ended with.
---@param code string "The login's authorization code"
---@param client_name string "Name the token gets in the user's profile; must be new"
---@param lifespan_days number "How long the token stays valid"
---@return string|nil "The long-lived access token"
---@return string|nil "Error message"
function HAClient:createToken(code, client_name, lifespan_days)
    local client_id = self:_loginClient()
    local form = "application/x-www-form-urlencoded"
    local session, err = self:_loginResponse(self:_request("POST", "/auth/token", false,
        formEncode({ grant_type = "authorization_code", code = code, client_id = client_id }), form))
    if not (session and session.access_token) then
        return nil, err or _("Invalid response")
    end

    local token, ws_err = HAWebSocket.command(self.base_url, session.access_token, {
        type = "auth/long_lived_access_token",
        client_name = client_name,
        lifespan = lifespan_days,
    })

    -- The session isn't needed anymore, whatever happened.
    if session.refresh_token then
        self:_request("POST", "/auth/revoke", false, formEncode({ token = session.refresh_token }), form)
    end

    if type(token) ~= "string" then
        logger.err("HAClient: Couldn't create a token: " .. tostring(ws_err))
        return nil, T(_("Couldn't create a token: %1"), tostring(ws_err))
    end
    logger.info("HAClient: Created a long-lived access token named " .. client_name)
    return token
end

--- Calls a service within a specific domain. Will return when the service has been executed.
---@param domain string "Domain of the service (e.g., 'light', 'switch')"
---@param service string "Service to call (e.g., 'turn_on', 'toggle')"
---@param data table "Data to send with the service call, if applicable"
---@return table|nil "Response from the service call or nil if not available"
---@return string|nil "Error message if the request fails"
function HAClient:callService(domain, service, data)
    logger.info(string.format("HAClient: Calling service '%s.%s' with data: %s", domain, service, json.encode(data)))
    local body = data and json.encode(data) or "{}"
    local status, resp_body = self:_request("POST", string.format("/api/services/%s/%s", domain, service), true, body,
        nil, SERVICE_TIMEOUT)
    return self:_handleResponse(status, resp_body)
end

return HAClient
