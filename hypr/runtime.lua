-- Every Hyprland reload starts a fresh Lua state. Never register the same
-- mouse handlers or layout twice, even if a previous attempt failed halfway.
assert(o and o.bind and o.rebind and hl.layout and hl.layout.register,
       "Orbit requires Omarchy's Lua helpers and Hyprland layout API")
if o.orbit_started then
  assert(o.orbit_available, "Incomplete Orbit activation requires a reload")
  return
end
assert(not o.orbit_available, "Previous Orbit version still loaded")

-- The pre-release installer used guarded loadfile calls to layout.lua and
-- bindings.lua. Keep those names absent so disabling the service is sufficient.
local dir = os.getenv("HOME") .. "/.config/omarchy/plugins/io.github.vdrmrt.orbit/hypr/"
local State = dofile(dir .. "state.lua")
local layout = assert(loadfile(dir .. "geometry.lua"))
local bindings = assert(loadfile(dir .. "shortcuts.lua"))
o.orbit_started = true
o.orbit_commit = State.commit
local apply_aspect = layout(nil, State)
apply_aspect()
bindings()
o.orbit_available = true
