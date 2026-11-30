-- The plugin's settings in the demo profile: connected to the mock Home
-- Assistant, showing its default dashboard (scripts/mock_ha/data/dashboards.json).
-- Copied over the demo profile's settings on every `koreader-wsl.sh demo`, so it
-- always starts the same.
return {
    ["base_url"] = "http://127.0.0.1:8123",
    ["token"] = "mock-token",
    ["settings_are_valid"] = true,
}
