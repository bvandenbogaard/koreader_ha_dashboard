--[[
Client for Home Assistant's REST API (https://developers.home-assistant.io/docs/api/rest/):
states, services and service calls, plus the public files of its web frontend
used for icons. Every call returns its result, or nil and a translated error
message; requests time out quickly so an unreachable server doesn't freeze KOReader.
]]

local http = require("socket.http")
local ltn12 = require("ltn12")
local json = require("json")
local logger = require("logger")
local socketutil = require("socketutil")
local HAUtil = require("ha_util")
local _ = require("ha_gettext")
local T = require("ffi/util").template

-- Keep requests short so an unreachable Home Assistant doesn't freeze the UI.
local BLOCK_TIMEOUT = 5   -- seconds without receiving any data
local TOTAL_TIMEOUT = 20  -- seconds for the whole request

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
---@param path string "API endpoint path"
---@param use_token boolean|nil "Whether to send the token"
---@param body string|nil "Request body, if applicable"
---@return number|string "HTTP status code, or the connection error (e.g. \"timeout\")"
---@return string "HTTP response body"
function HAClient:_request(method, path, use_token, body)
    local url = string.format("%s%s", self.base_url, path)
    local response = {}
    local headers = {}

    if use_token and self.token then
        headers["Authorization"] = "Bearer " .. self.token
    end

    if body then
        headers["Content-Length"] = tostring(#body)
        headers["Content-Type"] = "application/json"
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

    socketutil:set_timeout(BLOCK_TIMEOUT, TOTAL_TIMEOUT)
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

--- Get list of domains and respective services available in Home Assistant.
---@return table|nil "Returns an array of service objects. Each object contains the domain and which services it contains."
---@return string|nil "Error message if the request fails"
function HAClient:getServices()
    logger.info("HAClient: Getting services")
    local status, resp_body = self:_request("GET", "/api/services", true)
    return self:_handleResponse(status, resp_body)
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

--- Gets the sorted service names for one domain (e.g. `toggle`, `turn_on` for `light`).
---@param domain string|nil "Domain of the entity"
---@return table|nil "Sorted list of service names, or nil on failure"
---@return string|nil "Error message if the request fails"
function HAClient:getServiceNames(domain)
    local services, err = self:getServices()
    if not services then
        return nil, err
    end
    return HAUtil.serviceNamesForDomain(services, domain)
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
    local status, resp_body = self:_request("POST", string.format("/api/services/%s/%s", domain, service), true, body)
    return self:_handleResponse(status, resp_body)
end

return HAClient
