-- buddy.lua's frame(), driven by hand for every skin, so the call sites into skins.lua stay
-- honest. buddy.lua loads in a sandbox: a stand-in hs with a canvas that's never shown,
-- timers that never fire, settings that are never written and no chat or events, so
-- nothing appears on screen and the running buddy is left alone. Also checks {name}
-- filling, word particles and the Skin menu.
return function(t, dir)
  local fixtures = t.tmpdir()
  t.writeJson(fixtures .. "/words.json", { id = "words", name = "Words", group = "memes",
    reactions = { love = { glyphs = { "SMASH" }, rate = 4 }, shaken = { glyphs = { "so tired" } } },
    lines = { click = { "Arr, {name}!", "Hi {name}!" } } })
  t.writeJson(fixtures .. "/dash.json", { id = "dash", name = "-", group = "memes" })

  local function sandbox(cfg)
    local S = { said = {}, writes = {}, costumes = {}, errors = {}, mods = {}, buttons = { left = true },
      sent = {}, voice = {}, notes = {}, history = {}, brainTurns = {}, remembered = {} }
    local clock = hs.timer.secondsSinceEpoch()
    local function timer(fn) return { fn = fn, stop = function() end, start = function(self) return self end } end
    local function stub(real) return setmetatable({ new = function() return timer() end }, { __index = real }) end
    local fake = setmetatable({
      timer = setmetatable({ doEvery = function(_, fn) return timer(fn) end, doAfter = function(_, fn) return timer(fn) end,
        secondsSinceEpoch = function() return clock end }, { __index = hs.timer }),
      settings = setmetatable({ get = function(k)
        -- never the running buddy's voice keys: its switches would start a real helper, and its
        -- helper's PID (claudeBuddy.voicePid) would have V.start kill the helper it's using
        if k ~= "claudeBuddy.skin" and k ~= "claudeBuddy.watchPausedUntil" and not k:find("^claudeBuddy%.voice") then
          return hs.settings.get(k)
        end
        return nil -- an explicit nil, like hs.settings.get: tonumber() with no value at all is an error
      end,
        set = function(k) S.writes[#S.writes + 1] = k end, clear = function() end }, { __index = hs.settings }),
      canvas = setmetatable({ new = function(fr)
        if fr.w ~= 200 or fr.h ~= 170 then return hs.canvas.new(fr) end -- skins.lua's emoji canvases
        S.canvas = hs.canvas.new(fr)
        return setmetatable({}, { __index = function(_, k)
          if k == "show" then return function(self) return self end end
          if k == "mouseCallback" then return function(self, fn) S.mouse = fn; return self end end
          local v = S.canvas[k]
          if type(v) ~= "function" then return v end
          return function(_, ...) return v(S.canvas, ...) end
        end })
      end }, { __index = hs.canvas }),
      application = setmetatable({ watcher = stub(hs.application.watcher) }, { __index = hs.application }),
      screen = setmetatable({ watcher = stub(hs.screen.watcher) }, { __index = hs.screen }),
      caffeinate = setmetatable({ watcher = stub(hs.caffeinate.watcher) }, { __index = hs.caffeinate }),
      eventtap = setmetatable({ checkKeyboardModifiers = function() return S.mods end,
        checkMouseButtons = function() return S.buttons end }, { __index = hs.eventtap }),
      mouse = setmetatable({ absolutePosition = function() -- S.mousePos for a drag, else the real one
        if not S.mousePos then return hs.mouse.absolutePosition() end
        return { x = S.mousePos.x, y = S.mousePos.y }
      end }, { __index = hs.mouse }),
      menubar = { new = function() return { setMenu = function(_, items) S.menu = items end, popupMenu = function() end } end },
      task = { new = function() error("sandbox: hs.task") end },
      image = setmetatable({ imageFromPath = function() return {
        size = function() return { w = 320, h = 240 } end,
        encodeAsURLString = function() return "data:image/jpeg;base64,cGhvdG8=" end,
      } end }, { __index = hs.image }),
    }, { __index = hs })
    local Brain = setmetatable({}, { __index = function(B, k)
      if k == "engine" then return function() return S.engine end end
      if k == "costume" then return function(n) S.costumes[#S.costumes + 1] = tostring(n) end end
      if k == "busy" or k == "private" then return function() return true end end
      if k == "configure" then return function() return B end end
      if k == "quip" then return function(ctx) S.quipCtx = ctx; return false end end
      if k == "chat" then return function(history, ctx, done)
        S.brainTurns[#S.brainTurns + 1] = history[#history] and history[#history].content
        S.brainCtx, S.brainDone = ctx, done
        return function() S.cancelled = (S.cancelled or 0) + 1 end
      end end
      if k == "command" then return function(text)
        S.notes[#S.notes + 1] = text
        return "notes reply"
      end end
      return function() return nil end
    end })
    local env
    local tasks = { poll = function() end, sweep = function() end, summary = function() end,
      list = function() return {} end, remember = function(id, task) S.remembered[id] = task end,
      answer = function() end, forMessage = function() end, takeProposal = function() end,
      forThread = function() end, find = function() end, thread = function() end } -- tasks.lua: no sessions
    tasks.configure = function() return tasks end
    local telegram = {
      start = function(_, onMessage) S.onTelegram = onMessage; return true end,
      running = function() return true end,
      command = function(text) local c = (text or ""):match("^%s*/(%a+)"); return c and c:lower() end,
      affection = function() return false end,
      send = function(text, done, opts)
        S.sent[#S.sent + 1] = { text = text, opts = opts }
        if done then done(true, { 100 + #S.sent }) end
      end,
      react = function(id, reaction) S.reactions = S.reactions or {}; S.reactions[id] = reaction end,
      voiceReply = function(text, thread) S.voice[#S.voice + 1] = { text = text, thread = thread } end,
      download = function(_, _, done) S.downloadDone = done end,
      typing = function() end,
    }
    local stubs = {
      ["tasks.lua"] = tasks,
      ["app.lua"] = { ENGINE = "org.hammerspoon.Hammerspoon", -- never the real app note
        selfId = function() return "org.hammerspoon.Hammerspoon" end, inApp = function() return false end,
        installed = function() return nil end, stepAside = function() return false end, offer = function() end },
      ["chat.lua"] = { said = function(s) S.said[#S.said + 1] = s end, isOpen = function() return false end,
        open = function(opts) S.chatOpts = opts end, close = function() end,
        post = function(role, content) S.history[#S.history + 1] = { role = role, content = content } end,
        history = function() return S.history end, forget = function() end },
      ["events.lua"] = { start = function() return {} end, test = function() end },
      ["job_line.lua"] = function() return "" end,
      ["brain.lua"] = Brain,
      ["telegram.lua"] = telegram,
    }
    -- the real watching, counting, learning, health and wizard modules; the ones that keep
    -- files keep them in a temp folder, not the running buddy's
    local data = t.tmpdir()
    local real = { ["screen_position.lua"] = true, ["privacy.lua"] = true, ["personality.lua"] = true, ["setup.lua"] = true, ["voice.lua"] = true, ["speech.lua"] = true, ["providers.lua"] = true, ["keys.lua"] = true, ["usage_poll.lua"] = true, ["selection.lua"] = true, ["tile.lua"] = true,
      ["cc_status.lua"] = function(K) K.DIR = data .. "/no-sessions" end, ["save.lua"] = true,
      ["facts.lua"] = function(K) return function() return K.new(data .. "/facts.json") end end,
      ["learn.lua"] = function(K) return function(_, moods) return K.new(data .. "/learn.json", moods) end end,
      ["health.lua"] = function(K) return function(_, opts) return K.new(data .. "/health", opts) end end,
      ["topics.lua"] = function(K) return function(_, opts) return K.new(data .. "/topics.json", opts) end end,
      ["chatter.lua"] = function(K) return function(o) -- remembered pairs in the temp folder
        local c = {}
        for k, v in pairs(o or {}) do c[k] = v end
        c.path = data .. "/workflows.json"
        return K.new(c)
      end end }
    env = setmetatable({ hs = fake,
      loadfile = function(p) if p:match("/config%.lua$") then return function() return cfg end end return loadfile(p) end,
      dofile = function(p)
        local name = p:match("([^/]+)$")
        if real[name] then
          local K = assert(loadfile(p, "t", env))()
          if real[name] == true then return K end
          return setmetatable({ new = real[name](K) }, { __index = K })
        end
        if name ~= "skins.lua" then return assert(stubs[name], "sandbox: dofile " .. p) end
        local K = assert(loadfile(p, "t", env))()
        return { new = function(opts) -- the fixture skins load last, as a user folder would
          local dirs = {}
          for i, d in ipairs(opts.dirs) do dirs[i] = d end
          dirs[#dirs + 1] = fixtures
          opts.dirs = dirs
          return K.new(opts)
        end }
      end }, { __index = _G })
    S.M = assert(loadfile(dir .. "/buddy.lua", "t", env))()
    S.M.start()
    function S.step(n)
      for _ = 1, n do
        clock = clock + 0.25
        local ok, err = pcall(S.M.frameTimer.fn)
        if not ok then S.errors[#S.errors + 1] = err end
      end
    end
    function S.last() return S.said[#S.said] end
    function S.done() if S.canvas then S.canvas:delete() end end
    return S
  end

  -- Recovery clamps the displayed frame but keeps the preferred monitor position.
  local screens = { { frame = function() return { x = 0, y = 0, w = 800, h = 600 } end } }
  local saved = { x = 1100, y = 100 }
  local card = { x = 700, y = 500, w = 88, h = 80 }
  local usage = { canvas = { topLeft = function() return card end, frame = function() return card end },
    bringToScreen = function(screen) t.eq(screen, screens[1], "card follows the requested screen") end }
  local R = dofile(dir .. "/tests/buddy_sandbox.lua")(dir, { halloween = false }, {
    settings = { ["claudeBuddy.topLeft"] = saved }, screens = screens, usage = usage })
  local fr = R.M.canvas:frame()
  t.eq(fr.x, 600, "Buddy beside an edge card is clamped horizontally")
  t.eq(fr.y, 430, "Buddy beside an edge card is clamped vertically")
  t.eq(R.settings["claudeBuddy.topLeft"], saved, "recovery keeps the preferred saved spot")
  screens[2] = { frame = function() return { x = 800, y = 0, w = 800, h = 600 } end }
  R.M.screenWatcher.fn(); R.M.placeTimer.fn()
  t.eq(R.M.canvas:frame().x, 1100, "reconnected screen restores the saved spot")
  R.M.bringToScreen(screens[1])
  t.eq(R.settings["claudeBuddy.topLeft"].x, 600, "explicit bring saves the new clamped spot")
  local bring = false
  for _, item in ipairs(R.M.menuItems()) do
    if item.title == "Bring Buddy and the card onto this screen" then bring = true end
  end
  t.ok(bring, "the recovery action is in Buddy's shared menu")
  R.done()

  -- Silent chatter still permits explicit answers, including forced lines.
  local Q = dofile(dir .. "/tests/buddy_sandbox.lua")(dir, { chatter = "silent", halloween = false })
  local before = #Q.said
  Q.M.say("Automatic warning", true)
  Q.M.say("Ambient line")
  t.eq(#Q.said, before, "silent blocks automatic lines even when forced")
  Q.M.say("Requested answer", "user")
  t.eq(Q.said[#Q.said], "Requested answer", "silent keeps user answers")
  Q.step(1)
  local layout = Q.M.bubbleLayout
  Q.step(2)
  t.eq(Q.M.bubbleLayout, layout, "unchanged bubble reuses styled text and measurement")
  Q.M.say("Another answer", "user"); Q.step(1)
  t.ok(Q.M.bubbleLayout ~= layout, "new text replaces the single cached bubble")
  Q.step(1, 30)
  t.eq(Q.M.bubbleLayout, nil, "expired bubble releases the layout")
  t.eq(#Q.errors, 0, "bubble cache frames run without errors")
  Q.done()

  -- Cached readings cannot warn or manufacture a reset transition.
  local stamp = hs.timer.secondsSinceEpoch()
  local reading = { fetched_at = stamp, limits = { { label = "Current session", pct = 96, resets_at = stamp + 3600 } } }
  local fresh = true
  local U = dofile(dir .. "/tests/buddy_sandbox.lua")(dir, { halloween = false }, { usage = {
    current = function() return reading end,
    usageFresh = function() return fresh end,
  } })
  t.eq(U.said[1], "We're almost out of Claude!", "fresh high usage warns")
  fresh = false
  U.idle = 10000 -- avoid unrelated ambient chatter during the long gap
  local warned = #U.said
  U.step(1, 1900); U.poll()
  t.eq(#U.said, warned, "stale high usage does not repeat a warning")
  fresh = true; reading.limits[1].pct = 1
  U.poll()
  t.eq(#U.said, warned, "fresh data after a stale gap does not trigger a false reset")
  t.eq(#U.errors, 0, "usage polling remains valid")
  U.done()

  -- no name, no brain: every skin in a few poses
  local A = sandbox({ lines = { jealous = { "Arr, {name}!" }, mail = { "Hi {name}!" } } })
  local ok, err = pcall(function()
    local K = A.M.skins
    for _, s in ipairs(K.list()) do
      K.wear(s.id)
      A.M.test("love", 8); A.step(2)
      A.M.test("idle", 8, "shaken"); A.step(2)
      A.M.test("sleep", 8, "dizzy"); A.step(1)
      A.M.test("tinker", 8); A.step(1)
      for _, a in ipairs({ "yawn", "doze", "carried", "landed", "powerup" }) do A.M.test("idle", 2, a); A.step(2) end
      A.M.voice.active, A.M.voice.live = true, true; A.step(2); A.M.voice.active, A.M.voice.live = false, false; A.step(3)
    end
    t.ok(#K.list() >= 3, "skins loaded in the sandbox")
    t.eq(#A.errors, 0, "frame() runs for every skin" .. (A.errors[1] and (": " .. tostring(A.errors[1])) or ""))

    -- word particles get a box as wide as the word
    K.wear("words")
    A.M.test("love", 8)
    local word, fits = 0, true
    for _ = 1, 8 do
      A.step(1)
      for _, el in ipairs(A.canvas:canvasElements()) do
        if el.type == "text" and el.text and el.text:getString() == "SMASH" then
          word = word + 1
          fits = fits and el.frame.w >= hs.drawing.getTextDrawingSize(el.text).w
        end
      end
    end
    t.ok(word > 0 and fits, "word particles are drawn whole")

    -- the live-voice halo: an image behind Buddy while a live chat is on, gone after it fades
    local function halos()
      local n = 0
      for _, el in ipairs(A.canvas:canvasElements()) do if el.type == "image" and el.imageScaling == "none" then n = n + 1 end end
      return n
    end
    K.wear("classic")
    A.step(1)
    local none = halos() -- images the skin itself draws
    A.step(1); t.eq(halos(), none, "no halo with no live voice chat")
    A.M.voice.active, A.M.voice.live = true, true
    A.step(1); t.eq(halos(), none + 1, "a live voice chat draws the halo")
    A.step(6); t.eq(halos(), none + 1, "the halo stays on for the whole chat")
    A.M.voice.active, A.M.voice.live = false, false
    A.step(4); t.eq(halos(), none, "the halo fades away when the chat ends")

    -- {name} with no name set
    A.M.test("jealous", 8); t.eq(A.last(), "Arr!", "no name: the comma before {name} goes too")
    A.M.test("mail", 8); t.eq(A.last(), "Hi!", "no name: Hi {name}! reads Hi!")

    -- the Skin menu
    K.wear(nil)
    A.mods = { ctrl = true }
    A.mouse(nil, "mouseDown")
    A.M.menuTimer.fn()
    local skin, before = nil, nil
    for i, it in ipairs(A.menu or {}) do
      if it.title == "Skin" then skin = it end
      if it.title == "Setup…" then before = A.menu[i - 1] and A.menu[i - 1].title end
    end
    t.ok(skin and before == "Skin", "Skin sits just before Setup…")
    local titles = {}
    for _, g in ipairs(skin and skin.menu or {}) do
      for _, x in ipairs(g.menu or {}) do titles[x.title] = x end
    end
    t.ok(titles["–"] and not titles["-"], "a skin called - isn't a separator")
    if titles.Words then titles.Words.fn() end
    t.eq(K.current().id .. "|" .. tostring(A.last()), "words|Arr!", "picking a skin says its first click line")
    t.ok(skin.menu[1].title == "Wardrobe…" and skin.menu[2].title == "Surprise me", "Wardrobe, then Surprise me")
    skin.menu[2].fn()
    t.ok(K.current().id ~= "words", "Surprise me picks another skin")
    A.step(1)
    t.eq(#A.errors, 0, "no frame errors after picking")
  end)
  A.done()
  t.ok(ok, "sandbox A: " .. tostring(err))

  -- a name and a brain
  local B = sandbox({ name = "Sam", ai = {}, lines = { jealous = { "Arr, {name}!" } } })
  ok, err = pcall(function()
    B.M.test("jealous", 8); t.eq(B.last(), "Arr, Sam!", "with a name, {name} fills in")
    B.M.skins.wear("words"); B.step(1); B.M.skins.wear(nil); B.step(1)
    t.eq(table.concat(B.costumes, ","), "nil,Words,nil", "the brain hears each costume change")
    local saved = false
    for _, k in ipairs(B.writes) do saved = saved or k == "claudeBuddy.skin" end
    t.ok(not saved, "wear never saves")
  end)
  B.done()
  t.ok(ok, "sandbox B: " .. tostring(err))

  -- config.lua lines also replace the click, joke, shake, dizzy, grumpy and fresh lines;
  -- an empty list keeps the built-in ones
  local L = sandbox({ name = "Sam", halloween = false,
    lines = { joke = { "Only joke" }, click = { "Only click, {name}!" }, shake = {}, snow = { "Only snow" } } })
  ok, err = pcall(function()
    L.M.joke(); t.eq(L.last(), "Only joke", "lines.joke replaces the jokes")
    L.M.test("snow", 8); t.eq(L.last(), "Only snow", "a mood's lines are still replaced")
    L.M.skins.wear("dash") -- no lines of its own, so a click says one of the click lines
    L.mods, L.buttons = {}, { left = true }
    L.mouse(nil, "mouseDown")
    L.buttons = { left = false }
    L.M.dragTimer.fn()
    t.eq(L.last(), "Only click, Sam!", "lines.click replaces the click lines")
  end)
  L.done()
  t.ok(ok, "lines sandbox: " .. tostring(err))

  -- " {name}" fills in the joke, shake, dizzy and grumpy lines too, not only click
  local N = sandbox({ name = "Sam", halloween = false, lines = { joke = { "Joke for {name}." },
    shake = { "Put me down, {name}!" }, dizzy = { "Dizzy, {name}." }, grumpy = { "Rude, {name}." } } })
  ok, err = pcall(function()
    N.M.joke(); t.eq(N.last(), "Joke for Sam.", "{name} fills in the joke lines")
    N.M.skins.wear("dash")
    local function shake() -- drag it left and right: four turns is a shake, then let go
      N.mods, N.buttons, N.mousePos = {}, { left = true }, { x = 500, y = 500 }
      N.mouse(nil, "mouseDown")
      for _, x in ipairs({ 600, 500, 600, 500, 600, 500 }) do N.mousePos = { x = x, y = 500 }; N.M.dragTimer.fn() end
      local shaken = N.last()
      N.buttons = { left = false }
      N.M.dragTimer.fn()
      return shaken, N.last()
    end
    local shaken, after = shake()
    t.eq(shaken, "Put me down, Sam!", "{name} fills in the shake lines")
    t.eq(after, "Dizzy, Sam.", "{name} fills in the dizzy lines")
    shake()
    local _, grumpy = shake()
    t.eq(grumpy, "Rude, Sam.", "{name} fills in the grumpy lines")
  end)
  N.mousePos = nil
  N.done()
  t.ok(ok, "name sandbox: " .. tostring(err))
  local O = sandbox({ halloween = false, lines = { joke = { "Put me down, {name}!" } } })
  ok, err = pcall(function()
    O.M.joke(); t.eq(O.last(), "Put me down!", "no name: {name} drops out of a joke cleanly")
  end)
  O.done()
  t.ok(ok, "no-name sandbox: " .. tostring(err))

  -- topical lines (config.lua topics, with a brain): fresh lines mix in with the canned ones
  local E = sandbox({ ai = {}, topics = { share = 1 }, lines = { coding = { "Canned coding line" } } })
  ok, err = pcall(function()
    t.ok(E.M.TOPICS ~= nil, "topics: the store is made with a brain and config.lua topics")
    E.M.test("coding", 8); t.eq(E.last(), "Canned coding line", "topics: canned lines until there are fresh ones")
    t.ok(E.M.TOPICS.apply({ topics = { "x" }, lines = { coding = { "Fresh coding line" } } }), "topics: apply keeps them")
    E.M.test("coding", 8); t.eq(E.last(), "Fresh coding line", "topics: fresh lines mix in")
  end)
  E.done()
  t.ok(ok, "topics sandbox: " .. tostring(err))
  local F = sandbox({ topics = true })
  t.eq(F.M.TOPICS, nil, "topics: no store without a brain")
  F.done()

  -- Telegram uses the same command handlers and chat queue as the desktop panel.
  local C = sandbox({ ai = {}, telegram = { voice_replies = "voice" } })
  ok, err = pcall(function()
    C.M.chat()
    C.chatOpts.ask({ { role = "user", content = "hello" } }, function() end)
    t.ok(C.brainCtx and C.brainCtx.status:find("Claude Code sessions:", 1, true),
      "desktop chat can build its watched status")
    C.brainDone("hello")
    C.brainTurns, C.history = {}, {}

    t.eq(C.M.tgCommandText("  /NOTES@BuddyBot   "), "/notes", "Telegram note command is canonical")
    t.eq(C.M.tgCommandText(" /WATCH@BuddyBot 30m rain  "), "/watch 30m rain", "Telegram watch command is canonical")
    C.onTelegram({ text = "  /NOTES@BuddyBot   ", message_id = 1 })
    t.eq(C.notes[#C.notes], "/notes", "shared note handler receives canonical command")
    C.onTelegram({ text = " /FORGET@BuddyBot 2 ", message_id = 2 })
    t.eq(C.notes[#C.notes], "/forget 2", "shared forget handler receives canonical command")
    for _, command in ipairs({ " /WATCH@BuddyBot 30m rain ", " /WATCHES@BuddyBot ", " /UNWATCH@BuddyBot 1 " }) do
      C.onTelegram({ text = command, message_id = 2 })
      t.ok(C.sent[#C.sent].text:find("Watches need", 1, true), "shared watch handler receives canonical command")
    end

    local photo = { photo = "file-id", caption = "first", message_id = 3 }
    C.onTelegram(photo)
    C.onTelegram({ text = "second", message_id = 4 })
    t.eq(#C.brainTurns, 0, "later text waits for photo download")
    C.downloadDone("/tmp/buddy-test-photo.img")
    t.eq(C.brainTurns[1], "first", "photo takes first chat turn")
    C.brainDone("first answer")
    t.eq(C.brainTurns[2], "second", "later text takes next chat turn")
    C.brainDone("second answer")
    C.onTelegram({ photo = "bad-file", message_id = 6 })
    C.onTelegram({ text = "after failure", message_id = 7 })
    C.downloadDone(nil, "Download failed")
    t.eq(C.sent[#C.sent].text, "Download failed", "photo failure is answered before later text")
    t.eq(C.brainTurns[3], "after failure", "photo failure releases later messages")
    C.brainDone("okay")
    C.onTelegram({ photo = "caption-file", caption = "/notes", message_id = 8 })
    C.downloadDone("/tmp/buddy-test-caption.img")
    t.eq(C.brainTurns[4], "/notes", "a command-like caption still belongs to the photo")
    t.eq(C.brainCtx.image, "cGhvdG8=", "the caption turn carries the photo bytes")
    C.brainDone("caption answer")

    C.M.tasks.tell("telegram", "task reply", "task-1", { incoming = { voice = true, message_id = 5, thread = 7 } })
    t.eq(C.remembered[100 + #C.sent], "task-1", "task reply keeps its message id")
    t.eq(C.voice[#C.voice].thread, 7, "voice note's task reply follows voice policy")
    local replies = 0
    C.chatOpts.ask({ { role = "user", content = "forget this later" } }, function() replies = replies + 1 end)
    local oldReply = C.brainDone
    C.M.forget()
    oldReply("old answer")
    t.eq(replies, 0, "Forget drops an outstanding desktop reply")
    C.onTelegram({ text = "new conversation", message_id = 9 })
    C.brainDone("fresh answer")
    t.eq(C.sent[#C.sent].text, "fresh answer", "Forget releases the phone chat queue")
  end)
  C.done()
  t.ok(ok, "sandbox C: " .. tostring(err))

  -- A sentence the microphone cut in two: the second piece stops the answer to the first,
  -- and one answer covers both.
  local G = sandbox({ ai = {} })
  ok, err = pcall(function()
    G.M.chat()
    local replies, dropped = {}, nil
    G.M.tasks.lib.takeProposal = function(since) dropped = dropped or since end
    local function reply(text) replies[#replies + 1] = text end
    G.chatOpts.ask({ { role = "user", content = "open the" } }, reply)
    local first = G.brainDone
    G.chatOpts.ask({ { role = "user", content = "open the" }, { role = "user", content = "IDE" } }, reply)
    t.eq(G.cancelled, 1, "more words stop the answer in flight")
    t.ok(dropped and dropped > hs.timer.secondsSinceEpoch() + 60, "and drop whatever it had lined up to ask")
    t.eq(G.brainCtx.more, true, "the new turn is told it adds to the first")
    first("an answer to half a sentence")
    t.eq(#replies, 0, "the stopped answer is never shown")
    G.brainDone("one answer")
    t.eq(replies[1], "one answer", "one answer covers both pieces")
    G.chatOpts.ask({ { role = "user", content = "thanks" } }, reply)
    t.eq(G.cancelled, 1, "an answer that finished is not stopped")
    t.eq(G.brainCtx.more, nil, "and the next message stands alone")
    G.brainDone("any time")
    t.eq(#replies, 2, "which gets its own answer")

    -- sessions that end together are one line in the chat, not one each
    G.history = {}
    G.M.tasks.relay({ id = "a", name = "One" }, { kind = "ended" })
    G.M.tasks.relay({ id = "b", name = "Two" }, { kind = "ended" })
    t.eq(#G.history, 0, "an ended session waits a moment for others")
    G.M.tasks.endedTimer.fn()
    t.eq(G.history[1].content, "🛠 2 sessions have ended: One, Two.", "sessions that end together are one line")
    G.M.tasks.relay({ id = "c", name = "Three" }, { kind = "ended" })
    G.M.tasks.endedTimer.fn()
    t.eq(G.history[2].content, "🛠 Three has ended.", "one by itself reads as before")

    -- small talk about sessions: one line, then quiet for a while
    local at = hs.timer.secondsSinceEpoch() + 1000
    t.eq(G.M.sessionQuiet(at), false, "the first line about a session is said")
    t.eq(G.M.sessionQuiet(at + 20), true, "another one 20 s later is not")
    t.eq(G.M.sessionQuiet(at + 46), false, "and after the quiet spell it is")
  end)
  G.done()
  t.ok(ok, "sandbox G: " .. tostring(err))

  local D = sandbox({ ai = {}, telegram = { voice_replies = "always" } })
  ok, err = pcall(function()
    D.M.tasks.tell("telegram", "update", "task-2")
    t.eq(D.voice[1].text, "update", "always speaks task updates")
    D.M.tasks.relay({ id = "task-2", name = "Task", origin = "telegram" }, { kind = "ended" })
    t.eq(D.voice[2].text, "🛠 Task has ended.", "always speaks relayed task updates")
    D.M.tasks.relay({ id = "task-2", name = "Task", origin = "telegram" },
      { kind = "link_ready", url = "https://claude.ai/code/test" })
    t.ok(D.sent[#D.sent].text:find("https://claude.ai/code/test", 1, true), "late phone link reaches owner")
    local tasks = D.M.tasks.lib
    local proposals = { { kind = "open", target = "https://example.com/first" },
      { kind = "open", target = "https://example.com/second" } }
    tasks.takeProposal = function() return table.remove(proposals, 1) end
    tasks.ask = function(p) tasks.pending = { p = p, id = "test-proposal" }; return p.target end
    D.M.tasks.afterBrain("chat", "open both", 0)
    t.eq(tasks.pending.p.target, "https://example.com/first", "first proposal is asked")
    D.M.tasks.nextProposal()
    t.eq(#proposals, 1, "second proposal waits for the first answer")
    tasks.pending = nil
    D.M.tasks.nextProposal()
    t.eq(tasks.pending.p.target, "https://example.com/second", "second proposal is asked next")
    local incoming = { message_id = 42 }
    D.M.tasks.afterBrain("telegram", "latest words", 1234, incoming)
    t.eq(D.M.proposalContext.channel, "telegram", "later brain turn replaces proposal channel")
    t.eq(D.M.proposalContext.said, "latest words", "later brain turn replaces proposal words")
    t.eq(D.M.proposalContext.since, 1234, "later brain turn replaces proposal cutoff")
    t.eq(D.M.proposalContext.incoming, incoming, "later brain turn replaces incoming context")
    tasks.pending = nil
    tasks.takeProposal = function(since)
      t.eq(since, 1234, "next pickup uses the latest cutoff")
      return { kind = "open", target = "https://example.com/latest" }
    end
    D.M.tasks.nextProposal()
    t.eq(D.sent[#D.sent].text, "https://example.com/latest", "later proposal goes to the current channel")
  end)
  D.done()
  t.ok(ok, "sandbox D: " .. tostring(err))

  local H = sandbox({ ai = {}, health = true, never_look = { "test.private" } })
  ok, err = pcall(function()
    H.M.chat()
    local function upvalue(fn, wanted, replacement)
      for i = 1, 60 do
        local name, value = debug.getupvalue(fn, i)
        if not name then break end
        if name == wanted then
          if replacement then debug.setupvalue(fn, i, replacement) end
          return value
        end
      end
    end
    upvalue(H.chatOpts.opener, "lastReal", { bid = "test.private", app = "Ordinary", title = "Work", id = 1 })
    local greeting
    H.chatOpts.opener(function(text) greeting = text end)
    t.eq(greeting, "Hey! What's up?", "Never look window gets a generic greeting")
    t.eq(H.quipCtx, nil, "Never look greeting never reaches the screen brain")
    local health, state = upvalue(H.chatOpts.ask, "Health"), upvalue(H.chatOpts.ask, "HC")
    local meals = 0
    health.ate = function() meals = meals + 1 end
    state.meal = { meal = "lunch", at = hs.timer.secondsSinceEpoch() }
    H.chatOpts.ask({ { role = "user", content = "not yet" } }, function() end)
    t.eq(meals, 0, "reply to meal question does not invent a meal")
    t.eq(state.meal, nil, "meal question clears independently")
    H.engine = "ollama"
    state.meal = { meal = "lunch", at = hs.timer.secondsSinceEpoch() }
    H.chatOpts.ask({ { role = "user", content = "yes" } }, function() end)
    t.eq(meals, 1, "Ollama affirmative reply logs the asked meal")
    state.meal = { meal = "lunch", at = hs.timer.secondsSinceEpoch() - 1900 }
    H.chatOpts.ask({ { role = "user", content = "yes" } }, function() end)
    t.eq(meals, 1, "expired question does not log a meal")
    H.engine = "claude"
    state.meal = { meal = "lunch", at = hs.timer.secondsSinceEpoch() }
    H.chatOpts.ask({ { role = "user", content = "yes" } }, function() end)
    t.eq(meals, 1, "Claude keeps its health tool as the meal writer")
    local facts = upvalue(H.M.pauseWatching, "FC")
    facts.store.cur, facts.store.lastT, facts.store.lastKey = { key = "test" }, 1, "test"
    H.M.pauseWatching(3600)
    t.eq(facts.store.lastT, nil, "pausing immediately resets the observation cursor")
  end)
  H.done()
  t.ok(ok, "sandbox health and privacy: " .. tostring(err))
end
