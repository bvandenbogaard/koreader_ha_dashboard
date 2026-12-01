--[[
A climate entity's target temperature, as Home Assistant's thermostat card and
target temperature feature set it: one target (`temperature`), or a range
(`target_temp_low` and `target_temp_high`, e.g. while heating and cooling),
between the entity's min_temp and max_temp in steps of its target_temp_step
(else 0.5 °C or 1 °F, as Home Assistant's frontend). The plus and minus buttons
step the value; a tap shows the new value at once, and it's sent a moment after
the last tap (DELAY_SECONDS), as Home Assistant does, so a few taps make one
service call (climate.set_temperature).
]]

local HAClimate = {
    DELAY_SECONDS = 1.5,
}

-- Home Assistant's defaults when a climate entity doesn't say (climate/const.py).
local DEFAULT_LIMITS = { ["°C"] = { 7, 35 }, ["°F"] = { 45, 95 } }

--- What can be set of a climate entity now.
---@param entity table "Entity state object from the Home Assistant API"
---@param unit string|nil "Home Assistant's temperature unit, °C or °F"
---@param pending table|nil "Values set on the reader, not yet in the state: { temperature } or { low, high }"
---@return table "{ kind = "single", "range" or "none", values = { temperature } or { low, high },
---  min, max, step, current }"
function HAClimate.targets(entity, unit, pending)
    local attributes = type(entity.attributes) == "table" and entity.attributes or {}
    local limits = DEFAULT_LIMITS[unit] or DEFAULT_LIMITS["°C"]
    local result = {
        min = tonumber(attributes.min_temp) or limits[1],
        max = tonumber(attributes.max_temp) or limits[2],
        step = tonumber(attributes.target_temp_step) or (unit == "°F" and 1 or 0.5),
        current = tonumber(attributes.current_temperature),
        kind = "none",
    }
    if result.step <= 0 then
        result.step = 0.5
    end
    local temperature = tonumber(attributes.temperature)
    local low, high = tonumber(attributes.target_temp_low), tonumber(attributes.target_temp_high)
    if temperature then
        result.kind = "single"
        result.values = { temperature = pending and pending.temperature or temperature }
    elseif low and high then
        result.kind = "range"
        result.values = { low = pending and pending.low or low, high = pending and pending.high or high }
    end
    return result
end

--- A value a step up (direction 1) or down (-1), on the step grid, within the limits.
---@param value number
---@param direction number "1 or -1"
---@param targets table "From HAClimate.targets"
---@return number
function HAClimate.stepped(value, direction, targets)
    local step = targets.step
    local next_value = (math.floor(value / step + 0.5) + direction) * step
    -- Rounded to the step's decimals, so 0.1 steps don't become 20.300000000000001.
    next_value = tonumber(string.format("%.4f", next_value))
    return math.max(targets.min, math.min(targets.max, next_value))
end

--- The values after a tap on plus or minus of one of them: a range's low end
--- stays at or below its high end.
---@param targets table "From HAClimate.targets"
---@param which string "temperature, low or high"
---@param direction number "1 or -1"
---@return table "The new values"
function HAClimate.change(targets, which, direction)
    local values = {}
    for k, v in pairs(targets.values) do values[k] = v end
    values[which] = HAClimate.stepped(values[which], direction, targets)
    if which == "low" then
        values.low = math.min(values.low, values.high)
    elseif which == "high" then
        values.high = math.max(values.high, values.low)
    end
    return values
end

--- The service call that sets the values.
---@param entity_id string
---@param values table "{ temperature } or { low, high }"
---@return string domain
---@return string service
---@return table data
function HAClimate.serviceCall(entity_id, values)
    local data = { entity_id = entity_id }
    if values.temperature then
        data.temperature = values.temperature
    else
        data.target_temp_low, data.target_temp_high = values.low, values.high
    end
    return "climate", "set_temperature", data
end

--- How many decimals a value shows: as many as the step has.
---@param step number
---@return number
function HAClimate.decimals(step)
    if step >= 1 and step % 1 == 0 then
        return 0
    elseif (step * 10) % 1 == 0 then
        return 1
    end
    return 2
end

return HAClimate
