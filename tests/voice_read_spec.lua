-- Read aloud in voice.lua (V.read): text you asked him to read is said whatever the voice
-- switches say, private details and all, ahead of everything else, and a stop ends it.
-- Uses the fake helper (tests/fakes/fake-ear: every speech plays for 0.2 s).
return function(t, dir)
  local key = "claudeBuddy.voice.spec-" .. hs.host.uuid() -- never the running buddy's switches
  local pidKey = "claudeBuddy.voicePid.spec-read"
  local V = dofile(dir .. "/voice.lua")
  V.settingsKey = key
  local Real = dofile(dir .. "/speech.lua")
  local root = t.tmpdir()
  local made, renders, log = {}, {}, {}
  local holdText, deferred = nil, nil
  local function audio()
    local path = root .. "/r-" .. hs.host.uuid() .. ".aiff"
    local file = assert(io.open(path, "w")); file:write("fake audio"); file:close()
    made[#made + 1] = path
    return path
  end
  local speech = {
    speakable = Real.speakable, readable = Real.readable, chunks = Real.chunks,
    cancel = function() end,
    render = function(text, _, done)
      renders[#renders + 1] = text
      if text == holdText then deferred = done; return { text = text } end
      done(audio())
    end,
  }
  local function cb(name)
    return {
      onStart = function() log[#log + 1] = "start " .. name end,
      onEnd = function(cut) log[#log + 1] = "end " .. name .. (cut and " cut" or "") end,
      onSkip = function(dropped) log[#log + 1] = (dropped and "drop " or "skip ") .. name end,
    }
  end
  local function has(entry)
    for _, e in ipairs(log) do if e == entry then return true end end
    return false
  end
  local fake = root .. "/fake-ear"
  os.execute("/bin/cp '" .. dir .. "/tests/fakes/fake-ear' '" .. fake .. "' && /bin/chmod 755 '" .. fake .. "'")
  local opts = { dir = dir, bin = fake, speech = speech, pidKey = pidKey,
    muted = function() return true end, onTrouble = function() end } -- quiet for an hour is on throughout
  local function cleanup()
    V.stop()
    hs.settings.set(pidKey, nil)
    hs.settings.set(key, nil)
    for _, path in ipairs(made) do os.remove(path) end
  end

  t.eq(V.decide("read", { busy = true, muted = true }), true, "a read is always said: you asked")
  t.eq(V.reading(), false, "not reading before anything is asked")
  local early, earlyWhy = V.read("Too soon.", cb("early"))
  t.eq(early, false, "before voice is set up a read is refused")
  t.ok(type(earlyWhy) == "string" and earlyWhy ~= "", "with the reason in words")

  local first
  local ok, err = pcall(function()
    hs.settings.set(key, { listen = false, answers = false, outLoud = 0, bubbles = false,
      voice = { engine = "system" } })
    V.start(opts)
    t.eq(V.active, false, "with every voice switch off the helper isn't running")
    local none, why = V.read("```\n```\n────", cb("none"))
    t.eq(none, false, "nothing to read is refused")
    t.ok(type(why) == "string" and why:match("no words"), "and says there are no words")
    t.eq(V.active, false, "and doesn't start the helper")
    first = V.read("  Email test@example.com or\n  call 555-555-0100.\n\n  - Then pay $20", cb("first"))
  end)
  if not ok then
    cleanup()
    t.ok(false, "read aloud setup: " .. tostring(err))
    return
  end
  t.eq(first, true, "a read is accepted with every switch off")
  t.eq(V.active, true, "and starts the helper for it")
  t.eq(V.reading(), true, "he counts as reading while it's on its way")

  local finished, stage, since = false, "first", hs.timer.secondsSinceEpoch()
  local suiteStarted = since
  local function move(nextStage)
    stage, since, log, renders = nextStage, hs.timer.secondsSinceEpoch(), {}, {}
  end
  return function()
    if finished then return true end
    local safe, why = pcall(function()
      local elapsed = hs.timer.secondsSinceEpoch() - since
      if hs.timer.secondsSinceEpoch() - suiteStarted > 9 then error("suite timed out at " .. stage) end
      if elapsed > 4 then error("stage timed out: " .. stage .. " (" .. table.concat(log, ", ") .. ")") end
      if stage == "first" and has("end first") then
        t.eq(table.concat(renders, " "), "Email test@example.com or call 555-555-0100. Then pay $20.",
          "what you picked is read as it stands, private details included, wrapped lines joined")
        t.ok(has("start first"), "it was played")
        t.eq(V.reading(), false, "and he's done reading when it ends")
        -- an answer is being made when you ask for a read: the read goes instead
        local saved = hs.settings.get(key)
        saved.answers = true
        hs.settings.set(key, saved)
        opts.muted = function() return false end
        move("cuts in")
        holdText = "A long answer."
        V.speak("A long answer.", "answer", cb("answer"))
        V.speak("A line waiting.", "answer", cb("waiting"))
        t.eq(table.concat(renders, ", "), "A long answer.", "an answer is being made")
        t.eq(V.read("Read me now.", cb("second")), true, "a read is accepted over it")
        t.ok(has("end answer cut"), "what he was saying is cut off")
        t.ok(has("drop waiting"), "and what waited is dropped")
        local finish = deferred
        deferred, holdText = nil, nil
        if finish then finish(audio()) end -- the answer's audio arrives late: never played
      elseif stage == "cuts in" and has("end second") then
        t.eq(has("start answer"), false, "the answer it replaced is never heard")
        t.eq(renders[#renders], "Read me now.", "the read was made")
        t.eq(V.reading(), false, "done again")
        -- a second press (or a click on him) stops a read
        move("stop")
        holdText = "Stop me."
        t.eq(V.read("Stop me.", cb("third")), true, "another read")
        t.eq(V.reading(), true, "reading")
        V.stopSpeech()
        t.eq(V.reading(), false, "a stop ends it")
        t.ok(has("end third cut"), "and the caller hears it was cut")
        local finish = deferred
        deferred, holdText = nil, nil
        if finish then finish(audio()) end
        -- a very long pick is cut at a sentence end
        V.readMax = 40
        move("long")
        V.read("One two three four. Five six seven eight. Nine ten eleven twelve.", cb("long"))
      elseif stage == "long" and has("end long") then
        t.eq(table.concat(renders, " "), "One two three four.", "a pick over the limit is cut at a sentence end")
        finished = true
        cleanup()
      end
    end)
    if not safe then
      t.ok(false, "read aloud: " .. tostring(why))
      finished = true
      cleanup()
    end
    return finished
  end
end
