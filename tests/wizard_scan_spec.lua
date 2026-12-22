-- The wizard opens at once: apps are looked up in another process and sent to the page.
return function(t, dir)
  local tmp = t.tmpdir()
  local html, callback, scanTask, js = nil, nil, nil, {}
  local view = setmetatable({}, { __index = function(_, k)
    if k == "html" then return function(self, h) html = h; return self end end
    if k == "evaluateJavaScript" then return function(self, s) js[#js + 1] = s; return self end end
    return function(self) return self end
  end })
  local fake = setmetatable({
    settings = { get = function(k) if k == "claudeBuddy.appSeconds" then return { ["b.two"] = 600 } end end },
    application = { runningApplications = function() error("looked at apps on the main thread") end,
      infoForBundlePath = function() error("read a bundle on the main thread") end },
    image = { iconForFile = function() error("drew an icon on the main thread") end },
    webview = { new = function() return view end, usercontent = { new = function()
      return { setCallback = function(self, fn) callback = fn; return self end }
    end } },
    focus = function() end, reload = function() end,
    timer = { doAfter = function(_, fn) return { fn = fn } end },
    task = { new = function(path, done, a, b)
      local args = type(a) == "table" and a or b
      local task = { path = path, done = done, args = args, start = function(self) return self end,
        isRunning = function() return false end, terminate = function() end }
      scanTask = task
      return task
    end },
  }, { __index = hs })
  local env = setmetatable({ hs = fake, dofile = function(path)
    if path:match("/voice.lua$") then return { configure = function() end, settings = function() return {} end, set = function() end } end
    if path:match("/speech.lua$") then return { engines = function() return {} end } end
    return dofile(path)
  end }, { __index = _G })
  local W = assert(loadfile(dir .. "/setup.lua", "t", env))()
  W.loadVoices = function() end
  W.voiceTrouble = function() end
  local cfg = { apps = { ["a.one"] = "music" }, never_look = { "c.three" }, name = "<!-- <script>" }
  local realDir = dir
  t.writeJson(tmp .. "/unused.json", {})
  os.execute("/bin/cp '" .. realDir .. "/setup.html' '" .. realDir .. "/theme.lua' '" .. realDir .. "/theme.css' '" .. realDir .. "/frame.lua' '" .. tmp .. "/'")
  local ok, err = pcall(W.open, { dir = tmp, config = cfg, builtinMood = function() return "generic" end })
  t.ok(ok, "the wizard opens without scanning on the main thread" .. (ok and "" or (": " .. tostring(err))))
  if not ok then return end
  t.ok(html and not html:find("<!-- <script>", 1, true), "its page data has no raw <")
  t.ok(scanTask and scanTask.path == "/usr/bin/osascript", "the scan is a task of its own")
  if not scanTask then return end
  local out = scanTask.args[#scanTask.args]
  local f = assert(io.open(out, "w"))
  f:write("a.one\tOne\t0\t\nb.two\tTwo\t1\tdata:image/png;base64,AA==")
  f:close()
  scanTask.done(0, "", "")
  local sent = js[#js] and js[#js]:match("^window%.setApps%((.*)%)$")
  local apps = sent and hs.json.decode(sent)
  t.ok(apps and #apps == 2 and apps[1].id == "b.two", "the apps reach the page, most used first")
  t.eq(apps and apps[1].minutes, 10, "with their minutes")
  t.eq(apps and apps[2].mood, "music", "and your own pick")
  t.eq(hs.fs.attributes(out), nil, "the scan's file is removed")
  -- saved before the list arrived: nothing of yours is lost
  W.save(tmp, cfg, { apps = {} })
  local c = dofile(tmp .. "/config.lua")
  t.eq(c.apps and c.apps["a.one"], "music", "saving without the list keeps your picks")
  t.eq(c.never_look and c.never_look[1], "c.three", "and what he never looks at")
end
