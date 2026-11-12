-- The plugin's settings in the demo profile: connected to the mock Home
-- Assistant, with a dashboard showing a mix of tiles. Copied over the demo
-- profile's settings on every `koreader-wsl.sh demo`, so it always starts the same.
return {
    ["base_url"] = "http://127.0.0.1:8123",
    ["token"] = "mock-token",
    ["settings_are_valid"] = true,
    ["tiles"] = {
        { id = "light.living_room", action = { domain = "light", service = "toggle", data = { entity_id = "light.living_room" } } },
        { id = "light.kitchen", action = { domain = "light", service = "toggle", data = { entity_id = "light.kitchen" } } },
        { id = "light.desk_lamp", action = { domain = "light", service = "toggle", data = { entity_id = "light.desk_lamp" } } },
        { id = "light.hallway", action = { domain = "light", service = "toggle", data = { entity_id = "light.hallway" } } },
        { id = "switch.coffee_machine", label = "Coffee", action = { domain = "switch", service = "toggle", data = { entity_id = "switch.coffee_machine" } } },
        { id = "fan.bedroom", action = { domain = "fan", service = "toggle", data = { entity_id = "fan.bedroom" } } },
        { id = "cover.garage_door", action = { domain = "cover", service = "toggle", data = { entity_id = "cover.garage_door" } } },
        { id = "lock.front_door", action = { domain = "lock", service = "lock", data = { entity_id = "lock.front_door" } } },
        { id = "sensor.living_room_temperature", label = "Temperature", action = { domain = "sensor", data = { entity_id = "sensor.living_room_temperature" } } },
        { id = "sensor.living_room_humidity", label = "Humidity", action = { domain = "sensor", data = { entity_id = "sensor.living_room_humidity" } } },
        { id = "sensor.power_usage", action = { domain = "sensor", data = { entity_id = "sensor.power_usage" } } },
        { id = "climate.thermostat", action = { domain = "climate", data = { entity_id = "climate.thermostat" } } },
        { id = "scene.movie_night", action = { domain = "scene", service = "turn_on", data = { entity_id = "scene.movie_night" } } },
        { id = "light.garden", action = { domain = "light", service = "toggle", data = { entity_id = "light.garden" } } },
    },
}
