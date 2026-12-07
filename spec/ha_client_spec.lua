-- How the Home Assistant client copes with connection failures and bad responses.

local Fakes = require("spec.support.koreader_fakes")

describe("HAClient", function()
    local http, socketutil, HAClient, client

    before_each(function()
        Fakes.install()

        -- `http.request` behaves as `http.respond` says: a status and body,
        -- LuaSocket's nil + error (e.g. "timeout"), or raising an error.
        http = { requests = {} }
        http.respond = function() return 200, "[]" end
        function http.request(params)
            table.insert(http.requests, params)
            local status, body_or_err, raise = http.respond(params)
            if raise then
                error(raise)
            end
            if status == nil then
                return nil, body_or_err
            end
            params.sink(body_or_err)
            return 1, status
        end

        socketutil = { calls = {} }
        function socketutil:set_timeout(block, total)
            table.insert(self.calls, { "set", block, total })
        end
        function socketutil:reset_timeout()
            table.insert(self.calls, { "reset" })
        end

        package.loaded["socket.http"] = http
        package.loaded["socketutil"] = socketutil
        package.loaded["ltn12"] = {
            sink = { table = function(t) return function(chunk) table.insert(t, chunk) end end },
            source = { string = function(s) return s end },
        }
        -- Bodies are written as Lua table constructors, e.g. '{ { entity_id = "a" } }'.
        package.loaded["json"] = {
            encode = function() return "{}" end,
            decode = function(body)
                local chunk = assert(loadstring("return " .. body))
                return chunk()
            end,
        }

        HAClient = require("ha_client")
        client = HAClient:new { base_url = "http://ha.local:8123", token = "secret" }
    end)

    it("returns the numeric history by entity ID, from the minimal response", function()
        http.respond = function() return 200, [[{ {
            { entity_id = "sensor.a", state = "20.5", last_changed = "2026-11-30T10:20:31+00:00" },
            { state = "unavailable", last_changed = "2026-11-30T10:22:31+00:00" },
            { state = "21", last_changed = "2026-11-30T10:25:31+00:00" },
        } }]] end
        local history = client:getHistory({ "sensor.a" }, 1796000000, 1796034031)
        assert.are.same({ { t = 1796034031, v = 20.5 }, { t = 1796034331, v = 21 } }, history["sensor.a"])
        local url = require("socket.url").unescape(http.requests[1].url)
        assert.truthy(url:find("/api/history/period/2026-11-30T00:53:20+00:00?", 1, true))
        assert.truthy(url:find("end_time=2026-11-30T10:20:31+00:00", 1, true))
        assert.truthy(url:find("filter_entity_id=sensor.a&", 1, true))
        assert.truthy(url:find("&minimal_response&no_attributes", 1, true))
    end)

    it("asks for a calendar's events between two moments, and returns them", function()
        http.respond = function() return 200, [[{
            { summary = "Dentist", start = { dateTime = "2026-12-10T10:15:00+01:00" },
              ["end"] = { dateTime = "2026-12-10T11:00:00+01:00" } },
            { summary = "Holiday", start = { date = "2026-12-22" }, ["end"] = { date = "2026-12-27" } },
        }]] end
        local events = client:getCalendarEvents("calendar.family", 1796000000, 1796034031)
        assert.are.equal(2, #events)
        assert.are.equal("Dentist", events[1].summary)
        local url = require("socket.url").unescape(http.requests[1].url)
        assert.truthy(url:find("/api/calendars/calendar.family?start=2026-11-30T00:53:20+00:00"
            .. "&end=2026-11-30T10:20:31+00:00", 1, true))
        assert.are.equal("Bearer secret", http.requests[1].headers["Authorization"])
    end)

    it("returns the states by entity ID", function()
        http.respond = function() return 200, '{ { entity_id = "light.a", state = "on" }, { entity_id = "light.b" } }' end
        local states = client:getAllStates()
        assert.are.equal("on", states["light.a"].state)
        assert.truthy(states["light.b"])
    end)

    it("calls the API with the token", function()
        client:getAllStates()
        assert.are.equal("http://ha.local:8123/api/states", http.requests[1].url)
        assert.are.equal("Bearer secret", http.requests[1].headers["Authorization"])
    end)

    it("reports a timeout or refused connection", function()
        for _, err in ipairs({ "timeout", "connection refused" }) do
            http.respond = function() return nil, err end
            local states, message = client:getAllStates()
            assert.is_nil(states)
            assert.are.equal("Connection failed: " .. err, message)
        end
    end)

    it("reports an error raised by the network library instead of crashing", function()
        http.respond = function() return nil, nil, "host not found" end
        local states, message
        assert.has_no.errors(function() states, message = client:getAllStates() end)
        assert.is_nil(states)
        assert.matches("^Connection failed: .*host not found", message)
    end)

    it("always restores KOReader's socket timeouts, also after a failure", function()
        http.respond = function() return nil, nil, "host not found" end
        client:getAllStates()
        http.respond = function() return nil, "timeout" end
        client:getAllStates()
        assert.are.same({ { "set", 5, 20 }, { "reset" }, { "set", 5, 20 }, { "reset" } }, socketutil.calls)
    end)

    it("explains HTTP errors", function()
        local cases = {
            [401] = "Token not accepted, check your token",
            [404] = "API not found, check your URL",
            [500] = "Request failed with status 500",
            [502] = "Request failed with status 502",
        }
        for status, expected in pairs(cases) do
            http.respond = function() return status, "" end
            local states, message = client:getAllStates()
            assert.is_nil(states)
            assert.are.equal(expected, message)
        end
    end)

    it("rejects a response that isn't valid JSON, e.g. a captive portal page", function()
        http.respond = function() return 200, "<html>Please log in to the Wi-Fi</html>" end
        local states, message = client:getAllStates()
        assert.is_nil(states)
        assert.are.equal("Invalid response", message)
    end)

    it("works again once the connection is restored", function()
        http.respond = function() return nil, "timeout" end
        assert.is_nil(client:getAllStates())
        http.respond = function() return 200, '{ { entity_id = "light.a", state = "off" } }' end
        assert.are.equal("off", client:getAllStates()["light.a"].state)
    end)

    it("reports a failed service call", function()
        http.respond = function() return nil, "timeout" end
        local result, message = client:callService("light", "toggle", { entity_id = "light.a" })
        assert.is_nil(result)
        assert.are.equal("Connection failed: timeout", message)
    end)

    it("gives a service call less time than other requests, as the tapped tile waits on it", function()
        client:callService("light", "toggle", { entity_id = "light.a" })
        assert.are.same({ { "set", 5, 5 }, { "reset" } }, socketutil.calls)
    end)
end)
