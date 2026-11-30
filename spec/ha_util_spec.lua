local HAUtil = require("ha_util")

describe("HAUtil.entityName", function()
    it("uses the friendly name", function()
        assert.are.equal("Living room", HAUtil.entityName({
            entity_id = "light.living_room", attributes = { friendly_name = "Living room" },
        }))
    end)

    it("falls back to the entity ID without a friendly name", function()
        assert.are.equal("switch.kitchen", HAUtil.entityName({ entity_id = "switch.kitchen" }))
    end)
end)

describe("HAUtil.entityDetails", function()
    it("lists the state, when it changed, the entity ID and the attributes", function()
        local text = HAUtil.entityDetails({
            entity_id = "light.desk",
            state = "on",
            last_changed = "2026-11-30T10:20:31.123+00:00",
            attributes = {
                friendly_name = "Desk",
                brightness = 128,
                supported_color_modes = { "brightness", "color_temp" },
                color = { r = 1 }, -- not a list: left out
            },
        })
        assert.are.equal(table.concat({
            "State: on",
            "Last changed: 2026-11-30 10:20 UTC",
            "light.desk",
            "",
            "brightness: 128",
            "supported_color_modes: brightness, color_temp",
        }, "\n"), text)
    end)

    it("works without attributes or a time", function()
        assert.are.equal("State: unavailable\nsensor.x",
            HAUtil.entityDetails({ entity_id = "sensor.x", state = "unavailable" }))
    end)
end)

describe("HAUtil.cleanBaseUrl", function()
    it("trims spaces and removes trailing slashes and /api", function()
        for _, url in ipairs({
            "http://ha.local:8123", " http://ha.local:8123 ", "http://ha.local:8123/",
            "http://ha.local:8123//", "http://ha.local:8123/api", "http://ha.local:8123/api/",
        }) do
            assert.are.equal("http://ha.local:8123", HAUtil.cleanBaseUrl(url))
        end
    end)

    it("keeps a path that isn't /api, e.g. behind a reverse proxy", function()
        assert.are.equal("https://example.com/ha", HAUtil.cleanBaseUrl("https://example.com/ha/"))
    end)

    it("turns nothing into an empty string", function()
        assert.are.equal("", HAUtil.cleanBaseUrl(nil))
        assert.are.equal("", HAUtil.cleanBaseUrl("   "))
    end)
end)

describe("HAUtil.entityIconCandidates", function()
    it("lists Home Assistant's own icon, then the plugin's for the domain", function()
        local entity = { entity_id = "light.desk", attributes = { icon = "mdi:desk-lamp" } }
        assert.are.same({ "mdi:desk-lamp", nil, nil, "mdi:lightbulb" }, HAUtil.entityIconCandidates(entity))
    end)

    describe("with Home Assistant's icon rules", function()
        local rules = {
            binary_sensor = {
                _ = { default = "mdi:radiobox-blank", state = { on = "mdi:checkbox-marked-circle" } },
                door = { default = "mdi:door-closed", state = { on = "mdi:door-open" } },
            },
            light = { _ = { default = "mdi:lightbulb", state = { off = "mdi:lightbulb-off" } } },
        }

        it("picks the device class's and the domain's icon for the state", function()
            local door = { entity_id = "binary_sensor.front", state = "on", attributes = { device_class = "door" } }
            assert.are.same({ nil, "mdi:door-open", "mdi:checkbox-marked-circle", nil },
                HAUtil.entityIconCandidates(door, nil, rules))
        end)

        it("uses the default for states without an icon of their own", function()
            local door = { entity_id = "binary_sensor.front", state = "off", attributes = { device_class = "door" } }
            assert.are.equal("mdi:door-closed", HAUtil.entityIconCandidates(door, nil, rules)[2])
            local light = { entity_id = "light.desk", state = "on", attributes = {} }
            assert.are.equal("mdi:lightbulb", HAUtil.entityIconCandidates(light, nil, rules)[3])
        end)

        it("skips a device class or domain without rules", function()
            local light = { entity_id = "light.desk", state = "off", attributes = { device_class = "x" } }
            assert.are.same({ nil, nil, "mdi:lightbulb-off", "mdi:lightbulb" },
                HAUtil.entityIconCandidates(light, nil, rules))
            local other = HAUtil.entityIconCandidates({ entity_id = "fan.x", state = "on", attributes = {} }, nil, rules)
            assert.is_nil(other[1] or other[2] or other[3])
        end)
    end)

    it("leaves out what's missing", function()
        local candidates = HAUtil.entityIconCandidates({ entity_id = "nope.thing" })
        assert.is_nil(candidates[1])
        assert.is_nil(candidates[2])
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
        assert.are.equal("Unknown", HAUtil.formatState({ attributes = { unit_of_measurement = "°C" } }))
    end)

    describe("in another language", function()
        local Dutch

        setup(function()
            -- Load HAUtil against a small Dutch catalog, like KOReader's.
            local catalog = { on = "aan", off = "uit", closed = "gesloten", idle = "inactief", Unknown = "Onbekend" }
            package.loaded["gettext"] = setmetatable({ current_lang = "C" }, {
                __call = function(_, msg) return catalog[msg] or msg end,
            })
            package.loaded["ha_gettext"] = nil
            package.loaded["ha_util"] = nil
            Dutch = require("ha_util")
        end)

        teardown(function()
            package.loaded["gettext"] = nil
            package.loaded["ha_gettext"] = nil
            package.loaded["ha_util"] = nil
        end)

        it("translates on, off and closed", function()
            assert.are.equal("aan", Dutch.formatState({ state = "on" }))
            assert.are.equal("uit", Dutch.formatState({ state = "off" }))
            assert.are.equal("gesloten", Dutch.formatState({ state = "closed" }))
        end)

        it("shows other states as Home Assistant sends them", function()
            -- Even when a catalog happens to have the word: only checked meanings are translated.
            assert.are.equal("idle", Dutch.formatState({ state = "idle" }))
            assert.are.equal("unavailable", Dutch.formatState({ state = "unavailable" }))
        end)

        it("leaves values with a unit alone", function()
            assert.are.equal("20 °C", Dutch.formatState({ state = "20", attributes = { unit_of_measurement = "°C" } }))
        end)

        it("translates the fallback for a missing state", function()
            assert.are.equal("Onbekend", Dutch.formatState({}))
        end)
    end)
end)

describe("HAUtil.entityIconCandidates with another domain", function()
    it("uses the given domain instead of the one in the entity ID", function()
        assert.are.equal("mdi:robot", HAUtil.entityIconCandidates({ entity_id = "x.door" }, "automation")[4])
    end)
end)
