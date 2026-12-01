--[[
Still images for the dashboard's picture cards (see HALovelace): a file of Home
Assistant's (e.g. /local/garden.jpg), an image or person entity's picture, or
a camera's snapshot, which the reader shows as a still image: e-ink can't show
a live stream.

Images are downloaded when the dashboard loads or polls, but not every time: a
file once per session, an entity's picture when it changes, and a camera's
snapshot at most every REFRESH_SECONDS (Home Assistant's own cards refresh it
every few seconds). They're kept in KOReader's cache folder, so pictures still
show while Home Assistant can't be reached. A picture's URL may hold an access
token (an entity's picture does), so neither URLs nor file names have one.
]]

local json = require("json")
local logger = require("logger")

local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
if not ok_lfs then
    lfs = require("lfs") -- outside KOReader, e.g. in tests
end

---@class HAImages
---@field client HAClient|nil
---@field cache_dir string
local HAImages = {
    REFRESH_SECONDS = 300,
    MAX_BYTES = 10 * 1024 * 1024, -- larger images are left out: decoding them could use up the reader's memory
}
HAImages.__index = HAImages

--- Where the images are kept: KOReader's cache folder.
function HAImages.defaultCacheDir()
    return require("datastorage"):getDataDir() .. "/cache/ha_dashboard/images"
end

--- Create the store.
---@param o table "client (HAClient), and optionally cache_dir and clock (a function giving seconds since 1970)"
---@return HAImages
function HAImages:new(o)
    o = o or {}
    o.cache_dir = o.cache_dir or HAImages.defaultCacheDir()
    o.clock = o.clock or os.time
    o.fetched = {} -- key -> { version, at, failed }, this session
    return setmetatable(o, self)
end

local function u16be(data, i) return data:byte(i) * 256 + data:byte(i + 1) end
local function u16le(data, i) return data:byte(i) + data:byte(i + 1) * 256 end
local function u24le(data, i) return data:byte(i) + data:byte(i + 1) * 256 + data:byte(i + 2) * 65536 end

--- The width and height of a PNG, JPEG, GIF or WebP image, from its header;
--- nil for anything else (e.g. an error page).
---@param data string
---@return number|nil
---@return number|nil
function HAImages.imageSize(data)
    if type(data) ~= "string" then
        return nil
    end
    if data:sub(1, 8) == "\137PNG\r\n\26\n" and #data >= 24 then
        return u16be(data, 17) * 65536 + u16be(data, 19), u16be(data, 21) * 65536 + u16be(data, 23)
    elseif data:sub(1, 4) == "GIF8" and #data >= 10 then
        return u16le(data, 7), u16le(data, 9)
    elseif data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" and #data >= 30 then
        local chunk = data:sub(13, 16)
        if chunk == "VP8X" then
            return u24le(data, 25) + 1, u24le(data, 28) + 1
        elseif chunk == "VP8 " then
            return u16le(data, 27) % 16384, u16le(data, 29) % 16384
        elseif chunk == "VP8L" then
            local b1, b2, b3, b4 = data:byte(22, 25)
            return 1 + b1 + (b2 % 64) * 256, 1 + math.floor(b2 / 64) + b3 * 4 + (b4 % 16) * 1024
        end
    elseif data:sub(1, 2) == "\255\216" then
        -- JPEG: the frame header (SOF0 to SOF15, but DHT, JPG and DAC) has the size.
        local i = 3
        while i + 8 <= #data do
            if data:byte(i) ~= 255 then
                return nil
            end
            local marker = data:byte(i + 1)
            if marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
                return u16be(data, i + 7), u16be(data, i + 5)
            elseif marker == 0xD8 or marker == 0x01 or (marker >= 0xD0 and marker <= 0xD7) or marker == 0xFF then
                i = i + (marker == 0xFF and 1 or 2) -- markers without a length (or padding)
            else
                i = i + 2 + u16be(data, i + 2)
            end
        end
    end
    return nil
end

local function domainOf(entity_id)
    return type(entity_id) == "string" and entity_id:match("^([%w_]+)%.") or nil
end

--- Where a picture comes from now, for a picture tile (see HALovelace): the
--- picture for the state of its state entity, else its entity's picture (a
--- camera's snapshot, an image or person entity's picture, a media player's
--- artwork), else its image.
---@param picture table "{ image, entity, state_images, state_entity }"
---@param states table "Entity states indexed by entity ID"
---@param now number "Seconds since 1970"
---@return table|nil "{ key, path, version }: key names the image, version changes when it should be downloaded again"
function HAImages.source(picture, states, now)
    if type(picture) ~= "table" then
        return nil
    end
    local state_entity = states[picture.state_entity or picture.entity]
    local by_state = picture.state_images and state_entity and picture.state_images[state_entity.state]
    if type(by_state) == "string" then
        return { key = by_state, path = by_state, version = "" }
    end
    local entity = picture.entity and states[picture.entity]
    local attributes = entity and type(entity.attributes) == "table" and entity.attributes or {}
    local entity_picture = attributes.entity_picture
    if type(entity_picture) == "string" and entity_picture ~= "" then
        local version
        local without_token = entity_picture:gsub("[?&]token=[^&]*", "")
        if domainOf(picture.entity) == "camera" then
            -- A snapshot, every few minutes.
            version = tostring(math.floor(now / HAImages.REFRESH_SECONDS))
        elseif domainOf(picture.entity) == "media_player" then
            -- Artwork: another address for each track (not when pausing).
            version = without_token
        else
            -- A new picture: a new state (an image entity's is when it changed),
            -- or another address (its access token left out, which changes by itself).
            version = tostring(entity.state) .. " " .. without_token
        end
        return { key = picture.entity, path = entity_picture, version = version }
    end
    if type(picture.image) == "string" and picture.image ~= "" then
        return { key = picture.image, path = picture.image, version = "" }
    end
    return nil
end

--- A file name for an image: its key without anything a file name can't have.
local function fileName(key)
    local name = key:gsub("^https?://", ""):gsub("%?.*$", ""):gsub("[^%w%._-]", "_")
    if #name > 80 then
        name = name:sub(-80)
    end
    return name
end

---@private
function HAImages:_indexPath()
    return self.cache_dir .. "/images.json"
end

--- The images downloaded before: { key = { file, w, h, at } }.
---@private
function HAImages:_index()
    if not self.index then
        self.index = {}
        local file = io.open(self:_indexPath(), "r")
        if file then
            local ok, data = pcall(json.decode, file:read("*a"))
            file:close()
            if ok and type(data) == "table" then
                self.index = data
            end
        end
    end
    return self.index
end

---@private
function HAImages:_save(key, data, w, h)
    lfs.mkdir(self.cache_dir:match("^(.*)/[^/]+$") or self.cache_dir)
    lfs.mkdir(self.cache_dir)
    local name = fileName(key)
    local path = self.cache_dir .. "/" .. name
    local file = io.open(path .. ".part", "wb")
    if not file then
        logger.warn("HAImages: can't write to", self.cache_dir)
        return false
    end
    file:write(data)
    file:close()
    os.remove(path)
    os.rename(path .. ".part", path)
    local index = self:_index()
    index[key] = { file = name, w = w, h = h, at = self.clock() }
    file = io.open(self:_indexPath(), "w")
    if file then
        file:write(json.encode(index))
        file:close()
    end
    return true
end

--- Download the pictures that are new or due, see the header comment.
---@param sources table "{ { key, path, version } }, see HAImages.source"
---@return boolean "Whether a picture changed"
function HAImages:prepare(sources)
    local changed = false
    local now = self.clock()
    local seen = {}
    for _, source in ipairs(sources) do
        local fetched = self.fetched[source.key]
        local due = not fetched or fetched.version ~= source.version
            or (fetched.failed and now - fetched.at >= HAImages.REFRESH_SECONDS)
        if due and not seen[source.key] and self.client then
            seen[source.key] = true
            local data, err = self.client:getImage(source.path)
            local w, h = HAImages.imageSize(data)
            if data and #data > HAImages.MAX_BYTES then
                w, err = nil, "too large"
            elseif data and not w then
                err = "not an image"
            end
            local ok = w and self:_save(source.key, data, w, h)
            if not ok then
                logger.warn("HAImages: no picture for", source.key, err)
            end
            changed = changed or ok == true
            self.fetched[source.key] = { version = source.version, at = now, failed = not ok }
        end
    end
    return changed
end

--- The picture downloaded for a key, if any.
---@param key string
---@return table|nil "{ file = path, w, h, at = when downloaded }"
function HAImages:image(key)
    local entry = self:_index()[key]
    if type(entry) ~= "table" or type(entry.file) ~= "string" then
        return nil
    end
    local path = self.cache_dir .. "/" .. entry.file
    if not lfs.attributes(path, "mode") then
        return nil
    end
    return { file = path, w = entry.w, h = entry.h, at = entry.at }
end

return HAImages
