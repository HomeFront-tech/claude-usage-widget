-- "Tell me when one turns red" (config.lua usage.alert_red): which limits to announce. A
-- limit is announced when its bar turns red, at the red level or when the provider itself
-- says critical, and then stays quiet until a new reset window or a drop below yellow
-- (also works for limits without reset times). State is kept by the caller; old boolean
-- entries still mean already announced until a reset identity can be remembered.

local A = {}
local P = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/providers.lua")
local RESET_JITTER = 300 -- the API can shift the same reset by a few minutes

-- items: the limits and credits that show (P.visible, so hidden ones never alert).
-- Returns the items to announce now and the state, updated in place.
function A.check(state, id, items, s)
  local fires = {}
  if not s.alert_red then return fires, state end
  for _, it in ipairs(items or {}) do
    local key, level = id .. "|" .. it.label, P.level(it.pct, it.severity, s)
    local reset = type(it.resets_at) == "number" and it.resets_at or nil
    local previous = state[key]
    if type(previous) == "table" and reset and previous.reset
        and math.abs(reset - previous.reset) > RESET_JITTER then
      previous = nil -- re-arm even when the first sample of this window is already hot
    elseif previous and reset and (type(previous) ~= "table" or not previous.reset) then
      previous = { reset = reset }
    end
    state[key] = previous
    if level == "hot" and not previous then
      state[key] = reset and { reset = reset } or true
      fires[#fires + 1] = it
    elseif level == "ok" then
      state[key] = nil
    end
  end
  return fires, state
end

-- "Heads up: Codex Week is at 91%. Resets Mon 9:00 AM."
function A.line(name, it, resetPhrase)
  local line = string.format("Heads up: %s %s is at %d%%.", name, it.label, math.floor(it.pct + 0.5))
  if resetPhrase and resetPhrase ~= "" then line = line .. " " .. resetPhrase .. "." end
  return line
end

return A
