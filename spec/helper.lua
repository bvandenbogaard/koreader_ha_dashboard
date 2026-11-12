-- Stubs for KOReader modules, so plugin code can be loaded outside KOReader.

-- gettext: like KOReader's, a callable table with the current language.
-- Returns texts untranslated, as KOReader does in English ("C").
package.preload["gettext"] = function()
    return setmetatable({ current_lang = "C" }, {
        __call = function(_, msg) return msg end,
    })
end
