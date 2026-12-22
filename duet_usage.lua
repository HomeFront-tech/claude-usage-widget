-- Claude Duet's part of the weekly limit. The usage API's weekly breakdown gives each
-- product's share of what has been used so far (the shares add up to 100), so a share can
-- fall while Duet's own use stays put. Its share times the week's percentage is how much of
-- the limit it took. No hs.* calls.

local Duet = {}
Duet.NAME = "Claude Duet"       -- its name in the API's breakdown
Duet.WEEK = "Week · all models" -- the limit the breakdown divides up

-- The breakdown as a history field: {name = share}, or nil when it has no usable rows.
function Duet.historyField(breakdown)
  local field = {}
  for _, b in ipairs(breakdown or {}) do
    if type(b.name) == "string" and type(b.pct) == "number" then field[b.name] = b.pct end
  end
  return next(field) and field or nil
end

-- Percent of the weekly limit Duet has used; nil when the check doesn't say or that week is over.
function Duet.ofLimit(res, now)
  local share = (Duet.historyField(res.breakdown) or {})[Duet.NAME]
  if not share then return nil end
  for _, l in ipairs(res.limits or {}) do
    if l.label == Duet.WEEK and type(l.pct) == "number" then
      if type(l.resets_at) == "number" and l.resets_at <= now then return nil end
      return share * l.pct / 100
    end
  end
end

-- The line the card shows; nil when there is nothing to show.
function Duet.line(res, now)
  local pct = Duet.ofLimit(res, now)
  if not pct or pct <= 0 then return nil end
  local amount = pct < 1 and "under 1%" or string.format("about %d%%", math.floor(pct + 0.5))
  return Duet.NAME .. ": " .. amount .. " of your weekly limit"
end

return Duet
