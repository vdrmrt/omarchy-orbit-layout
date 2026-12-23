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
local function record(key)
  assert(not keys[key], "Duplicate shortcut " .. key)
  keys[key] = true
end
for generation = 1, 2 do
  keys = {}
  o = {bind = record, rebind = record}
  dofile(path .. "runtime.lua")
  dofile(path .. "runtime.lua")
  assert(layouts == generation and o.orbit_available)
  assert(keys.press and keys.release)
  assert(keys["SUPER + L"] and keys["SUPER + ALT + L"])
  assert(keys["SUPER + CTRL + SHIFT + BACKSPACE"])
  for _, dir in ipairs({"LEFT", "RIGHT", "UP", "DOWN"}) do
    assert(keys["SUPER + SHIFT + " .. dir])
  end
end
print("Runtime activation and duplicate shortcut checks passed")
