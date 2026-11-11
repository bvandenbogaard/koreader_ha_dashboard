-- luacheck configuration, modelled on KOReader's own .luacheckrc.
-- Run from the repository root: luacheck .

-- KOReader runs on LuaJIT (Lua 5.1 + LuaJIT extensions).
std = "luajit"

-- KOReader's global settings objects, in case the plugin starts using them.
read_globals = {
    "G_reader_settings",
    "G_defaults",
}

-- Unused `self` and callback arguments are normal in KOReader widget code.
unused_args = false
self = false

ignore = {
    "631",    -- line is too long
}

exclude_files = {
    "spec/fixtures/",
    ".claude/",
}

-- Test files use busted's globals (describe, it, assert, ...).
files["spec/"] = {
    std = "+busted",
}
