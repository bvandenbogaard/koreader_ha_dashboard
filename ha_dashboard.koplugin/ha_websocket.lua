--[[
A minimal, blocking client for Home Assistant's WebSocket API
(https://developers.home-assistant.io/docs/api/websocket/), for the few things
the REST API doesn't offer, such as the default icons per entity type.

`HAWebSocket.command(base_url, token, message)` connects, logs in with the token,
sends one command and returns its result; the connection is closed again.
Speaks just enough of the WebSocket protocol (RFC 6455) for that: text messages,
fragmented messages and pings. https URLs use TLS, set up like KOReader's own
https requests.
]]

local json = require("json")
local socket = require("socket")
local socket_url = require("socket.url")
local mime = require("mime")

local ok_bit, bit = pcall(require, "bit") -- LuaJIT, so in KOReader; not in plain Lua

local TIMEOUT = 10 -- seconds without data before giving up
local OPCODE = { CONTINUATION = 0, TEXT = 1, CLOSE = 8, PING = 9, PONG = 10 }

local HAWebSocket = {}

--- A number as `count` big-endian bytes.
local function bigEndian(n, count)
    local bytes = {}
    for i = count, 1, -1 do
        bytes[i] = string.char(n % 256)
        n = math.floor(n / 256)
    end
    return table.concat(bytes)
end

--- A big-endian number from bytes.
local function fromBigEndian(bytes)
    local n = 0
    for i = 1, #bytes do
        n = n * 256 + bytes:byte(i)
    end
    return n
end

--- A client frame (clients must mask theirs) with the payload and opcode.
---@param payload string
---@param opcode number|nil "Default: text"
---@return string
function HAWebSocket.encodeFrame(payload, opcode)
    local header = string.char(0x80 + (opcode or OPCODE.TEXT)) -- FIN + opcode
    local len = #payload
    if len < 126 then
        header = header .. string.char(0x80 + len)
    elseif len < 65536 then
        header = header .. string.char(0x80 + 126) .. bigEndian(len, 2)
    else
        header = header .. string.char(0x80 + 127) .. bigEndian(len, 8)
    end
    if not ok_bit then
        -- Without bit operations: an all-zero mask, which leaves the payload as it is.
        return header .. "\0\0\0\0" .. payload
    end
    local mask = {}
    for i = 1, 4 do mask[i] = math.random(0, 255) end
    local masked = {}
    for i = 1, len do
        masked[i] = string.char(bit.bxor(payload:byte(i), mask[(i - 1) % 4 + 1]))
    end
    return header .. string.char(mask[1], mask[2], mask[3], mask[4]) .. table.concat(masked)
end

--- Receive exactly n bytes.
local function receive(conn, n)
    if n == 0 then return "" end
    local data, err, partial = conn:receive(n)
    if not data then
        error("connection " .. tostring(err) .. (partial and #partial > 0 and " mid-frame" or ""), 0)
    end
    return data
end

--- Read one frame from the server.
---@return boolean "FIN: last frame of its message"
---@return number "Opcode"
---@return string "Payload"
local function readFrame(conn)
    local b1, b2 = receive(conn, 2):byte(1, 2)
    local fin = b1 >= 128
    local opcode = b1 % 16
    local masked = b2 >= 128
    local len = b2 % 128
    if len == 126 then
        len = fromBigEndian(receive(conn, 2))
    elseif len == 127 then
        len = fromBigEndian(receive(conn, 8))
    end
    local mask = masked and receive(conn, 4) -- servers don't mask, but be lenient
    local payload = receive(conn, len)
    if mask and ok_bit then
        local out = {}
        for i = 1, len do
            out[i] = string.char(bit.bxor(payload:byte(i), mask:byte((i - 1) % 4 + 1)))
        end
        payload = table.concat(out)
    end
    return fin, opcode, payload
end

--- Read the next text message, answering pings on the way.
---@param conn table "A connected socket"
---@return string
function HAWebSocket.readMessage(conn)
    local parts = {}
    while true do
        local fin, opcode, payload = readFrame(conn)
        if opcode == OPCODE.PING then
            conn:send(HAWebSocket.encodeFrame(payload, OPCODE.PONG))
        elseif opcode == OPCODE.CLOSE then
            error("connection closed by Home Assistant", 0)
        elseif opcode == OPCODE.TEXT or opcode == OPCODE.CONTINUATION then
            table.insert(parts, payload)
            if fin then
                return table.concat(parts)
            end
        end
    end
end

--- Read the next message as JSON.
local function readJson(conn)
    local ok, data = pcall(json.decode, HAWebSocket.readMessage(conn))
    if not ok or type(data) ~= "table" then
        error("invalid message from Home Assistant", 0)
    end
    return data
end

--- Open a WebSocket connection to Home Assistant's /api/websocket.
---@return table "The connected socket"
local function open(base_url)
    local url = socket_url.parse(base_url)
    local secure = url.scheme == "https"
    local port = tonumber(url.port) or (secure and 443 or 80)

    local conn = socket.tcp()
    conn:settimeout(TIMEOUT)
    local ok, err = conn:connect(url.host, port)
    if not ok then
        conn:close()
        error("connection failed: " .. tostring(err), 0)
    end
    if secure then
        local ssl = require("ssl")
        -- Like KOReader's https requests (LuaSec's defaults): TLS, no certificate check.
        conn = assert(ssl.wrap(conn, { mode = "client", protocol = "any", verify = "none",
            options = { "all", "no_sslv2", "no_sslv3" } }))
        conn:sni(url.host)
        conn:settimeout(TIMEOUT)
        ok, err = conn:dohandshake()
        if not ok then
            conn:close()
            error("TLS handshake failed: " .. tostring(err), 0)
        end
    end

    local key = {}
    for i = 1, 16 do key[i] = string.char(math.random(0, 255)) end
    local path = (url.path or ""):gsub("/+$", "") .. "/api/websocket"
    local host = url.host .. (url.port and (":" .. url.port) or "")
    conn:send(table.concat({
        "GET " .. path .. " HTTP/1.1",
        "Host: " .. host,
        "Upgrade: websocket",
        "Connection: Upgrade",
        "Sec-WebSocket-Key: " .. (mime.b64(table.concat(key))),
        "Sec-WebSocket-Version: 13",
        "", "",
    }, "\r\n"))

    local status = conn:receive("*l")
    if not (status and status:match("^HTTP/1%.%d 101")) then
        conn:close()
        error("no WebSocket API: " .. tostring(status), 0)
    end
    repeat -- skip the response headers
        local line = conn:receive("*l")
    until not line or line == ""
    return conn
end

--- Log in, send one command and return its result.
---@param base_url string "Home Assistant's URL"
---@param token string "Long-lived access token"
---@param message table "The command, without id, e.g. { type = "frontend/get_icons", ... }"
---@return any|nil "The result, or nil on failure"
---@return string|nil "What went wrong (untranslated, for the log)"
---@return string|nil "Home Assistant's error code when it refused the command, e.g. "config_not_found""
function HAWebSocket.command(base_url, token, message)
    local conn, error_code
    local ok, result = pcall(function()
        conn = open(base_url)
        local hello = readJson(conn)
        if hello.type ~= "auth_required" then
            error("unexpected greeting: " .. tostring(hello.type), 0)
        end
        conn:send(HAWebSocket.encodeFrame(json.encode({ type = "auth", access_token = token })))
        local auth = readJson(conn)
        if auth.type ~= "auth_ok" then
            error("token not accepted", 0)
        end

        local command = { id = 1 }
        for k, v in pairs(message) do command[k] = v end
        conn:send(HAWebSocket.encodeFrame(json.encode(command)))
        while true do
            local reply = readJson(conn)
            if reply.id == 1 and reply.type == "result" then
                if not reply.success then
                    error_code = type(reply.error) == "table" and reply.error.code or nil
                    error("command failed: " .. tostring(reply.error and reply.error.message), 0)
                end
                return reply.result
            end
        end
    end)
    if conn then
        pcall(function()
            conn:send(HAWebSocket.encodeFrame("", OPCODE.CLOSE))
            conn:close()
        end)
    end
    if ok then
        return result
    end
    return nil, tostring(result), error_code
end

return HAWebSocket
