--[[
Drawing with smooth (anti-aliased) edges, as KOReader draws its own rounded
frames: rounded rectangles, their borders and circles, and a graph's line. Like
KOReader's frames, it follows the "anti-alias UI" setting (on unless turned off).
]]

local Drawing = {}

--- Whether to smooth edges: KOReader's own setting for its frames.
---@return number "1 or 0, as Blitbuffer takes it"
function Drawing.antiAlias()
    local settings = rawget(_G, "G_reader_settings")
    return (not settings or settings:nilOrTrue("anti_alias_ui")) and 1 or 0
end

--- A filled rectangle with rounded corners of radius r.
function Drawing.roundedRect(bb, x, y, w, h, color, r)
    r = math.min(r, math.floor(w / 2), math.floor(h / 2))
    if r <= 0 then
        bb:paintRect(x, y, w, h, color)
        return
    end
    bb:paintRoundedRect(x, y, w, h, color, r)
    -- Its rounded edge smoothed: KOReader only does that for a border (one as
    -- thick as the corners are round would leave gaps in them).
    if Drawing.antiAlias() == 1 then
        bb:paintBorder(x, y, w, h, math.min(2, r), color, r, 1)
    end
end

--- The border of a rectangle with rounded corners of radius r, `size` thick.
function Drawing.border(bb, x, y, w, h, size, color, r)
    bb:paintBorder(x, y, w, h, size, color, r, Drawing.antiAlias())
end

--- A filled circle around (cx, cy).
function Drawing.circle(bb, cx, cy, r, color)
    Drawing.roundedRect(bb, cx - r, cy - r, 2 * r, 2 * r, color, r)
end

--- A line through one point per column, `thickness` pixels thick, the same on
--- slopes as on the flat, its edges blended into what's under it (on its own,
--- the line would show steps): each pixel near it is covered by how close its
--- middle is to the line.
---@param bb table "The screen buffer"
---@param x number "Left of the first column"
---@param ys table "Per column (1, 2, ...), the line's middle; nil where there's none"
---@param columns number
---@param thickness number
---@param color table "A Blitbuffer color"
---@param style table|nil "Dashes: { on, period }, in pixels along the line; nil for solid"
---@param clip function|nil "clip(px, py): false for a pixel the line mustn't cover (e.g. outside a rounded corner)"
function Drawing.curve(bb, x, ys, columns, thickness, color, style, clip)
    local smooth = Drawing.antiAlias() == 1
    local width, height = bb:getWidth(), bb:getHeight()
    local half = thickness / 2
    local reach = math.ceil(half + 1)
    -- How much of each pixel the line covers, the most of any piece of it.
    local cover, order = {}, {}
    local function piece(x0, y0, x1, y1)
        local dx, dy = x1 - x0, y1 - y0
        local length2 = dx * dx + dy * dy
        for py = math.floor(math.min(y0, y1)) - reach, math.floor(math.max(y0, y1)) + reach do
            for px = math.floor(math.min(x0, x1)) - reach, math.floor(math.max(x0, x1)) + reach do
                if px >= 0 and px < width and py >= 0 and py < height and (not clip or clip(px, py)) then
                    -- Distance from the pixel's middle to the piece of line.
                    local cx, cy = px + 0.5, py + 0.5
                    local u = length2 > 0 and math.max(0, math.min(1, ((cx - x0) * dx + (cy - y0) * dy) / length2)) or 0
                    local ex, ey = cx - (x0 + u * dx), cy - (y0 + u * dy)
                    local c = math.min(1, half + 0.5 - math.sqrt(ex * ex + ey * ey))
                    if c > 0 then
                        local key = py * width + px
                        if not cover[key] then
                            table.insert(order, key)
                            cover[key] = c
                        elseif c > cover[key] then
                            cover[key] = c
                        end
                    end
                end
            end
        end
    end
    local along = 0 -- how far along the line, for the dashes
    for column = 1, columns do
        local y = ys[column]
        if y then
            local cx = x + column - 0.5
            local next_y = ys[column + 1]
            if next_y then
                local step = math.sqrt(1 + (next_y - y) ^ 2)
                if not style or (along + step / 2) % style.period < style.on then
                    piece(cx, y, cx + 1, next_y)
                end
                along = along + step
            elseif not ys[column - 1] then
                piece(cx, y, cx, y) -- a point on its own
            end
        else
            along = 0
        end
    end
    for _, key in ipairs(order) do
        local c = cover[key]
        local px, py = key % width, math.floor(key / width)
        if c >= 1 or (not smooth and c >= 0.5) then
            bb:setPixel(px, py, color)
        elseif smooth then
            bb:setPixelAdd(px, py, color, math.floor(c * 255 + 0.5))
        end
    end
end

--- A minus or plus sign centered on (cx, cy), `size` wide and `line` thick, as
--- on Home Assistant's buttons.
function Drawing.sign(bb, cx, cy, size, line, plus, color)
    local x, y = math.floor(cx - size / 2 + 0.5), math.floor(cy - line / 2 + 0.5)
    bb:paintRect(x, y, size, line, color)
    if plus then
        bb:paintRect(math.floor(cx - line / 2 + 0.5), math.floor(cy - size / 2 + 0.5), line, size, color)
    end
end

local atan2 = math.atan2 or math.atan

--- An arc of a circle around (cx, cy) of radius r, `thickness` thick, with
--- round ends, as Home Assistant's dial draws it: from angle `from` to `to`
--- (degrees, clockwise from the right, as on the screen: 90 is straight down).
---@param bb table "The screen buffer"
---@param cx number
---@param cy number
---@param r number "To the middle of the line"
---@param thickness number
---@param from number
---@param to number "More than from, by at most 360"
---@param color table "A Blitbuffer color"
function Drawing.arc(bb, cx, cy, r, thickness, from, to, color)
    if to <= from then
        return
    end
    local smooth = Drawing.antiAlias() == 1
    local width, height = bb:getWidth(), bb:getHeight()
    local half = thickness / 2
    local rad = math.pi / 180
    local x0, y0 = cx + r * math.cos(from * rad), cy + r * math.sin(from * rad)
    local x1, y1 = cx + r * math.cos(to * rad), cy + r * math.sin(to * rad)
    local reach = r + half + 1
    for py = math.max(0, math.floor(cy - reach)), math.min(height - 1, math.ceil(cy + reach)) do
        for px = math.max(0, math.floor(cx - reach)), math.min(width - 1, math.ceil(cx + reach)) do
            local dx, dy = px + 0.5 - cx, py + 0.5 - cy
            local dist = math.sqrt(dx * dx + dy * dy)
            if math.abs(dist - r) < half + 0.5 then
                local d
                if (atan2(dy, dx) / rad - from) % 360 <= to - from then
                    d = math.abs(dist - r)
                else -- past an end: its round cap
                    local ex0, ey0, ex1, ey1 = px + 0.5 - x0, py + 0.5 - y0, px + 0.5 - x1, py + 0.5 - y1
                    d = math.sqrt(math.min(ex0 * ex0 + ey0 * ey0, ex1 * ex1 + ey1 * ey1))
                end
                local c = math.min(1, half + 0.5 - d)
                if c >= 1 or (not smooth and c >= 0.5) then
                    bb:setPixel(px, py, color)
                elseif smooth and c > 0 then
                    bb:setPixelAdd(px, py, color, math.floor(c * 255 + 0.5))
                end
            end
        end
    end
end

return Drawing
