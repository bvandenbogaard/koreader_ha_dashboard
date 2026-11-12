--[[
"Add tile": every Home Assistant entity as a tile (icon, name and state), with
a Search tile first that filters them by name or entity ID. Tapping an entity
opens the tile settings for it; saving adds the tile and returns to the dashboard.

Icons: on opening, only the device type (domain) icons are downloaded, as there
are few of them; entities' own icons are downloaded for search results.
]]

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local HASearch = require("ha_search")
local HATileDialog = require("ha_tile_dialog")
local HAUtil = require("ha_util")
local TileGridMenu = require("tilemenu")
local _ = require("ha_gettext")
local T = require("ffi/util").template
local logger = require("logger")

-- Search results whose own icon is downloaded; more would mean many downloads.
local OWN_ICONS_LIMIT = 48

---@class HAAddTileDialog
---@field main HADashboard "The plugin: client and icons"
---@field on_saved function "Called with the tile to save"
---@field states table|nil "All entity states, indexed by entity ID"
---@field menu any "The tile view"
local HAAddTileDialog = {}
HAAddTileDialog.__index = HAAddTileDialog

--- Load the entities and show them as tiles.
---@param main HADashboard "The plugin: client and icons"
---@param on_saved function "Called with the tile to save"
---@return HAAddTileDialog
function HAAddTileDialog:new(main, on_saved)
    local obj = setmetatable({
        main = main,
        on_saved = on_saved,
    }, self)
    obj:_load()
    return obj
end

--- Show "Loading…" while running `work`.
---@private
local function whileLoading(work)
    local loading = InfoMessage:new { text = _("Loading…") }
    UIManager:show(loading)
    UIManager:forceRePaint()
    work()
    UIManager:close(loading)
end

--- Load all entity states, download the device type icons, and show the tiles.
---@private
function HAAddTileDialog:_load()
    local loading = InfoMessage:new { text = _("Loading…") }
    UIManager:show(loading)

    -- In the next UI tick, so "Loading…" shows while the requests run.
    UIManager:scheduleIn(0, function()
        local states, err = self.main.client:getAllStates()
        if not states then
            UIManager:close(loading)
            UIManager:show(InfoMessage:new {
                text = T(_("Error loading states: %1"), err or _("Unspecified error")),
                timeout = 3,
            })
            return
        end
        self.states = states
        local entities = HAUtil.filterEntities(states, "")
        self:_fetchIcons(entities, 0)
        UIManager:close(loading)
        self:_show(entities)
    end)
end

--- Download the icons the given entities need: the device type icons of all of
--- them (shared by many, so few), and the entities' own icons for the first
--- `own_limit` of them.
---@private
---@param entities table "Entity states"
---@param own_limit number
function HAAddTileDialog:_fetchIcons(entities, own_limit)
    local names, seen = {}, {}
    for i, entity in ipairs(entities) do
        local candidates = self.main.icons:candidatesFor(entity)
        for j = (i <= own_limit and 1 or 2), HAUtil.ICON_CANDIDATES do
            local name = candidates[j]
            if name and not seen[name] then
                seen[name] = true
                table.insert(names, name)
            end
        end
    end
    self.main.icons:fetch(names)
end

--- The tiles: Search first, then the given entities.
---@private
---@param entities table "Entity states, in the order to show"
---@return table
function HAAddTileDialog:_tilesFor(entities)
    local tiles = {
        {
            icon = "appbar.search",
            top_text = _("Search"),
            bottom_text = "",
            callback = function() self:_search() end,
        },
    }
    for _, entity in ipairs(entities) do
        table.insert(tiles, {
            icon = (self.main.icons:resolve(self.main.icons:candidatesFor(entity))),
            top_text = HAUtil.entityName(entity),
            bottom_text = HAUtil.formatState(entity),
            callback = function() self:_configure(entity) end,
        })
    end
    return tiles
end

--- Show the given entities, opening the view the first time.
---@private
---@param entities table
function HAAddTileDialog:_show(entities)
    if self.menu then
        self.menu.page = 1
        self.menu:setTiles(self:_tilesFor(entities))
        return
    end
    self.menu = TileGridMenu:new {
        title = _("Add tile"),
        tiles = self:_tilesFor(entities),
    }
    UIManager:show(self.menu)
end

--- Ask for a search word and show the matching entities; an empty search shows all.
---@private
function HAAddTileDialog:_search()
    HASearch.ask("light., kitchen", function(query)
        local results = HAUtil.filterEntities(self.states, query)
        if #results == 0 then
            UIManager:show(InfoMessage:new { text = T(_("No results for: %1"), query) })
            return
        end
        whileLoading(function() self:_fetchIcons(results, OWN_ICONS_LIMIT) end)
        self:_show(results)
    end)
end

--- Open the tile settings for an entity; saving adds the tile and closes this view.
---@private
---@param entity table "Entity state"
function HAAddTileDialog:_configure(entity)
    local domain = HAUtil.domainOf(entity.entity_id)
    local services, err = self.main.client:getServiceNames(domain)
    if not services then
        logger.err("HADashboard: failed to get services:", err)
    end
    HATileDialog:new({
        entity_id = entity.entity_id,
        name = HAUtil.entityName(entity),
        default_icon = (self.main.icons:resolve(self.main.icons:candidatesFor(entity, domain))),
        icons = self.main.icons,
    }, services, function(tile)
        -- Back to the dashboard, where the new tile now shows up.
        UIManager:close(self.menu)
        self.on_saved(tile)
    end)
end

return HAAddTileDialog
