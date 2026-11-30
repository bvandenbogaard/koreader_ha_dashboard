-- Connectivity behaviour of the dashboard: polling, Home Assistant going away
-- and coming back, the network dropping and returning, and the device sleeping.

local Fakes = require("spec.support.koreader_fakes")

local POLL = 30 -- the dashboard's polling interval, in seconds

local function state(entity_id, value)
    return { entity_id = entity_id, state = value, attributes = { friendly_name = entity_id } }
end

--- A Home Assistant client double: answers with `states`, or fails while `down`.
local function fakeClient()
    local client = {
        down = false,
        error = "Connection failed: timeout",
        states = {
            ["light.desk"] = state("light.desk", "off"),
            ["sensor.temp"] = state("sensor.temp", "20"),
            ["light.other"] = state("light.other", "on"), -- not on the dashboard
        },
        fetches = 0,
        service_calls = {},
    }
    function client:getAllStates()
        self.fetches = self.fetches + 1
        if self.on_fetch then self.on_fetch() end
        if self.down then
            return nil, self.error
        end
        local copy = {}
        for id, s in pairs(self.states) do copy[id] = s end
        return copy
    end
    function client:callService(domain, service, data)
        table.insert(self.service_calls, { domain = domain, service = service, data = data })
        if self.down then
            return nil, self.error
        end
        return self.service_response or {}
    end
    -- The dashboard made in Home Assistant: a view with a light and a sensor.
    -- `dashboard_error` (and `dashboard_code`) make loading it fail.
    client.dashboard = { views = { { title = "Home", path = "home", cards = {
        { type = "tile", entity = "light.desk" },
        { type = "entity", entity = "sensor.temp" },
    } } } }
    client.dashboard_loads = 0
    function client:getDashboardConfig(url_path)
        self.dashboard_loads = self.dashboard_loads + 1
        self.dashboard_url_path = url_path
        if self.down or self.dashboard_error then
            return nil, self.dashboard_error or self.error, self.dashboard_code
        end
        return self.dashboard
    end
    function client:getDashboards()
        return { { url_path = "lovelace" }, { url_path = "e-reader", title = "E-reader" } }
    end
    -- Home Assistant's frontend icon data, with one icon the plugin doesn't ship.
    client.icon_requests = 0
    function client:getFrontendJson(path)
        self.icon_requests = self.icon_requests + 1
        if self.down then return nil, self.error end
        return ({
            ["/static/mdi/iconMetadata.json"] = { version = "1", parts = { { file = "all" } } },
            ["/static/mdi/all.json"] = { sofa = "M1 1H2", ["lightbulb-off"] = "M3 3H4" },
        })[path]
    end
    -- Home Assistant's icon rules (WebSocket API): none unless a test sets `entity_icons`.
    function client:getEntityIcons()
        if self.down or not self.entity_icons then return nil, "no icon rules" end
        return self.entity_icons
    end
    return client
end

local function fakeMain(client, cache_dir)
    local HAIcons = require("ha_icons")
    return {
        client = client,
        icons = HAIcons:new {
            client = client,
            cache_dir = cache_dir,
            shipped_dir = cache_dir .. "/none", -- the plugin ships no icons
        },
        settings = { data = {} },
        -- As the plugin's own (main.lua), minus writing the settings file.
        saveDashboardCache = function(self, definition)
            self.settings.data.dashboard_cache = definition
            self.cache_saves = (self.cache_saves or 0) + 1
        end,
        chooseView = function(self, url_path, view)
            self.settings.data.dashboard = url_path
            self.settings.data.view = view
            self.settings.data.dashboard_cache = nil
            if self.dashboard_dialog then
                self.dashboard_dialog:refresh()
            end
        end,
    }
end

describe("HADashboardDialog connectivity", function()
    local fakes, UIManager, client, main, HADashboardDialog, cache_dir

    before_each(function()
        fakes = Fakes.install()
        UIManager = fakes.UIManager
        HADashboardDialog = require("ha_dashboard_dialog")
        client = fakeClient()
        cache_dir = os.tmpname()
        os.remove(cache_dir)
        -- Icons downloaded on an earlier day: the light and sensor domains' icons, and a robot.
        assert(os.execute("mkdir -p '" .. cache_dir .. "/mdi'"))
        for _, name in ipairs({ "lightbulb", "eye", "robot" }) do
            assert(io.open(cache_dir .. "/mdi/" .. name .. ".svg", "w")):close()
        end
        main = fakeMain(client, cache_dir)
    end)

    after_each(function()
        os.execute("rm -rf '" .. cache_dir .. "'")
    end)

    local function open()
        local dashboard = HADashboardDialog:new(main, function() end, function() end)
        main.dashboard_dialog = dashboard
        return dashboard
    end

    local function tileTexts(dashboard)
        local texts = {}
        for _, tile in ipairs(dashboard.menu.tiles or {}) do
            texts[tile.top_text] = tile.bottom_text
        end
        return texts
    end

    local function networkWarnings()
        return #UIManager:popupsMatching("Waiting for network connectivity")
    end

    -- "Can't reach Home Assistant" errors.
    local function errorPopups()
        return #UIManager:popupsMatching("HA Dashboard offline:")
    end

    describe("when opened", function()
        it("loads the states once the dashboard is on screen, then polls every 30 seconds", function()
            local dashboard = open()
            assert.are.equal(0, client.fetches) -- shows the empty dashboard first
            assert.are.equal(1, #UIManager:popupsMatching("Loading"))

            UIManager:advance(0)
            assert.are.equal(1, client.fetches)
            assert.are.equal(0, #UIManager:popupsMatching("Loading"))
            assert.are.same({ ["light.desk"] = "off", ["sensor.temp"] = "20" }, tileTexts(dashboard))

            UIManager:advance(3 * POLL)
            assert.are.equal(4, client.fetches)
            assert.are.equal(1, UIManager:taskCount()) -- polls don't pile up
        end)

        it("only redraws on a poll when a state changed, which limits e-ink ghosting", function()
            local dashboard = open()
            UIManager:advance(1) -- the first load, and fetching the missing icons
            local draws = dashboard.menu.draws

            UIManager:advance(3 * POLL)
            assert.are.equal(draws, dashboard.menu.draws)

            client.states["sensor.temp"] = state("sensor.temp", "21")
            UIManager:advance(POLL)
            assert.are.equal(draws + 1, dashboard.menu.draws)
            assert.are.equal("21", tileTexts(dashboard)["sensor.temp"])

            -- An explicit refresh (e.g. after editing a tile) always redraws.
            dashboard:refresh()
            assert.are.equal(draws + 2, dashboard.menu.draws)
        end)

        it("without a network, shows the warning and doesn't try to connect", function()
            fakes.NetworkMgr.connected = false
            local dashboard = open()
            UIManager:advance(5 * POLL)

            assert.are.equal(0, client.fetches)
            assert.are.equal(1, networkWarnings())
            assert.are.equal(0, #UIManager:popupsMatching("Loading"))

            fakes.NetworkMgr.connected = true
            dashboard:onNetworkConnected()
            assert.are.equal(1, client.fetches)
            assert.are.equal(0, networkWarnings())
            assert.are.same({ ["light.desk"] = "off", ["sensor.temp"] = "20" }, tileTexts(dashboard))
        end)
    end)

    describe("when Home Assistant can't be reached", function()
        it("shows one error popup, keeps the last states and keeps trying", function()
            local dashboard = open()
            UIManager:advance(0)

            client.down = true
            UIManager:advance(POLL)
            assert.are.equal(1, errorPopups())
            assert.truthy(UIManager:popupsMatching("timeout")[1])
            assert.are.same({ ["light.desk"] = "off", ["sensor.temp"] = "20" }, tileTexts(dashboard))

            UIManager:advance(3 * POLL)
            assert.are.equal(5, client.fetches) -- still polling
            assert.are.equal(1, errorPopups()) -- replaced, not stacked
        end)

        it("closes the error and shows the new states once it's back", function()
            local dashboard = open()
            UIManager:advance(0)
            client.down = true
            UIManager:advance(POLL)

            client.down = false
            client.states["light.desk"] = state("light.desk", "on")
            UIManager:advance(POLL)

            assert.are.equal(0, errorPopups())
            assert.are.same({ ["light.desk"] = "on", ["sensor.temp"] = "20" }, tileTexts(dashboard))
        end)

        it("shows the error when loading fails right after opening", function()
            client.down = true
            open()
            UIManager:advance(0)
            assert.are.equal(0, #UIManager:popupsMatching("Loading"))
            assert.are.equal(1, errorPopups())
        end)
    end)

    describe("when the network drops and returns", function()
        it("stops polling while disconnected and replaces the error with the network warning", function()
            local dashboard = open()
            UIManager:advance(0)
            client.down = true
            UIManager:advance(POLL)
            assert.are.equal(1, errorPopups())

            dashboard:onNetworkDisconnected()
            local fetches = client.fetches
            UIManager:advance(10 * POLL)

            assert.are.equal(fetches, client.fetches)
            assert.are.equal(0, UIManager:taskCount())
            assert.are.equal(1, networkWarnings())
            assert.are.equal(0, errorPopups())
        end)

        it("refreshes right away on reconnect and resumes polling", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onNetworkDisconnected()
            client.states["light.desk"] = state("light.desk", "on")

            dashboard:onNetworkConnected()
            assert.are.equal(2, client.fetches)
            assert.are.equal(0, networkWarnings())
            assert.are.equal("on", tileTexts(dashboard)["light.desk"])

            UIManager:advance(2 * POLL)
            assert.are.equal(4, client.fetches)
            assert.are.equal(1, UIManager:taskCount())
        end)

        it("doesn't stack network warnings when disconnected twice", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onNetworkDisconnected()
            dashboard:onNetworkDisconnected()
            assert.are.equal(1, networkWarnings())
        end)
    end)

    describe("when the device sleeps and wakes", function()
        it("doesn't poll while asleep", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onSuspend()
            UIManager:advance(3600)
            assert.are.equal(1, client.fetches)
            assert.are.equal(0, UIManager:taskCount())
        end)

        it("refreshes on wake when the network is up, and resumes polling", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onSuspend()
            UIManager:advance(3600)
            client.states["light.desk"] = state("light.desk", "on")

            dashboard:onResume()
            assert.are.equal(2, client.fetches)
            assert.are.equal("on", tileTexts(dashboard)["light.desk"])
            UIManager:advance(POLL)
            assert.are.equal(3, client.fetches)
            assert.are.equal(1, UIManager:taskCount())
        end)

        it("waits for Wi-Fi after waking, without errors, then refreshes once", function()
            -- What a Kobo does: Wi-Fi goes off for sleep and reconnects a few seconds after waking.
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onSuspend()
            fakes.NetworkMgr.connected = false
            dashboard:onNetworkDisconnected()
            UIManager:advance(3600)

            dashboard:onResume()
            UIManager:advance(5)
            assert.are.equal(1, client.fetches)
            assert.are.equal(0, networkWarnings()) -- Wi-Fi is still reconnecting
            assert.are.equal(0, errorPopups())

            fakes.NetworkMgr.connected = true
            dashboard:onNetworkConnected()
            assert.are.equal(2, client.fetches)
            UIManager:advance(dashboard.wifi_grace_period)
            assert.are.equal(0, networkWarnings())
            assert.are.equal(1, UIManager:taskCount()) -- just the poll
        end)

        it("shows the network warning when Wi-Fi isn't back after the grace period", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onSuspend()
            fakes.NetworkMgr.connected = false
            dashboard:onNetworkDisconnected()

            dashboard:onResume()
            UIManager:advance(dashboard.wifi_grace_period - 1)
            assert.are.equal(0, networkWarnings())
            UIManager:advance(1)
            assert.are.equal(1, networkWarnings())
            assert.are.equal(1, client.fetches)
        end)

        it("never shows the network warning while asleep", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onSuspend()
            dashboard:onNetworkDisconnected()
            UIManager:advance(3600)
            assert.are.equal(0, networkWarnings())
        end)

        it("takes the network warning off the screen when going to sleep", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onNetworkDisconnected()
            assert.are.equal(1, networkWarnings())

            dashboard:onSuspend()
            assert.are.equal(0, networkWarnings())
        end)

        it("doesn't show a pending warning when going back to sleep before it's due", function()
            local dashboard = open()
            UIManager:advance(0)
            fakes.NetworkMgr.connected = false
            dashboard:onSuspend()
            dashboard:onResume()
            dashboard:onSuspend()
            UIManager:advance(3600)
            assert.are.equal(0, networkWarnings())
            assert.are.equal(0, UIManager:taskCount())
        end)

        it("doesn't poll when the network returns while still asleep", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onSuspend()
            dashboard:onNetworkDisconnected()
            dashboard:onNetworkConnected()
            UIManager:advance(10 * POLL)
            assert.are.equal(1, client.fetches)

            dashboard:onResume()
            assert.are.equal(2, client.fetches)
        end)

        it("doesn't schedule another poll when sleep starts during a request", function()
            local dashboard = open()
            UIManager:advance(0)
            client.on_fetch = function() dashboard:onSuspend() end
            UIManager:advance(POLL)
            assert.are.equal(0, UIManager:taskCount())
        end)
    end)

    describe("when closed", function()
        it("stops polling, closes its popups and ignores later events", function()
            local dashboard = open()
            UIManager:advance(0)
            client.down = true
            UIManager:advance(POLL)

            dashboard.menu.close_callback()
            assert.is_nil(main.dashboard_dialog)
            assert.are.equal(0, UIManager:taskCount())
            assert.are.equal(0, errorPopups())

            local fetches = client.fetches
            dashboard:onNetworkConnected()
            dashboard:onResume()
            UIManager:advance(10 * POLL)
            assert.are.equal(fetches, client.fetches)
        end)

        it("never shows the network warning after closing", function()
            local dashboard = open()
            UIManager:advance(0)
            fakes.NetworkMgr.connected = false
            dashboard:onSuspend()
            dashboard:onResume() -- a warning is now pending
            dashboard.menu.close_callback()

            dashboard:onNetworkDisconnected()
            UIManager:advance(3600)
            assert.are.equal(0, networkWarnings())
            assert.are.equal(0, UIManager:taskCount())
        end)
    end)

    describe("tile icons", function()
        local function tileIcon(dashboard, name)
            for _, tile in ipairs(dashboard.menu.tiles) do
                if tile.top_text == name then
                    return tile
                end
            end
        end

        it("uses the card's icon instead of the entity's own", function()
            client.dashboard.views[1].cards[1].icon = "mdi:robot" -- downloaded earlier
            local dashboard = open()
            UIManager:advance(0)
            assert.are.equal("mdi:robot", tileIcon(dashboard, "light.desk").icon)
            assert.are_not.equal("mdi:robot", tileIcon(dashboard, "sensor.temp").icon)
        end)

        it("shows the domain icon until Home Assistant's own is fetched, then redraws with it", function()
            client.states["light.desk"].attributes.icon = "mdi:sofa"
            local dashboard = open()
            UIManager:advance(0)
            assert.are.equal("mdi:lightbulb", tileIcon(dashboard, "light.desk").icon) -- fallback
            assert.are.equal(0, client.icon_requests) -- fetched only after drawing

            UIManager:advance(1)
            assert.are.equal("mdi:sofa", tileIcon(dashboard, "light.desk").icon)
            assert.are.equal(2, client.icon_requests) -- metadata and one part

            UIManager:advance(POLL)
            assert.are.equal("mdi:sofa", tileIcon(dashboard, "light.desk").icon)
            assert.are.equal(2, client.icon_requests) -- cached now
            assert.are.equal(1, UIManager:taskCount())
        end)

        it("follows Home Assistant's icon rules for the entity's state", function()
            client.entity_icons = {
                light = { _ = { default = "mdi:lightbulb", state = { off = "mdi:lightbulb-off" } } },
            }
            local dashboard = open()
            UIManager:advance(0)
            assert.are.equal("mdi:lightbulb", tileIcon(dashboard, "light.desk").icon) -- until fetched
            UIManager:advance(1)
            assert.are.equal("mdi:lightbulb-off", tileIcon(dashboard, "light.desk").icon)

            client.states["light.desk"].state = "on"
            UIManager:advance(POLL)
            assert.are.equal("mdi:lightbulb", tileIcon(dashboard, "light.desk").icon)
        end)

        it("falls back for an icon Home Assistant doesn't know, and doesn't ask again", function()
            client.states["light.desk"].attributes.icon = "mdi:no-such-icon"
            local dashboard = open()
            UIManager:advance(0)
            UIManager:advance(1 + 3 * POLL)
            assert.are.equal("mdi:lightbulb", tileIcon(dashboard, "light.desk").icon)
            assert.are.equal(2, client.icon_requests)
        end)

        it("doesn't fetch icons while asleep", function()
            client.states["light.desk"].attributes.icon = "mdi:sofa"
            local dashboard = open()
            UIManager:advance(0)
            dashboard:onSuspend()
            UIManager:advance(3600)
            assert.are.equal(0, client.icon_requests)
        end)

    end)

    describe("the dashboard from Home Assistant", function()
        local function names(dashboard)
            local result = {}
            for i, tile in ipairs(dashboard.menu.tiles or {}) do result[i] = tile.top_text end
            return result
        end

        it("shows the view's cards in their order, titled after the view", function()
            client.dashboard.views[1].cards = {
                { type = "entity", entity = "sensor.temp", name = "Temperature" },
                { type = "tile", entity = "light.desk" },
            }
            local dashboard = open()
            UIManager:advance(0)
            assert.are.same({ "Temperature", "light.desk" }, names(dashboard))
            assert.are.equal("Home", dashboard.menu.title)
        end)

        it("shows an entity Home Assistant doesn't have as unavailable", function()
            table.insert(client.dashboard.views[1].cards, { type = "tile", entity = "light.gone" })
            local dashboard = open()
            UIManager:advance(0)
            assert.are.equal("unavailable", tileTexts(dashboard)["light.gone"])
        end)

        it("keeps the view as loaded, and shows that one while the dashboard can't be loaded", function()
            local first = open()
            UIManager:advance(0)
            first.menu.close_callback()
            assert.are.equal(1, main.cache_saves)

            client.dashboard_error = "Connection failed: timeout"
            local dashboard = open()
            UIManager:advance(0)
            assert.are.same({ ["light.desk"] = "off", ["sensor.temp"] = "20" }, tileTexts(dashboard))
            assert.is_nil(UIManager:popupsMatching("Couldn't load the dashboard")[1])

            client.dashboard_error = nil
            dashboard:refresh()
            assert.are.equal(1, main.cache_saves) -- unchanged, so not written again
        end)

        it("says so when the dashboard can't be loaded and none was loaded before", function()
            client.dashboard_error = "Connection failed: timeout"
            open()
            UIManager:advance(0)
            assert.truthy(UIManager:popupsMatching("Couldn't load the dashboard")[1])
        end)

        it("explains a dashboard Home Assistant makes by itself", function()
            client.dashboard_error, client.dashboard_code = "No config found.", "config_not_found"
            open()
            UIManager:advance(0)
            assert.truthy(UIManager:popupsMatching("makes this dashboard by itself")[1])
        end)

        it("doesn't leave the previous view's tiles under the error of a chosen dashboard that fails", function()
            local dashboard = open()
            UIManager:advance(0)
            client.dashboard_error, client.dashboard_code = "No config found.", "config_not_found"
            main:chooseView("energy", nil)
            assert.are.same({}, dashboard.menu.tiles)
            assert.are.equal("Home Assistant Dashboard", dashboard.menu.title)
            assert.truthy(UIManager:popupsMatching("makes this dashboard by itself")[1])

            UIManager:advance(POLL) -- polling goes on without tiles
            assert.are.same({}, dashboard.menu.tiles)
        end)

        it("says once how many cards it can't show", function()
            table.insert(client.dashboard.views[1].cards, { type = "history-graph", entities = { "sensor.temp" } })
            local dashboard = open()
            UIManager:advance(0)
            assert.truthy(UIManager:popupsMatching("can't show: 1")[1])
            UIManager:advance(5) -- the note times out (in KOReader)
            UIManager.shown = {}
            dashboard:refresh()
            assert.is_nil(UIManager:popupsMatching("can't show")[1])
        end)

        it("shows the entity's details on a long press", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard.menu.tiles[2].hold_callback()
            assert.truthy(UIManager:popupsMatching("State: 20")[1])
        end)

        it("asks first when the card's action wants a confirmation", function()
            client.dashboard.views[1].cards[1].icon_tap_action = { action = "toggle", confirmation = { text = "Sure?" } }
            local dashboard = open()
            UIManager:advance(0)
            dashboard.menu.tiles[1].callback()
            assert.are.equal(0, #client.service_calls)

            UIManager:popupsMatching("Sure?")[1].ok_callback()
            assert.are.equal(1, #client.service_calls)
        end)

        it("switches to another view or dashboard from the menu icon", function()
            table.insert(client.dashboard.views, { title = "Sensors", cards = { { type = "entity", entity = "sensor.temp" } } })
            local dashboard = open()
            UIManager:advance(0)

            dashboard.menu.onLeftButtonTap()
            local menu = UIManager.shown[#UIManager.shown]
            assert.are.equal("✓ Home", menu.buttons[1][1].text)
            assert.are.equal("Sensors", menu.buttons[2][1].text)
            menu.buttons[2][1].callback()
            assert.are.equal(2, main.settings.data.view)
            assert.are.equal("Sensors", dashboard.menu.title)
            assert.are.same({ "sensor.temp" }, names(dashboard))

            dashboard.menu.onLeftButtonTap()
            UIManager.shown[#UIManager.shown].buttons[3][1].callback() -- Other dashboard…
            local dashboards = UIManager.shown[#UIManager.shown]
            assert.are.equal("✓ Overview", dashboards.buttons[1][1].text)
            dashboards.buttons[2][1].callback()
            assert.are.equal("e-reader", client.dashboard_url_path)
            assert.is_nil(main.settings.data.view)
        end)
    end)

    describe("when a tile is tapped", function()
        local function deskTile(dashboard)
            for _, tile in ipairs(dashboard.menu.tiles) do
                if tile.top_text == "light.desk" then
                    return tile
                end
            end
        end

        it("shows the new states Home Assistant sends back, only for tiles on the dashboard", function()
            local dashboard = open()
            UIManager:advance(0)
            client.service_response = { state("light.desk", "on"), state("light.other", "off") }

            deskTile(dashboard).callback()

            assert.are.same({ domain = "light", service = "toggle", data = { entity_id = "light.desk" } },
                client.service_calls[1])
            assert.are.same({ ["light.desk"] = "on", ["sensor.temp"] = "20" }, tileTexts(dashboard))
        end)

        it("shows an error when Home Assistant can't be reached", function()
            local dashboard = open()
            UIManager:advance(0)
            client.down = true

            deskTile(dashboard).callback()

            assert.truthy(UIManager:popupsMatching("Couldn't run toggle")[1])
            assert.are.equal("off", tileTexts(dashboard)["light.desk"])
        end)

        describe("while Wi-Fi is coming back after waking", function()
            local function wakeWithoutWifi()
                local dashboard = open()
                UIManager:advance(0)
                dashboard:onSuspend()
                fakes.NetworkMgr.connected = false
                fakes.NetworkMgr.pending_connectivity_check = true -- KOReader restoring Wi-Fi
                dashboard:onResume()
                return dashboard
            end

            it("waits for the network instead of failing, then runs the action", function()
                local dashboard = wakeWithoutWifi()

                deskTile(dashboard).callback()
                assert.are.equal(0, #client.service_calls)
                assert.truthy(UIManager:popupsMatching("Waiting for network")[1]) -- the tap shows
                assert.is_nil(fakes.NetworkMgr.when_connected) -- no "turn on Wi-Fi?" prompt

                client.service_response = { state("light.desk", "on") }
                fakes.NetworkMgr.connected = true
                dashboard:onNetworkConnected()
                assert.are.equal(1, #client.service_calls)
                assert.are.equal("on", tileTexts(dashboard)["light.desk"])
                assert.is_nil(UIManager:popupsMatching("Waiting for network")[1])
            end)

            it("drops the action when Wi-Fi takes too long, or the device sleeps again", function()
                local dashboard = wakeWithoutWifi()
                deskTile(dashboard).callback()
                UIManager:advance(dashboard.pending_action_timeout)
                fakes.NetworkMgr.connected = true
                dashboard:onNetworkConnected()
                assert.are.equal(0, #client.service_calls)

                fakes.NetworkMgr.connected = false
                dashboard:onSuspend()
                dashboard:onResume()
                deskTile(dashboard).callback()
                dashboard:onSuspend()
                fakes.NetworkMgr.connected = true
                dashboard:onResume()
                dashboard:onNetworkConnected()
                assert.are.equal(0, #client.service_calls)
            end)
        end)

        it("with Wi-Fi off, lets KOReader connect first and runs the action after", function()
            local dashboard = open()
            UIManager:advance(0)
            fakes.NetworkMgr.connected = false
            fakes.NetworkMgr.pending_connectivity_check = false

            deskTile(dashboard).callback()
            assert.are.equal(0, #client.service_calls)

            fakes.NetworkMgr.connected = true
            fakes.NetworkMgr.when_connected()
            assert.are.equal(1, #client.service_calls)
        end)
    end)
end)
