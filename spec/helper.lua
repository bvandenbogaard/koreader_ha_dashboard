-- Stubs for KOReader modules, so plugin code can be loaded outside KOReader.

-- gettext: return the message untranslated.
package.preload["gettext"] = function()
    return function(msg) return msg end
end
