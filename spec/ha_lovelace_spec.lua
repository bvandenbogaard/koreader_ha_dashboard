-- Turning Home Assistant's dashboard configuration into the reader's tiles.

local HALovelace = require("ha_lovelace")

--- The entity IDs of the tiles, leaving out title rows and section starts.
local function entityIds(items)
    local ids = {}
    for _, item in ipairs(items) do
        if item.entity_id then table.insert(ids, item.entity_id) end
    end
    return ids
end

--- The view's items written short: "# title", "|" for a section start, "entity_id:span",
--- and with `breaks`, "/" for a row break.
local function layout(view, breaks)
    local result = {}
    for _, item in ipairs((HALovelace.viewTiles(view))) do
        if item.row_break then
            if breaks then table.insert(result, "/") end
        else
            table.insert(result, item.heading and ("# " .. item.heading) or item.section and "|"
                or ((item.entity_id or item.name) .. ":" .. item.span .. (item.vertical and "v" or "")))
        end
    end
    return result
end

local function onlyTile(card)
    local tiles, skipped = HALovelace.viewTiles({ cards = { card } })
    assert.are.equal(0, skipped)
    assert.are.equal(1, #tiles)
    return tiles[1]
end

local TOGGLE = function(entity_id) return { toggle = true, entity_id = entity_id } end
local MORE_INFO = function(entity_id) return { more_info = true, entity_id = entity_id } end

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
            { type = "map", entities = { "sensor.a" } },
            { type = "custom:mushroom-light-card", entity = "light.a" },
            { type = "markdown", content = "Hello" },
            { type = "button", tap_action = { action = "navigate", navigation_path = "/config/areas" } }, -- not a dashboard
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

    it("shows the cards about one entity as a tile with its state; a light card toggles", function()
        local tiles, skipped = HALovelace.viewTiles({ cards = {
            { type = "light", entity = "light.a" },
            { type = "thermostat", entity = "climate.b" },
            { type = "sensor", entity = "sensor.c", name = "Outside" },
            { type = "gauge", entity = "sensor.d" },
            { type = "media-control", entity = "media_player.e" },
            { type = "weather-forecast", entity = "weather.f" },
        } })
        assert.are.same({ "light.a", "climate.b", "sensor.c", "sensor.d", "media_player.e", "weather.f" }, entityIds(tiles))
        assert.are.equal(0, skipped)
        assert.are.same(TOGGLE("light.a"), tiles[1].action)
        assert.are.same(MORE_INFO("climate.b"), tiles[2].action)
        assert.are.equal("Outside", tiles[3].name)
        assert.is_nil(tiles[1].hide_state)
    end)

    it("makes a button without an entity from a button card with only an action", function()
        local tile = onlyTile({ type = "button", name = "Good night", icon = "mdi:weather-night",
            tap_action = { action = "perform-action", perform_action = "script.good_night" } })
        assert.is_nil(tile.entity_id)
        assert.are.equal("Good night", tile.name)
        assert.are.equal("mdi:weather-night", tile.icon)
        assert.is_true(tile.hide_state)
        assert.are.same({ domain = "script", service = "good_night" }, tile.action)

        -- Without a name (Home Assistant shows only the icon), the action names it.
        assert.are.equal("script.good_night", onlyTile({ type = "button",
            tap_action = { action = "perform-action", perform_action = "script.good_night" } }).name)
    end)

    it("counts a button without an entity or an action it can run", function()
        local tiles, skipped = HALovelace.viewTiles({ cards = {
            { type = "button", name = "Nothing" },
            { type = "button", name = "Web", tap_action = { action = "url", url_path = "https://example.com" } },
        } })
        assert.are.same({}, tiles)
        assert.are.equal(2, skipped)
    end)

    it("shows a button card's state only with show_state, as Home Assistant does", function()
        assert.is_true(onlyTile({ type = "button", entity = "switch.a" }).hide_state)
        assert.is_nil(onlyTile({ type = "button", entity = "switch.a", show_state = true }).hide_state)
    end)

    local function shown(tile)
        return { name = not tile.hide_name, icon = not tile.hide_icon, state = not tile.hide_state }
    end

    it("follows a button card's show_name and show_icon", function()
        assert.are.same({ name = false, icon = true, state = false },
            shown(onlyTile({ type = "button", entity = "switch.a", show_name = false })))
        assert.are.same({ name = true, icon = false, state = true },
            shown(onlyTile({ type = "button", entity = "switch.a", show_icon = false, show_state = true })))
        -- A hidden name is still known, for a confirmation.
        assert.are.equal("Go", onlyTile({ type = "button", name = "Go", show_name = false,
            tap_action = { action = "perform-action", perform_action = "script.go" } }).name)
    end)

    it("follows a tile card's hide_state", function()
        assert.are.same({ name = true, icon = true, state = false },
            shown(onlyTile({ type = "tile", entity = "light.a", hide_state = true })))
        assert.are.same({ name = true, icon = true, state = true }, shown(onlyTile({ type = "tile", entity = "light.a" })))
    end)

    it("follows a glance card's show_name, show_icon and show_state, and an entity's own show_state", function()
        local tiles = HALovelace.viewTiles({ cards = { { type = "glance", show_name = false, show_state = false,
            entities = { "light.a", { entity = "sensor.b", show_state = true } } } } })
        assert.are.same({ name = false, icon = true, state = false }, shown(tiles[1]))
        assert.are.same({ name = false, icon = true, state = true }, shown(tiles[2]))
        tiles = HALovelace.viewTiles({ cards = { { type = "glance", show_icon = false, entities = { "light.a" } } } })
        assert.are.same({ name = true, icon = false, state = true }, shown(tiles[1]))
    end)

    it("shows a picture glance card's entities as icons, with a state only when asked", function()
        local tiles = HALovelace.viewTiles({ cards = { { type = "picture-glance", image = "x.png",
            entities = { "light.a", { entity = "sensor.b", show_state = true } } } } })
        assert.are.same({ name = false, icon = true, state = false }, shown(tiles[1]))
        assert.are.same({ name = false, icon = true, state = true }, shown(tiles[2]))
    end)

    it("makes buttons of entities rows of type button and perform-action", function()
        local tiles = HALovelace.viewTiles({ cards = { { type = "entities", entities = {
            { type = "button", entity = "button.restart", name = "Restart" },
            { type = "perform-action", name = "Lights off", icon = "mdi:lightbulb-off",
              action_name = "Run", perform_action = "light.turn_off", target = { area_id = "home" } },
            { type = "call-service", name = "Old style", service = "script.turn_on",
              service_data = { entity_id = "script.a" } },
        } } } })
        assert.are.same(TOGGLE("button.restart"), tiles[1].action)
        assert.are.same({ name = "Lights off", icon = "mdi:lightbulb-off", hide_state = true, span = 6,
            action = { domain = "light", service = "turn_off", data = { area_id = "home" } } }, tiles[2])
        assert.are.same({ domain = "script", service = "turn_on", data = { entity_id = "script.a" } }, tiles[3].action)
    end)

    it("makes a tile per entity of a picture-glance card", function()
        local tiles = HALovelace.viewTiles({ cards = { { type = "picture-glance", image = "x.png",
            entities = { "light.a", "binary_sensor.b" } } } })
        assert.are.same({ "light.a", "binary_sensor.b" }, entityIds(tiles))
    end)

    it("shows nothing for a view Home Assistant generates", function()
        local tiles, skipped = HALovelace.viewTiles({ strategy = { type = "areas" } })
        assert.are.same({}, tiles)
        assert.are.equal(0, skipped)
    end)
end)

describe("layout", function()
    local function sections(...)
        local list = {}
        for i, cards in ipairs({ ... }) do list[i] = { type = "grid", cards = cards } end
        return { type = "sections", sections = list }
    end

    it("starts each section, and makes title rows of headings", function()
        assert.are.same({ "|", "# Lights", "light.a:6", "|", "# Climate", "sensor.b:6" }, layout(sections(
            { { type = "heading", heading = "Lights" }, { type = "tile", entity = "light.a" } },
            { { type = "heading", heading = "Climate" }, { type = "tile", entity = "sensor.b" } })))
    end)

    it("keeps a heading card's icon, and an entities card's, with their titles", function()
        local items = HALovelace.viewTiles(sections(
            { { type = "heading", heading = "Lights", icon = "mdi:lightbulb-group" } },
            { { type = "entities", title = "Around", icon = "mdi:home", entities = { "light.a" } } },
            { { type = "heading", heading = "Plain" }, { type = "heading", heading = "Odd", icon = "not an icon" } }))
        local icons = {}
        for _, item in ipairs(items) do
            if item.heading then icons[item.heading] = item.icon or "none" end
        end
        assert.are.same({ Lights = "mdi:lightbulb-group", Around = "mdi:home", Plain = "none", Odd = "none" }, icons)
    end)

    it("uses an older section's title, and an entities card's title", function()
        assert.are.same({ "|", "# Old", "# Around", "light.a:6" }, layout({ type = "sections", sections = {
            { title = "Old", cards = { { type = "entities", title = "Around", entities = { "light.a" } } } },
        } }))
    end)

    it("uses Home Assistant's default widths in a sections view", function()
        assert.are.same({ "|", "light.a:6", "switch.b:6", "switch.c:3", "sensor.d:6", "light.e:6" }, layout(sections({
            { type = "tile", entity = "light.a" },
            { type = "button", entity = "switch.b" },
            { type = "button", entity = "switch.c", show_name = false }, -- only an icon
            { type = "entity", entity = "sensor.d" },
            { type = "light", entity = "light.e" },
        })))
    end)

    it("uses the width a card asks for, also in the older layout_options", function()
        assert.are.same({ "|", "light.a:12", "light.b:12", "light.c:3", "light.d:9" }, layout(sections({
            { type = "tile", entity = "light.a", grid_options = { columns = 12 } },
            { type = "tile", entity = "light.b", grid_options = { columns = "full" } },
            { type = "tile", entity = "light.c", grid_options = { columns = 2 } }, -- narrower than readable
            { type = "tile", entity = "light.d", layout_options = { grid_columns = 3 } },
        })))
    end)

    it("shares a row between the cards of a horizontal stack or grid card", function()
        assert.are.same({ "|", "light.a:4", "light.b:4", "light.c:4", "light.d:6", "light.e:6", "light.f:12" },
            layout(sections({
                { type = "grid", cards = { -- 3 columns unless it says otherwise
                    { type = "tile", entity = "light.a" }, { type = "tile", entity = "light.b" },
                    { type = "tile", entity = "light.c" } } },
                { type = "horizontal-stack", cards = {
                    { type = "tile", entity = "light.d", grid_options = { columns = 3 } }, -- fills its cell
                    { type = "tile", entity = "light.e" } } },
                { type = "vertical-stack", cards = { { type = "tile", entity = "light.f" } } },
            })))
    end)

    it("puts glance entities side by side, icon above name", function()
        assert.are.same({ "|", "a.a:4v", "b.b:4v", "c.c:4v", "light.d:6", "light.e:6" }, layout(sections({
            { type = "glance", entities = { "a.a", "b.b", "c.c" } },
            { type = "entities", entities = { "light.d", "light.e" } },
        })))
    end)

    it("gives cards that hold others rows of their own, except inside a row", function()
        assert.are.same({ "light.a:6", "/", "light.b:6", "light.c:6", "/", "light.d:6",
            "/", "light.e:6", "/", "light.f:12", "/" }, layout({ cards = {
            { type = "tile", entity = "light.a" },
            { type = "horizontal-stack", cards = {
                { type = "horizontal-stack", cards = { -- inside a row: no breaks of its own
                    { type = "tile", entity = "light.b" }, { type = "tile", entity = "light.c" } } } } },
            { type = "tile", entity = "light.d" },
            { type = "entities", entities = { "light.e" } },
            { type = "vertical-stack", cards = { { type = "tile", entity = "light.f" } } },
        } }, true))
    end)

    it("keeps a tile card's vertical layout", function()
        assert.are.same({ "light.a:6v" }, layout({ cards = { { type = "tile", entity = "light.a", vertical = true } } }))
    end)

    it("gives tiles half the width in views without widths, ignoring what cards ask", function()
        assert.are.same({ "light.a:6", "light.b:6" }, layout({ cards = {
            { type = "tile", entity = "light.a", grid_options = { columns = 12 } },
            { type = "button", entity = "light.b" },
        } }))
    end)
end)

describe("tap actions", function()
    it("a tile card opens more-info, and its icon toggles what can be toggled, as in Home Assistant", function()
        local light = onlyTile({ type = "tile", entity = "light.a" })
        assert.are.same(MORE_INFO("light.a"), light.action)
        assert.are.same(TOGGLE("light.a"), light.icon_action)
        assert.are.same(TOGGLE("scene.a"), onlyTile({ type = "tile", entity = "scene.a" }).icon_action)
        assert.is_nil(onlyTile({ type = "tile", entity = "sensor.a" }).icon_action) -- a tap on it is one on the tile
        assert.is_nil(onlyTile({ type = "tile", entity = "light.a", icon_tap_action = { action = "none" } }).icon_action)
        assert.is_nil(onlyTile({ type = "tile", entity = "light.a", tap_action = { action = "none" } }).action)
    end)

    it("a tile card's own tap action wins when it does something", function()
        local tile = onlyTile({ type = "tile", entity = "cover.a",
            tap_action = { action = "perform-action", perform_action = "cover.open_cover", target = { entity_id = "cover.a" } } })
        assert.are.same({ domain = "cover", service = "open_cover", data = { entity_id = "cover.a" } }, tile.action)
    end)

    it("a button card toggles what Home Assistant toggles by default", function()
        assert.are.same(TOGGLE("switch.a"), onlyTile({ type = "button", entity = "switch.a" }).action)
        assert.are.same(MORE_INFO("sensor.a"), onlyTile({ type = "button", entity = "sensor.a" }).action)
    end)

    it("an entity card opens more-info by default", function()
        assert.are.same(MORE_INFO("light.a"), onlyTile({ type = "entity", entity = "light.a" }).action)
        assert.are.same(TOGGLE("light.a"), onlyTile({ type = "entity", entity = "light.a", tap_action = { action = "toggle" } }).action)
    end)

    it("an entities row runs what has a button, and opens more-info otherwise (its switch toggles)", function()
        local tiles = HALovelace.viewTiles({ cards = { { type = "entities", entities = { "light.a", "script.b", "sensor.c" } } } })
        assert.are.same(MORE_INFO("light.a"), tiles[1].action)
        assert.is_true(tiles[1].switch)
        assert.are.same(TOGGLE("script.b"), tiles[2].action)
        assert.are.same(MORE_INFO("sensor.c"), tiles[3].action)
    end)

    it("gives an entities row of something that turns on and off a switch instead of its state", function()
        local tiles = HALovelace.viewTiles({ cards = { { type = "entities", entities = { "light.a", "remote.b", "script.c" } } } })
        assert.is_true(tiles[1].switch and tiles[1].hide_state)
        assert.is_true(tiles[2].switch)
        assert.is_nil(tiles[3].switch)
        tiles = HALovelace.viewTiles({ cards = { { type = "glance", entities = { "light.a" } } } })
        assert.is_nil(tiles[1].switch)
    end)

    it("gives a tile card's brightness feature and a light card a brightness bar", function()
        local tiles = HALovelace.viewTiles({ cards = {
            { type = "tile", entity = "light.a", features = { { type = "light-brightness" } } },
            { type = "light", entity = "light.b" } } })
        assert.are.same({ { type = "light-brightness" } }, tiles[1].features)
        assert.are.same({ { type = "light-brightness" } }, tiles[2].features)
    end)

    it("gives a tile card with the toggle feature a switch, keeping its state", function()
        local tile = HALovelace.viewTiles({ cards = { { type = "tile", entity = "switch.a",
            features = { { type = "toggle" } } } } })[1]
        assert.is_true(tile.switch)
        assert.is_nil(tile.hide_state)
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

    it("navigates to a view of a dashboard", function()
        assert.are.same({ navigate = { url_path = "e-reader", view = "bedside" } },
            HALovelace.toAction({ action = "navigate", navigation_path = "/e-reader/bedside" }))
        assert.are.same({ navigate = { view = "1" } },
            HALovelace.toAction({ action = "navigate", navigation_path = "/lovelace/1?edit=1" }))
        assert.are.same({ navigate = { url_path = "e-reader" } },
            HALovelace.toAction({ action = "navigate", navigation_path = "/e-reader" }))
        -- Home Assistant's own pages aren't dashboards.
        assert.is_nil(HALovelace.toAction({ action = "navigate", navigation_path = "/config/areas" }))
        assert.is_nil(HALovelace.toAction({ action = "navigate", navigation_path = "/history" }))
        assert.is_nil(HALovelace.toAction({ action = "navigate", navigation_path = "/a/b/c" }))
    end)

    it("ignores actions the reader can't run", function()
        for _, action in ipairs({ "navigate", "url", "assist", "none", "fire-dom-event" }) do
            assert.is_nil(HALovelace.toAction({ action = action }, "light.a"))
        end
        assert.is_nil(HALovelace.toAction({ action = "more-info" }))
        assert.are.same(MORE_INFO("light.a"), HALovelace.toAction({ action = "more-info" }, "light.a"))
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

describe("visibility", function()
    local states = {
        ["person.alex"] = { state = "home" },
        ["sensor.temp"] = { state = "21.5", attributes = { battery = 80 } },
        ["input_number.limit"] = { state = "20" },
    }
    local env = { states = states, user_id = "u1", screen_width = 600 }
    local function met(conditions) return HALovelace.conditionsMet(conditions, env) end

    it("checks states, also an attribute's, and lists of them", function()
        assert.is_true(met({ { condition = "state", entity = "person.alex", state = "home" } }))
        assert.is_true(met({ { condition = "state", entity = "person.alex", state = { "away", "home" } } }))
        assert.is_false(met({ { condition = "state", entity = "person.alex", state_not = "home" } }))
        assert.is_true(met({ { condition = "state", entity = "sensor.temp", attribute = "battery", state = "80" } }))
        assert.is_false(met({ { condition = "state", entity = "light.gone", state = "on" } }))
        -- The older conditional card format, without `condition`.
        assert.is_true(met({ { entity = "person.alex", state_not = "away" } }))
    end)

    it("checks numbers, also against another entity's state", function()
        assert.is_true(met({ { condition = "numeric_state", entity = "sensor.temp", above = 20, below = 22 } }))
        assert.is_false(met({ { condition = "numeric_state", entity = "sensor.temp", above = 21.5 } }))
        assert.is_true(met({ { condition = "numeric_state", entity = "sensor.temp", above = "input_number.limit" } }))
        assert.is_false(met({ { condition = "numeric_state", entity = "person.alex", above = 0 } }))
    end)

    it("checks the screen width, the user, and and/or/not", function()
        assert.is_true(met({ { condition = "screen", media_query = "(max-width: 767px)" } }))
        assert.is_false(met({ { condition = "screen", media_query = "(min-width: 768px)" } }))
        assert.is_true(met({ { condition = "screen", media_query = "(min-width: 1024px), (max-width: 700px)" } }))
        assert.is_true(met({ { condition = "user", users = { "u2", "u1" } } }))
        assert.is_false(met({ { condition = "user", users = { "u2" } } }))
        local home = { condition = "state", entity = "person.alex", state = "home" }
        local away = { condition = "state", entity = "person.alex", state = "away" }
        assert.is_false(met({ { condition = "and", conditions = { home, away } } }))
        assert.is_true(met({ { condition = "or", conditions = { home, away } } }))
        assert.is_true(met({ { condition = "not", conditions = { away } } }))
        assert.is_true(met({ { condition = "time", after = "08:00" } })) -- can't check: holds
    end)

    it("puts the conditions of cards, conditional cards and sections on what they add", function()
        local alex_home = { { condition = "state", entity = "person.alex", state = "home" } }
        local warm = { { condition = "numeric_state", entity = "sensor.temp", above = 25 } }
        local items = HALovelace.viewTiles({ type = "sections", sections = {
            { visibility = warm, cards = {
                { type = "tile", entity = "light.a" },
                { type = "conditional", conditions = alex_home, card = { type = "tile", entity = "light.b" } },
                { type = "tile", entity = "light.c", visibility = alex_home },
            } },
        } })
        local shown = {}
        for _, item in ipairs(items) do
            if item.entity_id then shown[item.entity_id] = HALovelace.isVisible(item, env) end
        end
        assert.are.same({ ["light.a"] = false, ["light.b"] = false, ["light.c"] = false }, shown) -- not warm

        env.states["sensor.temp"] = { state = "26" }
        shown = {}
        for _, item in ipairs(items) do
            if item.entity_id then shown[item.entity_id] = HALovelace.isVisible(item, env) end
        end
        assert.are.same({ ["light.a"] = true, ["light.b"] = true, ["light.c"] = true }, shown)
        env.states["sensor.temp"] = states["sensor.temp"]

        local found, about_user = HALovelace.conditionEntities(items, {})
        assert.are.same({ ["person.alex"] = true, ["sensor.temp"] = true }, found)
        assert.is_false(about_user)
    end)

    it("doesn't count a conditional card as not shown", function()
        local _, skipped = HALovelace.viewTiles({ cards = {
            { type = "conditional", conditions = {}, card = { type = "tile", entity = "light.a" } } } })
        assert.are.equal(0, skipped)
    end)
end)

describe("graphs", function()
    it("gives a sensor card its graph only with graph: line, over 24 hours unless it says otherwise", function()
        local tiles = HALovelace.viewTiles({ cards = {
            { type = "sensor", entity = "sensor.a", graph = "line" },
            { type = "sensor", entity = "sensor.b", graph = "line", hours_to_show = 6 },
            { type = "sensor", entity = "sensor.c" },
            { type = "sensor", entity = "sensor.d", graph = "line", detail = 2, limits = { min = 0, max = "30" } },
        } })
        -- A point per hour (at least 10), six with detail 2; limits as numbers.
        assert.are.same({ hours = 24, points = 24, limits = {} }, tiles[1].graph)
        assert.are.same({ hours = 6, points = 10, limits = {} }, tiles[2].graph)
        assert.is_nil(tiles[3].graph)
        assert.are.same({ hours = 24, points = 144, limits = { min = 0, max = 30 } }, tiles[4].graph)
    end)

    it("gives a tile card with the trend graph feature its graph", function()
        local tile = HALovelace.viewTiles({ cards = { { type = "tile", entity = "sensor.a",
            features = { { type = "trend-graph", hours_to_show = 12 } } } } })[1]
        assert.are.same({ hours = 12 }, tile.graph) -- a point per 5 pixels
        tile = HALovelace.viewTiles({ cards = { { type = "tile", entity = "sensor.a",
            features = { { type = "trend-graph", detail = false } } } } })[1]
        assert.are.same({ hours = 24, points = 24 }, tile.graph)
    end)

    it("makes a wide month tile of a calendar card, of its calendars", function()
        local items, skipped = HALovelace.viewTiles({ type = "sections", sections = { { cards = {
            { type = "calendar", title = "Family", initial_view = "listWeek",
              entities = { "calendar.family", { entity = "calendar.bins" }, "sensor.not_a_calendar" } },
            { type = "calendar", entities = {} },
        } } } })
        assert.are.same({ name = "Family", calendar = { entities = { "calendar.family", "calendar.bins" } }, span = 12 },
            items[#items])
        assert.are.equal(1, skipped) -- the one without calendars
    end)

    it("makes a wide graph tile of a history graph card", function()
        local items, skipped = HALovelace.viewTiles({ type = "sections", sections = { { cards = {
            { type = "history-graph", title = "Temperatures", hours_to_show = 48,
              entities = { "sensor.a", { entity = "sensor.b", name = "Outside" }, { name = "no entity" } } },
            { type = "history-graph", entities = {} },
        } } } })
        assert.are.same({
            name = "Temperatures",
            history = { entities = { { entity_id = "sensor.a" }, { entity_id = "sensor.b", name = "Outside" } },
                hours = 48, legend = true },
            span = 12,
        }, items[#items])
        assert.are.equal(1, skipped) -- the one without entities
    end)

    it("makes a wide graph tile of a statistics graph card, of the statistic it shows", function()
        local item = HALovelace.viewTiles({ cards = { { type = "statistics-graph", title = "Week",
            period = "hour", days_to_show = 7, stat_types = { "min", "mean", "max" }, hide_legend = true,
            entities = { "sensor.out", "sensor.in" } } } })[1]
        assert.are.same({ entities = { { entity_id = "sensor.out" }, { entity_id = "sensor.in" } }, legend = false,
            hours = 7 * 24, statistics = { days = 7, period = "hour", stat = "mean" } }, item.history)
    end)

    it("uses Home Assistant's defaults for a statistics graph: 30 days, by the hour, the mean", function()
        local item = HALovelace.viewTiles({ cards = { { type = "statistics-graph", entities = { "sensor.a" } } } })[1]
        assert.are.same({ days = 30, period = "hour", stat = "mean" }, item.history.statistics)
        assert.are.equal("max", HALovelace.statisticsType({ "max", "min" }))
        assert.are.equal("sum", HALovelace.statisticsType("sum"))
        assert.are.equal("hour", HALovelace.statisticsPeriod("auto"))
        assert.are.equal("day", HALovelace.statisticsPeriod("day"))
    end)
end)

describe("vacuum commands", function()
    -- START + PAUSE + STOP + RETURN_HOME + LOCATE + STATE
    local ALL = 8192 + 4 + 8 + 16 + 512 + 4096
    local function vacuum(state, features)
        return { entity_id = "vacuum.robot", state = state, attributes = { supported_features = features or ALL } }
    end
    local function buttons(feature, entity)
        local result = {}
        for i, b in ipairs(HALovelace.featureButtons(feature, entity)) do
            result[i] = b.service .. (b.disabled and " (disabled)" or "")
        end
        return result
    end
    local feature = HALovelace.supportedFeatures({ { type = "vacuum-commands" } })[1]

    it("keeps a tile card's vacuum commands, with Home Assistant's default list", function()
        local tile = HALovelace.viewTiles({ cards = { { type = "tile", entity = "vacuum.robot", features = {
            { type = "vacuum-commands", commands = { "locate", "nonsense" } }, { type = "fan-speed" } } } } })[1]
        assert.are.same({ { type = "vacuum-commands", commands = { "locate" } } }, tile.features)
        assert.are.same({ "start_pause", "stop", "return_home" }, feature.commands)
        assert.is_nil(HALovelace.supportedFeatures({ { type = "fan-speed" } }))
    end)

    it("starts or pauses depending on the state, and disables what can't be done", function()
        assert.are.same({ "start", "stop (disabled)", "return_to_base" }, buttons(feature, vacuum("docked")))
        assert.are.same({ "pause", "stop", "return_to_base" }, buttons(feature, vacuum("cleaning")))
        assert.are.same({ "start", "stop", "return_to_base (disabled)" }, buttons(feature, vacuum("returning")))
        assert.are.same({ "start (disabled)", "stop (disabled)", "return_to_base (disabled)" },
            buttons(feature, vacuum("unavailable"))) -- all of them
    end)

    it("shows only the commands the vacuum supports", function()
        assert.are.same({ "stop (disabled)" }, buttons(feature, vacuum("docked", 8)))
        -- Neither START nor STATE: one start/pause button.
        assert.are.same({ "start_pause" }, buttons(feature, vacuum("docked", 4)))
        assert.are.same({}, buttons(feature, { entity_id = "light.a", state = "on", attributes = {} }))
    end)
end)

describe("entity card", function()
    it("keeps the attribute and unit it shows", function()
        local tile = HALovelace.viewTiles({ cards = {
            { type = "entity", entity = "climate.t", attribute = "current_temperature", unit = "°C" } } })[1]
        assert.are.equal("current_temperature", tile.attribute)
        assert.are.equal("°C", tile.unit)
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

    it("finds a view by its number in a navigation path, counting from 0", function()
        local view, key = HALovelace.findView(config, "1")
        assert.are.equal(config.views[2], view)
        assert.are.equal(2, key)
        assert.are.equal("down", select(2, HALovelace.findView(config, "0")))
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
            ["calendar"] = { component_name = "calendar", url_path = "calendar", title = "calendar" },
        })
        assert.are.same({
            { url_path = "lovelace" },
            { url_path = "alpha", title = "Alpha" },
            { url_path = "calendar", calendar = true }, -- Home Assistant's Calendar page
            { url_path = "e-reader", title = "E-reader" },
        }, dashboards)
    end)

    it("asks lovelace/config for the default dashboard without a url_path", function()
        assert.is_nil(HALovelace.configUrlPath("lovelace"))
        assert.is_nil(HALovelace.configUrlPath(nil))
        assert.are.equal("e-reader", HALovelace.configUrlPath("e-reader"))
    end)
end)

describe("light brightness", function()
    local function light(state, brightness, modes)
        return { entity_id = "light.a", state = state,
            attributes = { brightness = brightness, supported_color_modes = modes or { "brightness" } } }
    end

    it("gives a light's brightness in segments, 0 while off, and whether it can be dimmed", function()
        assert.are.same({ 7, true }, { HALovelace.brightnessLevel(light("on", 178)) })
        assert.are.same({ 1, true }, { HALovelace.brightnessLevel(light("on", 3)) })
        assert.are.same({ 0, true }, { HALovelace.brightnessLevel(light("off")) })
        assert.are.same({ 0, false }, { HALovelace.brightnessLevel(light("on", nil, { "onoff" })) })
        assert.is_nil((HALovelace.brightnessLevel({ entity_id = "switch.a", state = "on", attributes = {} })))
    end)

    it("sets the brightness of a tapped segment, and turns off with the first while only it is lit", function()
        assert.are.same({ "light", "turn_on", { entity_id = "light.a", brightness_pct = 30 } },
            { HALovelace.brightnessCall("light.a", 3, 7) })
        assert.are.same({ "light", "turn_on", { entity_id = "light.a", brightness_pct = 10 } },
            { HALovelace.brightnessCall("light.a", 1, 0) })
        assert.are.same({ "light", "turn_off", { entity_id = "light.a" } }, { HALovelace.brightnessCall("light.a", 1, 1) })
    end)
end)

describe("pictures", function()
    it("shows a picture card's image, its tap action, and its alt text for a confirmation", function()
        local tile = onlyTile({ type = "picture", image = "/local/plan.png", alt_text = "Floor plan",
            tap_action = { action = "navigate", navigation_path = "/lovelace/home" } })
        assert.are.same({ image = "/local/plan.png" }, tile.picture)
        assert.are.equal("Floor plan", tile.name)
        assert.are.same({ navigate = { view = "home" } }, tile.action)
        assert.is_true(tile.hide_name and tile.hide_state)
        assert.are.equal(12, tile.span)
    end)

    it("shows a camera's snapshot on a picture entity card, with its name and state", function()
        local tile = onlyTile({ type = "picture-entity", entity = "camera.door", show_state = false,
            aspect_ratio = "16:9" })
        assert.are.same({ entity = "camera.door", aspect = 9 / 16 }, tile.picture)
        assert.are.equal("camera.door", tile.entity_id)
        assert.is_nil(tile.hide_name)
        assert.is_true(tile.hide_state)
    end)

    it("shows a picture entity card's images by state, and an entity without a picture as a tile", function()
        local tile = onlyTile({ type = "picture-entity", entity = "light.a", image = "/local/off.jpg",
            state_image = { on = "/local/on.jpg" } })
        assert.are.same({ image = "/local/off.jpg", state_images = { on = "/local/on.jpg" }, state_entity = "light.a" },
            tile.picture)
        assert.is_nil(onlyTile({ type = "picture-entity", entity = "light.a" }).picture)
    end)

    it("puts a picture glance card's entities on its picture, as icons", function()
        local tile = onlyTile({ type = "picture-glance", title = "Garden", camera_image = "camera.garden",
            entities = { "light.a", { entity = "binary_sensor.b", show_state = true, icon = "mdi:door" },
                { entity = "lock.c", tap_action = { action = "toggle" } } } })
        assert.are.same({ entity = "camera.garden" }, tile.picture)
        assert.are.equal("Garden", tile.name)
        assert.are.same({
            { entity_id = "light.a", action = TOGGLE("light.a"), toggle = true },
            { entity_id = "binary_sensor.b", icon = "mdi:door", show_state = true, action = MORE_INFO("binary_sensor.b") },
            { entity_id = "lock.c", action = TOGGLE("lock.c") },
        }, tile.glance)
    end)

    it("can't show a picture from a media source", function()
        local _, skipped = HALovelace.viewTiles({ cards = { { type = "picture",
            image = { media_content_id = "media-source://media_source/local/a.jpg" } } } })
        assert.are.equal(1, skipped)
    end)
end)

describe("HALovelace.aspectRatio", function()
    it("reads 16:9, 16x9, a width for a height of 1, and a height in percent", function()
        assert.are.equal(9 / 16, HALovelace.aspectRatio("16:9"))
        assert.are.equal(9 / 16, HALovelace.aspectRatio("16x9"))
        assert.are.equal(1 / 2, HALovelace.aspectRatio("2"))
        assert.are.equal(0.5, HALovelace.aspectRatio("50%"))
        assert.is_nil(HALovelace.aspectRatio("wide"))
    end)
end)

describe("thermostats", function()
    it("shows a thermostat card's dial, as wide as the section", function()
        local tile = onlyTile({ type = "thermostat", entity = "climate.a" })
        assert.is_true(tile.thermostat)
        assert.are.equal(12, tile.span)
    end)

    it("shows a tile card's target temperature feature", function()
        local tile = onlyTile({ type = "tile", entity = "climate.a", features = { { type = "target-temperature" } } })
        assert.are.same({ { type = "target-temperature" } }, tile.features)
    end)
end)

describe("media control", function()
    local function player(state, features, attributes)
        attributes = attributes or {}
        attributes.supported_features = features
        return { entity_id = "media_player.a", state = state, attributes = attributes }
    end
    local function icons(entity)
        local list = {}
        for _, button in ipairs(HALovelace.mediaControls(entity)) do
            table.insert(list, button.icon:sub(5) .. "=" .. button.service)
        end
        return list
    end
    -- PAUSE, PREVIOUS_TRACK, NEXT_TRACK, TURN_ON, TURN_OFF, PLAY
    local ALL = 1 + 16 + 32 + 128 + 256 + 16384

    it("shows a media control card as wide as the section", function()
        local tile = onlyTile({ type = "media-control", entity = "media_player.a" })
        assert.is_true(tile.media)
        assert.are.equal(12, tile.span)
    end)

    it("has the buttons Home Assistant shows for the state", function()
        assert.are.same({ "power=turn_off", "skip-previous=media_previous_track", "pause=media_pause",
            "skip-next=media_next_track" }, icons(player("playing", ALL)))
        assert.are.same({ "power=turn_off", "skip-previous=media_previous_track", "play=media_play",
            "skip-next=media_next_track" }, icons(player("paused", ALL)))
        assert.are.same({ "power=turn_on" }, icons(player("off", ALL)))
        assert.are.same({ "stop=media_stop" }, icons(player("playing", 4096)))
        assert.are.same({}, icons(player("unavailable", ALL)))
    end)

    it("tells the title and artist, and how far it is", function()
        local entity = player("playing", ALL, { media_title = "Song", media_album_name = "Album",
            media_duration = 200, media_position = 50, media_position_updated_at = "2026-12-01T10:00:00+00:00" })
        assert.are.same({ "Song", "Album" }, { HALovelace.mediaText(entity) })
        local updated = os.time({ year = 2026, month = 12, day = 1, hour = 10, min = 0, sec = 0, isdst = false })
        -- 50 seconds in when it said, 50 seconds later: halfway.
        local at = updated + 50 + (os.time(os.date("*t", updated)) - os.time(os.date("!*t", updated)))
        assert.are.equal(0.5, HALovelace.mediaProgress(entity, at))
        entity.state = "paused"
        assert.are.equal(0.25, HALovelace.mediaProgress(entity, at))
    end)
end)

describe("light modes", function()
    local function light(attributes, state)
        return { entity_id = "light.a", state = state or "on", attributes = attributes }
    end

    it("can set what the light supports", function()
        assert.are.same({}, HALovelace.lightModes(light({ supported_color_modes = { "onoff" } })))
        assert.are.same({ "brightness", "color_temp" },
            HALovelace.lightModes(light({ supported_color_modes = { "color_temp" } })))
        assert.are.same({ "brightness", "color_temp", "color" },
            HALovelace.lightModes(light({ supported_color_modes = { "color_temp", "hs" } })))
    end)

    it("steps the color temperature between the light's limits, warm at the bottom", function()
        local entity = light({ color_temp_kelvin = 2700, min_color_temp_kelvin = 2700, max_color_temp_kelvin = 6300 })
        assert.are.same({ 1, 2700 }, { HALovelace.colorTempLevel(entity) })
        assert.are.same({ "light", "turn_on", { entity_id = "light.a", color_temp_kelvin = 6300 } },
            { HALovelace.colorTempCall(entity, 10) })
        assert.are.same({ "light", "turn_on", { entity_id = "light.a", color_temp_kelvin = 4500 } },
            { HALovelace.colorTempCall(entity, 5.5) })
        entity.state = "off"
        assert.are.equal(0, (HALovelace.colorTempLevel(entity)))
    end)

    it("steps the hue every 30 degrees", function()
        assert.are.equal(5, HALovelace.hueLevel(light({ hs_color = { 125, 80 }, color_mode = "hs" })))
        assert.are.equal(0, HALovelace.hueLevel(light({ hs_color = { 125, 80 }, color_mode = "color_temp" })))
        assert.are.same({ "light", "turn_on", { entity_id = "light.a", hs_color = { 120, 100 } } },
            { HALovelace.hueCall("light.a", 5) })
    end)
end)

describe("light effects", function()
    it("offers the effects of a light that supports them", function()
        local entity = { entity_id = "light.a", state = "on",
            attributes = { supported_features = 4, effect_list = { "off", "colorloop" }, effect = "colorloop" } }
        assert.are.same({ { "off", "colorloop" }, "colorloop" }, { HALovelace.lightEffects(entity) })
        assert.are.same({ "light", "turn_on", { entity_id = "light.a", effect = "off" } },
            { HALovelace.effectCall("light.a", "off") })
        entity.attributes.supported_features = 0
        assert.are.same({}, (HALovelace.lightEffects(entity)))
    end)
end)
