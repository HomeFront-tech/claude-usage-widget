-- Tile my sessions in the buddy: the shortcut from config.lua, the menu item, and what he
-- says when there's nothing to tile (tile.lua is a stand-in here: no window moves).
return function(t, dir)
  local Real = dofile(dir .. "/tile.lua")
  local function tiler(n, why)
    local T = setmetatable({ calls = {}, n = n or 3, why = why or "Tall Monitor" }, { __index = Real })
    function T.tile(opts) T.calls[#T.calls + 1] = opts; return T.n, T.why end
    return T
  end
  local function voice()
    local V = { spoken = {} }
    function V.configure() return V end
    function V.settings() return { listen = false, answers = false, outLoud = 0 } end
    function V.speaking() return false end
    function V.hold() end
    function V.speak(text, kind, cb) V.spoken[#V.spoken + 1] = { text = text, kind = kind } end
    function V.stopSpeech() end
    function V.command() return nil end
    function V.start() end
    function V.isDumping() return false end
    function V.dumpText() return "" end
    function V.pause() end
    function V.resume() end
    function V.reading() return false end
    return V
  end
  local function item(S, pattern)
    for _, it in ipairs(S.M.menuItems()) do
      if type(it.title) == "string" and it.title:match(pattern) then return it end
    end
  end
  local function keysOf(hk) return hk and (table.concat(hk.mods, "+") .. "+" .. hk.key) end
  local sandbox = dofile(dir .. "/tests/buddy_sandbox.lua")

  -- no tile_sessions in config.lua: no shortcut, but the menu item is there
  local T, V = tiler(), voice()
  local S = sandbox(dir, { name = "Sam" }, { stubs = { ["tile.lua"] = T, ["voice.lua"] = V } })
  t.eq(#S.hotkeys, 0, "no shortcut unless config.lua asks for one")
  local menu = item(S, "^Tile my Claude sessions")
  t.eq(menu and menu.title, "Tile my Claude sessions", "the menu has Tile my Claude sessions, no shortcut after it")
  local saidBefore = #V.spoken -- his hello
  if menu then menu.fn() end
  t.eq(#T.calls, 0, "the menu item waits a moment for the menu to close")
  if S.M.tileTimer then S.M.tileTimer.fn() end
  t.eq(#T.calls, 1, "then tiles")
  t.eq(#V.spoken, saidBefore, "and says nothing when it worked")

  T.n, T.why = 0, "none"
  S.M.tileSessions()
  local line = V.spoken[#V.spoken]
  t.eq(line and line.text, "No Claude Code windows are open.", "no sessions: he says so")
  t.eq(line and line.kind, "answer", "as an answer: you asked")
  T.why = "screen"
  S.M.tileSessions()
  line = V.spoken[#V.spoken]
  t.ok(line and line.text:match("screen"), "no screen: he says so")
  T.tile = function() error("boom") end
  S.M.tileSessions()
  line = V.spoken[#V.spoken]
  t.ok(line and line.text:match("Accessibility"), "a failure is caught, and he says what may be missing")

  -- tile_sessions = true: Control-Option-Command-T, shown in the menu
  local T2 = tiler()
  local S2 = sandbox(dir, { name = "Sam", tile_sessions = true }, { stubs = { ["tile.lua"] = T2, ["voice.lua"] = voice() } })
  t.eq(#S2.hotkeys, 1, "tile_sessions = true binds one shortcut")
  local hk = S2.hotkeys[1]
  t.eq(keysOf(hk), "ctrl+alt+cmd+t", "Control-Option-Command-T")
  t.eq(item(S2, "^Tile my Claude sessions").title, "Tile my Claude sessions  ⌃⌥⌘T", "the menu shows the shortcut")
  if hk then hk.fn() end
  t.eq(#T2.calls, 1, "the shortcut tiles")
  t.eq(T2.calls[1] and T2.calls[1].screen, nil, "on the tall screen unless one is named")
  S2.M.bindTileKey()
  t.eq(hk and hk.deleted, true, "binding again lets go of the old shortcut first")

  -- a table: your own keys and screen
  local T3 = tiler()
  local S3 = sandbox(dir, { name = "Sam", tile_sessions = { key = "cmd+shift+y", screen = "DELL" } },
    { stubs = { ["tile.lua"] = T3, ["voice.lua"] = voice() } })
  t.eq(keysOf(S3.hotkeys[1]), "shift+cmd+y", "your own keys are used")
  if S3.hotkeys[1] then S3.hotkeys[1].fn() end
  t.eq(T3.calls[1] and T3.calls[1].screen, "DELL", "and the screen you named")

  -- keys that can't be used, or off
  local S4 = sandbox(dir, { name = "Sam", tile_sessions = "t" }, { stubs = { ["tile.lua"] = tiler(), ["voice.lua"] = voice() } })
  t.eq(#S4.hotkeys, 0, "a bare letter isn't bound")
  t.ok(item(S4, "^Tile my Claude sessions") ~= nil, "and the menu item is still there")
  local S5 = sandbox(dir, { name = "Sam", tile_sessions = false }, { stubs = { ["tile.lua"] = tiler(), ["voice.lua"] = voice() } })
  t.eq(#S5.hotkeys, 0, "tile_sessions = false binds nothing")
  t.eq(#S.errors + #S2.errors + #S3.errors, 0, "no errors")
end
