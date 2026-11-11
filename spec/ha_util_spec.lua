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

    it("sorts on another field, such as a tile's top_text", function()
        local items = { { top_text = "Kitchen" }, { top_text = "Bedroom" }, { top_text = "Hall" } }
        HAUtil.sortItemsByText(items, "top_text")
        assert.are.same({ { top_text = "Bedroom" }, { top_text = "Hall" }, { top_text = "Kitchen" } }, items)
    end)

    it("doesn't crash when an item lacks the field", function()
        local items = { { top_text = "b" }, {}, { top_text = "a" } }
        assert.has_no.errors(function() HAUtil.sortItemsByText(items, "top_text") end)
    end)
end)

describe("HAUtil.serviceNamesForDomain", function()
    local services = {
        { domain = "light", services = { turn_on = {}, toggle = {}, turn_off = {} } },
        { domain = "switch", services = { toggle = {} } },
    }

    it("lists the services of one domain, sorted", function()
        assert.are.same({ "toggle", "turn_off", "turn_on" }, HAUtil.serviceNamesForDomain(services, "light"))
    end)

    it("returns an empty list for an unknown domain or missing data", function()
        assert.are.same({}, HAUtil.serviceNamesForDomain(services, "cover"))
        assert.are.same({}, HAUtil.serviceNamesForDomain(nil, "light"))
    end)
end)

describe("HAUtil.buildAction", function()
    it("takes the domain from the entity ID and targets that entity", function()
        local action = HAUtil.buildAction(" light.living_room ", "toggle")
        assert.are.same({
            entity_id = "light.living_room",
            domain = "light",
            service = "toggle",
            data = { entity_id = "light.living_room" },
        }, action)
    end)

    it("keeps saved data but points it at the current entity", function()
        local saved = { entity_id = "light.old", brightness = 128 }
        local action = HAUtil.buildAction("light.new", "turn_on", saved)
        assert.are.same({ entity_id = "light.new", brightness = 128 }, action.data)
        assert.are.equal("light.old", saved.entity_id)
    end)

    it("handles domains with an underscore", function()
        assert.are.equal("input_boolean", HAUtil.buildAction("input_boolean.guest", "toggle").domain)
    end)

    it("rejects a missing or malformed entity ID", function()
        for _, id in ipairs({ "", "   ", "living_room", "light." }) do
            local action, err = HAUtil.buildAction(id, "toggle")
            assert.is_nil(action)
            assert.is_string(err)
        end
    end)

    it("rejects a missing service", function()
        local action, err = HAUtil.buildAction("light.kitchen", nil)
        assert.is_nil(action)
        assert.is_string(err)
    end)
end)

describe("HAUtil.domainOf", function()
    it("returns the part before the dot", function()
        assert.are.equal("light", HAUtil.domainOf("light.kitchen"))
        assert.are.equal("binary_sensor", HAUtil.domainOf("binary_sensor.back_door"))
    end)

    it("returns nil for anything that isn't an entity ID", function()
        for _, id in ipairs({ "", "kitchen", "light.", ".kitchen", "a.b.c" }) do
            assert.is_nil(HAUtil.domainOf(id))
        end
        assert.is_nil(HAUtil.domainOf(nil))
    end)
end)

describe("HAUtil.formatState", function()
    it("adds the unit to a value", function()
        assert.are.equal("12.5 °C", HAUtil.formatState({
            state = "12.5", attributes = { unit_of_measurement = "°C" },
        }))
    end)

    it("leaves the unit out without a real value", function()
        assert.are.equal("unavailable", HAUtil.formatState({
            state = "unavailable", attributes = { unit_of_measurement = "°C" },
        }))
        assert.are.equal("unknown", HAUtil.formatState({ attributes = { unit_of_measurement = "°C" } }))
    end)
end)

describe("HAUtil.entityIcon", function()
    it("prefers the entity's own MDI icon", function()
        local entity = { entity_id = "light.desk", attributes = { icon = "mdi:desk-lamp" } }
        assert.are.equal("mdi/desk-lamp", HAUtil.entityIcon(entity))
    end)

    it("falls back to the domain's icon, from the action or the entity ID", function()
        assert.are.equal("mdi/robot", HAUtil.entityIcon({ entity_id = "automation.door" }))
        assert.are.equal("mdi/robot", HAUtil.entityIcon({ entity_id = "x.door" }, "automation"))
    end)

    it("uses the default icon for an unknown domain", function()
        assert.are.equal(HAUtil.DEFAULT_ICON, HAUtil.entityIcon({ entity_id = "nope.thing" }))
    end)
end)
