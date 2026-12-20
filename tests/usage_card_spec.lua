-- The card's drawn text: a Claude-only card stays exactly as it was before other AIs.
return function(t, dir)
  local W = dofile(dir .. "/usage_widget.lua")
  local function texts(els)
    local out = {}
    for _, e in ipairs(els) do
      if e.type == "text" then out[#out + 1] = e.text:getString() end
    end
    return out
  end
  local now = os.time()
  local CLAUDE = { ok = true, plan = "max", fetched_at = now - 30,
    limits = { { label = "Current session", pct = 72, severity = "normal", resets_at = now + 2 * 3600 + 13 * 60 + 30 },
               { label = "Week · all models", pct = 38, severity = "normal" } },
    credits = { { label = "Extra usage", used = 3.2, limit = 20, pct = 16 } },
    breakdown = { { name = "Opus", pct = 30 } } }
  local CLAUDE_TEXT = "Claude|Max · just now|Reading Claude Code's logs…|Tokens · 24h|Open chart ›|Current session|72%|"
    .. "Resets in 2 hr 13 min|Week · all models|38%||Extra usage|$3.20 / $20||This week: Opus 30%"
  local function claudeOnly(name)
    t.eq(table.concat(texts((W.elements(now))), "|"), CLAUDE_TEXT, name)
  end

  -- colour levels and Claude's settings come from config.lua's usage table; the spec
  -- starts from empty settings so a developer's own config.lua (other AIs on) can't leak in
  local P = dofile(dir .. "/providers.lua")
  W.inject({ settings = P.settings({}), data = CLAUDE, lastError = false, tokens = false })
  claudeOnly("Claude-only card text")

  t.ok(W.barColor(72) == W.C.warn and W.barColor(91) == W.C.hot and W.barColor(10) == W.C.ok, "default levels")
  t.ok(W.barColor(10, "critical") == W.C.hot, "API severity wins")
  W.inject({ settings = P.settings({ usage = { warn_at = 50, hot_at = 80 } }) })
  t.ok(W.barColor(60) == W.C.warn and W.barColor(85) == W.C.hot, "the user's levels")
  W.inject({ settings = P.settings({ usage = { providers = { claude = { hide = { "Week · all models" } } } } }), data = CLAUDE })
  t.ok(not table.concat(texts((W.elements(now))), "|"):find("Week · all models", 1, true), "hidden Claude limit left off")
  W.inject({ settings = P.settings({ usage = { providers = { claude = { refresh = 600 } } } }) })
  t.ok(not W.isStale(now - 20 * 60, now), "slower Claude refresh, later grey")
  W.inject({ settings = P.settings({}), data = CLAUDE })
  t.ok(W.isStale(now - 20 * 60, now), "default refresh, grey after 15 min")
  claudeOnly("Claude-only card text with the default settings")

  -- other AIs: small rows under Claude, each showing its tightest limit
  local function text() return table.concat(texts((W.elements(now))), "|") end
  local multi = P.settings({ usage = { order = { "claude", "codex", "openrouter", "grok_plan" },
    providers = { grok_plan = { plan = "SuperGrok", renews_day = 14 } } } })
  local CODEX = { ok = true, provider = "codex", fetched_at = now - 30,
    limits = { { label = "5-hour", pct = 12 }, { label = "Week", pct = 41 } } }
  W.inject({ settings = multi, data = CLAUDE, results = { codex = CODEX }, errors = { openrouter = "Key not accepted" } })
  local renew = P.grokPlan({ plan = "SuperGrok", renews_day = 14 }, now).facts[1]
  t.ok(text():find("This week: Opus 30%|Other AIs|Codex|41% wk|OpenRouter|—|Key not accepted|Grok|" .. renew, 1, true),
    "Other AIs under Claude")
  t.eq(#W.otherRows, 3, "one click band per row")
  t.eq(W.otherRows[2] and W.otherRows[2].id, "openrouter", "bands in order")
  t.ok(W.otherRows[1] and W.otherRows[2] and W.otherRows[1].bottom <= W.otherRows[2].top, "bands don't overlap")
  local items = W.providerMenuItems("codex")
  t.eq(items[1].title .. "|" .. items[2].title, "5-hour  12%|Week  41%", "menu lists every limit")
  t.eq(items[#items].title, "Check now", "check now last")
  t.eq(#W.others(), 3, "others for the buddy's text")
  t.eq(W.others()[1].res, CODEX, "with their numbers")
  t.eq(W.current(), CLAUDE, "Claude data while Claude is on")

  W.inject({ settings = P.settings({ usage = { order = { "codex", "grok_plan" } } }), data = CLAUDE, results = { codex = CODEX } })
  local s = text()
  t.ok(s:find("^Codex|") and s:find("5-hour|12%", 1, true) and s:find("Other AIs|Grok", 1, true), "Codex leads when Claude is off")
  t.ok(not s:find("Tokens · 24h", 1, true) and not s:find("Reading Claude", 1, true), "no Claude strip when Claude is off")
  t.eq(W.current(), nil, "no Claude data when Claude is off")

  W.inject({ settings = multi, data = CLAUDE, results = { codex = { ok = true, fetched_at = now - 905, limits = { { label = "Week", pct = 41 } } } } })
  t.ok(text():find("From ", 1, true), "a stale row says when it's from")
  W.inject({ settings = multi, data = CLAUDE, results = { codex = { ok = true, blocked = true, fetched_at = now, limits = {} } } })
  t.ok(text():find("Codex|Blocked", 1, true), "blocked says so")
  W.inject({ settings = multi, data = CLAUDE, results = { codex = { ok = true, fetched_at = now, limits = { { pct = "x" }, "junk" } } } })
  t.ok(pcall(W.elements, now), "a junk saved result still draws")
  W.inject({ settings = multi, data = CLAUDE, results = {
    codex = { ok = true, limits = { { label = "Week", pct = 41, resets_at = "soon" } } },
    openrouter = { ok = true, fetched_at = "yesterday", credits = { { label = "This month", used = 5, limit = 50, pct = 10 } } } } })
  local drew, out = pcall(W.elements, now)
  t.ok(drew, "results with junk times still draw")
  t.ok(drew and table.concat(texts(out), "|"):find(CLAUDE_TEXT, 1, true) == 1, "and Claude's section is untouched")
  t.ok(pcall(W.providerMenuItems, "codex"), "the menu copes with a junk reset time")
  W.inject({ settings = P.settings({ usage = { order = { "codex" } } }), results = { codex = { ok = true, fetched_at = "x", limits = {} } } })
  t.ok(pcall(W.elements, now), "a lead AI with a junk time still draws")
  -- a red alert whose say or Telegram send breaks never stops the card's redraw after a check
  local ALERTS, realBuddy, savedAlerts = "claudeUsageWidget.alerts", ClaudeBuddy, hs.settings.get("claudeUsageWidget.alerts")
  local alertOK = pcall(function()
    hs.settings.set(ALERTS, nil)
    ClaudeBuddy = { alert = function() error("telegram down") end }
    W.inject({ settings = P.settings({ usage = { order = { "claude", "codex" }, alert_red = true } }) })
    W.checkAlerts("codex", { ok = true, limits = { { label = "Week", pct = 95 } } })
  end)
  ClaudeBuddy = realBuddy
  hs.settings.set(ALERTS, savedAlerts)
  t.ok(alertOK, "a broken alert path is contained")

  local periodKey = "claudeUsageWidget.valuePeriod"
  local oldPeriod = hs.settings.get(periodKey)
  local periodOK, periodErr = pcall(function()
    hs.settings.set(periodKey, "session")
    W.inject({ settings = P.settings({}), data = { ok = true, fetched_at = now,
      limits = { { label = "Week · all models", pct = 25 } } }, lastError = false,
      tokens = { tokens24h = 999950, cost24h = 0.25, periods = { list = {
        today = { value = 10, paid = 2, missing = 2, partial = 3 }, session = { value = 99 } } } },
      tokenHealth = { lastSuccess = now - 901 } })
    t.eq(W.selected(), "today", "missing session falls back to Today")
    t.eq(W.valuePeriods()[1].key, "today", "missing session is not offered")
    local drawn = text():gsub("\n", " ")
    t.ok(drawn:find("API value  Today", 1, true), "Today is drawn for a stored Session preference")
    t.ok(not drawn:find("Current session", 1, true), "no invented session limit is drawn")
    t.ok(drawn:find("1.0M tokens", 1, true) and drawn:find("≈$0.25", 1, true), "24h cost retains cents and token units promote")
    t.ok(drawn:find("≥$10.00", 1, true) and drawn:find("≥5.0× your plan", 1, true), "card displays value and multiple floors")
    t.ok(drawn:find("2 days missing", 1, true) and drawn:find("3 days partial", 1, true), "both coverage counts survive drawing")
    local function tokenNoteOnce(below)
      local drawn = text():gsub("\n", " ")
      local _, count = drawn:gsub("tokens as of", "")
      t.eq(count, 1, "token freshness is drawn exactly once")
      t.ok(drawn:find(below, 1, true) < drawn:find("tokens as of", 1, true), "token freshness follows " .. below)
    end
    tokenNoteOnce("API value")
    W.inject({ tokenHealth = { lastSuccess = now, lastError = "Token scan failed" } })
    t.ok(text():find("scan failed", 1, true), "failed scan remains visible beside fresh plan numbers")
    tokenNoteOnce("API value")
    local withPeriods = W.tokens
    W.inject({ tokens = { tokens24h = 7 } })
    tokenNoteOnce("24h:")
    t.ok(not text():find("API value", 1, true), "no value row without periods")
    W.inject({ tokens = withPeriods, data = false })
    tokenNoteOnce("24h:")
    t.ok(not text():find("API value", 1, true), "no value row before plan data")
    W.inject({ data = CLAUDE })
    for _, seconds in ipairs({ 12 * 3600, 24 * 3600 - 1 }) do
      W.inject({ gap = { from = now - seconds, to = now } })
      t.ok(not text():find("No checks for", 1, true), "card omits gap below one day: " .. seconds)
      t.eq(W.current().gap, nil, "short gap is absent from brain snapshot")
    end
    W.inject({ gap = { from = now - 24 * 3600, to = now } })
    t.ok(text():gsub("\n", " "):find("No checks for 1 day", 1, true), "card shows gap at exactly one day")
    t.ok(text():find("Week · all models", 1, true), "on-screen limits retain middle dots")
    W.inject({ data = CLAUDE, lastError = "Offline", gap = { from = now - 6 * 86400, to = now } })
    local current = W.current()
    t.eq(current.error, "Offline", "spoken usage receives current error with old data")
    t.eq(current.limits, CLAUDE.limits, "retained numbers still available")
    t.eq(CLAUDE.error, nil, "the saved good result is not mutated")
    t.ok(current.gap and text():gsub("\n", " "):find("No checks for 6 days", 1, true), "startup gap reaches card and brain snapshot")
    t.eq(W.valuePeriods()[1].key, "session", "session option returns with a real limit")
    W.inject({ data = false })
    t.eq(W.current().error, "Offline", "first plan failure is exposed without old data")
  end)
  hs.settings.set(periodKey, oldPeriod)
  t.ok(periodOK, "session/freshness drawing test ran: " .. tostring(periodErr))
  W.inject({ settings = P.settings({}), data = CLAUDE, lastError = false, tokens = false,
    tokenHealth = {}, gap = false, results = {}, errors = {} })
  claudeOnly("Claude-only card text after other AIs")
  t.eq(#W.otherRows, 0, "no Other AIs rows for Claude only")

  -- a live Claude Code voice call (voice_call.lua): one line under the header, pushing the rest down
  local plain, plainH = W.elements(now)
  W.inject({ callLine = "● On a voice call · garden" })
  local els, h = W.elements(now)
  t.eq(table.concat(texts(els), "|"), "Claude|Max · just now|● On a voice call · garden|" .. CLAUDE_TEXT:sub(#"Claude|Max · just now|" + 1),
    "the call line comes right after the header")
  t.eq(h, plainH + 16, "and the card grows to fit it")
  W.inject({ callLine = false })
  claudeOnly("the line goes when the call ends")
  t.eq(select(2, W.elements(now)), plainH, "and the card shrinks back")
  t.ok(plain, "card drawn")
end
