-- frame.lua (windows without a title bar), glass.lua and the card's whole-pixel drawing.
return function(t, dir)
  local F = dofile(dir .. "/frame.lua")
  local page = F.inline("<body><!--__FRAME__--></body>", "chart", { resize = true })
  t.ok(not page:find("__FRAME__", 1, true) and not page:find("%%[A-Z]+%%"), "frame: every placeholder is filled")
  t.ok(page:find("messageHandlers", 1, true) and page:find("chart", 1, true), "frame: talks to the page's own handler")

  t.ok(page:find("clip-path: inset(0 round " .. F.RADIUS, 1, true) and page:find("background: none !important", 1, true),
    "frame: round corners, with nothing painted outside them")

  local frame, did = { x = 100, y = 100, w = 900, h = 700 }, {}
  local state = { wv = { frame = function(_, f) if f then frame = f end return frame end,
    hswindow = function() return { minimize = function() did.min = true end, unminimize = function() did.back = true end, isMinimized = function() return did.min and not did.back end } end } }
  t.eq(F.handle(state, { type = "copy" }, {}), false, "frame: other messages are the page's own")
  t.ok(F.handle(state, { type = "window", act = "close" }, { close = function() did.close = true end }), "frame: close is handled")
  t.ok(did.close, "frame: the red dot closes")
  F.handle(state, { type = "window", act = "min" }, {})
  t.ok(did.min, "frame: the yellow dot minimises")
  F.restore(state)
  t.ok(did.back and not state.minimized, "frame: opening it again brings it back")

  local G = dofile(dir .. "/glass.lua")
  local ran, asked, ready = nil, nil, 0
  local function load(code, inApp)
    G.fn, ran, ready = nil, nil, 0
    G.load({ dir = "/w", inApp = inApp, run = function(cmd, args, done) ran = cmd .. " " .. args[1]; done(code, "") return true end,
      loadlib = function(path, name) asked = path .. ":" .. name; return function() return 1 end end }, function() ready = ready + 1 end)
  end
  load(0, false)
  t.ok(ran == nil and ready == 0, "glass: nothing outside the app")
  load(3, true)
  t.ok(ready == 0 and not G.behind({}, 20), "glass: no compiler keeps the painted card")
  load(0, true)
  t.eq(ran, "/w/app/glass.sh --if-stale", "glass: built only when its source changed")
  t.eq(asked, "/w/app/glass.dylib:claude_buddy_glass", "glass: loads it")
  t.eq(ready, 1, "glass: says when it can be used")
  local got
  G.fn = function(...) got = { ... } return 0 end
  t.ok(not G.behind({ frame = function() return { x = 1, y = 2, w = 3, h = 4 } end }, 20), "glass: no match is said")
  t.ok(got[1] == 1 and got[4] == 4 and got[5] == 20, "glass: asks for the card's own place")
end
