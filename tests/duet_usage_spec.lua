-- Claude Duet's share of this week: what each check stores, and the line the card shows.
return function(t, dir)
  local D = dofile(dir .. "/duet_usage.lua")
  local DAY = 24 * 3600
  local reset = 1798189200 -- the weekly reset, as the usage API gives it
  local function row(at, pct, weekReset)
    return { t = at, b = { ["Claude Duet"] = pct, ["Claude Code"] = 60 },
      r = { ["Week · all models"] = weekReset or reset } }
  end

  t.eq(D.historyField(nil), nil, "no breakdown, no history field")
  t.eq(D.historyField({ { name = "Claude Duet", pct = 23 } })["Claude Duet"], 23, "history keeps each product by name")
  t.eq(D.historyField({ { name = "Chats" } }), nil, "rows without a share are not stored")

  local now = reset - 2 * DAY
  local rows = { row(reset - 8 * DAY, 40, reset - 7 * DAY), row(reset - 5 * DAY, 10), row(reset - 3 * DAY, 15), row(reset - 2 * DAY, 23) }
  local info = D.thisWeek(rows, now)
  t.eq(info.pct, 23, "latest share this week")
  t.eq(info.change, 13, "change since this week's first check")
  t.eq(info.since, reset - 5 * DAY, "the first check of this week, not last week's")
  t.eq(D.line(info), "Claude Duet: 23% of this week, up 13 points since the first check", "line when Duet went up")

  local down = D.thisWeek({ row(reset - 4 * DAY, 30), row(reset - 2 * DAY, 25) }, now)
  t.eq(D.line(down), "Claude Duet: 25% of this week, down 5 points since the first check", "line when Duet went down")

  local one = D.thisWeek({ row(reset - 2 * DAY, 23) }, now)
  t.eq(one.since, nil, "one check this week claims no change")
  t.eq(D.line(one), "Claude Duet: 23% of this week", "line with one check")

  local same = D.thisWeek({ row(reset - 4 * DAY, 23), row(reset - 2 * DAY, 23) }, now)
  t.eq(D.line(same), "Claude Duet: 23% of this week, no change since the first check", "line when unchanged")

  t.eq(D.line(D.thisWeek({ row(reset - 2 * DAY, 23.4) }, now)), "Claude Duet: 23% of this week", "share rounds to a whole percent")
  t.eq(D.thisWeek({ row(reset - 2 * DAY, 23) }, reset + DAY), nil, "after the week has reset there is nothing to show")
  t.eq(D.thisWeek({ { t = reset - DAY, b = { ["Claude Code"] = 60 }, r = { ["Week · all models"] = reset } } }, now), nil, "no Duet share, no line")
  t.eq(D.thisWeek({ { t = reset - DAY, b = { ["Claude Duet"] = 9 } } }, now), nil, "no weekly reset recorded, no line")
  t.eq(D.line(nil), nil, "no info, no line")
end
