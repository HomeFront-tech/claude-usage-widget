-- Claude Code voice calls (voice_call.lua): finding a live call in ps output, naming its
-- session from ~/.claude/sessions in a temp home, and the card's line. No process is run.
return function(t, dir)
  local VC = dofile(dir .. "/voice_call.lua")
  local CLAUDE = "/Users/someone/.local/share/claude/versions/9.9.9/claude.app/Contents/MacOS/claude"

  -- finding the helper
  local ps = table.concat({
    "  101     1 /sbin/launchd",
    "  200   150 claude --remote-control",
    "  201   200 " .. CLAUDE .. " --voice-call-helper",
    "  300   299 /usr/bin/pgrep -f --voice-call-helper",
    "  301   299 grep --voice-call-helper",
    "  302   299 /opt/tools/notclaude --voice-call-helper",
    "  303   299 claude --voice-call-helper-other",
    "  304   299 claude why is --voice-call-helper running?",
    "  305   299 " .. CLAUDE .. " --resume abc --voice-call-helper",
  }, "\n")
  local calls = VC.parse(ps)
  t.eq(#calls, 1, "one call: only claude itself with the flag first counts, not a prompt that mentions it")
  t.eq(calls[1] and calls[1].pid, 201, "the helper's pid")
  t.eq(calls[1] and calls[1].ppid, 200, "and its session's pid")
  t.eq(#VC.parse(""), 0, "nothing running: no call")
  t.eq(#VC.parse(nil), 0, "no ps output: no call")
  t.eq(#VC.parse("  9  1 claude --voice-call-helper"), 1, "a bare claude on the PATH counts too")
  t.eq(#VC.parse("  9  1 /Users/someone/.local/share/claude/versions/2.1.300 --voice-call-helper"), 1,
    "an older build named by its version counts too")

  -- naming the session
  local home = t.tmpdir()
  t.writeJson(home .. "/.claude/sessions/200.json", { pid = 200, name = "Fix the login page", cwd = "/tmp/app" })
  t.eq(VC.label({ ppid = 200 }, home), "Fix the login page", "the session's name")
  t.writeJson(home .. "/.claude/sessions/400.json", { pid = 400, name = "  ", cwd = "/tmp/projects/garden/" })
  t.eq(VC.label({ ppid = 400 }, home), "garden", "no name: its folder")
  t.writeJson(home .. "/.claude/sessions/500.json", { pid = 500, name = string.rep("é", 40) })
  local long = VC.label({ ppid = 500 }, home)
  t.eq(utf8.len(long or ""), VC.MAX_LABEL, "a long name is cut to fit")
  t.ok(long and long:sub(-3) == "…", "with an ellipsis, on a whole character")
  t.eq(VC.label({ ppid = 600 }, home), nil, "no session file: no name")
  local f = io.open(home .. "/.claude/sessions/700.json", "w"); f:write("{not json"); f:close()
  t.eq(VC.label({ ppid = 700 }, home), nil, "a damaged session file: no name")

  -- the card's line
  t.eq(VC.text(ps, home), "● On a voice call · Fix the login page", "one call, with its session")
  t.eq(VC.text("  9  777 claude --voice-call-helper", home), "● On a voice call", "a session it can't name")
  t.eq(VC.text("1 200 claude --voice-call-helper\n2 400 claude --voice-call-helper", home),
    "● On 2 voice calls", "two at once")
  t.eq(VC.text("1 1 /sbin/launchd", home), nil, "no call: no line")
end
