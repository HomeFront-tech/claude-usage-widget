-- Tile my sessions (tile.lua): which windows are Claude Code sessions, which screen they go
-- to, the grid they're laid out in, and the moves themselves. Every hs.* call is stood in
-- for with fake apps, windows and screens: nothing on the real screen moves.
return function(t, dir)
  local T = dofile(dir .. "/tile.lua")

  -- Which windows are sessions
  t.ok(T.isSession("work — ✳ Fix the login bug — caffeinate ◂ claude --remote-control — 50×80"), "a waiting session (✳)")
  t.ok(T.isSession("work — ◐ Tidy the docs — caffeinate ◂ claude --r"), "a working session (spinner)")
  t.ok(T.isSession("✻ Plan the release"), "Ghostty's bare title")
  t.ok(T.isSession("dev — claude — 80×24"), "Terminal names the command: claude")
  t.ok(T.isSession("dev — node ◂ claude"), "claude at the very end")
  t.ok(not T.isSession("dev — -zsh — 80×24"), "a plain shell is left alone")
  t.ok(not T.isSession("claude-usage-widget — -zsh — 80×24"), "a folder called claude-something isn't a session")
  t.ok(not T.isSession("dev — claude-tokens — 80×24"), "nor is another command that starts with claude")
  t.ok(not T.isSession(""), "an empty title isn't")
  t.ok(not T.isSession(nil), "nor is no title")

  -- Which screen
  local tall = { name = "Tall Monitor", frame = { x = 0, y = 30, w = 1440, h = 2465 } }
  local wide = { name = "Wide Monitor", frame = { x = 1440, y = 606, w = 2560, h = 1410 } }
  local small = { name = "Built-in", frame = { x = -1512, y = 0, w = 1512, h = 945 } }
  t.eq(T.pickScreen({ wide, tall }).name, "Tall Monitor", "the tall screen is picked")
  t.eq(T.pickScreen({ wide, small }).name, "Wide Monitor", "with no tall screen, the biggest one")
  t.eq(T.pickScreen({ wide, tall }, "wide").name, "Wide Monitor", "a screen named in config.lua wins")
  t.eq(T.pickScreen({ wide, tall }, "nothing like it").name, "Tall Monitor", "a name that matches nothing falls back")
  t.eq(T.pickScreen({}), nil, "no screens, no pick")

  -- The grid
  local F = tall.frame
  local function check(n, frame)
    local rects = T.grid(n, frame)
    t.eq(#rects, n, n .. " windows get " .. n .. " places")
    local inside, apart = true, true
    for i, r in ipairs(rects) do
      if r.w < 1 or r.h < 1 or r.x < frame.x or r.y < frame.y
        or r.x + r.w > frame.x + frame.w + 0.001 or r.y + r.h > frame.y + frame.h + 0.001 then inside = false end
      for j = i + 1, #rects do
        local s = rects[j]
        if r.x < s.x + s.w and s.x < r.x + r.w and r.y < s.y + s.h and s.y < r.y + r.h then apart = false end
      end
    end
    t.ok(inside, n .. " windows all fit on the screen")
    t.ok(apart, n .. " windows don't cover each other")
    return rects
  end
  t.eq(#T.grid(0, F), 0, "no windows, no places")
  local one = check(1, F)
  t.eq(one[1].w .. "x" .. one[1].h, "1440x2465", "one window fills the screen")
  local two = check(2, F)
  t.eq(two[1].x == two[2].x and two[2].y > two[1].y, true, "two on a tall screen sit one above the other")
  local five = check(5, F)
  t.eq(five[5].w, 1440, "a short last row stretches across the screen")
  local seventeen = check(17, F)
  local cols = {}
  for _, r in ipairs(seventeen) do cols[r.x] = true end
  local ncols = 0
  for _ in pairs(cols) do ncols = ncols + 1 end
  t.ok(ncols <= 4, "17 sessions use a few columns, not one long strip")
  t.ok(seventeen[1].w > seventeen[1].h, "and each is wider than tall, like a terminal")
  check(100, F)
  local wideTwo = check(2, wide.frame)
  t.eq(wideTwo[1].y == wideTwo[2].y, true, "two on a wide screen sit side by side")
  t.eq(T.grid(3, F, 0)[1].w, 1440, "a gap can be set to 0")

  -- The moves, with fakes
  local function fakeWin(id, title, extra)
    local w = { _id = id, _title = title, at = nil, raised = 0, focused = false, sets = 0 }
    for k, v in pairs(extra or {}) do w[k] = v end
    function w:id() return self._id end
    function w:title() return self._title end
    function w:isStandard() return self.standard ~= false end
    function w:isMinimized() return self.minimized == true end
    function w:unminimize() self.minimized = false end
    function w:isFullScreen() return self.full == true end
    function w:setFullScreen(on) self.full = on end
    function w:setFrame(r) -- snap: rounds the height up to whole rows, like a terminal
      self.sets = self.sets + 1
      local h = self.snap and math.ceil(r.h / self.snap) * self.snap or r.h
      self.at = { x = r.x, y = r.y, w = r.w, h = h }
    end
    function w:frame() return self.at end
    function w:raise() self.raised = self.raised + 1 end
    function w:focus() self.focused = true end
    return w
  end
  local function fakeApp(wins, hidden)
    local a = { wins = wins, hidden = hidden, activated = false }
    function a:allWindows() return self.wins end
    function a:isHidden() return self.hidden == true end
    function a:unhide() self.hidden = false end
    function a:activate() self.activated = true end
    return a
  end

  local w1 = fakeWin(30, "work — ✳ Two — claude")
  local w2 = fakeWin(10, "work — ◐ One — claude", { minimized = true })
  local shell = fakeWin(20, "work — -zsh — 80×24")
  local odd = fakeWin(40, "✳ panel", { standard = false })
  local app = fakeApp({ w1, shell, w2, odd }, true)
  T.apps = function() return { app } end
  T.screens = function() return { wide, tall } end
  T.focused = function() return w1 end
  local later = {}
  T.later = function(secs, fn) later[#later + 1] = fn; return {} end

  local n, where = T.tile()
  t.eq(n, 2, "two sessions were tiled")
  t.eq(where, "Tall Monitor", "onto the tall screen")
  t.eq(shell.at, nil, "the plain shell didn't move")
  t.eq(odd.at, nil, "nor did a window that isn't a normal one")
  t.eq(w2.at and w2.at.y, 30, "the oldest session goes first, at the top")
  t.eq(w1.at and w1.at.y > 30, true, "the newer one below it")
  t.eq(w1.sets, 1, "a window that fits its tile is set once")
  t.eq(w2.minimized, false, "a minimized session is brought back")
  t.eq(app.hidden, false, "a hidden terminal app is shown")
  t.eq(app.activated, true, "the terminal comes to the front")
  t.eq(w1.focused, true, "the session you were in keeps the focus")
  t.eq(#later, 0, "no second pass when nothing was full screen")

  local full = fakeWin(50, "✳ Big", { full = true })
  T.apps = function() return { fakeApp({ full, w1 }) } end
  n = T.tile()
  t.eq(full.full, false, "a full-screen session leaves full screen")
  t.eq(full.at, nil, "and waits for the second pass to move")
  t.eq(#later, 1, "a second pass is lined up")
  later[1]()
  t.ok(full.at ~= nil, "the second pass moves it")

  -- a terminal that rounds its height up past its tile is asked again, smaller
  local big = fakeWin(60, "✳ Rows", { snap = 16 })
  T.apps = function() return { fakeApp({ big, fakeWin(61, "✳ Below") }) } end
  T.tile()
  local slot = T.grid(2, tall.frame)[1]
  t.ok(big.at and big.at.h <= slot.h + 1, "a window that rounds up past its tile is shrunk to fit")
  t.ok(big.at and big.at.h > slot.h - 16, "by no more than one row")

  T.apps = function() return { fakeApp({ shell }) } end
  n, where = T.tile()
  t.eq(n .. " " .. tostring(where), "0 none", "no sessions: nothing moves, and it says why")

  T.apps = function() return { fakeApp({ w1 }) } end
  T.screens = function() return {} end
  n, where = T.tile()
  t.eq(n .. " " .. tostring(where), "0 screen", "no screen: nothing moves, and it says why")

  -- config.lua's tile_sessions
  t.eq(T.keySpec(true), T.DEFAULT, "true is the default keys")
  t.eq(T.keySpec("ctrl+alt+s"), "ctrl+alt+s", "your own keys")
  t.eq(T.keySpec({ screen = "DELL" }), T.DEFAULT, "a table without keys gets the default keys")
  t.eq(T.keySpec({ key = "f13" }), "f13", "a table with keys")
  t.eq(T.keySpec(nil), nil, "unset is off")
  t.eq(T.keySpec(false), nil, "false is off")
  t.eq(T.screenWanted({ screen = "DELL" }), "DELL", "a screen named in the table")
  t.eq(T.screenWanted(true), nil, "otherwise none")
end
