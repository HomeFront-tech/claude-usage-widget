-- Claude Duet's share of this week's usage. The usage API's weekly breakdown says how much
-- of the week each product used (Claude Code, Chats, Claude Duet). Each check's history row
-- keeps that breakdown in `b`; this module reads those rows back for the card. No hs.* calls,
-- so the specs run on their own. The rows are the same ones the chart reads.

local Duet = {}
Duet.NAME = "Claude Duet"  -- the breakdown name the usage API uses for Claude Duet
Duet.WEEK = "Week · all models" -- the weekly limit whose reset ends the week
local DAY = 24 * 3600

-- The breakdown as a history field: {name = pct}, or nil when it has no usable rows.
function Duet.historyField(breakdown)
  local field = {}
  for _, b in ipairs(breakdown or {}) do
    if type(b.name) == "string" and type(b.pct) == "number" then field[b.name] = b.pct end
  end
  return next(field) and field or nil
end

-- The week a history row belongs to: from seven days before its weekly reset to the reset.
function Duet.weekOf(row)
  local reset = type(row) == "table" and type(row.r) == "table" and row.r[Duet.WEEK]
  if type(reset) ~= "number" then return nil end
  return reset - 7 * DAY, reset
end

local function share(row)
  local pct = type(row) == "table" and type(row.b) == "table" and row.b[Duet.NAME]
  return type(pct) == "number" and pct or nil
end

-- Duet's latest share this week and how far it moved since the week's first check that has
-- it. rows: history rows, oldest first; now: epoch seconds. nil when this week has no
-- Duet share yet, or the newest row's week has already reset.
function Duet.thisWeek(rows, now)
  local last
  for i = #(rows or {}), 1, -1 do
    if share(rows[i]) and rows[i].t <= now then last = rows[i]; break end
  end
  if not last then return nil end
  local from, to = Duet.weekOf(last)
  if not from or now >= to then return nil end
  local first
  for _, r in ipairs(rows) do
    if share(r) and r.t >= from and r.t <= last.t then first = r; break end
  end
  -- One check this week has nothing to compare with yet, so no change is claimed.
  if not first or first == last then return { pct = share(last), change = 0 } end
  return { pct = share(last), change = share(last) - share(first), since = first.t }
end

local function points(n)
  n = math.floor(math.abs(n) + 0.5)
  return n == 1 and "1 point" or (n .. " points")
end

-- The line the card shows, from Duet.thisWeek's answer; nil when there is nothing to show.
function Duet.line(info)
  if not info then return nil end
  local text = string.format("%s: %d%% of this week", Duet.NAME, math.floor(info.pct + 0.5))
  if not info.since then return text end
  if info.change > 0 then return text .. ", up " .. points(info.change) .. " since the first check"
  elseif info.change < 0 then return text .. ", down " .. points(info.change) .. " since the first check" end
  return text .. ", no change since the first check"
end

return Duet
