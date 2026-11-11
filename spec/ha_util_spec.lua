local HAUtil = require("ha_util")

describe("HAUtil.formatEntityText", function()
    it("shows the friendly name and state", function()
        local text = HAUtil.formatEntityText({
            entity_id = "light.living_room",
            state = "on",
            attributes = { friendly_name = "Living room" },
        })
        assert.are.equal("Living room (on)", text)
    end)

    it("adds the unit of measurement after a space", function()
        local text = HAUtil.formatEntityText({
            entity_id = "sensor.outside",
            state = "12.5",
            attributes = { friendly_name = "Outside", unit_of_measurement = "°C" },
        })
        assert.are.equal("Outside (12.5 °C)", text)
    end)

    it("leaves out the unit when the state is unavailable or unknown", function()
        for _, state in ipairs({ "unavailable", "unknown" }) do
            local text = HAUtil.formatEntityText({
                entity_id = "sensor.outside",
                state = state,
                attributes = { friendly_name = "Outside", unit_of_measurement = "°C" },
            })
            assert.are.equal("Outside (" .. state .. ")", text)
        end
    end)

    it("falls back to the entity ID without a friendly name", function()
        local text = HAUtil.formatEntityText({ entity_id = "switch.kitchen", state = "off" })
        assert.are.equal("switch.kitchen (off)", text)
    end)

    it("shows 'unknown' when the state is missing", function()
        local text = HAUtil.formatEntityText({ entity_id = "switch.kitchen" })
        assert.are.equal("switch.kitchen (unknown)", text)
    end)
end)

describe("HAUtil.sortItemsByText", function()
    it("sorts items alphabetically by text, in place", function()
        local items = { { text = "b" }, { text = "c" }, { text = "a" } }
        local result = HAUtil.sortItemsByText(items)
        assert.are.equal(items, result)
        assert.are.same({ { text = "a" }, { text = "b" }, { text = "c" } }, items)
    end)
end)
