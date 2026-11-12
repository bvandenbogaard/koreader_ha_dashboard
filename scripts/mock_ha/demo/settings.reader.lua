-- KOReader's own settings for a new demo profile (only used when the profile
-- has none yet): English, no quickstart guide, grayscale like an e-reader (which
-- also skips the notice about color), and the HTTP Inspector on
-- http://localhost:8080/koreader/ for driving and screenshotting KOReader.
return {
    ["language"] = "C",
    ["quickstart_shown_version"] = 999999999999,
    ["color_rendering"] = false,
    ["httpinspector"] = {
        ["autostart"] = true,
        ["port"] = 8080,
    },
}
