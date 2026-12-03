-- Real refreshes never cross into the screenshot demo.
return function(t, dir)
  local K = dofile(dir .. "/chart.lua")
  local calls = 0
  K.wv = { evaluateJavaScript = function() calls = calls + 1 end }
  K.demo = true
  K.push({ t = 123, v = {} }, { plan = "real" })
  K.pushTokens(nil)
  t.eq(calls, 0, "demo ignores real usage and token refreshes")
  K.demo = false
  K.push({ t = 123, v = {} }, { plan = "real" })
  t.eq(calls, 1, "normal charts receive usage refreshes")

  -- Capture INIT without opening a native window or reading any user data.
  local realNew, realUC, realFocus, realScreen = hs.webview.new, hs.webview.usercontent.new, hs.focus, hs.screen.mainScreen
  local realPasteboard = hs.pasteboard.setContents
  local html, callback, copied, copyCalls
  copyCalls = 0
  local ok, err = pcall(function()
    hs.webview.new = function()
      return setmetatable({}, { __index = function(_, k)
        if k == "html" then return function(self, h) html = h; return self end end
        return function(self) return self end
      end })
    end
    hs.webview.usercontent.new = function() return { setCallback = function(self, fn) callback = fn; return self end } end
    hs.pasteboard.setContents = function(text) copied = text; copyCalls = copyCalls + 1; return true end
    hs.focus = function() end
    hs.screen.mainScreen = function() return { frame = function() return { x = 0, y = 0, w = 1200, h = 900 } end } end
    local opts = { dir = dir, history = t.tmpdir() .. "/missing-history.jsonl" }
    for _, cadence in ipairs({ 300, 600, 900, 1800 }) do
      opts.cadence = cadence
      dofile(dir .. "/chart.lua").open(opts)
      local init = hs.json.decode(html:match("const INIT = (.-) ||"))
      t.eq(init.cadence, cadence, "INIT carries the check cadence in seconds")
    end
    opts.cadence = nil
    dofile(dir .. "/chart.lua").open(opts)
    local init = hs.json.decode(html:match("const INIT = (.-) ||"))
    t.eq(init.cadence, 300, "old callers keep the five-minute cadence")
    t.eq(#init.points, 0, "missing history still loads")
    callback({ body = { type = "copy", text = "Model\tTokens\nExample\t123.5" } })
    t.eq(copied, "Model\tTokens\nExample\t123.5", "copy bridge preserves table text exactly")
    callback({ body = { type = "copy", text = {} } })
    callback({ body = { type = "copy" } })
    callback({ body = "invalid" })
    callback({})
    callback({ body = { type = "other", text = "ignored" } })
    t.eq(copyCalls, 1, "invalid and unrelated messages cannot write the clipboard")
  end)
  hs.webview.new, hs.webview.usercontent.new, hs.focus, hs.screen.mainScreen = realNew, realUC, realFocus, realScreen
  hs.pasteboard.setContents = realPasteboard
  t.ok(ok, "chart INIT spec ran" .. (ok and "" or (": " .. tostring(err))))
end
