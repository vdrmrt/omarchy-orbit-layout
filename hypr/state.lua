-- File I/O is scoped to one Hyprland configuration generation.
local State = {}
local home = os.getenv('HOME')
local state = (os.getenv('XDG_STATE_HOME') or ''):match('.+') or (home .. '/.local/state')
local base = state .. '/omarchy/'
local toggle = home .. '/.local/state/omarchy/toggles/hypr/single-window-aspect-ratio.lua'

local function quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

-- Bound the shell operation too, including a file changed to a FIFO between
-- the regular-file check and open. Only cold reads and changed state reach it.
local dir = assert(debug.getinfo(1, 'S').source:match('^@(.*/)'))
local helper = 'exec timeout 0.25 bash ' .. quote(dir .. 'orbit.sh')
local function each_line(data)
  if data:sub(-1) ~= '\n' then data = data .. '\n' end
  return data:gmatch('([^\n]*)\n')
end

local function valid(data)
  if #data > 65536 or data:find('%z') then return false end
  local count = 0
  for line in each_line(data) do
    count = count + 1
    if #line > 4096 or count > 1024 then return false end
  end
  return true
end

local function access(action, path, contents)
  if contents and not valid(contents) then return nil end
  local cmd = helper .. ' state-' .. action .. ' ' .. quote(path)
  if contents then cmd = cmd .. ' ' .. quote(contents) end
  local pipe = io.popen(cmd, 'r')
  if not pipe then return nil end
  -- Hyprland may reap the shell before pclose. Require the completion marker.
  local data = pipe:read(65538)
  pipe:close()
  if not data or data:sub(-1) ~= '\0' then return nil end
  data = data:sub(1, -2)
  if valid(data) then return data end
end

function State.read_line(path)
  local data = access('read', path)
  if data then return data:match('^[^\n]*') end
end

local function lines(path)
  return each_line(access('read', path) or '')
end

local function replace(path, contents)
  if access('write', path, contents) then return true end
  return false, 'atomic replacement failed'
end

-- Keep only the newest snapshot per file. One timer handles all failures,
-- independent of redraws. Hyprland cancels it when this Lua state unloads.
local pending, scheduled, warned = {}, false, false
local function schedule_retry(delay)
  if scheduled or not next(pending) then return end
  scheduled = true
  hl.timer(function()
    scheduled = false
    for path, contents in pairs(pending) do
      if replace(path, contents) then pending[path] = nil end
    end
    schedule_retry(math.min(delay * 2, 30000))
  end, {timeout = delay, type = 'oneshot'})
end

local function write_state(path, lines)
  if not path then return end
  local contents = table.concat(lines, '\n') .. '\n'
  local ok, err = replace(path, contents)
  if ok then
    pending[path] = nil
    return
  end
  pending[path] = contents
  schedule_retry(1000)
  if not warned then
    warned = true
    print('Orbit could not save '..path..': '..tostring(err))
    hl.dispatch(hl.dsp.exec_cmd("omarchy-notification-send 'Orbit' 'Could not save window positions. Retrying in the background.'"))
  end
end

local function order_path(workspace)
  if not workspace or not workspace:match('^%d+$') then return nil end
  local session = (os.getenv('HYPRLAND_INSTANCE_SIGNATURE') or 'unknown'):gsub('[^%w_%-]', '_')
  return base .. 'orbit/' .. session .. '-' .. workspace .. '.order'
end
function State.read_order(workspace)
  local path = order_path(workspace)
  local ids = {}
  if path then
    for id in lines(path) do
      if id:match('^[%w_:%-]+$') then ids[#ids+1] = id end
    end
  end
  return ids
end
local function size_path(ws, kind)
  return base .. 'orbit/' .. ws .. '.' .. kind
end

function State.save_order(ws, ids)
  write_state(order_path(ws), ids)
end

function State.open(config)
  local store = {}
  local sizes = {}
  local ratios = {}
  for _, name in ipairs(config.aspect_ratios) do
    local x, y = name:match('^(%d+):(%d+)$')
    ratios[name] = {tonumber(x), tonumber(y)}
  end

  -- Omarchy's toggle and aspect commands reload the Lua module. Read state
  -- once per load and lazily cache each workspace, including fallback choices.
  local enabled = State.read_line(toggle) ~= nil
  local global_pair = ratios[State.read_line(base .. 'single-window-aspect-choice')]
  -- Existing one-line choices and unmarked width files use the empty revision.
  -- A drag writes the revision it started with. Only the matching preset can
  -- use those enabled widths, even if an old drag finishes after a reset.
  local cached_ratios, revisions = {}, {}
  function store.center_ratio(workspace)
    local key = workspace or ''
    if not cached_ratios[key] then
      local pair
      if key:match('^%d+$') then
        local next_line = lines(base .. 'orbit/aspect/' .. key)
        pair = ratios[next_line()]
        revisions[key] = (next_line() or ''):match('^[%w%-]+$')
      end
      pair = pair or global_pair or ratios[config.aspect_ratios[1]]
      cached_ratios[key] = pair[1] / pair[2]
    end
    return enabled and cached_ratios[key] or nil
  end

  function store.sizes(ws)
    if not ws or not ws:match('^%d+$') then return {} end
    if sizes[ws] then return sizes[ws] end
    local values, revision = {}, nil
    for _, kind in ipairs({'widths', 'rows'}) do
      for line in lines(size_path(ws, kind)) do
        if kind == 'widths' then
          revision = line:match('^preset ([%w%-]+)$') or revision
        end
        local key, number = line:match('^([%w_]+) ([%d.]+)$')
        local v = tonumber(number)
        if v and v > 0 and v < 1 then values[key] = v end
      end
    end
    if revision ~= revisions[ws] then
      values.widths_on_left, values.widths_on_right = nil, nil
    end
    sizes[ws] = values
    return values
  end

  function store.save_sizes(ws, kind)
    local lines = {}
    if kind == 'widths' and revisions[ws] then
      lines[1] = 'preset ' .. revisions[ws]
    end
    for key, value in pairs(sizes[ws]) do
      if key:match('^' .. kind .. '_') then
        lines[#lines+1] = key .. ' ' .. string.format('%.17f', value)
      end
    end
    write_state(size_path(ws, kind), lines)
  end

  store.global_pair = enabled and global_pair or nil
  return store
end

-- Read literal Omarchy rules without executing user Lua. Keep quoted values
-- as single tokens so comments and strings cannot introduce fake calls.
local function tokens(source)
  local out, i = {}, 1
  while i <= #source do
    local ch = source:sub(i,i)
    local comment = source:sub(i,i+1) == '--'
    local start = comment and i+2 or i
    local eq, body = source:match('^%[(=*)%[()', start)
    if eq then
      local _, last = source:find(']'..eq..']', body, true)
      if not comment then out[#out+1] = 'long-string' end
      i = (last or #source) + 1
    elseif comment then
      i = source:find('\n', start, true) or #source+1
    elseif ch == '"' or ch == "'" then
      local j = i+1
      while j <= #source and source:sub(j,j) ~= ch do
        j = j + (source:sub(j,j) == '\\' and 2 or 1)
      end
      out[#out+1] = '"' .. source:sub(i+1,j-1) .. '"'
      i = j+1
    elseif ch:match('%s') then
      i = i+1
    else
      local token = source:match('^[%w_]+', i) or ch
      out[#out+1] = token
      i = i+#token
    end
  end
  return out
end

function State.read_mode(path, id)
  local data = access('read', path)
  if not data then return end
  local t = tokens(data)
  local result
  for i, token in ipairs(t) do
    if token == 'o' and t[i+1] == '.' and t[i+2] == 'workspace_mode' then
      local j = t[i+3] == '(' and i+4 or i+3
      if t[j] == '{' then
        local fields = {}
        j = j+1
        while t[j+1] == '=' and t[j+2] do
          local value = t[j+2]
          fields[t[j]] = value:match('^"([%w:]+)"$') or value:match('^%d+$')
          j = j+3
          if t[j] ~= ',' and t[j] ~= ';' then break end
          j = j+1
        end
        if t[j] == '}' then
          if id == 'default' and fields.default then result = fields.default
          elseif fields.workspace == id then result = fields.mode end
        end
      end
    end
  end
  return result
end

return State
