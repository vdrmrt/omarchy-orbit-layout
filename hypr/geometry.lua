-- Single source of geometry and ratio presets. The CLI reads this via Lua.
local config, State = ...
config = config or {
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

local store = State.open(config)

local function box(x, y, w, h)
  return { x = x, y = y, w = w, h = h }
end

-- Preserve an independent position order for each workspace. Hyprland's
-- custom-layout API provides layout messages, so keyboard swaps can update it.
local workspace_orders, promotions = {}, {}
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
  local previous = workspace_orders[workspace] or store.read_order(workspace)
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
  -- Existing IDs keep their relative order. Equal length alone cannot
  -- detect replacing one window with another in the same frame.
  for i = 1, math.max(#previous, #ids) do
    if previous[i] ~= ids[i] then
      State.save_order(workspace, ids)
      break
    end
  end
  workspace_orders[workspace] = ids
  local promotion = promotions[workspace]
  if promotion and (not present[promotion.center] or not present[promotion.previous]) then
    promotions[workspace] = nil
  end
  local ordered = {}
  for _, id in ipairs(ids) do
    if by_id[id] then ordered[#ordered+1] = by_id[id] end
  end
  return ordered, ids, workspace
end

-- Hyprland 0.57 calls recalculate during a native border drag, but its Lua
-- layout API drops the resize delta. Observe the button without consuming it
-- and sample the pointer only when Hyprland asks us to place windows.
local dividers, drag, last_click = {}, nil, nil
local layouts, previewed, rearrange = {}, {}, nil
local double_click_ms, click_slop = 400, 5

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function finish_drag()
  local d = drag
  drag = nil
  if d and d.changed then store.save_sizes(d.ws, d.kind) end
  return d
end

local function orbit_at_cursor()
  local monitor = hl.get_monitor_at_cursor()
  local ws = monitor and monitor.active_workspace
  if not ws or monitor.active_special_workspace or ws.has_fullscreen
      or ws.tiled_layout ~= 'lua:orbit' then return end
  return ws
end

local function divider_at_cursor()
  local ws = orbit_at_cursor()
  if not ws then return end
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
  return ws.name, selected, p
end

local function slot_at(tiles, p)
  for i, tile in ipairs(tiles) do
    local b = tile.box
    if p.x >= b.x and p.x < b.x+b.w and p.y >= b.y and p.y < b.y+b.h then return i end
  end
end

local function drop_at(gesture, p)
  local i = slot_at(gesture.tiles, p)
  if not i or i == gesture.source then return end
  local b = gesture.tiles[i].box
  local fraction = (p.y-b.y)/b.h
  -- The top center always swaps. Near other slots' ends, insert above/below.
  local edge = i ~= 1 and (fraction < 0.25 and 'before' or fraction >= 0.75 and 'after') or nil
  return i, edge or nil
end

local function drop_order(gesture)
  local source, destination = gesture.source, gesture.destination
  if not destination then return end
  local from, to = gesture.tiles[source], gesture.tiles[destination]
  local column = to.column
  if not gesture.edge or #column == 1 then return {[source]=destination, [destination]=source} end

  -- The columns have fixed capacities. A cross-column insert moves an end
  -- window from the destination column into the slot vacated by the source.
  local same_column = from.column == column
  local remove = same_column and from.row or (to.row <= #column/2 and #column or 1)
  local rows = table.move(column, 1, #column, 1, {})
  local displaced = table.remove(rows, remove)
  local insert = to.row + (gesture.edge == 'after' and 1 or 0) - (remove < to.row and 1 or 0)
  table.insert(rows, clamp(insert, 1, #column), source)
  local order = {}
  for row, slot in ipairs(column) do
    if slot ~= rows[row] then order[slot] = rows[row] end
  end
  if not same_column then order[source] = displaced end
  return next(order) and order or nil
end

local function focused_on(ws)
  local active = hl.get_active_workspace()
  return active and active.name == ws and active.tiled_layout == 'lua:orbit'
    and not active.has_fullscreen and not hl.get_active_special_workspace()
end

local function restore_preview()
  local active = hl.get_active_workspace()
  if active and previewed[active.name] and not rearrange and focused_on(active.name) then
    hl.dispatch(hl.dsp.layout('orbit-drag-refresh'))
  end
end

local function finish_rearrange(gesture, ws, pointer)
  if gesture and rearrange == gesture and gesture.moved and ws and ws.name == gesture.ws
      and focused_on(gesture.ws) then
    gesture.destination, gesture.edge = drop_at(gesture, pointer)
    hl.dispatch(hl.dsp.layout('orbit-drag-drop'))
  end
  rearrange = nil
  restore_preview()
end

local function update_rearrange(gesture)
  if rearrange ~= gesture then return end
  if not focused_on(gesture.ws) then
    rearrange = nil
    return
  end
  local destination, edge = drop_at(gesture, hl.get_cursor_pos())
  if destination ~= gesture.destination or edge ~= gesture.edge then
    gesture.destination, gesture.edge = destination, edge
    gesture.preview = drop_order(gesture)
    if gesture.detached then hl.dispatch(hl.dsp.layout('orbit-drag-refresh')) end
  end
  hl.timer(function() update_rearrange(gesture) end, {type='oneshot', timeout=32})
end

local function begin_rearrange()
  local ws = orbit_at_cursor()
  local layout = ws and layouts[ws.name]
  if not layout or not focused_on(ws.name) then return end
  local p = hl.get_cursor_pos()
  local source = slot_at(layout.tiles, p)
  if not source then return end
  for _, window in ipairs(hl.get_workspace_windows(ws)) do
    local at, size = window.at, window.size
    if window.floating and p.x >= at.x and p.x < at.x+size.x
        and p.y >= at.y and p.y < at.y+size.y then return end
  end
  finish_drag()
  last_click = nil
  rearrange = {ws=ws.name, tiles=layout.tiles, area=layout.area, source=source}
end

local window_move
local function move_window()
  -- The native dispatcher lifts and moves the window. It reattaches the
  -- tile on release, so capture the destination before it can change focus.
  if window_move then
    window_move = false
    local gesture = rearrange
    local ws = gesture and orbit_at_cursor()
    local pointer = gesture and hl.get_cursor_pos()
    local result = hl.dispatch(hl.dsp.window.drag())
    finish_rearrange(gesture, ws, pointer)
    return result
  end
  begin_rearrange()
  local result = hl.dispatch(hl.dsp.window.drag())
  window_move = result.request_release
  if not window_move or not result.ok or result.pass_event then
    rearrange = nil
    restore_preview()
  elseif rearrange then
    update_rearrange(rearrange)
  end
  return result
end

local function same_click(click, ws, edge, p)
  local previous = click.edge
  return click.ws == ws and previous.key == edge.key and previous.count == edge.count
    and previous.position == edge.position and previous.first == edge.first and previous.last == edge.last
    and math.abs(click.pointer.x - p.x) <= click_slop and math.abs(click.pointer.y - p.y) <= click_slop
end

local function begin_drag()
  finish_drag()
  local previous = last_click
  last_click = nil
  local ws, selected, p = divider_at_cursor()
  if not selected then return end
  -- Freeze the visible cuts, including any clamped after changing monitors.
  -- Reusing stale saved fractions can move the far edge while dragging.
  local fixed = {}
  for _, edge in ipairs(dividers[ws]) do
    if edge.axis == selected.axis and edge.first == selected.first and edge.last == selected.last then
      fixed[edge.key] = edge.value
    end
  end
  drag = {ws=ws, edge=selected, fixed=fixed, start=p[selected.axis], pointer=p,
          previous=previous and same_click(previous, ws, selected, p) and previous,
          kind=selected.axis == 'x' and 'widths' or 'rows'}
end

local function release_drag()
  local d = finish_drag()
  if not d or d.changed or not d.edge.shared then return end
  local ws, edge, p = divider_at_cursor()
  if not edge or not same_click(d, ws, edge, p) then return end
  if d.previous and not d.previous.expired and same_click(d.previous, ws, edge, p) then
    local active = hl.get_active_workspace()
    if active and active.name == ws then
      hl.dispatch(hl.dsp.layout('orbit-balance ' .. ws .. ' ' .. edge.key))
    end
    return
  end
  d.previous = nil
  last_click = d
  hl.timer(function()
    d.expired = true
    if last_click == d then last_click = nil end
  end, {type='oneshot', timeout=double_click_ms})
end

hl.bind('mouse:272', begin_drag, {non_consuming=true})
hl.bind('mouse:272', release_drag, {non_consuming=true, release=true})
for _, event in ipairs({'workspace.active', 'monitor.focused', 'workspace.special_active'}) do
  hl.on(event, function()
    if not rearrange and not next(previewed) then return end
    if rearrange and not focused_on(rearrange.ws) then rearrange = nil end
    restore_preview()
  end)
end

local function balance_divider(ws, key)
  local edges = dividers[ws]
  if not edges then return end
  for _, edge in ipairs(edges) do
    if edge.key == key and edge.shared then
      local values = store.sizes(ws)
      if edge.axis == 'x' then
        local left, right = edges[1], edges[2]
        local side = (1 - (right.value - left.value)) / 2
        values[left.key], values[right.key] = side, 1 - side
        store.save_sizes(ws, 'widths')
      else
        for _, row in ipairs(edges) do
          if row.axis == 'y' and row.first == edge.first and row.last == edge.last then
            values[row.key] = row.value
          end
        end
        -- The minimum row height offsets the two bounds equally.
        values[key] = (edge.low + edge.high) / 2
        store.save_sizes(ws, 'rows')
      end
      return
    end
  end
end

local function place_columns(targets, a, ws, ratio)
  local n = #targets
  local values = store.sizes(ws)
  local edges = {}
  if ws and ws:match("^%d+$") then dividers[ws] = edges end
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

  local function divider(axis, key, value, low, high, first, last, shared)
    local length = axis == 'x' and a.w or a.h
    edges[#edges+1] = {axis=axis, key=key, count=n, value=value,
      position=a[axis] + value * length, length=length, low=low,
      high=high, first=first, last=last, shared=shared}
  end

  local width = clamp(ratio and a.h * ratio / a.w or config.default_width,
                      config.center_min_width, config.center_max_width)
  local side = (1 - width) / 2
  local minimum = math.min(side, config.minimum_pixels / a.w)
  local center = config.center_min_width
  local prefix = ratio and 'widths_on_' or 'widths_off_'
  local left = clamp(values[prefix..'left'] or side, minimum, 1 - minimum - center)
  local right = clamp(values[prefix..'right'] or (1-side), left + center, 1 - minimum)
  divider('x', prefix..'left', left, minimum, right-center, a.y, a.y+a.h, true)
  divider('x', prefix..'right', right, left+center, 1-minimum, a.y, a.y+a.h, n >= 3)

  local tiles = {}
  local columns = {left={}, center={1}, right={}}
  for i=2,n do
    local name = i > 1 + 2*config.side_windows and 'center' or (i%2 == 0 and 'left' or 'right')
    table.insert(columns[name], i)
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
    for i,slot in ipairs(column) do
      if i < count then
        divider('y', row..i, cuts[i], cuts[i-1]+gap, cuts[i+1]-gap, x, x+w, true)
      end
      local b = box(x, a.y + a.h*cuts[i-1], w, a.h*(cuts[i]-cuts[i-1]))
      local target = targets[slot]
      tiles[slot] = {box=b, id=target_id(targets[slot]), column=column, row=i}
      target:place(b)
    end
  end
  stack('left', a.x, a.w*left)
  stack('center', a.x+a.w*left, a.w*(right-left))
  stack('right', a.x+a.w*right, a.w*(1-right))
  if ws then layouts[ws] = {tiles=tiles, area=box(a.x, a.y, a.w, a.h)} end
end

local function place_targets(targets, a, workspace)
  local n = #targets
  if n == 0 then return end
  local ratio = store.center_ratio(workspace)
  if n == 1 then
    if workspace then dividers[workspace], layouts[workspace] = nil, nil end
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

local function current_gesture(workspace, targets, area)
  local gesture = rearrange
  if not gesture or gesture.ws ~= workspace then return end
  local original = gesture.area
  local detached = #gesture.tiles == #targets + 1
  if (detached or #gesture.tiles == #targets) and original.x == area.x and original.y == area.y
      and original.w == area.w and original.h == area.h then
    local index = 1
    for slot, tile in ipairs(gesture.tiles) do
      if not detached or slot ~= gesture.source then
        if tile.id ~= target_id(targets[index]) then rearrange = nil; return end
        index = index + 1
      end
    end
    gesture.detached = detached
    gesture.moved = gesture.moved or detached
    return gesture
  end
  rearrange = nil
end

local function place_drag_preview(targets, gesture)
  local live = {}
  for _, target in ipairs(targets) do live[target_id(target)] = target end
  for slot, tile in ipairs(gesture.tiles) do
    local source = gesture.preview and gesture.preview[slot] or slot
    local target = live[gesture.tiles[source].id]
    if target then target:place(tile.box) end
  end
end

hl.layout.register('orbit', {
  recalculate = function(ctx)
    local targets, _, workspace = ordered_targets(ctx)
    local gesture = current_gesture(workspace, targets, ctx.area)
    local detached = gesture and gesture.detached
    if workspace then previewed[workspace] = detached and true or nil end
    if detached then
      place_drag_preview(targets, gesture)
    else
      place_targets(targets, ctx.area, workspace)
    end
  end,
  layout_msg = function(ctx, msg)
    if msg == 'orbit-drag-refresh' then return true end
    local balance_ws, key = msg:match('^orbit%-balance (%d+) ([%w_]+)$')
    local promote = msg == 'orbit-promote'
    local drop = msg == 'orbit-drag-drop'
    local direction = msg:match('^orbit%-swap%s+(%a+)$')
    if not balance_ws and not drop and not promote and direction ~= 'up' and direction ~= 'down'
        and direction ~= 'left' and direction ~= 'right' then return false end
    local targets, ids, workspace = ordered_targets(ctx)
    if drop then
      local gesture = current_gesture(workspace, targets, ctx.area)
      if not gesture or gesture.detached then return true end
      rearrange = nil
      local order = drop_order(gesture)
      if order then
        local indices = {}
        for i, id in ipairs(ids) do indices[id] = i end
        for destination, source in pairs(order) do
          ids[indices[gesture.tiles[destination].id]] = gesture.tiles[source].id
        end
        promotions[workspace] = nil
        State.save_order(workspace, ids)
      end
      return true
    end
    if balance_ws then
      if workspace == balance_ws then balance_divider(workspace, key) end
      return true
    end
    if not ids then return true end
    local focused
    for i, target in ipairs(targets) do
      if target.window and target.window.active then focused = i; break end
    end
    if not focused then return true end
    local best
    if promote then
      if focused ~= 1 then
        best = 1
      else
        local promotion = promotions[workspace]
        if promotion and promotion.center == target_id(targets[1]) then
          for i = 2, #targets do
            if target_id(targets[i]) == promotion.previous then best = i; break end
          end
        end
      end
    else
      best = neighbor(targets, focused, direction)
    end
    if best then
      local first_id, second_id = target_id(targets[focused]), target_id(targets[best])
      local first_index, second_index
      for i, id in ipairs(ids) do
        if id == first_id then first_index = i end
        if id == second_id then second_index = i end
      end
      if first_index and second_index then
        if rearrange and rearrange.ws == workspace then rearrange = nil end
        ids[first_index], ids[second_index] = ids[second_index], ids[first_index]
        promotions[workspace] = promote and focused ~= 1 and {center=first_id, previous=second_id} or nil
        State.save_order(workspace, ids)
      end
    end
    return true
  end,
})

o.rebind('SUPER + mouse:272', 'Move window', move_window, {mouse=true})

-- Call after Omarchy restores its toggles, which may set the global ratio.
return function()
  if store.global_pair then
    hl.config({ layout = { single_window_aspect_ratio = store.global_pair } })
  end
end
