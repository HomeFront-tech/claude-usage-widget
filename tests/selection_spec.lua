-- Read aloud's selection (selection.lua): the shortcut from config.lua, and getting the
-- selected text: the app is asked first, a Copy is the fallback, and the clipboard is put
-- back. Every hs.* call is stood in for: no keystroke is sent, the clipboard isn't touched.
return function(t, dir)
  local function fresh()
    local Sel = dofile(dir .. "/selection.lua")
    local f = { ax = nil, role = nil, mods = false, presses = 0, count = 1, clip = "old clipboard",
      restored = nil, trusted = true, onPress = nil }
    Sel.STEP, Sel.WAIT, Sel.MODS_WAIT = 0.02, 0.2, 0.2
    Sel.ax = function() return f.ax, f.role end
    Sel.mods = function() return f.mods end
    Sel.trusted = function() return f.trusted end
    Sel.press = function()
      f.presses = f.presses + 1
      if f.onPress then f.onPress() end
    end
    Sel.pasteboard = {
      count = function() return f.count end,
      text = function() return f.clip end,
      save = function() return { ["public.utf8-plain-text"] = f.clip } end,
      restore = function(saved) f.restored = saved["public.utf8-plain-text"]; f.clip = f.restored; f.count = f.count + 1 end,
    }
    return Sel, f
  end

  local Sel = fresh()
  local mods, key = Sel.parseKey(true)
  t.eq(table.concat(mods or {}, "+") .. "+" .. tostring(key), "ctrl+alt+r", "true is Control-Option-R")
  mods, key = Sel.parseKey("Cmd + Shift + S")
  t.eq(table.concat(mods or {}, "+") .. "+" .. tostring(key), "shift+cmd+s", "your own keys, any case, spaces allowed")
  mods, key = Sel.parseKey({ "option", "control", "F5" })
  t.eq(table.concat(mods or {}, "+") .. "+" .. tostring(key), "ctrl+alt+f5", "a list works, with the long names")
  mods, key = Sel.parseKey("f13")
  t.eq(#(mods or { 1 }) .. tostring(key), "0f13", "a function key may stand alone")
  t.eq(Sel.parseKey("r"), nil, "a bare letter is refused")
  t.eq(Sel.parseKey("shift+r"), nil, "and so is Shift with a letter")
  t.eq(Sel.parseKey("ctrl+alt"), nil, "modifiers with no key are refused")
  t.eq(Sel.parseKey("ctrl+a+b"), nil, "two keys are refused")
  t.eq(Sel.parseKey(5), nil, "a number is refused")
  t.eq(Sel.parseKey({ "ctrl", 5 }), nil, "a list with a number in it too")
  t.eq(Sel.label({ "cmd", "ctrl", "alt" }, "r"), "⌃⌥⌘R", "the label is written the way menus write it")

  -- Another copy between the two settling ticks must stay on the clipboard.
  local tick, copied, why, restored, count = nil, "old", nil, false, 1
  local env = setmetatable({ hs = { timer = { doEvery = function(_, cb)
    tick = cb; return { stop = function() end }
  end } } }, { __index = _G })
  local race = assert(loadfile(dir .. "/selection.lua", "t", env))()
  race.ax, race.mods = function() end, function() return false end
  race.press = function() count, copied = 2, "selection" end
  race.pasteboard = {
    count = function() return count end, text = function() return copied end,
    save = function() return {} end, restore = function() restored = true end,
  }
  race.get(function(text, reason) t.eq(text, nil, "a second copy isn't the selected text"); why = reason end)
  tick()
  count, copied = 3, "new copy"
  tick()
  t.eq(why, "nothing", "an ambiguous selection returns nothing")
  t.eq(copied, "new copy", "the new clipboard contents survive")
  t.eq(restored, false, "the old clipboard isn't restored over a newer copy")
  t.eq(race.pending, nil, "the interrupted request releases its pending state")

  local results, checks = {}, {}
  local function get(name, S) S.get(function(text, why) results[name] = { text = text, why = why } end) end

  -- the app says what's selected: no Copy at all
  local A, fa = fresh()
  fa.ax, fa.role = "from the app", "AXTextArea"
  get("ax", A)
  t.eq(results.ax and results.ax.text, "from the app", "the app's own answer is used at once")
  t.eq(fa.presses, 0, "with no Copy")

  -- a Mac text view with nothing selected is believed
  local B, fb = fresh()
  fb.ax, fb.role = "", "AXTextArea"
  get("empty", B)
  t.eq(results.empty and results.empty.why, "nothing", "a text view that says nothing is selected is believed")
  t.eq(fb.presses, 0, "no Copy, so no beep")

  -- the app doesn't say: Copy, read the clipboard, put the old one back
  local C, fc = fresh()
  fc.onPress = function() fc.count, fc.clip = fc.count + 1, "copied words" end
  get("copy", C)
  checks[#checks + 1] = function()
    if not results.copy then return false end
    t.eq(results.copy.text, "copied words", "an app that doesn't say gets a Copy")
    t.eq(fc.presses, 1, "one Copy")
    t.eq(fc.restored, "old clipboard", "and the clipboard is put back")
    t.eq(C.pending, nil, "ready for the next one")
    return true
  end

  -- an empty answer from something that isn't a text view isn't believed: Copy
  local C2, fc2 = fresh()
  fc2.ax, fc2.role = "", "AXWebArea"
  fc2.onPress = function() fc2.count, fc2.clip = fc2.count + 1, "page words" end
  get("web", C2)
  checks[#checks + 1] = function()
    if not results.web then return false end
    t.eq(results.web.text, "page words", "a page that says nothing is selected still gets a Copy")
    return true
  end

  -- nothing selected anywhere: the clipboard never changes
  local D, fd = fresh()
  get("none", D)
  get("again", D)
  t.eq(results.again and results.again.why, "busy", "a second ask while the first is out is turned away")
  checks[#checks + 1] = function()
    if not results.none then return false end
    t.eq(results.none.why, "nothing", "a Copy that brings nothing means nothing is selected")
    t.eq(fd.restored, nil, "and the clipboard was never touched")
    return true
  end

  -- no Accessibility: the Copy never arrives
  local E, fe = fresh()
  fe.trusted = false
  get("access", E)
  checks[#checks + 1] = function()
    if not results.access then return false end
    t.eq(results.access.why, "access", "without Accessibility it says so")
    return true
  end

  -- the shortcut's keys are still down: the Copy waits for them to come up
  local F, ff = fresh()
  ff.mods = true
  ff.onPress = function() ff.count, ff.clip = ff.count + 1, "after release" end
  get("held", F)
  t.eq(ff.presses, 0, "no Copy while the shortcut's keys are down")
  ff.mods = false
  checks[#checks + 1] = function()
    if not results.held then return false end
    t.eq(results.held.text, "after release", "the Copy goes once they're up")
    return true
  end

  -- keys held for good (a stuck modifier): it goes anyway after a moment
  local G, fg = fresh()
  fg.mods = true
  fg.onPress = function() fg.count, fg.clip = fg.count + 1, "anyway" end
  get("stuck", G)
  checks[#checks + 1] = function()
    if not results.stuck then return false end
    t.eq(results.stuck.text, "anyway", "keys that never come up don't hold it for ever")
    return true
  end

  local started = hs.timer.secondsSinceEpoch()
  return function()
    for i = #checks, 1, -1 do
      if checks[i]() then table.remove(checks, i) end
    end
    if #checks == 0 then return true end
    if hs.timer.secondsSinceEpoch() - started > 5 then
      t.ok(false, "selection: " .. #checks .. " checks never finished")
      return true
    end
    return false
  end
end
