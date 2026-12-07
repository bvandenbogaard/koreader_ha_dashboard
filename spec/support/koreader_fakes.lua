-- Fake KOReader modules for testing the dashboard's behaviour outside KOReader.
--
-- `install()` puts fresh fakes in package.loaded and returns them, so each test
-- starts clean. The fake UIManager keeps a virtual clock: scheduled tasks only
-- run when a test calls `UIManager:advance(seconds)`.

local Fakes = {}

local function newUIManager()
    local UIManager = {
        now = 0,
        tasks = {}, -- { time = ..., action = ... }
        shown = {}, -- widgets currently on screen, in order
    }

    function UIManager:show(widget)
        table.insert(self.shown, widget)
    end

    function UIManager:close(widget)
        for i = #self.shown, 1, -1 do
            if self.shown[i] == widget then
                table.remove(self.shown, i)
            end
        end
        if widget and widget.dismiss_callback then
            widget.dismiss_callback()
        end
    end

    function UIManager:isShown(widget)
        for _, shown in ipairs(self.shown) do
            if shown == widget then
                return true
            end
        end
        return false
    end

    function UIManager:scheduleIn(seconds, action)
        table.insert(self.tasks, { time = self.now + seconds, action = action })
    end

    function UIManager:unschedule(action)
        for i = #self.tasks, 1, -1 do
            if self.tasks[i].action == action then
                table.remove(self.tasks, i)
            end
        end
    end

    function UIManager:setDirty() end

    function UIManager:nextTick(action)
        self:scheduleIn(0, action)
    end

    --- Number of scheduled tasks, e.g. to check that polling doesn't pile up.
    function UIManager:taskCount()
        return #self.tasks
    end

    --- Move the clock forward and run every task that comes due, in time order.
    function UIManager:advance(seconds)
        local target = self.now + seconds
        while true do
            local next_index
            for i, task in ipairs(self.tasks) do
                if task.time <= target and (not next_index or task.time < self.tasks[next_index].time) then
                    next_index = i
                end
            end
            if not next_index then
                break
            end
            local task = table.remove(self.tasks, next_index)
            self.now = task.time
            task.action()
        end
        self.now = target
    end

    --- Popups (InfoMessages) on screen whose text contains `pattern` (plain text).
    function UIManager:popupsMatching(pattern)
        local found = {}
        for _, widget in ipairs(self.shown) do
            if widget.text and widget.text:find(pattern, 1, true) then
                table.insert(found, widget)
            end
        end
        return found
    end

    return UIManager
end

--- A widget class whose instances just keep the fields they were created with.
local function widgetClass()
    local Class = {}
    Class.__index = Class
    function Class:new(fields)
        return setmetatable(fields or {}, self)
    end
    return Class
end

--- Stand-in for TileGridMenu: records the tiles and title the dashboard shows.
local function newTileGridMenu()
    local Menu = widgetClass()
    function Menu:setTiles(tiles)
        self.tiles = tiles
        self.draws = (self.draws or 0) + 1
    end
    function Menu:setTitle(title)
        self.title = title
    end
    return Menu
end

--- Install fresh fakes. Returns them so tests can drive and inspect them.
---@return table "{ UIManager, NetworkMgr, TileGridMenu }"
function Fakes.install()
    local fakes = {
        UIManager = newUIManager(),
        NetworkMgr = { connected = true },
        TileGridMenu = newTileGridMenu(),
    }
    function fakes.NetworkMgr:isConnected()
        return self.connected
    end
    -- Real one: runs now when connected, else turns on Wi-Fi (or asks) and runs it after.
    -- Here the callback waits in `when_connected` for a test to run it.
    function fakes.NetworkMgr:runWhenConnected(callback)
        if self.connected then
            callback()
        else
            self.when_connected = callback
        end
    end

    package.loaded["ui/uimanager"] = fakes.UIManager
    package.loaded["ui/network/manager"] = fakes.NetworkMgr
    -- Popups keep what they were created with, so tests can find them on screen
    -- (UIManager:popupsMatching) and press their buttons.
    package.loaded["ui/widget/infomessage"] = widgetClass()
    package.loaded["ui/widget/buttondialog"] = widgetClass()
    package.loaded["ui/widget/confirmbox"] = widgetClass()
    package.loaded["ui/widget/textviewer"] = widgetClass()
    package.loaded["ui/widget/container/centercontainer"] = widgetClass()
    package.loaded["device"] = { screen = { getSize = function() return { w = 600, h = 800 } end } }
    package.loaded["tilemenu"] = fakes.TileGridMenu
    -- The more-info window keeps what it shows (`spec`), and the newest one after update().
    local MoreInfo = widgetClass()
    function MoreInfo:update(spec)
        self.spec = spec
    end
    package.loaded["moreinfo"] = MoreInfo
    package.loaded["logger"] = {
        dbg = function() end, info = function() end, warn = function() end, err = function() end,
    }
    package.loaded["ffi/util"] = {
        template = function(text, ...)
            local args = { ... }
            return (text:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
        end,
    }

    -- Load the plugin modules again, against these fakes.
    package.loaded["ha_dashboard_dialog"] = nil
    package.loaded["ha_client"] = nil
    package.loaded["ha_icons"] = nil
    package.loaded["ha_lovelace"] = nil
    -- KOReader's json module; dkjson (installed with busted) has the same encode/decode.
    package.loaded["json"] = require("dkjson")

    return fakes
end

return Fakes
