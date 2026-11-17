-- Turn short, safe text into a local speech file.
local S = {}

local home = os.getenv("HOME") or ""
local tasks = {}

local function trim(s)
  return (s or ""):match("^%s*(.-)%s*$")
end

local function noEmoji(s)
  local out = {}
  local ok = pcall(function()
    for _, code in utf8.codes(s) do
      if not ((code >= 0x1F000 and code <= 0x1FAFF) or
          (code >= 0x2600 and code <= 0x27BF) or
          code == 0xFE0F or code == 0x200D) then
        out[#out + 1] = utf8.char(code)
      end
    end
  end)
  return ok and table.concat(out) or s
end

local streetTypes = { "st", "ave", "rd", "dr", "blvd", "way", "cres", "crt" }

local function private(s)
  if s:match("[%w%.%+_%-]+@[%w%.%-]+%.[%a]+") or
      s:match("%d%d%d[-. ]%d%d%d[-. ]%d%d%d%d") or
      s:match("%$%s*%d") then return true end
  local words = {}
  for word in s:lower():gmatch("[%w']+") do words[#words + 1] = word end
  for i, word in ipairs(words) do
    if word:match("^%d+$") then
      for j = i + 1, math.min(i + 4, #words) do
        for _, kind in ipairs(streetTypes) do
          if words[j] == kind then return true end
        end
      end
    end
  end
  return false
end

-- Keep every sentence that is suitable for speaking (no length cap).
function S.speakable(text)
  text = tostring(text or "")
  text = text:gsub("```.-```", " "):gsub("```.*", " "):gsub("`[^`]*`", " ")
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    if not line:match("^%s*#") then -- headings are structure, not words
      -- a list item is said without its marker, as a sentence of its own
      local item, n = line:gsub("^%s*[-*+]%s+", "")
      if n == 0 then item, n = line:gsub("^%s*%d+[.)]%s+", "") end
      if n > 0 and item:match("%S") and not item:match("[%.%!%?:;,]%s*$") then item = item .. "." end
      lines[#lines + 1] = item
    end
  end
  text = noEmoji(table.concat(lines, " ")):gsub("%s+", " ")
  local keep = {}
  local at = 1
  while at <= #text do
    local a, b = text:find("[%.%!%?]+%s+", at)
    local sentence
    if a then
      sentence = text:sub(at, b):gsub("%s+$", "")
      at = b + 1
    else
      sentence = text:sub(at)
      at = #text + 1
    end
    sentence = trim(sentence)
    if sentence ~= "" and not private(sentence) and
        not sentence:match("https?://") and not sentence:match("www%.") and
        not sentence:match("^[~%.]*/[%w%._%-]") and not sentence:match("%s[~%.]*/[%w%._%-]") and
        not sentence:match("[%a]:\\[%w%._~\\%-]+") then
      sentence = trim(sentence:gsub("[%s%p]+$", function(p)
        return p:match("[%.%!%?]") and p:match("[%.%!%?]") or ""
      end))
      if sentence:match("[%w\128-\255]") then keep[#keep + 1] = sentence end
    end
  end
  if #keep == 0 then return nil end
  return table.concat(keep, " ")
end

-- Signs a terminal or a page draws around words (Claude Code's dots and corners, box
-- lines, arrows, bullets, emoji): never said.
local function sign(code)
  return (code >= 0x2190 and code <= 0x21FF) or (code >= 0x2300 and code <= 0x23FF) or
    (code >= 0x2500 and code <= 0x27BF) or (code >= 0x2B00 and code <= 0x2BFF) or
    (code >= 0x1F000 and code <= 0x1FAFF) or code == 0x2022 or code == 0x2023 or
    code == 0xFE0F or code == 0x200D
end

local function noSigns(s)
  local out = {}
  local ok = pcall(function()
    for _, code in utf8.codes(s) do
      if sign(code) or code == 0xA0 then out[#out + 1] = " "
      elseif code == 0xB7 then out[#out + 1] = ", " -- the middle dot between the parts of a status line
      else out[#out + 1] = utf8.char(code) end
    end
  end)
  return ok and table.concat(out) or s
end

-- There is a word or a number in it, not only dashes and other marks.
local function wordy(s)
  if s:match("%w") then return true end
  local found = false
  pcall(function()
    for _, code in utf8.codes(s) do
      if code >= 0xC0 and not (code >= 0x2000 and code <= 0x2BFF) and not (code >= 0x3000 and code <= 0x303F) then
        found = true
        return
      end
    end
  end)
  return found
end

local URL_END = "[%.,;:!%?%)%]\"']+$"

-- Markdown marks inside a line: a link is its words, a web address is "link to <site>",
-- and the marks for code, bold and italics go while their words stay.
local function inline(t)
  t = t:gsub("!?%[([^%]]+)%]%(%s*[^%)%s]+[^%)]*%)", "%1")
  t = t:gsub("<?(https?://[^%s<>]+)>?", function(url)
    local tail = url:match(URL_END) or ""
    local host = (url:match("^https?://([^/%?#]+)") or ""):gsub("^www%.", ""):gsub(":%d+$", ""):gsub(URL_END, "")
    if host == "" then return "link" .. tail end
    return "link to " .. host .. tail
  end)
  t = t:gsub("`", ""):gsub("%*%*", ""):gsub("__", "")
  t = (" " .. t):gsub("(%s)%*(%S[^%*]-)%*", "%1%2")
  return trim(t)
end

-- Text you picked yourself, made ready to be read out loud (voice.lua's V.read). Unlike
-- S.speakable nothing is left out for privacy, because you chose the words: code, paths and
-- numbers are read as they stand. Markdown marks, a terminal's box lines and symbols go, a
-- web address is said as "link to <site>", lines a window wrapped are joined back into
-- sentences, and each heading, list item and table row is said as a sentence of its own.
-- nil when there are no words in it.
function S.readable(text)
  text = tostring(text or ""):gsub("\r\n?", "\n"):gsub("\t", " ")
  local blocks, cur = {}, nil
  local function flush()
    local b = cur
    cur = nil
    if not b then return end
    b = trim(b:gsub("%s+", " "))
    b = b:gsub("%s+,", ","):gsub(",[%s,]*,", ","):gsub("^[,%s]+", ""):gsub("[,%s]+$", "")
    if not wordy(b) then return end
    if not b:match("[%.%!%?:;][\"')%]]*$") then b = b .. "." end
    blocks[#blocks + 1] = b
  end
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local t = trim(line)
    if t == "" or t:match("^```") or t:match("^~~~") then
      flush() -- a blank line or a code fence ends the sentence before it
    else
      local fresh, own = false, false -- starts a sentence; is one by itself
      -- a table row, drawn (box lines) or in Markdown: its cells, with a pause between them
      if t:find("\226\148\130", 1, true) or t:find("\226\148\131", 1, true) or t:find("\226\149\145", 1, true) then
        t = t:gsub("\226\148[\130\131]", ", "):gsub("\226\149\145", ", ")
        fresh, own = true, true
      elseif t:match("^|.*|$") then
        t = t:gsub("|", ", ")
        fresh, own = true, true
      end
      local ok, code = pcall(utf8.codepoint, t, 1)
      if ok and code and sign(code) then fresh = true end -- a bullet, or Claude Code's dot
      t = trim(noSigns(t))
      local heading = t:match("^#+%s+(.+)$")
      if heading then t, fresh, own = heading, true, true end
      local item = t:match("^[-*+]%s+(.+)$")
      if item then t, fresh = item, true
      elseif t:match("^%d+[.)]%s+%S") then fresh = true end -- a numbered item keeps its number
      t = inline((t:gsub("^>+%s*", "")))
      if not wordy(t) then
        flush() -- a rule, or the line under a table's headings
      else
        if fresh then flush() end
        cur = cur and (cur .. " " .. t) or t
        if own then flush() end
      end
    end
  end
  flush()
  if #blocks == 0 then return nil end
  return table.concat(blocks, " ")
end

-- Split spoken text into pieces for rendering one after another: a short first piece so
-- the voice starts quickly, then bigger ones. Pieces break at sentence ends; nothing is dropped.
local function splitLong(sentence, max)
  local parts = {}
  while #sentence > max do
    local cut
    for at = max, math.floor(max / 2), -1 do
      -- only at a space, or a comma/colon followed by one: never inside 12,500 or 10:30
      if sentence:sub(at, at):match("%s") or sentence:sub(at, at + 1):match("^[,;:]%s") then
        cut = at; break
      end
    end
    cut = cut or max
    -- never cut in the middle of a UTF-8 character
    while cut < #sentence and sentence:byte(cut + 1) and sentence:byte(cut + 1) >= 128 and
        sentence:byte(cut + 1) < 192 do cut = cut + 1 end
    parts[#parts + 1] = trim(sentence:sub(1, cut))
    sentence = trim(sentence:sub(cut + 1))
  end
  if sentence ~= "" then parts[#parts + 1] = sentence end
  return parts
end

function S.chunks(text, firstMax, max)
  firstMax, max = firstMax or 220, max or 600
  local out, current = {}, ""
  local function limit() return #out == 0 and firstMax or max end
  local function flush()
    if current ~= "" then out[#out + 1] = current; current = "" end
  end
  local at = 1
  text = tostring(text or "")
  while at <= #text do
    local a, b = text:find("[%.%!%?]+%s+", at)
    local sentence
    if a then sentence = text:sub(at, b); at = b + 1
    else sentence = text:sub(at); at = #text + 1 end
    sentence = trim(sentence)
    if sentence ~= "" then
      local pieces = #sentence > limit() and splitLong(sentence, limit()) or { sentence }
      for _, piece in ipairs(pieces) do
        if current ~= "" and #current + 1 + #piece > limit() then flush() end
        current = current == "" and piece or (current .. " " .. piece)
        if #current >= limit() then flush() end
      end
    end
  end
  flush()
  return out
end

function S.parseVoices(output)
  local voices = {}
  local seen = {}
  for line in (output or ""):gmatch("[^\r\n]+") do
    -- long names leave one space before the language: "Daniel (English (UK)) en_GB    # Hello!"
    local name, lang = line:match("^%s*(.-)%s+(%a%a[_%-]%a%a)%s+#")
    if name and name ~= "" and not seen[name] then
      seen[name] = true
      voices[#voices + 1] = { name = name, lang = lang }
    end
  end
  table.sort(voices, function(a, b)
    local function rank(v)
      local premium = v.name:match("%(Premium%)") or v.name:match("%(Enhanced%)")
      return (v.lang:lower():match("^en") and 0 or 2) + (premium and 0 or 1)
    end
    local ar, br = rank(a), rank(b)
    if ar ~= br then return ar < br end
    return a.name:lower() < b.name:lower()
  end)
  return voices
end

local known = {
  { id = "kokoro", name = "Kokoro", url = "https://github.com/hexgrad/kokoro" },
  { id = "piper", name = "Piper", url = "https://github.com/OHF-Voice/piper1-gpl" },
}

local function wrapper(id, root)
  return root .. "/Library/Application Support/claude-usage-widget/voices/" .. id
end

local function executable(path)
  local attr = hs.fs.attributes(path)
  return attr and attr.mode == "file" and (attr.permissions or ""):find("x") ~= nil or false
end

function S.configure(opts)
  if opts and opts.home then home = opts.home end
  return S
end

function S.engines(root)
  root = root or home
  local result = {}
  for _, engine in ipairs(known) do
    local name, url, id = engine.name, engine.url, engine.id
    result[#result + 1] = {
      id = id, name = name, url = url, installed = executable(wrapper(id, root)),
      setup = "Set up the " .. name .. " text-to-speech engine (" .. url ..
        ") on this Mac for Claude Buddy. Install it in its own folder under " ..
        "~/Library/Application Support/claude-usage-widget/voices/" .. id ..
        "-engine, then create an executable script at " ..
        "~/Library/Application Support/claude-usage-widget/voices/" .. id ..
        ". With --voices it prints the available voice names, one per line. " ..
        "With <input.txt> <output.wav> [voice] it reads the text file, writes " ..
        "the speech to the wav file and exits 0. Start the engine with exec so stopping " ..
        "the script stops the engine. Test it on one sentence and " ..
        "play the result with afplay. Don't change anything in the " ..
        "claude-usage-widget folder.",
    }
  end
  return result
end

-- One render at a time, for every speech.lua loaded in this Hammerspoon (Buddy's voice, the
-- setup wizard's "try it"): a cloned voice holds ~5.5 GB while it works, and a stopped render
-- can take a moment to exit. A render that finds another one running waits for it to end.
-- Keyed by the voices folder's home, so a spec's own home never waits on the buddy's renders.
local function gate()
  local all = rawget(_G, "ClaudeBuddySpeechGates")
  if type(all) ~= "table" then all = {}; rawset(_G, "ClaudeBuddySpeechGates", all) end
  all[home] = all[home] or { busy = nil, queue = {} }
  return all[home]
end

local Job = {}
Job.__index = Job
function Job:isRunning() return self.waiting or (self.task ~= nil and self.task:isRunning()) end
function Job:pid() return self.task and self.task:pid() or nil end

local function release(job)
  local g = job.gate
  if g.busy ~= job then return end
  g.busy = nil
  while not g.busy and g.queue[1] do
    local nextJob = table.remove(g.queue, 1)
    nextJob.waiting = false
    g.busy = nextJob
    nextJob.start()
  end
end

-- How many renders are running (0 or 1) and waiting, for specs and the console.
function S.renders()
  local g = gate()
  return g.busy and 1 or 0, #g.queue
end

-- The caller owns the resulting audio file and removes it after playback. Returns the
-- render (running, or waiting for the one before it) for S.cancel, or nil when it already
-- ended (done has been called).
function S.render(text, choice, done)
  choice = choice or { engine = "system" }
  local engine = choice.engine or "system"
  local command = engine == "system" and "/usr/bin/say" or wrapper(engine, home)
  if engine ~= "system" and not executable(command) then
    done(nil, "Voice engine " .. engine .. " is not installed.")
    return nil
  end
  local temp = hs.fs.temporaryDirectory() or "/tmp"
  local base = temp:gsub("/$", "") .. "/claude-buddy-speech-" .. hs.host.uuid()
  local input = base .. ".txt"
  local output = base .. (engine == "system" and ".aiff" or ".wav")
  local file, why = io.open(input, "w")
  if not file then done(nil, why or "Couldn't write speech text."); return nil end
  file:write(text)
  file:close()
  local args
  if engine == "system" then
    args = {}
    if choice.name and choice.name ~= "" then args[#args + 1] = "-v"; args[#args + 1] = choice.name end
    args[#args + 1] = "-f"; args[#args + 1] = input
    args[#args + 1] = "-o"; args[#args + 1] = output
  else
    args = { input, output }
    if choice.name and choice.name ~= "" then args[#args + 1] = choice.name end
  end
  local job = setmetatable({ gate = gate(), input = input, done = done, waiting = false }, Job)
  local ended = false
  function job.start()
    local task
    task = hs.task.new(command, function(code, _, err)
      tasks[task] = nil
      ended = true
      os.remove(input)
      release(job)
      if code == 0 and hs.fs.attributes(output, "mode") == "file" then return done(output) end
      os.remove(output)
      done(nil, trim(err) ~= "" and trim(err) or "Speech rendering failed.")
    end, args)
    if not task or not task:start() then
      ended = true
      os.remove(input)
      os.remove(output)
      release(job)
      done(nil, "Speech renderer couldn't start.")
      return
    end
    job.task = task
    tasks[task] = true
  end
  if job.gate.busy then
    job.waiting = true
    job.gate.queue[#job.gate.queue + 1] = job
    return job
  end
  job.gate.busy = job
  job.start()
  if ended then return nil end
  return job
end

-- Stop a render nobody wants any more. Its done callback still runs, with no output.
function S.cancel(job)
  if not job then return end
  if job.waiting then -- never started: take it out of the line
    job.waiting = false
    for i, other in ipairs(job.gate.queue) do
      if other == job then table.remove(job.gate.queue, i); break end
    end
    os.remove(job.input)
    hs.timer.doAfter(0, function() job.done(nil, "Speech was stopped before it started.") end)
    return
  end
  local task = job.task
  if not (task and task:isRunning()) then return end
  -- engine wrappers are usually shell scripts that run the real engine as a child; stopping
  -- only the wrapper would leave a multi-gigabyte render running on its own
  local pid = task:pid()
  if pid then hs.task.new("/usr/bin/pkill", nil, { "-TERM", "-P", tostring(pid) }):start() end
  task:terminate()
end

return S
