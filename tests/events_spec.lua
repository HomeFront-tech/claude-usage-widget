-- Folder names may be reused, and a replacement log can have the same length.
return function(t, dir)
  local now, folderCallback, tick = 100, nil, nil
  local content, inode = "old\n", 1
  local fake = {
    fs = { attributes = function(path)
      if path == "/fake/log" then return { size = #content, dev = 1, ino = inode } end
      if path:find("%.app$") then return path == "/Applications/Safari.app" and {} or nil end
      return {}
    end },
    timer = { secondsSinceEpoch = function() return now end,
      doEvery = function(_, cb) tick = cb; return {} end },
    pathwatcher = { new = function(_, cb)
      folderCallback = cb
      return { start = function(self) return self end }
    end },
  }
  local fakeIO = { open = function()
    local offset = 0
    return { seek = function(_, _, n) offset = n end,
      read = function(_, n) return content:sub(offset + 1, offset + n) end,
      close = function() end }
  end }
  local env = setmetatable({ hs = fake, io = fakeIO }, { __index = _G })
  local E = assert(loadfile(dir .. "/events.lua", "t", env))()
  local heard = {}
  E.start({ system_events = false, events = {
    { folder = "/fake/folder", match = "build", cooldown = 10 },
    { log = "/fake/log", match = "hit", cooldown = 0 },
  } }, function(ev) heard[#heard + 1] = ev end)
  local flag = { itemIsFile = true, itemCreated = true }
  folderCallback({ "/fake/folder/build", "/fake/folder/build" }, { flag, flag })
  t.eq(#heard, 1, "one reaction per folder event burst")
  now = now + 11
  folderCallback({ "/fake/folder/build" }, { flag })
  t.eq(#heard, 2, "a reused filename reacts after the cooldown")
  content, inode = "hit\n", 2
  tick()
  t.eq(#heard, 3, "an equal-size replacement is read from its beginning")
  t.eq(heard[3] and heard[3].text, "hit\n", "the rotated log match is delivered")
  tick()
  t.eq(#heard, 3, "the same log generation is not replayed")
  content, inode = "hit\nextra\n", 3
  tick()
  t.eq(#heard, 4, "a larger replacement also starts at zero")

  content = content .. "h"
  tick()
  t.eq(#heard, 4, "an incomplete match waits for the next write")
  content = content .. "it"
  tick()
  t.eq(#heard, 5, "a match split between polls reacts")
  content = content .. " more\n"
  tick()
  t.eq(#heard, 5, "the already matched partial line doesn't react twice")
  content = content .. "h"
  tick()
  content, inode = "it\n", 4
  tick()
  t.eq(#heard, 5, "rotation discards the old partial suffix")
  content = content .. "h"
  tick()
  content = "it"
  tick()
  t.eq(#heard, 5, "truncation also discards the old partial suffix")

  -- Multi-line patterns still work when a partial first line arrives separately.
  E.start({ system_events = false, events = {
    { log = "/fake/log", match = "Build (phase\ncomplete)", cooldown = 0 },
  } }, function(ev) heard[#heard + 1] = ev end)
  content = content .. "Build "
  tick()
  content = content .. "phase\ncomplete\n"
  tick()
  t.eq(#heard, 6, "a pattern may span lines in the completed fragment")
  t.eq(heard[6] and heard[6].caps[1], "phase\ncomplete", "cross-line captures are preserved")

  E.start({ system_events = false, events = {
    { log = "/fake/log", match = "prefix.*done", cooldown = 0 },
  } }, function(ev) heard[#heard + 1] = ev end)
  content = content .. "prefix" .. string.rep("x", 5000)
  tick()
  content = content .. "done"
  tick()
  t.eq(#heard, 6, "an incomplete line retains at most 4 KB between polls")
  -- crashes: their apps, not the system's helpers, and not the same app all day
  t.eq(E.crashWorthIt("MacinTalkAUSP", "d1"), false, "a background helper's crash gets no line")
  t.eq(E.crashWorthIt("Safari", "d1"), true, "an app's crash gets a line")
  t.eq(E.crashWorthIt("Safari", "d1"), true, "and a second one that day")
  t.eq(E.crashWorthIt("Safari", "d1"), false, "the third that day is left alone")
  t.eq(E.crashWorthIt("Safari", "d2"), true, "a new day starts the count again")

  -- one bad pattern doesn't stop the other rules, and is said once
  local said, realPrint = {}, env.print
  env.print = function(m) said[#said + 1] = tostring(m) end
  local before = #heard
  E.start({ system_events = false, events = {
    { log = "/fake/log", match = "[", cooldown = 0 },
    { log = "/fake/log", match = "x(", cooldown = 0 },
    { log = "/fake/log", match = "good", cooldown = 0 },
  } }, function(ev) heard[#heard + 1] = ev end)
  content = content .. "x good\n"
  t.ok(pcall(tick), "a bad pattern doesn't break the watcher")
  content = content .. "x good\n"
  pcall(tick)
  env.print = realPrint
  t.eq(#heard - before, 2, "the good rule still reacts")
  t.eq(#said, 2, "each bad rule is named once")
end
