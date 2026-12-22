-- macOS's own glass behind a canvas (macOS 26 and later; app/glass.m says how).
--
--   Glass.load({ dir = DIR, inApp = true }, function() ... end)   builds the helper when its source
--     changed, loads it and calls back once it can be used
--   Glass.behind(canvas, radius)                                  true when the glass is there
-- Needs Claude Buddy.app: plain Hammerspoon only loads libraries signed by its own maker. Without
-- it, or without Apple's Command Line Tools to build it, the caller keeps its painted background.

local G = {}
G.FN = "claude_buddy_glass"

-- opts: dir, inApp; run and loadlib replace the task and the loader in the tests.
function G.load(opts, ready)
  if not opts.inApp then return end
  local run = opts.run or function(cmd, args, done)
    G.task = hs.task.new(cmd, function(code, _, err) G.task = nil; done(code, err) end, args) -- held while it runs
    return G.task and G.task:start()
  end
  local ok = run(opts.dir .. "/app/glass.sh", { "--if-stale" }, function(code, text)
    if code ~= 0 then
      if code ~= 3 then print("ClaudeUsage: the glass helper didn't build: " .. tostring(text):match("[^\n]*")) end
      return
    end
    local fn, why = (opts.loadlib or package.loadlib)(opts.dir .. "/app/glass.dylib", G.FN)
    if not fn then print("ClaudeUsage: the glass helper didn't load: " .. tostring(why)) return end
    G.fn = fn
    ready()
  end)
  if not ok then print("ClaudeUsage: the glass helper couldn't start") end
end

function G.behind(canvas, radius)
  if not (G.fn and canvas) then return false end
  local f = canvas:frame()
  return G.fn(f.x, f.y, f.w, f.h, radius) == 1
end

return G
