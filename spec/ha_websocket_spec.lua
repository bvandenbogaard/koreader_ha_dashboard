-- The WebSocket framing: client frames as RFC 6455 wants them, and server
-- messages read back whole, however they're split up.

-- KOReader's json module; dkjson (installed with busted) has the same encode/decode.
package.loaded["json"] = package.loaded["json"] or require("dkjson")
local HAWebSocket = require("ha_websocket")

--- A server frame: unmasked, with FIN and the opcode.
local function serverFrame(payload, opcode, fin)
    local first = (fin == false and 0 or 0x80) + (opcode or 1)
    local len = #payload
    if len < 126 then
        return string.char(first, len) .. payload
    end
    return string.char(first, 126, math.floor(len / 256), len % 256) .. payload
end

--- A connection double that hands out `data` and records what's sent.
local function fakeConn(data)
    local conn = { pos = 1, sent = {} }
    function conn:receive(n)
        if self.pos + n - 1 > #data then
            return nil, "closed", data:sub(self.pos)
        end
        local chunk = data:sub(self.pos, self.pos + n - 1)
        self.pos = self.pos + n
        return chunk
    end
    function conn:send(bytes)
        table.insert(self.sent, bytes)
        return #bytes
    end
    return conn
end

--- Decode a client frame (masked), as a server would.
local function decodeClientFrame(frame)
    local b1, b2 = frame:byte(1, 2)
    local len, pos = b2 % 128, 3
    if len == 126 then
        len, pos = frame:byte(3) * 256 + frame:byte(4), 5
    elseif len == 127 then
        len = 0
        for i = 3, 10 do len = len * 256 + frame:byte(i) end
        pos = 11
    end
    assert.is_true(b2 >= 128, "client frames must be masked")
    local mask = { frame:byte(pos, pos + 3) }
    local out = {}
    for i = 1, len do
        local b = frame:byte(pos + 3 + i)
        -- XOR without a bit library: bit by bit.
        local m, r, place = mask[(i - 1) % 4 + 1], 0, 1
        for _ = 1, 8 do
            if (b % 2) ~= (m % 2) then r = r + place end
            b, m, place = math.floor(b / 2), math.floor(m / 2), place * 2
        end
        out[i] = string.char(r)
    end
    return b1, table.concat(out)
end

describe("HAWebSocket", function()
    it("masks client frames and encodes each length size", function()
        for _, len in ipairs({ 5, 300, 70000 }) do
            local payload = string.rep("x", len)
            local b1, decoded = decodeClientFrame(HAWebSocket.encodeFrame(payload))
            assert.are.equal(0x81, b1) -- FIN + text
            assert.are.equal(payload, decoded)
        end
    end)

    it("reads a message, short or long", function()
        local long = string.rep("y", 1000)
        local conn = fakeConn(serverFrame('{"a":1}') .. serverFrame(long))
        assert.are.equal('{"a":1}', HAWebSocket.readMessage(conn))
        assert.are.equal(long, HAWebSocket.readMessage(conn))
    end)

    it("joins a message sent in fragments", function()
        local conn = fakeConn(serverFrame("ab", 1, false) .. serverFrame("cd", 0, false) .. serverFrame("ef", 0))
        assert.are.equal("abcdef", HAWebSocket.readMessage(conn))
    end)

    it("answers a ping with a pong and goes on reading", function()
        local conn = fakeConn(serverFrame("hi", 9) .. serverFrame("msg"))
        assert.are.equal("msg", HAWebSocket.readMessage(conn))
        local b1, payload = decodeClientFrame(conn.sent[1])
        assert.are.equal(0x8A, b1) -- FIN + pong
        assert.are.equal("hi", payload)
    end)

    it("fails when Home Assistant closes the connection or it drops", function()
        assert.has_error(function() HAWebSocket.readMessage(fakeConn(serverFrame("", 8))) end,
            "connection closed by Home Assistant")
        assert.has_error(function() HAWebSocket.readMessage(fakeConn(serverFrame("abc"):sub(1, 3))) end)
    end)
end)
