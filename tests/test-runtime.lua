-- Simulate two service activations per compositor generation.
local path = os.getenv("HOME") .. "/.config/omarchy/plugins/io.github.vdrmrt.orbit/hypr/"
local layouts, keys = 0, {}
hl = {layout = {register = function(name, handlers)
  assert(name == "orbit" and handlers.recalculate)
  layouts = layouts + 1
end}}
hl.bind = function(button, _, opts)
  assert(button == "mouse:272" and opts.non_consuming)
  local key = opts.release and "release" or "press"
  assert(not keys[key])
  keys[key] = true
end
hl.on = function() end
local function record(key, _, _, opts)
  assert(not keys[key], "Duplicate shortcut " .. key)
  if key == "SUPER + mouse:272" then assert(opts.mouse) end
  keys[key] = true
end
for generation = 1, 2 do
  keys = {}
  o = {bind = record, rebind = record}
  dofile(path .. "runtime.lua")
  dofile(path .. "runtime.lua")
  assert(layouts == generation and o.orbit_available)
  assert(keys.press and keys.release and keys["SUPER + mouse:272"])
  assert(keys["SUPER + L"] and keys["SUPER + ALT + L"])
  assert(keys["SUPER + CTRL + SHIFT + BACKSPACE"])
  assert(keys["SUPER + ALT + C"])
  for _, dir in ipairs({"LEFT", "RIGHT", "UP", "DOWN"}) do
    assert(keys["SUPER + SHIFT + " .. dir])
  end
end
print("Runtime activation and duplicate shortcut checks passed")

-- Pre-release guarded loaders must not reactivate the plugin after disable.
assert(not loadfile(path .. "layout.lua") and not loadfile(path .. "bindings.lua"))
keys = {}
o = {bind = record, rebind = function() error("simulated rebind failure") end}
assert(not pcall(dofile, path .. "runtime.lua"))
assert(not o.orbit_available and o.orbit_started)
assert(not pcall(dofile, path .. "runtime.lua") and layouts == 3)
keys = {}
o = {bind = record, rebind = record}
dofile(path .. "runtime.lua")
assert(o.orbit_available and layouts == 4)
print("Legacy loaders, partial activation and clean retry passed")
