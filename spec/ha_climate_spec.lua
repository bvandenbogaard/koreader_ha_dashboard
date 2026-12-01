-- A thermostat's target temperature: what can be set, stepping it, and the service call.

local HAClimate = require("ha_climate")

describe("HAClimate.targets", function()
    it("has one target, the entity's limits and step, and the current temperature", function()
        local targets = HAClimate.targets({ state = "heat", attributes = { temperature = 20.5, current_temperature = 20.1,
            min_temp = 7, max_temp = 35, target_temp_step = 0.5 } }, "°C")
        assert.are.same({ kind = "single", values = { temperature = 20.5 }, min = 7, max = 35, step = 0.5,
            current = 20.1 }, targets)
    end)

    it("has a range, and Home Assistant's defaults when the entity doesn't say", function()
        local targets = HAClimate.targets({ state = "heat_cool", attributes = { target_temp_low = 19,
            target_temp_high = 24 } }, "°F")
        assert.are.equal("range", targets.kind)
        assert.are.same({ low = 19, high = 24 }, targets.values)
        assert.are.same({ 45, 95, 1 }, { targets.min, targets.max, targets.step })
        assert.are.equal("none", HAClimate.targets({ state = "off", attributes = {} }, "°C").kind)
    end)

    it("shows what was set on the reader until it's sent", function()
        local targets = HAClimate.targets({ state = "heat", attributes = { temperature = 20 } }, "°C",
            { temperature = 21.5 })
        assert.are.equal(21.5, targets.values.temperature)
    end)
end)

describe("HAClimate.change", function()
    local single = { kind = "single", values = { temperature = 20.5 }, min = 7, max = 21, step = 0.5 }

    it("steps up and down, on the step grid, within the limits", function()
        assert.are.equal(21, HAClimate.change(single, "temperature", 1).temperature)
        assert.are.equal(20, HAClimate.change(single, "temperature", -1).temperature)
        single.values.temperature = 21
        assert.are.equal(21, HAClimate.change(single, "temperature", 1).temperature)
        assert.are.equal(20.3, HAClimate.stepped(20.2, 1, { step = 0.1, min = 0, max = 30 }))
        assert.are.equal(21, HAClimate.stepped(20.3, 1, { step = 1, min = 0, max = 30 }))
    end)

    it("keeps a range's low end at or below its high end", function()
        local range = { kind = "range", values = { low = 22, high = 22 }, min = 16, max = 30, step = 1 }
        assert.are.same({ low = 22, high = 22 }, HAClimate.change(range, "low", 1))
        assert.are.same({ low = 22, high = 22 }, HAClimate.change(range, "high", -1))
        assert.are.same({ low = 21, high = 22 }, HAClimate.change(range, "low", -1))
    end)
end)

describe("HAClimate.serviceCall", function()
    it("sets one target, or both ends of a range", function()
        assert.are.same({ "climate", "set_temperature", { entity_id = "climate.a", temperature = 21 } },
            { HAClimate.serviceCall("climate.a", { temperature = 21 }) })
        assert.are.same({ "climate", "set_temperature",
            { entity_id = "climate.a", target_temp_low = 19, target_temp_high = 24 } },
            { HAClimate.serviceCall("climate.a", { low = 19, high = 24 }) })
    end)

    it("shows as many decimals as the step has", function()
        assert.are.same({ 1, 0, 1 }, { HAClimate.decimals(0.5), HAClimate.decimals(1), HAClimate.decimals(0.1) })
    end)
end)
