-- cc_status.lua: session states from Claude Code's own files, and buddy.lua's use of them.
return function(t, dir)
  local S = dofile(dir .. "/cc_status.lua")
  local tmp = t.tmpdir()
  local function put(pid, d) d.pid = pid; t.writeJson(tmp .. "/" .. pid .. ".json", d) end
  put(11, { name = "Fix login", status = "busy", entrypoint = "claude-desktop", kind = "interactive" })
  put(12, { name = "Plan trip", status = "idle", entrypoint = "cli", kind = "interactive" })
  put(13, { name = "In tmux", status = "busy", entrypoint = "cli", kind = "interactive", tmux = "a:@0.%0" })
  put(14, { name = "Headless", status = "busy", entrypoint = "sdk-cli" })
  local f = io.open(tmp .. "/15.json", "w") f:write("{half a fi") f:close()
  f = io.open(tmp .. "/11.abc.key", "w") f:write("secret") f:close()
  local list = S.read(100, tmp)
  t.eq(#list, 2, "only sessions with a window; a half-written file is skipped")
  table.sort(list, function(a, b) return a.id < b.id end)
  t.eq(list[1].id .. list[1].state .. list[1].topic, "pid:11workFix login", "busy is working")
  t.eq(list[2].state, "wait", "idle is waiting")
  put(12, { name = "Plan trip", status = "busy", entrypoint = "cli" })
  t.eq(S.read(101, tmp), list, "read again only after a couple of seconds")
  t.eq(S.match("dev — Fix login — claude — 80×24", list).id, "pid:11", "found by the name in a title")
  t.eq(S.match("dev — zsh — 80×24", list), nil, "no name, no match")
  t.eq(S.match("Fix login or Plan trip", list), nil, "two names: can't tell")
  t.eq(#S.read(200, tmp .. "/nope"), 0, "no folder, no sessions")

  -- buddy.lua: no title marks, so the state in the file gives the mood and the "done" line
  local live = t.tmpdir()
  local function state(status)
    t.writeJson(live .. "/21.json", { pid = 21, name = "Fix login", status = status, entrypoint = "cli", kind = "interactive" })
  end
  state("busy")
  local B = dofile(dir .. "/tests/buddy_sandbox.lua")(dir, { wizard = 2, watch = true, halloween = false }, { sessions = live })
  B.step(1, 30)
  B.front = { pid = function() return 9 end, bundleID = function() return "com.apple.Terminal" end,
    name = function() return "Terminal" end, focusedWindow = function() return nil end }
  B.windows = { { kCGWindowLayer = 0, kCGWindowBounds = { X = 0, Y = 0, Width = 800, Height = 600 }, kCGWindowOwnerPID = 9,
    kCGWindowName = "dev — Fix login — claude — 80×24", kCGWindowNumber = 900, kCGWindowOwnerName = "Terminal" } }
  for _ = 1, 30 do B.step(1, 1); B.poll() end
  t.eq(B.M.frontState, "work", "a busy session in front: he works along")
  for i = #B.said, 1, -1 do B.said[i] = nil end
  state("idle")
  for _ = 1, 4 do B.step(1, 1); B.poll() end
  t.eq(B.M.frontState, "wait", "it stopped: waiting for you")
  t.ok(#B.said >= 1, "and he says it's done")
  t.eq(#B.errors, 0, "no errors: " .. tostring(B.errors[1]))
  B.done()
end
