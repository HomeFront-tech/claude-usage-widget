-- The Wardrobe window from Buddy's side: the menu item, what it's given, and keeping it current.
return function(t, dir)
  local sandbox = dofile(dir .. "/tests/buddy_sandbox.lua")
  local opened, updates = nil, {}
  local W = { open = function(o) opened = o end, update = function(s) updates[#updates + 1] = s end }
  local S = sandbox(dir, { wizard = 2, watch = true, halloween = false }, { stubs = { ["wardrobe.lua"] = W } })
  local ok, err = pcall(function()
    local skin
    for _, it in ipairs(S.rightClick()) do if it.title == "Skin" then skin = it end end
    t.eq(skin.menu[1].title, "Wardrobe…", "Wardrobe comes first in the Skin menu")
    skin.menu[1].fn()
    t.ok(opened and opened.dir == dir and opened.skins == S.M.skins, "it gets the folder and the skins")
    t.eq(opened.current, "classic", "what he's wearing")
    t.eq(opened.shuffle, false, "the shuffle, off")
    t.eq(opened.choices[#opened.choices], 24, "and its choices")
    local other
    for _, s in ipairs(S.M.skins.list()) do if s.id ~= "classic" then other = s.id break end end
    opened.onPick(other)
    t.eq(S.M.skins.current().id, other, "a pick is worn")
    t.eq(updates[#updates].current, other, "and the window hears")
    S.M.wearSkin("classic")
    t.eq(updates[#updates].current, "classic", "also when it's worn another way")
    opened.onShuffle(4)
    t.eq(S.settings["claudeBuddy.skinShuffleHours"], 4, "the shuffle is set")
    t.eq(updates[#updates].shuffle, 4, "and the window hears")
    S.M.setSkinShuffle(nil)
    t.eq(updates[#updates].shuffle, false, "off too, from the menu")
    opened.onSurprise()
    t.ok(S.M.skins.current().id ~= "classic", "Surprise me changes the skin")
  end)
  S.done()
  t.ok(ok, "wardrobe wiring spec ran" .. (ok and "" or (": " .. tostring(err))))
end
