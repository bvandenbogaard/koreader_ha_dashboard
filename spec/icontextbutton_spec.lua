-- Tap feedback of the tile button: it flashes inverted before running its callback,
-- like KOReader's own buttons, unless the user turned "flash_ui" off.

local STUBBED = {
    "ffi/blitbuffer", "ui/widget/container/centercontainer", "ui/font", "ui/widget/container/framecontainer", "ui/geometry",
    "ui/gesturerange", "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "iconwidget",
    "ui/widget/container/inputcontainer", "ui/widget/container/leftcontainer", "ui/size",
    "ui/widget/textwidget", "ui/uimanager", "ui/widget/verticalgroup", "ui/widget/verticalspan", "switchwidget", "icontextbutton",
    "ui/widget/widget", "drawing", "ui/widget/overlapgroup",
}

describe("IconTextButton tap feedback", function()
    local IconTextButton, events, saved_loaded, saved_settings, flash_ui

    before_each(function()
        saved_loaded, saved_settings = {}, _G.G_reader_settings
        for _, name in ipairs(STUBBED) do
            saved_loaded[name] = package.loaded[name]
            package.loaded[name] = nil
        end
        local any = setmetatable({}, { __index = function() return {} end })
        for _, name in ipairs(STUBBED) do
            package.loaded[name] = any
        end
        package.loaded["ui/widget/container/inputcontainer"] = {
            extend = function(_, class) return class end,
        }
        package.loaded["ui/widget/widget"] = {
            extend = function(_, class) return class end,
        }
        package.loaded["ui/size"] = setmetatable({}, { __index = function() return {} end })

        -- Records what is painted, in order.
        events = {}
        package.loaded["ui/uimanager"] = {
            widgetInvert = function(_, widget) table.insert(events, widget.invert and "invert" or "restore") end,
            setDirty = function() end,
            forceRePaint = function() table.insert(events, "repaint") end,
            yieldToEPDC = function() end,
        }

        flash_ui = nil -- KOReader's default: flash
        -- On _G: busted gives each spec file its own globals, which the module doesn't see.
        _G.G_reader_settings = { isFalse = function(_, key) return key == "flash_ui" and flash_ui == false end }

        package.loaded["icontextbutton"] = nil
        IconTextButton = require("icontextbutton")
    end)

    after_each(function()
        for _, name in ipairs(STUBBED) do
            package.loaded[name] = saved_loaded[name]
        end
        _G.G_reader_settings = saved_settings
    end)

    --- A tapped tile, as laid out on screen; its callback is logged in `events`.
    local function tile()
        return setmetatable({
            [1] = { dimen = { x = 10, y = 20, w = 100, h = 50 } },
            callback = function() table.insert(events, "callback") end,
        }, { __index = IconTextButton })
    end

    it("shows the tile inverted, restores it, then runs the callback", function()
        local button = tile()
        assert.is_true(button:onTapSelectButton())
        assert.same({ "invert", "repaint", "restore", "callback", "repaint" }, events)
        assert.is_false(button[1].invert)
    end)

    it("only runs the callback when flashing is turned off", function()
        flash_ui = false
        tile():onTapSelectButton()
        assert.same({ "callback" }, events)
    end)

    it("does nothing without a callback", function()
        local button = tile()
        button.callback = nil
        assert.is_true(button:onTapSelectButton())
        assert.same({}, events)
    end)

    it("leaves a tap elsewhere alone, as the tile it's in hands its taps on", function()
        local function at(x, y)
            return { pos = { x = x, y = y, intersectWith = function(pos, d)
                return pos.x >= d.x and pos.x < d.x + d.w and pos.y >= d.y and pos.y < d.y + d.h
            end } }
        end
        local button = tile()
        button.hold_callback = function() table.insert(events, "hold") end
        assert.is_false(button:onTapSelectButton(nil, at(200, 30)))
        assert.is_false(button:onHoldSelectButton(nil, at(200, 30)))
        assert.same({}, events)
        flash_ui = false
        assert.is_true(button:onTapSelectButton(nil, at(50, 30)))
        assert.same({ "callback" }, events)
    end)

    it("hands a tap or hold on an icon on its picture to that icon", function()
        local icon = {
            callback = function() table.insert(events, "icon") end,
            hold_callback = function() table.insert(events, "icon hold") end,
        }
        local button = tile()
        button.hold_callback = function() table.insert(events, "hold") end
        button.cover = { targetAt = function(_, pos) return pos.x > 80 and icon or nil end }
        local function at(x)
            return { pos = { x = x, y = 30, intersectWith = function() return true end } }
        end
        flash_ui = false
        button:onTapSelectButton(nil, at(90))
        button:onHoldSelectButton(nil, at(90))
        button:onTapSelectButton(nil, at(20))
        button:onHoldSelectButton(nil, at(20))
        assert.same({ "icon", "icon hold", "callback", "hold" }, events)
        icon.callback = nil -- an icon without an action does nothing, not the picture's action
        button:onTapSelectButton(nil, at(90))
        assert.same({ "icon", "icon hold", "callback", "hold" }, events)
    end)
end)
