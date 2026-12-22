-- A job that finishes while you're at the Mac opens the chat without taking the keyboard.
return function(t, dir)
  local sandbox = dofile(dir .. "/tests/buddy_sandbox.lua")
  local opened = {}
  local chat = { said = function() end, isOpen = function() return false end, close = function() end,
    post = function() end, forget = function() end, voice = function() end, keepDraft = function() end,
    sendVoice = function() return false end, open = function(o) opened[#opened + 1] = o end }
  local agent = { dir = function() return t.tmpdir() end }
  local brain = setmetatable({}, { __index = function(B, k)
    if k == "configure" then return function() return B end end
    if k == "agent" then return function() return agent end end
    if k == "busy" or k == "private" then return function() return true end end
    return function() return nil end
  end })
  local auto = { toPhone = function() return false end, saveRuns = function() end,
    loadRuns = function() return { j = { finishedAt = 1, delivered = false, ok = true, result = "done", name = "Job" } } end,
    pending = function() return { "j" } end, load = function() return {} end,
    sitDown = function() return false end, expired = function() return {} end, due = function() return {} end }
  auto.configure = function() return auto end
  local S = sandbox(dir, { wizard = 2, watch = true, halloween = false, ai = { engine = "ollama" } },
    { stubs = { ["chat.lua"] = chat, ["brain.lua"] = brain, ["automations.lua"] = auto } })
  local ok, err = pcall(function()
    S.poll()
    t.eq(#opened, 1, "the finished job opens the chat")
    t.eq(opened[1] and opened[1].noFocus, true, "without taking the keyboard")
  end)
  S.done()
  t.ok(ok, "job focus spec ran" .. (ok and "" or (": " .. tostring(err))))

  -- What's New: on its own after an update it leaves the keyboard alone; opened from the menu it doesn't
  local focused, shownN = 0, 0
  local view = setmetatable({}, { __index = function(_, k)
    if k == "show" then return function(self) shownN = shownN + 1; return self end end
    if k == "bringToFront" then return function(self) focused = focused + 1; return self end end
    return function(self) return self end
  end })
  local store = {}
  local fake = setmetatable({ focus = function() focused = focused + 1 end,
    settings = { get = function(k) return store[k] end, set = function(k, v) store[k] = v end },
    timer = { doAfter = function() return { stop = function() end } end, doEvery = function() return { stop = function() end } end },
    webview = { usercontent = { new = function() return { setCallback = function(self) return self end } end },
      new = function() return view end } }, { __index = hs })
  local W = assert(loadfile(dir .. "/whatsnew.lua", "t", setmetatable({ hs = fake }, { __index = _G })))()
  W.init(dir)
  W.say = function() end
  W.markFrom("0.0.1")
  t.eq(W.showPending(), true, "What's New opens after an update")
  t.eq(shownN .. " " .. focused, "1 0", "without taking the keyboard")
  W.wv = nil
  W.markFrom("0.0.1")
  W.open()
  t.ok(focused > 0, "asked for from the menu, it takes it")
end
