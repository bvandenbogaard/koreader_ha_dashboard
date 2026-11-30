--[[
Home Assistant's own dashboards (its "Lovelace" configuration), turned into the
tiles the reader shows. The dashboard is made in Home Assistant's editor; the
reader shows the cards it can and counts the rest:

  tile, button, entity           one tile
  entities, glance               one tile per entity row
  grid, vertical-stack,          the cards inside, in order; sections of a
  horizontal-stack, sections     "sections" view too
  heading                        left out (only decoration)
  anything else                  counted as not shown

A tap runs the card's tap action when it's `toggle` or `perform-action` (or the
older `call-service`); other actions (more-info, navigate, ...) do nothing.
A tile card's tap defaults to more-info in Home Assistant, which the reader
can't show, so its icon's action is used instead, as tapping the icon toggles.

Only plain data comes out, so the result can be saved with the settings:
  dashboards: { { title, url_path } }
  views:      { { title, key, index } } key: the view's path, or else its position
  tiles:      { { entity_id, name, icon, action } }
  action:     { toggle = true, entity_id } (resolved by toggleCall when tapped),
              or { domain, service, data }; either with `confirm` (text or true)
]]

local HAUtil = require("ha_util")

local HALovelace = {}

local function set(list)
    local result = {}
    for _, item in ipairs(list) do result[item] = true end
    return result
end

-- Domains Home Assistant toggles on a tap by default (its frontend's DOMAINS_TOGGLE).
local TOGGLE_DOMAINS = set { "fan", "input_boolean", "light", "switch", "group", "automation", "humidifier", "valve" }
-- Domains "toggled" by running them, with the service that does.
local RUN_SERVICES = { button = "press", input_button = "press", scene = "turn_on", script = "turn_on" }
-- Card types that only hold other cards.
local CONTAINERS = set { "grid", "vertical-stack", "horizontal-stack" }

--- The dashboard panel's url_path to ask lovelace/config for: nil for the default.
---@param url_path string|nil
---@return string|nil
function HALovelace.configUrlPath(url_path)
    if url_path == "lovelace" then
        return nil
    end
    return url_path
end

--- The dashboards in Home Assistant's frontend panels (WebSocket get_panels),
--- the default one first, then by title. Home Assistant leaves out admin-only
--- ones for other users.
---@param panels table "get_panels result: { key = { component_name, url_path, title, ... } }"
---@return table "{ { title, url_path } }; title is nil for the default dashboard without one"
function HALovelace.dashboards(panels)
    local dashboards = {}
    for _, panel in pairs(type(panels) == "table" and panels or {}) do
        if type(panel) == "table" and panel.component_name == "lovelace" and type(panel.url_path) == "string" then
            table.insert(dashboards, {
                url_path = panel.url_path,
                title = type(panel.title) == "string" and panel.title or nil,
            })
        end
    end
    table.sort(dashboards, function(a, b)
        if (a.url_path == "lovelace") ~= (b.url_path == "lovelace") then
            return a.url_path == "lovelace"
        end
        return (a.title or a.url_path):lower() < (b.title or b.url_path):lower()
    end)
    return dashboards
end

--- Whether Home Assistant generates the dashboard itself ("strategy"): then it has no cards to show.
---@param config table "lovelace/config result"
---@return boolean
function HALovelace.isGenerated(config)
    return type(config) ~= "table" or config.strategy ~= nil or type(config.views) ~= "table"
end

--- The dashboard's views.
---@param config table "lovelace/config result"
---@return table "{ { title, key, index } }; title is nil when the view has none, index is its position"
function HALovelace.views(config)
    local views = {}
    for i, view in ipairs(type(config) == "table" and type(config.views) == "table" and config.views or {}) do
        if type(view) == "table" then
            table.insert(views, {
                title = type(view.title) == "string" and view.title ~= "" and view.title or nil,
                key = type(view.path) == "string" and view.path ~= "" and view.path or i,
                index = i,
            })
        end
    end
    return views
end

--- A view by its key (see views), or else the first one.
---@param config table "lovelace/config result"
---@param key string|number|nil
---@return table|nil "The view's configuration"
---@return string|number|nil "Its key"
function HALovelace.findView(config, key)
    local views = HALovelace.views(config)
    local found = views[1]
    for _, view in ipairs(views) do
        if view.key == key then
            found = view
            break
        end
    end
    if found then
        return config.views[found.index], found.key
    end
end

--- A card's action as the reader runs it, or nil for one it can't (or none).
---@param action any "A Home Assistant action config, e.g. { action = "toggle" }"
---@param entity_id string|nil "The card's entity, which toggle acts on"
---@return table|nil
function HALovelace.toAction(action, entity_id)
    if type(action) ~= "table" then
        return nil
    end
    local result
    if action.action == "toggle" then
        if type(entity_id) ~= "string" then
            return nil
        end
        result = { toggle = true, entity_id = entity_id }
    elseif action.action == "perform-action" or action.action == "call-service" then
        local name = type(action.perform_action) == "string" and action.perform_action or action.service
        local domain, service
        if type(name) == "string" then
            domain, service = name:match("^([%w_]+)%.([%w_]+)$")
        end
        if not domain then
            return nil
        end
        local data = {}
        local source = type(action.data) == "table" and action.data
            or type(action.service_data) == "table" and action.service_data or {}
        for k, v in pairs(source) do data[k] = v end
        -- The REST API takes the target (entity_id, device_id, area_id, ...) in the data.
        for k, v in pairs(type(action.target) == "table" and action.target or {}) do data[k] = v end
        result = { domain = domain, service = service, data = next(data) and data or nil }
    else
        return nil
    end
    local confirmation = action.confirmation
    if confirmation == true or type(confirmation) == "table" then
        result.confirm = type(confirmation) == "table" and type(confirmation.text) == "string"
            and confirmation.text or true
    end
    return result
end

--- The service call a toggle action makes, from the entity's current state.
---@param entity_id string
---@param state string|nil "The entity's state now, e.g. "locked""
---@return string "domain"
---@return string "service"
---@return table "data"
function HALovelace.toggleCall(entity_id, state)
    local domain = HAUtil.domainOf(entity_id)
    local data = { entity_id = entity_id }
    if RUN_SERVICES[domain] then
        return domain, RUN_SERVICES[domain], data
    elseif domain == "group" then
        return "homeassistant", "toggle", data
    elseif domain == "lock" then
        return domain, state == "locked" and "unlock" or "lock", data
    end
    return domain, "toggle", data
end

local function isAction(action, kind)
    return type(action) == "table" and action.action == kind
end

--- The action Home Assistant gives a tile card's icon by default.
local function tileIconDefault(domain)
    if TOGGLE_DOMAINS[domain] or (RUN_SERVICES[domain] and domain ~= "script") then
        return { action = "toggle" }
    end
end

--- A tile from a card or entity row with an entity, or nil when it has none.
local function tileFrom(config, tap_action)
    local entity_id = config.entity
    if type(entity_id) ~= "string" or not HAUtil.domainOf(entity_id) then
        return nil
    end
    -- Newer Home Assistant versions also allow a name made of parts; then the entity's own is used.
    local name = type(config.name) == "string" and config.name ~= "" and config.name or nil
    local icon = type(config.icon) == "string" and config.icon:match("^[%w_-]+:[%w_-]+$") and config.icon or nil
    return {
        entity_id = entity_id,
        name = name,
        icon = icon,
        action = HALovelace.toAction(tap_action, entity_id),
    }
end

--- The tap action of an entities/glance row. A row of something that toggles
--- (or runs) has a switch or button in Home Assistant; the tile toggles it then.
local function rowTapAction(row, card_type)
    if type(row.tap_action) == "table" and not isAction(row.tap_action, "more-info") then
        return row.tap_action
    end
    local domain = HAUtil.domainOf(row.entity)
    if card_type == "entities" and (TOGGLE_DOMAINS[domain] or RUN_SERVICES[domain]) then
        return { action = "toggle" }
    end
end

local addCards -- recursive

--- Add the tiles of one card; returns how many cards couldn't be shown.
local function addCard(card, tiles)
    if type(card) ~= "table" then
        return 0
    end
    local kind = card.type
    if CONTAINERS[kind] then
        return addCards(card.cards, tiles)
    elseif kind == "heading" then
        return 0
    elseif kind == "tile" then
        local tap = card.tap_action
        if type(tap) ~= "table" or tap.action == nil or isAction(tap, "more-info") then
            tap = type(card.icon_tap_action) == "table" and card.icon_tap_action
                or tileIconDefault(HAUtil.domainOf(card.entity))
        end
        local tile = tileFrom(card, tap)
        if tile then table.insert(tiles, tile) return 0 end
    elseif kind == "button" then
        local tap = card.tap_action
        if type(tap) ~= "table" then
            tap = TOGGLE_DOMAINS[HAUtil.domainOf(card.entity)] and { action = "toggle" } or nil
        end
        local tile = tileFrom(card, tap)
        if tile then table.insert(tiles, tile) return 0 end
    elseif kind == "entity" then
        local tile = tileFrom(card, card.tap_action)
        if tile then table.insert(tiles, tile) return 0 end
    elseif kind == "entities" or kind == "glance" then
        local shown = 0
        for _, row in ipairs(type(card.entities) == "table" and card.entities or {}) do
            if type(row) == "string" then
                row = { entity = row }
            end
            -- Rows without an entity (dividers, section titles, ...) are only decoration.
            if type(row) == "table" and row.entity then
                local tile = tileFrom(row, rowTapAction(row, kind))
                if tile then
                    table.insert(tiles, tile)
                    shown = shown + 1
                end
            end
        end
        if shown > 0 then return 0 end
    end
    return 1
end

addCards = function(cards, tiles)
    local skipped = 0
    for _, card in ipairs(type(cards) == "table" and cards or {}) do
        skipped = skipped + addCard(card, tiles)
    end
    return skipped
end

--- The tiles for one view, in the view's order, and how many cards aren't shown.
---@param view table "A view of the lovelace/config result"
---@return table "Tiles, see the header comment"
---@return number "Cards the reader can't show"
function HALovelace.viewTiles(view)
    local tiles = {}
    if type(view) ~= "table" or view.strategy ~= nil then
        return tiles, 0
    end
    local skipped = addCards(view.cards, tiles)
    -- A "sections" view: each section is a grid of cards.
    for _, section in ipairs(type(view.sections) == "table" and view.sections or {}) do
        if type(section) == "table" and section.cards then
            skipped = skipped + addCards(section.cards, tiles)
        elseif type(section) == "table" then
            skipped = skipped + 1
        end
    end
    return tiles, skipped
end

return HALovelace
