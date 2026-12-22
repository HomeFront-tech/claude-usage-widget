-- Buddy's Christmas corner: dates, skits and the little snowy world.
-- Same public interface as halloween.lua; C.join() lets buddy.lua hold both seasons as one.
-- Skit files live in skits/christmas/ or the user's matching Application Support folder.

local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
-- The skit engine loads the first time the theme needs it, so an off theme loads nothing.
local K = setmetatable({}, { __index = function(proxy, key)
  local engine = dofile(dir .. "/skits.lua")
  setmetatable(proxy, { __index = engine })
  return engine[key]
end })
local C = {}

local MONTH, START_DAY, END_DAY = 12, 1, 26
local TOGGLE_KEY, DRESSED_KEY = "claudeBuddy.christmas", "claudeBuddy.christmasDressed"
local COSTUME = "santa"
local GAPS = { chatty = { 75, 150 }, normal = { 180, 300 }, quiet = { 600, 900 } }
local IDLE_LIMIT, EVENING_HOUR, RECENT_LIMIT, CHAIN_WINDOW = 60, 17, 6, 180
local LINE_CHANCE, BIG_DAY_GAP_SCALE, DAY_LINE_CHANCE = 0.5, 0.5, 0.6
local LOOK_REFRESH = 0.3
local EMIT_SIZE, EMIT_VY, EMIT_SPREAD, EMIT_LIFE = 13, -26, 50, 1.4
local CALM = { idle = true, browsing = true, generic = true, reading = true, mail = true,
  watching = true, chat = true, chatting = true, curious = true, music = true }
local PROPS = { "laptop", "popcorn", "controller", "mug", "envelope", "wrench", "shovel", "phone" }
local GROUPS = { { "pole", "North Pole" }, { "snow", "Snow" }, { "cosy", "Cosy" } }

-- the world, in canvas points (the canvas is 200 x 170)
local WIDTH, HEIGHT = 200, 170
local TREE_X, GIFTS_X, STOCKING_X, STOCKING_Y = 0, 30, 176, 17
local SNOW_FPS, SNOW_PERIOD = 3, 96
local TWINKLE, LIGHTS_H = 0.8, 34
local SWAG, SWAG_TOP, SWAG_DROP = 200 / 3, 3, 11
local DRIFT_H, DRIFT_STEP, SETTLE_SECONDS, DRIFT_LEVELS = 20, 4, 1200, 3
local WIRE, CAP = "#1f4a32", "#6b6f7a"
local BULBS = { { "#ff5a52", "#a63a3a" }, { "#ffd257", "#a8853a" }, { "#62d67a", "#357a47" },
  { "#5cb8ff", "#35688f" }, { "#ff8fc4", "#99577a" } }
local FLAKE, FLAKE_EDGE, DRIFT, DRIFT_LIP, DRIFT_SHADE = "#ffffff", "#6f8fb466", "#f4f8ff", "#ffffff", "#c4d4ea"

local SEASON = "It's the holiday season and you're enjoying the lights and snow. Now and then, slip in a light wintry pun; keep it friendly for people who don't celebrate."
local NOTES = {
  [24] = "It's December 24th and there's a happy sense of waiting. Now and then, mention the wrapping, the snacks or the early night, without assuming everyone celebrates.",
  [25] = "It's December 25th. Be warm and cosy; wish them a lovely day without assuming they celebrate, and gently approve of them resting.",
  [26] = "It's December 26th, the sleepy day after. Now and then, mention leftovers, naps or cardboard boxes.",
}

local LINES = {
  idle = { "Cosy corner, fully operational.", "Snow's free. I checked.", "The lights took all morning. Worth it.",
    "I'm not shaking presents. Much.", "Tangled lights: the true winter sport.", "My tree is small but very proud.",
    "Sweater weather. I am the sweater.", "Somebody said cocoa. It was me.", "Quiet snow is the best snow.",
    "Whatever you celebrate, snacks help." },
  sleepy = { "Long nights were made for naps.", "Wake me when the cocoa's ready.", "The snow says hush. I agree.",
    "Hibernating. Back shortly.", "Dreaming of a warm blanket.", "Even the fairy lights are yawning.",
    "One more biscuit, then bed.", "My hat is now a sleep mask.", "Snooze level: snowdrift.", "Night night. Don't eat the decor." },
  morning = { "Frosty morning! Socks first.", "Morning. It's still dark out. Rude.", "Fresh snow, fresh start.",
    "Coffee, then wonder.", "I counted the flakes. Lost count.", "Good morning, warm human.",
    "Up before the sun. So was everyone.", "Mittens on. Keyboard maybe later.", "The robin says hi.",
    "Another day, another cosy layer." },
  click = { "Ho ho... oh, it's you.", "Careful, I'm freshly frosted.", "No peeking at your present.",
    "You jingled?", "My hat has a bobble and feelings.", "Is that a mince pie for me?",
    "Boop received. Wrapping it up.", "I'm on the nice list. Probably.", "Warm hands, please.",
    "Yes, the tree is real pixel." },
  joke = { "What do snowmen eat for breakfast? Frosted flakes.",
    "I tried wrapping a present. Now I am the present.",
    "The snowman and I had a chat. He had a meltdown.",
    "Why was the tree bad at knitting? It kept dropping needles.",
    "I asked for a quiet night. The wrapping paper said no.",
    "My lights and I have issues. We're working through the knots.",
    "What's a penguin's favourite salad? Iceberg lettuce.",
    "The gingerbread man ran off. Smart cookie.",
    "I'd tell a sledding joke, but it goes downhill fast.",
    "Why are mittens so loyal? They stick together." },
}
local DAY_LINES = {
  [24] = { "It's the 24th. Act natural.", "Last-minute wrapping? I saw nothing.", "Tape check: do you still have some?",
    "Tonight's forecast: rustling.", "The stocking is ready. Are you?", "Finish up. Cosy evening awaits.",
    "I left snacks out. Then ate them.", "Almost time. No pressure, tree." },
  [25] = { "Happy holidays, {you}!", "Have a lovely day, whatever you do.", "You're working? Extra cocoa for you.",
    "Today's plan: snacks, then more.", "Batteries not included. Naps are.", "I got you one (1) pixel hug.",
    "The paper pile is now sentient.", "Warm wishes from a small corner." },
  [26] = { "Leftovers: the sequel.", "Boxing day. The boxes are winning.", "I'm 80% biscuit today.",
    "Pyjamas are valid office wear.", "Which day is it? Snack day.", "The tree looks tired. Same.",
    "Gentle mode engaged.", "Recycling bin, meet your destiny." },
}

function C.active(d, cfg, saved)
  if type(cfg) == "table" and type(cfg.christmas) == "boolean" then return cfg.christmas end
  local season = d.month == MONTH and d.day >= START_DAY and d.day <= END_DAY
  if season and type(saved) == "table" and saved.year == d.year and type(saved.on) == "boolean" then
    return saved.on
  end
  return season
end

local function rounded(v) return math.floor(v + 0.5) end

-- A fixed scatter, so the snow looks the same every run and never touches the theme's random().
local function scatter(i, salt) return ((i * 7919 + salt * 104729) % 9973) / 9973 end

local function picture(w, h, els)
  local c = hs.canvas.new({ x = 0, y = 0, w = w, h = h })
  c:replaceElements(els)
  local img = c:imageFromCanvas()
  c:delete()
  return img
end

local function rect(els, x, y, w, h, fill)
  els[#els + 1] = { type = "rectangle", action = "fill", fillColor = fill, frame = { x = x, y = y, w = w, h = h } }
end

local function oval(els, x, y, w, h, fill)
  els[#els + 1] = { type = "oval", action = "fill", fillColor = fill, frame = { x = x, y = y, w = w, h = h } }
end

local function wireY(x) return SWAG_TOP + SWAG_DROP * math.sin(math.pi * (x % SWAG) / SWAG) end

-- The string of lights with one bulb in three turned down; phase picks which.
local function lightsPicture(phase)
  local els, wire = {}, {}
  for x = 0, WIDTH, 4 do wire[#wire + 1] = { x = x, y = wireY(x) } end
  els[1] = { type = "segments", action = "stroke", coordinates = wire, strokeColor = K.hex(WIRE), strokeWidth = 1.6 }
  local i = 0
  for x = 7, WIDTH - 5, 15 do
    local pair, y = BULBS[i % #BULBS + 1], rounded(wireY(x))
    local lit = i % 3 ~= phase
    local color = K.hex(pair[lit and 1 or 2])
    if lit then
      for grow, alpha in pairs({ [7] = 0.10, [4] = 0.18 }) do
        oval(els, x - 3 - grow, y + 3 - grow, 7 + 2 * grow, 9 + 2 * grow,
          { red = color.red, green = color.green, blue = color.blue, alpha = alpha })
      end
    end
    rect(els, x - 1, y, 3, 3, K.hex(CAP))
    oval(els, x - 3, y + 2, 7, 10, color)
    if lit then rect(els, x - 1, y + 4, 2, 3, K.hex("#ffffffb0")) end
    i = i + 1
  end
  return picture(WIDTH, LIGHTS_H, els)
end

-- One layer of flakes, taller than the canvas by one period so it can slide down and wrap.
local function snowPicture(count, size, salt)
  local els, flake, edge = {}, K.hex(FLAKE), K.hex(FLAKE_EDGE)
  local height = HEIGHT + SNOW_PERIOD
  for i = 1, count do
    local x = 2 + math.floor(scatter(i, salt) * (WIDTH - 8))
    local first = math.floor(scatter(i, salt + 1) * SNOW_PERIOD)
    for y = first, height - 6, SNOW_PERIOD do
      if size > 2 and i % 3 == 0 then -- a few six-pointers, as a little plus
        rect(els, x, y + 2, 6, 2, edge); rect(els, x + 2, y, 2, 6, edge)
        rect(els, x + 1, y + 2, 4, 1, flake); rect(els, x + 2, y + 1, 2, 4, flake)
      else
        oval(els, x - 0.5, y - 0.5, size + 1.5, size + 1.5, edge)
        oval(els, x, y, size, size, flake)
      end
    end
  end
  return picture(WIDTH, height, els)
end

-- Snow lying on the ground: deeper at the edges, thin where Buddy stands.
local function driftPicture(level)
  local els, white, lip, shade = {}, K.hex(DRIFT), K.hex(DRIFT_LIP), K.hex(DRIFT_SHADE)
  for x = 0, WIDTH - DRIFT_STEP, DRIFT_STEP do
    local side = math.abs(x + DRIFT_STEP / 2 - WIDTH / 2) / (WIDTH / 2) -- 0 middle, 1 edge
    local bump = 1.5 * math.sin(x / 13) + math.sin(x / 5.5)
    local h = rounded(1 + level + side * side * (1 + level) + bump)
    local fromEnd = math.min(x, WIDTH - DRIFT_STEP - x) / DRIFT_STEP
    if fromEnd < 4 then h = math.min(h, 1 + math.floor(fromEnd * 2)) end -- rounded ends
    h = math.max(1, math.min(DRIFT_H - 4, h))
    local top = DRIFT_H - 4 - h
    rect(els, x, top, DRIFT_STEP, h, white)
    rect(els, x, top, DRIFT_STEP, 1, lip)
    if fromEnd >= 1 then rect(els, x, DRIFT_H - 4, DRIFT_STEP, 2, shade) end
  end
  return picture(WIDTH, DRIFT_H, els)
end

-- One picture per sprite frame, size and facing; a frame with nothing lit has none.
local pictures = setmetatable({}, { __mode = "k" })
local function framePicture(frame, pixel, flip)
  local byLook = pictures[frame]
  if not byLook then byLook = {}; pictures[frame] = byLook end
  local look = pixel .. (flip and "f" or "")
  if byLook[look] == nil then
    local els = {}
    for _, run in ipairs(frame.runs) do
      local rx = flip and frame.w - run.x - run.n or run.x
      rect(els, rx * pixel, run.y * pixel, run.n * pixel, pixel, run.color)
    end
    byLook[look] = #els > 0 and picture(frame.w * pixel, frame.h * pixel, els) or false
  end
  return byLook[look] or nil
end

local function spriteRects(add, item)
  local pixel, frame = item.pixel, item.frame
  local img = framePicture(frame, pixel, item.flip)
  if img then
    add({ type = "image", image = img, frame = { x = item.x, y = item.y, w = frame.w * pixel, h = frame.h * pixel } },
      item.key)
  end
end

function C.configure(opts)
  local cfg, skins, palette = opts.cfg or {}, opts.skins, opts.palette or {}
  local settings, hooks = opts.settings or {}, opts.hooks or {}
  local now, date = opts.now or os.time, opts.date or os.date
  local random, log = opts.random or math.random, opts.log or print
  local S, ground = opts.S or 5, opts.ground or 158
  local world = { lights = {}, drifts = {} } -- pictures, each built the first time it's drawn
  local theme, loaded, broken, enabled, lastSeen, since = {}, false, false, false, nil, nil
  local library, skits, byId = {}, {}, {}
  local playing, chain, nextAt, runTween, look = nil, nil, nil, nil, nil
  local recent, session = {}, nil

  local function get(key) return settings.get and settings.get(key) or nil end
  local function set(key, value) if settings.set then settings.set(key, value) end end
  local function color(name) return palette[name] or K.hex(name) end
  local function read(path)
    local f = io.open(path)
    if not f then return nil, "can't read it" end
    local raw = f:read("a")
    f:close()
    local ok, value = pcall(hs.json.decode, raw)
    if not ok or value == nil then return nil, "not valid JSON" end
    return value
  end
  local function skipped(path, why) log("[buddy skits] skipped " .. path .. ": " .. tostring(why)) end

  -- Later folders replace an id from an earlier folder, like user skins do.
  local function loadLibrary()
    if loaded then return end
    loaded = true
    for _, folder in ipairs(opts.dirs or {}) do
      if hs.fs.attributes(folder, "mode") == "directory" then
        local ok, err = pcall(function()
          local names = {}
          for name in hs.fs.dir(folder) do
            if name:match("^[^.].*%.json$") then names[#names + 1] = name end
          end
          table.sort(names)
          for _, name in ipairs(names) do
            if name == "sprites.json" then
              local path = folder .. "/" .. name
              local defs, why = read(path)
              if not defs then skipped(path, why)
              else
                local compiled = K.sprites(defs, color, function(message) skipped(path, message) end)
                for id, sprite in pairs(compiled) do library[id] = sprite end
              end
            end
          end
          for _, name in ipairs(names) do
            if name ~= "sprites.json" then
              local path = folder .. "/" .. name
              local def, why = read(path)
              if def then
                if def.id ~= name:sub(1, -6) then def, why = nil, "id must match the file name"
                else
                  local okc, sk, reason = pcall(K.compile, def, library, color)
                  if okc then def, why = sk, reason else def, why = nil, sk end
                end
              end
              if not def then skipped(path, why)
              else byId[def.id] = def end
            end
          end
        end)
        if not ok then log("[buddy skits] couldn't read " .. folder .. ": " .. tostring(err)) end
      end
    end
    for _, sk in pairs(byId) do skits[#skits + 1] = sk end
    table.sort(skits, function(a, b) return a.id < b.id end)
  end

  local function inSeason(d) return d.month == MONTH and d.day >= START_DAY and d.day <= END_DAY end
  local function bigDay(d) return d.month == MONTH and NOTES[d.day] and d.day or nil end
  local function gap()
    local range = GAPS[cfg.chatter or "chatty"]
    if not range then return nil end
    local day = bigDay(date("*t"))
    local scale = (day == 24 or day == 25) and BIG_DAY_GAP_SCALE or 1
    return (range[1] + random() * (range[2] - range[1])) * scale
  end
  local function schedule(t)
    local seconds = gap()
    nextAt = seconds and t + seconds or nil
  end
  local function reset() playing, chain, runTween, look = nil, nil, nil, nil end
  local function enter(t)
    enabled, since = true, t
    loadLibrary()
    local d = date("*t")
    local declined = get(DRESSED_KEY)
    -- only the plain look gets dressed up: a skin the user chose stays on
    if skins.current().id == "classic"
      and not (type(declined) == "table" and declined.year == d.year and declined.declined) then
      skins.wear(COSTUME)
    end
    lastSeen = skins.current().id
    schedule(t)
  end
  local function leave()
    if not enabled then return end
    reset()
    nextAt, enabled, lastSeen = nil, false, nil
    skins.wear(nil)
  end
  local function desired()
    if session ~= nil then return session end
    return C.active(date("*t"), cfg, get(TOGGLE_KEY))
  end
  local function refresh(t)
    if broken then return end
    if desired() then
      if not enabled then enter(t) end
    else leave() end
  end
  local function guard(fn, fallback)
    if broken then return fallback end
    local ok, value = pcall(fn)
    if ok then return value end
    broken = true
    log("[buddy christmas] switched off after an error: " .. tostring(value))
    reset()
    nextAt, enabled = nil, false
    skins.wear(nil)
    return fallback
  end
  local function tweenAt(t)
    if not runTween then return 0 end
    local p = math.max(0, math.min(1, (t - runTween.start) / runTween.secs))
    return rounded(runTween.from + (runTween.to - runTween.from) * K.ease("inout", p))
  end
  local function canStart(state)
    return state and state.away == "active" and (state.idle or math.huge) < IDLE_LIMIT
      and CALM[state.mood] and not state.event and not state.action and not state.dragging
  end
  local function begin(sk, t)
    playing = { skit = sk, start = t, last = -1 }
    chain = nil
    recent[#recent + 1] = sk.id
    while #recent > RECENT_LIMIT do table.remove(recent, 1) end
  end
  local function choose()
    return K.pick(skits, { evening = date("*t").hour >= EVENING_HOUR, recent = recent }, random)
  end
  local function finish(natural, t)
    if not playing then return end
    local sk = playing.skit
    playing, runTween, look = nil, nil, nil
    local follow = natural and sk.next and byId[sk.next.skit]
    if follow and random() < (sk.next.chance or 1) then
      local lo, hi = sk.next.after[1], sk.next.after[2]
      chain = { id = follow.id, due = t + lo + random() * (hi - lo), deadline = t + CHAIN_WINDOW }
    else chain = nil end
    if not natural and hooks.act then hooks.act(nil, 0) end
    schedule(t)
  end

  -- Each cue is delivered once even when a frame skips over several cue times.
  -- (pail and spider cues belong to Halloween and do nothing here)
  local function cue(c, p, ox, oy, cx)
    local secs = c["for"]
    if c.action then
      if hooks.act then hooks.act(c.action, secs) end
    elseif c.say then
      local words = c.say
      if type(words) == "table" then words = words[math.min(#words, math.floor(random() * #words) + 1)] end
      if hooks.say then hooks.say(words) end
    elseif c.look then
      look = { target = c.look, untilTime = p.start + c.t + secs }
    elseif c.run then
      local at = p.start + c.t
      runTween = { start = at, secs = secs, from = tweenAt(at), to = c.run }
      if hooks.act then hooks.act("trot", secs) end
    elseif c.prop then
      if hooks.act then hooks.act("prop:" .. c.prop, secs) end
    elseif c.emit and hooks.burst then
      local e = c.emit
      hooks.burst({ glyphs = e.glyphs, color = color(e.color), size = EMIT_SIZE,
        from = e.from == "hand" and "mug" or e.from, vy = EMIT_VY, spread = EMIT_SPREAD,
        life = EMIT_LIFE }, e.count, ox, oy, cx)
    end
  end
  local function treeTop()
    local tree = library.tree
    local frame = tree and tree.anims[tree.default].frames[1]
    if not frame then return { x = TREE_X + 22, y = ground - 60 } end
    return { x = TREE_X + rounded(frame.w * tree.pixel / 2), y = ground - frame.h * tree.pixel }
  end
  local function anchors(ox, oy, cx)
    return { top = { x = cx, y = oy - skins.topRows() * S }, head = { x = cx, y = oy },
      face = { x = cx, y = oy + 5 * S }, hand = { x = ox + 17 * S, y = oy + 4 * S },
      feet = { x = cx, y = ground }, tree = treeTop() }
  end
  local function advance(ox, oy, cx)
    local p = playing
    if not p then return end
    local elapsed = math.max(0, now() - p.start)
    for _, c in ipairs(K.cues(p.skit, p.last, math.min(elapsed, p.skit.length))) do cue(c, p, ox, oy, cx) end
    p.last = elapsed
    if look and hooks.look then
      if now() >= look.untilTime then look = nil
      else
        local target = look.target
        local xy = type(target) == "string" and anchors(ox, oy, cx)[target]
          or { x = target[1], y = target[2] }
        if xy then hooks.look(xy.x, xy.y, LOOK_REFRESH) end
      end
    end
    if elapsed >= p.skit.length then finish(true, p.start + p.skit.length) end
  end

  -- A sprite standing still in the world, its left edge at x and its foot at y.
  local function prop(add, name, x, y, at)
    local sprite = library[name]
    if not sprite then return end
    local a = sprite.anims[sprite.default]
    local i = math.floor(at * a.fps) % #a.frames + 1
    local frame = a.frames[i]
    spriteRects(add, { x = x, y = y - frame.h * sprite.pixel, pixel = sprite.pixel, frame = frame,
      flip = false, key = name .. i })
  end
  local function image(add, img, x, y, w, h, key)
    add({ type = "image", image = img, frame = { x = x, y = y, w = w, h = h } }, key)
  end
  -- The snow moves a few times a second, so most frames have nothing new to draw.
  local function snow(add, layer, step, at)
    local tick = math.floor(at * SNOW_FPS)
    local off = (tick * step) % SNOW_PERIOD
    if not world[layer] then
      world[layer] = layer == "far" and snowPicture(11, 2, 3) or snowPicture(7, 3, 11)
    end
    image(add, world[layer], 0, off - SNOW_PERIOD, WIDTH, HEIGHT + SNOW_PERIOD, layer .. off)
  end
  local function scenery(add, at)
    snow(add, "far", 1, at)
    local level = 1 + math.min(DRIFT_LEVELS - 1, math.floor(math.max(0, now() - (since or now())) / SETTLE_SECONDS))
    world.drifts[level] = world.drifts[level] or driftPicture(level)
    prop(add, "tree", TREE_X, ground, at)
    prop(add, "gifts", GIFTS_X, ground + 1, at)
    -- drawn over their feet, so the snow settles around them
    image(add, world.drifts[level], 0, ground + 4 - (DRIFT_H - 4), WIDTH, DRIFT_H, "drift" .. level)
    local phase = math.floor(at / TWINKLE) % 3
    world.lights[phase] = world.lights[phase] or lightsPicture(phase)
    image(add, world.lights[phase], 0, 0, WIDTH, LIGHTS_H, "lights" .. phase)
    local stocking = library.stocking
    if stocking then
      local h = stocking.anims[stocking.default].frames[1].h * stocking.pixel
      prop(add, "stocking", STOCKING_X, STOCKING_Y + h, at)
    end
    snow(add, "near", 2, at)
  end
  local function actors(add, layer, ox, oy, cx)
    if not playing then return end
    for _, item in ipairs(K.sample(playing.skit, now() - playing.start, anchors(ox, oy, cx))) do
      if item.layer == layer then spriteRects(add, item) end
    end
  end

  theme.actions = { duck = { eyes = "closed", arms = "up", body = "duck" },
    flee = { eyes = "wide", mouth = "o", arms = "up", body = "sway" },
    eat = { eyes = "happy", mouth = "talk" }, lookUp = { eyes = "up" }, trot = { body = "sway" } }
  for _, name in ipairs(PROPS) do theme.actions["prop:" .. name] = { prop = name, arms = "hold" } end
  function theme.on() return enabled and not broken end
  function theme.busy() return playing ~= nil end
  function theme.offset() return guard(function() return theme.on() and tweenAt(now()) or 0 end, 0) end
  function theme.status()
    return { on = theme.on(), playing = playing and playing.skit.id or nil, offset = theme.offset(),
      chain = chain and chain.id or nil, nextIn = nextAt and math.max(0, nextAt - now()) or nil }
  end
  function theme.interrupt()
    return guard(function()
      if playing then finish(false, now()) end
      chain, runTween, look = nil, nil, nil
    end)
  end
  function theme.skit(id)
    return guard(function()
      if not theme.on() then return false end
      local sk = byId[id]
      if not sk then return false end
      theme.interrupt()
      begin(sk, now())
      return true
    end, false)
  end
  function theme.set(value)
    return guard(function()
      session = value
      refresh(now())
    end)
  end
  function theme.tick(t, state)
    return guard(function()
      refresh(t)
      if not theme.on() then return end
      -- the theme only dresses Buddy when it starts, so any other change is a pick from the
      -- Skin menu: it sticks for the rest of the season, even across a reload
      if skins.current().id ~= lastSeen then
        set(DRESSED_KEY, { year = date("*t").year, declined = true })
        lastSeen = skins.current().id
      end
      if playing and (state and (state.event or state.dragging or state.away == "asleep" or state.away == "bored")) then
        theme.interrupt()
      elseif playing and t >= playing.start + playing.skit.length then
        finish(true, playing.start + playing.skit.length)
      end
      if chain then
        if t > chain.deadline then chain = nil
        elseif t >= chain.due and canStart(state) and not playing then begin(byId[chain.id], t) end
        return
      end
      if not nextAt then schedule(t) end
      if not playing and nextAt and t >= nextAt and canStart(state) then
        local sk = choose()
        if sk then begin(sk, t) else schedule(t) end
      end
    end)
  end
  function theme.line(kind)
    if not theme.on() or not LINES[kind] or random() >= LINE_CHANCE then return nil end
    local pool, day = LINES[kind], bigDay(date("*t"))
    -- jokes and bedtime stay as they are; the rest mostly talk about the day itself
    if day and kind ~= "joke" and kind ~= "sleepy" and random() < DAY_LINE_CHANCE then pool = DAY_LINES[day] end
    local line = pool[math.min(#pool, math.floor(random() * #pool) + 1)]
    return (line:gsub("{you}", "friend"))
  end
  function theme.persona()
    if not theme.on() then return nil end
    local day = bigDay(date("*t"))
    return day and NOTES[day] or SEASON
  end
  function theme.menu()
    if not theme.on() and not inSeason(date("*t")) then return nil end
    local forced = type(cfg.christmas) == "boolean"
    local groups = {}
    for _, pair in ipairs(GROUPS) do
      local entries = {}
      for _, sk in ipairs(skits) do
        if sk.group == pair[1] then
          local id = sk.id
          entries[#entries + 1] = { title = sk.name, fn = function() theme.skit(id) end }
        end
      end
      table.sort(entries, function(a, b) return a.title:lower() < b.title:lower() end)
      groups[#groups + 1] = { title = pair[2], menu = entries }
    end
    return { title = "Christmas", menu = {
      { title = forced and "Christmas theme (set in config.lua)" or "Christmas theme", checked = theme.on(),
        disabled = forced, fn = function()
          if forced then return end
          local on = not theme.on()
          set(TOGGLE_KEY, { year = date("*t").year, on = on })
          session = nil
          refresh(now())
        end },
      { title = "Festive surprise", fn = function()
        if not theme.on() then return end
        local sk = choose()
        if sk then theme.skit(sk.id) end
      end },
      { title = "-" }, { title = "Skits", menu = groups },
    } }
  end
  function theme.behind(add, ox, oy, cx, at)
    return guard(function()
      if not theme.on() then return end
      advance(ox, oy, cx)
      scenery(add, at)
      actors(add, "behind", ox, oy, cx)
    end)
  end
  -- Nothing seasonal in Buddy's hand: the skin keeps whatever it holds.
  function theme.pail() return false end
  function theme.front(add, ox, oy, cx)
    return guard(function()
      if theme.on() then actors(add, "front", ox, oy, cx) end
    end)
  end

  refresh(now())
  return theme
end

-- Several seasons as one theme: the first that is on does the talking and drawing. Earlier
-- ones win, so two seasons can never dress or draw at once.
function C.join(...)
  local list, joined = { ... }, { actions = {} }
  for _, theme in ipairs(list) do
    for k, v in pairs(theme.actions) do joined.actions[k] = joined.actions[k] or v end
  end
  local function current()
    for _, theme in ipairs(list) do if theme.on() then return theme end end
    return list[1]
  end
  for _, name in ipairs({ "on", "busy", "offset", "status", "interrupt", "skit", "line", "persona",
      "behind", "pail", "front" }) do
    joined[name] = function(...) return current()[name](...) end
  end
  function joined.tick(t, state)
    for _, theme in ipairs(list) do
      theme.tick(t, state)
      if theme.on() then return end
    end
  end
  function joined.menu()
    for _, theme in ipairs(list) do
      local item = theme.menu()
      if item then return item end
    end
  end
  return joined
end

return C
