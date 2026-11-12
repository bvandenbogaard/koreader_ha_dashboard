-- The plugin's own translations, and how they combine with KOReader's.

local function tempDir()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p '" .. dir .. "'"))
    return dir
end

local function writeFile(path, text)
    local file = assert(io.open(path, "w"))
    file:write(text)
    file:close()
end

describe("HAGetText.parsePo", function()
    local HAGetText

    setup(function()
        package.loaded["ha_gettext"] = nil
        HAGetText = require("ha_gettext")
    end)

    it("reads translations, including texts split over several lines", function()
        local catalog = HAGetText.parsePo([[
# A comment
msgid ""
msgstr ""
"Language: nl_NL\n"

#: ha_dashboard_dialog.lua
msgid "Loading…"
msgstr "Laden…"

msgid ""
"Welcome!\n"
"Please set your URL."
msgstr ""
"Welkom!\n"
"Stel je URL in."
]])
        assert.are.equal("Laden…", catalog["Loading…"])
        assert.are.equal("Welkom!\nStel je URL in.", catalog["Welcome!\nPlease set your URL."])
        assert.is_nil(catalog[""]) -- the header isn't a translation
    end)

    it("unescapes quotes, backslashes and tabs", function()
        local catalog = HAGetText.parsePo('msgid "Say \\"hi\\"\\t\\\\"\nmsgstr "Zeg \\"hoi\\"\\t\\\\"\n')
        assert.are.equal('Zeg "hoi"\t\\', catalog['Say "hi"\t\\'])
    end)

    it("skips untranslated and fuzzy entries, so they stay in English", function()
        local catalog = HAGetText.parsePo([[
msgid "Label"
msgstr ""

#, fuzzy
msgid "Service"
msgstr "Dienst?"

msgid "Entity ID"
msgstr "Entiteit-ID"
]])
        assert.is_nil(catalog["Label"])
        assert.is_nil(catalog["Service"])
        assert.are.equal("Entiteit-ID", catalog["Entity ID"])
    end)

    it("copes with Windows line endings and entries without a blank line between them", function()
        local catalog = HAGetText.parsePo('msgid "A"\r\nmsgstr "a"\r\nmsgid "B"\r\nmsgstr "b"\r\n')
        assert.are.same({ A = "a", B = "b" }, catalog)
    end)
end)

describe("the shipped translations", function()
    local HAGetText

    setup(function()
        package.loaded["ha_gettext"] = nil
        HAGetText = require("ha_gettext")
    end)

    local function read(path)
        local file = assert(io.open(path, "r"))
        local text = file:read("*a")
        file:close()
        return text
    end

    local function placeholders(text)
        local found = {}
        for p in text:gmatch("%%%d") do table.insert(found, p) end
        table.sort(found)
        return table.concat(found, " ")
    end

    it("translate every text in the template, keeping placeholders and line breaks", function()
        local dir = "ha_dashboard.koplugin/l10n"
        local template = {}
        for msgid in read(dir .. "/ha_dashboard.pot"):gmatch('\nmsgid "([^"]+)"') do
            table.insert(template, msgid)
        end
        assert.is_true(#template > 20)

        local languages = 0
        for name in io.popen("ls " .. dir):lines() do
            local lang = name:match("^(.+)%.po$")
            if lang then
                languages = languages + 1
                local catalog = HAGetText.parsePo(read(dir .. "/" .. name))
                local count = 0
                for msgid, msgstr in pairs(catalog) do
                    count = count + 1
                    assert.are.equal(placeholders(msgid), placeholders(msgstr), lang .. ": " .. msgid)
                    assert.are.equal(select(2, msgid:gsub("\n", "")), select(2, msgstr:gsub("\n", "")), lang .. ": " .. msgid)
                end
                for _, msgid in ipairs(template) do
                    assert.is_string(catalog[msgid], lang .. " misses " .. msgid)
                end
                assert.is_true(count >= #template, lang)
            end
        end
        assert.is_true(languages > 0)
    end)
end)

describe("ha_gettext", function()
    local GetText, _, dir

    before_each(function()
        dir = tempDir()
        writeFile(dir .. "/nl_NL.po", 'msgid "Loading…"\nmsgstr "Laden…"\n\nmsgid "Cancel"\nmsgstr "Stop"\n')
        writeFile(dir .. "/de.po", 'msgid "Loading…"\nmsgstr "Laden…"\n\nmsgid "Label"\nmsgstr "Bezeichnung"\n')

        -- KOReader's catalog, which knows "Cancel" but not the plugin's texts.
        GetText = setmetatable({ current_lang = "C" }, {
            __call = function(self, msg)
                local koreader = { nl_NL = { Cancel = "Annuleren" }, de_DE = { Cancel = "Abbrechen" } }
                return (koreader[self.current_lang] or {})[msg] or msg
            end,
        })
        package.loaded["gettext"] = GetText
        package.loaded["ha_gettext"] = nil
        _ = require("ha_gettext")
        _.l10n_dir = dir
        _.reset()
    end)

    after_each(function()
        os.execute("rm -rf '" .. dir .. "'")
        package.loaded["gettext"] = nil
        package.loaded["ha_gettext"] = nil
    end)

    it("leaves texts in English when KOReader is in English", function()
        assert.are.equal("Loading…", _("Loading…"))
    end)

    it("uses the plugin's translation for texts KOReader doesn't have", function()
        GetText.current_lang = "nl_NL"
        assert.are.equal("Laden…", _("Loading…"))
    end)

    it("prefers KOReader's translation for texts KOReader also uses", function()
        GetText.current_lang = "nl_NL"
        assert.are.equal("Annuleren", _("Cancel"))
    end)

    it("falls back to the language without its region, e.g. de_DE to de", function()
        GetText.current_lang = "de_DE"
        assert.are.equal("Bezeichnung", _("Label"))
    end)

    it("leaves texts in English for a language without a file", function()
        GetText.current_lang = "fr"
        assert.are.equal("Loading…", _("Loading…"))
    end)

    it("follows a change of language", function()
        GetText.current_lang = "nl_NL"
        assert.are.equal("Laden…", _("Loading…"))
        GetText.current_lang = "C"
        assert.are.equal("Loading…", _("Loading…"))
    end)
end)
