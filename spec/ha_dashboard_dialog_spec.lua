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
    -- Sensor history for graphs: two points per entity over the period asked for.
    client.history_requests = 0
    function client:getHistory(ids, t0, t1)
        self.history_requests = self.history_requests + 1
        if self.down then return nil, self.error end
        local result = {}
        for _, id in ipairs(ids) do result[id] = { { t = t0, v = 18 }, { t = t1 - 60, v = 19 } } end
        return result
    end
    -- Long-term statistics: hourly values over the period asked for.
    function client:getStatistics(ids, t0, _t1, period, stat)
        self.statistics_asked = { period = period, stat = stat, days = (os.time() - t0) / 86400 }
        if self.down then return nil, self.error end
        local result = {}
        for _, id in ipairs(ids) do result[id] = { { t = t0, v = 15 }, { t = t0 + 3600, v = 16 } } end
        return result
    end
    -- How Home Assistant shows states: none unless a test sets `translations` or `entity_display`.
    client.translation_requests = 0
    function client:getTranslations()
        self.translation_requests = self.translation_requests + 1
        if self.down or not self.translations then return nil, "no translations" end
        return self.translations
    end
    function client:getEntityDisplay()
        if self.down or not self.entity_display then return nil, "no registry" end
        return self.entity_display
    end
    -- The user's language and region settings: never changed unless a test sets `locale`.
    function client:getLocalePreferences()
        if self.down then return nil, "down" end
        return self.locale or {}
    end
    function client:getTemperatureUnit()
        if self.down then return nil, "down" end
        return self.temperature_unit or "°C"
    end
    function client:getCurrentUserId()
        return self.user_id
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
    -- A calendar with, today, an event at 10:00 and one lasting the whole day.
    client.calendar_requests = {}
    function client:getCalendarEvents(entity_id, t0, t1)
        table.insert(self.calendar_requests, { entity_id = entity_id, t0 = t0, t1 = t1 })
        if self.down then return nil, self.error end
        local today = os.date("*t")
        local at = os.time { year = today.year, month = today.month, day = today.day, hour = 10 }
        return {
            { summary = "Dentist", location = "Main Street",
              start = { dateTime = os.date("!%Y-%m-%dT%H:%M:%S+00:00", at) },
              ["end"] = { dateTime = os.date("!%Y-%m-%dT%H:%M:%S+00:00", at + 1800) } },
            { summary = "Bins", start = { date = os.date("%Y-%m-%d", at) },
              ["end"] = { date = os.date("%Y-%m-%d", at + 86400) } },
        }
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
        states = require("ha_states"):new { client = client, cache_dir = cache_dir, koreader_language = "C" },
        history = require("ha_history"):new { client = client, cache_dir = cache_dir },
        calendars = require("ha_calendar"):new { client = client, cache_dir = cache_dir },
        settings = { data = {} },
        -- As the plugin's own (main.lua), minus writing the settings file.
        saveHiddenCalendars = function(self, hidden)
            self.settings.data.hidden_calendars = hidden
        end,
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

        describe("of headings", function()
            local function heading(dashboard)
                for _, item in ipairs(dashboard.menu.tiles) do
                    if item.heading then return item end
                end
            end

            it("shows a heading's icon that's on the device", function()
                table.insert(client.dashboard.views[1].cards, 1, { type = "heading", heading = "Lights", icon = "mdi:robot" })
                local dashboard = open()
                UIManager:advance(0)
                assert.are.equal("Lights", heading(dashboard).heading)
                assert.are.equal("mdi:robot", heading(dashboard).icon)
            end)

            it("shows the heading without its icon until it's fetched, not with a stand-in", function()
                table.insert(client.dashboard.views[1].cards, 1, { type = "heading", heading = "Lights", icon = "mdi:sofa" })
                local dashboard = open()
                UIManager:advance(0)
                assert.is_nil(heading(dashboard).icon)

                UIManager:advance(1)
                assert.are.equal("mdi:sofa", heading(dashboard).icon)
            end)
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
            assert.are.equal("Unavailable", tileTexts(dashboard)["light.gone"])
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
            table.insert(client.dashboard.views[1].cards, { type = "map", entities = { "sensor.temp" } })
            local dashboard = open()
            UIManager:advance(0)
            assert.truthy(UIManager:popupsMatching("can't show: 1")[1])
            UIManager:advance(5) -- the note times out (in KOReader)
            UIManager.shown = {}
            dashboard:refresh()
            assert.is_nil(UIManager:popupsMatching("can't show")[1])
        end)

        --- The more-info window on screen, if any.
        local function moreInfo()
            for _, widget in ipairs(UIManager.shown) do
                if widget.spec then return widget end
            end
        end

        it("shows more info on a long press, and on a tap on a tile card (its icon toggles)", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard.menu.tiles[2].hold_callback()
            assert.are.equal("20", moreInfo().spec.state)
            moreInfo().on_close()
            UIManager.shown = {}

            dashboard.menu.tiles[1].callback()
            assert.are.equal("off", moreInfo().spec.state)
            assert.is_false(moreInfo().spec.toggle.on)
            assert.are.equal(0, #client.service_calls)
            dashboard.menu.tiles[1].icon_callback()
            assert.are.same({ domain = "light", service = "toggle", data = { entity_id = "light.desk" } },
                client.service_calls[1])
        end)

        it("lets a light's effect be chosen from a list, the current one checked", function()
            local dashboard = open()
            UIManager:advance(0)
            local entity = dashboard.shown_states["light.desk"]
            entity.attributes.supported_features = 4
            entity.attributes.effect_list = { "off", "colorloop" }
            entity.attributes.effect = "off"
            dashboard.menu.tiles[1].callback()
            local button = moreInfo().spec.buttons[1]
            assert.is_nil(button.selected)
            button.callback()
            local list = UIManager.shown[#UIManager.shown]
            assert.are.equal("✓ off", list.buttons[1][1].text)
            assert.are.equal("colorloop", list.buttons[2][1].text)
            list.buttons[2][1].callback()
            assert.are.same({ domain = "light", service = "turn_on", data = { entity_id = "light.desk", effect = "colorloop" } },
                client.service_calls[1])
        end)

        it("shows the new state in the more-info window", function()
            local dashboard = open()
            UIManager:advance(0)
            dashboard.menu.tiles[1].callback()
            client.service_response = { state("light.desk", "on") }
            moreInfo().spec.toggle.on_callback()
            assert.are.same({ domain = "light", service = "turn_on", data = { entity_id = "light.desk" } },
                client.service_calls[1])
            assert.are.equal("on", moreInfo().spec.state)
            assert.is_true(moreInfo().spec.toggle.on)
        end)

        it("asks first when the card's action wants a confirmation", function()
            client.dashboard.views[1].cards[1].icon_tap_action = { action = "toggle", confirmation = { text = "Sure?" } }
            local dashboard = open()
            UIManager:advance(0)
            dashboard.menu.tiles[1].icon_callback()
            assert.are.equal(0, #client.service_calls)

            UIManager:popupsMatching("Sure?")[1].ok_callback()
            assert.are.equal(1, #client.service_calls)
        end)

        it("leaves out a hidden name and icon, but keeps the name for a confirmation", function()
            client.dashboard.views[1].cards = {
                { type = "button", entity = "light.desk", show_name = false,
                  tap_action = { action = "toggle", confirmation = true } },
                { type = "button", entity = "sensor.temp", show_icon = false, show_state = true },
            }
            local dashboard = open()
            UIManager:advance(0)
            local icon_only, text_only = dashboard.menu.tiles[1], dashboard.menu.tiles[2]
            assert.is_false(icon_only.show_name)
            assert.truthy(icon_only.icon)
            assert.is_nil(icon_only.bottom_text)
            assert.is_nil(text_only.icon)
            assert.are.equal("20", text_only.bottom_text)

            icon_only.callback()
            assert.truthy(UIManager:popupsMatching("light.desk")[1]) -- "Run the action of light.desk?"
        end)

        it("hides a card while its visibility conditions don't hold, and shows it when they do", function()
            client.states["person.alex"] = state("person.alex", "away")
            client.dashboard.views[1].cards[1].visibility = {
                { condition = "state", entity = "person.alex", state = "home" } }
            local dashboard = open()
            UIManager:advance(0)
            assert.is_nil(tileTexts(dashboard)["light.desk"])

            client.states["person.alex"] = state("person.alex", "home")
            UIManager:advance(POLL)
            assert.are.equal("off", tileTexts(dashboard)["light.desk"])
        end)

        it("shows a card for some users only to them", function()
            client.user_id = "someone-else"
            client.dashboard.views[1].cards[1].visibility = { { condition = "user", users = { "me" } } }
            local dashboard = open()
            UIManager:advance(0)
            assert.is_nil(tileTexts(dashboard)["light.desk"])
            assert.are.equal("someone-else", main.user_id)
        end)

        it("shows states as Home Assistant does, asking for its translations once", function()
            client.translations = { ["component.light.entity_component._.state.off"] = "Off" }
            client.entity_display = { { ei = "sensor.temp", pl = "demo", dp = 1 } }
            client.states["sensor.temp"].attributes.unit_of_measurement = "°C"
            local dashboard = open()
            UIManager:advance(0)
            assert.are.same({ ["light.desk"] = "Off", ["sensor.temp"] = "20.0 °C" }, tileTexts(dashboard))

            dashboard:refresh()
            assert.are.equal(1, client.translation_requests)
        end)

        it("puts a vacuum's command buttons under its tile, and runs them", function()
            client.states["vacuum.robot"] = { entity_id = "vacuum.robot", state = "docked",
                attributes = { friendly_name = "Robot", supported_features = 8192 + 4 + 8 + 16 + 4096 } }
            client.dashboard.views[1].cards = { { type = "tile", entity = "vacuum.robot",
                features = { { type = "vacuum-commands" } } } }
            local dashboard = open()
            UIManager:advance(0)
            local buttons = dashboard.menu.tiles[1].feature_buttons
            assert.are.equal(3, #buttons)
            assert.is_false(buttons[2].enabled) -- stop, while docked

            buttons[1].callback()
            assert.are.same({ domain = "vacuum", service = "start", data = { entity_id = "vacuum.robot" } },
                client.service_calls[1])
        end)

        it("puts a light's brightness bar under its tile, which sets the brightness", function()
            client.states["light.lamp"] = { entity_id = "light.lamp", state = "on",
                attributes = { brightness = 128, supported_color_modes = { "brightness" } } }
            client.dashboard.views[1].cards = { { type = "light", entity = "light.lamp" } }
            local dashboard = open()
            UIManager:advance(0)
            local bar = dashboard.menu.tiles[1].level_bar
            assert.are.equal(5, bar.position)
            assert.is_true(bar.enabled)

            bar.callback(8)
            assert.are.same({ domain = "light", service = "turn_on", data = { entity_id = "light.lamp", brightness_pct = 80 } },
                client.service_calls[1])
        end)

        it("shows a switch for an entities row that turns on and off, which toggles it", function()
            client.states["switch.tree"] = { entity_id = "switch.tree", state = "off", attributes = {} }
            client.states["light.gone"] = { entity_id = "light.gone", state = "unavailable", attributes = {} }
            client.dashboard.views[1].cards = { { type = "entities", entities = { "switch.tree", "light.gone" },
                tap_action = { action = "none" } } }
            local dashboard = open()
            UIManager:advance(0)
            local tree, gone = dashboard.menu.tiles[1], dashboard.menu.tiles[2]
            assert.is_false(tree.switch)
            assert.is_true(tree.switch_enabled)
            assert.is_nil(tree.bottom_text)
            assert.is_false(gone.switch_enabled)

            tree.switch_callback()
            assert.are.same({ domain = "switch", service = "toggle", data = { entity_id = "switch.tree" } },
                client.service_calls[1])
        end)

        describe("a calendar card", function()
            local function calendar()
                client.dashboard.views[1].cards = { { type = "calendar", title = "Family",
                    entities = { "calendar.family" } } }
                local dashboard = open()
                UIManager:advance(0)
                return dashboard, dashboard.menu.tiles[1]
            end

            local function todayIn(month)
                for i, day in ipairs(month.days) do
                    if day.today then return i, day end
                end
            end

            it("shows this month with each day's events, today's marked", function()
                client.locale = { language = "nl" } -- a 24-hour clock
                local _, tile = calendar()
                assert.are.equal("Family", tile.top_text)
                local month = tile.calendar
                assert.are.equal(42, #month.days)
                assert.truthy(month.month_label:find(tostring(os.date("*t").year), 1, true))
                assert.is_nil(month.on_today) -- this month shows already
                local _, today = todayIn(month)
                assert.are.same({ { text = "Bins", all_day = true }, { text = "10:00 Dentist", all_day = false } },
                    today.events)
                assert.are.equal(1, #client.calendar_requests)
            end)

            it("pages to the next month and back to today's, asking for its events", function()
                local dashboard, tile = calendar()
                tile.calendar.on_next()
                UIManager:advance(0)
                local next_month = dashboard.menu.tiles[1].calendar
                assert.is_nil(todayIn(next_month))
                assert.truthy(next_month.on_today)
                assert.are.equal(2, #client.calendar_requests)
                assert.is_true(client.calendar_requests[2].t0 > client.calendar_requests[1].t0)

                next_month.on_today()
                UIManager:advance(0)
                assert.truthy(todayIn(dashboard.menu.tiles[1].calendar))
                assert.are.equal(2, #client.calendar_requests) -- known already
            end)

            it("starts the week and shows times as the user chose in Home Assistant", function()
                client.locale = { language = "nl", first_weekday = "sunday", time_format = "12" }
                local _, tile = calendar()
                local month = tile.calendar
                assert.are.equal("Sun", month.weekdays[1])
                local _, today = todayIn(month)
                assert.are.equal("10:00 AM Dentist", today.events[2].text)

                client.locale = { language = "nl", first_weekday = "language", time_format = "language" }
                main.states.locale_fetched = nil
                main.states:prepare({})
                month = HADashboardDialog._calendarTile(main.dashboard_dialog, main.dashboard_dialog.definition.tiles[1])
                    .calendar
                assert.are.equal("Mon", month.weekdays[1])
            end)

            it("shows Home Assistant's Calendar page as a month of all calendars", function()
                client.states["calendar.family"] = state("calendar.family", "off")
                client.states["calendar.bins"] = state("calendar.bins", "off")
                main.settings.data.dashboard = "calendar"
                local dashboard = open()
                UIManager:advance(0)
                assert.are.equal("Calendar", dashboard.menu.title)
                assert.are.equal(0, client.dashboard_loads) -- not a dashboard with cards
                local month = dashboard.menu.tiles[1].calendar
                assert.truthy(month)
                local asked = {}
                for _, request in ipairs(client.calendar_requests) do asked[request.entity_id] = true end
                assert.are.same({ ["calendar.family"] = true, ["calendar.bins"] = true }, asked)
                local _, today = todayIn(month)
                assert.are.equal(4, #today.events) -- two of each calendar
            end)

            it("lets the Calendar page's picker show and hide calendars, and keeps the choice", function()
                client.states["calendar.family"] = state("calendar.family", "off")
                client.states["calendar.family"].attributes.friendly_name = "Family"
                client.states["calendar.bins"] = state("calendar.bins", "off")
                client.states["calendar.bins"].attributes.friendly_name = "Bins"
                main.settings.data.dashboard = "calendar"
                local dashboard = open()
                UIManager:advance(0)
                local month = dashboard.menu.tiles[1].calendar
                assert.are.equal("Calendars", month.pick_label)

                month.on_pick()
                local picker = UIManager.shown[#UIManager.shown]
                assert.are.equal("Calendars", picker.title)
                assert.are.same({ "✓ Bins", "✓ Family" }, { picker.buttons[1][1].text, picker.buttons[2][1].text })
                picker.buttons[1][1].callback() -- hide the bins
                UIManager:advance(0)
                assert.are.same({ ["calendar.bins"] = true }, main.settings.data.hidden_calendars)
                local _, today = todayIn(dashboard.menu.tiles[1].calendar)
                assert.are.equal(2, #today.events) -- only the family's
                picker = UIManager.shown[#UIManager.shown] -- shown again, for the next choice
                assert.are.same({ "Bins", "✓ Family" }, { picker.buttons[1][1].text, picker.buttons[2][1].text })

                picker.buttons[1][1].callback() -- and back
                UIManager:advance(0)
                assert.are.same({}, main.settings.data.hidden_calendars)
            end)

            it("has no picker on a calendar card, which shows the card's calendars", function()
                local _, tile = calendar()
                assert.is_nil(tile.calendar.on_pick)
            end)

            it("shows a tapped day's events in full", function()
                local _, tile = calendar()
                tile.calendar.on_day((todayIn(tile.calendar)))
                assert.are.equal(1, #UIManager:popupsMatching("Dentist"))
                assert.are.equal(1, #UIManager:popupsMatching("Main Street"))
                assert.are.equal(1, #UIManager:popupsMatching("All day"))
            end)
        end)

        it("draws a sensor's graph from its history up to its current state", function()
            client.states["sensor.temp"].attributes.unit_of_measurement = "°C"
            client.dashboard.views[1].cards = { { type = "sensor", entity = "sensor.temp", graph = "line" } }
            local dashboard = open()
            UIManager:advance(0)
            local tile = dashboard.menu.tiles[1]
            -- Laid out as Home Assistant's sensor card: the value large, its unit small.
            assert.is_true(tile.large_value)
            assert.are.same({ "20", "°C" }, { tile.bottom_text, tile.unit })
            local graph = tile.graph
            assert.are.equal("°C", graph.unit)
            local points = graph.series[1].points
            assert.are.same({ 18, 19, 20 }, { points[1].v, points[2].v, points[3].v }) -- the last one: now
            assert.are.equal(24 * 3600, graph.t1 - graph.t0)
        end)

        it("asks for history at most every few minutes, and redraws when it comes in", function()
            client.states["sensor.temp"].attributes.unit_of_measurement = "°C"
            client.dashboard.views[1].cards = { { type = "sensor", entity = "sensor.temp", graph = "line" } }
            local clock = 1796034031
            main.history.clock = function() return clock end
            local dashboard = open()
            UIManager:advance(0)
            local draws = dashboard.menu.draws
            UIManager:advance(POLL)
            assert.are.equal(1, client.history_requests)
            assert.are.equal(draws, dashboard.menu.draws) -- nothing new to draw

            clock = clock + 300
            UIManager:advance(POLL)
            assert.are.equal(2, client.history_requests)
            assert.are.equal(draws + 1, dashboard.menu.draws)
        end)

        it("makes a graph tile of a statistics graph card, from Home Assistant's statistics", function()
            client.states["sensor.temp"].attributes.unit_of_measurement = "°C"
            client.dashboard.views[1].cards = { { type = "statistics-graph", title = "Week", days_to_show = 7,
                period = "hour", stat_types = { "mean" }, entities = { "sensor.temp" } } }
            local dashboard = open()
            UIManager:advance(0)
            local item = dashboard.menu.tiles[1]
            assert.are.equal("Week", item.top_text)
            -- The statistics only, without the current state added.
            local points = item.graph_card.series[1].points
            assert.are.same({ 15, 16 }, { points[1].v, points[2].v })
            assert.are.equal(2, #points)
            assert.are.equal("hour", client.statistics_asked.period)
            assert.are.equal("mean", client.statistics_asked.stat)
        end)

        it("makes a graph tile of the numeric entities of a history graph card, with one unit", function()
            client.states["sensor.temp"].attributes.unit_of_measurement = "°C"
            client.states["sensor.humidity"] = { entity_id = "sensor.humidity", state = "48",
                attributes = { unit_of_measurement = "%" } }
            client.dashboard.views[1].cards = { { type = "history-graph", title = "Climate",
                entities = { "light.desk", "sensor.temp", "sensor.humidity" } } }
            local dashboard = open()
            UIManager:advance(0)
            local item = dashboard.menu.tiles[1]
            assert.are.equal("Climate", item.top_text)
            assert.are.equal(1, #item.graph_card.series) -- the light isn't a number; % is another unit
            assert.are.equal("sensor.temp", item.graph_card.series[1].name)
        end)

        it("shows the attribute an entity card asks for", function()
            client.states["sensor.temp"].attributes.battery = 80
            client.dashboard.views[1].cards[2].attribute = "battery"
            client.dashboard.views[1].cards[2].unit = "%"
            local dashboard = open()
            UIManager:advance(0)
            assert.are.equal("80%", tileTexts(dashboard)["sensor.temp"])
        end)

        it("shows a button without an entity by name only, and runs its action", function()
            table.insert(client.dashboard.views[1].cards, { type = "button", name = "Good night",
                tap_action = { action = "perform-action", perform_action = "script.turn_on",
                    target = { entity_id = "script.good_night" } } })
            local dashboard = open()
            UIManager:advance(0)
            local button = dashboard.menu.tiles[3]
            assert.are.equal("Good night", button.top_text)
            assert.is_nil(button.bottom_text)
            assert.is_nil(button.hold_callback) -- no entity to show details of

            button.callback()
            assert.are.same({ domain = "script", service = "turn_on", data = { entity_id = "script.good_night" } },
                client.service_calls[1])
        end)

        it("goes to another view with a navigate button", function()
            table.insert(client.dashboard.views, { title = "Sensors", cards = { { type = "entity", entity = "sensor.temp" } } })
            table.insert(client.dashboard.views[1].cards, { type = "button", name = "More",
                tap_action = { action = "navigate", navigation_path = "/lovelace/1" } })
            local dashboard = open()
            UIManager:advance(0)

            dashboard.menu.tiles[3].callback()
            assert.are.equal("Sensors", dashboard.menu.title)
            assert.are.equal(2, main.settings.data.view) -- the view's own key
            assert.are.equal(0, #client.service_calls)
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
            assert.are.equal("home", main.settings.data.view) -- its first view, by its own key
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

            deskTile(dashboard).icon_callback()

            assert.are.same({ domain = "light", service = "toggle", data = { entity_id = "light.desk" } },
                client.service_calls[1])
            assert.are.same({ ["light.desk"] = "on", ["sensor.temp"] = "20" }, tileTexts(dashboard))
        end)

        it("looks again soon after an action, for what the device reports a moment later", function()
            local dashboard = open()
            UIManager:advance(0)
            local fetches = client.fetches
            client.service_response = {} -- Home Assistant answered before the light changed

            deskTile(dashboard).icon_callback()
            assert.are.same({ ["light.desk"] = "off", ["sensor.temp"] = "20" }, tileTexts(dashboard))

            client.states["light.desk"] = state("light.desk", "on")
            UIManager:advance(2)
            assert.are.equal(fetches + 1, client.fetches)
            assert.are.same({ ["light.desk"] = "on", ["sensor.temp"] = "20" }, tileTexts(dashboard))
            UIManager:advance(4)
            assert.are.equal(fetches + 2, client.fetches)
            -- Then back to polling every 30 seconds, without piling up.
            UIManager:advance(POLL - 1)
            assert.are.equal(fetches + 2, client.fetches)
            UIManager:advance(1)
            assert.are.equal(fetches + 3, client.fetches)
            assert.are.equal(1, UIManager:taskCount())
        end)

        it("shows an error when Home Assistant can't be reached", function()
            local dashboard = open()
            UIManager:advance(0)
            client.down = true

            deskTile(dashboard).icon_callback()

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

                deskTile(dashboard).icon_callback()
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
                deskTile(dashboard).icon_callback()
                UIManager:advance(dashboard.pending_action_timeout)
                fakes.NetworkMgr.connected = true
                dashboard:onNetworkConnected()
                assert.are.equal(0, #client.service_calls)

                fakes.NetworkMgr.connected = false
                dashboard:onSuspend()
                dashboard:onResume()
                deskTile(dashboard).icon_callback()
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

            deskTile(dashboard).icon_callback()
            assert.are.equal(0, #client.service_calls)

            fakes.NetworkMgr.connected = true
            fakes.NetworkMgr.when_connected()
            assert.are.equal(1, #client.service_calls)
        end)
    end)
end)
