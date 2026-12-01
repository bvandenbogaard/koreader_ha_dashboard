-- Smooth (anti-aliased) graph lines: the pixels a line only partly covers are blended in.

local Drawing = require("drawing")

describe("Drawing.curve", function()
    local bb, saved_settings

    before_each(function()
        saved_settings = rawget(_G, "G_reader_settings")
        _G.G_reader_settings = nil
        bb = { pixels = {} }
        function bb:getWidth() return 100 end
        function bb:getHeight() return 100 end
        function bb:setPixel(x, y) self.pixels[x .. "," .. y] = 255 end
        function bb:setPixelAdd(x, y, _, alpha) self.pixels[x .. "," .. y] = alpha end
    end)

    after_each(function()
        _G.G_reader_settings = saved_settings
    end)

    it("covers whole pixels fully and blends the ones it covers in part", function()
        Drawing.curve(bb, 5, { 10.5, 10.5 }, 2, 2, "black")
        for _, px in ipairs({ 5, 6 }) do
            assert.are.equal(128, bb.pixels[px .. ",9"])
            assert.are.equal(255, bb.pixels[px .. ",10"])
            assert.are.equal(128, bb.pixels[px .. ",11"])
            assert.is_nil(bb.pixels[px .. ",8"])
            assert.is_nil(bb.pixels[px .. ",12"])
        end
    end)

    it("is as thick on a slope as on the flat", function()
        Drawing.curve(bb, 0, { 10.5, 20.5, 30.5 }, 3, 2, "black")
        -- Across the steep part, row 15: two pixels wide (a line along it would be one).
        local covered = 0
        for px = 0, 3 do
            if (bb.pixels[px .. ",15"] or 0) >= 128 then covered = covered + 1 end
        end
        assert.is_true(covered >= 2)
    end)

    it("draws whole pixels only when KOReader's anti-aliasing is off", function()
        _G.G_reader_settings = { nilOrTrue = function() return false end }
        Drawing.curve(bb, 0, { 10.25 }, 1, 2, "black")
        assert.are.same({ ["0,9"] = 255, ["0,10"] = 255 }, bb.pixels)
    end)

    it("leaves gaps for dashes, and nothing where there's no value", function()
        Drawing.curve(bb, 0, { 10, nil, 10, 10, 10, 10 }, 6, 1, "black", { on = 2, period = 4 })
        assert.is_not_nil(bb.pixels["0,9"])
        assert.is_nil(bb.pixels["1,9"])
        assert.is_not_nil(bb.pixels["2,9"])
        assert.is_nil(bb.pixels["5,9"]) -- a gap, the dash being 2 long
    end)
end)

describe("Drawing.arc", function()
    it("draws the part of the circle between its angles, with round ends", function()
        local pixels = {}
        local bb = {
            getWidth = function() return 100 end,
            getHeight = function() return 100 end,
            setPixel = function(_, x, y) pixels[x .. "," .. y] = 255 end,
            setPixelAdd = function(_, x, y, _, alpha) pixels[x .. "," .. y] = alpha end,
        }
        -- From the bottom left, clockwise over the top, to the bottom right.
        Drawing.arc(bb, 50, 50, 30, 4, 135, 405, "black")
        assert.are.equal(255, pixels["49,20"]) -- the top
        assert.are.equal(255, pixels["20,49"]) -- the left
        assert.is_nil(pixels["49,79"])         -- not the bottom
        assert.is_nil(pixels["50,50"])         -- nor the middle
    end)
end)
