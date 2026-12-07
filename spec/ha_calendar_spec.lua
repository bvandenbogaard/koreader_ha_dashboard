-- Calendar cards: the month's grid, events as Home Assistant sends them, each
-- day's events, and asking Home Assistant at most every 15 minutes.

-- KOReader's json and logger; dkjson (installed with busted) has the same encode/decode.
package.loaded["json"] = package.loaded["json"] or require("dkjson")
package.loaded["logger"] = package.loaded["logger"] or { warn = function() end, dbg = function() end }

local HACalendar = require("ha_calendar")

local function midnight(y, m, d)
    return os.time { year = y, month = m, day = d, hour = 0 }
end

describe("HACalendar.addMonths", function()
    it("goes back and forth over the turn of the year", function()
        assert.are.same({ 2027, 1 }, { HACalendar.addMonths(2026, 12, 1) })
        assert.are.same({ 2025, 12 }, { HACalendar.addMonths(2026, 1, -1) })
        assert.are.same({ 2026, 12 }, { HACalendar.addMonths(2026, 12, 0) })
    end)
end)

describe("HACalendar.grid", function()
    it("has six weeks from the week's first day on or before the 1st", function()
        -- December 2026 starts on a Tuesday.
        local monday = HACalendar.grid(2026, 12, 2)
        assert.are.equal(42, #monday)
        assert.are.same({ 2026, 11, 30, 2 }, { monday[1].year, monday[1].month, monday[1].day, monday[1].wday })
        assert.are.same({ 2027, 1, 10 }, { monday[42].year, monday[42].month, monday[42].day })
        local sunday = HACalendar.grid(2026, 12, 1)
        assert.are.same({ 11, 29, 1 }, { sunday[1].month, sunday[1].day, sunday[1].wday })
        -- Each day from its midnight to the next.
        assert.are.equal(midnight(2026, 12, 1), monday[2].t0)
        assert.are.equal(midnight(2026, 12, 2), monday[2].t1)
    end)

    it("starts on the 1st itself when it's the week's first day", function()
        -- February 2027 starts on a Monday.
        local days = HACalendar.grid(2027, 2, 2)
        assert.are.same({ 2, 1 }, { days[1].month, days[1].day })
    end)
end)

describe("HACalendar.parseEvent", function()
    it("reads a timed event's moments and a whole day's dates", function()
        local timed = HACalendar.parseEvent({ summary = "Dentist", location = "Main Street",
            start = { dateTime = "2026-12-10T10:15:00+00:00" }, ["end"] = { dateTime = "2026-12-10T11:00:00+00:00" } },
            "calendar.family")
        assert.are.equal("Dentist", timed.summary)
        assert.are.equal("Main Street", timed.location)
        assert.are.equal("calendar.family", timed.entity_id)
        assert.is_false(timed.all_day)
        assert.are.equal(45 * 60, timed.t1 - timed.t0)

        local holiday = HACalendar.parseEvent({ summary = "Holiday",
            start = { date = "2026-12-22" }, ["end"] = { date = "2026-12-27" } })
        assert.is_true(holiday.all_day)
        assert.are.equal(midnight(2026, 12, 22), holiday.t0)
        assert.are.equal(midnight(2026, 12, 27), holiday.t1)
    end)

    it("makes do without an end or a summary, and skips an event without a start", function()
        local day = HACalendar.parseEvent({ start = { date = "2026-12-14" } })
        assert.are.equal("", day.summary)
        assert.are.equal(midnight(2026, 12, 14), day.t0)
        assert.are.equal(86400, day.t1 - day.t0)
        assert.is_nil(HACalendar.parseEvent({ summary = "No start" }))
        assert.is_nil(HACalendar.parseEvent("not an event"))
    end)
end)

describe("HACalendar.byDay", function()
    it("puts an event on each day it's on, whole days first, then by start", function()
        local days = HACalendar.grid(2026, 12, 2) -- days[2] is December 1
        local at = function(d, h) return midnight(2026, 12, d) + h * 3600 end
        local events = {
            { summary = "Dinner", t0 = at(1, 19), t1 = at(1, 22), all_day = false },
            { summary = "Breakfast", t0 = at(1, 8), t1 = at(1, 9), all_day = false },
            { summary = "Holiday", t0 = midnight(2026, 12, 1), t1 = midnight(2026, 12, 3), all_day = true },
            { summary = "Night shift", t0 = at(2, 22), t1 = at(3, 6), all_day = false },
            { summary = "Reminder", t0 = at(4, 9), t1 = at(4, 9), all_day = false },
        }
        local by_day = HACalendar.byDay(events, days)
        local function names(i)
            local list = {}
            for _, event in ipairs(by_day[i]) do table.insert(list, event.summary) end
            return list
        end
        assert.are.same({}, names(1)) -- November 30
        assert.are.same({ "Holiday", "Breakfast", "Dinner" }, names(2))
        assert.are.same({ "Holiday", "Night shift" }, names(3))
        assert.are.same({ "Night shift" }, names(4)) -- until 6 the next morning; the holiday ended
        assert.are.same({ "Reminder" }, names(5)) -- without length, on the day it starts
    end)
end)

describe("HACalendar:prepare", function()
    local calendars, client, now, cache_dir

    before_each(function()
        cache_dir = os.tmpname()
        os.remove(cache_dir)
        now = os.time { year = 2026, month = 12, day = 1, hour = 12 }
        client = { requests = {} }
        function client:getCalendarEvents(entity_id, t0, t1)
            table.insert(self.requests, { entity_id = entity_id, t0 = t0, t1 = t1 })
            if self.down then return nil, "down" end
            return { { summary = "Event of " .. entity_id, start = { date = "2026-12-01" }, ["end"] = { date = "2026-12-02" } },
                { summary = "No start" } }
        end
        calendars = HACalendar:new { client = client, cache_dir = cache_dir, clock = function() return now end }
    end)

    after_each(function()
        os.execute("rm -rf '" .. cache_dir .. "'")
    end)

    local DECEMBER = { entity_id = "calendar.family", year = 2026, month = 12, first_weekday = 2 }

    it("asks for the whole grid of a month, and keeps its events", function()
        assert.is_true(calendars:prepare({ DECEMBER }))
        assert.are.same({ { entity_id = "calendar.family", t0 = midnight(2026, 11, 30), t1 = midnight(2027, 1, 11) } },
            client.requests)
        local events = calendars:events("calendar.family", 2026, 12)
        assert.are.equal(1, #events) -- the one without a start is left out
        assert.are.equal("Event of calendar.family", events[1].summary)
        assert.is_nil(calendars:events("calendar.family", 2027, 1))
    end)

    it("asks again only after 15 minutes, or for another month", function()
        calendars:prepare({ DECEMBER })
        now = now + 14 * 60
        assert.is_false(calendars:prepare({ DECEMBER }))
        assert.are.equal(1, #client.requests)
        assert.is_true(calendars:prepare({ { entity_id = "calendar.family", year = 2027, month = 1, first_weekday = 2 } }))
        assert.are.equal(2, #client.requests)
        now = now + 60
        assert.is_true(calendars:prepare({ DECEMBER }))
        assert.are.equal(3, #client.requests)
    end)

    it("keeps the last events when Home Assistant can't be reached, and tries again at the next poll", function()
        calendars:prepare({ DECEMBER })
        client.down = true
        now = now + 15 * 60
        assert.is_false(calendars:prepare({ DECEMBER }))
        assert.is_false(calendars:prepare({ DECEMBER }))
        assert.are.equal(3, #client.requests)
        assert.are.equal(1, #calendars:events("calendar.family", 2026, 12))
    end)

    it("remembers the events for next time, for the months near now", function()
        calendars:prepare({ DECEMBER, { entity_id = "calendar.family", year = 2027, month = 6, first_weekday = 2 } })
        local later = HACalendar:new { client = client, cache_dir = cache_dir, clock = function() return now end }
        assert.are.equal(1, #later:events("calendar.family", 2026, 12))
        assert.is_nil(later:events("calendar.family", 2027, 6))
    end)
end)
