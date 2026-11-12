-- Tile icons: what's available, the fallback order, and fetching from Home Assistant.

local Fakes = require("spec.support.koreader_fakes")

local function tempDir()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p '" .. dir .. "'"))
    return dir
end

local function touch(path)
    os.execute("mkdir -p '" .. path:match("^(.*)/[^/]*$") .. "'")
    assert(io.open(path, "w")):close()
end

local function read(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

--- Home Assistant's frontend icon files: two parts split at "m".
local function fakeHomeAssistant()
    local files = {
        ["/static/mdi/iconMetadata.json"] = {
            version = "7.4.47",
            parts = { { file = "part-a" }, { start = "m", file = "part-m" } },
        },
        ["/static/mdi/part-a.json"] = { lamp = "M1 1H2", fan = "M3 3H4" },
        ["/static/mdi/part-m.json"] = { sofa = "M5 5H6", ["water-boiler"] = "M7 7H8" },
        ["/static/mdi/iconList.json"] = {
            { name = "fan", keywords = { "ventilation" } },
            { name = "lamp", keywords = { "light", "bulb" } },
            { name = "floor-lamp", keywords = { "light" } },
            { name = "sofa", keywords = { "couch", "living room" } },
            { name = "lightbulb", keywords = { "bulb" } },
        },
    }
    local ha = { requests = {}, down = false }
    function ha:getFrontendJson(path)
        table.insert(self.requests, path)
        if self.down then return nil, "Connection failed: timeout" end
        if files[path] then return files[path] end
        return nil, "API not found, check your URL"
    end
    -- Home Assistant's icon rules, from its WebSocket API.
    ha.entity_icons = {
        binary_sensor = { door = { default = "mdi:door-closed", state = { on = "mdi:door-open" } } },
    }
    function ha:getEntityIcons()
        table.insert(self.requests, "entity_icons")
        if self.down then return nil, "connection failed: timeout" end
        return self.entity_icons
    end
    function ha:count(path)
        local n = 0
        for _, p in ipairs(self.requests) do
            if p == path then n = n + 1 end
        end
        return n
    end
    return ha
end

describe("HAIcons", function()
    local HAIcons, ha, cache, shipped, icons

    before_each(function()
        Fakes.install()
        package.loaded["json"] = require("dkjson") -- stands in for KOReader's json module
        package.loaded["ha_icons"] = nil
        HAIcons = require("ha_icons")
        ha = fakeHomeAssistant()
        cache, shipped = tempDir(), tempDir()
        touch(shipped .. "/mdi/lightbulb.svg")
        icons = HAIcons:new { client = ha, cache_dir = cache, shipped_dir = shipped }
    end)

    after_each(function()
        os.execute("rm -rf '" .. cache .. "' '" .. shipped .. "'")
    end)

    describe("resolve", function()
        it("picks the first available icon and lists the better ones to fetch", function()
            local icon, missing = icons:resolve({ "mdi:sofa", nil, "mdi:lightbulb" })
            assert.are.equal("mdi:lightbulb", icon)
            assert.are.same({ "mdi:sofa" }, missing)
        end)

        it("uses KOReader's default when nothing is available", function()
            local icon, missing = icons:resolve({ nil, "mdi:fan" })
            assert.are.equal(HAIcons.DEFAULT_ICON, icon)
            assert.are.same({ "mdi:fan" }, missing)
        end)

        it("treats KOReader's own icons as always available", function()
            assert.are.equal("appbar.settings", (icons:resolve({ "appbar.settings" })))
        end)
    end)

    describe("fetch", function()
        it("finds the right part, saves the icon as an SVG, and the icon is then available", function()
            assert.are.equal(2, icons:fetch({ "mdi:fan", "mdi:water-boiler" }))
            assert.is_true(icons:isAvailable("mdi:fan"))
            assert.matches('viewBox="0 0 24 24"><path d="M3 3H4"/>', read(cache .. "/mdi/fan.svg"), 1, true)
            assert.matches('d="M7 7H8"', read(cache .. "/mdi/water-boiler.svg"), 1, true)
            assert.are.equal(1, ha:count("/static/mdi/part-a.json"))
            assert.are.equal(1, ha:count("/static/mdi/part-m.json"))
        end)

        it("downloads each part once per session", function()
            icons:fetch({ "mdi:fan" })
            icons:fetch({ "mdi:lamp" })
            assert.are.equal(1, ha:count("/static/mdi/part-a.json"))
        end)

        it("doesn't ask again for an icon Home Assistant doesn't have", function()
            assert.are.equal(0, icons:fetch({ "mdi:no-such-icon" }))
            local _, missing = icons:resolve({ "mdi:no-such-icon", "mdi:lightbulb" })
            assert.are.same({}, missing)
        end)

        it("tries again later when Home Assistant can't be reached", function()
            ha.down = true
            assert.are.equal(0, icons:fetch({ "mdi:fan" }))
            local _, missing = icons:resolve({ "mdi:fan" })
            assert.are.same({ "mdi:fan" }, missing)

            ha.down = false
            assert.are.equal(1, icons:fetch({ "mdi:fan" }))
        end)

        it("keeps working offline with the cached metadata", function()
            icons:fetch({ "mdi:fan" })
            ha.down = true
            local offline = HAIcons:new { client = ha, cache_dir = cache, shipped_dir = shipped }
            assert.are.equal("m", offline:metadata().parts[2].start)
            assert.is_true(offline:isAvailable("mdi:fan"))
        end)

        it("leaves shipped icons alone", function()
            assert.are.equal(0, icons:fetch({ "mdi:lightbulb" }))
            assert.are.same({}, ha.requests)
        end)
    end)

    describe("search", function()
        it("finds icons by name first, then by keyword", function()
            assert.are.same({ "mdi:lamp", "mdi:floor-lamp" }, icons:search("lamp"))
            assert.are.same({ "mdi:lightbulb", "mdi:lamp", "mdi:floor-lamp" }, icons:search("light"))
            assert.are.same({ "mdi:sofa" }, icons:search(" Couch "))
        end)

        it("stops at the limit", function()
            assert.are.equal(2, #icons:search("", 2))
        end)

        it("returns nothing (not an error) without Home Assistant or a cached list", function()
            ha.down = true
            assert.is_nil(icons:search("lamp"))
        end)

        it("uses the cached icon list next time", function()
            icons:search("lamp")
            local again = HAIcons:new { client = ha, cache_dir = cache, shipped_dir = shipped }
            again.meta = icons:metadata() -- same version
            again:search("fan")
            assert.are.equal(1, ha:count("/static/mdi/iconList.json"))
        end)
    end)

    describe("icon rules", function()
        local door = { entity_id = "binary_sensor.front", state = "on", attributes = { device_class = "door" } }

        it("asks Home Assistant once and uses the rules for an entity's candidates", function()
            assert.are.equal("mdi:door-open", icons:candidatesFor(door)[2])
            icons:candidatesFor(door)
            assert.are.equal(1, ha:count("entity_icons"))
        end)

        it("uses the rules Home Assistant gave last time while it can't be reached", function()
            icons:entityIcons()
            ha.down = true
            local offline = HAIcons:new { client = ha, cache_dir = cache, shipped_dir = shipped }
            assert.are.equal("mdi:door-open", offline:candidatesFor(door)[2])
        end)

        it("waits a while before asking again after a failure", function()
            ha.down = true
            assert.is_nil(icons:entityIcons())
            icons:entityIcons()
            assert.are.equal(1, ha:count("entity_icons"))
        end)
    end)

    it("lists shipped and fetched icons together", function()
        icons:fetch({ "mdi:sofa" })
        assert.are.same({ "mdi:lightbulb", "mdi:sofa" }, icons:availableIcons())
    end)
end)
