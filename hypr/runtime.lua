-- Hyprland creates a fresh Lua state on reload. Repeated activation in the
-- same state must leave the existing layout and keyboard handlers alone.
assert(o and o.bind and o.rebind and hl.layout and hl.layout.register,
       "Orbit requires Omarchy's Lua helpers and Hyprland layout API")
if o.orbit_available then return end

local dir = os.getenv("HOME") .. "/.config/omarchy/plugins/io.github.vdrmrt.orbit/hypr/"
local layout = assert(loadfile(dir .. "layout.lua"))
local bindings = assert(loadfile(dir .. "bindings.lua"))
local apply_aspect = layout()
apply_aspect()
bindings()
