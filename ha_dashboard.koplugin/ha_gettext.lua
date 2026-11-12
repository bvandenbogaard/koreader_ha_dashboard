--[[
Translations for the plugin, used like KOReader's gettext: `local _ = require("ha_gettext")`.

A text is looked up in KOReader's own catalog first, so texts the plugin shares
with KOReader ("Cancel", "Save", "on") use KOReader's translation. Texts only
the plugin uses come from l10n/<language>.po in the plugin folder, named like
KOReader's languages (nl_NL.po, de.po). l10n/ha_dashboard.pot lists them all.
]]

local GetText = require("gettext")

local HAGetText = {
    -- The plugin's translations; tests point this elsewhere.
    l10n_dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/l10n",
}

local ESCAPES = { n = "\n", t = "\t", ['"'] = '"', ["\\"] = "\\" }

--- A PO string with its escapes (\n, \t, \", \\) turned into the characters.
---@param text string
---@return string
local function unescape(text)
    return (text:gsub("\\(.)", ESCAPES))
end

--- Read the translations from the text of a .po file.
--- Untranslated and fuzzy entries are left out, so those texts stay in English.
---@param text string "Contents of a .po file"
---@return table "msgid -> translation"
function HAGetText.parsePo(text)
    local catalog = {}
    local entry, field = {}, nil

    local function finish()
        if entry.msgid and entry.msgid ~= "" and entry.msgstr and entry.msgstr ~= "" and not entry.fuzzy then
            catalog[entry.msgid] = entry.msgstr
        end
        entry, field = {}, nil
    end

    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r$", "")
        if line:match("^%s*$") then
            finish()
        elseif line:match("^#,") then
            if line:find("fuzzy", 1, true) then
                entry.fuzzy = true
            end
        elseif not line:match("^#") then
            local key, value = line:match('^(msg[%w_%[%]]+)%s+"(.*)"%s*$')
            if key then
                if key == "msgid" and entry.msgid then
                    finish() -- next entry without a blank line in between
                end
                field = key
                entry[key] = unescape(value)
            else
                local continued = line:match('^%s*"(.*)"%s*$')
                if continued and field then
                    entry[field] = entry[field] .. unescape(continued)
                end
            end
        end
    end
    finish()
    return catalog
end

local loaded_lang, catalog = nil, {}

--- The plugin's catalog for a language, read once: nl_NL.po, or else nl.po.
---@param lang string|nil "KOReader language, e.g. nl_NL; C means English"
---@return table "msgid -> translation"
function HAGetText.catalogFor(lang)
    if lang ~= loaded_lang then
        loaded_lang, catalog = lang, {}
        if lang and lang ~= "C" then
            for _, name in ipairs({ lang, lang:match("^(%a+)_") }) do
                local file = io.open(HAGetText.l10n_dir .. "/" .. name .. ".po", "r")
                if file then
                    catalog = HAGetText.parsePo(file:read("*a"))
                    file:close()
                    break
                end
            end
        end
    end
    return catalog
end

--- Forget the loaded catalog. Only for tests, after changing l10n_dir.
function HAGetText.reset()
    loaded_lang, catalog = nil, {}
end

return setmetatable(HAGetText, {
    __call = function(_, msgid)
        local translated = GetText(msgid)
        if translated ~= msgid then
            return translated
        end
        return HAGetText.catalogFor(GetText.current_lang)[msgid] or msgid
    end,
})
