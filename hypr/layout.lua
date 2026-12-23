-- Single source of geometry and ratio presets. The CLI reads this via Lua.
local config = ... or {
  center_min_width = 0.20,
  center_max_width = 0.80,
  minimum_pixels = 80,
  default_width = 0.50,
  side_windows = 2,
  bottom_height = 1 / 3,
  aspect_ratios = { '1:1', '4:3', '3:2', '16:9' },
}
local function validate(c)
  assert(0 < c.center_min_width and c.center_min_width <= c.default_width
    and c.default_width <= c.center_max_width and c.center_max_width < 1,
    'Orbit requires 0 < min width <= default width <= max width < 1')
  assert(c.side_windows >= 1 and c.side_windows % 1 == 0, 'Invalid side window count')
  assert(c.bottom_height > 0 and c.bottom_height < 1, 'Invalid bottom height')
  assert(c.minimum_pixels > 0 and c.minimum_pixels < math.huge, 'Invalid minimum pixels')
  assert(#c.aspect_ratios > 0, 'Missing aspect ratios')
  local seen = {}
  for _, name in ipairs(c.aspect_ratios) do
    local x,y = name:match('^(%d+):(%d+)$')
    assert(x and tonumber(x)>0 and tonumber(y)>0 and tonumber(x)<math.huge
      and tonumber(y)<math.huge and not seen[name], 'Invalid or duplicate ratio: '..name)
    seen[name] = true
  end
end
validate(config)
if not hl then return config end

local home = os.getenv('HOME')
local state = (os.getenv('XDG_STATE_HOME') or ''):match('.+') or (home .. '/.local/state')
local base = state .. '/omarchy/'
local toggle = home .. '/.local/state/omarchy/toggles/hypr/single-window-aspect-ratio.lua'
local ratios = {}
for _, name in ipairs(config.aspect_ratios) do
  local x, y = name:match('^(%d+):(%d+)$')
  ratios[name] = {tonumber(x), tonumber(y)}
end

local function read_line(path)
  local file = io.open(path, 'r')
  if not file then return nil end
  local line = file:read('*l')
  file:close()
  return line or ''
end

-- Omarchy's toggle and aspect commands reload the Lua module. Read state
-- once per load and lazily cache each workspace, including fallback choices.
local enabled = read_line(toggle) ~= nil
local global_pair = ratios[read_line(base .. 'single-window-aspect-choice')]
-- Existing one-line choices and unmarked width files use the empty revision.
-- A drag writes the revision it started with. Only the matching preset can
-- use those enabled widths, even if an old drag finishes after a reset.
local cached_ratios, revisions = {}, {}
local function center_ratio(workspace)
  local key = workspace or ''
  if not cached_ratios[key] then
    local pair
    if key:match('^%d+$') then
      local file = io.open(base .. 'orbit/aspect/' .. key, 'r')
      if file then
        pair = ratios[file:read('*l')]
        revisions[key] = file:read('*l')
        file:close()
      end
    end
    pair = pair or global_pair or ratios[config.aspect_ratios[1]]
    cached_ratios[key] = pair[1] / pair[2]
  end
  return enabled and cached_ratios[key] or nil
end

-- Keep the last good file on write failure. Warn once per config load.
local warned = false
local function write_state(path, lines)
  if not path then return end
  local tmp = path .. '.tmp'
  local file, err = io.open(tmp, 'w')
  if file then
    local wrote, write_error = file:write(table.concat(lines, '\n'), '\n')
    local closed, close_error = file:close()
    if wrote and closed then
      local renamed
      renamed, err = os.rename(tmp, path)
      if renamed then return end
    else
      err = write_error or close_error
    end
    os.remove(tmp)
  end
  if not warned then
    warned = true
    print('Orbit could not save '..path..': '..tostring(err))
    hl.dispatch(hl.dsp.exec_cmd("omarchy-notification-send 'Orbit' 'Could not save window positions. Check the Orbit state directory.'"))
  end
end

local function box(x, y, w, h)
  return { x = x, y = y, w = w, h = h }
end

-- Preserve an independent position order for each workspace. Hyprland's
-- custom-layout API provides layout messages, so keyboard swaps can update it.
local workspace_orders = {}
local function order_path(workspace)
  if not workspace or not workspace:match('^%d+$') then return nil end
  local session = (os.getenv('HYPRLAND_INSTANCE_SIGNATURE') or 'unknown'):gsub('[^%w_%-]', '_')
  return state .. '/omarchy/orbit/' .. session .. '-' .. workspace .. '.order'
end
local function read_order(workspace)
  local path = order_path(workspace)
  local file = path and io.open(path, 'r')
  local ids = {}
  if file then
    for id in file:lines() do
      if id:match('^[%w_:%-]+$') then ids[#ids+1] = id end
    end
    file:close()
  end
  return ids
end
local function target_id(target)
  return target.window and tostring(target.window.stable_id) or ('target:' .. tostring(target.index))
end
local function ordered_targets(ctx)
  local workspace, ws
  for _, target in ipairs(ctx.targets) do
    if target.window and target.window.workspace then
      ws = target.window.workspace
      workspace = ws.name
      break
    end
  end
  if not workspace then return ctx.targets end
  local previous = workspace_orders[workspace] or read_order(workspace)
  local by_id, present = {}, {}
  for _, target in ipairs(ctx.targets) do by_id[target_id(target)] = target end
  -- Hyprland can rebuild the target list in stages on reload. Retain
  -- missing IDs only while their windows still belong to this workspace.
  local ids, live = {}, nil
  for _, id in ipairs(previous) do
    if not by_id[id] and not live then
      live = {}
      for _, window in ipairs(hl.get_workspace_windows(ws)) do
        live[tostring(window.stable_id)] = true
      end
    end
    if (by_id[id] or live[id]) and not present[id] then
      ids[#ids+1] = id
      present[id] = true
    end
  end
  for _, target in ipairs(ctx.targets) do
    local id = target_id(target)
    if not present[id] then ids[#ids+1] = id; present[id] = true end
  end
  workspace_orders[workspace] = ids
  local ordered = {}
  for _, id in ipairs(ids) do
    if by_id[id] then ordered[#ordered+1] = by_id[id] end
  end
  return ordered, ids, workspace
end

-- Hyprland 0.57 calls recalculate during a native border drag, but its Lua
-- layout API drops the resize delta. Observe the button without consuming it
-- and sample the pointer only when Hyprland asks us to place windows.
local sizes, dividers, drag = {}, {}, nil

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function size_path(ws, kind)
  return base .. 'orbit/' .. ws .. '.' .. kind
end

local function workspace_sizes(ws)
  if not ws or not ws:match('^%d+$') then return {} end
  if sizes[ws] then return sizes[ws] end
  local values, revision = {}, nil
  for _, kind in ipairs({'widths', 'rows'}) do
    local f = io.open(size_path(ws, kind), 'r')
    if f then
      for line in f:lines() do
        if kind == 'widths' then
          revision = line:match('^preset ([%w%-]+)$') or revision
        end
        local key, number = line:match('^([%w_]+) ([%d.]+)$')
        local v = tonumber(number)
        if v and v > 0 and v < 1 then values[key] = v end
      end
      f:close()
    end
  end
  if revision ~= revisions[ws] then
    values.widths_on_left, values.widths_on_right = nil, nil
  end
  sizes[ws] = values
  return values
end

local function finish_drag()
  local d = drag
  drag = nil
  if not d or not d.changed then return end
  local lines = {}
  if d.kind == 'widths' and revisions[d.ws] then
    lines[1] = 'preset ' .. revisions[d.ws]
  end
  for key, value in pairs(sizes[d.ws]) do
    if key:match('^' .. d.kind .. '_') then
      lines[#lines+1] = key .. ' ' .. string.format('%.17f', value)
    end
  end
  write_state(size_path(d.ws, d.kind), lines)
end

local function begin_drag()
  finish_drag()
  local monitor = hl.get_monitor_at_cursor()
  local ws = monitor and monitor.active_workspace
  if not ws or monitor.active_special_workspace or ws.has_fullscreen
      or ws.tiled_layout ~= 'lua:orbit' then return end
  local edges = dividers[ws.name]
  if not edges then return end
  local p = hl.get_cursor_pos()
  local best = (hl.get_config('general.border_size') or 2)
             + (hl.get_config('general.extend_border_grab_area') or 8) + 1
  local selected
  for _, edge in ipairs(edges) do
    local across = edge.axis == 'x' and p.y or p.x
    local distance = math.abs(p[edge.axis] - edge.position)
    if across >= edge.first and across <= edge.last and distance < best then
      selected, best = edge, distance
    end
  end
  if not selected then return end
  -- Exclude application content even inside the compositor's grab radius.
  for _, window in ipairs(hl.get_workspace_windows(ws)) do
    local at, size = window.at, window.size
    local margin = window.floating and 10 or 0
    if p.x >= at.x - margin and p.x < at.x + size.x + margin
        and p.y >= at.y - margin and p.y < at.y + size.y + margin then return end
  end
  -- Freeze the visible cuts, including any clamped after changing monitors.
  -- Reusing stale saved fractions can move the far edge while dragging.
  local fixed = {}
  for _, edge in ipairs(edges) do
    if edge.axis == selected.axis and edge.first == selected.first and edge.last == selected.last then
      fixed[edge.key] = edge.value
    end
  end
  drag = {ws=ws.name, edge=selected, fixed=fixed, start=p[selected.axis],
          kind=selected.axis == 'x' and 'widths' or 'rows'}
end

hl.bind('mouse:272', begin_drag, {non_consuming=true})
hl.bind('mouse:272', finish_drag, {non_consuming=true, release=true})

local function place_columns(targets, a, ws, ratio)
  local n = #targets
  local values = workspace_sizes(ws)
  local edges = {}
  if ws and sizes[ws] then dividers[ws] = edges end
  if drag and drag.ws == ws then
    local e = drag.edge
    if e.count ~= n or e.length ~= (e.axis == "x" and a.w or a.h) then
      finish_drag()
    else
      local move = hl.get_cursor_pos()[e.axis] - drag.start
      if drag.changed or math.abs(move) >= 1 then
        if not drag.changed then
          for key, value in pairs(drag.fixed) do values[key] = value end
        end
        values[e.key] = clamp(e.value + move / e.length, e.low, e.high)
        drag.changed = true
      end
    end
  end

  local function divider(axis, key, value, low, high, first, last)
    local length = axis == 'x' and a.w or a.h
    edges[#edges+1] = {axis=axis, key=key, count=n, value=value,
      position=a[axis] + value * length, length=length, low=low,
      high=high, first=first, last=last}
  end

  local width = clamp(ratio and a.h * ratio / a.w or config.default_width,
                      config.center_min_width, config.center_max_width)
  local side = (1 - width) / 2
  local minimum = math.min(side, config.minimum_pixels / a.w)
  local center = config.center_min_width
  local prefix = ratio and 'widths_on_' or 'widths_off_'
  local left = clamp(values[prefix..'left'] or side, minimum, 1 - minimum - center)
  local right = clamp(values[prefix..'right'] or (1-side), left + center, 1 - minimum)
  divider('x', prefix..'left', left, minimum, right-center, a.y, a.y+a.h)
  divider('x', prefix..'right', right, left+center, 1-minimum, a.y, a.y+a.h)

  local columns = {left={}, center={targets[1]}, right={}}
  for i=2,n do
    local name = i > 1 + 2*config.side_windows and 'center' or (i%2 == 0 and 'left' or 'right')
    table.insert(columns[name], targets[i])
  end
  local function stack(name, x, w)
    local column = columns[name]
    local count = #column
    if count == 0 then return end
    local gap = math.min(config.minimum_pixels / a.h, 0.5/count)
    if name == "center" and count > 1 then
      gap = math.min(gap, config.bottom_height/(count-1), 1-config.bottom_height)
    end
    local cuts = {[0]=0, [count]=1}
    local row = 'rows_'..name..'_'..count..'_'
    for i=1,count-1 do
      local default = i/count
      if name == 'center' then
        default = 1 - config.bottom_height * (count-i)/(count-1)
      end
      cuts[i] = clamp(values[row..i] or default, cuts[i-1]+gap, 1-(count-i)*gap)
    end
    for i,t in ipairs(column) do
      if i < count then
        divider('y', row..i, cuts[i], cuts[i-1]+gap, cuts[i+1]-gap, x, x+w)
      end
      t:place(box(x, a.y + a.h*cuts[i-1], w, a.h*(cuts[i]-cuts[i-1])))
    end
  end
  stack('left', a.x, a.w*left)
  stack('center', a.x+a.w*left, a.w*(right-left))
  stack('right', a.x+a.w*right, a.w*(1-right))
end

local function place_targets(targets, a, workspace)
  local n = #targets
  if n == 0 then return end
  local ratio = center_ratio(workspace)
  if n == 1 then
    if workspace then dividers[workspace] = nil end
    if not ratio then targets[1]:place(a); return end
    -- Hyprland itself applies the global lone-window aspect padding after
    -- placement. Compensate for it so each Orbit workspace has its own ratio.
    local config = hl.get_config('layout.single_window_aspect_ratio')
    local tolerance = hl.get_config('layout.single_window_aspect_ratio_tolerance') or 0.1
    local pad_x, pad_y = 0, 0
    if config and config.y and config.y ~= 0 then
      local global_ratio = config.x / config.y
      if global_ratio > a.w / a.h then
        local pad = a.h - a.w / global_ratio
        if pad / 2 > tolerance * a.h then pad_y = pad end
      elseif global_ratio < a.w / a.h then
        local pad = a.w - a.h * global_ratio
        if pad / 2 > tolerance * a.w then pad_x = pad end
      end
    end
    local width = math.min(a.w, a.h * ratio)
    local height = math.min(a.h, a.w / ratio)
    targets[1]:place(box(a.x + (a.w - width - pad_x)/2, a.y + (a.h - height - pad_y)/2, width + pad_x, height + pad_y))
    return
  end
  place_columns(targets, a, workspace, ratio)

end

-- Only cross a shared edge. For a tall window facing a stack, prefer
-- the greatest overlap, then the closest midpoint, then the first slot.
local function neighbor(targets, focused, direction)
  local b = targets[focused].box
  local vertical = direction == 'up' or direction == 'down'
  local forward = direction == 'down' or direction == 'right'
  local axis, span = vertical and 'y' or 'x', vertical and 'h' or 'w'
  local cross, size = vertical and 'x' or 'y', vertical and 'w' or 'h'
  local edge = b[axis] + (forward and b[span] or 0)
  local best, most, closest
  for i, t in ipairs(targets) do
    local c = t.box
    local opposite = c[axis] + (forward and 0 or c[span])
    if i ~= focused and math.abs(edge - opposite) < 1 then
      local overlap = math.min(b[cross]+b[size], c[cross]+c[size]) - math.max(b[cross], c[cross])
      local distance = math.abs(b[cross]+b[size]/2 - c[cross]-c[size]/2)
      if overlap > 0.001 and (not best or overlap > most + 0.001 or
          (math.abs(overlap-most) < 0.001 and distance < closest - 0.001)) then
        best, most, closest = i, overlap, distance
      end
    end
  end
  return best
end

hl.layout.register('orbit', {
  recalculate = function(ctx)
    local targets, _, workspace = ordered_targets(ctx)
    place_targets(targets, ctx.area, workspace)
  end,
  layout_msg = function(ctx, msg)
    local direction = msg:match('^orbit%-swap%s+(%a+)$')
    if direction ~= 'up' and direction ~= 'down' and direction ~= 'left' and direction ~= 'right' then return false end
    local targets, ids, workspace = ordered_targets(ctx)
    if not ids then return true end
    local focused
    for i, target in ipairs(targets) do
      if target.window and target.window.active then focused = i; break end
    end
    if not focused then return true end
    local best = neighbor(targets, focused, direction)
    if best then
      local first_id, second_id = target_id(targets[focused]), target_id(targets[best])
      local first_index, second_index
      for i, id in ipairs(ids) do
        if id == first_id then first_index = i end
        if id == second_id then second_index = i end
      end
      if first_index and second_index then
        ids[first_index], ids[second_index] = ids[second_index], ids[first_index]
        write_state(order_path(workspace), ids)
      end
    end
    return true
  end,
})

if o then o.orbit_available = true end

-- Call after Omarchy restores its toggles, which may set the global ratio.
return function()
  if global_pair and enabled then
    hl.config({ layout = { single_window_aspect_ratio = global_pair } })
  end
end
