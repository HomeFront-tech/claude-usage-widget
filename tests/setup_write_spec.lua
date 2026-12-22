-- Configuration failures use only in-memory files and a fake wizard; no real settings.
return function(t, dir)
  for _, failure in ipairs({ "serialize", "open", "write", "close", "rename",
      "write_throw", "close_throw", "rename_throw", "none" }) do
    local files, opens, renames, closes = {
      ["fixture/config.lua"] = "old settings", ["fixture/config.lua.tmp"] = "stale settings",
    }, 0, 0, 0
    local cb, shown, timers, voiceSaves = nil, {}, 0, 0
    local view = setmetatable({ evaluateJavaScript = function(self, s) shown[#shown + 1] = s; return self end },
      { __index = function() return function(self) return self end end })
    local fakeIO = { open = function(path, mode)
      if mode ~= "w" then
        t.eq(path, "fixture/setup.html", "the wizard reads only its page")
        return { read = function() return "/*__INIT__*/null" end, close = function() return true end }
      end
      opens = opens + 1
      t.eq(path, "fixture/config.lua.tmp", "writes go only to the sibling temporary file")
      if failure == "open" then return nil, "open failed" end
      files[path] = ""
      return {
        write = function(self, text)
          files[path] = failure == "write" and "partial" or text
          if failure == "write_throw" then error("write_throw failed") end
          if failure == "write" then return nil, "write failed" end
          return self
        end,
        close = function()
          closes = closes + 1
          if failure == "close_throw" then error("close_throw failed") end
          if failure == "close" then return nil, "close failed" end
          return true
        end,
      }
    end }
    local fakeOS = setmetatable({ rename = function(from, to)
      renames = renames + 1
      t.eq(from, "fixture/config.lua.tmp", "rename uses the complete temporary file")
      t.eq(to, "fixture/config.lua", "rename replaces the requested config")
      if failure == "rename_throw" then error("rename_throw failed") end
      if failure == "rename" then return nil, "rename failed" end
      files[to], files[from] = files[from], nil
      return true
    end, remove = function(path)
      t.eq(path, "fixture/config.lua.tmp", "cleanup removes only temporary settings")
      files[path] = nil
      return true
    end }, { __index = os })
    local fake = {
      settings = { get = function() end }, fs = { attributes = function() end },
      application = { runningApplications = function() return {} end },
      json = { encode = function(v) return v.text and string.format("%q", v.text) or "{}" end },
      screen = { mainScreen = function() return { frame = function() return { x = 0, y = 0, w = 1000, h = 1000 } end } end },
      focus = function() end, reload = function() error("must not reload") end,
      host = { uuid = function() return "spec" end },
      task = { new = function() return { start = function(self) return self end } end },
      timer = { doAfter = function() timers = timers + 1; return {} end },
      webview = { new = function() return view end, usercontent = { new = function()
        return { setCallback = function(self, fn) cb = fn; return self end }
      end } },
    }
    local env = setmetatable({ io = fakeIO, os = fakeOS, hs = fake,
      dofile = function(path)
        if path:match("/voice.lua$") then return { configure = function() end, settings = function() return {} end } end
        if path:match("/speech.lua$") then return { engines = function() return {} end } end
        if path:match("/theme.lua$") or path:match("/frame.lua$") then return { inline = function(html) return html end, style = function(wv) return wv end, restore = function() end, handle = function() return false end } end
        return {}
      end,
    }, { __index = _G })
    local W = assert(loadfile(dir .. "/setup.lua", "t", env))()
    W.initial = function() return {} end
    W.loadVoices = function() end
    W.voiceTrouble = function() end
    W.saveVoice = function() voiceSaves = voiceSaves + 1 end
    local cfg = {}
    if failure == "serialize" then
      cfg.extra = setmetatable({}, { __pairs = function() error("serialize failed") end })
    end
    W.open({ dir = "fixture", config = cfg, builtinMood = function() return "generic" end })
    cb({ body = { type = "save", config = {} } })
    if failure == "none" then
      t.ok(files["fixture/config.lua"]:find("return ", 1, true), "success replaces the old configuration")
      t.eq(files["fixture/config.lua.tmp"], nil, "success consumes the temporary file")
      t.eq(timers, 2, "success schedules close and reload")
      t.eq(voiceSaves, 1, "success saves voice settings")
    else
      t.eq(files["fixture/config.lua"], "old settings", failure .. " preserves the original bytes")
      t.eq(files["fixture/config.lua.tmp"], nil, failure .. " removes temporary settings")
      t.eq(timers, 0, failure .. " never closes or reloads")
      t.eq(voiceSaves, 0, failure .. " leaves voice settings alone")
      t.ok(shown[#shown]:find("window.onSaveFailed", 1, true), failure .. " reaches the wizard")
      t.ok(shown[#shown]:find(failure .. " failed", 1, true), "wizard includes the failure reason")
    end
    if failure == "serialize" then t.eq(opens, 0, "serialization completes before any file is opened") end
    if failure == "write" or failure == "write_throw" then
      t.eq(closes, 1, "a failed write still closes its file")
    end
    if failure ~= "none" and failure ~= "rename" and failure ~= "rename_throw" then
      t.eq(renames, 0, failure .. " never attempts replacement")
    end
  end
end
