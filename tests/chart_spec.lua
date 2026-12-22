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
    t.eq(init.points, nil, "samples stay out of INIT, so Lua never parses or re-encodes them")
    t.eq(html:match('id="pointsData"[^>]*>(.-)</script>'), "", "missing history still loads")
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

  -- Loaded ahead, shown on a click, hidden on close, and loaded again if its page has died.
  local made, answer, focused = {}, 1, 0
  local rNew, rUC, rFocus, rTimer = hs.webview.new, hs.webview.usercontent.new, hs.focus, hs.timer.doAfter
  local timers = {}
  local passed, why = pcall(function()
    hs.webview.new = function()
      local w = { shown = 0, hidden = 0, deleted = 0, js = {} }
      made[#made + 1] = w
      return setmetatable(w, { __index = function(_, k)
        return function(self, ...)
          local a, b = ...
          if k == "evaluateJavaScript" and select("#", ...) == 2 and b == nil then error("nil callback") end -- as hs.webview does
          if k == "show" then self.shown = self.shown + 1
          elseif k == "hide" then self.hidden = self.hidden + 1
          elseif k == "delete" then self.deleted = self.deleted + 1
          elseif k == "windowCallback" then self.onWindow = a
          elseif k == "deleteOnClose" then self.keeps = a == false
          elseif k == "frame" and not a then return { x = 0, y = 0, w = 1000, h = 700 }
          elseif k == "evaluateJavaScript" then
            self.js[#self.js + 1] = a
            if b and answer then b(answer) end
          end
          return self
        end
      end })
    end
    hs.webview.usercontent.new = function() return { setCallback = function(self) return self end } end
    hs.focus = function() focused = focused + 1 end
    hs.timer.doAfter = function(_, fn) timers[#timers + 1] = fn; return { stop = function() end } end
    local C = dofile(dir .. "/chart.lua")
    local o = { dir = dir, history = t.tmpdir() .. "/none.jsonl" }
    C.prepare(o)
    t.ok(#made == 1 and made[1].shown == 0 and focused == 0, "prepare loads it out of sight, without taking focus")
    t.ok(made[1].keeps, "closing the window keeps its page")
    C.prepare(o)
    t.eq(#made, 1, "one page is enough")
    C.open(o)
    t.ok(#made == 1 and made[1].shown == 1 and focused == 1, "a click only shows the loaded page")
    timers[#timers]()
    t.eq(#made, 1, "a page that answers is kept")
    C.close()
    t.ok(made[1].hidden == 1 and made[1].deleted == 0, "close hides it")
    t.ok(made[1].js[#made[1].js]:find("onVisible(false)", 1, true), "and tells the page to rest")
    answer = nil
    C.open(o)
    timers[#timers]()
    t.ok(#made == 2 and made[1].deleted == 1 and made[2].shown == 1, "a page that doesn't answer is loaded again")
    C.open({ dir = dir, demo = true })
    t.ok(#made == 3 and made[2].deleted == 1, "demo data gets a page of its own")
  end)
  hs.webview.new, hs.webview.usercontent.new, hs.focus, hs.timer.doAfter = rNew, rUC, rFocus, rTimer
  t.ok(passed, "window spec ran: " .. tostring(why))
end
