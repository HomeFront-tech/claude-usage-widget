-- "Start a voice call" (buddy.lua): only with voice_call = true in config.lua, one item per
-- folder like "New Claude Code session", and the script it opens passes "/voice call" as the
-- session's first prompt. No terminal is opened.
return function(t, dir)
  local sandbox = dofile(dir .. "/tests/buddy_sandbox.lua")
  local function item(S, title)
    for _, it in ipairs(S.M.menuItems()) do
      if it.title == title then return it end
    end
  end

  local S = sandbox(dir, { name = "Sam" })
  t.eq(item(S, "Start a voice call"), nil, "no voice call item unless config.lua turns it on")
  t.ok(item(S, "New Claude Code session") ~= nil, "the new-session item is still there")

  S = sandbox(dir, { name = "Sam", voice_call = true, projects = { "~/dev/garden", "/tmp/shop" } })
  local call, new = item(S, "Start a voice call"), item(S, "New Claude Code session")
  t.ok(call and type(call.menu) == "table", "voice_call = true adds Start a voice call")
  local names, newNames = {}, {}
  for i, it in ipairs(call and call.menu or {}) do names[i] = it.title end
  for i, it in ipairs(new and new.menu or {}) do newNames[i] = it.title end
  t.eq(table.concat(names, "|"), "Home folder|garden|shop", "one item per folder")
  t.eq(table.concat(names, "|"), table.concat(newNames, "|"), "the same folders as a new session")

  local script = S.M.sessionScript("/tmp/x.command", "/tmp/my shop", "/voice call")
  t.ok(script:find("cd '/tmp/my shop' || exit 1", 1, true), "goes to the folder")
  t.ok(script:find("exec claude '/voice call'\n", 1, true), "starts Claude Code with the call")
  t.ok(script:find("/.local/bin/claude\" '/voice call'\n", 1, true), "the fallback path starts the call too")
  local plain = S.M.sessionScript("/tmp/x.command", "/tmp")
  t.ok(plain:find("exec claude\n", 1, true) and not plain:find("voice", 1, true), "a plain session is unchanged")
end
