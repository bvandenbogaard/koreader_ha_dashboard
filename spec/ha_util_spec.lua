local HAUtil = require("ha_util")

describe("HAUtil.firstWeekday", function()
    it("follows the user's first day of the week in Home Assistant", function()
        assert.are.equal(2, HAUtil.firstWeekday({ first_weekday = "monday", language = "en" }))
        assert.are.equal(1, HAUtil.firstWeekday({ first_weekday = "sunday", language = "nl" }))
        assert.are.equal(7, HAUtil.firstWeekday({ first_weekday = "saturday" }))
    end)

    it("with the language setting, takes the day usual for the language and region", function()
        local function by(language) return HAUtil.firstWeekday({ first_weekday = "language", language = language }) end
        assert.are.equal(1, by("en"))       -- as en-US
        assert.are.equal(2, by("en-GB"))
        assert.are.equal(2, by("nl"))
        assert.are.equal(1, by("pt-BR"))
        assert.are.equal(1, by("pt"))       -- as Brazil
        assert.are.equal(1, by("zh-Hant"))  -- Taiwan
        assert.are.equal(7, by("ar"))       -- as Egypt
    end)

    it("without settings (never changed, or not fetched yet), goes by KOReader's language", function()
        assert.are.equal(2, HAUtil.firstWeekday(nil, "de"))
        assert.are.equal(1, HAUtil.firstWeekday({}, "en"))
        assert.are.equal(1, HAUtil.firstWeekday({ first_weekday = "language" }, "ja"))
    end)
end)

describe("HAUtil.twelveHourClock", function()
    it("follows the user's time format in Home Assistant", function()
        assert.is_true(HAUtil.twelveHourClock({ time_format = "12", language = "nl" }))
        assert.is_false(HAUtil.twelveHourClock({ time_format = "24", language = "en" }))
        assert.is_true(HAUtil.twelveHourClock({ time_format = "system" }, "nl", true))
        assert.is_false(HAUtil.twelveHourClock({ time_format = "system" }, "en", false))
    end)

    it("with the language setting, takes the clock usual for the language and region", function()
        assert.is_true(HAUtil.twelveHourClock({ time_format = "language", language = "en" }))
        assert.is_false(HAUtil.twelveHourClock({ time_format = "language", language = "en-GB" }))
        assert.is_false(HAUtil.twelveHourClock({ time_format = "language", language = "nl" }))
        assert.is_false(HAUtil.twelveHourClock({ time_format = "language", language = "fr-CA" }))
        assert.is_true(HAUtil.twelveHourClock({}, "ko"))
    end)
end)

describe("HAUtil.clockText", function()
    it("shows a time with a 24- or 12-hour clock", function()
        local t = os.time { year = 2026, month = 12, day = 1, hour = 14, min = 5 }
        assert.are.equal("14:05", HAUtil.clockText(t, false))
        assert.are.equal("2:05 PM", HAUtil.clockText(t, true))
    end)
end)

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

describe("HAUtil.attributeLines", function()
    it("lists the attributes as Home Assistant's more-info dialog, by name", function()
        local lines = HAUtil.attributeLines({
            entity_id = "fan.desk",
            state = "on",
            attributes = {
                friendly_name = "Desk", -- left out, as Home Assistant does
                supported_features = 44,
                brightness = 128.5,
                supported_color_modes = { "brightness", "color_temp" },
                color = { r = 1 }, -- not a list: left out
                effect = "rainbow",
            },
        }, {
            language = "nl",
            translations = {
                ["component.fan.entity_component._.state_attributes.effect.name"] = "Effect",
                ["component.fan.entity_component._.state_attributes.effect.state.rainbow"] = "Regenboog",
            },
        })
        assert.are.same({ "Brightness: 128,5", "Effect: Regenboog", "Supported color modes: brightness, color_temp" },
            lines)
    end)

    it("leaves out what the dialog's controls show, as Home Assistant does", function()
        assert.are.same({ "Friendly color: warm" }, HAUtil.attributeLines({ entity_id = "light.a", state = "on",
            attributes = { brightness = 100, color_mode = "hs", friendly_color = "warm" } }))
    end)

    it("has none without attributes", function()
        assert.are.same({}, HAUtil.attributeLines({ entity_id = "sensor.x", state = "unavailable" }))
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

describe("HAUtil.parseTime", function()
    it("reads Home Assistant's times, with their offset", function()
        assert.are.equal(1796034031, HAUtil.parseTime("2026-11-30T10:20:31.123+00:00"))
        assert.are.equal(1796034031, HAUtil.parseTime("2026-11-30T11:20:31+01:00"))
        assert.are.equal(1796034031, HAUtil.parseTime("2026-11-30T10:20:31Z"))
        assert.are.equal(1772323200, HAUtil.parseTime("2026-03-01T00:00:00+00:00")) -- after February
        assert.is_nil(HAUtil.parseTime("21.4"))
        assert.is_nil(HAUtil.parseTime("2026-11-30T10:20:31 and more"))
    end)
end)

describe("HAUtil.formatState as Home Assistant shows it", function()
    local translations = {
        ["component.binary_sensor.entity_component.door.state.off"] = "Closed",
        ["component.binary_sensor.entity_component._.state.off"] = "Off",
        ["component.weather.entity_component._.state.partlycloudy"] = "Partly cloudy",
        ["component.hue.entity.sensor.scene_mode.state.dim"] = "Dimmed",
        ["component.acme.entity.sensor.power.unit_of_measurement"] = "watt",
    }
    local function show(entity, extra)
        local context = { translations = translations, language = "en" }
        for k, v in pairs(extra or {}) do context[k] = v end
        return HAUtil.formatState(entity, context)
    end

    it("translates by the integration's key, then the device class, then the domain", function()
        assert.are.equal("Closed", show({ entity_id = "binary_sensor.door", state = "off",
            attributes = { device_class = "door" } }))
        assert.are.equal("Off", show({ entity_id = "binary_sensor.x", state = "off" }))
        assert.are.equal("Partly cloudy", show({ entity_id = "weather.home", state = "partlycloudy" }))
        assert.are.equal("Dimmed", show({ entity_id = "sensor.scene", state = "dim" },
            { display = { pl = "hue", tk = "scene_mode" } }))
        assert.are.equal("below_horizon", show({ entity_id = "sun.sun", state = "below_horizon" })) -- none known
    end)

    it("rounds a number to the display precision, with the language's decimal sign", function()
        local entity = { entity_id = "sensor.t", state = "21.437", attributes = { unit_of_measurement = "°C" } }
        assert.are.equal("21.4 °C", show(entity, { display = { dp = 1 } }))
        assert.are.equal("21,4 °C", show(entity, { display = { dp = 1 }, language = "nl" }))
        assert.are.equal("21.437 °C", show(entity)) -- no precision: as Home Assistant sends it
        assert.are.equal("0", show({ entity_id = "sensor.t", state = "-0.2", attributes = { state_class = "measurement" } },
            { display = { dp = 0 } }))
    end)

    it("puts a space before a unit, except before ° and (in most languages) %", function()
        local humidity = { entity_id = "sensor.h", state = "48", attributes = { unit_of_measurement = "%" } }
        assert.are.equal("48%", show(humidity))
        assert.are.equal("48 %", show(humidity, { language = "de" }))
        assert.are.equal("90°", show({ entity_id = "sensor.a", state = "90", attributes = { unit_of_measurement = "°" } }))
    end)

    it("uses the integration's unit, or a card's own", function()
        local power = { entity_id = "sensor.p", state = "412", attributes = { unit_of_measurement = "W" } }
        assert.are.equal("412 watt", show(power, { display = { pl = "acme", tk = "power" } }))
        assert.are.equal("412 kW", show(power, { unit = "kW" }))
    end)

    it("shows a time in the device's time zone", function()
        local expected = os.date("%Y-%m-%d %H:%M", 1796034031)
        assert.are.equal(expected, show({ entity_id = "sensor.next", state = "2026-11-30T10:20:31+00:00",
            attributes = { device_class = "timestamp" } }))
        assert.are.equal(expected, show({ entity_id = "scene.movie", state = "2026-11-30T10:20:31+00:00" }))
    end)
end)

describe("HAUtil.formatAttribute", function()
    it("shows an attribute translated, or a number, with the card's unit", function()
        local entity = { entity_id = "climate.t", state = "heat",
            attributes = { current_temperature = 20.5, hvac_action = "heating" } }
        local context = { language = "nl", translations = {
            ["component.climate.entity_component._.state_attributes.hvac_action.state.heating"] = "Verwarmen" } }
        assert.are.equal("20,5 °C", HAUtil.formatAttribute(entity, "current_temperature", "°C", context))
        assert.are.equal("Verwarmen", HAUtil.formatAttribute(entity, "hvac_action", nil, context))
        assert.are.equal("Unknown", HAUtil.formatAttribute(entity, "missing", nil, context))
    end)
end)

describe("HAUtil.haLanguage", function()
    it("turns KOReader's language into Home Assistant's", function()
        assert.are.equal("en", HAUtil.haLanguage("C"))
        assert.are.equal("nl", HAUtil.haLanguage("nl_NL"))
        assert.are.equal("pt-BR", HAUtil.haLanguage("pt_BR"))
        assert.are.equal("pt", HAUtil.haLanguage("pt_PT"))
        assert.are.equal("zh-Hans", HAUtil.haLanguage("zh_CN"))
    end)
end)

describe("HAUtil.formatState", function()
    it("adds the unit to a value", function()
        assert.are.equal("12.5 °C", HAUtil.formatState({
            state = "12.5", attributes = { unit_of_measurement = "°C" },
        }))
    end)

    it("leaves the unit out without a real value", function()
        assert.are.equal("Unavailable", HAUtil.formatState({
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
        end)

        it("translates unknown and unavailable as Home Assistant's frontend does", function()
            assert.are.equal("Onbekend", Dutch.formatState({ state = "unknown" }))
            assert.are.equal("Unavailable", Dutch.formatState({ state = "unavailable" })) -- not in this catalog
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
