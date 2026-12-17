-- Tile my sessions (Hammerspoon module, for buddy.lua's M.tileSessions): every Claude Code
-- window goes onto the tall screen (a monitor turned on its side; with none, the biggest),
-- laid out in a grid so each one is in view and none hides behind another. Ten sessions
-- get ten big tiles; a hundred get a hundred small ones, and they still all fit.
--
-- A session is a terminal window (Terminal, Ghostty, iTerm2, Warp) whose title has Claude
-- Code's ✳ or spinner, or where Terminal names the command as claude. Plain shells stay
-- where they are. Minimized sessions come back; a full-screen one leaves full screen first
-- and is placed a moment later. Oldest session top-left, newest bottom-right, so pressing
-- the keys again puts each one back in the same place.
--
-- The hs.* calls sit in T.apps, T.screens, T.focused and T.later, so a spec can stand in
-- for them.

local T = {}

T.DEFAULT = "ctrl+alt+cmd+t"
T.ASPECT = 1.4         -- width / height a tile aims for: a terminal is wider than tall
T.FULLSCREEN_WAIT = 1.5 -- seconds macOS takes to bring a window out of full screen
T.BUNDLES = { "com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable" }

-- Claude Code's title marks: ✳ while it waits, a spinner while it works (buddy.lua's SPINNER).
local MARKS = { "✳", "◐", "◓", "◑", "◒", "✢", "✶", "✻", "✽" }

-- Is this window title a Claude Code session?
function T.isSession(title)
  if type(title) ~= "string" or title == "" then return false end
  for _, mark in ipairs(MARKS) do
    if title:find(mark, 1, true) then return true end
  end
  -- Terminal.app names the running command: "dev — claude — 80×24", "python ◂ claude --remote-control"
  for _, lead in ipairs({ "— claude", "◂ claude" }) do
    local from = 1
    while true do
      local _, j = title:find(lead, from, true)
      if not j then break end
      local after = title:sub(j + 1, j + 1)
      if after == "" or after == " " then return true end
      from = j + 1
    end
  end
  return false
end

local function area(s) return s.frame.w * s.frame.h end

-- screens: { { name = , frame = { x, y, w, h } }, ... }. want: part of a screen's name, from
-- config.lua. The named screen, else the biggest tall one, else the biggest; nil for none.
function T.pickScreen(screens, want)
  if type(want) == "string" and want ~= "" then
    for _, s in ipairs(screens) do
      if s.name and s.name:lower():find(want:lower(), 1, true) then return s end
    end
  end
  local best
  for _, s in ipairs(screens) do
    if s.frame.h > s.frame.w and (not best or area(s) > area(best)) then best = s end
  end
  if best then return best end
  for _, s in ipairs(screens) do
    if not best or area(s) > area(best) then best = s end
  end
  return best
end

-- The space between tiles: some room while there are few, almost none when there are many.
function T.gapFor(n)
  if n <= 9 then return 6 end
  if n <= 30 then return 3 end
  return 1
end

-- How many columns and rows: the shape whose tiles fit the biggest T.ASPECT rectangle.
function T.shape(n, W, H, gap)
  local bestC, bestR, bestFit = 1, n, nil
  for c = 1, n do
    local r = math.ceil(n / c)
    local cw, ch = (W - (c - 1) * gap) / c, (H - (r - 1) * gap) / r
    if cw <= 0 then break end
    local fit = math.min(cw / T.ASPECT, ch)
    if ch > 0 and (not bestFit or fit > bestFit + 1e-9) then bestC, bestR, bestFit = c, r, fit end
  end
  return bestC, bestR
end

-- n places on frame, left to right, top to bottom. The rows are even: the top rows take
-- one more when n doesn't divide, and a row with fewer tiles stretches them across.
function T.grid(n, frame, gap)
  local rects = {}
  if n < 1 then return rects end
  gap = gap or T.gapFor(n)
  local _, rows = T.shape(n, frame.w, frame.h, gap)
  local base, extra = math.floor(n / rows), n % rows
  local h = (frame.h - (rows - 1) * gap) / rows
  for row = 0, rows - 1 do
    local k = base + (row < extra and 1 or 0)
    local w = (frame.w - (k - 1) * gap) / k
    local y = math.floor(frame.y + row * (h + gap))
    for col = 0, k - 1 do
      rects[#rects + 1] = { x = math.floor(frame.x + col * (w + gap)), y = y, w = math.floor(w), h = math.floor(h) }
    end
  end
  return rects
end

-- config.lua's tile_sessions -> the keys for selection.lua's parseKey (nil: off), and the
-- screen asked for. true = Control-Option-Command-T; "ctrl+alt+s" = your own keys;
-- { key = "f13", screen = "DELL" } = both (either may be left out).
function T.keySpec(cfg)
  if cfg == true then return T.DEFAULT end
  if type(cfg) == "string" then return cfg end
  if type(cfg) == "table" then return cfg.key or T.DEFAULT end
  return nil
end

function T.screenWanted(cfg)
  return type(cfg) == "table" and type(cfg.screen) == "string" and cfg.screen or nil
end

-- The hs.* parts. Only the terminal apps are asked for their windows: asking every app
-- (hs.window.allWindows) can stall on a busy one.
function T.apps()
  local out = {}
  for _, bundle in ipairs(T.BUNDLES) do
    for _, app in ipairs(hs.application.applicationsForBundleID(bundle) or {}) do out[#out + 1] = app end
  end
  return out
end

function T.screens()
  local out = {}
  for _, s in ipairs(hs.screen.allScreens() or {}) do
    local f = s:frame()
    out[#out + 1] = { name = s:name(), frame = { x = f.x, y = f.y, w = f.w, h = f.h } }
  end
  return out
end

function T.focused()
  local ok, w = pcall(hs.window.focusedWindow)
  return ok and w or nil
end

function T.later(secs, fn) return hs.timer.doAfter(secs, fn) end

-- A terminal sizes itself in whole rows and columns, and sometimes rounds up past its tile
-- into the next one. Ask again for a smaller size: less by what it went over, then twice
-- that, and so on (a row's height isn't known), four times at most. A pixel over is let
-- be: the gap between tiles takes it.
function T.fit(w, r)
  local want = { x = r.x, y = r.y, w = r.w, h = r.h }
  for try = 1, 4 do
    local f = w:frame()
    if not f then return end
    local overW, overH, more = f.w - r.w, f.h - r.h, 2 ^ (try - 1)
    if overW <= 1 and overH <= 1 then return end
    if overW > 1 then want.w = math.floor(want.w - overW * more) end
    if overH > 1 then want.h = math.floor(want.h - overH * more) end
    if want.w < 1 or want.h < 1 then return end
    w:setFrame(want, 0)
  end
end

-- Every session window, oldest first, and the apps they belong to.
function T.sessions()
  local wins, apps, seen = {}, {}, {}
  for _, app in ipairs(T.apps()) do
    local mine = false
    for _, w in ipairs(app:allWindows() or {}) do
      local id = w:id()
      if id and not seen[id] and w:isStandard() and T.isSession(w:title()) then
        seen[id], mine = true, true
        wins[#wins + 1] = w
      end
    end
    if mine then apps[#apps + 1] = app end
  end
  table.sort(wins, function(a, b) return a:id() < b:id() end)
  return wins, apps
end

-- Tile them. Returns how many sessions and the screen's name, or 0 and why ("none": no
-- sessions open, "screen": no screen). opts.screen: part of a screen's name.
function T.tile(opts)
  opts = opts or {}
  local wins, apps = T.sessions()
  if #wins == 0 then return 0, "none" end
  local target = T.pickScreen(T.screens(), opts.screen)
  if not target then return 0, "screen" end
  local before = T.focused()

  for _, app in ipairs(apps) do
    if app:isHidden() then app:unhide() end
  end
  local placed, waiting = {}, false
  for _, w in ipairs(wins) do
    if w:isMinimized() then w:unminimize() end
    if w:isFullScreen() then
      if opts.again then placed[#placed + 1] = w -- it didn't leave: place it anyway
      else w:setFullScreen(false); waiting = true end
    else
      placed[#placed + 1] = w
    end
  end
  -- Every session gets its tile now, the full-screen ones included, so the second pass
  -- puts them where they belong without moving the rest.
  local rects = T.grid(#wins, target.frame)
  local slot = {}
  for i, w in ipairs(wins) do slot[w:id()] = rects[i] end
  for _, w in ipairs(placed) do w:setFrame(slot[w:id()], 0) end
  for _, w in ipairs(placed) do T.fit(w, slot[w:id()]) end

  for _, app in ipairs(apps) do app:activate(true) end
  for _, w in ipairs(placed) do w:raise() end
  local kept = false
  if before then
    for _, w in ipairs(placed) do
      if w:id() == before:id() then w:focus(); kept = true; break end
    end
  end
  if not kept and placed[#placed] then placed[#placed]:focus() end

  if waiting then
    T.pending = T.later(T.FULLSCREEN_WAIT, function()
      T.pending = nil
      T.tile({ screen = opts.screen, again = true })
    end)
  end
  return #wins, target.name
end

return T
