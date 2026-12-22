-- Text inlined into a page's script can't change how the script is parsed: no raw "<".
return function(t, dir)
  local bad = "<!-- <script> </script>"
  local W = dofile(dir .. "/whatsnew.lua")
  local json = W.initJSON({ t = bad })
  t.eq(json:find("<", 1, true), nil, "What's New data has no raw <")
  t.eq(hs.json.decode(json).t, bad, "and reads back the same")

  local html
  local screen = { frame = function() return { x = 0, y = 0, w = 1440, h = 900 } end }
  local view = setmetatable({}, { __index = function(_, k)
    if k == "html" then return function(self, h) html = h; return self end end
    return function(self) return self end
  end })
  local settings = { ["claudeBuddy.chat"] = { { role = "user", content = bad, at = 1 } }, ["claudeBuddy.chatDraft"] = bad }
  local fake = setmetatable({
    settings = { get = function(k) return settings[k] end, set = function() end },
    screen = { find = function() return screen end, allScreens = function() return { screen } end },
    webview = { usercontent = { new = function() return { setCallback = function(self) return self end } end },
      new = function() return view end },
  }, { __index = hs })
  local C = assert(loadfile(dir .. "/chat.lua", "t", setmetatable({ hs = fake }, { __index = _G })))()
  C.open({ dir = dir, noFocus = true, anchor = function() return { x = 300, y = 600, w = 200, h = 170 } end })
  t.ok(html and not html:find("<!-- <script>", 1, true), "the chat page has no raw text from history")
end
