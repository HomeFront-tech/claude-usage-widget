-- Saved memory is written beside the file and renamed over it: a write that fails leaves
-- the old file as it was. (A folder in the temporary file's place makes the write fail.)
return function(t, dir)
  local root = t.tmpdir()
  local function put(path, s) local f = assert(io.open(path, "w")); f:write(s); f:close() end
  local function read(path) local f = io.open(path); if not f then return nil end local s = f:read("a"); f:close(); return s end
  local stores = {
    health = function() return dofile(dir .. "/health.lua").new(root .. "/health") end,
    learn = function() return dofile(dir .. "/learn.lua").new(root .. "/learn.json", {}) end,
    facts = function() return dofile(dir .. "/facts.lua").new(root .. "/facts.json") end,
    chatter = function() return dofile(dir .. "/chatter.lua").new({ path = root .. "/workflows.json" }) end,
  }
  for name, make in pairs(stores) do
    local store = make()
    t.eq(store:save(), true, name .. " saves")
    local good = read(store.path)
    t.ok(good and hs.json.decode(good), name .. " wrote its file")
    t.eq(hs.fs.attributes(store.path .. ".tmp"), nil, name .. " leaves no temporary file")
    put(store.path, "old contents")
    hs.fs.mkdir(store.path .. ".tmp")
    t.eq(store:save(), false, name .. " says a failed write failed")
    t.eq(read(store.path), "old contents", name .. " keeps the old file")
    hs.fs.rmdir(store.path .. ".tmp")
    put(store.path .. ".tmp", "half a write")
    store:wipe()
    t.eq(hs.fs.attributes(store.path .. ".tmp"), nil, name .. ": Forget takes a half-written file too")
  end
end
