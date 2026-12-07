-- History for the graphs: thinning, the value range, and asking Home Assistant
-- at most every few minutes.

-- KOReader's json and logger; dkjson (installed with busted) has the same encode/decode.
package.loaded["json"] = package.loaded["json"] or require("dkjson")
package.loaded["logger"] = package.loaded["logger"] or { warn = function() end, dbg = function() end }

local HAHistory = require("ha_history")

describe("HAHistory.thin", function()
    it("averages points over equal stretches of time", function()
        local points = {}
        for t = 0, 99 do points[#points + 1] = { t = t, v = t % 2 } end
        local thinned = HAHistory.thin(points, 0, 100, 10)
        assert.are.equal(10, #thinned)
        assert.are.same({ t = 5, v = 0.5 }, thinned[1])
    end)

    it("counts a point from before the period for the first stretch, and leaves few points alone", function()
        local thinned = HAHistory.thin({ { t = -50, v = 4 }, { t = 1, v = 2 }, { t = 99, v = 1 } }, 0, 100, 2)
        assert.are.same({ { t = 25, v = 3 }, { t = 75, v = 1 } }, thinned)
        local few = { { t = 1, v = 1 } }
        assert.are.equal(few, HAHistory.thin(few, 0, 100, 10))
    end)
end)

describe("HAHistory.range", function()
    it("gives the lowest and highest value of all series", function()
        assert.are.same({ -2, 7 }, { HAHistory.range({
            { points = { { t = 1, v = 3 }, { t = 2, v = 7 } } }, { points = { { t = 1, v = -2 } } } }) })
    end)

    it("makes room around a flat line, and has nothing without points", function()
        assert.are.same({ 18, 22 }, { HAHistory.range({ { points = { { t = 1, v = 20 }, { t = 2, v = 20 } } } }) })
        assert.is_nil(HAHistory.range({ { points = {} } }))
    end)
end)

describe("HAHistory.steps", function()
    it("holds each value until the next, without averaging, up to the end", function()
        local values = HAHistory.steps({ { t = 20, v = 1 }, { t = 50, v = 5 }, { t = 51, v = 2 } }, 0, 100, 101)
        assert.is_nil(values[1])   -- before the first point
        assert.is_nil(values[20])  -- t = 19
        assert.are.equal(1, values[21]) -- t = 20
        assert.are.equal(1, values[50]) -- t = 49
        assert.are.equal(5, values[51]) -- t = 50: the peak, not averaged away
        assert.are.equal(2, values[52])
        assert.are.equal(2, values[101]) -- held to the end
    end)

    it("draws nothing without points", function()
        assert.are.same({}, HAHistory.steps({}, 0, 100, 101))
    end)
end)

describe("HAHistory.smooth", function()
    it("averages a jagged series into a curve that stays between its averages", function()
        local points = {}
        for t = 0, 99 do points[#points + 1] = { t = t, v = (t % 2) * 10 } end -- 0, 10, 0, 10, ...
        local values = HAHistory.smooth(points, 0, 99, 100, 10)
        assert.are.equal(100, #values)
        for _, v in ipairs(values) do
            assert.is_true(math.abs(v - 5) < 0.5)
        end
    end)

    it("curves through a rise without overshooting, and follows the points' ends", function()
        local values = HAHistory.smooth({ { t = 0, v = 0 }, { t = 50, v = 0 }, { t = 60, v = 10 }, { t = 100, v = 10 } },
            0, 100, 101, 101)
        assert.are.equal(0, values[1])
        assert.are.equal(10, values[101])
        for column = 2, 101 do
            assert.is_true(values[column] >= values[column - 1] - 1e-9 and values[column] <= 10 + 1e-9)
        end
        assert.is_true(values[56] > 0 and values[56] < 10)
    end)

    it("leaves out the columns before a series starts", function()
        local values = HAHistory.smooth({ { t = 50, v = 1 }, { t = 100, v = 3 } }, 0, 100, 101, 101)
        assert.is_nil(values[50])
        assert.are.equal(1, values[51])
        assert.are.equal(3, values[101])
        assert.are.same({}, HAHistory.smooth({}, 0, 100, 101))
    end)
end)

describe("HAHistory.timeTicks", function()
    local function at(day, hour, min)
        return os.time({ year = 2026, month = 12, day = day, hour = hour, min = min or 0, sec = 0 })
    end

    it("labels round hours, as many as fit, and a midnight with its date", function()
        local ticks = HAHistory.timeTicks(at(1, 10, 17), at(2, 10, 17), 5)
        local labels = {}
        for _, tick in ipairs(ticks) do labels[#labels + 1] = tick.label end
        assert.are.same({ "12:00", "18:00", "Dec 2", "06:00" }, labels)
        assert.are.equal(at(1, 12), ticks[1].t)
    end)

    it("puts the day first in other languages than English", function()
        local ticks = HAHistory.timeTicks(at(1, 10), at(2, 10), 5, "nl")
        assert.are.equal("2 Dec", ticks[3].label)
    end)

    it("labels days over a week, and quarter hours over an hour", function()
        local ticks = HAHistory.timeTicks(at(1, 10), at(8, 10), 8)
        assert.are.equal(7, #ticks)
        assert.are.equal("Dec 2", ticks[1].label)
        ticks = HAHistory.timeTicks(at(1, 10, 5), at(1, 11, 5), 4)
        assert.are.same({ "10:15", "10:30", "10:45", "11:00" },
            { ticks[1].label, ticks[2].label, ticks[3].label, ticks[4].label })
    end)
end)

describe("HAHistory.valueTicks", function()
    it("gives round values around the lowest and highest, as many as fit", function()
        assert.are.same({ { 5, 10, 15, 20, 25 }, 5 }, { HAHistory.valueTicks(5.3, 23.8, 5) })
        assert.are.same({ { 0, 10, 20, 30 }, 10 }, { HAHistory.valueTicks(5.3, 23.8, 3) })
        local ticks, step = HAHistory.valueTicks(0.12, 0.47, 4)
        assert.are.equal(0.1, step)
        assert.are.equal(5, #ticks)
    end)
end)

describe("HAHistory:prepare", function()
    local history, client, now, cache_dir

    before_each(function()
        cache_dir = os.tmpname()
        os.remove(cache_dir)
        now = 1796034031
        client = { requests = {} }
        function client:getHistory(ids, t0, t1)
            table.insert(self.requests, { ids = ids, t0 = t0, t1 = t1 })
            if self.down then return nil, "down" end
            local result = {}
            for _, id in ipairs(ids) do result[id] = { { t = t0, v = 1 }, { t = t1, v = 2 } } end
            return result
        end
        function client:getStatistics(ids, t0, t1, period, stat)
            table.insert(self.requests, { ids = ids, t0 = t0, t1 = t1, period = period, stat = stat })
            local result = {}
            for _, id in ipairs(ids) do result[id] = { { t = t0, v = 5 } } end
            return result
        end
        history = HAHistory:new { client = client, cache_dir = cache_dir, clock = function() return now end }
    end)

    after_each(function()
        os.execute("rm -rf '" .. cache_dir .. "'")
    end)

    it("asks once per period for all its entities, and keeps the points", function()
        assert.is_true(history:prepare({ { entity_id = "sensor.a", hours = 24 }, { entity_id = "sensor.b", hours = 24 },
            { entity_id = "sensor.c", hours = 1 } }))
        assert.are.equal(2, #client.requests)
        assert.are.same({ { t = now - 24 * 3600, v = 1 }, { t = now, v = 2 } }, history:series("sensor.a", { hours = 24 }))
        assert.is_nil(history:series("sensor.a", { hours = 1 }))
    end)

    it("asks again only after a few minutes, or for an entity it hasn't asked for", function()
        local requests = { { entity_id = "sensor.a", hours = 24 } }
        history:prepare(requests)
        now = now + HAHistory.REFRESH_SECONDS - 1
        assert.is_false(history:prepare(requests))
        assert.is_true(history:prepare({ { entity_id = "sensor.a", hours = 24 }, { entity_id = "sensor.b", hours = 24 } }))
        now = now + HAHistory.REFRESH_SECONDS
        assert.is_true(history:prepare(requests))
        assert.are.equal(3, #client.requests)
    end)

    it("asks for statistics apart from history, and again only after an hour", function()
        local week = { days = 7, period = "hour", stat = "mean" }
        local requests = { { entity_id = "sensor.a", statistics = week }, { entity_id = "sensor.b", statistics = week },
            { entity_id = "sensor.a", hours = 24 } }
        history:prepare(requests)
        assert.are.equal(2, #client.requests) -- the statistics of both, and the history
        assert.are.same({ { t = now - 7 * 86400, v = 5 } }, history:series("sensor.b", { statistics = week }))

        now = now + HAHistory.REFRESH_SECONDS
        history:prepare(requests)
        assert.are.equal(3, #client.requests) -- only the history again
        now = now + HAHistory.STATISTICS_REFRESH_SECONDS
        history:prepare(requests)
        assert.are.equal(5, #client.requests)
    end)

    it("keeps the history for when Home Assistant can't be reached", function()
        history:prepare({ { entity_id = "sensor.a", hours = 24 } })
        client.down = true
        local offline = HAHistory:new { client = client, cache_dir = cache_dir, clock = function() return now end }
        assert.is_false(offline:prepare({ { entity_id = "sensor.a", hours = 24 } }))
        assert.are.equal(2, #offline:series("sensor.a", { hours = 24 }))
    end)
end)

describe("HAHistory.sensorScale", function()
    it("adds a tenth of the range above and below, and shades down to the bottom", function()
        assert.are.same({ 19, 31, 19 }, { HAHistory.sensorScale({ 20, nil, 30 }) })
    end)

    it("shows at least the card's limits", function()
        assert.are.same({ -10, 110, 0 }, { HAHistory.sensorScale({ 20, 30 }, { min = 0, max = 100 }) })
    end)

    it("shades to zero with negative values, and to the top when all are", function()
        assert.are.same({ -6, 6, 0 }, { HAHistory.sensorScale({ -5, 5 }) })
        local low, high, axis = HAHistory.sensorScale({ -12, -2 })
        assert.are.same({ -13, -1, -1 }, { low, high, axis })
    end)

    it("makes room around a flat line", function()
        assert.are.same({ 19.8, 20.2, 19.8 }, { HAHistory.sensorScale({ 20, 20 }) })
    end)
end)
