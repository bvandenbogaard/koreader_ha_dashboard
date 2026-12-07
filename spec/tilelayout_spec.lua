-- Rows of tiles of mixed widths, title rows and pages.

local TileLayout = require("tilelayout")

local function tile(name, span) return { top_text = name, span = span } end

--- Rows written short: "Lights" for a title row, "a b" for a row of tiles a and b.
local function describeRows(rows)
    local result = {}
    for i, row in ipairs(rows) do
        if row.heading then
            result[i] = "# " .. row.heading
        else
            local names = {}
            for j, t in ipairs(row.tiles) do names[j] = t.top_text end
            result[i] = table.concat(names, " ")
        end
    end
    return result
end

local function describePages(pages)
    local result = {}
    for i, page in ipairs(pages) do result[i] = describeRows(page) end
    return result
end

describe("TileLayout.rows", function()
    it("fills rows of 12 columns, half-wide tiles by default", function()
        local rows = TileLayout.rows({ tile("a"), tile("b"), tile("c") })
        assert.are.same({ "a b", "c" }, describeRows(rows))
    end)

    it("fits tiles of mixed widths, starting a row when the next one doesn't fit", function()
        local rows = TileLayout.rows({ tile("full", 12), tile("q1", 3), tile("q2", 3), tile("half", 6),
            tile("third", 4), tile("half2", 6), tile("q3", 3) })
        assert.are.same({ "full", "q1 q2 half", "third half2", "q3" }, describeRows(rows))
    end)

    it("ends a row at a row break, without starting a group", function()
        local rows = TileLayout.rows({ tile("a"), { row_break = true }, tile("b"), tile("c"), { row_break = true } })
        assert.are.same({ "a", "b c" }, describeRows(rows))
        assert.are.same({ 1, 1 }, { rows[1].group, rows[2].group })
    end)

    it("keeps a title's icon on its row", function()
        local rows = TileLayout.rows({ { heading = "Lights", icon = "mdi:sofa" }, tile("a"), { heading = "Plain" } })
        assert.are.equal("mdi:sofa", rows[1].icon)
        assert.is_nil(rows[3].icon)
    end)

    it("ends a row at a title or a section start, and groups a title with its tiles", function()
        local rows = TileLayout.rows({
            { section = true }, { heading = "Lights" }, tile("a"),
            { section = true }, tile("b"), { heading = "More" }, tile("c"),
        })
        assert.are.same({ "# Lights", "a", "b", "# More", "c" }, describeRows(rows))
        local groups = {}
        for i, row in ipairs(rows) do groups[i] = row.group end
        assert.are.same({ 1, 1, 2, 3, 3 }, groups)
    end)
end)

describe("TileLayout.pages", function()
    -- Every row 10 high and 1 apart, so a page of 32 holds 3 rows.
    local function pages(items, height)
        return describePages(TileLayout.pages(TileLayout.rows(items), function() return 10 end, height or 32, 1))
    end

    it("fills pages with as many rows as fit", function()
        local items = {}
        for i = 1, 8 do items[i] = tile(tostring(i), 12) end
        assert.are.same({ { "1", "2", "3" }, { "4", "5", "6" }, { "7", "8" } }, pages(items))
    end)

    it("moves a group that fits on a page to the next page instead of splitting it", function()
        assert.are.same({ { "a" }, { "# Lights", "b", "c" } }, pages({
            tile("a", 12), { heading = "Lights" }, tile("b", 12), tile("c", 12),
        }))
    end)

    it("splits a group that is taller than a page, but never ends a page with its title", function()
        assert.are.same({ { "a", "b" }, { "# Lights", "c", "d" }, { "e" } }, pages({
            tile("a", 12), tile("b", 12), { heading = "Lights" }, tile("c", 12), tile("d", 12), tile("e", 12),
        }))
    end)

    it("gives a row taller than a page a page of its own", function()
        local result = TileLayout.pages(TileLayout.rows({ tile("a", 12), tile("b", 12) }),
            function() return 50 end, 32, 1)
        assert.are.same({ { "a" }, { "b" } }, describePages(result))
    end)

    it("has one empty page when there's nothing to show", function()
        assert.are.same({ {} }, pages({}))
    end)
end)
