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

describe("HAUtil.migrateTiles", function()
    local function tile(id, service)
        return { id = id, action = { service = service } }
    end

    it("moves tiles from the old entities key to tiles", function()
        local data = { base_url = "http://ha", entities = { tile("light.a", "toggle"), tile("light.b", "toggle") } }
        assert.is_true(HAUtil.migrateTiles(data))
        assert.is_nil(data.entities)
        assert.are.same({ tile("light.a", "toggle"), tile("light.b", "toggle") }, data.tiles)
        assert.are.equal("http://ha", data.base_url)
    end)

    it("merges both keys, the tiles entry winning for the same entity", function()
        local data = {
            entities = { tile("light.a", "old"), tile("light.b", "toggle") },
            tiles = { tile("light.a", "new"), tile("light.c", "toggle") },
        }
        HAUtil.migrateTiles(data)
        assert.is_nil(data.entities)
        assert.are.same({ tile("light.a", "new"), tile("light.b", "toggle"), tile("light.c", "toggle") }, data.tiles)
    end)

    it("leaves settings that already use tiles unchanged", function()
        local data = { tiles = { tile("light.a", "toggle") } }
        assert.is_false(HAUtil.migrateTiles(data))
        assert.are.same({ tile("light.a", "toggle") }, data.tiles)
    end)

    it("creates an empty tiles list for new or hand-written settings", function()
        local data = {}
        assert.is_true(HAUtil.migrateTiles(data))
        assert.are.same({}, data.tiles)

        data = { entities = {} }
        assert.is_true(HAUtil.migrateTiles(data))
        assert.is_nil(data.entities)
        assert.are.same({}, data.tiles)
    end)
end)

describe("HAUtil.filterEntities", function()
    local function entity(id, name)
        return { entity_id = id, attributes = { friendly_name = name } }
    end
    local states = {
        ["light.kitchen"] = entity("light.kitchen", "Kitchen light"),
        ["switch.kettle"] = entity("switch.kettle", "Kettle"),
        ["sensor.temp"] = entity("sensor.temp", "Outside"),
        ["light.hall"] = { entity_id = "light.hall" }, -- no friendly name
    }

    local function ids(list)
        local result = {}
        for _, e in ipairs(list) do table.insert(result, e.entity_id) end
        return result
    end

    it("matches the name or the entity ID, ignoring case", function()
        assert.are.same({ "light.kitchen" }, ids(HAUtil.filterEntities(states, "KITCHEN")))
        assert.are.same({ "light.kitchen", "light.hall" }, ids(HAUtil.filterEntities(states, "light.")))
        assert.are.same({ "sensor.temp" }, ids(HAUtil.filterEntities(states, "temp")))
    end)

    it("shows everything, sorted by name, for an empty query", function()
        assert.are.same({ "switch.kettle", "light.kitchen", "light.hall", "sensor.temp" },
            ids(HAUtil.filterEntities(states, "")))
    end)

    it("treats the query as plain text, not a pattern", function()
        assert.are.same({}, ids(HAUtil.filterEntities(states, "%a")))
    end)
end)

describe("HAUtil.entityIconCandidates", function()
    it("lists Home Assistant's own icon, then the domain's", function()
        local entity = { entity_id = "light.desk", attributes = { icon = "mdi:desk-lamp" } }
        assert.are.same({ "mdi/desk-lamp", "mdi/lightbulb" }, HAUtil.entityIconCandidates(entity))
    end)

    it("leaves out what's missing", function()
        local candidates = HAUtil.entityIconCandidates({ entity_id = "nope.thing" })
        assert.is_nil(candidates[1])
        assert.is_nil(candidates[2])
    end)
end)

describe("HAUtil.buildTile", function()
    it("takes the domain from the entity ID and targets that entity", function()
        local tile = HAUtil.buildTile(" light.living_room ", "", "toggle")
        assert.are.same({
            id = "light.living_room",
            action = {
                domain = "light",
                service = "toggle",
                data = { entity_id = "light.living_room" },
            },
        }, tile)
    end)

    it("stores a trimmed label", function()
        assert.are.equal("Desk", HAUtil.buildTile("light.desk_lamp", "  Desk ", "toggle").label)
    end)

    it("stores a chosen icon, and leaves it out for the entity's own", function()
        assert.are.equal("mdi/lamp", HAUtil.buildTile("light.desk_lamp", "", "toggle", nil, "mdi/lamp").icon)
        assert.is_nil(HAUtil.buildTile("light.desk_lamp", "", "toggle", nil, nil).icon)
        assert.is_nil(HAUtil.buildTile("light.desk_lamp", "", "toggle", nil, "").icon)
    end)

    it("leaves the label out when it's empty, so the friendly name is shown", function()
        for _, label in ipairs({ "", "   " }) do
            assert.is_nil(HAUtil.buildTile("light.desk_lamp", label, "toggle").label)
        end
        assert.is_nil(HAUtil.buildTile("light.desk_lamp", nil, "toggle").label)
    end)

    it("keeps saved data but points it at the current entity", function()
        local saved = { entity_id = "light.old", brightness = 128 }
        local tile = HAUtil.buildTile("light.new", "", "turn_on", saved)
        assert.are.same({ entity_id = "light.new", brightness = 128 }, tile.action.data)
        assert.are.equal("light.old", saved.entity_id)
    end)

    it("handles domains with an underscore", function()
        assert.are.equal("input_boolean", HAUtil.buildTile("input_boolean.guest", "", "toggle").action.domain)
    end)

    it("rejects a missing or malformed entity ID", function()
        for _, id in ipairs({ "", "   ", "living_room", "light." }) do
            local tile, err = HAUtil.buildTile(id, "", "toggle")
            assert.is_nil(tile)
            assert.is_string(err)
        end
    end)

    it("allows no service, so the tile only shows the state", function()
        for _, service in ipairs({ "", false }) do
            local tile = HAUtil.buildTile("sensor.outside", "", service or nil)
            assert.are.equal("sensor", tile.action.domain)
            assert.is_nil(tile.action.service)
        end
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
        assert.are.equal("mdi/robot", HAUtil.entityIconCandidates({ entity_id = "x.door" }, "automation")[2])
    end)
end)

describe("HAUtil.upsertTile", function()
    local function entry(id, service)
        return { id = id, action = { service = service } }
    end

    it("appends a new entity", function()
        local entities = { entry("light.a", "toggle") }
        assert.is_false(HAUtil.upsertTile(entities, entry("light.b", "toggle")))
        assert.are.same({ "light.a", "light.b" }, { entities[1].id, entities[2].id })
    end)

    it("replaces the entry for the same entity, keeping its place", function()
        local entities = { entry("light.a", "toggle"), entry("light.b", "toggle"), entry("light.c", "toggle") }
        assert.is_true(HAUtil.upsertTile(entities, entry("light.b", "turn_on")))
        assert.are.equal(3, #entities)
        assert.are.equal("light.b", entities[2].id)
        assert.are.equal("turn_on", entities[2].action.service)
    end)

    it("removes further duplicates of that entity", function()
        local entities = { entry("light.a", "toggle"), entry("light.b", "x"), entry("light.a", "y"), entry("light.a", "z") }
        HAUtil.upsertTile(entities, entry("light.a", "turn_off"))
        assert.are.equal(2, #entities)
        assert.are.same({ "light.a", "light.b" }, { entities[1].id, entities[2].id })
        assert.are.equal("turn_off", entities[1].action.service)
    end)
end)

describe("HAUtil.dedupeTiles", function()
    local function entry(id, service)
        return { id = id, action = { service = service } }
    end

    it("keeps the newest (last) entry of each entity, in the first one's place", function()
        local entities = { entry("light.a", "old"), entry("light.b", "toggle"), entry("light.a", "new") }
        assert.are.equal(1, HAUtil.dedupeTiles(entities))
        assert.are.equal(2, #entities)
        assert.are.same({ "light.a", "light.b" }, { entities[1].id, entities[2].id })
        assert.are.equal("new", entities[1].action.service)
    end)

    it("leaves a list without duplicates alone", function()
        local entities = { entry("light.a", "x"), entry("light.b", "y") }
        assert.are.equal(0, HAUtil.dedupeTiles(entities))
        assert.are.equal(2, #entities)
    end)
end)

describe("HAUtil.removeTile", function()
    it("removes every entry for the entity and keeps the rest in order", function()
        local entities = { { id = "light.a" }, { id = "light.b" }, { id = "light.a" }, { id = "light.c" } }
        assert.are.equal(2, HAUtil.removeTile(entities, "light.a"))
        assert.are.same({ { id = "light.b" }, { id = "light.c" } }, entities)
    end)

    it("does nothing for an unknown entity", function()
        local entities = { { id = "light.a" } }
        assert.are.equal(0, HAUtil.removeTile(entities, "light.z"))
        assert.are.equal(1, #entities)
    end)
end)
