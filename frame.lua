-- A Buddy window without the system's title bar: the page's own colours run to the top edge,
-- with the three window buttons drawn on them.
--
-- hs.webview can't hide a title bar (its title goes, the bar stays), so these windows have no
-- frame at all. The page draws the buttons and reports what was pressed; this moves, resizes,
-- shrinks and closes the window. Used by chart, whatsnew, wardrobe and setup.
--   html = Frame.inline(html, "handler", { resize = true })   fills <!--__FRAME__-->
--   Frame.style(webview)                                      before it is shown
--   Frame.handle(state, body, { close = fn, min = {w, h} })   true when the message was ours
-- state is any table that keeps the window as state.wv.

local F = {}

F.RADIUS = 20

local PAGE = [[
<style>
  html { background: none !important; }
  /* A body's own background fills the whole window, square corners too, so it is painted by a
     layer inside instead, and everything is cut to the round shape. */
  html { overflow: hidden; background: none; }
  body { height: 100%; overflow: hidden; background: none !important; clip-path: inset(0 round %RADIUS%px); }
  body::before { content: ""; position: fixed; inset: 0; z-index: -1; background: var(--page); }
  .wf-dots { position: fixed; left: 18px; top: 19px; display: flex; gap: 8px; z-index: 100; }
  .wf-dots button { width: 13px; height: 13px; padding: 0; border: 0; border-radius: 50%; position: relative; cursor: default;
    box-shadow: inset 0 0 0 .5px rgba(0, 0, 0, .28); }
  .wf-dots button::before { content: ""; position: absolute; inset: -5px -4px; }
  .wf-dots .c { background: #ff5f57; } .wf-dots .m { background: #febc2e; } .wf-dots .z { background: #28c840; }
  .wf-dots svg { position: absolute; inset: 0; width: 13px; height: 13px; opacity: 0; stroke: rgba(0, 0, 0, .62); stroke-width: 1.4; stroke-linecap: round; fill: none; }
  .wf-dots:hover svg, .wf-dots button:focus-visible svg { opacity: 1; }
  .wf-away .wf-dots:not(:hover) button { background: rgba(255, 240, 228, .22); }
  .wf-rz { position: fixed; z-index: 98; }
  .wf-rz.n, .wf-rz.s { left: 14px; right: 14px; height: 5px; cursor: ns-resize; } .wf-rz.n { top: 0; } .wf-rz.s { bottom: 0; }
  .wf-rz.e, .wf-rz.w { top: 14px; bottom: 14px; width: 5px; cursor: ew-resize; } .wf-rz.e { right: 0; } .wf-rz.w { left: 0; }
  .wf-rz.ne, .wf-rz.nw, .wf-rz.se, .wf-rz.sw { width: 14px; height: 14px; }
  .wf-rz.ne { top: 0; right: 0; cursor: nesw-resize; } .wf-rz.sw { bottom: 0; left: 0; cursor: nesw-resize; }
  .wf-rz.nw { top: 0; left: 0; cursor: nwse-resize; } .wf-rz.se { bottom: 0; right: 0; cursor: nwse-resize; }
</style>
<div class="wf-dots" role="group" aria-label="Window">
  <button class="c" data-win="close" aria-label="Close"><svg viewBox="0 0 13 13"><path d="M4.3 4.3l4.4 4.4M8.7 4.3L4.3 8.7"/></svg></button>
  <button class="m" data-win="min" aria-label="Minimise"><svg viewBox="0 0 13 13"><path d="M3.6 6.5h5.8"/></svg></button>
  %ZOOM%
</div>
%EDGES%
<script>
(() => {
  const send = (act, edge) => { try { window.webkit.messageHandlers["%HANDLER%"].postMessage({ type: "window", act, edge }); } catch (e) {} };
  document.querySelector(".wf-dots").addEventListener("click", (e) => { const b = e.target.closest("[data-win]"); if (b) send(b.dataset.win); });
  // The top strip moves the window, except where there is something to press.
  const grab = (e) => e.button === 0 && e.clientY < 56 && !e.target.closest("button, input, select, textarea, a, canvas, .wf-rz");
  document.addEventListener("mousedown", (e) => {
    const edge = e.target.closest(".wf-rz");
    if (edge && e.button === 0) { e.preventDefault(); return send("resize", edge.dataset.edge); }
    if (grab(e)) { e.preventDefault(); if (document.activeElement) document.activeElement.blur(); send("drag"); }
  });
  if ("%HASZOOM%") document.addEventListener("dblclick", (e) => { if (grab(e)) send("zoom"); });
  document.addEventListener("keydown", (e) => { if (e.metaKey && e.key === "w") { e.preventDefault(); send("close"); } if (e.metaKey && e.key === "m") { e.preventDefault(); send("min"); } });
  const away = (on) => document.documentElement.classList.toggle("wf-away", on);
  window.addEventListener("blur", () => away(true));
  window.addEventListener("focus", () => away(false));
})();
</script>
]]

-- opts.resize: edges to pull and the green button
function F.inline(html, handler, opts)
  local resize = opts and opts.resize
  local edges = {}
  if resize then
    for _, e in ipairs({ "n", "s", "e", "w", "ne", "nw", "se", "sw" }) do
      edges[#edges + 1] = ('<div class="wf-rz %s" data-edge="%s"></div>'):format(e, e)
    end
  end
  local fill = { RADIUS = tostring(F.RADIUS), HANDLER = handler, HASZOOM = resize and "1" or "", EDGES = table.concat(edges),
    ZOOM = resize and '<button class="z" data-win="zoom" aria-label="Zoom"><svg viewBox="0 0 13 13"><path d="M6.5 3.6v5.8M3.6 6.5h5.8"/></svg></button>' or "" }
  local block = PAGE:gsub("%%(%u+)%%", fill)
  return (html:gsub("<!%-%-__FRAME__%-%->", function() return block end))
end

-- Closable, resizable and miniaturizable draw nothing here; they let macOS act on the window.
function F.style(wv, opts)
  local style = { "borderless", "closable", "miniaturizable" }
  if opts and opts.resize then style[#style + 1] = "resizable" end
  return wv:windowStyle(style):transparent(true):shadow(true):allowTextEntry(true)
end

-- The frame after an edge or corner (n, s, e, w, ne, ...) moved by dx, dy: the opposite side
-- stays put and it never gets smaller than min.
function F.resized(f, edge, dx, dy, min)
  local left, top, right, bottom = f.x, f.y, f.x + f.w, f.y + f.h
  if edge:find("e") then right = math.max(right + dx, left + min.w) end
  if edge:find("w") then left = math.min(left + dx, right - min.w) end
  if edge:find("s") then bottom = math.max(bottom + dy, top + min.h) end
  if edge:find("n") then top = math.min(top + dy, bottom - min.h) end
  return { x = left, y = top, w = right - left, h = bottom - top }
end

local function stop(state)
  if state.frameTimer then state.frameTimer:stop(); state.frameTimer = nil end
end

-- Follows the mouse until the button is let go (needs no Accessibility permission).
local function follow(state, move)
  stop(state)
  local wv = state.wv
  local m0, f0 = hs.mouse.absolutePosition(), wv:frame()
  state.frameTimer = hs.timer.doEvery(1 / 60, function()
    if state.wv ~= wv or not hs.eventtap.checkMouseButtons().left then return stop(state) end
    local m = hs.mouse.absolutePosition()
    move(wv, f0, m.x - m0.x, m.y - m0.y)
  end)
end

local function screenOf(f)
  local x, y = f.x + f.w / 2, f.y + f.h / 2
  for _, s in ipairs(hs.screen.allScreens()) do
    local r = s:frame()
    if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return r end
  end
  return hs.screen.mainScreen():frame()
end

function F.handle(state, body, opts)
  if type(body) ~= "table" or body.type ~= "window" then return false end
  local wv, act = state.wv, body.act
  if not wv then return true end
  if act == "close" then
    stop(state)
    opts.close()
  elseif act == "min" then
    local w = wv:hswindow()
    if w then state.minimized = true; w:minimize() end
  elseif act == "drag" then
    follow(state, function(v, f, dx, dy)
      if dx ~= 0 or dy ~= 0 then state.unzoomed = nil end
      v:topLeft({ x = f.x + dx, y = f.y + dy })
    end)
  elseif act == "resize" and opts.min and type(body.edge) == "string" and body.edge:match("^[nsew][ew]?$") then
    state.unzoomed = nil
    follow(state, function(v, f, dx, dy) v:frame(F.resized(f, body.edge, dx, dy, opts.min)) end)
  elseif act == "zoom" and opts.min then
    stop(state)
    local f = wv:frame()
    if state.unzoomed then
      wv:frame(state.unzoomed); state.unzoomed = nil
    else
      state.unzoomed = { x = f.x, y = f.y, w = f.w, h = f.h }
      local s = screenOf(f)
      wv:frame({ x = s.x + 12, y = s.y + 12, w = s.w - 24, h = s.h - 24 })
    end
  end
  return true
end

-- A window sent to the Dock comes back before it is brought forward.
function F.restore(state)
  if not state.minimized then return end
  state.minimized = nil
  local w = state.wv and state.wv:hswindow()
  if w and w:isMinimized() then w:unminimize() end
end

return F
