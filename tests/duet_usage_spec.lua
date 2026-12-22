-- Claude Duet's part of the weekly limit: what each check stores, and the line the card shows.
return function(t, dir)
  local D = dofile(dir .. "/duet_usage.lua")
  local W = dofile(dir .. "/usage_widget.lua")
  local now = os.time()
  local function check(share, week, reset)
    return { ok = true, plan = "max", fetched_at = now, credits = {},
      limits = { { label = "Week · all models", pct = week, severity = "normal", resets_at = reset or now + 86400 } },
      breakdown = { { name = "Claude Code", pct = 100 - share }, { name = "Claude Duet", pct = share } } }
  end

  t.eq(D.historyField(nil), nil, "no breakdown, no history field")
  t.eq(D.historyField({ { name = "Chats" } }), nil, "rows without a share are not stored")
  t.eq(W.historyRow(check(23, 33)).b["Claude Duet"], 23, "each check's history row keeps Duet's share")
  t.eq(W.historyRow({ limits = {} }).b, nil, "no breakdown leaves the history row as it was")

  -- Real numbers a day apart: the share fell only because Claude Code used more.
  t.eq(D.line(check(23, 33), now), "Claude Duet: about 8% of your weekly limit", "share of the used part, not of the limit")
  t.eq(D.line(check(16, 46), now), "Claude Duet: about 7% of your weekly limit", "a falling share is not falling use")
  t.eq(D.line(check(5, 10), now), "Claude Duet: under 1% of your weekly limit", "a small amount is not shown as 0%")
  t.eq(D.line(check(0, 46), now), nil, "no use, no line")
  t.eq(D.line(check(16, 46, now - 60), now), nil, "last week's numbers are not this week's")
  t.eq(D.line({ breakdown = { { name = "Claude Duet", pct = 16 } } }, now), nil, "no weekly limit, no line")
  t.eq(D.line({ limits = { { label = "Week · all models", pct = 46 } } }, now), nil, "no Duet, no line")

  local P = dofile(dir .. "/providers.lua")
  W.inject({ settings = P.settings({}), data = check(16, 46), lastError = false, tokens = false })
  local out = {}
  for _, e in ipairs((W.elements(now))) do if e.type == "text" then out[#out + 1] = e.text:getString() end end
  local card = table.concat(out, "|"):gsub("%s+", " ") -- the card wraps long lines
  t.eq(card:match("This week: .*"), "This week: Claude Code 84% · Claude Duet 16%|Claude Duet: about 7% of your weekly limit",
    "the card shows Duet's line under the breakdown")
end
