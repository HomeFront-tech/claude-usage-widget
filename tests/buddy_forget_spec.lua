-- Forget separates asynchronous producers from the next conversation. All media, speech
-- and brain operations here are callbacks only; no helper, network or microphone runs.
return function(t, dir)
  local downloads, paths, transcripts, spoken, quips, posted = {}, {}, {}, {}, {}, {}
  local stopCount, typingCount, sent = 0, 0, 0
  local chatOpts, onMessage, M
  local inbox = {}
  local function noop() end
  local function module(values)
    return setmetatable(values, { __index = function(self, key)
      if key == "configure" then return function() return self end end
      return noop
    end })
  end
  local voice = module({ settings = function() return { listen = false, answers = false, outLoud = 0 } end,
    speak = function(text, kind, cb) spoken[#spoken + 1] = { text = text, cb = cb } end,
    stopSpeech = function() stopCount = stopCount + 1 end })
  local brain = module({ engine = function() return "ollama" end,
    busy = function() return false end, private = function() return false end,
    quip = function(_, done) quips[#quips + 1] = done; return true end,
    chat = function(history, _, done) posted[#posted + 1] = history[#history].content; done("New reply") end })
  local history = {}
  local chat = module({ said = function(text) posted[#posted + 1] = text end,
    post = function(role, text) history[#history + 1] = { role = role, content = text } end,
    history = function() return history end, forget = function() history = {} end,
    open = function(opts) chatOpts = opts end })
  local telegram = module({ start = function(_, fn) onMessage = fn; return true end,
    running = function() return true end,
    download = function(_, path, done) downloads[#downloads + 1] = done; paths[#paths + 1] = path end,
    send = function(_, done) sent = sent + 1; if done then done(true, { sent }) end end,
    typing = function() typingCount = typingCount + 1 end })
  local dictate = module({ file = function(_, done) transcripts[#transcripts + 1] = done end })
  local notices = { new = function() return {
    poll = function() local out = inbox; inbox = {}; return out end, wipe = noop,
  } end }
  local S = dofile(dir .. "/tests/buddy_sandbox.lua")(dir,
    { ai = {}, tasks = false, telegram = {}, notices = true, halloween = false, watch = true, auto_reactions = true },
    { stubs = { ["voice.lua"] = voice, ["brain.lua"] = brain, ["chat.lua"] = chat,
      ["telegram.lua"] = telegram, ["dictate.lua"] = dictate, ["notices.lua"] = notices } })
  M = S.M
  local function forget() M.forget(); posted = {} end
  local function message(media) media.message_id = 1; onMessage(media) end

  local oldWatchingNotice = M.toldTimer.fn
  M.say("Old queued words", "user")
  local oldSpeech = spoken[#spoken].cb
  M.titles.old = "Old title"
  M.workflowAskedAt.old = 1000
  forget()
  t.eq(next(M.titles), nil, "Forget clears retained workflow titles")
  t.eq(next(M.workflowAskedAt), nil, "Forget clears workflow request cooldowns")
  t.ok(stopCount > 0, "Forget cancels speech already waiting or playing")
  local waiting = #spoken
  oldWatchingNotice()
  t.eq(#spoken, waiting, "a delayed introduction cannot cross Forget")
  M.say("Fresh queued words", "user")
  oldSpeech.onTurn(); oldSpeech.onStart(8); oldSpeech.onSkip(false); oldSpeech.onEnd()
  t.eq(#posted, 0, "all old speech callbacks stay silent")
  spoken[#spoken].cb.onTurn()
  t.eq(posted[1], "Fresh queued words", "new speech still displays normally")

  M.tasks.endedSoon("Old task")
  local oldEnded = M.tasks.endedTimer.fn
  forget()
  M.tasks.endedSoon("Fresh task")
  oldEnded()
  t.eq(#history, 0, "an old task summary cannot restore chat history")
  M.tasks.endedTimer.fn()
  t.eq(history[1].content, "🛠 Fresh task has ended.", "an old timer cannot clear a fresh summary")

  M.joke(); local oldQuip = quips[#quips]
  forget(); local before = #spoken
  oldQuip("Old joke")
  t.eq(#spoken, before, "a quip in flight cannot return after Forget")
  M.joke(); quips[#quips]("Fresh joke")
  t.eq(spoken[#spoken].text, "Fresh joke", "a new quip still works")
  M.chat(); local greeted = 0
  chatOpts.opener(function() greeted = greeted + 1 end)
  local oldGreeting = quips[#quips]
  forget(); oldGreeting("Old greeting")
  t.eq(greeted, 0, "a greeting in flight cannot return after Forget")

  message({ photo = "old-photo", caption = "Old caption" })
  local oldPhoto, oldPath = downloads[#downloads], paths[#paths]
  message({ text = "Old held words" })
  forget()
  t.eq(M.tgMediaPending, 0, "Forget releases the old media generation")
  t.eq(#M.tgHeld, 0, "Forget discards held messages")
  message({ photo = "new-photo", caption = "New caption" })
  local newPhoto = downloads[#downloads]
  t.ok(paths[#paths] ~= oldPath, "new photos have independent temporary cleanup paths")
  message({ text = "Fresh held words" })
  local beforeSent = sent
  oldPhoto(t.tmpdir() .. "/old-photo.img")
  t.eq(M.tgMediaPending, 1, "an old photo cannot decrement a new pending operation")
  t.eq(#M.tgHeld, 1, "an old photo cannot release the new generation's queue")
  t.eq(sent, beforeSent, "an old photo produces no response")
  newPhoto(nil, "Synthetic download failure")
  t.eq(M.tgMediaPending, 0, "new media settles its own counter")
  t.eq(#M.tgHeld, 0, "new media releases the queue")
  t.eq(posted[#posted], "Fresh held words", "fresh held text gets its normal brain turn")

  message({ voice = "old-voice-download" })
  local oldVoice = downloads[#downloads]
  forget(); local count = #transcripts
  oldVoice(t.tmpdir() .. "/old-voice.oga")
  t.eq(#transcripts, count, "old voice download never starts transcription")
  message({ voice = "old-transcription" })
  downloads[#downloads](t.tmpdir() .. "/transcription.oga")
  local oldTranscript = transcripts[#transcripts]
  forget()
  message({ voice = "new-transcription" })
  downloads[#downloads](t.tmpdir() .. "/fresh.oga")
  beforeSent, count = sent, typingCount
  oldTranscript("Old transcript")
  t.eq(sent, beforeSent, "old transcript never sends or starts a brain request")
  t.eq(typingCount, count, "old transcript never clears the new operation's typing state")
  transcripts[#transcripts]("Fresh transcript")
  t.eq(posted[#posted], "Fresh transcript", "new transcription still enters the conversation")

  M.say("Hold the bubble", "user"); spoken[#spoken].cb.onTurn()
  inbox = { { text = "Old notice", bubble = "Old notice bubble" } }
  S.M.noticeTimer.fn() -- recorded, but held behind the current bubble
  forget(); before = #spoken
  S.M.noticeTimer.fn()
  t.eq(#spoken, before, "Forget empties the notices display queue")
  inbox = { { text = "Fresh notice", bubble = "Fresh notice bubble" } }
  S.M.noticeTimer.fn()
  t.eq(spoken[#spoken].text, "Fresh notice bubble", "new notices still display")
  S.done()
end
