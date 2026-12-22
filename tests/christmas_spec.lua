-- christmas.lua: dates, dress-up, lines, the pixel world, the shipped skits and join().
return function(t, dir)
  local C = dofile(dir .. "/christmas.lua")
  local H = dofile(dir .. "/halloween.lua")
  local folder = dir .. "/skits/christmas"
  local ids, lengths = {}, {}
  for name in hs.fs.dir(folder) do
    local id = name:match("^([^.].*)%.json$")
    if id and id ~= "sprites" then
      ids[#ids + 1] = id
      lengths[id] = t.readJson(folder .. "/" .. name).length
    end
  end
  table.sort(ids)

  local function fake(args, module)
    args = args or {}
    local clock = { t = args.t or 0, d = { year = 2026, month = args.month or 12, day = args.day or 10,
      hour = args.hour or 12, min = 0, sec = 0 } }
    local memory, calls, logs, said = args.memory or {}, {}, {}, {}
    local cur = args.skin or { id = "classic", group = "classic" }
    local skins = {}
    function skins.current() return cur end
    function skins.wear(id)
      calls[#calls + 1] = id or "nil"
      cur = { id = id or "classic", group = "classic" }
    end
    function skins.topRows() return 6 end
    local nums, index = args.nums or { 0.2 }, 0
    local theme = (module or C).configure({ cfg = args.cfg or {}, skins = skins, palette = {},
      dirs = args.dirs or { module == H and dir .. "/skits" or folder }, S = 5, ground = 158,
      settings = { get = function(k) return memory[k] end, set = function(k, v) memory[k] = v end },
      now = function() return clock.t end, date = function() return clock.d end,
      random = function() index = index + 1; return nums[(index - 1) % #nums + 1] end,
      log = function(m) logs[#logs + 1] = m end,
      hooks = { say = function(s) said[#said + 1] = s end, act = function() end,
        look = function() end, burst = function() end } })
    return { theme = theme, clock = clock, memory = memory, calls = calls, logs = logs, said = said,
      pick = function(id) cur = { id = id, group = "classic" } end }
  end
  local function state(over)
    local s = { away = "active", idle = 0, mood = "idle", event = false, action = false, dragging = false }
    for k, v in pairs(over or {}) do s[k] = v end
    return s
  end
  local function draw(f, layer)
    local out = {}
    f.theme[layer](function(el, key) out[#out + 1] = { el = el, key = key } end, 65, 98, 100, f.clock.t)
    return out
  end

  -- dates, by local time, with the edges and year end
  local function on(month, day, hour, year) return C.active({ year = year or 2026, month = month, day = day, hour = hour or 12 }) end
  t.eq(on(11, 30, 23), false, "Nov 30 is out")
  t.eq(on(12, 1, 0), true, "Dec 1 00:00 is in")
  t.eq(on(12, 26, 23), true, "Dec 26 23:00 is in")
  t.eq(on(12, 27, 0), false, "Dec 27 00:00 is out")
  t.eq(on(12, 31, 23), false, "New Year's Eve is out")
  t.eq(on(1, 1, 0, 2027), false, "New Year's Day is out")
  local d = { year = 2026, month = 12, day = 5 }
  t.eq(C.active(d, { christmas = false }), false, "config wins")
  t.eq(C.active({ year = 2026, month = 7, day = 1 }, { christmas = true }), true, "config wins: true")
  t.eq(C.active(d, {}, { year = 2026, on = false }), false, "menu toggle counts for its year")
  t.eq(C.active({ year = 2027, month = 12, day = 5 }, {}, { year = 2026, on = false }), true, "menu toggle expires")
  t.eq(C.active({ year = 2026, month = 1, day = 5 }, {}, { year = 2026, on = true }), false, "menu on doesn't leak out of season")
  t.eq(C.active(d, { halloween = false }), true, "Halloween's setting doesn't touch Christmas")
  local days, overlap, mine = 0, 0, 0
  for offset = 0, 731 do
    local day = os.date("*t", os.time({ year = 2026, month = 1, day = 1 + offset, hour = 12 }))
    days = days + 1
    if C.active(day) then
      mine = mine + 1
      if H.active(day) then overlap = overlap + 1 end
    end
  end
  t.eq(overlap, 0, "the seasons never overlap (" .. days .. " days)")
  t.eq(mine, 52, "26 days each December")

  -- dress-up
  local f = fake()
  t.eq(f.calls[1], "santa", "dresses Buddy as santa")
  t.eq(#fake({ skin = { id = "pirate", group = "outfits" } }).calls, 0, "a picked skin stays on")
  f.pick("pirate")
  f.theme.tick(1, state())
  t.eq(f.memory["claudeBuddy.christmasDressed"].declined, true, "a pick during the season is remembered")
  t.eq(#fake({ memory = f.memory }).calls, 0, "no redress after a reload")
  local nextYear = fake({ memory = { ["claudeBuddy.christmasDressed"] = { year = 2025, declined = true } } })
  t.eq(nextYear.calls[1], "santa", "last year's pick doesn't count")
  local ends = fake({ day = 26 })
  ends.clock.d.day = 27
  ends.theme.tick(2, state())
  t.eq(ends.theme.on(), false, "off on the 27th")
  t.eq(ends.calls[#ends.calls], "nil", "undresses on the 27th")

  -- off: nothing loaded, nothing drawn, no menu
  local broken = t.tmpdir()
  t.writeJson(broken .. "/invalid.json", { bad = true })
  local off = fake({ month = 7, dirs = { broken } })
  off.theme.tick(1, state())
  t.eq(#off.logs, 0, "nothing loaded out of season")
  t.eq(#draw(off, "behind") + #draw(off, "front"), 0, "nothing drawn out of season")
  t.eq(off.theme.line("idle"), nil, "no lines out of season")
  t.eq(off.theme.persona(), nil, "no persona out of season")
  t.eq(off.theme.menu(), nil, "no menu out of season")
  t.eq(#off.calls, 0, "no costume out of season")

  -- lines and persona
  local rolls, at = {}, 0
  local talker = fake()
  local function roll() at = at + 1; return rolls[at] or rolls[#rolls] end
  local speaking = C.configure({ skins = { current = function() return { id = "classic" } end, wear = function() end },
    dirs = {}, now = function() return 0 end, date = function() return talker.clock.d end,
    random = function() return rolls[1] and roll() or 0.2 end })
  for _, kind in ipairs({ "idle", "sleepy", "morning", "click", "joke" }) do
    for _, day in ipairs({ 10, 24, 25, 26 }) do
      talker.clock.d.day = day
      local seen, count, tooLong = {}, 0, nil
      local max = kind == "joke" and 80 or 40
      for i = 0, 39 do
        for _, choice in ipairs({ 0.1, 0.9 }) do -- the everyday pool, then the day's
          -- chance of a line, then (on a big day) which pool, then which line
          local special = day ~= 10 and kind ~= "joke" and kind ~= "sleepy"
          rolls, at = special and { 0.1, choice, i / 40 } or { 0.1, i / 40 }, 0
          local line = speaking.line(kind)
          if line and not seen[line] then
            seen[line], count = true, count + 1
            if utf8.len(line) > max then tooLong = line end
          end
        end
      end
      t.ok(count >= 8, kind .. " has lines on day " .. day .. " (" .. count .. ")")
      t.eq(tooLong, nil, kind .. " lines fit on day " .. day)
    end
  end
  t.eq(fake({ nums = { 0.7 } }).theme.line("idle"), nil, "a seasonal line about half the time")
  local season = fake().theme.persona()
  t.ok(season and season:find("holiday season", 1, true), "persona: season")
  local notes = { [season] = true }
  for _, day in ipairs({ 24, 25, 26 }) do
    local note = fake({ day = day }).theme.persona()
    t.ok(note and not notes[note] and note:find(tostring(day), 1, true), "persona: day " .. day)
    notes[note] = true
  end

  -- the world
  local w = fake()
  local first = draw(w, "behind")
  local kinds, images = {}, 0
  for _, entry in ipairs(first) do
    kinds[entry.key:match("^%a+")] = true
    if entry.el.type == "image" then images = images + 1 end
  end
  for _, key in ipairs({ "far", "near", "lights", "drift", "tree", "gifts", "stocking" }) do
    t.ok(kinds[key], "draws " .. key)
  end
  t.eq(images, #first, "the world is only pictures")
  t.ok(#first <= 7, "and only a few of them")
  local keys, changes, last = nil, 0, nil
  for step = 0, 47 do -- four seconds at 12 fps
    w.clock.t = step / 12
    keys = {}
    for _, entry in ipairs(draw(w, "behind")) do keys[#keys + 1] = entry.key end
    keys = table.concat(keys, " ")
    if keys ~= last then changes, last = changes + 1, keys end
  end
  t.ok(changes <= 20, "the world redraws a few times a second (" .. changes .. " in 4 s)")
  w.clock.t = 4000
  local deep = false
  for _, entry in ipairs(draw(w, "behind")) do deep = deep or entry.key == "drift3" end
  t.ok(deep, "snow settles deeper over time")

  -- every shipped skit loads, plays to the end and leaves Buddy home
  t.ok(#ids >= 6, "enough skits (" .. #ids .. ")")
  local all = fake()
  t.eq(#all.logs, 0, "shipped skits load cleanly" .. (all.logs[1] and (": " .. all.logs[1]) or ""))
  for _, id in ipairs(ids) do
    t.ok(all.theme.skit(id), "plays " .. id)
    local seen = 0
    for _ = 1, math.ceil((lengths[id] + 0.5) * 4) do
      all.clock.t = all.clock.t + 0.25
      seen = seen + #draw(all, "behind") + #draw(all, "front")
      all.theme.tick(all.clock.t, state())
    end
    t.ok(seen > 0 and not all.theme.busy(), id .. " finishes")
    t.eq(all.theme.offset(), 0, id .. " leaves Buddy home")
    all.theme.interrupt()
  end
  t.ok(#all.said >= #ids, "skits talk")
  local chain = fake()
  chain.theme.skit("elf-parcel")
  chain.clock.t = 20
  chain.theme.tick(20, state())
  t.eq(chain.theme.status().chain, "parcel-open", "the parcel gets opened later")
  chain.clock.t = 70
  chain.theme.tick(70, state())
  t.eq(chain.theme.status().playing, "parcel-open", "the parcel gets opened")
  local ev = fake()
  ev.theme.skit("cocoa-break")
  ev.theme.tick(1, state({ event = true }))
  t.eq(ev.theme.busy(), false, "events interrupt")
  local due = fake()
  due.clock.t = due.theme.status().nextIn + 1
  due.theme.tick(due.clock.t, state())
  t.eq(due.theme.busy(), true, "skits start by themselves")

  -- menu
  local m = fake()
  local item = m.theme.menu()
  t.eq(item.title, "Christmas", "menu")
  local listed = 0
  for _, group in ipairs(item.menu[4].menu) do listed = listed + #group.menu end
  t.eq(listed, #ids, "the menu lists every skit")
  item.menu[1].fn()
  t.eq(m.theme.on(), false, "menu: toggle off")
  t.eq(m.memory["claudeBuddy.christmas"].on, false, "menu: toggle saved")
  t.eq(fake({ cfg = { christmas = true } }).theme.menu().menu[1].disabled, true, "menu: config disables toggle")

  -- join: one theme for both seasons, across the year
  local function joined(month, day)
    local hw, xm = fake({ month = month, day = day }, H), fake({ month = month, day = day })
    return C.join(hw.theme, xm.theme), hw, xm
  end
  local j, hw, xm = joined(12, 10)
  t.ok(j.on() and xm.theme.on() and not hw.theme.on(), "join: December is Christmas")
  t.eq(j.menu().title, "Christmas", "join: Christmas menu")
  t.ok(j.skit("robin-visit"), "join: plays a Christmas skit")
  t.ok(j.actions["prop:mug"] and j.actions.duck, "join: actions")
  j, hw = joined(10, 26)
  t.eq(j.menu().title, "Halloween", "join: October is Halloween")
  t.eq(j.persona(), hw.theme.persona(), "join: Halloween persona")
  j = joined(7, 1)
  t.eq(j.on(), false, "join: nothing in July")
  t.eq(j.menu(), nil, "join: no menu in July")
  t.eq(j.offset(), 0, "join: home in July")
  j, hw, xm = joined(10, 31)
  hw.clock.d.month, hw.clock.d.day, xm.clock.d.month, xm.clock.d.day = 12, 1, 12, 1
  j.tick(1, state())
  t.ok(xm.theme.on() and not hw.theme.on(), "join: a long-running Buddy changes season")
end
