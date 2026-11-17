-- Read aloud in the buddy: the shortcut from config.lua, the menu item, and what he does
-- with the selection (selection.lua and voice.lua are stand-ins here).
return function(t, dir)
  local function voice()
    local V = { spoken = {}, reads = {}, stops = 0, isReading = false, readOk = true }
    function V.configure() return V end
    function V.settings() return { listen = false, answers = false, outLoud = 0 } end
    function V.speaking() return false end
    function V.hold() end
    function V.speak(text, kind, cb) V.spoken[#V.spoken + 1] = { text = text, kind = kind, cb = cb } end
    function V.stopSpeech() V.stops = V.stops + 1 end
    function V.command() return nil end
    function V.start() end
    function V.isDumping() return false end
    function V.dumpText() return "" end
    function V.pause() end
    function V.resume() end
    function V.reading() return V.isReading end
    function V.read(text, cb)
      V.reads[#V.reads + 1] = { text = text, cb = cb }
      if V.readOk then return true end
      return false, "No voice today."
    end
    return V
  end
  local Real = dofile(dir .. "/selection.lua")
  local function selection()
    local Sel = setmetatable({ asked = 0, text = nil, why = nil }, { __index = Real })
    function Sel.get(done) Sel.asked = Sel.asked + 1; done(Sel.text, Sel.why) end
    return Sel
  end
  local function item(S, pattern)
    for _, it in ipairs(S.M.menuItems()) do
      if type(it.title) == "string" and it.title:match(pattern) then return it end
    end
  end
  local sandbox = dofile(dir .. "/tests/buddy_sandbox.lua")

  -- no read_aloud in config.lua: no shortcut, but the menu item is there
  local V, Sel = voice(), selection()
  local S = sandbox(dir, { name = "Sam" }, { stubs = { ["voice.lua"] = V, ["selection.lua"] = Sel } })
  t.eq(#S.hotkeys, 0, "no shortcut unless config.lua asks for one")
  local menu = item(S, "^Read the selected text out loud")
  t.ok(menu ~= nil, "the menu has Read the selected text out loud")
  t.eq(menu and menu.title, "Read the selected text out loud", "with no shortcut after it")

  Sel.text = "Some words I picked."
  if menu then menu.fn() end
  t.eq(Sel.asked, 0, "the menu item waits a moment for the menu to close")
  if S.M.readTimer then S.M.readTimer.fn() end
  t.eq(Sel.asked, 1, "then asks for the selection")
  t.eq(V.reads[1] and V.reads[1].text, "Some words I picked.", "and hands it to the voice to read")
  t.ok(V.reads[1] and V.reads[1].cb.onStart and V.reads[1].cb.onEnd, "with callbacks for his mouth")
  local saidBefore = #V.spoken
  if V.reads[1] then V.reads[1].cb.onStart(1.5); V.reads[1].cb.onEnd(false) end
  t.eq(#V.spoken, saidBefore, "reading puts nothing in his bubble")

  V.isReading = true
  t.eq(item(S, "^Stop reading") ~= nil, true, "while he reads the menu says Stop reading")
  S.M.readSelection()
  t.eq(V.stops, 1, "asking again while he reads stops him")
  t.eq(Sel.asked, 1, "without fetching the selection again")
  V.isReading = false

  Sel.text, Sel.why = nil, "nothing"
  S.M.readSelection()
  t.eq(#V.reads, 1, "nothing selected: nothing is read")
  local line = V.spoken[#V.spoken]
  t.ok(line and line.text:match("^Select some text"), "he says to select some text first")
  t.eq(line and line.kind, "answer", "as an answer: you asked")

  Sel.why = "access"
  S.M.readSelection()
  line = V.spoken[#V.spoken]
  t.ok(line and line.text:match("Accessibility"), "without Accessibility he says what he needs")

  Sel.why = "busy"
  local before = #V.spoken
  S.M.readSelection()
  t.eq(#V.spoken, before, "a second press while the first is still fetching says nothing")

  Sel.text, Sel.why, V.readOk = "Words.", nil, false
  S.M.readSelection()
  line = V.spoken[#V.spoken]
  t.eq(line and line.text, "No voice today.", "when the voice can't read it he says why")
  t.eq(#S.errors, 0, "no errors")

  -- read_aloud = true: Control-Option-R, shown in the menu
  local V2, Sel2 = voice(), selection()
  local S2 = sandbox(dir, { name = "Sam", read_aloud = true }, { stubs = { ["voice.lua"] = V2, ["selection.lua"] = Sel2 } })
  t.eq(#S2.hotkeys, 1, "read_aloud = true binds one shortcut")
  local hk = S2.hotkeys[1]
  t.eq(hk and (table.concat(hk.mods, "+") .. "+" .. hk.key), "ctrl+alt+r", "Control-Option-R")
  local menu2 = item(S2, "^Read the selected text out loud")
  t.eq(menu2 and menu2.title, "Read the selected text out loud  ⌃⌥R", "the menu shows the shortcut")
  Sel2.text = "From the shortcut."
  if hk then hk.fn() end
  t.eq(V2.reads[1] and V2.reads[1].text, "From the shortcut.", "the shortcut reads the selection")
  S2.M.bindReadKey()
  t.eq(hk and hk.deleted, true, "binding again lets go of the old shortcut first")
  t.eq(#S2.hotkeys, 2, "and binds afresh")

  -- your own keys
  local S3 = sandbox(dir, { name = "Sam", read_aloud = "cmd+shift+s" }, { stubs = { ["voice.lua"] = voice(), ["selection.lua"] = selection() } })
  local own = S3.hotkeys[1]
  t.eq(own and (table.concat(own.mods, "+") .. "+" .. own.key), "shift+cmd+s", "your own keys are used")

  -- a shortcut that can't be used: none is bound, and the menu still works
  local S4 = sandbox(dir, { name = "Sam", read_aloud = "r" }, { stubs = { ["voice.lua"] = voice(), ["selection.lua"] = selection() } })
  t.eq(#S4.hotkeys, 0, "a bare letter isn't bound")
  t.eq(item(S4, "^Read the selected text out loud") ~= nil, true, "and the menu item is still there")
  local S5 = sandbox(dir, { name = "Sam", read_aloud = false }, { stubs = { ["voice.lua"] = voice(), ["selection.lua"] = selection() } })
  t.eq(#S5.hotkeys, 0, "read_aloud = false binds nothing")
end
