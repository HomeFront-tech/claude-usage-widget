-- usage_alerts.lua: "Tell me when one turns red" says each limit once, and again only after
-- a new reset window or a drop back below yellow (a raised cap or a reset without a time).
return function(t, dir)
  local P, A = dofile(dir .. "/providers.lua"), dofile(dir .. "/usage_alerts.lua")
  local on, state = P.settings({ usage = { alert_red = true } }), {}
  local fires
  fires, state = A.check(state, "codex", { { label = "Week", pct = 91 } }, on)
  t.eq(#fires, 1, "turning red fires")
  t.eq(fires[1].label, "Week", "the item that fired")
  t.ok(state["codex|Week"], "remembered")
  t.eq(#A.check(state, "codex", { { label = "Week", pct = 95 } }, on), 0, "no repeat while red")
  t.eq(#A.check(state, "codex", { { label = "Week", pct = 80 } }, on), 0, "yellow doesn't re-arm")
  t.ok(state["codex|Week"], "still fired")
  A.check(state, "codex", { { label = "Week", pct = 10 } }, on)
  t.eq(state["codex|Week"], nil, "a drop below yellow re-arms")
  t.eq(#A.check(state, "codex", { { label = "Week", pct = 92 } }, on), 1, "fires again next window")
  t.eq(#A.check({}, "codex", { { label = "Week", pct = 40, severity = "critical" } }, on), 1, "critical fires below red")
  t.eq(#A.check({}, "openrouter", { { label = "This month", used = 46, limit = 50, pct = 92 } }, on), 1, "credits fire")
  local two = {}
  t.eq(#A.check(two, "codex", { { label = "Week", pct = 95 }, { label = "5-hour", pct = 99 } }, on), 2, "each limit on its own")
  t.eq(#A.check(two, "claude", { { label = "Week", pct = 95 } }, on), 1, "the same label on another AI is its own")
  local quiet = {}
  t.eq(#A.check(quiet, "codex", { { label = "Week", pct = 99 } }, P.settings({})), 0, "off by default")
  t.eq(next(quiet), nil, "nothing stored")
  local windows = {}
  local function hot(reset)
    return #A.check(windows, "codex", { { label = "Week", pct = 95, resets_at = reset } }, on)
  end
  t.eq(hot(10000), 1, "first hot window alerts")
  t.eq(hot(10180), 0, "three minutes of reset jitter does not repeat")
  t.eq(hot(9700), 0, "five minutes backward is still the same window")
  t.eq(hot(nil), 0, "missing reset does not forget the remembered window")
  t.eq(hot(10000 + 7 * 86400), 1, "missed reset re-arms an already hot new window")
  t.eq(hot(10000 + 7 * 86400), 0, "new window only alerts once")
  t.eq(hot(10000 + 14 * 86400), 1, "successive hot windows each alert")
  local legacy = { ["codex|Week"] = true }
  t.eq(#A.check(legacy, "codex", { { label = "Week", pct = 95, resets_at = 10000 } }, on), 0,
    "legacy fired state learns its window without repeating")
  t.eq(#A.check(legacy, "codex", { { label = "Week", pct = 95, resets_at = 20000 } }, on), 1,
    "migrated state re-arms next window")
  t.eq(A.line("Codex", { label = "Week", pct = 91.4 }, "Resets Mon 9:00 AM"), "Heads up: Codex Week is at 91%. Resets Mon 9:00 AM.", "line")
  t.eq(A.line("OpenRouter", { label = "This month", used = 46, limit = 50, pct = 92 }, ""), "Heads up: OpenRouter This month is at 92%.",
    "no reset")
end
