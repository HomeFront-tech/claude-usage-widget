-- What each Claude Code session on this Mac is doing (Hammerspoon module, for buddy.lua).
--
-- Claude Code used to mark its window title: ✳ waiting, a spinner working. Newer versions leave
-- the title alone, but every running session keeps ~/.claude/sessions/<pid>.json with its name
-- and status (busy, waiting, idle). read() turns those files into { id, topic, state } entries;
-- match() finds the one a window title names. Only names and states are read, no transcripts.
-- Left out: sessions in tmux (they have no window of their own) and headless runs.

local S = { EVERY = 2, MIN_WORK = 20 } -- seconds between reads; shorter turns end without a word
S.DIR = (os.getenv("HOME") or "") .. "/.claude/sessions"

local FROM = { cli = true, ["claude-desktop"] = true }

-- One file's text -> an entry, or nil when it isn't a session with a window.
function S.parse(text)
  local ok, d = pcall(hs.json.decode, text)
  if not ok or type(d) ~= "table" or type(d.pid) ~= "number" or type(d.status) ~= "string" then return nil end
  if not FROM[d.entrypoint] or (d.kind ~= nil and d.kind ~= "interactive") or d.tmux then return nil end
  local name = type(d.name) == "string" and d.name:gsub("%s+", " ") or ""
  return { id = "pid:" .. math.floor(d.pid), named = name ~= "", topic = name ~= "" and name or "Claude Code",
    state = d.status == "busy" and "work" or "wait" }
end

local cache, readAt = {}, nil

-- Every session's entry, read at most every S.EVERY seconds.
function S.read(now, dir)
  if readAt and now - readAt < S.EVERY and now >= readAt then return cache end
  readAt, cache = now, {}
  dir = dir or S.DIR
  local ok, iter, state = pcall(hs.fs.dir, dir)
  if not ok or not iter then return cache end
  for file in iter, state do
    if file:match("^%d+%.json$") then
      local f = io.open(dir .. "/" .. file)
      local text = f and f:read(65536)
      if f then f:close() end
      local entry = text and S.parse(text)
      if entry then cache[#cache + 1] = entry end
    end
  end
  return cache
end

-- The session a window title names; nil when none does, or two do.
function S.match(title, list)
  local hit
  for _, e in ipairs(list) do
    if e.named and #e.topic >= 4 and title:find(e.topic, 1, true) then
      if hit then return nil end
      hit = e
    end
  end
  return hit
end

return S
