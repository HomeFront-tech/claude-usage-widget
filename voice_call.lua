-- Claude Code voice calls (`/voice call` in a Claude Code session): notice when one is live,
-- so the card can say so, and the line that starts a session with a call already on.
--
-- Claude Code doesn't offer other programs a way to see or steer its voice call, so this
-- only looks. A live call runs as a helper process (`claude --voice-call-helper`) under the
-- session's own claude process, and ~/.claude/sessions/<pid>.json holds that session's name.
-- Neither is documented: if a Claude Code update changes them, no call is found and the card
-- just shows nothing. It never mutes, ends or answers a call, and never approves anything:
-- Claude Code itself refuses approvals spoken on a call.
local M = {}

M.FLAG = "--voice-call-helper"
M.EVERY = 5           -- seconds between looks
M.PROMPT = "/voice call" -- typed as a new session's first prompt, it starts the call
M.MAX_LABEL = 28

local function basename(p) return (p or ""):match("([^/]+)/*$") end

-- `ps -axo pid=,ppid=,command=` output -> { { pid = n, ppid = n }, ... } for every call
-- helper. Only claude itself (named claude, or an older build named by its version) with the
-- flag as its first argument counts, so a grep for the flag, or a session whose prompt
-- mentions it, is never taken for a call.
local function isClaude(exe) return basename(exe) == "claude" or exe:match("/claude/versions/[%d.]+$") ~= nil end

function M.parse(out)
  local calls = {}
  for line in (out or ""):gmatch("[^\n]+") do
    local pid, ppid, cmd = line:match("^%s*(%d+)%s+(%d+)%s+(.+)$")
    local exe, first = (cmd or ""):match("^(%S+)%s+(%S+)")
    if exe and isClaude(exe) and first == M.FLAG then
      calls[#calls + 1] = { pid = tonumber(pid), ppid = tonumber(ppid) }
    end
  end
  return calls
end

local function readJson(path)
  local f = io.open(path)
  if not f then return nil end
  local s = f:read("a")
  f:close()
  local ok, t = pcall(hs.json.decode, s)
  return ok and type(t) == "table" and t or nil
end

local function shorten(s)
  local n = utf8.len(s)
  if not n or n <= M.MAX_LABEL then return s end
  return s:sub(1, utf8.offset(s, M.MAX_LABEL) - 1) .. "…"
end

-- The session a call belongs to: its name, else its folder, else nothing.
function M.label(call, home)
  local s = readJson((home or os.getenv("HOME")) .. "/.claude/sessions/" .. tostring(call.ppid) .. ".json")
  if not s then return nil end
  local name = type(s.name) == "string" and s.name:match("^%s*(.-)%s*$") or ""
  if name == "" then name = type(s.cwd) == "string" and basename(s.cwd) or "" end
  return name ~= "" and shorten(name) or nil
end

-- The card's line for the calls in `out`, or nil when there's none.
function M.text(out, home)
  local calls = M.parse(out)
  if #calls == 0 then return nil end
  if #calls > 1 then return "● On " .. #calls .. " voice calls" end
  local label = M.label(calls[1], home)
  return "● On a voice call" .. (label and (" · " .. label) or "")
end

-- Look now; cb(text or nil). One look at a time.
function M.look(cb)
  if M.task and M.task:isRunning() then return end
  local task
  task = hs.task.new("/bin/ps", function(code, out)
    if M.task == task then M.task = nil end -- a late reply never drops a newer look
    cb(code == 0 and M.text(out, M.home) or nil)
  end, { "-axo", "pid=,ppid=,command=" })
  M.task = task
  if not task:start() then M.task = nil end
end

-- Look every few seconds and call onChange(text or nil) when the answer changes.
function M.watch(opts)
  opts = opts or {}
  M.home = opts.home
  local last = false -- nothing reported yet
  local function look()
    M.look(function(text)
      if text ~= last then
        last = text
        opts.onChange(text)
      end
    end)
  end
  if M.timer then M.timer:stop() end
  M.timer = hs.timer.doEvery(opts.every or M.EVERY, look)
  look()
  return M
end

function M.stop()
  if M.timer then M.timer:stop() end
  M.timer = nil
end

return M
