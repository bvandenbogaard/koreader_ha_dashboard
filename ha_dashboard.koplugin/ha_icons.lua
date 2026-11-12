--[[
Material Design Icons for tiles, fetched from the user's own Home Assistant.

Home Assistant's frontend serves the MDI icons it uses itself, publicly:
  /static/mdi/iconMetadata.json   MDI version and "parts": alphabetical ranges of icon names
  /static/mdi/<part file>.json    { icon name = SVG path data }
  /static/mdi/iconList.json       every icon name with search keywords
Icons are fetched on demand and saved as SVG files in KOReader's cache folder
(outside the plugin folder, so uploads keep them), and the metadata and icon list
are cached there too, so icons keep working offline. The plugin ships no icons,
but files put in its icons/ folder (e.g. icons/mdi/lamp.svg) are used first.

Icon names are Home Assistant's, like "mdi:lamp", kept as files like mdi/lamp.svg
(file names can't hold a colon on e-readers' FAT storage). Other names, such as
KOReader's own "appbar.settings", are always available.
]]

local json = require("json")
local logger = require("logger")
local HAUtil = require("ha_util")

local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
if not ok_lfs then
    lfs = require("lfs") -- outside KOReader, e.g. in tests
end

local SVG = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="%s"/></svg>\n'
local SHIPPED_EXTS = { ".svg", ".png" }

---@class HAIcons
local HAIcons = {}
HAIcons.__index = HAIcons

-- Last resort when no candidate icon is available: KOReader's own settings icon.
HAIcons.DEFAULT_ICON = "appbar.settings"

--- The plugin's own icons folder, for custom icons; it doesn't have to exist.
function HAIcons.shippedDir()
    return (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/icons"
end

--- Where fetched icons are kept: KOReader's cache folder.
function HAIcons.defaultCacheDir()
    return require("datastorage"):getDataDir() .. "/cache/ha_dashboard/icons"
end

--- Create the icon store.
---@param o table "client (HAClient), and optionally cache_dir and shipped_dir"
---@return HAIcons
function HAIcons:new(o)
    o = o or {}
    o.cache_dir = o.cache_dir or HAIcons.defaultCacheDir()
    o.shipped_dir = o.shipped_dir or HAIcons.shippedDir()
    o.failed = {}  -- icons that couldn't be fetched this session
    o.parts = {}   -- part file -> { icon name -> path data }
    return setmetatable(o, self)
end

--- Whether a file exists.
---@param path string
---@return boolean
local function exists(path)
    return lfs.attributes(path, "mode") == "file"
end

--- Create a folder and any missing parent folders.
---@param path string
local function makeDir(path)
    local sofar = path:sub(1, 1) == "/" and "" or "."
    for segment in path:gmatch("[^/]+") do
        sofar = sofar .. "/" .. segment
        if lfs.attributes(sofar, "mode") ~= "directory" then
            lfs.mkdir(sofar)
        end
    end
end

--- A file's contents, or nil when it can't be read.
---@param path string
---@return string|nil
local function readFile(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

--- Write a file, creating its folder if needed.
---@param path string
---@param text string
---@return boolean "Whether it was written"
local function writeFile(path, text)
    makeDir(path:match("^(.*)/[^/]*$"))
    local file = io.open(path, "w")
    if not file then return false end
    file:write(text)
    file:close()
    return true
end

--- Whether an icon name is an MDI icon ("mdi:lamp"), which can be fetched.
---@param name string|nil
---@return boolean
local function isMdi(name)
    return name and name:match("^mdi:[%w%-]+$") ~= nil
end

--- An icon's file path below an icons folder, without extension: "mdi:lamp" -> "mdi/lamp".
---@param name string
---@return string
local function fileName(name)
    return (name:gsub(":", "/", 1))
end

--- The file for an icon, in the plugin's icons folder or fetched earlier; nil if neither.
---@param name string "e.g. mdi:lamp"
---@return string|nil
function HAIcons:path(name)
    local file = fileName(name)
    for _, ext in ipairs(SHIPPED_EXTS) do
        local shipped = self.shipped_dir .. "/" .. file .. ext
        if exists(shipped) then return shipped end
    end
    local cached = self.cache_dir .. "/" .. file .. ".svg"
    if exists(cached) then return cached end
end

--- Whether an icon can be shown right now. Non-MDI names (KOReader's own icons) always can.
---@param name string|nil
---@return boolean
function HAIcons:isAvailable(name)
    if not name then return false end
    if not isMdi(name) then return true end
    return self:path(name) ~= nil
end

--- The first available icon of the candidates (in order of preference), and the
--- MDI icons before it that could still be fetched to show a better one.
---@param candidates table "Icon names, nils allowed, best first"
---@return string "Icon to show now"
---@return string[] "Missing icons worth fetching"
function HAIcons:resolve(candidates)
    local missing = {}
    for i = 1, table.maxn(candidates) do
        local name = candidates[i]
        if name then
            if self:isAvailable(name) then
                return name, missing
            end
            if isMdi(name) and not self.failed[name] then
                table.insert(missing, name)
            end
        end
    end
    return HAIcons.DEFAULT_ICON, missing
end

--- Fetch a frontend JSON file from Home Assistant, falling back to (and refreshing) a cached copy.
---@private
function HAIcons:_cachedJson(remote_path, cache_name, version)
    local cache_path = self.cache_dir .. "/" .. cache_name
    local cached = readFile(cache_path)
    if cached and version then
        local ok, data = pcall(json.decode, cached)
        if ok and type(data) == "table" and data.version == version then
            return data.content
        end
    end
    local data, err = self.client:getFrontendJson(remote_path)
    if data then
        if version then
            writeFile(cache_path, json.encode({ version = version, content = data }))
        else
            writeFile(cache_path, json.encode(data))
        end
        return data
    end
    logger.warn("HAIcons: couldn't fetch", remote_path, err)
    if cached then
        local ok, old = pcall(json.decode, cached)
        if ok and type(old) == "table" then
            return version and old.content or old
        end
    end
end

--- Home Assistant's icon metadata: { version = "7.4.47", parts = { { start =, file = }, ... } }.
---@return table|nil
function HAIcons:metadata()
    if not self.meta then
        self.meta = self:_cachedJson("/static/mdi/iconMetadata.json", "iconMetadata.json")
    end
    return self.meta
end

--- The data file that holds an icon: the last part whose first name is <= the icon's.
---@param icon string "Icon name without prefix, e.g. lamp"
---@return string|nil
function HAIcons:partFor(icon)
    local meta = self:metadata()
    if not (meta and meta.parts) then return nil end
    local file
    for _, part in ipairs(meta.parts) do
        if part.start == nil or part.start <= icon then
            file = part.file
        else
            break
        end
    end
    return file
end

--- Download missing icons and save them to the cache. Icons Home Assistant
--- doesn't have aren't asked for again this session; when Home Assistant can't
--- be reached, they're simply tried again next time.
---@param names string[] "e.g. { "mdi:lamp" }"
---@return number "How many icons were fetched"
function HAIcons:fetch(names)
    local fetched = 0
    for _, name in ipairs(names) do
        if isMdi(name) and not self.failed[name] and not self:path(name) then
            local icon = name:sub(5)
            local file = self:partFor(icon)
            if file and not self.parts[file] then
                local part, err = self.client:getFrontendJson("/static/mdi/" .. file .. ".json")
                if type(part) == "table" then
                    self.parts[file] = part
                else
                    logger.warn("HAIcons: couldn't fetch icon data", file, err)
                end
            end
            local part = file and self.parts[file]
            if part then
                local path_data = part[icon]
                if type(path_data) == "string"
                    and writeFile(self.cache_dir .. "/" .. fileName(name) .. ".svg", SVG:format(path_data)) then
                    fetched = fetched + 1
                else
                    self.failed[name] = true -- not an icon Home Assistant knows
                end
            end
        end
    end
    return fetched
end

--- Every icon Home Assistant knows: { { name = "lamp", keywords = { ... } }, ... }.
---@return table|nil
function HAIcons:iconList()
    if not self.list then
        local meta = self:metadata()
        self.list = self:_cachedJson("/static/mdi/iconList.json", "iconList.json", meta and meta.version or "?")
    end
    return self.list
end

--- Icons whose name or keywords contain the query, names matching first.
---@param query string
---@param limit number|nil "At most this many (default 48)"
---@return string[]|nil "Icon names like mdi:lamp, or nil when the list isn't available"
function HAIcons:search(query, limit)
    local list = self:iconList()
    if not list then return nil end
    query = (query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    limit = limit or 48
    local by_name, by_keyword = {}, {}
    for _, entry in ipairs(list) do
        if type(entry.name) == "string" then
            if query == "" or entry.name:find(query, 1, true) then
                table.insert(by_name, "mdi:" .. entry.name)
            else
                for _, keyword in ipairs(entry.keywords or {}) do
                    if tostring(keyword):lower():find(query, 1, true) then
                        table.insert(by_keyword, "mdi:" .. entry.name)
                        break
                    end
                end
            end
        end
    end
    local results = {}
    for _, group in ipairs({ by_name, by_keyword }) do
        for _, name in ipairs(group) do
            if #results >= limit then return results end
            table.insert(results, name)
        end
    end
    return results
end

-- After failing to get the icon rules, wait this long before asking Home Assistant again.
local RULES_RETRY_SECONDS = 300

--- Home Assistant's rules for which icon an entity gets when it has none of its
--- own, per domain and device class, by state:
---   { light = { _ = { default = "mdi:lightbulb", state = { off = "mdi:lightbulb-off" } } },
---     binary_sensor = { door = { default = "mdi:door-closed", state = { on = "mdi:door-open" } }, ... } }
--- Asked from Home Assistant once a session (over its WebSocket API) and cached,
--- so they're there offline too. nil when not known yet.
---@return table|nil
function HAIcons:entityIcons()
    local now = os.time()
    if self.rules or (self.rules_tried and now - self.rules_tried < RULES_RETRY_SECONDS) then
        return self.rules
    end
    self.rules_tried = now

    local cache_path = self.cache_dir .. "/entityIcons.json"
    local rules, err
    if self.client then
        rules, err = self.client:getEntityIcons()
    end
    if type(rules) == "table" then
        writeFile(cache_path, json.encode(rules))
        self.rules = rules
        return rules
    end
    logger.warn("HAIcons: couldn't get Home Assistant's icon rules", err)
    -- Until Home Assistant answers, the ones it gave last time.
    local cached = readFile(cache_path)
    local ok, data = pcall(json.decode, cached or "")
    self.cached_rules = self.cached_rules or (ok and type(data) == "table" and data or nil)
    return self.cached_rules
end

--- The icons an entity's tile could show, best first (see HAUtil.entityIconCandidates),
--- using Home Assistant's icon rules when known.
---@param entity table "Entity state object from the Home Assistant API"
---@param domain string|nil "Domain to use instead of the one in the entity ID"
---@return table
function HAIcons:candidatesFor(entity, domain)
    return HAUtil.entityIconCandidates(entity, domain, self:entityIcons())
end

--- The icons available now: custom and fetched, as sorted names like mdi:lamp.
---@return string[]
function HAIcons:availableIcons()
    local seen, icons = {}, {}
    for _, dir in ipairs({ self.shipped_dir, self.cache_dir }) do
        if lfs.attributes(dir, "mode") == "directory" then
            for set in lfs.dir(dir) do
                local set_dir = dir .. "/" .. set
                if not set:match("^%.") and lfs.attributes(set_dir, "mode") == "directory" then
                    for file in lfs.dir(set_dir) do
                        local name = file:match("^([^.].*)%.svg$") or file:match("^([^.].*)%.png$")
                        if name and not seen[set .. ":" .. name] then
                            seen[set .. ":" .. name] = true
                            table.insert(icons, set .. ":" .. name)
                        end
                    end
                end
            end
        end
    end
    table.sort(icons)
    return icons
end

return HAIcons
