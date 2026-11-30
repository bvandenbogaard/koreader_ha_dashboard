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
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Screen = require("device").screen
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local HALovelace = require("ha_lovelace")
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
        self.main:saveDashboardCache(definition)
    end
    self.definition = definition
    self.menu:setTitle(titleOf(definition))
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
        -- Redrawing an unchanged dashboard only adds e-ink ghosting.
        if not (only_changes and self.shown_states and statesSignature(states) == self.shown_signature) then
            self:_showStates(states)
        end
    end

    -- The device may have gone to sleep or offline during the request.
    if self:_canPoll() then
        UIManager:scheduleIn(self.poll_interval, self.poll_task)
    end
end

--- The states of the entities that have a tile.
---@private
---@param all_states table "All entity states indexed by entity ID"
---@return table "Entity states indexed by entity ID"
function HADashboardDialog:_tileStates(all_states)
    local states = {}
    for _, tile in ipairs(self.definition and self.definition.tiles or {}) do
        states[tile.entity_id] = all_states[tile.entity_id]
    end
    return states
end

--- Redraw the tiles with the given states, then fetch icons they're missing.
---@private
---@param entity_states table "Entity states indexed by entity ID"
function HADashboardDialog:_showStates(entity_states)
    self.shown_states = entity_states
    self.shown_signature = statesSignature(entity_states)
    self.menu:setTiles(self:_buildTiles(entity_states))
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
            self.menu:setTiles(self:_buildTiles(self.shown_states))
        end
    end
    UIManager:scheduleIn(1, self.icon_fetch_task)
end

--- The best icon available now for an entity's tile, noting better ones still to fetch.
---@private
---@param entity table "Entity state object from the Home Assistant API"
---@param chosen string|nil "Icon set on the card"
---@return string
function HADashboardDialog:_tileIcon(entity, chosen)
    local candidates = self.main.icons:candidatesFor(entity)
    local preferred = { chosen }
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

--- A tile was tapped: ask first when the card wants a confirmation, then run its
--- action as soon as there's a network.
---@private
---@param tile table "A tile of the definition"
---@param name string "The name the tile shows"
function HADashboardDialog:_tapTile(tile, name)
    local function run()
        self:_whenConnected(function()
            self:_runAction(tile.action)
        end)
    end
    if not tile.action.confirm then
        run()
        return
    end
    UIManager:show(ConfirmBox:new {
        text = type(tile.action.confirm) == "string" and tile.action.confirm
            or T(_("Run the action of %1?"), name),
        ok_callback = run,
    })
end

--- Run a tile's tap action and show the states Home Assistant sends back.
---@private
---@param action table "{ toggle = true, entity_id } or { domain, service, data }"
function HADashboardDialog:_runAction(action)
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
    self:_showStates(entity_states)
end

--- Show an entity's state and attributes, as a stand-in for Home Assistant's more-info.
---@private
---@param entity table "Entity state object from the Home Assistant API"
---@param name string "The name the tile shows"
function HADashboardDialog:_showDetails(entity, name)
    UIManager:show(TextViewer:new {
        title = name,
        text = HAUtil.entityDetails(entity),
    })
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
        local title = dashboard.title or _("Overview")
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

--- The tiles for the menu, in the dashboard's order.
---@private
---@param entity_states table "Entity states indexed by entity ID"
---@return table "Tiles for TileGridMenu"
function HADashboardDialog:_buildTiles(entity_states)
    local tiles = {}
    self.missing_icons = {}

    for _, tile in ipairs(self.definition and self.definition.tiles or {}) do
        -- An entity Home Assistant doesn't have (any more) shows as unavailable.
        local entity = entity_states[tile.entity_id]
            or { entity_id = tile.entity_id, state = HAUtil.State.UNAVAILABLE, attributes = {} }
        local name = tile.name or HAUtil.entityName(entity)
        table.insert(tiles, {
            icon = self:_tileIcon(entity, tile.icon),
            top_text = name,
            bottom_text = HAUtil.formatState(entity),
            callback = function()
                if tile.action then
                    self:_tapTile(tile, name)
                end
            end,
            hold_callback = function()
                self:_showDetails(entity, name)
            end,
        })
    end

    return tiles
end

return HADashboardDialog
