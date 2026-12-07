--[[
Home Assistant's own dashboards (its "Lovelace" configuration), turned into the
tiles the reader shows. The dashboard is made in Home Assistant's editor; the
reader shows the cards it can and counts the rest:

  tile, entity, light,                one tile with the entity's state
  humidifier, sensor, gauge,
  alarm-panel,
  weather-forecast, plant-status
  thermostat                          a tile with Home Assistant's dial and its
                                      plus and minus buttons, see HAClimate
  media-control                       a tile with the artwork, title, artist,
                                      controls and progress, see mediaControls
  picture, picture-entity             a still picture (picture-entity: with its
                                      name and state over it); a camera's is a
                                      snapshot, see HAImages
  button                              one tile; without an entity, or without
                                      show_state, a button without a state
  entities, glance, picture-glance    one tile per entity row; entities rows of
                                      type button and perform-action (or
                                      call-service) become buttons too; a
                                      picture glance card with a picture is one
                                      tile: its entities are icons on it
  calendar                            one wide tile with a month of its
                                      calendars' events, see HACalendar
  history-graph, statistics-graph     one wide tile with a graph of its numeric
                                      entities (a sensor card with graph: line
                                      also gets one, inside its tile)
  grid, vertical-stack,               the cards inside, in order; sections of a
  horizontal-stack, sections          "sections" view too
  heading                             a title row, with its icon if it has one
                                      (its badges are left out)
  anything else                       counted as not shown

A tap runs the card's tap action when it's `toggle`, `perform-action` (or the
older `call-service`), `navigate` to a view of a dashboard, or `more-info`,
which opens the reader's version of Home Assistant's more-info dialog; other
actions (url, assist, ...) do nothing. As in Home Assistant, a card about an
entity opens more-info when its card says nothing else, except what Home
Assistant toggles by default (a button card's light, an entities card's
switch, ...). A tile card's icon has an action of its own: toggling what turns
on and off, else more-info.

The layout follows the view's where it fits a small screen: heading cards (and
section titles, and an entities card's title) become title rows; in a sections
view, a card's width on its 12-column grid (grid_options.columns, or Home
Assistant's default for the card) becomes the tile's `span`, and the cards in a
horizontal stack or grid card share their row. Card heights aren't used.

Only plain data comes out, so the result can be saved with the settings:
  dashboards: { { title, url_path } }
  views:      { { title, key, index } } key: the view's path, or else its position
  tiles:      a list of tiles, { heading = text, icon } items (icon: the heading
              card's or an entities card's, if any), { section = true }
              items where a section starts and { row_break = true } items around
              cards that hold others (see TileLayout). Any of them can have
              `when`: lists of visibility conditions (of its card, conditional
              card or section) that must all hold for it to show. A tile is { entity_id, name, icon,
              action, hide_name, hide_icon, hide_state, span, vertical,
              switch (a switch that toggles the entity: an entities card's row
              of a light, switch, ..., or a tile card's toggle feature),
              thermostat (a thermostat card's dial), media (a media
              control card),
              features (see supportedFeatures), graph = { hours, points,
              limits = { min, max } } (points: how many averaged points; nil
              for one per 5 pixels) for a sensor
              card's graph or a tile card's trend graph, picture = { image,
              entity, state_images, state_entity, aspect } for a picture: a
              path (or URL), an entity whose picture it is (entity_picture),
              pictures by the state of state_entity, and its height for its
              width (aspect_ratio), see HAImages.source }, glance = a picture
              glance card's entities on its picture (see glanceIcons); a history graph card
              is { name = its title, history = { entities = { { entity_id,
              name } }, hours, legend }, span }, and a statistics graph card
              the same with history.statistics = { days, period, stat }; a
              calendar card is { name = its title, calendar = { entities =
              { entity_id, ... } }, span } (Home Assistant's Calendar page
              is { calendar = { all = true }, span }: every calendar); a
              button without an entity has no entity_id, but always a name (also
              when hidden: confirmations use it); span is its width in columns
              of 12; vertical puts its icon above its name

What a tile shows follows the card: a button card's show_name, show_icon and
show_state (state hidden by default), a tile card's hide_state, a glance card's
show_name, show_icon and show_state (and an entity's own show_state), and a
picture glance card's icons without names.
  action:     { toggle = true, entity_id } (resolved by toggleCall when tapped),
              { domain, service, data }, { navigate = { url_path, view } }, or
              { more_info = true, entity_id }; any of them with `confirm`
              (text or true). A tile card's tile also has `icon_action`.
]]

local HAUtil = require("ha_util")

local HALovelace = {}

-- Home Assistant's sections view lays cards out on a grid of 12 columns.
HALovelace.COLUMNS = 12
-- Tiles never get narrower than a quarter of the screen, so they stay readable and easy to tap.
HALovelace.MIN_SPAN = 3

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
-- Cards about one entity that the reader shows as a tile with its state, with
-- their default tap action in Home Assistant when the reader can do it.
local SINGLE_ENTITY_CARDS = {
    ["entity"] = false, ["light"] = "toggle", ["thermostat"] = false, ["humidifier"] = false,
    ["sensor"] = false, ["gauge"] = false, ["media-control"] = false, ["alarm-panel"] = false,
    ["picture-entity"] = false, ["weather-forecast"] = false, ["plant-status"] = false,
}
-- Domains whose entity has a picture of its own (entity_picture) a picture entity card shows.
local PICTURE_DOMAINS = set { "camera", "image", "person" }
-- Domains whose row in an entities card has a switch (Home Assistant's toggle entity row).
local SWITCH_DOMAINS = set { "automation", "fan", "group", "humidifier", "input_boolean", "light", "remote", "siren",
    "switch" }
-- Cards with a list of entity rows.
local ROW_CARDS = set { "entities", "glance", "picture-glance" }
-- Home Assistant's own pages, which a navigation path can lead to but aren't dashboards.
local PANELS = set {
    "config", "developer-tools", "history", "logbook", "map", "energy", "profile", "media-browser",
    "todo", "calendar", "hassio", "shopping-list", "auth", "onboarding",
}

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
        elseif type(panel) == "table" and panel.component_name == "calendar" then
            -- Home Assistant's Calendar page, in its sidebar: all calendars in a month.
            table.insert(dashboards, { url_path = HALovelace.CALENDAR_PANEL, calendar = true })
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

-- The url_path the reader uses for Home Assistant's Calendar page. A dashboard's
-- own url_path always has a hyphen in it, so it can't be the same.
HALovelace.CALENDAR_PANEL = "calendar"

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

--- A view by its key (see views), or else the first one. A key can also be a
--- view's number in a navigation path, which counts from 0: "1" is the second view.
---@param config table "lovelace/config result"
---@param key string|number|nil
---@return table|nil "The view's configuration"
---@return string|number|nil "Its key"
function HALovelace.findView(config, key)
    local views = HALovelace.views(config)
    local found = views[1]
    local number = type(key) == "string" and key:match("^%d+$") and tonumber(key) + 1
    for _, view in ipairs(views) do
        if view.key == key then
            found = view
            break
        end
        if view.index == number then
            found = view
        end
    end
    if found then
        return config.views[found.index], found.key
    end
end

--- Where a navigation path leads, when that's a dashboard (and maybe a view of it):
--- "/e-reader/bedside", "/lovelace/0", "/e-reader". nil for other pages.
---@param path any "The action's navigation_path"
---@return table|nil "{ url_path, view }: url_path nil for the default dashboard, view nil for its first"
function HALovelace.parseNavigation(path)
    if type(path) ~= "string" then
        return nil
    end
    path = path:gsub("[?#].*$", "")
    local dashboard, view = path:match("^/([%w_-]+)/?([%w_-]*)/?$")
    if not dashboard or PANELS[dashboard] then
        return nil
    end
    return {
        url_path = dashboard ~= "lovelace" and dashboard or nil,
        view = view ~= "" and view or nil,
    }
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
    elseif action.action == "navigate" then
        local target = HALovelace.parseNavigation(action.navigation_path)
        if not target then
            return nil
        end
        result = { navigate = target }
    elseif action.action == "more-info" then
        -- More info about the card's entity (or the one the action names).
        local target = type(action.entity) == "string" and action.entity or entity_id
        if type(target) ~= "string" then
            return nil
        end
        result = { more_info = true, entity_id = target }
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

local MORE_INFO = { action = "more-info" }

--- The action Home Assistant gives a tile card's icon by default.
local function tileIconDefault(domain)
    if TOGGLE_DOMAINS[domain] or (RUN_SERVICES[domain] and domain ~= "script") then
        return { action = "toggle" }
    end
    -- Nothing of its own (a sensor's): a tap on it is one on the tile.
    return { action = "none" }
end

local function plainName(name)
    -- Newer Home Assistant versions also allow a name made of parts; then the entity's own is used.
    return type(name) == "string" and name ~= "" and name or nil
end

local function plainIcon(icon)
    return type(icon) == "string" and icon:match("^[%w_-]+:[%w_-]+$") and icon or nil
end

--- A tile from a card or entity row with an entity, or nil when it has none.
--- Without a tap action, a tap opens more-info, as in Home Assistant.
local function tileFrom(config, tap_action)
    local entity_id = config.entity
    if type(entity_id) ~= "string" or not HAUtil.domainOf(entity_id) then
        return nil
    end
    return {
        entity_id = entity_id,
        name = plainName(config.name),
        icon = plainIcon(config.icon),
        action = HALovelace.toAction(type(tap_action) == "table" and tap_action or MORE_INFO, entity_id),
    }
end

--- A button without an entity (a button card or row with only an action), or
--- nil when its action is one the reader can't run: then it would do nothing.
local function buttonFrom(config, tap_action)
    local action = HALovelace.toAction(tap_action, nil)
    if not action then
        return nil
    end
    local name = plainName(config.name) or plainName(config.action_name)
    if not name then
        -- Home Assistant shows only the icon then; the reader needs some text.
        if action.navigate then
            name = action.navigate.view or action.navigate.url_path or "lovelace"
        else
            name = action.domain .. "." .. action.service
        end
    end
    return { name = name, icon = plainIcon(config.icon), action = action, hide_state = true }
end

--- The tap action of an entities/glance row. A row of something that toggles
--- (or runs) has a switch or button in Home Assistant; the tile toggles it then.
local function rowTapAction(row, card_type)
    if type(row.tap_action) == "table" then
        return row.tap_action
    end
    -- What has a switch toggles with it, and a tap opens more-info (the default);
    -- what has a button in Home Assistant runs when tapped.
    local domain = HAUtil.domainOf(row.entity)
    if card_type == "entities" and row.type == nil and SWITCH_DOMAINS[domain] then
        return nil
    end
    if card_type == "entities" and (TOGGLE_DOMAINS[domain] or RUN_SERVICES[domain] or row.type == "button") then
        return { action = "toggle" }
    end
end

--- The tile of an entities/glance row, or nil for decoration (dividers, section titles, ...).
local function rowTile(row, card_type)
    if type(row) == "string" then
        row = { entity = row }
    end
    if type(row) ~= "table" then
        return nil
    end
    if card_type == "entities" and (row.type == "perform-action" or row.type == "call-service") then
        -- The row's own fields make the action, as in the action config.
        return buttonFrom(row, {
            action = "perform-action",
            perform_action = row.perform_action or row.service,
            data = row.data or row.service_data,
            target = row.target,
            confirmation = row.confirmation,
        })
    end
    if row.entity then
        local tile = tileFrom(row, rowTapAction(row, card_type))
        if tile and card_type == "entities" and row.type == nil and SWITCH_DOMAINS[HAUtil.domainOf(row.entity)] then
            -- A switch instead of the state, as in Home Assistant.
            tile.switch, tile.hide_state = true, true
        end
        return tile
    end
end

--- A picture's height for its width, from a card's aspect_ratio: "16:9" (or
--- "16x9"), a width for a height of 1 ("1.78"), or a height in percent ("50%").
---@param value any
---@return number|nil
function HALovelace.aspectRatio(value)
    if type(value) == "number" then
        value = tostring(value)
    end
    if type(value) ~= "string" then
        return nil
    end
    local percent = tonumber(value:match("^%s*([%d.]+)%s*%%%s*$"))
    if percent then
        return percent > 0 and percent / 100 or nil
    end
    local w, h = value:match("^%s*([%d.]+)%s*[x:]%s*([%d.]+)%s*$")
    w, h = tonumber(w or value:match("^%s*([%d.]+)%s*$")), tonumber(h or 1)
    if w and h and w > 0 and h > 0 then
        return h / w
    end
end

--- An image the reader can download: a path on Home Assistant (/local/...) or a
--- URL. Media sources (media-source://...) aren't.
local function imagePath(image)
    if type(image) == "table" then
        image = image.media_content_id
    end
    if type(image) == "string" and (image:match("^/") or image:match("^https?://")) then
        return image
    end
end

--- A picture card's picture (picture, picture-entity or picture-glance), see the
--- header comment; nil when it has none the reader can show.
---@param card table
---@param entity_id string|nil "The card's entity: its state picks a state_image; a camera, image or person shows its own picture"
local function pictureOf(card, entity_id)
    local picture = { image = imagePath(card.image), aspect = HALovelace.aspectRatio(card.aspect_ratio) }
    local from_entity = card.camera_image or card.image_entity
    if type(from_entity) == "string" and HAUtil.domainOf(from_entity) then
        picture.entity = from_entity
    elseif entity_id and not picture.image and PICTURE_DOMAINS[HAUtil.domainOf(entity_id)] then
        picture.entity = entity_id
    end
    if type(card.state_image) == "table" and entity_id then
        local images = {}
        for state, path in pairs(card.state_image) do
            images[tostring(state)] = imagePath(path)
        end
        if next(images) then
            picture.state_images, picture.state_entity = images, entity_id
        end
    end
    if picture.image or picture.entity or picture.state_images then
        return picture
    end
end

--- A picture glance card's entities, as icons on its picture: as in Home
--- Assistant, what toggles (a light, switch, ...) toggles when tapped and goes
--- on the right; the others go after the title and do their tap action, if any.
---@param entities any "The card's entities"
---@return table "{ { entity_id, name, icon, action, show_state, toggle } }"
local function glanceIcons(entities)
    local icons = {}
    for _, row in ipairs(type(entities) == "table" and entities or {}) do
        if type(row) == "string" then
            row = { entity = row }
        end
        if type(row) == "table" and type(row.entity) == "string" and HAUtil.domainOf(row.entity) then
            local toggle = TOGGLE_DOMAINS[HAUtil.domainOf(row.entity)] == true
            local tap = row.tap_action
            if type(tap) ~= "table" then
                tap = toggle and { action = "toggle" } or MORE_INFO
            end
            table.insert(icons, {
                entity_id = row.entity,
                name = plainName(row.name),
                icon = plainIcon(row.icon),
                action = HALovelace.toAction(tap, row.entity),
                show_state = row.show_state == true or nil,
                toggle = toggle or nil,
            })
        end
    end
    return icons
end

--- A span rounded to whole columns of the 12-column grid, no narrower than MIN_SPAN.
local function clampSpan(span)
    return math.max(HALovelace.MIN_SPAN, math.min(HALovelace.COLUMNS, math.floor(span + 0.5)))
end

--- The width a card asks for itself in a sections view, if any: grid_options.columns
--- (a number, or "full"), or the older layout_options.grid_columns (in quarters).
local function configuredSpan(card)
    local options = type(card.grid_options) == "table" and card.grid_options or {}
    local layout = type(card.layout_options) == "table" and card.layout_options or {}
    if options.columns == "full" or layout.grid_columns == "full" then
        return HALovelace.COLUMNS
    elseif type(options.columns) == "number" then
        return options.columns
    elseif type(layout.grid_columns) == "number" then
        return layout.grid_columns * 3
    end
end

--- A card's width: the cell it fills inside a stack or grid card; else, in a
--- sections view, the width it asks for or Home Assistant's default for it; else
--- (other views have no widths) the default.
local function spanOf(card, ctx, default)
    if ctx.cell then
        return ctx.cell
    end
    return clampSpan(ctx.sized and configuredSpan(card) or default)
end

--- Home Assistant's default width of a button card: half, or a quarter when it
--- shows only its icon or only its name.
local function buttonSpan(card)
    local icon = card.show_icon ~= false
    local text = card.show_name ~= false or card.show_state == true
    return icon and text and 6 or 3
end

local addCards -- recursive

--- Which parts of a tile show, from a card's show_name and show_icon (shown
--- unless false) and whether its state shows. Only what's hidden is noted.
local function showParts(tile, show_name, show_icon, show_state)
    tile.hide_name = show_name == false or nil
    tile.hide_icon = show_icon == false or nil
    tile.hide_state = not show_state or nil
end

--- End the row, so a card that holds others has rows of its own, as it's a block
--- of its own in Home Assistant. Not inside a horizontal stack or grid card,
--- where the cards share a row.
local function rowBreak(out, ctx)
    if not ctx.in_row and out[#out] and not out[#out].row_break then
        table.insert(out, { row_break = true })
    end
end

--- Add a tile with its width (and whether its icon goes above its name).
local function addTile(out, tile, span, vertical)
    tile.span = span
    tile.vertical = vertical or nil
    table.insert(out, tile)
end

--- Add the tiles (and headings) of one card; returns how many cards couldn't be shown.
---@param ctx table "{ sized = in a sections view, cell = span to fill inside a stack or grid card,
---  in_row = inside a horizontal stack or grid card }"
local function addCard(card, out, ctx)
    if type(card) ~= "table" then
        return 0
    end
    local kind = card.type
    local tile, span
    if CONTAINERS[kind] then
        local cards = type(card.cards) == "table" and card.cards or {}
        local outer = spanOf(card, ctx, HALovelace.COLUMNS)
        local cell = outer
        if kind == "horizontal-stack" then
            cell = outer / math.max(#cards, 1)
        elseif kind == "grid" then
            -- A grid card has 3 columns unless it says otherwise.
            cell = outer / math.max(tonumber(card.columns) or 3, 1)
        end
        local inner = { sized = ctx.sized, cell = clampSpan(cell), in_row = kind ~= "vertical-stack" }
        rowBreak(out, ctx)
        local skipped = addCards(cards, out, inner)
        rowBreak(out, ctx)
        return skipped
    elseif kind == "heading" then
        if plainName(card.heading) then
            table.insert(out, { heading = card.heading, icon = plainIcon(card.icon) })
        end
        return 0
    elseif kind == "tile" then
        -- A tap opens more-info unless the card says otherwise; its icon toggles.
        tile = tileFrom(card, card.tap_action)
        span = spanOf(card, ctx, 6)
        if tile then
            local icon_tap = type(card.icon_tap_action) == "table" and card.icon_tap_action
                or tileIconDefault(HAUtil.domainOf(card.entity))
            tile.icon_action = HALovelace.toAction(icon_tap, card.entity)
            tile.hide_state = card.hide_state == true or nil
            tile.features = HALovelace.supportedFeatures(card.features)
            for _, feature in ipairs(tile.features or {}) do
                if feature.type == "trend-graph" then
                    tile.graph = { hours = feature.hours, points = feature.points }
                elseif feature.type == "toggle" then
                    tile.switch = true
                end
            end
            addTile(out, tile, span, card.vertical == true)
            return 0
        end
    elseif kind == "picture" then
        -- Only the picture; a tap runs its action, if any.
        local picture = pictureOf(card, nil)
        if picture then
            -- A name for a confirmation: its alt text, else its file's.
            local name = plainName(card.alt_text) or (picture.image or picture.entity or ""):match("([^/?]*)[^/]*$")
            addTile(out, { name = name, picture = picture,
                action = HALovelace.toAction(card.tap_action, nil), hide_name = true, hide_state = true },
                spanOf(card, ctx, HALovelace.COLUMNS))
            return 0
        end
    elseif kind == "picture-entity" and type(card.entity) == "string" and pictureOf(card, card.entity) then
        -- The picture with the entity's name and state over it (unless hidden).
        tile = tileFrom(card, card.tap_action)
        if tile then
            tile.picture = pictureOf(card, card.entity)
            tile.hide_name = card.show_name == false or nil
            tile.hide_state = card.show_state == false or nil
            addTile(out, tile, spanOf(card, ctx, HALovelace.COLUMNS))
            return 0
        end
    elseif kind == "button" then
        local tap = card.tap_action
        if type(tap) ~= "table" then
            tap = TOGGLE_DOMAINS[HAUtil.domainOf(card.entity)] and { action = "toggle" } or nil
        end
        tile = card.entity and tileFrom(card, tap) or buttonFrom(card, tap)
        if tile then
            -- A button card shows its entity's state only when asked to.
            showParts(tile, card.show_name, card.show_icon, card.show_state == true)
        end
        span = spanOf(card, ctx, buttonSpan(card))
    elseif SINGLE_ENTITY_CARDS[kind] ~= nil then
        local tap = card.tap_action
        if type(tap) ~= "table" and SINGLE_ENTITY_CARDS[kind] then
            tap = { action = SINGLE_ENTITY_CARDS[kind] }
        end
        tile = tileFrom(card, tap)
        span = spanOf(card, ctx, 6)
        if tile and kind == "entity" then
            -- An entity card can show one of the entity's attributes, and a unit of its own.
            tile.attribute = plainName(card.attribute)
            tile.unit = plainName(card.unit)
        elseif tile and kind == "media-control" then
            -- Artwork, title and controls: as in Home Assistant, as wide as the section.
            tile.media = true
            span = spanOf(card, ctx, HALovelace.COLUMNS)
        elseif tile and kind == "thermostat" then
            -- The dial is best wide: as in Home Assistant, the card is as wide as the section.
            tile.thermostat = true
            span = spanOf(card, ctx, HALovelace.COLUMNS)
        elseif tile and kind == "light" then
            -- A light card has a brightness slider in Home Assistant.
            tile.features = { { type = "light-brightness" } }
        elseif tile and kind == "sensor" and card.graph == "line" then
            -- A point per hour, or with detail 2 six (at least 10); limits: the
            -- lowest and highest value the graph shows at least.
            local hours = tonumber(card.hours_to_show) or HALovelace.DEFAULT_HOURS
            local limits = type(card.limits) == "table" and card.limits or {}
            tile.graph = { hours = hours, points = math.max(10, math.floor(hours * (card.detail == 2 and 6 or 1))),
                limits = { min = tonumber(limits.min), max = tonumber(limits.max) } }
        end
    elseif kind == "calendar" then
        -- A month of its calendars' events: as wide as the section, as in Home Assistant.
        local ids = {}
        for _, entry in ipairs(type(card.entities) == "table" and card.entities or {}) do
            local entity_id = type(entry) == "table" and entry.entity or entry
            if type(entity_id) == "string" and HAUtil.domainOf(entity_id) == "calendar" then
                table.insert(ids, entity_id)
            end
        end
        if #ids > 0 then
            addTile(out, { name = plainName(card.title), calendar = { entities = ids } },
                spanOf(card, ctx, HALovelace.COLUMNS))
            return 0
        end
    elseif kind == "history-graph" or kind == "statistics-graph" then
        -- One graph for its entities (the numeric ones are drawn, see the dashboard).
        local entities = {}
        for _, entry in ipairs(type(card.entities) == "table" and card.entities or {}) do
            local config = type(entry) == "string" and { entity = entry } or entry
            if type(config) == "table" and type(config.entity) == "string" and HAUtil.domainOf(config.entity) then
                table.insert(entities, { entity_id = config.entity, name = plainName(config.name) })
            end
        end
        if #entities > 0 then
            local history = { entities = entities, legend = card.hide_legend ~= true }
            if kind == "statistics-graph" then
                local days = tonumber(card.days_to_show) or HALovelace.DEFAULT_STATISTICS_DAYS
                history.hours = days * 24
                history.statistics = { days = days, period = HALovelace.statisticsPeriod(card.period),
                    stat = HALovelace.statisticsType(card.stat_types) }
            else
                history.hours = tonumber(card.hours_to_show) or HALovelace.DEFAULT_HOURS
            end
            addTile(out, { name = plainName(card.title), history = history }, spanOf(card, ctx, HALovelace.COLUMNS))
            return 0
        end
    elseif kind == "picture-glance" and pictureOf(card, type(card.entity) == "string" and card.entity or nil) then
        -- One tile: the picture, with the title and the entities' icons over its bottom.
        addTile(out, {
            name = plainName(card.title),
            hide_name = not plainName(card.title) or nil,
            hide_state = true,
            picture = pictureOf(card, type(card.entity) == "string" and card.entity or nil),
            glance = glanceIcons(card.entities),
            action = HALovelace.toAction(card.tap_action, nil),
        }, spanOf(card, ctx, HALovelace.COLUMNS))
        return 0
    elseif ROW_CARDS[kind] then
        local rows = type(card.entities) == "table" and card.entities or {}
        local outer = spanOf(card, ctx, HALovelace.COLUMNS)
        -- Rows of an entities card: two per row on a full-width card. A glance
        -- card's entities: side by side, icon above name, up to 5 to a row.
        local row_span, vertical = outer >= HALovelace.COLUMNS and 6 or outer, false
        if kind ~= "entities" then
            local columns = tonumber(card.columns) or math.min(math.max(#rows, 1), 5)
            row_span, vertical = clampSpan(outer / columns), true
        end
        local row_tiles = {}
        for _, row in ipairs(rows) do
            local row_tile = rowTile(row, kind)
            if row_tile then
                local show_state
                if type(row) == "table" then show_state = row.show_state end
                if kind == "glance" then
                    -- Name, icon and state, unless the card (or the entity, for the state) says not to.
                    if show_state == nil then show_state = card.show_state end
                    showParts(row_tile, card.show_name, card.show_icon, show_state ~= false)
                elseif kind == "picture-glance" then
                    -- Without a picture the reader can show: only icons, a state only when asked to.
                    showParts(row_tile, false, true, show_state == true)
                end
                addTile(row_tiles, row_tile, row_span, vertical)
            end
        end
        if #row_tiles == 0 then
            return 1
        end
        rowBreak(out, ctx)
        if plainName(card.title) then
            -- An entities card's icon goes with its title, as in Home Assistant.
            table.insert(out, { heading = card.title, icon = plainIcon(card.icon) })
        end
        for _, row_tile in ipairs(row_tiles) do
            table.insert(out, row_tile)
        end
        rowBreak(out, ctx)
        return 0
    end
    if tile then
        addTile(out, tile, span)
        return 0
    end
    return 1
end

--- Add `conditions` to everything added to `out` after position `from`: it shows
--- only while all its conditions hold (see HALovelace.conditionsMet).
local function addConditions(out, from, conditions)
    if type(conditions) ~= "table" or #conditions == 0 then
        return
    end
    for i = from + 1, #out do
        out[i].when = out[i].when or {}
        table.insert(out[i].when, conditions)
    end
end

--- Add a card, with its visibility conditions; a conditional card is the card
--- it holds, shown under its conditions.
local function addCardWithConditions(card, out, ctx)
    if type(card) ~= "table" then
        return 0
    end
    local from = #out
    local skipped
    if card.type == "conditional" then
        skipped = type(card.card) == "table" and addCardWithConditions(card.card, out, ctx) or 1
        addConditions(out, from, card.conditions)
    else
        skipped = addCard(card, out, ctx)
    end
    addConditions(out, from, card.visibility)
    return skipped
end

addCards = function(cards, out, ctx)
    local skipped = 0
    for _, card in ipairs(type(cards) == "table" and cards or {}) do
        skipped = skipped + addCardWithConditions(card, out, ctx)
    end
    return skipped
end

--- The tiles for one view, in the view's order, with the headings and section
--- starts between them, and how many cards aren't shown.
---@param view table "A view of the lovelace/config result"
---@return table "Tiles and { heading = text, icon } / { section = true } items, see the header comment"
---@return number "Cards the reader can't show"
function HALovelace.viewTiles(view)
    local out = {}
    if type(view) ~= "table" or view.strategy ~= nil then
        return out, 0
    end
    -- Other views than "sections" have no widths: tiles are half wide there, as before.
    local skipped = addCards(view.cards, out, { sized = false })
    for _, section in ipairs(type(view.sections) == "table" and view.sections or {}) do
        if type(section) == "table" and not section.strategy then
            local from = #out
            table.insert(out, { section = true })
            -- Older dashboards have a section title instead of a heading card.
            if plainName(section.title) then
                table.insert(out, { heading = section.title })
            end
            skipped = skipped + addCards(section.cards, out, { sized = true })
            addConditions(out, from, section.visibility)
        elseif type(section) == "table" then
            skipped = skipped + 1
        end
    end
    return out, skipped
end

--[[
Tile card features: controls under the tile. The reader has the vacuum's
commands ("vacuum-commands"): a row of buttons, as Home Assistant's frontend
shows them; a sensor's trend graph ("trend-graph"); "toggle": a switch on the
tile; a climate entity's "target-temperature": minus, the target and plus (see
HAClimate); and a light's brightness ("light-brightness", also a light card's):
drawn like Home Assistant's slider, but set by tapping one of its
BRIGHTNESS_LEVELS steps, as dragging on e-ink would lag behind a finger.
Other features are left out.
]]

-- Segments of a light's brightness bar: 10 %, 20 %, ... 100 %.
HALovelace.BRIGHTNESS_LEVELS = 10
-- Color modes of a light that can be dimmed (all but onoff and unknown).
local DIMMABLE_MODES = set { "brightness", "color_temp", "hs", "xy", "rgb", "rgbw", "rgbww", "white" }

--- A light's brightness in segments of the bar (0 while off), and whether it
--- can be dimmed at all; nil for something that isn't a light.
---@param entity table "Entity state object from the Home Assistant API"
---@return number|nil "0 to BRIGHTNESS_LEVELS"
---@return boolean "It can be dimmed"
function HALovelace.brightnessLevel(entity)
    if HAUtil.domainOf(entity.entity_id) ~= "light" then
        return nil, false
    end
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local dimmable = false
    for _, mode in ipairs(type(attributes.supported_color_modes) == "table" and attributes.supported_color_modes or {}) do
        dimmable = dimmable or DIMMABLE_MODES[mode] == true
    end
    local brightness = tonumber(attributes.brightness)
    if entity.state ~= "on" or not brightness then
        return 0, dimmable
    end
    local levels = HALovelace.BRIGHTNESS_LEVELS
    return math.max(1, math.min(levels, math.floor(brightness / 255 * levels + 0.5))), dimmable
end

--- The service call for a tap on segment `level` of a light's brightness bar:
--- that brightness, or off for the first segment while it's the only one lit.
---@param entity_id string
---@param level number "1 to BRIGHTNESS_LEVELS"
---@param current number "The light's level now (see brightnessLevel)"
---@return string domain
---@return string service
---@return table data
function HALovelace.brightnessCall(entity_id, level, current)
    if level == 1 and current == 1 then
        return "light", "turn_off", { entity_id = entity_id }
    end
    return "light", "turn_on",
        { entity_id = entity_id, brightness_pct = math.floor(level * 100 / HALovelace.BRIGHTNESS_LEVELS + 0.5) }
end

-- Hours a graph shows unless its card says otherwise.
HALovelace.DEFAULT_HOURS = 24
-- Days a statistics graph shows unless its card says otherwise (Home Assistant's default).
HALovelace.DEFAULT_STATISTICS_DAYS = 30

local STATISTICS_PERIODS = set { "5minute", "hour", "day", "week", "month" }

--- A statistics graph's period; by the hour when it doesn't say (or says "auto").
---@param period any
---@return string
function HALovelace.statisticsPeriod(period)
    return STATISTICS_PERIODS[period] and period or "hour"
end

--- The statistic a statistics graph's line shows: the mean when the card shows it
--- (or doesn't say), else the first it lists. The reader draws one line per entity.
---@param stat_types any "A name or a list, e.g. { "mean", "min", "max" }"
---@return string
function HALovelace.statisticsType(stat_types)
    if type(stat_types) == "string" then
        return stat_types
    end
    if type(stat_types) ~= "table" or #stat_types == 0 then
        return "mean"
    end
    for _, preferred in ipairs({ "mean", "state", "sum" }) do
        for _, stat in ipairs(stat_types) do
            if stat == preferred then return stat end
        end
    end
    return stat_types[1]
end

-- Home Assistant's VacuumEntityFeature bits.
local VACUUM = { PAUSE = 4, STOP = 8, RETURN_HOME = 16, LOCATE = 512, CLEAN_SPOT = 1024, STATE = 4096, START = 8192 }
-- The commands a vacuum-commands feature shows when it doesn't list its own.
HALovelace.VACUUM_DEFAULT_COMMANDS = { "start_pause", "stop", "return_home" }
-- Which feature bits make a command available (any of them).
local VACUUM_COMMAND_FEATURES = {
    start_pause = { VACUUM.PAUSE, VACUUM.START },
    stop = { VACUUM.STOP },
    clean_spot = { VACUUM.CLEAN_SPOT },
    locate = { VACUUM.LOCATE },
    return_home = { VACUUM.RETURN_HOME },
}

--- A tile card's features the reader can show, as plain data; nil for none.
---@param features any "The card's `features`"
---@return table|nil "{ { type = "vacuum-commands", commands = { ... } } }"
function HALovelace.supportedFeatures(features)
    local result = {}
    for _, feature in ipairs(type(features) == "table" and features or {}) do
        if type(feature) == "table" and feature.type == "trend-graph" then
            -- As Home Assistant: a point per 5 pixels, or with detail off one an hour (at least 10).
            local hours = tonumber(feature.hours_to_show) or HALovelace.DEFAULT_HOURS
            table.insert(result, { type = feature.type, hours = hours,
                points = feature.detail == false and math.max(10, hours) or nil })
        elseif type(feature) == "table" and (feature.type == "toggle" or feature.type == "light-brightness"
                or feature.type == "target-temperature") then
            table.insert(result, { type = feature.type })
        elseif type(feature) == "table" and feature.type == "vacuum-commands" then
            local commands = HALovelace.VACUUM_DEFAULT_COMMANDS
            if type(feature.commands) == "table" then
                commands = {}
                for _, command in ipairs(feature.commands) do
                    if VACUUM_COMMAND_FEATURES[command] then table.insert(commands, command) end
                end
            end
            table.insert(result, { type = feature.type, commands = commands })
        end
    end
    return #result > 0 and result or nil
end

--- Whether an entity has a feature bit in its supported_features.
local function supports(entity, bit)
    local features = tonumber(type(entity.attributes) == "table" and entity.attributes.supported_features) or 0
    return math.floor(features / bit) % 2 == 1
end

--- The buttons of a feature for an entity in its current state, as Home Assistant's
--- frontend shows them: only commands the entity supports, each with its icon, the
--- service it calls, and whether it's disabled in this state.
---@param feature table "From supportedFeatures"
---@param entity table "Entity state object from the Home Assistant API"
---@return table "{ { command, icon, domain, service, disabled } }"
function HALovelace.featureButtons(feature, entity)
    local buttons = {}
    if feature.type ~= "vacuum-commands" or HAUtil.domainOf(entity.entity_id) ~= "vacuum" then
        return buttons
    end
    local state = entity.state
    local unavailable = state == "unavailable"
    local cleaning = state == "cleaning" or state == "on"
    for _, command in ipairs(feature.commands or {}) do
        local supported = false
        for _, bit in ipairs(VACUUM_COMMAND_FEATURES[command] or {}) do
            supported = supported or supports(entity, bit)
        end
        if supported then
            local button
            if command == "start_pause" then
                if not supports(entity, VACUUM.STATE) and not supports(entity, VACUUM.START) then
                    button = { icon = "mdi:play-pause", service = "start_pause" }
                elseif cleaning and supports(entity, VACUUM.PAUSE) then
                    button = { icon = "mdi:pause", service = "pause" }
                else
                    button = { icon = "mdi:play", service = "start", disabled = cleaning }
                end
            elseif command == "stop" then
                button = { icon = "mdi:stop", service = "stop",
                    disabled = state == "docked" or state == "off" or state == "idle" }
            elseif command == "clean_spot" then
                button = { icon = "mdi:target-variant", service = "clean_spot" }
            elseif command == "locate" then
                button = { icon = "mdi:map-marker", service = "locate" }
            else -- return_home
                button = { icon = "mdi:home-import-outline", service = "return_to_base",
                    disabled = state == "returning" }
            end
            button.command, button.domain = command, "vacuum"
            button.disabled = button.disabled or unavailable
            table.insert(buttons, button)
        end
    end
    return buttons
end

--[[
Visibility conditions, as Home Assistant checks them for cards and sections
(visibility) and conditional cards (conditions): a list that holds when every
condition in it does.
  state          entity (or one of its attributes) is `state`, or isn't `state_not`
                 (each a value or a list); without a `condition` key, the older
                 conditional card format means the same
  numeric_state  above `above` and below `below` (numbers, or entities whose state is one)
  screen         a media query on the reader's screen width, e.g. "(max-width: 767px)"
  user           the token's user is one of `users`
  and / or / not all / any / none of `conditions`
Conditions the reader can't check (time, location, view columns) hold.
]]

local function contains(values, value)
    if type(values) ~= "table" then
        values = { values }
    end
    for _, v in ipairs(values) do
        if tostring(v) == value then
            return true
        end
    end
    return false
end

--- A media query's width conditions, e.g. "(min-width: 768px) and (max-width: 1023px)";
--- queries separated by commas: any of them. Other features hold.
local function mediaQueryMet(query, width)
    if type(query) ~= "string" or not width then
        return true
    end
    for part in (query .. ","):gmatch("([^,]*),") do
        local met = true
        for feature, px in part:gmatch("%((%a[%a-]*)%s*:%s*([%d.]+)px%s*%)") do
            local limit = tonumber(px)
            if (feature == "min-width" and width < limit) or (feature == "max-width" and width > limit) then
                met = false
            end
        end
        if met then
            return true
        end
    end
    return false
end

local conditionMet -- recursive

--- Whether a list of conditions (or a single one) all hold.
---@param conditions table "A list of conditions"
---@param env table "{ states = entity states by ID, user_id, screen_width = in CSS pixels }"
---@return boolean
function HALovelace.conditionsMet(conditions, env)
    if type(conditions) ~= "table" then
        return true
    end
    if conditions.condition or conditions.entity then
        return conditionMet(conditions, env) -- a single condition instead of a list
    end
    for _, condition in ipairs(conditions) do
        if not conditionMet(condition, env) then
            return false
        end
    end
    return true
end

--- An entity's state (or attribute) as text, or nil when it isn't known.
local function valueOf(condition, env)
    local entity = env.states and env.states[condition.entity]
    if type(entity) ~= "table" then
        return nil
    end
    if condition.attribute then
        local value = type(entity.attributes) == "table" and entity.attributes[condition.attribute]
        return value ~= nil and tostring(value) or nil
    end
    return entity.state
end

--- A number, or an entity whose state is one.
local function numberOf(value, env)
    return tonumber(value) or (type(value) == "string" and tonumber(valueOf({ entity = value }, env)))
end

conditionMet = function(condition, env)
    if type(condition) ~= "table" then
        return true
    end
    local kind = condition.condition
    if kind == nil or kind == "state" then
        if not condition.entity then
            return true
        end
        local value = valueOf(condition, env)
        if condition.state ~= nil then
            return contains(condition.state, value)
        elseif condition.state_not ~= nil then
            return not contains(condition.state_not, value)
        end
        return true
    elseif kind == "numeric_state" then
        local value = tonumber(valueOf(condition, env))
        if not value then
            return false
        end
        local above, below = numberOf(condition.above, env), numberOf(condition.below, env)
        return (not above or value > above) and (not below or value < below)
    elseif kind == "screen" then
        return mediaQueryMet(condition.media_query, env.screen_width)
    elseif kind == "user" then
        return not env.user_id or contains(condition.users, env.user_id)
    elseif kind == "and" then
        return HALovelace.conditionsMet(condition.conditions, env)
    elseif kind == "or" or kind == "not" then
        local subs = condition.conditions
        if type(subs) == "table" and (subs.condition or subs.entity) then subs = { subs } end
        local any = false
        for _, sub in ipairs(type(subs) == "table" and subs or {}) do
            if conditionMet(sub, env) then any = true break end
        end
        if kind == "or" then
            return any
        end
        return not any
    end
    return true
end

--- Whether an item shows: all the condition lists in its `when` hold.
---@param item table "An item of viewTiles"
---@param env table "As for conditionsMet"
---@return boolean
function HALovelace.isVisible(item, env)
    for _, conditions in ipairs(item.when or {}) do
        if not HALovelace.conditionsMet(conditions, env) then
            return false
        end
    end
    return true
end

--- The entities the conditions of items look at, added to a set.
---@param items table "Items with `when` (see viewTiles)"
---@param found table "Set of entity IDs, added to"
---@return table "found"
---@return boolean "Whether a condition is about the user"
function HALovelace.conditionEntities(items, found)
    local about_user = false
    local function walk(value)
        if type(value) ~= "table" then return end
        if type(value.entity) == "string" then found[value.entity] = true end
        for _, key in ipairs({ "above", "below" }) do
            if type(value[key]) == "string" and HAUtil.domainOf(value[key]) then found[value[key]] = true end
        end
        if value.condition == "user" then about_user = true end
        for _, sub in pairs(value) do
            if type(sub) == "table" then walk(sub) end
        end
    end
    for _, item in ipairs(items) do
        walk(item.when)
    end
    return found, about_user
end

-- Home Assistant's MediaPlayerEntityFeature bits.
local MEDIA = { PAUSE = 1, PREVIOUS_TRACK = 16, NEXT_TRACK = 32, TURN_ON = 128, TURN_OFF = 256, STOP = 4096,
    PLAY = 16384 }

--- A media control card's buttons for a media player's state, as Home
--- Assistant's frontend picks them (computeMediaControls): power, previous,
--- play or pause (or stop), next, as far as the player supports them.
---@param entity table "Entity state object from the Home Assistant API"
---@return table "{ { icon, domain, service } }"
function HALovelace.mediaControls(entity)
    local state = entity.state
    local buttons = {}
    local function add(icon, service)
        table.insert(buttons, { icon = icon, domain = "media_player", service = service })
    end
    if state == "unavailable" or state == "unknown" then
        return buttons
    end
    if state == "off" then
        if supports(entity, MEDIA.TURN_ON) then
            add("mdi:power", "turn_on")
        end
        return buttons
    end
    if supports(entity, MEDIA.TURN_OFF) then
        add("mdi:power", "turn_off")
    end
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local assumed = attributes.assumed_state == true
    local active = state == "playing" or state == "paused" or assumed
    if active and supports(entity, MEDIA.PREVIOUS_TRACK) then
        add("mdi:skip-previous", "media_previous_track")
    end
    if not assumed and ((state == "playing" and (supports(entity, MEDIA.PAUSE) or supports(entity, MEDIA.STOP)))
            or ((state == "paused" or state == "idle") and supports(entity, MEDIA.PLAY))
            or (state == "on" and (supports(entity, MEDIA.PLAY) or supports(entity, MEDIA.PAUSE)))) then
        if state == "on" then
            add("mdi:play-pause", "media_play_pause")
        elseif state ~= "playing" then
            add("mdi:play", "media_play")
        elseif supports(entity, MEDIA.PAUSE) then
            add("mdi:pause", "media_pause")
        else
            add("mdi:stop", "media_stop")
        end
    end
    if assumed and supports(entity, MEDIA.PLAY) then
        add("mdi:play", "media_play")
    end
    if assumed and supports(entity, MEDIA.PAUSE) then
        add("mdi:pause", "media_pause")
    end
    if assumed and supports(entity, MEDIA.STOP) then
        add("mdi:stop", "media_stop")
    end
    if active and supports(entity, MEDIA.NEXT_TRACK) then
        add("mdi:skip-next", "media_next_track")
    end
    return buttons
end

--- What a media control card says of what's playing: the title, and under it
--- the artist (or the series, the album, or the app), as Home Assistant's.
---@param entity table
---@return string|nil "Title"
---@return string|nil "Description"
function HALovelace.mediaText(entity)
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local function text(key)
        local value = attributes[key]
        return (type(value) == "string" and value ~= "" or type(value) == "number") and tostring(value) or nil
    end
    local description = text("media_artist") or text("media_series_title") or text("media_album_name")
        or text("app_name")
    return text("media_title"), description
end

--- How far a media player is through what's playing, 0 to 1: its position
--- when it last said, plus the time since while playing; nil when it doesn't say.
---@param entity table
---@param now number "Seconds since 1970"
---@return number|nil
function HALovelace.mediaProgress(entity, now)
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local duration, position = tonumber(attributes.media_duration), tonumber(attributes.media_position)
    if not duration or duration <= 0 or not position then
        return nil
    end
    if entity.state == "playing" then
        local updated = HAUtil.parseTime(attributes.media_position_updated_at)
        if updated then
            position = position + math.max(0, now - updated)
        end
    end
    return math.max(0, math.min(1, position / duration))
end

-- Home Assistant's CoverEntityFeature bits.
local COVER = { OPEN = 1, CLOSE = 2, STOP = 8 }

--- The buttons Home Assistant's more-info dialog has for an entity without a
--- switch, dial or slider: a cover's open, stop and close; a lock's lock or
--- unlock; running a scene, script or button. (A vacuum's are its commands.)
---@param entity table "Entity state object from the Home Assistant API"
---@return table "{ { icon, domain, service, disabled } }"
function HALovelace.moreInfoButtons(entity)
    local domain = HAUtil.domainOf(entity.entity_id)
    local state = entity.state
    local unavailable = state == "unavailable"
    local buttons = {}
    local function add(icon, service, disabled)
        table.insert(buttons, { icon = icon, domain = domain, service = service, disabled = disabled or unavailable })
    end
    if domain == "cover" then
        local attributes = type(entity.attributes) == "table" and entity.attributes or {}
        local position = tonumber(attributes.current_position)
        if supports(entity, COVER.OPEN) then
            add("mdi:arrow-up", "open_cover", state == "opening" or position == 100 or (not position and state == "open"))
        end
        if supports(entity, COVER.STOP) then
            add("mdi:stop", "stop_cover")
        end
        if supports(entity, COVER.CLOSE) then
            add("mdi:arrow-down", "close_cover", state == "closing" or state == "closed")
        end
    elseif domain == "lock" then
        if state == "locked" then
            add("mdi:lock-open", "unlock")
        else
            add("mdi:lock", "lock", state == "locking")
        end
    elseif RUN_SERVICES[domain] then
        add("mdi:play", RUN_SERVICES[domain])
    elseif domain == "vacuum" then
        local all = { type = "vacuum-commands", commands = { "start_pause", "stop", "clean_spot", "locate", "return_home" } }
        return HALovelace.featureButtons(all, entity)
    end
    return buttons
end

--- Whether something of this domain has a switch in Home Assistant (an
--- entities card's row, the more-info dialog).
---@param domain string|nil
---@return boolean
function HALovelace.hasSwitch(domain)
    return SWITCH_DOMAINS[domain] == true
end

--[[
A light's controls in the more-info dialog, as Home Assistant's: one big
slider, for the brightness or (chosen with the mode buttons under it) the
color temperature, or the color's hue; each in steps to tap.
]]

-- Steps of the color temperature slider, warm (the light's lowest kelvin) at the bottom.
HALovelace.COLOR_TEMP_LEVELS = 10
-- Steps of the hue slider: every 30 degrees.
HALovelace.HUE_LEVELS = 12
local COLOR_MODES = set { "hs", "xy", "rgb", "rgbw", "rgbww" }

--- What a light's slider can set: "brightness" (when it can be dimmed),
--- "color_temp" and "color", as far as the light supports them.
---@param entity table
---@return table "e.g. { "brightness", "color_temp" }"
function HALovelace.lightModes(entity)
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local supported = {}
    for _, mode in ipairs(type(attributes.supported_color_modes) == "table" and attributes.supported_color_modes or {}) do
        supported[mode] = true
    end
    local modes = {}
    local _, dimmable = HALovelace.brightnessLevel(entity)
    if dimmable then
        table.insert(modes, "brightness")
    end
    if supported.color_temp then
        table.insert(modes, "color_temp")
    end
    for mode in pairs(COLOR_MODES) do
        if supported[mode] then
            table.insert(modes, "color")
            break
        end
    end
    return modes
end

--- A light's color temperature range in kelvin (Home Assistant's defaults when it doesn't say).
local function kelvinRange(attributes)
    local low = tonumber(attributes.min_color_temp_kelvin) or 2000
    local high = tonumber(attributes.max_color_temp_kelvin) or 6500
    return low, math.max(high, low + 1)
end

--- A light's color temperature as a step of the slider (0 while off or in another color mode), and its kelvin.
---@param entity table
---@return number "0 to COLOR_TEMP_LEVELS"
---@return number|nil "Kelvin"
function HALovelace.colorTempLevel(entity)
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local kelvin = tonumber(attributes.color_temp_kelvin)
    if entity.state ~= "on" or not kelvin then
        return 0, nil
    end
    local low, high = kelvinRange(attributes)
    local levels = HALovelace.COLOR_TEMP_LEVELS
    local f = math.max(0, math.min(1, (kelvin - low) / (high - low)))
    return math.floor(f * (levels - 1) + 0.5) + 1, kelvin
end

--- The service call for a tap on a step of the color temperature slider.
---@param entity table
---@param level number "1 to COLOR_TEMP_LEVELS"
---@return string domain
---@return string service
---@return table data
function HALovelace.colorTempCall(entity, level)
    local low, high = kelvinRange(type(entity.attributes) == "table" and entity.attributes or {})
    local kelvin = low + (high - low) * (level - 1) / (HALovelace.COLOR_TEMP_LEVELS - 1)
    -- Rounded to 100 K, as Home Assistant's slider steps.
    return "light", "turn_on", { entity_id = entity.entity_id, color_temp_kelvin = math.floor(kelvin / 100 + 0.5) * 100 }
end

--- A light's hue as a step of the hue slider (0 while off or without a color).
---@param entity table
---@return number
function HALovelace.hueLevel(entity)
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local hs = attributes.hs_color
    if entity.state ~= "on" or type(hs) ~= "table" or not tonumber(hs[1]) or attributes.color_mode == "color_temp" then
        return 0
    end
    local levels = HALovelace.HUE_LEVELS
    return math.floor(tonumber(hs[1]) / 360 * levels + 0.5) % levels + 1
end

--- The hue (degrees) of a step of the hue slider.
---@param level number "1 to HUE_LEVELS"
---@return number
function HALovelace.hueOf(level)
    return (level - 1) * 360 / HALovelace.HUE_LEVELS
end

--- The service call for a tap on a step of the hue slider: that hue, fully saturated.
---@param entity_id string
---@param level number
function HALovelace.hueCall(entity_id, level)
    return "light", "turn_on", { entity_id = entity_id, hs_color = { HALovelace.hueOf(level), 100 } }
end

-- Home Assistant's LightEntityFeature.EFFECT.
local LIGHT_EFFECT = 4

--- A light's effects (e.g. a color loop), as Home Assistant's dialog offers
--- them: when it supports effects and lists them.
---@param entity table
---@return table "Effect names, e.g. { "off", "colorloop" }; empty for none"
---@return string|nil "The current effect"
function HALovelace.lightEffects(entity)
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local effects = {}
    if supports(entity, LIGHT_EFFECT) and type(attributes.effect_list) == "table" then
        for _, effect in ipairs(attributes.effect_list) do
            if type(effect) == "string" then
                table.insert(effects, effect)
            end
        end
    end
    return effects, type(attributes.effect) == "string" and attributes.effect or nil
end

--- The service call that sets a light's effect.
---@param entity_id string
---@param effect string
function HALovelace.effectCall(entity_id, effect)
    return "light", "turn_on", { entity_id = entity_id, effect = effect }
end

return HALovelace

