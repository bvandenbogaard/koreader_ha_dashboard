--[[
Where the dashboard's tiles go: rows of tiles of mixed widths on a grid of 12
columns (as Home Assistant's sections view), title rows, and pages. Only the
arithmetic, without widgets, so it can be unit-tested; TileGrid measures the
rows and draws a page.

Items, in order:
  tiles             { span = width in columns of 12 (default 6, half), ... }
  title rows        { heading = text, icon = icon shown before it, if any }
  section starts    { section = true }
  row breaks        { row_break = true }, e.g. around a card that holds others
A title row or section start ends the row before it, and starts a group: the
title and the tiles after it, up to the next title or section. Pages keep a
group together when it fits on one page, and never end with a title. A row
break only ends the row.
]]

local TileLayout = {
    COLUMNS = 12,
    DEFAULT_SPAN = 6,
}

--- A tile's width in columns: its span, within 1..12, or half by default.
---@param tile table
---@return number
function TileLayout.span(tile)
    local span = tonumber(tile.span) or TileLayout.DEFAULT_SPAN
    return math.max(1, math.min(TileLayout.COLUMNS, math.floor(span)))
end

--- The items in rows: tiles fill a row from the left until the next one doesn't fit.
---@param items table "Tiles, title rows and section starts, see the header comment"
---@return table "{ { heading = text, icon, group = n } or { tiles = { ... }, group = n } }"
function TileLayout.rows(items)
    local rows = {}
    local group, group_has_rows = 1, false
    local current, used

    local function closeRow()
        if current then
            table.insert(rows, current)
            current = nil
        end
    end

    for _, item in ipairs(items) do
        if item.row_break then
            closeRow()
        elseif item.heading or item.section then
            closeRow()
            -- A new group, unless the current one has nothing yet (a section that
            -- starts with its title).
            if group_has_rows then
                group, group_has_rows = group + 1, false
            end
            if item.heading then
                table.insert(rows, { heading = item.heading, icon = item.icon, group = group })
                group_has_rows = true
            end
        else
            local span = TileLayout.span(item)
            if current and used + span > TileLayout.COLUMNS then
                closeRow()
            end
            if not current then
                current, used = { tiles = {}, group = group }, 0
                group_has_rows = true
            end
            table.insert(current.tiles, item)
            used = used + span
        end
    end
    closeRow()
    return rows
end

--- The rows in pages of at most `height`, with `spacing` between rows. A group
--- that fits on a page of its own starts on a new page rather than being split,
--- and a title row moves to the next page when the row after it doesn't fit.
--- A row taller than a page gets a page of its own.
---@param rows table "From TileLayout.rows"
---@param heightOf function "Height of a row"
---@param height number "Height of a page"
---@param spacing number "Space between rows"
---@return table "Pages, each a list of rows; at least one (maybe empty) page"
function TileLayout.pages(rows, heightOf, height, spacing)
    local pages = {}
    local page, used = {}, 0

    local function newPage()
        if #page > 0 then
            table.insert(pages, page)
        end
        page, used = {}, 0
    end
    local function fits(needed)
        return used + (#page > 0 and spacing or 0) + needed <= height
    end
    local function add(row, row_height)
        used = used + (#page > 0 and spacing or 0) + row_height
        table.insert(page, row)
    end

    local first = 1
    while first <= #rows do
        local last = first
        while rows[last + 1] and rows[last + 1].group == rows[first].group do
            last = last + 1
        end
        local heights, total = {}, 0
        for i = first, last do
            heights[i] = heightOf(rows[i])
            total = total + heights[i] + (i > first and spacing or 0)
        end
        if #page > 0 and not fits(total) and total <= height then
            newPage() -- the whole group on the next page
        end
        for i = first, last do
            local needed = heights[i]
            if rows[i].heading and i < last then
                needed = needed + spacing + heights[i + 1] -- not a title alone at the bottom
            end
            if #page > 0 and not fits(needed) then
                newPage()
            end
            add(rows[i], heights[i])
        end
        first = last + 1
    end
    newPage()
    if #pages == 0 then
        pages[1] = {}
    end
    return pages
end

return TileLayout
