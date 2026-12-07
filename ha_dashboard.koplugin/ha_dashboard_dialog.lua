--[[
The dashboard: one view of a dashboard made in Home Assistant, as tiles with
their state (see ha_lovelace.lua for which cards are shown).

Tapping a tile runs its tap action, long-pressing shows the entity's details,
and the menu icon chooses another view or dashboard. The view is loaded when the
dashboard opens, wakes up or reconnects, and kept with the settings so it shows
when Home Assistant can't be reached. States are fetched every 30 seconds while
the dashboard is open, awake and online; sleep and network events pause and
resume the polling. Icons a tile needs but the device doesn't have yet are
fetched after drawing.
]]

local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local TextViewer = require("ui/widget/textviewer")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local HACalendar = require("ha_calendar")
local HAClimate = require("ha_climate")
local HAImages = require("ha_images")
local HALovelace = require("ha_lovelace")
local MoreInfo = require("moreinfo")
local HAUtil = require("ha_util")
local TileGridMenu = require("tilemenu")
local _ = require("ha_gettext")
local T = require("ffi/util").template
local logger = require("logger")

---@class DashboardDefinition
---@field url_path string|nil "The dashboard; nil for the default one"
---@field view string|number "The view's key (see HALovelace.views)"
---@field title string|nil "The view's title, else the dashboard's"
---@field views table "All views of the dashboard: { { title, key, index } }"
---@field tiles table "The view's tiles: { { entity_id, name, icon, action } }"
---@field skipped number "Cards of the view the reader can't show"

---@class HADashboardDialog
---@field main HADashboard "The plugin: settings, client and icons"
---@field menu any "The TileGridMenu showing the tiles"
---@field menu_container any "Full-screen container the menu is shown in"
---@field definition DashboardDefinition|nil "The view shown, as last loaded"
---@field skipped_noted boolean "The note about cards not shown was given"
---@field poll_interval number "Seconds between state refreshes"
---@field pending_action_timeout number "Seconds a tap waits for Wi-Fi coming back before it's dropped"
---@field pending_action function|nil "Tapped tile action waiting for NetworkConnected"
---@field pending_action_task function|nil "Scheduled forgetting of pending_action"
---@field wifi_grace_period number "Seconds Wi-Fi gets to reconnect after waking before the warning shows"
---@field poll_task function "Scheduled refresh, kept so it can be unscheduled"
---@field after_action_polls table "Seconds to the quick refreshes after an action, one after the other"
---@field quick_polls table|nil "The quick refreshes still to come after an action"
---@field icon_fetch_task function|nil "Scheduled icon download, if any"
---@field warning_task function|nil "Network warning waiting for Wi-Fi after waking, if any"
---@field loading_message any "\"Loading…\" popup while the first states load"
---@field network_warning any "Popup while the network is down and the dashboard is up"
---@field error_message any "Popup when Home Assistant can't be reached"
---@field dashboard_message any "Popup when the dashboard couldn't be loaded; stays until dismissed"
---@field offline boolean "The network is down; polling waits for NetworkConnected"
---@field suspended boolean "The device is asleep; polling waits for Resume"
---@field closed boolean "The dashboard was closed; nothing runs any more"
---@field shown_states table|nil "The states the tiles show, by entity ID"
---@field shown_signature string|nil "What the shown states look like, to spot changes"
---@field missing_icons table "Icons the tiles are waiting for, as a set"
local HADashboardDialog = {}
HADashboardDialog.__index = HADashboardDialog

--- Open the dashboard and start loading it.
---@param main HADashboard "The plugin: settings, client and icons"
---@return HADashboardDialog
function HADashboardDialog:new(main)
    local obj = setmetatable({
        main = main,
        definition = main.settings.data.dashboard_cache,
        skipped_noted = false,
        poll_interval = 30,
        -- Home Assistant often answers a service call before the device has
        -- changed (a light reports its new brightness a moment later): look
        -- again soon after, rather than at the next poll.
        after_action_polls = { 2, 4 },
        -- Restoring Wi-Fi after waking can take up to 45 seconds in KOReader.
        pending_action_timeout = 60,
        wifi_grace_period = 15,
        missing_icons = {},
    }, self)
    obj:_show()
    return obj
end

--- Close a popup if it's shown.
---@param popup any|nil
---@return nil "Always nil, to clear the field holding the popup: x = closePopup(x)"
local function closePopup(popup)
    if popup then
        UIManager:close(popup)
    end
    return nil
end

--- Cancel a scheduled task if there is one.
---@param task function|nil
---@return nil "Always nil, to clear the field holding the task: x = cancelTask(x)"
local function cancelTask(task)
    if task then
        UIManager:unschedule(task)
    end
    return nil
end

--- Whether two plain values (tables of strings, numbers and booleans) are the same.
local function sameValue(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return a == b
    end
    for k, v in pairs(a) do
        if not sameValue(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

--- A string that changes whenever one of the states does. Home Assistant bumps
--- last_updated on any change, the state itself or one of its attributes.
---@param entity_states table "Entity states indexed by entity ID"
---@return string
local function statesSignature(entity_states)
    local parts = {}
    for id, entity in pairs(entity_states) do
        table.insert(parts, table.concat({ id, tostring(entity.state), tostring(entity.last_updated) }, "\t"))
    end
    table.sort(parts)
    return table.concat(parts, "\n")
end

--- The title for the dashboard's title bar.
---@param definition DashboardDefinition|nil
---@return string
local function titleOf(definition)
    return definition and definition.title or _("Home Assistant Dashboard")
end

--- Show the "waiting for the network" warning, replacing earlier popups.
--- Only while the dashboard is on screen: not while asleep or after closing.
---@private
function HADashboardDialog:_showNetworkWarning()
    self.warning_task = cancelTask(self.warning_task)
    self.network_warning = closePopup(self.network_warning)
    -- While offline, a "can't reach Home Assistant" error says nothing new.
    self.error_message = closePopup(self.error_message)
    if self.suspended or self.closed then
        return
    end
    self.network_warning = InfoMessage:new {
        -- Wording shared with KOReader, so it's translated; polling resumes by itself.
        text = _("Waiting for network connectivity…"),
        icon = "notice-warning",
    }
    UIManager:show(self.network_warning)
end

--- Show an error popup, replacing the previous one instead of stacking them.
---@private
---@param text string
function HADashboardDialog:_showError(text)
    self.error_message = closePopup(self.error_message)
    local message
    message = InfoMessage:new {
        text = text,
        timeout = self.poll_interval,
        icon = "notice-warning",
        dismiss_callback = function()
            if self.error_message == message then
                self.error_message = nil
            end
        end,
    }
    self.error_message = message
    UIManager:show(message)
end

--- Whether states should be fetched: not while asleep, offline or closed.
---@private
---@return boolean
function HADashboardDialog:_canPoll()
    return not self.suspended and not self.offline and not self.closed
end

--- Cancel the next poll and icon download, if scheduled.
---@private
function HADashboardDialog:_stopPolling()
    cancelTask(self.poll_task) -- kept: the same task is scheduled again
    self.icon_fetch_task = cancelTask(self.icon_fetch_task)
end

--- KOReader event: the network is back. Close the warning and catch up right away.
function HADashboardDialog:onNetworkConnected()
    if self.closed then return end
    self.offline = false
    self.warning_task = cancelTask(self.warning_task)
    self.network_warning = closePopup(self.network_warning)
    self:refresh()
    -- A tile tapped while Wi-Fi was coming back runs now.
    local run = self.pending_action
    self:_setPendingAction(nil)
    if run and not self.suspended then
        run()
    end
end

--- KOReader event: the network went down. Pause polling and say so.
function HADashboardDialog:onNetworkDisconnected()
    if self.closed then return end
    self.offline = true
    self:_stopPolling()
    self:_showNetworkWarning()
end

--- KOReader event: the device is going to sleep. Stop polling (Wi-Fi is about to
--- go off) and take the network warning off the screen.
function HADashboardDialog:onSuspend()
    if self.closed then return end
    self.suspended = true
    self:_stopPolling()
    self:_setPendingAction(nil) -- not after waking up later
    self.warning_task = cancelTask(self.warning_task)
    self.network_warning = closePopup(self.network_warning)
end

--- KOReader event: the device woke up. Refresh now when online; otherwise Wi-Fi is
--- usually still reconnecting, so only warn if it isn't back after a grace period.
function HADashboardDialog:onResume()
    if self.closed then return end
    self.suspended = false
    self.offline = not NetworkMgr:isConnected()
    if not self.offline then
        self:refresh()
        return
    end
    self.warning_task = cancelTask(self.warning_task)
    self.warning_task = function()
        self.warning_task = nil
        if self.offline then
            self:_showNetworkWarning()
        end
    end
    UIManager:scheduleIn(self.wifi_grace_period, self.warning_task)
end

--- Stop everything and close the dashboard's popups; called when it's closed.
---@private
function HADashboardDialog:_onClose()
    self.closed = true
    self:_stopPolling()
    self:_setPendingAction(nil)
    self.warning_task = cancelTask(self.warning_task)
    self.network_warning = closePopup(self.network_warning)
    self.error_message = closePopup(self.error_message)
    self.dashboard_message = closePopup(self.dashboard_message)
    self.loading_message = closePopup(self.loading_message)
    UIManager:close(self.menu_container)
    -- Stop receiving network and sleep events once the dashboard is gone.
    if self.main.dashboard_dialog == self then
        self.main.dashboard_dialog = nil
    end
end

--- Show the (still empty) dashboard and start loading it.
---@private
function HADashboardDialog:_show()
    self.menu_container = CenterContainer:new {
        dimen = Screen:getSize(),
    }
    self.menu = TileGridMenu:new {
        title = titleOf(self.definition),
        show_parent = self.menu_container,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self:_chooseView()
        end,
        close_callback = function() self:_onClose() end,
    }
    self.menu_container[1] = self.menu
    UIManager:show(self.menu_container)

    self.poll_task = function()
        self:_refreshStates(true)
    end

    -- Opened without a network: say so, and start once NetworkConnected arrives.
    self.offline = not NetworkMgr:isConnected()
    if self.offline then
        self:_showNetworkWarning()
        return
    end

    self.loading_message = InfoMessage:new { text = _("Loading…") }
    UIManager:show(self.loading_message)
    -- Load in the next UI tick, so the empty dashboard and loading message show first.
    UIManager:scheduleIn(0, function() self:refresh() end)
end

--- Reload the view and its states and redraw now, e.g. on waking or after choosing
--- another view. The regular polling restarts from here; nothing happens while
--- asleep, offline or closed.
function HADashboardDialog:refresh()
    self:_stopPolling()
    if self:_canPoll() then
        self:_loadDefinition()
        self:_refreshStates()
    end
end

--- The chosen view, freshly loaded from Home Assistant.
---@private
---@return DashboardDefinition|nil
---@return string|nil "Why it couldn't be loaded, translated"
---@return boolean|nil "True when Home Assistant couldn't be reached (or refused), rather than the dashboard being unusable"
function HADashboardDialog:_fetchDefinition()
    local settings = self.main.settings.data
    if settings.dashboard == HALovelace.CALENDAR_PANEL then
        -- Home Assistant's Calendar page: a month of all calendars, as it shows them.
        return {
            url_path = settings.dashboard,
            title = _("Calendar"),
            views = {},
            tiles = { { calendar = { all = true }, span = HALovelace.COLUMNS } },
            skipped = 0,
        }
    end
    local config, err, code = self.main.client:getDashboardConfig(settings.dashboard)
    if config == nil and code ~= "config_not_found" then
        return nil, T(_("Couldn't load the dashboard: %1"), err or _("Unspecified error")), code == nil
    end
    if config == nil or HALovelace.isGenerated(config) then
        return nil, _("Home Assistant makes this dashboard by itself, so it has no cards to show. Take control of it in Home Assistant, or choose another dashboard with the menu icon.")
    end
    local view, key = HALovelace.findView(config, settings.view)
    if not view then
        return nil, _("This dashboard has no views yet.")
    end
    local tiles, skipped = HALovelace.viewTiles(view)
    return {
        url_path = settings.dashboard,
        view = key,
        title = view.title or config.title,
        views = HALovelace.views(config),
        tiles = tiles,
        skipped = skipped,
    }
end

--- Whether a definition is of the dashboard and view chosen in the settings.
---@private
---@param definition DashboardDefinition|nil
---@return boolean
function HADashboardDialog:_isChosen(definition)
    local settings = self.main.settings.data
    return definition ~= nil and definition.url_path == settings.dashboard
        and (settings.view == nil or definition.view == settings.view)
end

--- Load the chosen view; when that fails, keep showing the last one loaded of it.
---@private
function HADashboardDialog:_loadDefinition()
    local definition, err, unreachable = self:_fetchDefinition()
    if not definition and unreachable and self:_isChosen(self.definition) then
        -- The last view loaded shows; the states request reports the connection problem.
        logger.warn("HADashboard: dashboard not loaded, showing the saved one:", err)
        return
    end
    self.dashboard_message = closePopup(self.dashboard_message)
    if not definition then
        logger.warn("HADashboard: dashboard not loaded:", err)
        if not self:_isChosen(self.definition) then
            -- Not the tiles of the view shown before: they'd seem to belong to this one.
            self.definition = nil
            self.shown_states, self.shown_signature = nil, nil
            self.menu:setTitle(titleOf(nil))
            self.menu:setTiles({})
        end
        -- Apart from error_message, which the next successful poll closes.
        self.dashboard_message = InfoMessage:new { text = err, icon = "notice-warning" }
        UIManager:show(self.dashboard_message)
        return
    end
    if not sameValue(definition, self.main.settings.data.dashboard_cache) then
        -- The view's own key, also when it was chosen by its number in a navigation path.
        self.main.settings.data.view = definition.view
        self.main:saveDashboardCache(definition)
    end
    if not (self.definition and self.definition.url_path == definition.url_path
            and self.definition.view == definition.view) then
        self.menu.page = 1 -- another view starts at its first page
    end
    self.definition = definition
    self.menu:setTitle(titleOf(definition))
    -- What's needed to show the states as Home Assistant does, and who's looking
    -- when some cards show only for some users. Once a session; kept for offline use.
    local ids, about_user = self:_entityIds()
    local list = {}
    for entity_id in pairs(ids) do table.insert(list, entity_id) end
    table.sort(list)
    self.main.states:prepare(list)
    if about_user and not self.main.user_id then
        local user_id, user_err = self.main.client:getCurrentUserId()
        self.main.user_id = user_id
        if not user_id then logger.warn("HADashboard: couldn't get the user:", user_err) end
    end
    if definition.skipped > 0 and not self.skipped_noted then
        self.skipped_noted = true
        UIManager:show(InfoMessage:new {
            text = T(_("Cards on this view the reader can't show: %1"), definition.skipped),
            timeout = 4,
        })
    end
end

--- Load the states, update the tiles and schedule the next poll.
---@private
---@param only_changes boolean|nil "Skip the redraw when no state changed (regular polls)"
function HADashboardDialog:_refreshStates(only_changes)
    if not self:_canPoll() then
        return
    end

    local all_states, err = self.main.client:getAllStates()
    self.loading_message = closePopup(self.loading_message)

    if all_states == nil then
        -- Keep polling: the next successful poll closes this popup again.
        self:_showError(T(_("HA Dashboard offline: %1"), err or _("Unspecified error")))
    else
        self.error_message = closePopup(self.error_message)
        local states = self:_tileStates(all_states)
        -- Graphs' history, at most every few minutes (see HAHistory).
        local requests = self:_historyRequests()
        local history_changed = #requests > 0 and self.main.history:prepare(requests)
        -- Pictures: new ones, and a camera's snapshot every few minutes (see HAImages).
        local pictures = self:_pictureSources(states)
        local pictures_changed = #pictures > 0 and self.main.images:prepare(pictures)
        -- Calendars' events, at most every 15 minutes (see HACalendar).
        local calendars = self:_calendarRequests(states)
        local calendars_changed = #calendars > 0 and self.main.calendars:prepare(calendars)
        -- Redrawing an unchanged dashboard only adds e-ink ghosting.
        if history_changed or pictures_changed or calendars_changed
            or not (only_changes and self.shown_states and statesSignature(states) == self.shown_signature) then
            self:_showStates(states)
        end
    end

    -- The device may have gone to sleep or offline during the request.
    if self:_canPoll() then
        local quick = self.quick_polls and table.remove(self.quick_polls, 1)
        UIManager:scheduleIn(quick or self.poll_interval, self.poll_task)
    end
end

--- The entities the view shows, or whose state decides whether a card shows.
---@private
---@return table "Set of entity IDs"
---@return boolean "Whether some card shows only for some users"
function HADashboardDialog:_entityIds()
    local ids = {}
    local items = self.definition and self.definition.tiles or {}
    for _, tile in ipairs(items) do
        if tile.entity_id then
            ids[tile.entity_id] = true
        end
        for _, entity_id in ipairs(tile.calendar and tile.calendar.entities or {}) do
            ids[entity_id] = true
        end
        for _, entity in ipairs(tile.history and tile.history.entities or {}) do
            ids[entity.entity_id] = true
        end
        for _, glance in ipairs(tile.glance or {}) do
            ids[glance.entity_id] = true
        end
        if tile.picture then
            for _, field in ipairs({ "entity", "state_entity" }) do
                if tile.picture[field] then
                    ids[tile.picture[field]] = true
                end
            end
        end
    end
    return HALovelace.conditionEntities(items, ids)
end

--- The history the view's graphs need: { { entity_id, hours } }.
---@private
---@return table
function HADashboardDialog:_historyRequests()
    local requests = {}
    for _, tile in ipairs(self.definition and self.definition.tiles or {}) do
        if tile.graph and tile.entity_id then
            table.insert(requests, { entity_id = tile.entity_id, hours = tile.graph.hours })
        end
        for _, entity in ipairs(tile.history and tile.history.entities or {}) do
            table.insert(requests, { entity_id = entity.entity_id, hours = tile.history.hours,
                statistics = tile.history.statistics })
        end
    end
    return requests
end

--- The month the calendars show: this one, or one paged to.
---@private
---@return number "Year"
---@return number "Month"
function HADashboardDialog:_calendarMonth()
    local now = os.date("*t", (self.clock or os.time)())
    return HACalendar.addMonths(now.year, now.month, self.calendar_offset or 0)
end

--- The events the view's calendars need: { { entity_id, year, month, first_weekday } }.
---@private
---@param entity_states table|nil "Entity states indexed by entity ID; default the ones shown"
---@return table
function HADashboardDialog:_calendarRequests(entity_states)
    local requests = {}
    local year, month = self:_calendarMonth()
    local first_weekday = self.main.states:firstWeekday()
    for _, tile in ipairs(self.definition and self.definition.tiles or {}) do
        for _, entity_id in ipairs(tile.calendar and self:_calendarIds(tile, entity_states) or {}) do
            table.insert(requests, { entity_id = entity_id, year = year, month = month, first_weekday = first_weekday })
        end
    end
    return requests
end

--- Show another month: right away with what's known, then with its events
--- once they're in (when there's a network).
---@private
---@param offset number "Months from this one; 0 for this month"
function HADashboardDialog:_pageCalendar(offset)
    self.calendar_offset = offset
    self:_showStates(self.shown_states or {})
    if NetworkMgr:isConnected() and self:_canPoll() then
        UIManager:nextTick(function()
            if not self.closed and self.main.calendars:prepare(self:_calendarRequests()) then
                self:_showStates(self.shown_states or {})
            end
        end)
    end
end

-- English month and weekday names, for KOReader's translations of them.
local MONTH_NAMES = { "January", "February", "March", "April", "May", "June", "July", "August", "September",
    "October", "November", "December" }
local WEEKDAY_NAMES = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

--- KOReader's translation of a month's or weekday's name, if it has one.
local function dateName(kind, name)
    local ok, datetime = pcall(require, "datetime")
    local names = ok and type(datetime) == "table" and datetime[kind]
    return names and names[name] or name
end

--- A calendar card's tile: its month, each day with its calendars' events.
---@private
---@param tile table "A tile of the definition with `calendar`"
---@return table "A tile for TileGridMenu"
function HADashboardDialog:_calendarTile(tile)
    local year, month = self:_calendarMonth()
    -- The week's first day and the clock the user chose in Home Assistant.
    local first_weekday = self.main.states:firstWeekday()
    local twelve = self.main.states:twelveHourClock()
    local function clockText(t) return HAUtil.clockText(t, twelve) end
    local days = HACalendar.grid(year, month, first_weekday)
    local events = {}
    for _, entity_id in ipairs(self:_calendarIds(tile)) do
        for _, event in ipairs(self.main.calendars:events(entity_id, year, month) or {}) do
            table.insert(events, event)
        end
    end
    local by_day = HACalendar.byDay(events, days)
    local today = os.date("*t", (self.clock or os.time)())
    local shown = {}
    for i, day in ipairs(days) do
        local day_events = {}
        for _, event in ipairs(by_day[i]) do
            -- A timed event with its start time, on the day it starts.
            local text = event.summary
            if not event.all_day and event.t0 >= day.t0 then
                text = clockText(event.t0) .. " " .. text
            end
            table.insert(day_events, { text = text, all_day = event.all_day })
        end
        shown[i] = {
            day = day.day,
            in_month = day.month == month,
            today = day.year == today.year and day.month == today.month and day.day == today.day,
            events = day_events,
        }
    end
    local weekdays = {}
    for i = 0, 6 do
        weekdays[i + 1] = dateName("shortDayOfWeekTranslation", WEEKDAY_NAMES[(first_weekday - 1 + i) % 7 + 1])
    end
    local offset = self.calendar_offset or 0
    return {
        span = tile.span,
        top_text = tile.name,
        calendar = {
            month_label = dateName("longMonthTranslation", MONTH_NAMES[month]) .. " " .. year,
            today_label = _("Today"),
            weekdays = weekdays,
            days = shown,
            on_day = function(index)
                self:_showDay(days[index], by_day[index], twelve)
            end,
            on_today = offset ~= 0 and function() self:_pageCalendar(0) end or nil,
            on_prev = function() self:_pageCalendar(offset - 1) end,
            on_next = function() self:_pageCalendar(offset + 1) end,
            -- On the Calendar page: which calendars show, as in Home Assistant.
            on_pick = tile.calendar.all and function() self:_pickCalendars() end or nil,
            pick_label = _("Calendars"),
        },
    }
end

--- A day's events in full: when, what and where.
---@private
---@param day table "From HACalendar.grid"
---@param events table "Its events, from HACalendar.byDay"
---@param twelve boolean "A 12-hour clock"
function HADashboardDialog:_showDay(day, events, twelve)
    local function clockText(t) return HAUtil.clockText(t, twelve) end
    local date = os.date("*t", os.time { year = day.year, month = day.month, day = day.day, hour = 12 })
    local title = T("%1 %2 %3 %4", dateName("shortDayOfWeekToLongTranslation", WEEKDAY_NAMES[date.wday]),
        date.day, dateName("longMonthTranslation", MONTH_NAMES[date.month]), date.year)
    local lines = {}
    for _i, event in ipairs(events) do
        local when
        if event.all_day then
            when = _("All day")
        elseif event.t0 >= day.t0 and event.t1 <= day.t1 then
            when = event.t1 > event.t0 and clockText(event.t0) .. "–" .. clockText(event.t1) or clockText(event.t0)
        else
            -- Over more than this day: when it starts and ends, with their dates.
            when = os.date("%Y-%m-%d ", event.t0) .. clockText(event.t0)
                .. " – " .. os.date("%Y-%m-%d ", event.t1) .. clockText(event.t1)
        end
        table.insert(lines, when)
        table.insert(lines, event.summary)
        if event.location then
            table.insert(lines, event.location)
        end
        if event.description then
            table.insert(lines, event.description)
        end
        table.insert(lines, "")
    end
    UIManager:show(TextViewer:new {
        title = title,
        text = #events > 0 and table.concat(lines, "\n") or _("No events"),
    })
end

-- States whose icon is gray on a picture (Home Assistant's STATES_OFF, and no state).
local OFF_STATES = {
    off = true, closed = true, locked = true,
    [HAUtil.State.UNAVAILABLE] = true, [HAUtil.State.UNKNOWN] = true,
}

--- Where the view's pictures come from now (see HAImages.source).
---@private
---@param entity_states table "Entity states indexed by entity ID"
---@return table "{ { key, path, version } }"
function HADashboardDialog:_pictureSources(entity_states)
    local sources = {}
    local now = os.time()
    for _, tile in ipairs(self.definition and self.definition.tiles or {}) do
        -- A media control card's artwork is its player's picture.
        local picture = tile.picture or (tile.media and { entity = tile.entity_id })
        local source = picture and HAImages.source(picture, entity_states, now)
        if source then
            table.insert(sources, source)
        end
    end
    return sources
end

--- Whether an entity's state is a number Home Assistant would draw a graph of:
--- it has a unit or a state class.
local function isNumeric(entity)
    local attributes = type(entity) == "table" and type(entity.attributes) == "table" and entity.attributes or {}
    return tonumber(entity and entity.state) ~= nil
        and (attributes.unit_of_measurement ~= nil or attributes.state_class ~= nil)
end

--- What a graph shows: the numeric entities' history over `hours` (up to their
--- current state) or their statistics, and their unit. Entities with another
--- unit than the first are left out, as the graph has one scale.
---@private
---@param entities table "{ { entity_id, name } }"
---@param source table "{ hours } for history, or { hours, statistics = { days, period, stat } }"
---@param entity_states table "Entity states indexed by entity ID"
---@return table|nil "{ series, t0, t1, unit, language }, or nil when none is numeric"
function HADashboardDialog:_graph(entities, source, entity_states)
    local now = os.time()
    local hours = tonumber(source.hours) or 24
    local graph = { series = {}, t0 = now - hours * 3600, t1 = now, language = self.main.states:language() }
    for _, config in ipairs(entities) do
        local entity = entity_states[config.entity_id]
        if isNumeric(entity) then
            local unit = entity.attributes.unit_of_measurement
            if #graph.series == 0 then
                graph.unit = unit
            end
            if unit == graph.unit then
                local points = {}
                for i, point in ipairs(self.main.history:series(config.entity_id, source) or {}) do
                    points[i] = point
                end
                if not source.statistics then
                    -- History goes up to now; statistics are per hour (or day ...), as in Home Assistant.
                    table.insert(points, { t = now, v = tonumber(entity.state) })
                end
                table.insert(graph.series, {
                    points = points,
                    name = config.name or HAUtil.entityName(entity),
                })
            end
        end
    end
    return #graph.series > 0 and graph or nil
end

--- The reader's screen width in CSS pixels, for "screen" visibility conditions
--- (media queries such as "(max-width: 767px)" for a phone).
---@private
---@return number|nil
function HADashboardDialog:_screenWidth()
    if not (Screen.getWidth and Screen.getDPI) then
        return nil
    end
    -- CSS pixels are about 1/160 inch on phones and tablets.
    return math.floor(Screen:getWidth() * 160 / Screen:getDPI())
end

--- The states of the entities that have a tile, or decide whether one shows.
---@private
---@param all_states table "All entity states indexed by entity ID"
---@return table "Entity states indexed by entity ID"
function HADashboardDialog:_tileStates(all_states)
    local states = {}
    for entity_id in pairs(self:_entityIds()) do
        states[entity_id] = all_states[entity_id]
    end
    -- The Calendar page shows every calendar there is.
    for _, tile in ipairs(self.definition and self.definition.tiles or {}) do
        if tile.calendar and tile.calendar.all then
            for entity_id, state in pairs(all_states) do
                if HAUtil.domainOf(entity_id) == "calendar" then
                    states[entity_id] = state
                end
            end
        end
    end
    return states
end

--- Every calendar Home Assistant has, by name.
---@private
---@param entity_states table|nil "Entity states indexed by entity ID; default the ones shown"
---@return table "Entity IDs"
function HADashboardDialog:_allCalendars(entity_states)
    local states = entity_states or self.shown_states or {}
    local ids = {}
    for entity_id in pairs(states) do
        if HAUtil.domainOf(entity_id) == "calendar" then
            table.insert(ids, entity_id)
        end
    end
    table.sort(ids, function(a, b)
        local na, nb = HAUtil.entityName(states[a]):lower(), HAUtil.entityName(states[b]):lower()
        if na ~= nb then return na < nb end
        return a < b
    end)
    return ids
end

--- The calendars a calendar tile shows: its card's, or on the Calendar page all
--- of them but those hidden with its picker.
---@private
---@param tile table "A tile of the definition with `calendar`"
---@param entity_states table|nil "Entity states indexed by entity ID; default the ones shown"
---@return table "Entity IDs, in order"
function HADashboardDialog:_calendarIds(tile, entity_states)
    if not tile.calendar.all then
        return tile.calendar.entities or {}
    end
    local hidden = self.main.settings.data.hidden_calendars or {}
    local ids = {}
    for _, entity_id in ipairs(self:_allCalendars(entity_states)) do
        if not hidden[entity_id] then
            table.insert(ids, entity_id)
        end
    end
    return ids
end

--- The Calendar page's picker, as Home Assistant's: every calendar, a ✓ before
--- those shown; a tap shows or hides one, and the choice is kept.
---@private
function HADashboardDialog:_pickCalendars()
    local hidden = {}
    for entity_id, value in pairs(self.main.settings.data.hidden_calendars or {}) do
        hidden[entity_id] = value
    end
    local states = self.shown_states or {}
    local dialog
    local buttons = {}
    for _i, entity_id in ipairs(self:_allCalendars()) do -- not `_`: that's gettext
        local name = HAUtil.entityName(states[entity_id])
        table.insert(buttons, { {
            text = hidden[entity_id] and name or ("✓ " .. name),
            callback = function()
                UIManager:close(dialog)
                hidden[entity_id] = not hidden[entity_id] or nil
                self.main:saveHiddenCalendars(hidden)
                -- The month without it, or with its events once they're in; then the list again.
                self:_pageCalendar(self.calendar_offset or 0)
                self:_pickCalendars()
            end,
        } })
    end
    dialog = ButtonDialog:new {
        title = _("Calendars"),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- Redraw the tiles with the given states, then fetch icons they're missing.
---@private
---@param entity_states table "Entity states indexed by entity ID"
function HADashboardDialog:_showStates(entity_states)
    self.shown_states = entity_states
    self.shown_signature = statesSignature(entity_states)
    self.menu:setTiles(self:_buildTiles(entity_states))
    -- The more-info window on top shows the new state too.
    self:_refreshMoreInfo()
    self:_scheduleIconFetch()
end

--- Download the icons the tiles are missing, a moment after the dashboard has
--- been drawn, and redraw once they're there.
---@private
function HADashboardDialog:_scheduleIconFetch()
    if not next(self.missing_icons) or self.icon_fetch_task then
        return
    end
    self.icon_fetch_task = function()
        self.icon_fetch_task = nil
        if not self:_canPoll() then
            return -- tried again on the next refresh
        end
        local names = {}
        for name in pairs(self.missing_icons) do
            table.insert(names, name)
        end
        table.sort(names)
        if self.main.icons:fetch(names) > 0 and self.shown_states then
            self:_showStates(self.shown_states) -- the tiles, and the more-info window if open
        end
    end
    UIManager:scheduleIn(1, self.icon_fetch_task)
end

--- The best icon available now for an entity's tile, noting better ones still to fetch.
---@private
---@param entity table|nil "Entity state object from the Home Assistant API; nil for a button without one"
---@param tile table "The tile of the definition, with the icon set on the card"
---@return string
function HADashboardDialog:_tileIcon(entity, tile)
    local candidates
    if entity then
        candidates = self.main.icons:candidatesFor(entity)
    elseif tile.action.navigate then
        candidates = { "mdi:arrow-right-circle" }
    else
        -- The icon of the domain whose action it runs (a script's, a scene's), else a button.
        candidates = { HAUtil.entityIconCandidates({ entity_id = tile.action.domain .. ".button" })[4],
            "mdi:gesture-tap-button" }
    end
    local preferred = { tile.icon }
    for i = 1, HAUtil.ICON_CANDIDATES do
        preferred[i + 1] = candidates[i]
    end
    local icon, missing = self.main.icons:resolve(preferred)
    for _, name in ipairs(missing) do
        self.missing_icons[name] = true
    end
    return icon
end

--- Run a tapped tile's action now when connected, or else once the network is back,
--- instead of failing with "host not found" (e.g. right after waking up).
--- Uses KOReader's runWhenConnected, not runWhenOnline: that one checks a public
--- host, and while connected without internet it reconnects and drops the action,
--- while Home Assistant is usually on the local network.
---@private
---@param run function
function HADashboardDialog:_whenConnected(run)
    if NetworkMgr:isConnected() then
        run()
        return
    end
    if NetworkMgr.pending_connectivity_check then
        -- Wi-Fi is already being restored (after waking). Wait for NetworkConnected
        -- rather than letting KOReader ask to turn on Wi-Fi again.
        self:_setPendingAction(run)
        self:_showNetworkWarning()
        return
    end
    -- Wi-Fi is off: KOReader turns it on (or asks to, per its settings) and then runs it.
    NetworkMgr:runWhenConnected(function()
        if not self.closed then
            run()
        end
    end)
end

--- Remember the action to run on NetworkConnected, replacing an earlier one. It's
--- forgotten after pending_action_timeout: a light switching long after the tap
--- would be a surprise.
---@private
---@param run function|nil "nil forgets the pending action"
function HADashboardDialog:_setPendingAction(run)
    self.pending_action = run
    self.pending_action_task = cancelTask(self.pending_action_task)
    if run then
        self.pending_action_task = function()
            self.pending_action_task = nil
            self.pending_action = nil
        end
        UIManager:scheduleIn(self.pending_action_timeout, self.pending_action_task)
    end
end

--- A tile (or its icon) was tapped: ask first when the card wants a
--- confirmation, then open more-info, or run the action as soon as there's a network.
---@private
---@param action table "A tile's action or icon_action"
---@param name string "The name the tile shows"
function HADashboardDialog:_tapTile(action, name)
    local function run()
        if action.more_info then
            self:_showMoreInfo(action.entity_id, name)
            return
        end
        self:_whenConnected(function()
            self:_runAction(action)
        end)
    end
    if not action.confirm then
        run()
        return
    end
    UIManager:show(ConfirmBox:new {
        text = type(action.confirm) == "string" and action.confirm
            or T(_("Run the action of %1?"), name),
        ok_callback = run,
    })
end

--- Run a tile's tap action and show the states Home Assistant sends back.
---@private
---@param action table "{ toggle = true, entity_id }, { domain, service, data } or { navigate = { url_path, view } }"
function HADashboardDialog:_runAction(action)
    if action.navigate then
        -- To a view of this or another dashboard, as chosen with the menu icon.
        self.main:chooseView(action.navigate.url_path, action.navigate.view)
        return
    end
    local entity_states = self.shown_states or {}
    local domain, service, data = action.domain, action.service, action.data
    if action.toggle then
        local entity = entity_states[action.entity_id]
        domain, service, data = HALovelace.toggleCall(action.entity_id, entity and entity.state)
    end
    local changed, err = self.main.client:callService(domain, service, data)
    if changed == nil then
        self:_showError(T(_("Couldn't run %1: %2"), service, err or _("Unspecified error")))
        return
    end
    if type(changed) == "table" then
        -- Home Assistant returns every state the service changed, which can include
        -- entities that aren't on the dashboard; only update the tiles we show.
        for _, state in ipairs(changed) do
            if state.entity_id and entity_states[state.entity_id] then
                entity_states[state.entity_id] = state
            end
        end
    end
    -- A new picture it brought (the next track's artwork) shows right away too.
    local pictures = self:_pictureSources(entity_states)
    if #pictures > 0 then
        self.main.images:prepare(pictures)
    end
    self:_showStates(entity_states)
    -- And what the device reports a moment later.
    if self:_canPoll() then
        self.quick_polls = {}
        for i = 2, #self.after_action_polls do
            self.quick_polls[i - 1] = self.after_action_polls[i]
        end
        cancelTask(self.poll_task)
        UIManager:scheduleIn(self.after_action_polls[1], self.poll_task)
    end
end

--- Show an entity's state and attributes, as a stand-in for Home Assistant's more-info.
---@private
---@param entity table "Entity state object from the Home Assistant API"
---@param name string "The name the tile shows"
function HADashboardDialog:_showDetails(entity, name)
    self:_showMoreInfo(entity.entity_id, name)
end

--- The menu icon: choose another view of this dashboard, or another dashboard.
---@private
function HADashboardDialog:_chooseView()
    local dialog
    local buttons = {}
    local definition = self.definition
    for _i, view in ipairs(definition and definition.views or {}) do -- not `_`: that's gettext
        local title = view.title or T(_("View %1"), view.index)
        table.insert(buttons, { {
            text = view.key == definition.view and ("✓ " .. title) or title,
            callback = function()
                UIManager:close(dialog)
                self.main:chooseView(definition.url_path, view.key)
            end,
        } })
    end
    table.insert(buttons, { {
        text = _("Other dashboard…"),
        callback = function()
            UIManager:close(dialog)
            self:_whenConnected(function() self:_chooseDashboard() end)
        end,
    } })
    dialog = ButtonDialog:new {
        title = _("Show"),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- Choose one of the user's dashboards in Home Assistant; its first view shows.
---@private
function HADashboardDialog:_chooseDashboard()
    local dashboards, err = self.main.client:getDashboards()
    if not dashboards then
        self:_showError(T(_("Couldn't load the dashboards: %1"), err or _("Unspecified error")))
        return
    end
    local current = self.main.settings.data.dashboard or "lovelace"
    local dialog
    local buttons = {}
    for _i, dashboard in ipairs(dashboards) do -- not `_`: that's gettext
        -- Home Assistant's default dashboard has no title of its own.
        local title = dashboard.calendar and _("Calendar") or dashboard.title or _("Overview")
        table.insert(buttons, { {
            text = dashboard.url_path == current and ("✓ " .. title) or title,
            callback = function()
                UIManager:close(dialog)
                local url_path = dashboard.url_path ~= "lovelace" and dashboard.url_path or nil
                self.main:chooseView(url_path, nil)
            end,
        } })
    end
    dialog = ButtonDialog:new {
        title = _("Dashboard"),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- The menu item for one tile of the definition.
---@private
---@param tile table "A tile of the definition"
---@param entity_states table "Entity states indexed by entity ID"
---@return table "A tile for TileGridMenu"
function HADashboardDialog:_menuTile(tile, entity_states)
    -- An entity Home Assistant doesn't have (any more) shows as unavailable.
    -- A button without an entity has a name of its own, and no state or details.
    local entity = tile.entity_id and (entity_states[tile.entity_id]
        or { entity_id = tile.entity_id, state = HAUtil.State.UNAVAILABLE, attributes = {} })
    local name = tile.name or HAUtil.entityName(entity)
    if tile.picture then
        return self:_pictureTile(tile, entity, entity_states)
    end
    local item = {
        span = tile.span,
        vertical = tile.vertical,
        -- A hidden name is still the tile's name, e.g. in a confirmation.
        show_name = not tile.hide_name,
        icon = not tile.hide_icon and self:_tileIcon(entity, tile) or nil,
        top_text = name,
        bottom_text = entity and not tile.hide_state and (tile.attribute
            and self.main.states:attributeText(entity, tile.attribute, tile.unit)
            or self.main.states:text(entity, tile.unit)) or nil,
        callback = function()
            if tile.action then
                self:_tapTile(tile.action, name)
            end
        end,
        -- A tile card's icon that does something of its own (toggles a light, runs a
        -- scene) sits on a disc, as in Home Assistant, where it's a button.
        icon_callback = tile.icon_action and function()
            self:_tapTile(tile.icon_action, name)
        end or nil,
        icon_circle = tile.icon_action ~= nil,
        hold_callback = entity and function()
            self:_showDetails(entity, name)
        end or nil,
        feature_buttons = entity and self:_featureButtons(tile, entity) or nil,
    }
    for _i, feature in ipairs(entity and tile.features or {}) do
        if feature.type == "light-brightness" then
            item.level_bar = self:_brightnessBar(entity)
        end
    end
    if tile.media and entity and HAUtil.domainOf(entity.entity_id) == "media_player" then
        item.media = self:_media(entity, name)
    end
    local is_climate = entity and HAUtil.domainOf(entity.entity_id) == "climate"
    if tile.thermostat and is_climate then
        item.thermostat = self:_thermostat(entity)
    end
    for _i, feature in ipairs(is_climate and tile.features or {}) do
        if feature.type == "target-temperature" then
            item.temperature_bar = self:_climate(entity)
        end
    end
    if tile.switch and entity then
        -- As Home Assistant's: on unless off (or closed), gray while unavailable;
        -- a tap on it toggles, whatever the tile's own tap does.
        local state = entity.state
        item.switch = state ~= "off" and state ~= "closed" and state ~= HAUtil.State.UNAVAILABLE
            and state ~= HAUtil.State.UNKNOWN
        item.switch_enabled = state ~= HAUtil.State.UNAVAILABLE
        item.switch_callback = function()
            self:_whenConnected(function()
                self:_runAction({ toggle = true, entity_id = tile.entity_id })
            end)
        end
    end
    -- A sensor card's graph, or a tile card's trend graph: for a number only. Such a
    -- tile looks like Home Assistant's sensor card: the name, the value large with
    -- its unit small, the icon on the right and the graph below.
    item.graph = tile.graph and entity
        and self:_graph({ { entity_id = tile.entity_id } }, { hours = tile.graph.hours }, entity_states) or nil
    if item.graph then
        item.graph.points, item.graph.limits = tile.graph.points, tile.graph.limits
    end
    if item.graph then
        item.large_value = true
        if not tile.hide_state then
            local value, unit = select(2, self.main.states:text(entity, tile.unit))
            item.bottom_text, item.unit = value or item.bottom_text, unit
        end
    end
    return item
end

--- A light's brightness bar: filled up to its brightness; tapping one of its
--- steps sets that brightness. Gray when the light can't be dimmed. nil for
--- something that isn't a light.
---@private
---@param entity table
---@return table|nil "{ count, position, enabled, callback }"
function HADashboardDialog:_brightnessBar(entity)
    local level, dimmable = HALovelace.brightnessLevel(entity)
    if not level then
        return nil
    end
    return {
        count = HALovelace.BRIGHTNESS_LEVELS,
        position = level,
        enabled = dimmable and entity.state ~= HAUtil.State.UNAVAILABLE,
        callback = function(i)
            local domain, service, data = HALovelace.brightnessCall(entity.entity_id, i, level)
            self:_whenConnected(function()
                self:_runAction({ domain = domain, service = service, data = data })
            end)
        end,
    }
end

--- Whether a switch for an entity is on: as Home Assistant's, on unless off
--- (or closed), unavailable or unknown.
local function switchOn(entity)
    local state = entity.state
    return state ~= "off" and state ~= "closed" and state ~= HAUtil.State.UNAVAILABLE and state ~= HAUtil.State.UNKNOWN
end

--- What the more-info window shows of an entity now (see MoreInfo).
---@private
---@param entity_id string
---@param name string|nil "The name its tile shows"
---@return table
function HADashboardDialog:_moreInfoSpec(entity_id, name)
    local entity_states = self.shown_states or {}
    local entity = entity_states[entity_id]
        or { entity_id = entity_id, state = HAUtil.State.UNAVAILABLE, attributes = {} }
    local states = self.main.states
    name = name or HAUtil.entityName(entity)
    self.missing_icons = self.missing_icons or {}
    local spec = {
        title = name,
        state = states:text(entity),
        attributes = states:attributeLines(entity),
    }
    local changed = HAUtil.parseTime(entity.last_changed)
    if changed then
        spec.changed = _("Last changed") .. ": " .. HAUtil.formatTime(changed)
    end
    local domain = HAUtil.domainOf(entity_id)
    local light_modes = domain == "light" and self:_lightModes(entity) or {}
    if domain == "climate" then
        spec.thermostat = self:_thermostat(entity)
    elseif domain == "media_player" then
        spec.media = self:_media(entity, name)
    else
        if #light_modes > 0 then
            spec.light = self:_lightControls(entity, light_modes)
            spec.state = spec.light.header or spec.state
        elseif HALovelace.hasSwitch(domain) then
            -- A tall switch, as Home Assistant's dialog has: the top half turns it on, the bottom half off.
            local function turn(service)
                return function()
                    self:_whenConnected(function()
                        -- A group's own services are homeassistant's, as Home Assistant's toggle does.
                        self:_runAction({ domain = domain == "group" and "homeassistant" or domain, service = service,
                            data = { entity_id = entity_id } })
                    end)
                end
            end
            spec.toggle = {
                on = switchOn(entity),
                enabled = entity.state ~= HAUtil.State.UNAVAILABLE,
                on_callback = turn("turn_on"),
                off_callback = turn("turn_off"),
            }
        end
        spec.buttons = {}
        if domain == "light" and #light_modes == 0 then
            -- A light without a slider still has its effects.
            table.insert(spec.buttons, self:_effectButton(entity))
        end
        for _i, button in ipairs(HALovelace.moreInfoButtons(entity)) do
            local icon, missing = self.main.icons:resolve({ button.icon })
            for _j, missing_name in ipairs(missing) do
                self.missing_icons[missing_name] = true
            end
            local action = { domain = button.domain, service = button.service, data = { entity_id = entity_id } }
            table.insert(spec.buttons, {
                icon = icon,
                enabled = not button.disabled,
                callback = function()
                    self:_whenConnected(function() self:_runAction(action) end)
                end,
            })
        end
    end
    if isNumeric(entity) then
        -- The last day, as Home Assistant's dialog shows a sensor's history.
        local source = { hours = 24 }
        self.main.history:prepare({ { entity_id = entity_id, hours = source.hours } })
        spec.graph = self:_graph({ { entity_id = entity_id, name = name } }, source, entity_states)
    end
    return spec
end

-- The icons of the light dialog's mode buttons, as Home Assistant's.
local LIGHT_MODE_ICONS = { brightness = "mdi:brightness-6", color_temp = "mdi:thermometer", color = "mdi:palette" }

--- What a light's slider can set on this screen: a hue only on a color screen.
---@private
function HADashboardDialog:_lightModes(entity)
    local modes = {}
    local color_screen = Screen.isColorEnabled and Screen:isColorEnabled()
    for _, mode in ipairs(HALovelace.lightModes(entity)) do
        if mode ~= "color" or color_screen then
            table.insert(modes, mode)
        end
    end
    return modes
end

--- A color for a hue, fully saturated.
local function hueColor(hue)
    local Blitbuffer = require("ffi/blitbuffer")
    local h = hue / 60
    local x = 1 - math.abs(h % 2 - 1)
    local rgb = ({ { 1, x, 0 }, { x, 1, 0 }, { 0, 1, x }, { 0, x, 1 }, { x, 0, 1 }, { 1, 0, x } })[math.floor(h) % 6 + 1]
    return Blitbuffer.ColorRGB32(math.floor(rgb[1] * 255), math.floor(rgb[2] * 255), math.floor(rgb[3] * 255), 0xFF)
end

--- A light's controls in the more-info window, as Home Assistant's: one big
--- slider for the mode chosen with the buttons under it (brightness, color
--- temperature or color), and a power button. The header shows the slider's value.
---@private
---@param entity table
---@param modes table "From _lightModes, not empty"
---@return table "{ mode, slider = { count, position, enabled, callback, step_colors }, buttons, header }"
function HADashboardDialog:_lightControls(entity, modes)
    local entity_id = entity.entity_id
    self.light_modes = self.light_modes or {}
    local mode = modes[1]
    for _, m in ipairs(modes) do
        if m == self.light_modes[entity_id] then mode = m end
    end
    local enabled = entity.state ~= HAUtil.State.UNAVAILABLE
    local function run(domain, service, data)
        self:_whenConnected(function()
            self:_runAction({ domain = domain, service = service, data = data })
        end)
    end
    local language = self.main.states:language()
    local controls = { mode = mode }
    if mode == "brightness" then
        local level = HALovelace.brightnessLevel(entity)
        controls.slider = { count = HALovelace.BRIGHTNESS_LEVELS, position = level, enabled = enabled,
            callback = function(i) run(HALovelace.brightnessCall(entity_id, i, level)) end }
        local brightness = entity.state == "on" and tonumber((entity.attributes or {}).brightness)
        if brightness then
            controls.header = HAUtil.formatNumber(math.floor(brightness / 255 * 100 + 0.5), nil, language)
                .. HAUtil.blankBeforeUnit("%", language) .. "%"
        end
    elseif mode == "color_temp" then
        local level, kelvin = HALovelace.colorTempLevel(entity)
        controls.slider = { count = HALovelace.COLOR_TEMP_LEVELS, position = level, enabled = enabled,
            callback = function(i) run(HALovelace.colorTempCall(entity, i)) end }
        if kelvin then
            controls.header = HAUtil.formatNumber(math.floor(kelvin + 0.5), nil, language) .. " K"
        end
    else
        local colors = {}
        for i = 1, HALovelace.HUE_LEVELS do
            colors[i] = hueColor(HALovelace.hueOf(i))
        end
        controls.slider = { count = HALovelace.HUE_LEVELS, position = HALovelace.hueLevel(entity), enabled = enabled,
            step_colors = colors, callback = function(i) run(HALovelace.hueCall(entity_id, i)) end }
    end
    -- Power, and a button per mode when there's a choice; the chosen one shaded.
    local function icon(name)
        local path, missing = self.main.icons:resolve({ name })
        for _, missing_name in ipairs(missing) do
            self.missing_icons[missing_name] = true
        end
        return path
    end
    controls.buttons = { {
        icon = icon("mdi:power"),
        enabled = enabled,
        callback = function()
            self:_whenConnected(function() self:_runAction({ toggle = true, entity_id = entity_id }) end)
        end,
    } }
    table.insert(controls.buttons, self:_effectButton(entity))
    if #modes > 1 then
        for _, m in ipairs(modes) do
            table.insert(controls.buttons, {
                icon = icon(LIGHT_MODE_ICONS[m]),
                enabled = true,
                selected = m == mode,
                callback = function()
                    self.light_modes[entity_id] = m
                    self:_refreshMoreInfo()
                end,
            })
        end
    end
    return controls
end

--- A light's effect button (a color loop, ...), as Home Assistant's dialog
--- has: it opens the list of its effects, and is filled while one is on. nil
--- for a light without effects.
---@private
---@param entity table
---@return table|nil "A button for TileGrid:featureBar"
function HADashboardDialog:_effectButton(entity)
    local effects, current = HALovelace.lightEffects(entity)
    if #effects == 0 then
        return nil
    end
    local icon, missing = self.main.icons:resolve({ "mdi:creation" })
    for _, missing_name in ipairs(missing) do
        self.missing_icons[missing_name] = true
    end
    return {
        icon = icon,
        enabled = entity.state ~= HAUtil.State.UNAVAILABLE,
        selected = current ~= nil and current ~= "off" and current ~= "None" or nil,
        callback = function() self:_chooseEffect(entity, effects, current) end,
    }
end

--- Choose a light's effect from its list, the current one checked; the light
--- gets it as soon as there's a network.
---@private
---@param entity table
---@param effects table "Effect names"
---@param current string|nil
function HADashboardDialog:_chooseEffect(entity, effects, current)
    local states = self.main.states
    local dialog
    local buttons = {}
    for _i, effect in ipairs(effects) do
        -- Its name as Home Assistant shows it (translated when it has a translation).
        local shown = { entity_id = entity.entity_id, attributes = { effect = effect,
            device_class = (entity.attributes or {}).device_class } }
        local name = states:attributeText(shown, "effect")
        table.insert(buttons, { {
            text = effect == current and ("✓ " .. name) or name,
            callback = function()
                UIManager:close(dialog)
                self:_whenConnected(function()
                    local domain, service, data = HALovelace.effectCall(entity.entity_id, effect)
                    self:_runAction({ domain = domain, service = service, data = data })
                end)
            end,
        } })
    end
    dialog = ButtonDialog:new {
        title = states:attributeName(entity, "effect"),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- Show the more-info window again with what's known now, e.g. after choosing a mode.
---@private
function HADashboardDialog:_refreshMoreInfo()
    if self.more_info then
        self.more_info.widget:update(self:_moreInfoSpec(self.more_info.entity_id, self.more_info.name))
    end
end

--- Open the more-info window for an entity; it follows the entity's state
--- until it's closed.
---@private
---@param entity_id string
---@param name string|nil
function HADashboardDialog:_showMoreInfo(entity_id, name)
    if self.more_info then
        UIManager:close(self.more_info.widget)
    end
    local info = { entity_id = entity_id, name = name }
    info.widget = MoreInfo:new {
        spec = self:_moreInfoSpec(entity_id, name),
        on_close = function()
            if self.more_info == info then
                self.more_info = nil
            end
        end,
    }
    self.more_info = info
    -- Without a refresh type it's only drawn in memory: the e-ink would show it
    -- piece by piece, as other parts of the screen are refreshed. Flashing, like
    -- KOReader's full-screen windows, so nothing of the dashboard stays behind.
    UIManager:show(info.widget, "flashui")
    -- Its buttons' icons may not be downloaded yet (e.g. a cover's arrows).
    self:_scheduleIconFetch()
end

--- What a media control card shows: the player's name, the title (else the
--- state, e.g. "Off"), the artist, the artwork if downloaded, how far it is,
--- and its buttons, each running its command as soon as there's a network.
---@private
---@param entity table "Entity state object from the Home Assistant API"
---@param name string
---@return table "{ name, title, description, artwork, progress, controls = { { icon, enabled, callback } } }"
function HADashboardDialog:_media(entity, name)
    local title, description = HALovelace.mediaText(entity)
    local now = os.time()
    local source = HAImages.source({ entity = entity.entity_id }, { [entity.entity_id] = entity }, now)
    local image = source and self.main.images:image(source.key)
    local playing = entity.state == "playing" or entity.state == "paused"
    local controls = {}
    for _, button in ipairs(HALovelace.mediaControls(entity)) do
        local icon, missing = self.main.icons:resolve({ button.icon })
        for _, missing_name in ipairs(missing) do
            self.missing_icons[missing_name] = true
        end
        local action = { domain = button.domain, service = button.service, data = { entity_id = entity.entity_id } }
        table.insert(controls, {
            icon = icon,
            enabled = true,
            callback = function()
                self:_whenConnected(function() self:_runAction(action) end)
            end,
        })
    end
    return {
        name = name,
        title = playing and title or self.main.states:text(entity),
        description = playing and description or nil,
        artwork = playing and image and { file = image.file, stamp = image.at } or nil,
        progress = playing and HALovelace.mediaProgress(entity, now) or nil,
        controls = controls,
    }
end

--- What a thermostat's dial or target temperature bar shows of a climate
--- entity (with targets set on the reader that aren't sent yet), and what a tap
--- on its buttons does.
---@private
---@param entity table "Entity state object from the Home Assistant API"
---@return table "{ targets, unit, format, enabled, on_change }"
function HADashboardDialog:_climate(entity)
    local states = self.main.states
    local unit = states:temperatureUnit()
    self.pending_climate = self.pending_climate or {}
    local targets = HAClimate.targets(entity, unit, self.pending_climate[entity.entity_id])
    local decimals = HAClimate.decimals(targets.step)
    return {
        targets = targets,
        unit = unit,
        format = function(value, with_unit)
            return states:temperatureText(value, decimals, with_unit)
        end,
        enabled = entity.state ~= HAUtil.State.UNAVAILABLE,
        on_change = function(values)
            self:_setTemperature(entity.entity_id, values)
        end,
    }
end

--- A thermostat card's dial: as _climate, with what it's doing, the current
--- temperature, and which end of a range the buttons change.
---@private
---@param entity table
---@return table
function HADashboardDialog:_thermostat(entity)
    local dial = self:_climate(entity)
    local states = self.main.states
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    -- What it's doing (heating, idle, ...) when it says, else its mode, as Home Assistant.
    dial.label = attributes.hvac_action ~= nil and entity.state ~= "off"
        and states:attributeText(entity, "hvac_action") or states:text(entity)
    dial.mode = entity.state
    if dial.targets.current then
        dial.current_text = states:temperatureText(dial.targets.current, 1, true)
        local icon, missing = self.main.icons:resolve({ "mdi:thermometer" })
        for _, name in ipairs(missing) do
            self.missing_icons[name] = true
        end
        dial.current_icon = icon
    end
    self.climate_selected = self.climate_selected or {}
    dial.selected = self.climate_selected[entity.entity_id] or "low"
    dial.on_select = function(which)
        self.climate_selected[entity.entity_id] = which
    end
    return dial
end

--- Set a climate entity's target temperature a moment after the last tap on
--- its buttons (HAClimate.DELAY_SECONDS), so a few taps make one service call;
--- until then its tiles show the new target.
---@private
---@param entity_id string
---@param values table "{ temperature } or { low, high }"
function HADashboardDialog:_setTemperature(entity_id, values)
    self.pending_climate[entity_id] = values
    self.climate_tasks = self.climate_tasks or {}
    cancelTask(self.climate_tasks[entity_id])
    local task
    task = function()
        self.climate_tasks[entity_id] = nil
        local domain, service, data = HAClimate.serviceCall(entity_id, values)
        local function send()
            if self.pending_climate[entity_id] == values then
                self.pending_climate[entity_id] = nil
            end
            if self.closed then
                -- Closed right after tapping: still set it, without showing anything.
                self.main.client:callService(domain, service, data)
            else
                self:_runAction({ domain = domain, service = service, data = data })
            end
        end
        if self.closed then
            send()
        else
            self:_whenConnected(send)
        end
    end
    self.climate_tasks[entity_id] = task
    UIManager:scheduleIn(HAClimate.DELAY_SECONDS, task)
end

--- The menu item for a picture card: the picture downloaded for it (none yet:
--- an empty box), with the name and state over it unless hidden.
---@private
---@param tile table "A tile of the definition, with `picture`"
---@param entity table|nil "Its entity's state, if it has an entity"
---@param entity_states table "Entity states indexed by entity ID"
---@return table "A tile for TileGridMenu"
function HADashboardDialog:_pictureTile(tile, entity, entity_states)
    local name = tile.name or (entity and HAUtil.entityName(entity)) or ""
    local source = HAImages.source(tile.picture, entity_states, os.time())
    local image = source and self.main.images:image(source.key)
    -- As tall as the card says, else as the picture itself, else 16:9.
    local ratio = tile.picture.aspect or (image and image.w and image.h and image.w > 0 and image.h / image.w)
        or 9 / 16
    -- A picture glance card's entities: icons on the picture, a tap runs the
    -- entity's action, a long-press shows its details.
    local icons = {}
    for _, glance in ipairs(tile.glance or {}) do
        local glance_entity = entity_states[glance.entity_id]
            or { entity_id = glance.entity_id, state = HAUtil.State.UNAVAILABLE, attributes = {} }
        local glance_name = glance.name or HAUtil.entityName(glance_entity)
        table.insert(icons, {
            icon = self:_tileIcon(glance_entity, glance),
            on = not OFF_STATES[glance_entity.state],
            toggle = glance.toggle,
            state = glance.show_state and self.main.states:text(glance_entity) or nil,
            callback = glance.action and function()
                self:_tapTile(glance.action, glance_name)
            end or nil,
            hold_callback = function()
                self:_showDetails(glance_entity, glance_name)
            end,
        })
    end
    return {
        span = tile.span,
        top_text = name,
        show_name = not tile.hide_name,
        bottom_text = entity and not tile.hide_state and self.main.states:text(entity) or nil,
        picture = { file = image and image.file, stamp = image and image.at, ratio = ratio, icons = icons },
        callback = function()
            if tile.action then
                self:_tapTile(tile.action, name)
            end
        end,
        hold_callback = entity and function()
            self:_showDetails(entity, name)
        end or nil,
    }
end

--- The buttons of a tile card's features (a vacuum's commands), for its entity's
--- current state. A tapped button runs its command as soon as there's a network.
---@private
---@param tile table "A tile of the definition"
---@param entity table "Entity state object from the Home Assistant API"
---@return table|nil "{ { icon, enabled, callback } }, or nil without features"
function HADashboardDialog:_featureButtons(tile, entity)
    if not tile.features then
        return nil
    end
    local buttons = {}
    for _, feature in ipairs(tile.features) do
        for _, button in ipairs(HALovelace.featureButtons(feature, entity)) do
            local icon, missing = self.main.icons:resolve({ button.icon })
            for _, name in ipairs(missing) do
                self.missing_icons[name] = true
            end
            local action = { domain = button.domain, service = button.service, data = { entity_id = entity.entity_id } }
            table.insert(buttons, {
                icon = icon,
                enabled = not button.disabled,
                callback = function()
                    self:_whenConnected(function() self:_runAction(action) end)
                end,
            })
        end
    end
    return #buttons > 0 and buttons or nil
end

--- A title row's icon, once it's on the device. Until then the title shows without
--- one (not with a stand-in, as tiles do), and the icon is fetched.
---@private
---@param name string|nil "The heading's icon, e.g. mdi:sofa"
---@return string|nil
function HADashboardDialog:_headingIcon(name)
    if not name then
        return nil
    end
    local icon, missing = self.main.icons:resolve({ name })
    for _, missing_name in ipairs(missing) do
        self.missing_icons[missing_name] = true
    end
    return icon == name and icon or nil
end

--- The tiles for the menu, in the dashboard's order, with its title rows and
--- section starts (see TileLayout).
---@private
---@param entity_states table "Entity states indexed by entity ID"
---@return table "Items for TileGridMenu"
function HADashboardDialog:_buildTiles(entity_states)
    local items = {}
    self.missing_icons = {}
    -- Cards and sections show only while their visibility conditions hold.
    local env = { states = entity_states, user_id = self.main.user_id, screen_width = self:_screenWidth() }
    for _, tile in ipairs(self.definition and self.definition.tiles or {}) do
        local visible = HALovelace.isVisible(tile, env)
        if visible and (tile.heading or tile.section or tile.row_break) then
            table.insert(items, { heading = tile.heading, icon = self:_headingIcon(tile.icon),
                section = tile.section, row_break = tile.row_break })
        elseif visible and tile.calendar then
            table.insert(items, self:_calendarTile(tile))
        elseif visible and tile.history then
            -- A history graph card: only when one of its entities is a number.
            local graph = self:_graph(tile.history.entities, tile.history, entity_states)
            if graph then
                graph.legend = tile.history.legend ~= false and #graph.series > 1
                table.insert(items, { span = tile.span, top_text = tile.name, graph_card = graph })
            end
        elseif visible then
            table.insert(items, self:_menuTile(tile, entity_states))
        end
    end
    return items
end

return HADashboardDialog
