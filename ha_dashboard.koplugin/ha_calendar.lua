--[[
Events for the dashboard's calendar cards, from Home Assistant's calendars
(HAClient:getCalendarEvents), and the month grid they're shown on.

A calendar card shows a month as Home Assistant's month view does: six weeks
from the week's first day (as the user's settings in Home Assistant have it,
see HAUtil.firstWeekday) on or
before the 1st, each day with its events, those lasting whole days first.
Events change slowly, so a month's events are asked for at most every
REFRESH_SECONDS per calendar (when the dashboard loads, wakes up or polls, and
when another month is shown), and kept in KOReader's cache folder, so the
calendar still shows while Home Assistant can't be reached.
]]

local HAUtil = require("ha_util")
local json = require("json")
local logger = require("logger")

local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
if not ok_lfs then
    lfs = require("lfs") -- outside KOReader, e.g. in tests
end

---@class HACalendar
---@field client HAClient|nil
---@field cache_dir string
local HACalendar = {
    REFRESH_SECONDS = 900,
    WEEKS = 6, -- as Home Assistant's month view: always six, so the card keeps its height
    KEEP_MONTHS = 2, -- saved months at most this far from now are kept
}
HACalendar.__index = HACalendar

--- A month later or earlier.
---@param year number
---@param month number
---@param offset number "Months to add, e.g. -1"
---@return number "Year"
---@return number "Month"
function HACalendar.addMonths(year, month, offset)
    local index = year * 12 + (month - 1) + offset
    return math.floor(index / 12), index % 12 + 1
end

--- The days on a month's grid: six weeks from the week's first day on or before the 1st.
---@param year number
---@param month number
---@param first_weekday number "As os.date's wday: 1 for Sunday, 2 for Monday, ..."
---@return table "{ { year, month, day, wday, t0 (its midnight), t1 (the next) } }, 42 days in order"
function HACalendar.grid(year, month, first_weekday)
    local first = os.date("*t", os.time { year = year, month = month, day = 1, hour = 12 })
    local back = (first.wday - first_weekday) % 7
    local days = {}
    for i = 0, 7 * HACalendar.WEEKS - 1 do
        -- At noon, so a change to or from summer time doesn't move it to another day.
        local d = os.date("*t", os.time { year = year, month = month, day = 1 - back + i, hour = 12 })
        table.insert(days, {
            year = d.year, month = d.month, day = d.day, wday = d.wday,
            t0 = os.time { year = d.year, month = d.month, day = d.day, hour = 0 },
            t1 = os.time { year = d.year, month = d.month, day = d.day + 1, hour = 0 },
        })
    end
    return days
end

--- Midnight at the start of a date (YYYY-MM-DD), in the device's time zone.
local function midnight(text)
    local y, m, d = tostring(text):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if not y then
        return nil
    end
    return os.time { year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0 }
end

--- When an event starts or ends: { dateTime } a moment, { date } a whole day.
---@return number|nil "Seconds since 1970"
---@return boolean "Whether it's a whole day"
local function moment(value)
    if type(value) == "string" then
        value = value:find("T", 1, true) and { dateTime = value } or { date = value }
    end
    if type(value) ~= "table" then
        return nil, false
    end
    if type(value.dateTime) == "string" then
        return HAUtil.parseTime(value.dateTime), false
    end
    if type(value.date) == "string" then
        return midnight(value.date), true
    end
    return nil, false
end

--- An event as Home Assistant sends it, made easy to show.
---@param event table "{ summary, start, end, description, location }, see HAClient:getCalendarEvents"
---@param entity_id string|nil "Its calendar"
---@return table|nil "{ summary, t0, t1, all_day, description, location, entity_id }; nil without a start"
function HACalendar.parseEvent(event, entity_id)
    if type(event) ~= "table" then
        return nil
    end
    local t0, all_day = moment(event.start)
    if not t0 then
        return nil
    end
    local t1 = moment(event["end"])
    if not t1 or t1 < t0 then
        t1 = all_day and t0 + 86400 or t0
    end
    local function text(value)
        return type(value) == "string" and value ~= "" and value or nil
    end
    return {
        summary = text(event.summary) or "",
        t0 = t0,
        t1 = t1,
        all_day = all_day,
        description = text(event.description),
        location = text(event.location),
        entity_id = entity_id,
    }
end

--- Each day's events: those lasting whole days first, then by when they start.
---@param events table "Parsed events (see parseEvent)"
---@param days table "From grid"
---@return table "Per day (same order as days), a list of events"
function HACalendar.byDay(events, days)
    local result = {}
    for i, day in ipairs(days) do
        local list = {}
        for _, event in ipairs(events) do
            -- On the day when it's on during it; an event without length, when it starts then.
            local on = event.t0 < day.t1 and (event.t1 > day.t0 or (event.t1 == event.t0 and event.t0 >= day.t0))
            if on then
                table.insert(list, event)
            end
        end
        table.sort(list, function(a, b)
            if a.all_day ~= b.all_day then
                return a.all_day
            end
            if a.t0 ~= b.t0 then
                return a.t0 < b.t0
            end
            return a.summary < b.summary
        end)
        result[i] = list
    end
    return result
end

--- Where the events are kept: KOReader's cache folder.
function HACalendar.defaultCacheDir()
    return require("datastorage"):getDataDir() .. "/cache/ha_dashboard"
end

--- Create the store.
---@param o table "client (HAClient), and optionally cache_dir and clock (a function giving seconds since 1970)"
---@return HACalendar
function HACalendar:new(o)
    o = o or {}
    o.cache_dir = o.cache_dir or HACalendar.defaultCacheDir()
    o.fetched = {} -- key -> when asked for, this session
    return setmetatable(o, self)
end

local function keyOf(entity_id, year, month)
    return string.format("%s|%04d-%02d", entity_id, year, month)
end

--- The saved events, loaded once.
---@private
function HACalendar:_load()
    if self.events_by_key then
        return
    end
    self.cache_path = self.cache_dir .. "/calendar.json"
    local file = io.open(self.cache_path, "r")
    local saved
    if file then
        local ok, data = pcall(json.decode, file:read("*a"))
        file:close()
        saved = ok and type(data) == "table" and data or nil
    end
    self.events_by_key = saved or {}
end

--- Keep the events for next time: the months near now only.
---@private
function HACalendar:_save(now)
    local today = os.date("*t", now)
    local current = today.year * 12 + today.month
    for key in pairs(self.events_by_key) do
        local y, m = key:match("|(%d+)%-(%d+)$")
        if not y or math.abs(tonumber(y) * 12 + tonumber(m) - current) > HACalendar.KEEP_MONTHS then
            self.events_by_key[key] = nil
        end
    end
    local sofar = self.cache_dir:sub(1, 1) == "/" and "" or "."
    for segment in self.cache_dir:gmatch("[^/]+") do
        sofar = sofar .. "/" .. segment
        if lfs.attributes(sofar, "mode") ~= "directory" then
            lfs.mkdir(sofar)
        end
    end
    local file = io.open(self.cache_path, "w")
    if file then
        file:write(json.encode(self.events_by_key))
        file:close()
    end
end

--- Ask Home Assistant for the events the calendars need, where they're older
--- than they may be (or there are none yet). Blocks while it asks.
---@param requests table "{ { entity_id, year, month, first_weekday } }"
---@return boolean "Whether new events came in, so calendars should be redrawn"
function HACalendar:prepare(requests)
    self:_load()
    if not self.client then
        return false
    end
    local now = (self.clock or os.time)()
    local changed = false
    for _, request in ipairs(requests) do
        local key = keyOf(request.entity_id, request.year, request.month)
        local fetched = self.fetched[key]
        if not fetched or now - fetched >= HACalendar.REFRESH_SECONDS then
            local days = HACalendar.grid(request.year, request.month, request.first_weekday or 2)
            local data, err = self.client:getCalendarEvents(request.entity_id, days[1].t0, days[#days].t1)
            if data then
                local events = {}
                for _, event in ipairs(data) do
                    local parsed = HACalendar.parseEvent(event, request.entity_id)
                    if parsed then
                        table.insert(events, parsed)
                    end
                end
                self.events_by_key[key] = events
                self.fetched[key] = now
                changed = true
            else
                -- Tried again at the next poll.
                logger.warn("HACalendar: couldn't get the events of", request.entity_id, err)
            end
        end
    end
    if changed then
        self:_save(now)
    end
    return changed
end

--- A calendar's events for a month's grid, as last fetched; nil if none yet.
---@param entity_id string
---@param year number
---@param month number
---@return table|nil "Parsed events"
function HACalendar:events(entity_id, year, month)
    self:_load()
    return self.events_by_key[keyOf(entity_id, year, month)]
end

return HACalendar
