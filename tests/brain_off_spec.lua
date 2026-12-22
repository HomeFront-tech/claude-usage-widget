-- "Plain rules" turns the brain off without losing the ai table (private folders, words,
-- sources, dictation), and picking a brain again brings them all back.
return function(t, dir)
  local S = dofile(dir .. "/setup.lua")
  local tmp = t.tmpdir()
  local function saved() return dofile(tmp .. "/config.lua") end
  local cfg = { ai = { engine = "claude", model = "opus", private_paths = { "~/Private" }, private = { "secretword" },
    sources = { mail = {} }, dictation = false, peek_every = 90 } }
  t.eq(S.initial(cfg).brain, "opus", "a config without the mark is as before")
  local function kept(ai, how)
    t.ok(ai and ai.private_paths and ai.private_paths[1] == "~/Private" and ai.private[1] == "secretword"
      and ai.sources.mail and ai.dictation == false and ai.peek_every == 90, how .. ": the privacy settings stay")
  end
  S.setBrain(tmp, cfg, false)
  local off = saved()
  kept(off.ai, "plain rules from the menu")
  t.eq(off.ai and off.ai.off, true, "and the brain is marked off")
  t.eq(S.initial(off).brain, false, "the wizard shows plain rules")
  S.setBrain(tmp, off, "sonnet")
  local on = saved()
  kept(on.ai, "brain back on")
  t.eq(on.ai.off, nil, "the mark is gone")
  t.eq(on.ai.model, "sonnet", "with the model picked")
  S.save(tmp, cfg, { brain = false, autoReactions = true })
  local w = saved()
  kept(w.ai, "plain rules from the wizard")
  t.eq(w.ai and w.ai.off, true, "the wizard marks it off")
  t.eq(w.auto_reactions, nil, "no Auto without a brain")
  S.save(tmp, w, { brain = false })
  kept(saved().ai, "saving the wizard again")
  S.save(tmp, saved(), { brain = "opus", autoReactions = true })
  kept(saved().ai, "back on from the wizard")
  t.eq(saved().ai.off, nil, "the wizard clears the mark")
  t.eq(saved().auto_reactions, true, "and Auto works again")
  t.eq(S.setBrain(tmp, {}, false).ai, nil, "no ai settings: plain rules still leaves none")

  local sandbox = dofile(dir .. "/tests/buddy_sandbox.lua")
  for _, case in ipairs({ { true, false }, { nil, true } }) do
    local B = sandbox(dir, { wizard = 2, watch = true, halloween = false, ai = { engine = "ollama", off = case[1] } })
    t.eq(B.M.hasBrain(), case[2], case[1] and "Buddy starts without a brain when it's off" or "and with one otherwise")
    B.done()
  end
end
