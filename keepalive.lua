-- keep_running = true in config.lua: Buddy comes back by himself if the app stops (a crash, a
-- clean-up tool, another program quitting it). While he's shut nothing checks the plan limits, and
-- the Plan limits chart gets a hole. A small launchd job looks every five minutes
-- (bin/buddy-keepalive). Off unless set; taking the line out removes the job at the next start.
-- Quit in Buddy's own menu is meant: he then stays shut until he's opened.

local K = { EVERY = 300 }
local HOME = os.getenv("HOME") or ""

local function esc(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end

function K.paths(id, home)
  home = home or HOME
  return { label = id .. ".keepalive", plist = home .. "/Library/LaunchAgents/" .. id .. ".keepalive.plist",
    note = home .. "/Library/Application Support/claude-usage-widget/stay-quit" }
end

function K.plist(o)
  local args = {}
  for _, a in ipairs({ "/bin/sh", o.dir .. "/bin/buddy-keepalive", o.app, o.id, o.note }) do
    args[#args + 1] = "    <string>" .. esc(a) .. "</string>"
  end
  return table.concat({ '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<plist version="1.0">', "<dict>", "  <key>Label</key>", "  <string>" .. esc(o.label) .. "</string>",
    "  <key>ProgramArguments</key>", "  <array>", table.concat(args, "\n"), "  </array>",
    "  <key>StartInterval</key>", "  <integer>" .. K.EVERY .. "</integer>",
    "  <key>ProcessType</key>", "  <string>Background</string>", "</dict>", "</plist>", "" }, "\n")
end

local function read(path)
  local f = io.open(path)
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

-- At the app's start. opts: on, id, app (its path), dir, and for tests home and run(args).
-- Returns "on", "off", or "same" when nothing had to change.
function K.sync(opts)
  local p = K.paths(opts.id, opts.home)
  os.remove(p.note) -- he's open again
  local run = opts.run or function(args) hs.task.new("/bin/launchctl", nil, args):start() end
  local uid = opts.uid or (hs.execute("/usr/bin/id -u"):gsub("%s", ""))
  local have = read(p.plist)
  if not opts.on then
    if not have then return "same" end
    os.remove(p.plist)
    run({ "bootout", "gui/" .. uid .. "/" .. p.label })
    return "off"
  end
  local want = K.plist({ label = p.label, dir = opts.dir, app = opts.app, id = opts.id, note = p.note })
  if have == want then return "same" end
  hs.fs.mkdir(p.plist:match("^(.*)/"))
  local f = io.open(p.plist .. ".tmp", "w")
  if not f then return "same" end
  f:write(want)
  f:close()
  os.rename(p.plist .. ".tmp", p.plist)
  if have then run({ "bootout", "gui/" .. uid .. "/" .. p.label }) end
  -- a moment later, so a job being replaced has gone
  K.timer = hs.timer.doAfter(opts.wait or 2, function() run({ "bootstrap", "gui/" .. uid, p.plist }) end)
  return "on"
end

-- Quit from Buddy's menu: stay shut.
function K.stayQuit(id, home)
  local f = io.open(K.paths(id, home).note, "w")
  if f then f:write(os.date("%Y-%m-%d %H:%M:%S\n")) f:close() end
end

return K
