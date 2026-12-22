-- Wardrobe: the skin picker window (Hammerspoon module). The page is wardrobe.html.
--
-- Nothing here depends on buddy.lua: W.open gets plain values and callbacks. Opening has to
-- be quick, so skin files are never decoded in Lua (hs.json.decode is slow enough to freeze
-- Hammerspoon): their raw text goes into the page, which parses each one and skips a
-- broken one. Which skins exist, and their names and groups, come from the skins instance.

local W = {}
local Frame -- frame.lua, loaded with the first window

local BASE_URL = "https://claude-buddy.invalid/wardrobe" -- never fetched; gives localStorage an origin
local USER_SKINS = "/Library/Application Support/claude-usage-widget/skins"

local function readFile(path)
  local f = io.open(path)
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

-- "<" only appears inside strings in valid JSON, where \u003c means the same, so no
-- file can end its script element early.
local function escape(s) return (s:gsub("<", "\\u003c")) end

-- The pick comes first, then the repo's copy: the page uses the first that parses, as
-- skins.lua keeps the repo's skin when your own file of the same id is broken.
local function skinTags(list, dirs)
  local out = {}
  for _, s in ipairs(list) do
    -- an id is a file name; anything that couldn't sit in an attribute is left out
    if not s.id:find('[<>"&/]') then
      for _, dir in ipairs(dirs) do
        local text = readFile(dir .. "/" .. s.id .. ".json")
        if text and utf8.len(text) then
          out[#out + 1] = '<script type="application/json" data-skin="' .. s.id .. '">' .. escape(text) .. "</script>"
        end
      end
    end
  end
  return table.concat(out, "\n")
end

local function hoursList(v)
  local out = {}
  for _, h in ipairs(type(v) == "table" and v or {}) do
    if type(h) == "number" then out[#out + 1] = h end
  end
  return out
end

-- The whole page as one string.
function W.page(opts)
  local dir = opts.dir
  local list, groups = opts.skins.list(), opts.skins.groups()
  local init = { skins = list, groups = groups, current = opts.current,
                 shuffle = tonumber(opts.shuffle) or 0, choices = hoursList(opts.choices) }
  local html = assert(readFile(dir .. "/wardrobe.html"), "wardrobe.html is missing")
  local draw = assert(readFile(dir .. "/buddy_draw.js"), "buddy_draw.js is missing")
  local tags = skinTags(list, { opts.userDir or (os.getenv("HOME") .. USER_SKINS), dir .. "/skins" })
  local data = escape(hs.json.encode(init))
  Frame = Frame or dofile(dir .. "/frame.lua")
  html = Frame.inline(dofile(dir .. "/theme.lua").inline(html, dir), "wardrobe", { resize = true })
  html = html:gsub("/%*__BUDDY_DRAW__%*/", function() return draw end)
  html = html:gsub("/%*__INIT__%*/null", function() return data end)
  html = html:gsub("<!%-%-__SKINS__%-%->", function() return tags end)
  return html
end

-- Calls one of opts' callbacks; an error in it is logged, never left to break the window.
local function call(name, ...)
  local fn = W.opts and W.opts[name]
  if not fn then return end
  local ok, err = pcall(fn, ...)
  if not ok then print("[buddy wardrobe] " .. name .. ": " .. tostring(err)) end
end

local function known(id)
  for _, s in ipairs(W.opts.skins.list()) do
    if s.id == id then return true end
  end
  return false
end

local function wornNow()
  local ok, s = pcall(W.opts.skins.current)
  return ok and s and s.id or nil
end

-- A message from the page.
function W.handle(body)
  if type(body) ~= "table" or not W.opts then return end
  local kind = body.type
  if kind == "ready" then
    W.update(W.state) -- anything that changed while the page was loading
  elseif kind == "pick" then
    if type(body.id) ~= "string" or not known(body.id) then return end
    call("onPick", body.id)
    W.update({ current = wornNow() })
  elseif kind == "surprise" then
    call("onSurprise")
    W.update({ current = wornNow() })
  elseif kind == "shuffle" then
    local hours = tonumber(body.hours)
    if not hours then return end
    local ok = hours == 0
    for _, h in ipairs(W.opts.choices or {}) do ok = ok or h == hours end
    if not ok then return end
    call("onShuffle", hours > 0 and math.tointeger(hours) or false)
    W.update({ shuffle = hours > 0 and hours or false })
  elseif kind == "close" then
    -- not from inside the webview's own callback
    W.closeTimer = hs.timer.doAfter(0, W.close)
  end
end

-- state: { current = id, shuffle = hours or false }; either may be left out.
function W.update(state)
  if type(state) ~= "table" then return end
  W.state = W.state or {}
  if state.current ~= nil then W.state.current = state.current end
  if state.shuffle ~= nil then W.state.shuffle = tonumber(state.shuffle) or 0 end
  if W.wv and next(W.state) then
    W.wv:evaluateJavaScript("window.onState && window.onState(" .. hs.json.encode(W.state) .. ")")
  end
end

function W.close()
  local wv = W.wv
  W.wv, W.uc, W.opts, W.state, W.minimized, W.unzoomed = nil, nil, nil, nil, nil, nil
  if wv then wv:delete() end
end

-- opts: dir, skins (ClaudeBuddy.skins), current (id worn), shuffle (hours or false),
-- choices (the hour options), onPick(id), onSurprise(), onShuffle(hours or false),
-- userDir (optional; your own skins folder).
function W.open(opts)
  if W.wv then
    W.opts = opts
    W.update({ current = opts.current, shuffle = opts.shuffle or false })
    Frame.restore(W)
    W.wv:show():bringToFront(true)
    hs.focus()
    return
  end
  local html = W.page(opts)
  W.opts, W.state = opts, {}

  W.uc = hs.webview.usercontent.new("wardrobe")
  W.uc:setCallback(function(msg)
    if not Frame.handle(W, msg.body, { min = { w = 640, h = 560 }, close = function() W.closeTimer = hs.timer.doAfter(0, W.close) end }) then
      W.handle(msg.body)
    end
  end)
  local scr = hs.screen.mainScreen():frame()
  local w, h = math.min(1366, scr.w - 40), math.min(1040, scr.h - 40)
  W.wv = Frame.style(hs.webview.new({ x = scr.x + (scr.w - w) / 2, y = scr.y + (scr.h - h) / 3, w = w, h = h },
      { developerExtrasEnabled = false }, W.uc), { resize = true })
    :darkMode(true)
    :windowTitle("Wardrobe")
    :deleteOnClose(true)
    :windowCallback(function(action, wv)
      if action == "closing" and W.wv == wv then W.wv, W.uc, W.opts, W.state = nil, nil, nil, nil end
    end)
    :html(html, BASE_URL)
    :show()
  W.wv:bringToFront(true)
  hs.focus()
end

return W
