-- Logging in with a username and password to create a long-lived token: the
-- requests the client makes, and what it does with Home Assistant's answers.

local Fakes = require("spec.support.koreader_fakes")

describe("HAClient login", function()
    local http, ws, client, json

    before_each(function()
        Fakes.install()
        json = require("dkjson")
        package.loaded["json"] = json

        -- A Home Assistant answering by path; requests are recorded with their body.
        http = { requests = {}, answers = {} }
        function http.request(params)
            local body = params.source and params.source or nil
            table.insert(http.requests, { url = params.url, method = params.method,
                headers = params.headers, body = body })
            local path = params.url:gsub("^http://ha%.local:8123", "")
            local answer = http.answers[path] or { 404, "{}" }
            params.sink(type(answer[2]) == "string" and answer[2] or json.encode(answer[2]))
            return 1, answer[1]
        end
        package.loaded["socket.http"] = http
        package.loaded["socketutil"] = { set_timeout = function() end, reset_timeout = function() end }
        package.loaded["ltn12"] = {
            sink = { table = function(t) return function(chunk) table.insert(t, chunk) end end },
            source = { string = function(s) return s end },
        }

        -- The WebSocket API: records commands, answers with `ws.result`.
        ws = { commands = {}, result = "llat-token" }
        package.loaded["ha_websocket"] = {
            command = function(base_url, token, message)
                table.insert(ws.commands, { base_url = base_url, token = token, message = message })
                if ws.err then return nil, ws.err end
                return ws.result
            end,
        }

        package.loaded["ha_client"] = nil
        client = require("ha_client"):new { base_url = "http://ha.local:8123" }
    end)

    after_each(function()
        package.loaded["ha_websocket"] = nil
        package.loaded["ha_client"] = nil
    end)

    local function request(path)
        for _, r in ipairs(http.requests) do
            if r.url == "http://ha.local:8123" .. path then return r end
        end
    end

    it("starts a login for Home Assistant's own accounts, as its own client", function()
        http.answers["/auth/login_flow"] = { 200, { type = "form", flow_id = "f1", step_id = "init" } }
        local flow = client:startLogin()
        assert.are.equal("f1", flow.flow_id)

        local body = json.decode(request("/auth/login_flow").body, 1, json.null)
        assert.are.equal("http://ha.local:8123/", body.client_id)
        assert.are.equal("http://ha.local:8123/?auth_callback=1", body.redirect_uri)
        assert.are.equal("homeassistant", body.handler[1])
        assert.are.equal(json.null, body.handler[2]) -- a real JSON null
        assert.is_nil(request("/auth/login_flow").headers["Authorization"])
    end)

    it("sends the answers of a step with the client ID", function()
        http.answers["/auth/login_flow/f1"] = { 200, { type = "form", step_id = "mfa", errors = {} } }
        local step = client:loginStep("f1", { username = "me", password = "pw" })
        assert.are.equal("mfa", step.step_id)
        local body = json.decode(request("/auth/login_flow/f1").body)
        assert.are.same({ client_id = "http://ha.local:8123/", username = "me", password = "pw" }, body)
    end)

    it("passes on Home Assistant's message when it refuses a login", function()
        http.answers["/auth/login_flow"] = { 400, { message = "Invalid client id" } }
        local flow, err = client:startLogin()
        assert.is_nil(flow)
        assert.are.equal("Invalid client id", err)
    end)

    describe("creating the token", function()
        before_each(function()
            http.answers["/auth/token"] = { 200, { access_token = "session", refresh_token = "refresh" } }
            http.answers["/auth/revoke"] = { 200, "" }
        end)

        it("trades the code for a session, creates the token with it, and ends the session", function()
            local token = client:createToken("code 1", "KOReader dashboard", 365)
            assert.are.equal("llat-token", token)

            local token_request = request("/auth/token")
            assert.are.equal("application/x-www-form-urlencoded", token_request.headers["Content-Type"])
            assert.matches("grant_type=authorization_code", token_request.body, 1, true)
            assert.matches("code=code%201", token_request.body, 1, true)

            assert.are.same({
                base_url = "http://ha.local:8123",
                token = "session",
                message = { type = "auth/long_lived_access_token", client_name = "KOReader dashboard", lifespan = 365 },
            }, ws.commands[1])
            assert.are.equal("token=refresh", request("/auth/revoke").body)
        end)

        it("ends the session even when the token can't be created", function()
            ws.err = "KOReader dashboard already exists"
            local token, err = client:createToken("code", "KOReader dashboard", 365)
            assert.is_nil(token)
            assert.matches("already exists", err, 1, true)
            assert.truthy(request("/auth/revoke"))
        end)

        it("fails without asking for a token when the code isn't accepted", function()
            http.answers["/auth/token"] = { 400, { error = "invalid_request" } }
            assert.is_nil(client:createToken("code", "KOReader dashboard", 365))
            assert.are.equal(0, #ws.commands)
        end)
    end)
end)
