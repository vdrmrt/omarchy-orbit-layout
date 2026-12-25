local command = 'bash "$HOME/.config/omarchy/plugins/io.github.vdrmrt.orbit/hypr/orbit.sh" '
local function on_workspace(action)
  return function()
    local ws = hl.get_active_workspace()
    if ws and ws.id and ws.id > 0 then
      hl.dispatch(hl.dsp.exec_cmd(command .. "--workspace " .. ws.id .. " " .. action))
    end
  end
end

o.bind("SUPER + CTRL + SHIFT + BACKSPACE", "Cycle single-window aspect ratio", on_workspace("aspect"))

-- Include Orbit in Omarchy workspace layout cycling.
o.rebind("SUPER + L", "Cycle workspace layout", on_workspace("cycle"))
o.rebind("SUPER + ALT + L", "Cycle workspace layout back", on_workspace("cycle back"))

o.bind("SUPER + ALT + C", "Promote Orbit window to center", function()
  local window = hl.get_active_window()
  local ws = window and window.workspace
  if ws and not window.floating and not ws.has_fullscreen and ws.tiled_layout == "lua:orbit" then
    hl.dispatch(hl.dsp.layout("orbit-promote"))
  end
end)

-- Orbit handles directional swaps in Lua; other layouts retain Omarchy's behavior.
for _, direction in ipairs({ "up", "down", "left", "right" }) do
  o.rebind("SUPER + SHIFT + " .. direction:upper(), "Swap window " .. direction, function()
    local window = hl.get_active_window()
    if window and not window.floating and window.workspace and window.workspace.tiled_layout == "lua:orbit" then
      hl.dispatch(hl.dsp.layout("orbit-swap " .. direction))
    else
      hl.dispatch(hl.dsp.window.swap({ direction = direction:sub(1, 1) }))
    end
  end)
end
