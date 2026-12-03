-- How the card words the age of its numbers and their resets, so old numbers look old.
return function(t, dir)
  local W = dofile(dir .. "/usage_widget.lua")
  local Providers = dofile(dir .. "/providers.lua")
  W.inject({ settings = Providers.settings({}), data = false, lastError = false })
  local function at(day, hour, min) return os.time({ year = 2026, month = 10, day = day, hour = hour, min = min }) end
  local now = at(22, 22, 0)

  t.eq(W.ageText(now - 30, now), "just now", "age under a minute")
  t.eq(W.ageText(now - 25 * 60, now), "25 min ago", "age in minutes")
  t.eq(W.ageText(at(22, 9, 5), now), "at 9:05 AM", "earlier today shows the time")
  t.eq(W.ageText(at(20, 23, 35), now), "Oct 20, 11:35 PM", "another day shows the date")

  t.eq(W.resetText(now + 90 * 60, now), "Resets in 1 hr 30 min", "upcoming reset")
  t.eq(W.resetText(now - 60, now), "Resetting now", "reset a moment ago")
  t.eq(W.resetText(at(22, 4, 10), now), "Reset at 4:10 AM", "reset long ago today")
  t.eq(W.resetText(at(21, 4, 10), now), "Reset Oct 21, 4:10 AM", "reset on another day")

  t.ok(not W.isStale(now - 5 * 60, now), "a 5-minute-old check is fresh")
  t.ok(W.isStale(now - 20 * 60, now), "a 20-minute-old check is stale")
  t.ok(W.usageFresh({ fetched_at = now - 60 }, { resets_at = now + 60 }, now), "fresh unexpired usage can react")
  t.ok(not W.usageFresh({ fetched_at = now - 20 * 60 }, { resets_at = now + 60 }, now), "stale usage cannot react")
  t.ok(not W.usageFresh({ fetched_at = now - 60 }, { resets_at = now }, now), "expired usage cannot react")
  t.ok(not W.usageFresh({}, { resets_at = now + 60 }, now), "undated usage cannot react")
  t.ok(not W.usageFresh({ fetched_at = now }, {}, now), "an unknown reset cannot react")
  local args = W.tokenArgs("~/Buddy alternate")
  t.eq(args[#args - 1], "--agent-dir", "the scanner receives the configured directory")
  t.eq(args[#args], os.getenv("HOME") .. "/Buddy alternate", "the configured directory expands tilde and keeps spaces")
  t.eq(#W.tokenArgs(nil), 5, "the default scanner environment is retained")
  t.ok(not W.usageFresh({ fetched_at = now, error = "Offline" }, { resets_at = now + 60 }, now), "a failed check cannot react from retained numbers")
  -- The scanner runs against stand-in tasks only; never touch logs or start a process.
  local realNew, realAfter = hs.task.new, hs.timer.doAfter
  local scanOK, scanErr = pcall(function()
    local attempts, timers, startFails, createFails = {}, {}, false, false
    hs.timer.doAfter = function(delay, callback)
      local timer = { delay = delay, callback = callback, stop = function(self) self.stopped = true end }
      timers[#timers + 1] = timer
      return timer
    end
    hs.task.new = function(_, callback)
      if createFails then return nil end
      local task = { callback = callback, running = true, start = function() return not startFails end,
        isRunning = function(self) return self.running end,
        terminate = function(self) self.terminated = true; self.running = false; self.callback(15, "") end }
      attempts[#attempts + 1] = task
      return task
    end
    W.tokens, W.tokenHealth = nil, {}
    W.scanTokens()
    t.eq(#attempts, 1, "first token scan starts")
    t.eq(timers[1].delay, 120, "token scan watchdog is two minutes")
    t.eq(W.tokenGuard, timers[1], "active watchdog is owned by the module")
    attempts[1].running = false
    W.scanTokens()
    t.eq(#attempts, 1, "an exited process still owns its pending callback")
    attempts[1].callback(0, hs.json.encode({ ok = true, tokens24h = 7 }))
    local good, success = W.tokens, W.tokenHealth.lastSuccess
    t.ok(type(success) == "number", "token success gets its own timestamp")
    t.ok(timers[1].stopped, "success stops watchdog")
    t.eq(W.tokenGuard, nil, "success releases the module watchdog")
    t.eq(W.tokenStatus(success + 900), nil, "tokens fresh at fifteen minutes")
    t.ok(W.tokenStatus(success + 901):find("tokens as of", 1, true), "older tokens marked independently")
    W.scanTokens()
    attempts[2].callback(1, hs.json.encode({ ok = true, tokens24h = 99 }))
    t.ok(timers[2].stopped and W.tokenGuard == nil, "failure stops and releases the watchdog")
    t.eq(W.tokens, good, "nonzero exit preserves old totals")
    t.eq(W.tokenHealth.lastSuccess, success, "failure cannot freshen token clock")
    t.ok(W.tokenStatus(success):find("scan failed", 1, true), "even a recent failed scan is marked")
    W.scanTokens()
    attempts[3].callback(0, "bad JSON")
    t.eq(W.tokens, good, "malformed output preserves old totals")
    W.scanTokens()
    timers[4].callback()
    t.ok(attempts[4].terminated, "watchdog terminates a hung scan")
    t.eq(W.tokenHealth.lastError, "Token scan timed out", "timeout is recorded")
    t.ok(timers[4].stopped and W.tokenGuard == nil, "timeout releases its watchdog")
    W.scanTokens()
    t.eq(#attempts, 5, "next tick can scan after timeout")
    attempts[4].callback(0, hs.json.encode({ ok = true, tokens24h = 999 }))
    t.eq(W.tokenGuard, timers[5], "late callback cannot release the next watchdog")
    t.eq(W.tokens, good, "late callback from timed-out scan is ignored")
    W.scanTokens()
    t.eq(#attempts, 5, "late callback cannot release the next attempt")
    attempts[5].callback(0, hs.json.encode({ ok = true, tokens24h = 8 }))
    t.eq(W.tokens.tokens24h, 8, "next successful scan recovers")
    t.eq(W.tokenHealth.lastError, nil, "success clears only the token error")
    startFails = true
    W.scanTokens()
    t.ok(W.tokenHealth.lastError, "failure to start is recorded")
    t.eq(W.tokenGuard, nil, "start failure leaves no watchdog")
    startFails, createFails = false, true
    W.scanTokens()
    t.ok(W.tokenHealth.lastError, "failure to create is recorded")
    t.eq(W.tokenGuard, nil, "creation failure leaves no watchdog")
    W.tokens, W.tokenHealth.lastSuccess = nil, nil
    t.eq(W.tokenStatus(), "tokens not checked yet · scan failed", "first failure has an honest empty state")

    -- Opening a chart passes cadence; its scan is still the fake task above.
    createFails = false
    local opened
    W.chartWin = { open = function(opts) opened = opts end }
    for _, cadence in ipairs({ 300, 600, 900, 1800 }) do
      W.inject({ settings = Providers.settings({ usage = { providers = { claude = { refresh = cadence } } } }) })
      W.chart()
      t.eq(opened.cadence, cadence, "chart receives Claude cadence " .. cadence)
      attempts[#attempts].callback(1, "")
    end
    W.chartWin = nil
  end)
  hs.task.new, hs.timer.doAfter = realNew, realAfter
  W.chartWin = nil
  W.tokens, W.tokenHealth = nil, {}
  t.ok(scanOK, "scanner fake test ran: " .. tostring(scanErr))
  for _, cadence in ipairs({ 300, 600, 900, 1800 }) do
    W.inject({ settings = Providers.settings({ usage = { providers = { claude = { refresh = cadence } } } }),
      tokens = { tokens24h = 7 }, tokenHealth = { lastSuccess = now } })
    local threshold = math.max(900, 3 * cadence)
    t.eq(W.tokenStatus(now + threshold), nil, "tokens fresh at cadence boundary " .. cadence)
    t.ok(W.tokenStatus(now + threshold + 1), "tokens stale beyond cadence boundary " .. cadence)
  end
  W.inject({ settings = Providers.settings({}), tokens = false, tokenHealth = {} })
  local realSet, writes = hs.settings.set, 0
  local point = { x = 1950, y = 1450 }
  W.canvas = { topLeft = function(_, p) if p then point = p end; return point end }
  W.cardH = 300
  local fitOK, fitErr = pcall(function()
    hs.settings.set = function() writes = writes + 1 end
    local screen = { frame = function() return { x = 0, y = 0, w = 2000, h = 1500 } end }
    W.fit(false, screen)
    t.ok(point.x < 1950 and point.y < 1450, "the card's full dimensions are recovered")
    t.eq(writes, 0, "automatic recovery keeps its preferred saved position")
    W.fit(true, screen)
    t.eq(writes, 1, "an explicit move saves its new position")
  end)
  hs.settings.set, W.canvas = realSet, nil
  t.ok(fitOK, "card recovery spec ran: " .. tostring(fitErr))

  -- The API value row
  local P = { first = os.time({ year = 2026, month = 6, day = 1, hour = 12 }), has_buddy = false, list = {
    month = { from = 100, value = 1284.2, buddy = 0, paid = 200, spread = 300 },
    today = { from = 200, value = 26.4, buddy = 1, paid = nil, spread = nil },
    session = { from = 300, value = 3, buddy = 0, rolling = true },
    all = { from = 0, value = 5000, buddy = 0, paid = 500 } } }
  local saved = { month = { from = 100, at = 1200, text = "☕ That's 214 lattes" } }
  local l = W.valueLines(P, "month", true, saved, true)
  t.eq(l.label, "API value", "row label")
  t.eq(l.period, "Month", "row period")
  t.eq(l.figure, "$1,284", "row figure")
  t.eq(l.multiple, "6.4× your plan", "row multiple")
  t.eq(l.comparison, "☕ That's 214 lattes", "saved comparison shown")
  t.eq(W.valueLines(P, "month", true, { month = { from = 100 - 86400, at = 1, text = "old" } }, true).comparison, nil,
    "last period's line hidden")
  t.eq(W.valueLines(P, "session", true, { session = { from = 1, at = 1, text = "☕ moving" } }, true).comparison, "☕ moving",
    "a rolling window keeps its line")
  local today = W.valueLines(P, "today", true, nil, true)
  t.eq(today.figure, "$27.40", "Buddy included")
  t.eq(today.multiple, nil, "row lines with nothing but hourly tallies: no multiple")
  t.eq(W.valueLines(P, "today", false, nil, true).figure, "$26.40", "Buddy left out")
  t.eq(W.valueLines(P, "all", true, nil, false).multiple, "10.0× your plan · since Jun 1", "logs only says since when")
  t.eq(W.valueLines(P, "all", true, nil, true).multiple, "10.0× your plan", "older history needs no note")
  t.eq(W.valueLines({ first = P.first, list = { all = { from = 0, value = 5, buddy = 0 } } }, "all", true, nil, false).multiple,
    "Since Jun 1", "the note stands alone without a multiple")
  t.eq(W.valueLines(P, "week", true, nil, true), nil, "a period with no numbers has no row")
  local gaps = { first = P.first, list = { all = { from = 0, value = 5000, buddy = 0, paid = 500, missing = 38 },
                                           ytd = { from = 0, value = 5, buddy = 0, missing = 1 } } }
  t.eq(W.valueLines(gaps, "all", true, nil, true).multiple, "≥10.0× your plan · 38 days missing", "says when a period has holes")
  t.eq(W.valueLines(gaps, "ytd", true, nil, true).multiple, "1 day missing", "one day, on its own")
  local parts = { first = P.first, list = { all = { from = 0, value = 5000, buddy = 0, paid = 500, missing = 0, partial = 3 },
                                            ytd = { from = 0, value = 5, buddy = 0, missing = 2, partial = 3 } } }
  t.eq(W.valueLines(parts, "all", true, nil, true).multiple, "≥10.0× your plan · 3 days partial", "partial days are a floor too")
  t.eq(W.valueLines(parts, "ytd", true, nil, true).multiple, "2 days missing · 3 days partial", "both coverage counts appear")

  t.eq(W.valueLines(gaps, "all", true, nil, true).figure, "≥$5,000", "missing days mark the figure as a floor")
  t.eq(W.valueLines(parts, "all", true, nil, true).figure, "≥$5,000", "partial days mark the figure as a floor")
  t.eq(W.valueLines(parts, "ytd", true, nil, true).figure, "≥$5.00", "mixed coverage marks the figure")
  local currency = { list = { month = { value = 1000, paid = 150, paid_currency = "CA$" } } }
  t.eq(W.valueLines(currency, "month", false, nil, true).multiple, "paid CA$150", "non-USD paid amount replaces the multiple")
  currency.list.month.partial = 2
  t.eq(W.valueLines(currency, "month", false, nil, true).multiple, "paid CA$150 · 2 days partial", "coverage does not qualify the actual payment as a floor")
  currency.list.month.paid_currency = "mixed"
  t.eq(W.valueLines(currency, "month", false, nil, true).multiple, "2 days partial", "mixed currency keeps coverage but hides payment and ratio")
  currency.list.month.partial = 0
  t.eq(W.valueLines(currency, "month", false, nil, true).multiple, nil, "mixed currency has neither payment nor ratio")
  for _, pair in ipairs({ { 0, "0" }, { 999, "999" }, { 999.5, "1.0K" }, { 999949, "999.9K" },
      { 999950, "1.0M" }, { 999949999, "999.9M" }, { 999950000, "1.0B" } }) do
    t.eq(W.big(pair[1]), pair[2], "token units promote after rounding: " .. pair[1])
  end
  local history = W.historyRow({ fetched_at = now, plan = "pro", limits = {
    { label = "Week", pct = 12, resets_at = now + 500 } }, credits = { { label = "Extra usage", used = 0.25 } } })
  t.eq(history.t, now, "history timestamp unchanged")
  t.eq(history.v.Week, 12, "history percentages unchanged")
  t.eq(history.r.Week, now + 500, "history resets unchanged")
  t.eq(history.p, "pro", "history carries the plan")
  t.eq(history.x, 0.25, "history carries extra dollars")
  t.eq(W.historyRow({ limits = {}, credits = { { label = "Extra usage", used = 0 } } }).x, 0, "zero extra dollars are retained")
  t.eq(W.historyRow({ limits = {} }).p, nil, "old data needs no plan")
  t.eq(W.historyRow({ limits = {} }).x, nil, "missing extra usage stays absent")
  local readmeFile = assert(io.open(dir .. "/README.md"))
  local readme = readmeFile:read("a"); readmeFile:close()
  t.ok(readme:find("(time, percentages, plan name and extra-usage dollars)", 1, true), "history privacy text lists additive fields")
  t.ok(not readme:find("time and percentages only", 1, true), "history privacy text no longer understates stored data")

  -- Old checks move to a second file; nothing is thrown away
  local folder = os.tmpname()
  os.remove(folder); os.execute("mkdir -p '" .. folder .. "'")
  local hist, old = folder .. "/history.jsonl", folder .. "/history-old.jsonl"
  local function write(path, text) local f = io.open(path, "w"); f:write(text); f:close() end
  local function read(path) local f = io.open(path); if not f then return nil end local x = f:read("a"); f:close(); return x end
  local ago = function(days) return now - days * 86400 end
  local oldLine, newLine = string.format('{"t":%d,"v":{}}', ago(100)), string.format('{"t":%d,"v":{}}', ago(1))
  write(old, '{"t":1,"v":{}}\n')
  write(hist, oldLine .. "\n" .. newLine .. '\n{"t":12')
  W.pruneHistory(hist, old, now)
  t.eq(read(hist), newLine .. "\n", "recent checks stay, a half-written line goes")
  t.eq(read(old), '{"t":1,"v":{}}\n' .. oldLine .. "\n", "old checks are added to the old file")
  W.pruneHistory(hist, old, now)
  t.eq(read(old), '{"t":1,"v":{}}\n' .. oldLine .. "\n", "nothing new to move")
  write(hist, oldLine .. "\n" .. newLine .. "\n")
  local realRename = os.rename
  local renameOK, renameErr = pcall(function()
    os.rename = function() return nil, "rename failed" end
    t.ok(not W.pruneHistory(hist, old, now), "rename failure reported")
    t.eq(read(hist), oldLine .. "\n" .. newLine .. "\n", "rename failure preserves live history")
  end)
  os.rename = realRename
  t.ok(renameOK, "rename fault test ran: " .. tostring(renameErr))
  t.ok(W.pruneHistory(hist, old, now), "retry after rename succeeds")
  t.eq(read(old), '{"t":1,"v":{}}\n' .. oldLine .. "\n", "archive append is idempotent by timestamp")

  -- Write and close failures in either output must leave the live input untouched.
  local realOpen = io.open
  for _, target in ipairs({ hist .. ".tmp", old }) do
    for _, fault in ipairs({ "write", "close" }) do
      write(hist, oldLine .. "\n" .. newLine .. "\n")
      write(old, "")
      local faultOK, faultErr = pcall(function()
        io.open = function(path, mode)
          if path == target and (mode == "w" or mode == "a") then
            return { write = function() if fault == "write" then return nil, "disk full" end return true end,
              close = function() if fault == "close" then return nil, "close failed" end return true end }
          end
          return realOpen(path, mode)
        end
        t.ok(not W.pruneHistory(hist, old, now), target .. " " .. fault .. " failure reported")
        t.eq(read(hist), oldLine .. "\n" .. newLine .. "\n", "failed output leaves live input intact")
      end)
      io.open = realOpen
      t.ok(faultOK, "output fault test ran: " .. tostring(faultErr))
    end
  end
  write(old, '{"t":1')
  write(hist, oldLine .. "\n" .. newLine .. '\n{"t":invalid}\n')
  t.ok(W.pruneHistory(hist, old, now), "retry after torn archive append succeeds")
  t.eq(read(old), '{"t":1\n' .. oldLine .. "\n", "torn tail cannot swallow the retried row")
  t.eq(read(hist), newLine .. "\n", "invalid interior JSON is excluded")
  write(hist, oldLine .. "\n" .. newLine .. '\n{"t":invalid}\n')
  local gap = W.historyGap(hist, now)
  t.eq(gap and gap.from, ago(1), "gap uses newest valid history row")
  t.eq(gap and gap.to, now, "gap ends at startup")
  for _, seconds in ipairs({ 12 * 3600, 24 * 3600 - 1 }) do
    write(hist, string.format('{"t":%d}\n', now - seconds))
    t.eq(W.historyGap(hist, now), nil, "no startup notice below one day: " .. seconds)
  end
  write(hist, string.format('{"t":%d}\n', now - 24 * 3600))
  t.ok(W.historyGap(hist, now), "exactly one day qualifies for a startup notice")
  write(hist, string.format('{"t":%d}\n', now - 6 * 3600))
  t.eq(W.historyGap(hist, now), nil, "six hours exactly is not a long gap")
  write(hist, string.format('{"t":%d}\n', now - 60))
  t.eq(W.historyGap(hist, now), nil, "recent history has no startup gap")
  write(hist, "")
  t.eq(W.historyGap(hist, now), nil, "empty history has no invented gap")

  -- Startup decodes each live row once and no archive rows, even when pruning.
  write(hist, oldLine .. "\n" .. newLine .. '\n{"t":invalid}\n')
  write(old, oldLine .. '\n{"t": 2,"v":{}}\n')
  local realDecode, decoded = hs.json.decode, {}
  local startupOK, startupErr = pcall(function()
    hs.json.decode = function(line)
      decoded[line] = (decoded[line] or 0) + 1
      return realDecode(line)
    end
    local startupGap, pruned = W.prepareHistory(hist, old, now)
    t.ok(pruned, "shared startup history prunes successfully")
    t.eq(startupGap and startupGap.from, ago(1), "shared startup history finds newest valid check")
    t.eq(decoded[oldLine], 1, "aged live row decoded once despite existing archive copy")
    t.eq(decoded[newLine], 1, "recent live row decoded once")
    t.eq(decoded['{"t":invalid}'], 1, "invalid live row decoded once")
    t.eq(decoded['{"t": 2,"v":{}}'], nil, "archive timestamp scan does not JSON decode")
    t.eq(read(old), oldLine .. '\n{"t": 2,"v":{}}\n', "archive pattern prevents duplicate append")
    t.eq(read(hist), newLine .. "\n", "shared parse retains valid recent history")
  end)
  hs.json.decode = realDecode
  t.ok(startupOK, "shared startup parse test ran: " .. tostring(startupErr))
  local torn = string.format('{"t":%d', ago(100))
  write(old, torn)
  write(hist, oldLine .. "\n" .. newLine .. "\n")
  t.ok(W.pruneHistory(hist, old, now), "timestamp-only archive tail can be retried")
  t.eq(read(old), torn .. "\n" .. oldLine .. "\n", "torn matching timestamp does not suppress the complete row")
  os.execute("rm -rf '" .. folder .. "'")
  t.eq(W.valueLines(nil, "month", true, nil, true), nil, "no periods, no row")

  t.eq(W.planStarts({ limits = { { label = "Current session", resets_at = now + 3600 },
    { label = "Week · all models", resets_at = now + 86400 } } }, now), now + 3600 - 5 * 3600, "session start from its reset")
  local _, week = W.planStarts({ limits = { { label = "Week · all models", resets_at = now + 86400 } } }, now)
  t.eq(week, now + 86400 - 7 * 86400, "week start from its reset")
  t.eq(W.planStarts({ limits = { { label = "Current session", resets_at = now - 60 } } }, now), nil, "a past reset is no start")
  local _, newWeek = W.planStarts({ limits = { { label = "Week · all models", resets_at = now - 120 } } }, now)
  t.eq(newWeek, now - 120, "a week reset that just passed starts the new week")
  t.eq(W.planStarts(nil, now), nil, "no plan data, no starts")

  W.demoValue(true)
  for _, period in ipairs({ "session", "today", "week", "month", "ytd", "all" }) do
    local d = W.valueLines(W.demoPeriods, period, true, W.demoComparisons, true)
    t.ok(d and d.multiple and d.comparison, "demo fills the row: " .. period)
  end
  t.ok(W.demoPeriods.has_buddy, "demo shows the Buddy toggle")
  W.demoValue(false)
  t.eq(W.demoPeriods, nil, "demo off")
  -- The Buddy bar: his tokens by model family, largest first, shares summing to 1.
  local function near(a, b) return math.abs(a - b) < 1e-9 end
  local p = W.buddyParts({ models = { ["claude-haiku-5-5"] = 810, ["claude-opus-5-5"] = 190 } })
  t.eq(#p, 2, "two families")
  t.eq(p[1].family, "haiku", "largest family first")
  t.ok(near(p[1].share, 0.81), "haiku share")
  t.eq(p[2].family, "opus", "opus second")
  t.ok(near(p[2].share, 0.19), "opus share")

  p = W.buddyParts({ models = { ["claude-sonnet-5-5"] = 2, ["claude-fable-5-1"] = 1, ["ollama:gemma3:4b"] = 1,
    ["unknown"] = 1, ["mystery-model"] = 1, ["claude-haiku-5-5"] = 4 } })
  local seen, sum = {}, 0
  for _, e in ipairs(p) do seen[e.family] = e.share; sum = sum + e.share end
  t.ok(near(seen.sonnet, 0.2) and near(seen.fable, 0.1) and near(seen.ollama, 0.1) and near(seen.haiku, 0.4),
    "families map from model ids")
  t.ok(near(seen.other, 0.2), "unknown and unrecognised ids both land in other")
  t.eq(#p, 5, "five families")
  t.ok(near(sum, 1), "shares sum to 1")
  t.eq(p[1].family, "haiku", "sorted largest first")

  t.eq(#W.buddyParts({ models = {} }), 0, "no models, no parts")
  t.eq(#W.buddyParts({}), 0, "no models table, no parts")
  t.eq(#W.buddyParts({ models = { ["claude-haiku-5-5"] = 0 } }), 0, "zero tokens, no parts")

  -- The bar's geometry stays inside the track, even with skewed shares.
  local function checkSegs(parts, label)
    local segs = W.buddySegments(parts, 16, 232)
    t.eq(#segs, #parts, label .. ": one segment per part")
    local at, okw = 16, true
    for _, sg in ipairs(segs) do
      if sg.w < 0 or math.abs(sg.x - at) > 1e-9 then okw = false end
      at = sg.x + sg.w
    end
    t.ok(okw, label .. ": widths >= 0 and contiguous")
    t.ok(math.abs(at - (16 + 232)) < 1e-9, label .. ": ends at the track's end")
    return segs
  end
  local sk = checkSegs({ { family = "haiku", share = 0.9997 }, { family = "opus", share = 0.0001 },
    { family = "sonnet", share = 0.0001 }, { family = "fable", share = 0.0001 } }, "skewed")
  t.ok(sk[2].w >= 2 and sk[4].w >= 2, "tiny shares stay visible")
  local nm = checkSegs({ { family = "haiku", share = 0.81 }, { family = "opus", share = 0.19 } }, "normal")
  t.ok(math.abs(nm[1].w - 0.81 * 232) < 1e-9, "normal shares are proportional")
  t.eq(#W.buddySegments({}, 16, 232), 0, "no parts, no segments")

  -- The row shows whenever he made calls, even with zero tokens.
  t.ok(W.buddyVisible({ calls = 3, models = {} }), "calls with no tokens still show")
  t.ok(not W.buddyVisible({ calls = 0 }), "no calls, hidden")
  t.ok(not W.buddyVisible(nil), "no summary, hidden")
end
