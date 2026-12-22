-- Save a whole file safely: written beside it, then renamed over it, so a crash or a full
-- disk leaves the old file as it was. True when the new one is in place.
return function(path, text)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return false end
  local wrote, written = pcall(f.write, f, text)
  local shut, closed = pcall(f.close, f)
  if wrote and written and shut and closed and os.rename(tmp, path) then return true end
  os.remove(tmp)
  return false
end
