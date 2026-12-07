--[[
History for the dashboard's graphs: the numeric states of sensors over the last
hours, from Home Assistant's history (HAClient:getHistory), and its long-term
statistics for statistics graphs, e.g. hourly means over a week
(HAClient:getStatistics), which are asked for at most hourly.

Graphs change slowly, and history is a bigger request than the states, so it's
asked for at most every REFRESH_SECONDS (when the dashboard loads, wakes up or
polls), per period: one request for all entities shown over 24 hours, say. The
points are thinned to MAX_POINTS (averages over equal stretches of time), which
is more than a graph on an e-reader can show, and kept in KOReader's cache
folder, so graphs still show while Home Assistant can't be reached.
]]

local json = require("json")
local logger = require("logger")

local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
if not ok_lfs then
    lfs = require("lfs") -- outside KOReader, e.g. in tests
end

---@class HAHistory
---@field client HAClient|nil
---@field cache_dir string
local HAHistory = {
    REFRESH_SECONDS = 300,
    STATISTICS_REFRESH_SECONDS = 3600,
    MAX_POINTS = 240,
    SMOOTH_PIXELS = 12, -- columns per averaged point of a drawn line
}
HAHistory.__index = HAHistory

--- Where the history is kept: KOReader's cache folder.
function HAHistory.defaultCacheDir()
    return require("datastorage"):getDataDir() .. "/cache/ha_dashboard"
end

--- Create the store.
---@param o table "client (HAClient), and optionally cache_dir and clock (a function giving seconds since 1970)"
---@return HAHistory
function HAHistory:new(o)
    o = o or {}
    o.cache_dir = o.cache_dir or HAHistory.defaultCacheDir()
    o.fetched = {} -- hours -> when asked for, this session
    return setmetatable(o, self)
end

--- Points averaged over `buckets` equal stretches of time from t0 to t1; a point
--- before t0 (the state at the start) counts for the first stretch.
---@param points table "{ { t, v } }, by time"
---@param t0 number
---@param t1 number
---@param buckets number
---@return table "{ { t = middle of its stretch, v = average } }"
function HAHistory.thin(points, t0, t1, buckets)
    if #points <= buckets or t1 <= t0 then
        return points
    end
    local width = (t1 - t0) / buckets
    local sums, counts = {}, {}
    for _, point in ipairs(points) do
        local i = math.max(1, math.min(buckets, math.floor((point.t - t0) / width) + 1))
        sums[i] = (sums[i] or 0) + point.v
        counts[i] = (counts[i] or 0) + 1
    end
    local thinned = {}
    for i = 1, buckets do
        if counts[i] then
            table.insert(thinned, { t = t0 + (i - 0.5) * width, v = sums[i] / counts[i] })
        end
    end
    return thinned
end

--- The lowest and highest value of some series of points; equal values get a
--- little room around them, so a flat line sits in the middle.
---@param series table "{ { points = { { t, v } } } }"
---@return number|nil "Lowest, or nil without any points"
---@return number|nil "Highest"
function HAHistory.range(series)
    local low, high
    for _, one in ipairs(series) do
        for _, point in ipairs(one.points or {}) do
            low = low and math.min(low, point.v) or point.v
            high = high and math.max(high, point.v) or point.v
        end
    end
    if low and low == high then
        local room = math.max(math.abs(low) * 0.1, 1)
        low, high = low - room, high + room
    end
    return low, high
end

--- The scale of a sensor card's graph, as Home Assistant's (its frontend's
--- graph coordinates): from the lowest to the highest value shown, but at least
--- the card's limits, with a tenth of that range added above and below; the
--- shading goes down to the bottom, or to zero when there are negative values
--- (up to the top when all are).
---@param values table "The values drawn (holes allowed)"
---@param limits table|nil "{ min, max }, either may be nil"
---@return number low "The value at the bottom"
---@return number high "The value at the top"
---@return number axis "The value the shading goes to"
function HAHistory.sensorScale(values, limits)
    limits = limits or {}
    local low, high = limits.min, limits.max
    for _, v in pairs(values) do
        low = low and math.min(low, v) or v
        high = high and math.max(high, v) or v
    end
    low, high = low or 0, high or 0
    local range = high - low
    if range == 0 then
        range = low * 0.1
    end
    high, low = high + range * 0.1, low - range * 0.1
    if high == low then
        high = low + 1
    end
    if high < 0 then
        return low, high, high
    elseif low < 0 then
        return low, high, 0
    end
    return low, high, low
end

--- A smooth line through a series, as Home Assistant draws its graphs: the
--- points averaged over `buckets` equal stretches of time, and a curve
--- through those averages that never overshoots them (monotone cubic, after
--- Fritsch and Carlson), flat towards the series' first and last time.
---@param points table "{ { t, v } }, in order of time"
---@param t0 number "Start of the graph, seconds since 1970"
---@param t1 number "End"
---@param columns number "Width of the graph in pixels"
---@param buckets number|nil "How many averages; default one per SMOOTH_PIXELS columns"
---@return table "The value per column (1 to columns), nil where the series has no points"
function HAHistory.smooth(points, t0, t1, columns, buckets)
    local values = {}
    if #points == 0 or columns < 1 then
        return values
    end
    local span = math.max(1, t1 - t0)
    local function clamp(t) return math.max(t0, math.min(t1, t)) end
    local first, last = clamp(points[1].t), clamp(points[#points].t)
    buckets = math.max(2, math.floor(buckets or columns / HAHistory.SMOOTH_PIXELS))
    -- The averages, with the first and last time held at the averages' ends.
    local xs, ys = {}, {}
    local function add(t, v)
        if #xs > 0 and t <= xs[#xs] then
            ys[#ys] = v -- the same time (or one clamped to the start): the later value
        else
            table.insert(xs, t)
            table.insert(ys, v)
        end
    end
    local averaged = HAHistory.thin(points, t0, t1, buckets)
    if first < clamp(averaged[1].t) then
        add(first, averaged[1].v)
    end
    for _, point in ipairs(averaged) do
        add(clamp(point.t), point.v)
    end
    if last > xs[#xs] then
        add(last, ys[#ys])
    end
    -- The slope at each point: 0 at a peak or dip, limited so the curve doesn't overshoot.
    local n = #xs
    local slopes, tangents = {}, {}
    for k = 1, n - 1 do
        slopes[k] = (ys[k + 1] - ys[k]) / (xs[k + 1] - xs[k])
    end
    for k = 1, n do
        local before, after = slopes[k - 1], slopes[k]
        if not before or not after then
            tangents[k] = before or after or 0
        elseif before * after <= 0 then
            tangents[k] = 0
        else
            tangents[k] = (before + after) / 2
        end
    end
    for k = 1, n - 1 do
        if slopes[k] == 0 then
            tangents[k], tangents[k + 1] = 0, 0
        else
            local a, b = tangents[k] / slopes[k], tangents[k + 1] / slopes[k]
            local s = a * a + b * b
            if s > 9 then
                local tau = 3 / math.sqrt(s)
                tangents[k], tangents[k + 1] = tau * a * slopes[k], tau * b * slopes[k]
            end
        end
    end
    -- The curve at each column.
    local k = 1
    for column = 1, columns do
        local t = t0 + span * (column - 1) / math.max(1, columns - 1)
        if t >= xs[1] and t <= xs[n] then
            if n == 1 then
                values[column] = ys[1]
            else
                while k < n - 1 and t > xs[k + 1] do
                    k = k + 1
                end
                local h = xs[k + 1] - xs[k]
                local u = (t - xs[k]) / h
                local u2, u3 = u * u, u * u * u
                values[column] = (2 * u3 - 3 * u2 + 1) * ys[k] + (u3 - 2 * u2 + u) * h * tangents[k]
                    + (-2 * u3 + 3 * u2) * ys[k + 1] + (u3 - u2) * h * tangents[k + 1]
            end
        end
    end
    return values
end

--- A series as Home Assistant's history graph draws it, without averaging or
--- curving: each value held until the next one (steps), the last one up to the
--- end of the graph.
---@param points table "{ { t, v } }, in order of time"
---@param t0 number "Start of the graph, seconds since 1970"
---@param t1 number "End"
---@param columns number "Width of the graph in pixels"
---@return table "The value per column (1 to columns), nil before the series' first point"
function HAHistory.steps(points, t0, t1, columns)
    local values = {}
    if #points == 0 or columns < 1 then
        return values
    end
    local span = math.max(1, t1 - t0)
    local k = 0 -- the last point at or before the column's time
    for column = 1, columns do
        local t = t0 + span * (column - 1) / math.max(1, columns - 1)
        while k < #points and points[k + 1].t <= t do
            k = k + 1
        end
        values[column] = k > 0 and points[k].v or nil
    end
    return values
end

-- Time between a graph's time labels, from which the first that fits is taken:
-- in minutes up to a day, then in days.
local TIME_STEPS = { 15, 30, 60, 120, 180, 240, 360, 720 }
local DAY_STEPS = { 1, 2, 7, 14, 30 }
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

--- A date as a graph's label: day and short month, in the order of the language
--- ("Dec 1" in English, "1 Dec" otherwise), the month translated by KOReader.
local function dateLabel(t, language)
    local date = os.date("*t", t)
    local month = MONTHS[date.month]
    local ok, datetime = pcall(require, "datetime")
    if ok and type(datetime) == "table" and datetime.shortMonthTranslation then
        month = datetime.shortMonthTranslation[month] or month
    end
    if (language or "en"):match("^en") then
        return month .. " " .. date.day
    end
    return date.day .. " " .. month
end

--- The time labels under a graph, as Home Assistant's: at round times of day
--- (every 15 minutes up to every 12 hours, counted from midnight) or at
--- midnights (every day up to every month), as many as fit; a label at
--- midnight shows the date.
---@param t0 number "Start, seconds since 1970"
---@param t1 number "End"
---@param max_count number "At most this many labels"
---@param language string|nil "For the order of day and month"
---@return table "{ { t, label } }, in order"
function HAHistory.timeTicks(t0, t1, max_count, language)
    local span = t1 - t0
    local minutes, days
    for _, step in ipairs(TIME_STEPS) do
        if span / (step * 60) <= max_count then
            minutes = step
            break
        end
    end
    if not minutes then
        days = DAY_STEPS[#DAY_STEPS]
        for _, step in ipairs(DAY_STEPS) do
            if span / (step * 86400) <= max_count then
                days = step
                break
            end
        end
    end
    local ticks = {}
    local start = os.date("*t", t0)
    -- Day by day from the start's, by the clock (so a change to summer time doesn't shift them).
    for day = 0, math.ceil(span / 86400) + 1 do
        local midnight = { year = start.year, month = start.month, day = start.day + day, hour = 0, min = 0, sec = 0 }
        local times = {}
        if minutes then
            for minute = 0, 24 * 60 - minutes, minutes do
                midnight.min = minute
                table.insert(times, { os.time(midnight), minute == 0 })
            end
        elseif os.date("*t", os.time(midnight)).yday % days == 0 or days == 1 then
            table.insert(times, { os.time(midnight), true })
        end
        for _, time in ipairs(times) do
            local t, is_midnight = time[1], time[2]
            if t >= t0 and t <= t1 then
                table.insert(ticks, { t = t, label = is_midnight and dateLabel(t, language) or os.date("%H:%M", t) })
            end
        end
    end
    return ticks
end

--- The values on a graph's scale, as Home Assistant's: round numbers (1, 2 or 5
--- times a power of ten apart), from just below the lowest value to just above
--- the highest, as many as fit.
---@param low number "Lowest value"
---@param high number "Highest value (above low)"
---@param max_count number "At most this many steps between the values"
---@return table "The values, from low to high"
---@return number "The step between them"
function HAHistory.valueTicks(low, high, max_count)
    local raw = (high - low) / math.max(1, max_count)
    local magnitude = 10 ^ math.floor(math.log10(raw))
    local step
    for _, factor in ipairs({ 1, 2, 5, 10, 20 }) do
        step = factor * magnitude
        if step >= raw and math.ceil(high / step - 1e-9) - math.floor(low / step + 1e-9) <= max_count then
            break
        end
    end
    local ticks = {}
    for i = math.floor(low / step + 1e-9), math.ceil(high / step - 1e-9) do
        table.insert(ticks, i * step)
    end
    return ticks, step
end

--- What a request asks for, as a key: its period of history, or its statistics.
---@param request table "{ hours } or { statistics = { days, period, stat } }"
---@return string
local function sourceOf(request)
    local s = request.statistics
    if s then
        return string.format("statistics:%s:%s:%s", s.period, s.stat, s.days)
    end
    return tostring(tonumber(request.hours) or 24)
end

--- The saved history, loaded once.
---@private
function HAHistory:_load()
    if self.series_by_key then
        return
    end
    self.cache_path = self.cache_dir .. "/history.json"
    local file = io.open(self.cache_path, "r")
    local saved
    if file then
        local ok, data = pcall(json.decode, file:read("*a"))
        file:close()
        saved = ok and type(data) == "table" and data or nil
    end
    self.series_by_key = saved or {}
end

--- Keep the history for next time.
---@private
function HAHistory:_save()
    local sofar = self.cache_dir:sub(1, 1) == "/" and "" or "."
    for segment in self.cache_dir:gmatch("[^/]+") do
        sofar = sofar .. "/" .. segment
        if lfs.attributes(sofar, "mode") ~= "directory" then
            lfs.mkdir(sofar)
        end
    end
    local file = io.open(self.cache_path, "w")
    if file then
        file:write(json.encode(self.series_by_key))
        file:close()
    end
end

--- How long a source's data stays fresh: statistics of hours or longer change
--- once an hour (Home Assistant's statistics graph reloads hourly too).
local function refreshSeconds(request)
    local s = request.statistics
    if s and s.period ~= "5minute" then
        return HAHistory.STATISTICS_REFRESH_SECONDS
    end
    return HAHistory.REFRESH_SECONDS
end

--- Ask Home Assistant for what one source needs, for some entities.
---@private
---@return table|nil "{ [entity_id] = points }"
---@return string|nil "What went wrong"
function HAHistory:_fetch(request, list, now)
    local s = request.statistics
    if s then
        local t0 = now - (tonumber(s.days) or 30) * 86400
        return self.client:getStatistics(list, t0, now, s.period, s.stat)
    end
    local t0 = now - (tonumber(request.hours) or 24) * 3600
    local history, err = self.client:getHistory(list, t0, now)
    if history then
        for entity_id, points in pairs(history) do
            history[entity_id] = HAHistory.thin(points, t0, now, HAHistory.MAX_POINTS)
        end
    end
    return history, err
end

--- Ask Home Assistant for the history (and statistics) the graphs need, where
--- it's older than it may be (or there's none yet). Blocks while it asks.
---@param requests table "{ { entity_id, hours } or { entity_id, statistics = { days, period, stat } } }"
---@return boolean "Whether new data came in, so graphs should be redrawn"
function HAHistory:prepare(requests)
    self:_load()
    local now = (self.clock or os.time)()
    if not self.client then
        return false
    end
    -- One request per source (a period of history, or kind of statistics), for all its entities.
    local by_source = {}
    for _, request in ipairs(requests) do
        local source = sourceOf(request)
        by_source[source] = by_source[source] or { request = request, ids = {} }
        by_source[source].ids[request.entity_id] = true
    end
    local changed = false
    for source, wanted in pairs(by_source) do
        local fetched = self.fetched[source]
        local list, missing = {}, false
        for entity_id in pairs(wanted.ids) do
            table.insert(list, entity_id)
            missing = missing or not (fetched and fetched.ids[entity_id])
        end
        if missing or not fetched or now - fetched.time >= refreshSeconds(wanted.request) then
            table.sort(list)
            local data, err = self:_fetch(wanted.request, list, now)
            if data then
                for _, entity_id in ipairs(list) do
                    self.series_by_key[entity_id .. "|" .. source] = data[entity_id] or {}
                end
                self.fetched[source] = { time = now, ids = wanted.ids }
                changed = true
            else
                logger.warn("HAHistory: couldn't get", source, err)
            end
        end
    end
    if changed then
        self:_save()
    end
    return changed
end

--- An entity's points for a request, as last fetched; nil if none.
---@param entity_id string
---@param request table "{ hours } or { statistics = { days, period, stat } }, as for prepare"
---@return table|nil "{ { t, v } }"
function HAHistory:series(entity_id, request)
    self:_load()
    return self.series_by_key[entity_id .. "|" .. sourceOf(request)]
end

return HAHistory
