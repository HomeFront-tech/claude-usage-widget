-- Usage chart window (Hammerspoon module, opened by clicking the usage card)
--
-- Two views of your Claude use over time, in 1D / 5D / 1M / ALL ranges:
--   Tokens: Claude Code's token use from its own logs (bin/claude-tokens), as stacked
--     bars by token type or by model, with replies, sessions and API-price value.
--   Plan limits: the card's history file (one sample per usage check) as candlesticks
--     with a burn pane, moving average, reset markers and an "at this pace" projection.
-- The page is loaded once, out of sight, and kept (K.prepare): a click only has to show it.
-- Everything stays on this Mac. The page itself is chart.html.
-- ClaudeUsage.chart(true) opens it with demo data.

local K = {}
local WIDTH, HEIGHT = 1060, 820

local function readAll(path)
  local f = path and io.open(path)
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

-- A small JSON object file you may edit by hand (billing.json), or "{}" if it isn't there or
-- doesn't parse. Never for tokens.json: hs.json.decode takes over 3 seconds on its 250 KB,
-- and everything Hammerspoon runs stands still meanwhile.
local function smallJSON(path)
  local s = readAll(path)
  if not (s and s:match("^%s*{.*}%s*$")) then return "{}" end
  return pcall(hs.json.decode, s) and s or "{}"
end

-- tokens.json as text; the page parses it. bin/claude-tokens swaps the whole file in at
-- once, so it is never seen half-written.
local function tokensText(path)
  local s = readAll(path)
  return s and s:match("^%s*{.*}%s*$") and s or "{}"
end

-- Text for inside a <script> data block, where only "</script" and "<!--" mean anything. In
-- JSON a "<" can only be inside a string, so its escaped form reads back the same.
local function inert(s) return (s:gsub("<", "\\u003c")) end

-- Runs fn(result, error) once the page has answered; a page that's gone never answers.
local function js(code, fn)
  if not K.wv then return end
  -- hs.webview refuses a nil callback that is passed along
  if fn then K.wv:evaluateJavaScript(code, fn) else K.wv:evaluateJavaScript(code) end
end

-- In the middle of the main screen, the first time and whenever its old screen is gone.
local function place()
  local f = K.placed and K.wv:frame()
  if f then
    for _, scr in ipairs(hs.screen.allScreens()) do
      local s = scr:frame()
      local x, y = f.x + f.w / 2, f.y + 20
      if x >= s.x and x < s.x + s.w and y >= s.y and y < s.y + s.h then return end
    end
  end
  local scr = hs.screen.mainScreen():frame()
  local w, h = math.min(WIDTH, scr.w - 80), math.min(HEIGHT, scr.h - 80) + 32
  K.wv:frame({ x = scr.x + (scr.w - w) / 2, y = scr.y + (scr.h - h) / 3, w = w, h = h })
  K.placed = true
end

local function reveal()
  place()
  K.visible = true
  K.wv:show():bringToFront(true)
  hs.focus()
end

local function drop()
  if K.aliveTimer then K.aliveTimer:stop(); K.aliveTimer = nil end
  local wv = K.wv
  K.wv, K.visible, K.placed = nil, false, false
  if wv then wv:delete() end
end

-- Closing only hides the window: the loaded page stays, so the next click shows it at once.
local function conceal()
  if not K.wv then return end
  K.visible = false
  K.wv:hide()
  js("window.onVisible && window.onVisible(false)")
end
K.close = conceal

-- The window with its page loading, not shown yet.
local function build(opts)
  local demo = opts.demo == true
  K.demo, K.billing = demo, smallJSON(opts.billing)
  local init = '{"demo":' .. tostring(demo)
    .. ',"importHistory":' .. tostring(opts.importHistory == true)
    -- hs.json.encode takes tables only, so the number is written by hand
    .. ',"cadence":' .. string.format("%d", math.max(60, math.floor(tonumber(opts.cadence) or 300)))
    .. ',"current":' .. inert(hs.json.encode(opts.current or {}))
    .. ',"billing":' .. inert(K.billing) .. "}"

  local fh = assert(io.open(opts.dir .. "/chart.html"))
  local html = fh:read("a")
  fh:close()
  html = dofile(opts.dir .. "/theme.lua").inline(html, opts.dir)
  local tokens, points = "{}", ""
  if not demo then tokens, points = inert(tokensText(opts.tokens)), inert(readAll(opts.history) or "") end
  html = html:gsub("/%*__INIT__%*/null", function() return init end)
  html = html:gsub("/%*__TOKENS__%*/", function() return tokens end)
  html = html:gsub("/%*__POINTS__%*/", function() return points end)

  local uc = hs.webview.usercontent.new("chart")
  uc:setCallback(function(msg)
    local body = type(msg.body) == "table" and msg.body or {}
    if body.type == "copy" and type(body.text) == "string" then
      hs.pasteboard.setContents(body.text)
    elseif body.type == "close" then
      K.closeTimer = hs.timer.doAfter(0, conceal)
    end
  end)

  -- The page runs under the title bar (chart.html pads its top 32px): on macOS 26 and later
  -- a webview window's own title bar is see-through and shows the desktop behind it. The page
  -- is always dark (theme.css), so the window is too, which keeps the title readable in light mode.
  local scr = hs.screen.mainScreen():frame()
  local w, h = math.min(WIDTH, scr.w - 80), math.min(HEIGHT, scr.h - 80) + 32
  K.wv = hs.webview.new({ x = scr.x + (scr.w - w) / 2, y = scr.y + (scr.h - h) / 3, w = w, h = h },
      { developerExtrasEnabled = false }, uc)
    :windowStyle({ "titled", "closable", "resizable", "miniaturizable", "fullSizeContentView" })
    :darkMode(true)
    :windowTitle(demo and "Claude Usage (demo data)" or "Claude Usage")
    :deleteOnClose(false)
    -- the window being replaced (demo <-> real) reports closing after its successor exists
    :windowCallback(function(action, wv)
      if action == "closing" and K.wv == wv then
        K.visible = false
        js("window.onVisible && window.onVisible(false)")
      end
    end)
    :html(html)
end

-- opts: dir, history (path of history.jsonl), tokens (path of tokens.json), billing (path of
-- your own billing.json, optional), current (latest usage JSON), demo, importHistory (the
-- older history is being brought in; without it the History tab says how to turn it on),
-- cadence (usage check interval in seconds, optional; defaults to 300)

-- Load the page ahead of the first click, out of sight.
function K.prepare(opts)
  if not K.wv then build(opts) end
end

function K.open(opts)
  local demo = opts.demo == true
  if K.wv and K.demo ~= demo then drop() end -- switching between real and demo data
  if not K.wv then
    build(opts)
    return reveal()
  end
  reveal()
  local billing = smallJSON(opts.billing)
  if not demo and billing ~= K.billing then
    K.billing = billing
    js("window.onBilling && window.onBilling(" .. billing .. ")")
  end
  -- macOS can end a hidden page's process to save memory, which leaves an empty window. A page
  -- that doesn't answer is loaded again.
  local wv, answered = K.wv, false
  js("window.onVisible ? window.onVisible(true) : 0", function(result) answered = result == 1 end)
  if K.aliveTimer then K.aliveTimer:stop() end
  K.aliveTimer = hs.timer.doAfter(3, function()
    K.aliveTimer = nil
    if answered or K.wv ~= wv or not K.visible then return end
    drop()
    build(opts)
    reveal()
  end)
end

-- The token tallies were updated: hand the open chart the new file.
function K.pushTokens(path)
  if K.wv and not K.demo then
    K.wv:evaluateJavaScript("window.onTokens && window.onTokens(" .. tokensText(path) .. ")")
  end
end

-- A new sample arrived: add it to the open chart.
function K.push(point, current)
  if K.wv and not K.demo then
    K.wv:evaluateJavaScript("window.onPoint && window.onPoint(" .. hs.json.encode(point)
      .. "," .. hs.json.encode(current or {}) .. ")")
  end
end

return K
