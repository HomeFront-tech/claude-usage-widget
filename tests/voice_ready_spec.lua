-- voice.lua against a helper that is all fake: one that never says "ready", and how echoes
-- of a long answer's later pieces are told from you.
return function(t, dir)
  local clock, tasks, timers = 100, {}, {}
  local function timer(fn) return { fn = fn, stop = function(self) self.stopped = true end } end
  local fake = setmetatable({
    settings = (function()
      local s = {}
      return { get = function(k) return s[k] end, set = function(k, v) s[k] = v end }
    end)(),
    timer = { secondsSinceEpoch = function() return clock end,
      doAfter = function(_, fn) local x = timer(fn); timers[#timers + 1] = x; return x end,
      doEvery = function(_, fn) return timer(fn) end },
    execute = function() return "" end,
    task = { new = function(_, onExit, onOut)
      local task = { running = true, out = onOut, input = {} }
      function task:start() return true end
      function task:pid() return 40000 + #tasks end
      function task:isRunning() return self.running end
      function task:terminate() self.running = false end
      function task:setInput(s) self.input[#self.input + 1] = s end
      function task:closeInput() end
      tasks[#tasks + 1] = task
      return task
    end },
  }, { __index = hs })
  local env = setmetatable({ hs = fake }, { __index = _G })
  local pieces
  local speech = { speakable = function(s) return s end, cancel = function() end,
    chunks = function(s) return pieces or { s } end,
    render = function(_, _, done) done(t.tmpdir() .. "/none") end }
  local function fresh(troubles)
    local V = assert(loadfile(dir .. "/voice.lua", "t", env))()
    V.settingsKey = "spec"
    fake.settings.set("spec", { answers = true, outLoud = 100, bubbles = true, listen = true })
    V.start({ dir = dir, bin = "fake", speech = speech, pidKey = "specPid",
      onTrouble = function(m) troubles[#troubles + 1] = m end })
    return V
  end
  local function say(line) tasks[#tasks].out(nil, line .. "\n", "") end

  -- never ready
  local troubles, shown = {}, {}
  local V = fresh(troubles)
  local function cb(name)
    return { onSkip = function(dropped) shown[name] = dropped end }
  end
  V.speak("Hello there.", "answer", cb("first"))
  V.speak("And another.", "answer", cb("second"))
  V.checkStuck()
  t.eq(shown.first, nil, "a helper still starting is given a moment")
  clock = clock + 25
  V.checkStuck()
  t.eq(shown.first, false, "then what waits shows without a sound")
  t.ok(shown.second ~= nil and #V.waiting == 0, "and nothing is left in line")
  V.speak("While it's late.", "answer", cb("late"))
  t.eq(shown.late, false, "a new line shows at once")
  t.eq(#tasks, 1, "the helper isn't restarted yet")
  clock = clock + 200
  V.checkStuck()
  t.eq(tasks[1].running, false, "a helper never ready is stopped")
  t.ok(V.restartTimer, "and started again")
  if V.restartTimer then V.restartTimer.fn() end
  t.eq(#tasks, 2, "once")
  clock = clock + 200
  V.checkStuck()
  t.eq(tasks[#tasks].running, false, "the second is stopped too")
  t.ok(not V.restartTimer and not V.active, "and it gives up")
  t.eq(#troubles, 1, "saying why once")
  V.checkStuck()
  t.eq(#troubles, 1, "only once")

  V = fresh({})
  clock = clock + 25
  V.speak("Slow start.", "answer", cb("slow"))
  V.checkStuck(); clock = clock + 25; V.checkStuck()
  say('{"ev":"ready"}')
  V.speak("Now it works.", "answer", cb("works"))
  t.ok(V.pending == nil and V.currentId ~= nil and shown.works == nil, "a late ready puts the voice back")
  V.stop()

  -- a long answer in two pieces
  V = fresh({})
  local interrupts = 0
  V.interrupt = function() interrupts = interrupts + 1 end
  say('{"ev":"ready"}')
  local one = "Alpha bravo charlie delta echo foxtrot golf hotel india juliett kilo lima mike november oscar "
    .. "papa quebec romeo sierra tango uniform victor whiskey xray yankee zulu meadow river."
  local two = "Open the window and tap yes."
  pieces = { one, two }
  V.speak(one .. " " .. two, "answer", {})
  V.turn.live, V.live = true, true
  local first = V.currentId
  say('{"ev":"speaking","id":' .. first .. ',"secs":10}')
  clock = clock + 9.5
  say('{"ev":"start","utt":1}')
  clock = clock + 0.5
  say('{"ev":"spoken","id":' .. first .. ',"cut":false}')
  say('{"ev":"speaking","id":' .. V.currentId .. ',"secs":10}')
  clock = clock + 1
  say('{"ev":"words","utt":1,"text":"meadow river"}')
  t.eq(interrupts, 0, "the tail of the piece before is his own voice")
  say('{"ev":"end","utt":1,"split":true,"text":"meadow river"}')
  say('{"ev":"start","utt":2}')
  say('{"ev":"words","utt":2,"text":"open the"}')
  t.eq(interrupts, 0, "so are the first words of the piece playing")
  say('{"ev":"end","utt":2,"split":true,"text":"open the window"}')
  say('{"ev":"start","utt":3}')
  say('{"ev":"words","utt":3,"text":"hang on a second"}')
  t.eq(interrupts, 1, "your words still cut him off")
  V.stop()
end
