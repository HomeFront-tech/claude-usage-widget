-- The text you have selected in the app in front (Hammerspoon module), for Buddy's read
-- aloud (buddy.lua's M.readSelection).
--
-- The app is asked for it first, over Accessibility: Terminal and most Mac text views
-- answer, and nothing else is touched. An app that doesn't answer (browsers, Electron
-- apps, other terminals) gets a Copy keystroke instead, and whatever was on the clipboard
-- is put back straight after. Both ways need Accessibility for Hammerspoon or Claude
-- Buddy.app. The hs.* calls sit in Sel.ax, Sel.mods, Sel.press, Sel.trusted and
-- Sel.pasteboard, so a spec can stand in for them.

local Sel = {}

Sel.DEFAULT = "ctrl+alt+r"
Sel.WAIT = 0.6      -- seconds a Copy gets to reach the clipboard
Sel.MODS_WAIT = 0.5 -- seconds the shortcut's own keys get to come up before the Copy
Sel.STEP = 0.03

local MODS = {
  cmd = "cmd", command = "cmd", ["⌘"] = "cmd",
  ctrl = "ctrl", control = "ctrl", ["⌃"] = "ctrl",
  alt = "alt", option = "alt", opt = "alt", ["⌥"] = "alt",
  shift = "shift", ["⇧"] = "shift",
}
local ORDER = { "ctrl", "alt", "shift", "cmd" }
local SIGNS = { ctrl = "⌃", alt = "⌥", shift = "⇧", cmd = "⌘" }

-- config.lua's read_aloud -> the modifiers and the key, for hs.hotkey.bind:
--   true -> the default; "ctrl+alt+r" or { "ctrl", "alt", "r" } -> { "ctrl", "alt" }, "r".
-- nil and why when it isn't a shortcut. A letter needs Control, Option or Command with it:
-- a bare key would be taken away from every app's typing.
function Sel.parseKey(spec)
  if spec == true then spec = Sel.DEFAULT end
  local parts = {}
  if type(spec) == "string" then
    for part in spec:gmatch("[^+%s]+") do parts[#parts + 1] = part end
  elseif type(spec) == "table" then
    for _, part in ipairs(spec) do
      if type(part) ~= "string" then return nil, "every part is a word, like \"ctrl\"" end
      parts[#parts + 1] = part
    end
  else
    return nil, "write it like \"ctrl+alt+r\""
  end
  local has, key = {}, nil
  for _, part in ipairs(parts) do
    local mod = MODS[part:lower()] or MODS[part]
    if mod then has[mod] = true
    elseif key then return nil, "it has two keys, " .. key .. " and " .. part:lower()
    else key = part:lower() end
  end
  if not key then return nil, "it has no key after the modifiers" end
  if not (has.ctrl or has.alt or has.cmd or key:match("^f%d+$")) then
    return nil, "a key needs ctrl, alt or cmd with it"
  end
  local mods = {}
  for _, mod in ipairs(ORDER) do if has[mod] then mods[#mods + 1] = mod end end
  return mods, key
end

-- The shortcut the way menus write it: { "ctrl", "alt" }, "r" -> "⌃⌥R".
function Sel.label(mods, key)
  local has, out = {}, {}
  for _, mod in ipairs(mods or {}) do has[mod] = true end
  for _, mod in ipairs(ORDER) do if has[mod] then out[#out + 1] = SIGNS[mod] end end
  out[#out + 1] = tostring(key or ""):upper()
  return table.concat(out)
end

-- What the focused part of the front app says is selected, and what kind of part it is:
-- text ("" for nothing selected) and its role, or nil when the app doesn't say.
function Sel.ax()
  local ok, text, role = pcall(function()
    local system = hs.axuielement.systemWideElement()
    pcall(function() system:setTimeout(0.4) end) -- a busy app mustn't hold Buddy up
    local focused = system:attributeValue("AXFocusedUIElement")
    if not focused then return nil end
    local selected = focused:attributeValue("AXSelectedText")
    return type(selected) == "string" and selected or nil, focused:attributeValue("AXRole")
  end)
  if not ok then return nil end
  return text, role
end

-- A key of the shortcut is still held down (it would turn the Copy into something else).
function Sel.mods()
  local m = hs.eventtap.checkKeyboardModifiers()
  return (m.ctrl or m.alt or m.shift or m.cmd) and true or false
end

function Sel.press()
  hs.eventtap.event.newKeyEvent({ "cmd" }, "c", true):post()
  hs.eventtap.event.newKeyEvent({ "cmd" }, "c", false):post()
end

function Sel.trusted() return hs.accessibilityState() == true end

Sel.pasteboard = {
  count = function() return hs.pasteboard.changeCount() end,
  text = function() return hs.pasteboard.getContents() end,
  save = function() return hs.pasteboard.readAllData() end,
  restore = function(saved)
    if type(saved) == "table" and next(saved) ~= nil then hs.pasteboard.writeAllData(saved)
    else hs.pasteboard.clearContents() end
  end,
}

local function stopTimer()
  if Sel.timer then Sel.timer:stop(); Sel.timer = nil end
end

-- done(text), or done(nil, why): "nothing" (no text is selected), "access" (the Copy never
-- arrived and Accessibility is off) or "busy" (still fetching for an earlier call).
function Sel.get(done)
  local text, role = Sel.ax()
  if text and text:match("%S") then return done(text) end
  -- a Mac text view that says nothing is selected is believed: no Copy, so no beep
  if text and (role == "AXTextArea" or role == "AXTextField") then return done(nil, "nothing") end
  if Sel.pending then return done(nil, "busy") end
  Sel.pending = true
  local function finish(got, why)
    stopTimer()
    Sel.pending = nil
    if got and got:match("%S") then return done(got) end
    done(nil, why or "nothing")
  end
  local function copy()
    local pb = Sel.pasteboard
    local okSave, saved = pcall(pb.save)
    local okCount, count = pcall(pb.count)
    if not okCount then return finish(nil, "nothing") end
    if not pcall(Sel.press) then return finish(nil, "access") end
    local waited, seen = 0, nil
    Sel.timer = hs.timer.doEvery(Sel.STEP, function()
      waited = waited + Sel.STEP
      if seen then -- one step after the clipboard changed: the app has finished writing it
        local okNow, current = pcall(pb.count)
        -- A second copy belongs to the user: neither read it nor restore over it.
        if not okNow or current ~= seen then return finish(nil, "nothing") end
        local okText, got = pcall(pb.text)
        if okSave then pcall(pb.restore, saved) end
        return finish(okText and type(got) == "string" and got or nil, "nothing")
      end
      local okNow, current = pcall(pb.count)
      if okNow and current ~= count then seen = current
      elseif waited >= Sel.WAIT then finish(nil, Sel.trusted() and "nothing" or "access") end
    end)
  end
  if not Sel.mods() then return copy() end
  local held = 0
  Sel.timer = hs.timer.doEvery(Sel.STEP, function()
    held = held + Sel.STEP
    if not Sel.mods() or held >= Sel.MODS_WAIT then
      stopTimer()
      copy()
    end
  end)
end

return Sel
