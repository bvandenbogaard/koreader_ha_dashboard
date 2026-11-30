-- Turning Home Assistant's dashboard configuration into the reader's tiles.

local HALovelace = require("ha_lovelace")

local function entityIds(tiles)
    local ids = {}
    for i, tile in ipairs(tiles) do ids[i] = tile.entity_id end
    return ids
end

local function onlyTile(card)
    local tiles, skipped = HALovelace.viewTiles({ cards = { card } })
    assert.are.equal(0, skipped)
    assert.are.equal(1, #tiles)
    return tiles[1]
end

local TOGGLE = function(entity_id) return { toggle = true, entity_id = entity_id } end

describe("HALovelace.viewTiles", function()
    it("keeps the order of the cards, through grids, stacks and sections", function()
        local view = {
            type = "sections",
            sections = {
                { type = "grid", cards = {
                    { type = "heading", heading = "Living room" },
                    { type = "tile", entity = "light.a" },
                    { type = "vertical-stack", cards = {
                        { type = "button", entity = "switch.b" },
                        { type = "horizontal-stack", cards = { { type = "entity", entity = "sensor.c" } } },
                    } },
                } },
                { type = "grid", cards = { { type = "grid", cards = { { type = "tile", entity = "fan.d" } } } } },
            },
        }
        local tiles, skipped = HALovelace.viewTiles(view)
        assert.are.same({ "light.a", "switch.b", "sensor.c", "fan.d" }, entityIds(tiles))
        assert.are.equal(0, skipped)
    end)

    it("counts the cards it can't show; headings aren't counted", function()
        local tiles, skipped = HALovelace.viewTiles({ cards = {
            { type = "heading", heading = "Hi" },
            { type = "history-graph", entities = { "sensor.a" } },
            { type = "custom:mushroom-light-card", entity = "light.a" },
            { type = "markdown", content = "Hello" },
            { type = "button", tap_action = { action = "navigate", navigation_path = "/x" } }, -- no entity
            { type = "tile", entity = "light.b" },
        } })
        assert.are.same({ "light.b" }, entityIds(tiles))
        assert.are.equal(4, skipped)
    end)

    it("makes a tile per entity row, leaving out dividers and section titles", function()
        local tiles, skipped = HALovelace.viewTiles({ cards = {
            { type = "entities", entities = {
                "light.a",
                { type = "divider" },
                { type = "section", label = "More" },
                { entity = "sensor.b", name = "Outside", icon = "mdi:thermometer" },
            } },
            { type = "glance", entities = { "binary_sensor.c" } },
        } })
        assert.are.same({ "light.a", "sensor.b", "binary_sensor.c" }, entityIds(tiles))
        assert.are.equal("Outside", tiles[2].name)
        assert.are.equal("mdi:thermometer", tiles[2].icon)
        assert.are.equal(0, skipped)
    end)

    it("takes the card's name and icon only when they're plain", function()
        local tile = onlyTile({ type = "tile", entity = "light.a", name = { { type = "entity" } }, icon = "not an icon" })
        assert.is_nil(tile.name)
        assert.is_nil(tile.icon)
        tile = onlyTile({ type = "tile", entity = "light.a", name = "Desk", icon = "mdi:desk-lamp" })
        assert.are.equal("Desk", tile.name)
        assert.are.equal("mdi:desk-lamp", tile.icon)
    end)

    it("shows nothing for a view Home Assistant generates", function()
        local tiles, skipped = HALovelace.viewTiles({ strategy = { type = "areas" } })
        assert.are.same({}, tiles)
        assert.are.equal(0, skipped)
    end)
end)

describe("tap actions", function()
    it("a tile card toggles with its icon's action, as more-info can't be shown", function()
        assert.are.same(TOGGLE("light.a"), onlyTile({ type = "tile", entity = "light.a" }).action)
        assert.are.same(TOGGLE("scene.a"), onlyTile({ type = "tile", entity = "scene.a" }).action)
        assert.is_nil(onlyTile({ type = "tile", entity = "sensor.a" }).action)
        assert.is_nil(onlyTile({ type = "tile", entity = "light.a", icon_tap_action = { action = "none" } }).action)
    end)

    it("a tile card's own tap action wins when it does something", function()
        local tile = onlyTile({ type = "tile", entity = "cover.a",
            tap_action = { action = "perform-action", perform_action = "cover.open_cover", target = { entity_id = "cover.a" } } })
        assert.are.same({ domain = "cover", service = "open_cover", data = { entity_id = "cover.a" } }, tile.action)
    end)

    it("a button card toggles what Home Assistant toggles by default", function()
        assert.are.same(TOGGLE("switch.a"), onlyTile({ type = "button", entity = "switch.a" }).action)
        assert.is_nil(onlyTile({ type = "button", entity = "sensor.a" }).action)
    end)

    it("an entity card does nothing by default", function()
        assert.is_nil(onlyTile({ type = "entity", entity = "light.a" }).action)
        assert.are.same(TOGGLE("light.a"), onlyTile({ type = "entity", entity = "light.a", tap_action = { action = "toggle" } }).action)
    end)

    it("an entities row toggles or runs what has a switch or button", function()
        local tiles = HALovelace.viewTiles({ cards = { { type = "entities", entities = { "light.a", "script.b", "sensor.c" } } } })
        assert.are.same(TOGGLE("light.a"), tiles[1].action)
        assert.are.same(TOGGLE("script.b"), tiles[2].action)
        assert.is_nil(tiles[3].action)
    end)
end)

describe("HALovelace.toAction", function()
    it("takes the older call-service with service_data", function()
        assert.are.same({ domain = "light", service = "turn_on", data = { brightness = 10, entity_id = "light.a" } },
            HALovelace.toAction({ action = "call-service", service = "light.turn_on",
                service_data = { brightness = 10 }, target = { entity_id = "light.a" } }))
    end)

    it("sends no data when there is none", function()
        assert.are.same({ domain = "script", service = "good_night" },
            HALovelace.toAction({ action = "perform-action", perform_action = "script.good_night" }))
    end)

    it("ignores actions the reader can't run", function()
        for _, action in ipairs({ "more-info", "navigate", "url", "assist", "none", "fire-dom-event" }) do
            assert.is_nil(HALovelace.toAction({ action = action }, "light.a"))
        end
        assert.is_nil(HALovelace.toAction({ action = "perform-action", perform_action = "nonsense" }))
        assert.is_nil(HALovelace.toAction({ action = "toggle" }, nil))
    end)

    it("keeps a confirmation, with its text when it has one", function()
        assert.is_true(HALovelace.toAction({ action = "toggle", confirmation = true }, "lock.a").confirm)
        assert.are.equal("Open the garage?", HALovelace.toAction({ action = "toggle",
            confirmation = { text = "Open the garage?" } }, "cover.a").confirm)
    end)
end)

describe("HALovelace.toggleCall", function()
    it("calls what toggles the entity", function()
        assert.are.same({ "light", "toggle", { entity_id = "light.a" } }, { HALovelace.toggleCall("light.a", "on") })
        assert.are.same({ "homeassistant", "toggle", { entity_id = "group.a" } }, { HALovelace.toggleCall("group.a") })
        assert.are.same({ "button", "press", { entity_id = "button.a" } }, { HALovelace.toggleCall("button.a") })
        assert.are.same({ "scene", "turn_on", { entity_id = "scene.a" } }, { HALovelace.toggleCall("scene.a") })
    end)

    it("locks or unlocks a lock depending on its state", function()
        assert.are.equal("unlock", select(2, HALovelace.toggleCall("lock.a", "locked")))
        assert.are.equal("lock", select(2, HALovelace.toggleCall("lock.a", "unlocked")))
    end)
end)

describe("views and dashboards", function()
    local config = { title = "Home", views = {
        { title = "Downstairs", path = "down", cards = {} },
        { cards = {} },
    } }

    it("lists the views by path, or by position without one", function()
        assert.are.same({
            { title = "Downstairs", key = "down", index = 1 },
            { key = 2, index = 2 },
        }, HALovelace.views(config))
    end)

    it("finds a view by key, or else gives the first", function()
        assert.are.equal(config.views[2], (HALovelace.findView(config, 2)))
        local view, key = HALovelace.findView(config, "gone")
        assert.are.equal(config.views[1], view)
        assert.are.equal("down", key)
        assert.is_nil(HALovelace.findView({ views = {} }, nil))
    end)

    it("knows a dashboard Home Assistant generates itself", function()
        assert.is_true(HALovelace.isGenerated({ strategy = { type = "original-states" } }))
        assert.is_false(HALovelace.isGenerated(config))
    end)

    it("lists the dashboard panels, the default first, then by title", function()
        local dashboards = HALovelace.dashboards({
            ["map"] = { component_name = "map", url_path = "map", title = "Map" },
            ["lovelace"] = { component_name = "lovelace", url_path = "lovelace" },
            ["e-reader"] = { component_name = "lovelace", url_path = "e-reader", title = "E-reader" },
            ["alpha"] = { component_name = "lovelace", url_path = "alpha", title = "Alpha" },
        })
        assert.are.same({
            { url_path = "lovelace" },
            { url_path = "alpha", title = "Alpha" },
            { url_path = "e-reader", title = "E-reader" },
        }, dashboards)
    end)

    it("asks lovelace/config for the default dashboard without a url_path", function()
        assert.is_nil(HALovelace.configUrlPath("lovelace"))
        assert.is_nil(HALovelace.configUrlPath(nil))
        assert.are.equal("e-reader", HALovelace.configUrlPath("e-reader"))
    end)
end)
