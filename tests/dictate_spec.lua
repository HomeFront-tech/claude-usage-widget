-- Recording deadlines use fake processes and timers; no microphone or transcription runs.
return function(t, dir)
  local realHS, realRemove = hs, os.remove
  local clock, tasks, timers, removed = 1000, {}, {}, {}
  local ok, err = pcall(function()
    hs = {
      processInfo = { bundleID = "test.engine" },
      fs = { attributes = function() return {} end, temporaryDirectory = function() return "/tmp/" end },
      timer = { secondsSinceEpoch = function() return clock end, doAfter = function(delay, fn)
        local timer = { delay = delay, fire = fn, stop = function(self) self.stopped = true end }
        timers[#timers + 1] = timer
        return timer
      end },
      task = { new = function(_, done, args)
        local task = { done = done, file = args[#args], start = function() return true end,
          interrupt = function(self) self.interrupted = true end,
          terminate = function(self) self.terminated = true end }
        tasks[#tasks + 1] = task
        return task
      end },
    }
    os.remove = function(path) removed[#removed + 1] = path; return true end
    local D = dofile(dir .. "/dictate.lua").configure({ model = "/tmp/fake-model.bin" })
    local failures, why, submitted = 0, nil, 0
    t.ok(D.start(function(e) failures, why = failures + 1, e end), "recording starts")
    t.eq(timers[1].delay, 120, "a lost keyup is capped at two minutes")
    clock = clock + 120
    timers[1].fire()
    t.ok(tasks[1].terminated, "deadline terminates the recorder")
    t.eq(D.recording(), false, "deadline releases recording ownership")
    t.eq(failures, 1, "deadline recovers the UI once")
    t.eq(why, "Didn't catch that. Try again?", "normal retry recovery")
    t.ok(#removed > 0, "deadline discards its temporary recording")
    timers[1].fire()
    t.eq(failures, 1, "a stale deadline does nothing")
    t.ok(D.start(function() failures = failures + 1 end), "another hold can start")
    tasks[1].done(1, "", "old process exited")
    t.eq(D.recording(), true, "old process completion cannot stop the new recording")
    t.eq(failures, 1, "discarded completion cannot report a second failure")
    t.eq(#tasks, 2, "discarded audio never starts transcription")
    D.stop(function() submitted = submitted + 1 end)
    t.ok(tasks[2].interrupted, "release requests a normal stop")
    -- A recorder that never acknowledges stop must still be discarded, not submitted.
    timers[2].fire()
    tasks[2].done(0, "", "")
    t.eq(submitted, 0, "deadline never submits partial audio")
    t.eq(#tasks, 2, "no transcriber after the deadline")
    D.start()
    D.cancel()
    t.ok(timers[3].stopped, "close cancels the recording deadline")
    tasks[3].done(1, "", "cancelled")
    t.eq(D.recording(), false, "cancelled completion stays cancelled")
    D.start()
    t.ok(tasks[3].file ~= tasks[4].file, "back-to-back holds have separate cleanup paths")
    D.stop(function() submitted = submitted + 1 end)
    tasks[4].done(0, "", "") -- a quick tap has no audio to transcribe
    t.ok(timers[4].stopped, "normal completion cancels the deadline")
    t.eq(submitted, 1, "ordinary completion still settles the stop callback")
  end)
  hs, os.remove = realHS, realRemove
  t.ok(ok, "dictation deadline spec ran" .. (ok and "" or (": " .. tostring(err))))
end
