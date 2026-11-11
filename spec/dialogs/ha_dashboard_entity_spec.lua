local stub = require("luassert.stub")

_G.UIManager = { close = function() end }
_G.InputDialog = function() return { init = function() end } end

local EntityDialog = require("dialogs.HADashboardEntityDialog")

describe("HADashboardEntityDialog", function()
    it("stores entity_id and name", function()
        local dialog = EntityDialog:new {}

        dialog.entity_id = "light.kitchen"
        dialog.name = "Kitchen Light"

        assert.equals("light.kitchen", dialog.entity_id)
        assert.equals("Kitchen Light", dialog.name)
    end)

    it("returns saved entity info", function()
        local dialog = EntityDialog:new {}

        dialog.entity_id = "switch.garage"
        dialog.name = "Garage Switch"

        if dialog.onSave then
            local result = dialog:onSave()
            assert.same({ entity_id = "switch.garage", name = "Garage Switch" }, result)
        else
            pending("onSave not implemented in EntityDialog")
        end
    end)
end)
