-- One-shot ownership transitions use only synthetic helper events and supplied time.
return function(t, dir)
  local V = dofile(dir .. "/voice.lua")
  local function has(actions, kind)
    for _, a in ipairs(actions) do if a[1] == kind then return a end end
  end
  for _, phase in ipairs({ "idle", "wake", "waiting", "capture", "carry" }) do
    for _, release in ipairs({ false, true }) do
      local turn = V.turns({ live = false })
      if phase ~= "idle" then
        turn:event({ ev = "start", utt = 1 }, 0)
        turn:event({ ev = "words", utt = 1, text = "okay Buddy" }, 0.1)
        if phase ~= "wake" then turn:event({ ev = "end", utt = 1, text = "okay Buddy" }, 0.2) end
      end
      if phase == "capture" or phase == "carry" then
        turn:event({ ev = "start", utt = 2 }, 1)
        turn:event({ ev = "words", utt = 2, text = "a question" }, 1.1)
        if phase == "carry" then turn:event({ ev = "end", utt = 2, text = "a question", split = true }, 1.2) end
      end
      local actions = turn:event({ ev = "busy", on = true }, 2)
      t.eq(has(actions, "nothing") ~= nil, phase ~= "idle", phase .. " clears an active one-shot preview")
      if phase == "idle" or phase == "waiting" or phase == "carry" then
        turn:event({ ev = "start", utt = 3 }, 2.1)
      end
      if release then turn:event({ ev = "busy", on = false }, 2.2) end
      local utt = (phase == "wake" and 1) or (phase == "capture" and 2) or 3
      actions = turn:event({ ev = "end", utt = utt, text = "okay Buddy, unrelated words" }, 3)
      t.eq(#actions, 0, phase .. " drops overlapping final words, including after busy clears")
      t.eq(#turn:tick(20), 0, phase .. " cannot submit old words on a timer")
      if not release then turn:event({ ev = "busy", on = false }, 20) end
      turn:event({ ev = "start", utt = 4 }, 21)
      t.eq(#turn:event({ ev = "end", utt = 4, text = "more words" }, 22), 0, "a fresh wake is required")
      turn:event({ ev = "start", utt = 5 }, 23)
      actions = turn:event({ ev = "end", utt = 5, text = "okay Buddy, a new question" }, 24)
      t.eq(has(actions, "send") and has(actions, "send").text, "a new question", "a fresh wake sends normally")
    end
  end

  local turn = V.turns({ live = false })
  turn:event({ ev = "busy", on = true }, 1)
  turn:event({ ev = "busy", on = false }, 2)
  turn:event({ ev = "start", utt = 1 }, 2.1)
  t.eq(#turn:event({ ev = "end", utt = 1, text = "okay Buddy, late audio" }, 3), 0,
    "one-shot uses the same busy-off overlap margin as live mode")
end
