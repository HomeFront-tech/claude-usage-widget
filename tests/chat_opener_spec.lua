-- Greetings belong to the panel that requested them, unlike explicit user messages.
return function(t, dir)
  local realHS = hs
  local archive = t.tmpdir() .. "/chat-archive.jsonl"
  local settings, timers, windows = {}, {}, {}
  local screen = { frame = function() return { x = 0, y = 0, w = 1440, h = 900 } end }
  local ok, err = pcall(function()
    hs = {
      settings = { get = function(k) return settings[k] end, set = function(k, v) settings[k] = v end },
      timer = { secondsSinceEpoch = function() return 10000 end, doAfter = function(delay, fn)
        local timer = { delay = delay, fire = fn, stop = function(self) self.stopped = true end }
        timers[#timers + 1] = timer
        return timer
      end },
      fs = realHS.fs, json = realHS.json,
      screen = { find = function() return screen end, allScreens = function() return { screen } end },
      drawing = { windowLevels = { floating = 1 }, windowBehaviors = { canJoinAllSpaces = 1 } },
      webview = { usercontent = { new = function() return { setCallback = function(self) return self end } end },
        new = function()
          local w = setmetatable({}, { __index = function(_, k)
            if k == "windowCallback" then return function(self, fn) self.closed = fn; return self end end
            return function(self) return self end
          end })
          windows[#windows + 1] = w
          return w
        end },
    }
    local C = dofile(dir .. "/chat.lua")
    C.setArchivePath(archive)
    local requested, spoken, replies, answer = 0, 0, {}
    local opts = { dir = dir, noFocus = true, anchor = function() return { x = 300, y = 600, w = 200, h = 170 } end,
      opener = function(done) requested = requested + 1; replies[#replies + 1] = done end,
      onReply = function() spoken = spoken + 1 end,
      ask = function(_, done) answer = done end }
    C.open(opts)
    local first = C.openerTimer
    C.close()
    t.ok(first.stopped, "close stops the pending opener")
    first.fire()
    t.eq(requested, 0, "even an already queued timer cannot greet a closed panel")
    C.closeTimer.fire()
    C.open(opts)
    C.openerTimer.fire()
    t.eq(requested, 1, "an open panel can request its greeting")
    C.close(); C.closeTimer.fire()
    C.open(opts)
    replies[1]("old greeting")
    t.eq(spoken, 0, "an old greeting cannot speak into a reopened panel")
    t.eq(#(settings["claudeBuddy.chat"] or {}), 0, "an old greeting cannot restore history")
    C.openerTimer.fire()
    replies[2]("new greeting")
    t.eq(spoken, 1, "the new panel's greeting is delivered")
    C.send("explicit question")
    C.close(); C.closeTimer.fire()
    answer("explicit answer")
    t.eq(spoken, 2, "a user-submitted answer still arrives after close")
    t.eq(settings["claudeBuddy.chat"][3].content, "explicit answer", "explicit answers still persist")
    -- Forget cancels an undispatched greeting and invalidates one already in flight.
    settings["claudeBuddy.chat"] = {}
    local F = dofile(dir .. "/chat.lua")
    F.setArchivePath(archive)
    F.open(opts)
    local forgottenTimer = F.openerTimer
    F.forget()
    forgottenTimer.fire()
    t.ok(forgottenTimer.stopped, "Forget stops the pending opener")
    t.eq(requested, 2, "a forgotten timer cannot request old context")
    F.close(); F.closeTimer.fire()
    F.open(opts); F.openerTimer.fire()
    local forgottenReply = replies[#replies]
    F.forget()
    F.post("user", "fresh conversation")
    forgottenReply("forgotten greeting")
    t.eq(spoken, 2, "Forget drops an opener already in flight")
    t.eq(#settings["claudeBuddy.chat"], 1, "fresh conversation stays free of the old greeting")
    F.close(); F.closeTimer.fire()
    -- Native window closure must invalidate a greeting too.
    settings["claudeBuddy.chat"] = {}
    local N = dofile(dir .. "/chat.lua")
    N.setArchivePath(archive)
    N.open(opts)
    local nativeTimer = N.openerTimer
    windows[#windows].closed("closing")
    nativeTimer.fire()
    t.ok(nativeTimer.stopped, "native close stops its pending greeting")
    t.eq(requested, 3, "native close cannot dispatch a greeting")
  end)
  hs = realHS
  t.ok(ok, "chat opener spec ran" .. (ok and "" or (": " .. tostring(err))))
end
