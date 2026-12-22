-- The Wardrobe window with a fake webview and fake skins: what goes into the page, which
-- page messages reach the callbacks, and that skin files are never decoded in Lua.
return function(t, dir)
  local user = t.tmpdir()
  local function write(name, text)
    local f = assert(io.open(user .. "/" .. name, "w"))
    f:write(text)
    f:close()
  end
  write("classic.json", '{ broken </script><script>alert(1)</script>')

  local worn = "classic"
  local skins = {
    list = function() return { { id = "classic", name = "Classic", group = "classic" },
                               { id = "mint", name = "Mint </script>", group = "classic" },
                               { id = "gone", name = "Gone", group = "outfits" } } end,
    groups = function() return { { group = "classic", label = "Classic" }, { group = "outfits", label = "Outfits" } } end,
    current = function() return { id = worn } end,
  }

  local W = dofile(dir .. "/wardrobe.lua")
  local realNew, realUC, realFocus, realScreen, realDecode =
    hs.webview.new, hs.webview.usercontent.new, hs.focus, hs.screen.mainScreen, hs.json.decode
  local html, base, callback, scripts, made, deleted, decoded = nil, nil, nil, {}, 0, 0, 0
  local picks, surprises, shuffles = {}, 0, {}
  local ok, err = pcall(function()
    hs.webview.new = function()
      made = made + 1
      return setmetatable({}, { __index = function(_, k)
        if k == "html" then return function(self, h, b) html, base = h, b; return self end end
        if k == "evaluateJavaScript" then return function(self, js) scripts[#scripts + 1] = js; return self end end
        if k == "delete" then return function() deleted = deleted + 1 end end
        return function(self) return self end
      end })
    end
    hs.webview.usercontent.new = function() return { setCallback = function(self, fn) callback = fn; return self end } end
    hs.focus = function() end
    hs.screen.mainScreen = function() return { frame = function() return { x = 0, y = 0, w = 1200, h = 900 } end } end
    hs.json.decode = function(...) decoded = decoded + 1; return realDecode(...) end

    local opts = { dir = dir, userDir = user, skins = skins, current = "classic", shuffle = false,
      choices = { 1, 4, 24 },
      onPick = function(id) picks[#picks + 1] = id; worn = id end,
      onSurprise = function() surprises = surprises + 1; worn = "mint" end,
      onShuffle = function(h) shuffles[#shuffles + 1] = h end }
    W.open(opts)
    t.eq(decoded, 0, "no skin file is decoded in Lua")
    t.ok(W.wv, "the window is kept on the module")
    t.ok(base and base:match("^https://"), "the page has an origin for localStorage")
    t.ok(not html:find("__INIT__", 1, true) and not html:find("__BUDDY_DRAW__", 1, true)
      and not html:find("__THEME__", 1, true) and not html:find("__SKINS__", 1, true), "every placeholder is filled")
    local _, classics = html:gsub('data%-skin="classic"', "")
    t.eq(classics, 2, "your own file and the repo's both go in, for the page to choose")
    t.ok(html:find('data-skin="classic">{ broken \\u003c/script>', 1, true), "a file can't end its script element")
    t.ok(not html:find("</script><script>alert", 1, true), "raw markup never reaches the page")
    t.ok(not html:find('data-skin="gone"', 1, true), "a skin with no file is left out")
    t.ok(not html:find("Mint </script>", 1, true), "names are escaped too")
    local init = realDecode(html:match("const I = (.-) || { skins"))
    t.eq(init.current, "classic", "the worn skin is passed")
    t.eq(init.shuffle, 0, "shuffle off is 0")
    t.eq(#init.choices, 3, "shuffle choices are passed")
    t.eq(#init.groups, 2, "groups come from the skins instance")

    local function send(body) callback({ body = body }) end
    send({ type = "pick", id = "mint" })
    t.eq(picks[1], "mint", "pick calls back")
    t.ok(scripts[#scripts]:find('"current":"mint"', 1, true), "the page hears what is worn")
    send({ type = "pick", id = "nope" })
    send({ type = "pick", id = {} })
    send({ type = "pick" })
    send("junk")
    callback({})
    t.eq(#picks, 1, "unknown or malformed picks are ignored")
    send({ type = "surprise" })
    t.eq(surprises, 1, "surprise calls back")
    send({ type = "shuffle", hours = 4 })
    send({ type = "shuffle", hours = 0 })
    send({ type = "shuffle", hours = 7 })
    send({ type = "shuffle", hours = "x" })
    t.eq(#shuffles, 2, "only the offered hours get through")
    t.eq(shuffles[1], 4, "hours are passed on")
    t.eq(shuffles[2], false, "off is false")

    local before = #scripts
    W.update({ shuffle = 24 })
    t.ok(#scripts == before + 1 and scripts[#scripts]:find('"shuffle":24', 1, true), "update reaches the page")
    send({ type = "ready" })
    t.ok(scripts[#scripts]:find('"current":"mint"', 1, true), "a late page is told the latest state")

    W.open(opts)
    t.eq(made, 1, "opening again reuses the window")

    opts.onPick = function() error("boom") end
    local realPrint, said = print, nil
    print = function(s) said = s end
    local fine = pcall(send, { type = "pick", id = "classic" })
    print = realPrint
    t.ok(fine and said and said:find("onPick", 1, true), "a failing callback is logged, not thrown")

    W.close()
    t.eq(deleted, 1, "close deletes the window")
    t.ok(not W.wv, "and forgets it")
    W.close()
    W.update({ current = "mint" })
    t.eq(deleted, 1, "closing twice and updating after are harmless")
  end)
  hs.webview.new, hs.webview.usercontent.new, hs.focus, hs.screen.mainScreen, hs.json.decode =
    realNew, realUC, realFocus, realScreen, realDecode
  t.ok(ok, "wardrobe spec ran" .. (ok and "" or (": " .. tostring(err))))
end
