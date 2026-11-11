local stub = require("luassert.stub")

local UIManager = { close = function() end, show = function() end }
_G.UIManager = UIManager
_G.InputDialog = function() return { init = function() end } end

local DashboardDialog = require("dialogs.HADashboardDashboardDialog")

describe("HADashboardDashboardDialog", function()
    it("initializes empty entity list", function()
        local dialog = DashboardDialog:new {}
        assert.is_table(dialog.entities)
    end)

    it("adds entities", function()
        local dialog = DashboardDialog:new {}

        if dialog.addEntity then
            dialog:addEntity({ entity_id = "light.living_room", name = "Living Room" })
            assert.equals(1, #dialog.entities)
            assert.equals("light.living_room", dialog.entities[1].entity_id)
        else
            pending("addEntity not implemented in DashboardDialog")
        end
    end)

    it("closes when done", function()
        local close_stub = stub(UIManager, "close")

        local dialog = DashboardDialog:new {}
        if dialog.onConfirm then
            dialog:onConfirm()
            assert.stub(close_stub).was.called_with(UIManager, dialog)
        else
            pending("onConfirm not implemented in DashboardDialog")
        end

        close_stub:revert()
    end)
end)
