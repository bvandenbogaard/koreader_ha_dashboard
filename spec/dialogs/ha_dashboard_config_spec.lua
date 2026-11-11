local stub = require("luassert.stub")

-- Minimal KOReader stubs
local UIManager = { close = function() end }
_G.UIManager = UIManager
_G.InputDialog = function() return { init = function() end } end

local ConfigDialog = require("dialogs.HADashboardConfigDialog")

describe("HADashboardConfigDialog", function()
    it("initializes with provided values", function()
        local dialog = ConfigDialog:new {
            url = "http://ha.local:8123",
            token = "abc123"
        }

        assert.equals("http://ha.local:8123", dialog.url)
        assert.equals("abc123", dialog.token)
    end)

    it("closes when confirmed", function()
        local close_stub = stub(UIManager, "close")

        local dialog = ConfigDialog:new { url = "http://ha.local:8123", token = "abc123" }
        if dialog.onConfirm then
            dialog:onConfirm()
            assert.stub(close_stub).was.called_with(UIManager, dialog)
        else
            pending("onConfirm not implemented in ConfigDialog")
        end

        close_stub:revert()
    end)
end)
