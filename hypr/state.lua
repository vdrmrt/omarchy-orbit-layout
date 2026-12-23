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
-- the regular-file check and open. Only cold reads wait for a reply.
local dir = assert(debug.getinfo(1, 'S').source:match('^@(.*/)'))
local helper = quote(dir .. 'orbit.sh')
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

-- Read related files in one bounded process. A missing or malformed file
-- never shifts the following records. Ignore incomplete batches on timeout.
local function read_files(...)
  local paths = {...}
  local cmd = 'exec timeout 0.25 bash ' .. helper .. ' state-read'
  for _, path in ipairs(paths) do cmd = cmd .. ' ' .. quote(path) end
  local pipe = io.popen(cmd, 'r')
  if not pipe then return {} end
  local reply = pipe:read(#paths * 65538 + 1)
  pipe:close()
  local data, offset = {}, 1
  for i = 1, #paths do
    local last = reply and reply:find('\0', offset, true)
    if not last then return {} end
    if reply:sub(offset, offset) == '+' then
      local value = reply:sub(offset + 1, last - 1)
      if valid(value) then data[i] = value end
    end
    offset = last + 1
  end
  return data
end

local function first_line(data)
  if data then return data:match('^[^\n]*') end
end

function State.read_line(path)
  return first_line(read_files(path)[1])
end

-- Keep one worker per file. Newer snapshots supersede in-flight data.
-- A stale callback (including one from before a reload) cannot rename a file.
local pending, tickets = {}, {}
local warned, invalid_warned = false, false
local function start(path, job)
  local ticket = tostring(math.random(1, math.maxinteger))
  tickets[ticket] = path
  job.ticket = ticket
  job.sent = job.latest
  hl.exec_cmd('exec timeout 2 bash ' .. helper ..
    ' state-write ' .. ticket .. ' ' .. quote(base .. 'orbit') .. ' ' .. quote(job.sent))
  -- A worker may fail before it reaches hyprctl. Retry even in that case.
  hl.timer(function()
    if not tickets[ticket] then return end
    tickets[ticket] = nil
    if not warned then
      warned = true
      hl.dispatch(hl.dsp.exec_cmd("omarchy-notification-send 'Orbit' 'Could not save window positions. Retrying in the background.'"))
    end
    job.delay = math.min(job.delay * 2, 30000)
    start(path, job)
  end, {timeout = job.delay, type = 'oneshot'})
end

function State.commit(ticket, tmp)
  local path = tickets[ticket]
  if not path or not tmp:match('^%.orbit%-%w+$') then return end
  local job = pending[path]
  if job.latest ~= job.sent then
    tickets[ticket] = nil
    start(path, job)
  elseif os.rename(base .. 'orbit/' .. tmp .. '/data', path) then
    tickets[ticket], pending[path] = nil, nil
  end
end

local function write_state(path, lines)
  if not path then return end
  local contents = table.concat(lines, '\n') .. '\n'
  local job = pending[path]
  if not valid(contents) then
    if job then tickets[job.ticket], pending[path] = nil, nil end
    if not invalid_warned then
      invalid_warned = true
      hl.dispatch(hl.dsp.exec_cmd("omarchy-notification-send 'Orbit' 'Invalid or oversized window state. Keeping changes in memory only.'"))
    end
    return
  end
  if job then
    job.latest = contents
  else
    job = {latest = contents, delay = 1000}
    pending[path] = job
    start(path, job)
  end
end

local function order_path(workspace)
  if not workspace or not workspace:match('^%d+$') then return nil end
  local session = (os.getenv('HYPRLAND_INSTANCE_SIGNATURE') or 'unknown'):gsub('[^%w_%-]', '_')
  return base .. 'orbit/' .. session .. '-' .. workspace .. '.order'
end
local function parse_order(data)
  local ids = {}
  for id in each_line(data or '') do
    if id:match('^[%w_:%-]+$') then ids[#ids+1] = id end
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
  local defaults = read_files(toggle, base .. 'single-window-aspect-choice')
  local enabled = defaults[1] ~= nil
  local global_pair = ratios[first_line(defaults[2])]
  -- Existing one-line choices and unmarked width files use the empty revision.
  -- A drag writes the revision it started with. Only the matching preset can
  -- use those enabled widths, even if an old drag finishes after a reset.
  local cached_ratios, revisions = {}, {}
  local function load(ws)
    local data = read_files(order_path(ws), base .. 'orbit/aspect/' .. ws,
                            size_path(ws, 'widths'), size_path(ws, 'rows'))
    local next_line = each_line(data[2] or '')
    local pair = ratios[next_line()] or global_pair or ratios[config.aspect_ratios[1]]
    cached_ratios[ws] = pair[1] / pair[2]
    revisions[ws] = (next_line() or ''):match('^[%w%-]+$')
    local values, revision = {}, nil
    for i, kind in ipairs({'widths', 'rows'}) do
      for line in each_line(data[i+2] or '') do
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
    return parse_order(data[1])
  end

  function store.read_order(ws)
    if not ws or not ws:match('^%d+$') then return {} end
    return load(ws)
  end

  function store.center_ratio(ws)
    if not enabled then return nil end
    if not ws or not ws:match('^%d+$') then
      local pair = global_pair or ratios[config.aspect_ratios[1]]
      return pair[1] / pair[2]
    end
    if not sizes[ws] then load(ws) end
    return cached_ratios[ws]
  end

  function store.sizes(ws)
    if not ws or not ws:match('^%d+$') then return {} end
    if not sizes[ws] then load(ws) end
    return sizes[ws]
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
  local data = read_files(path)[1]
  if not data then return nil, 'unreadable workspace rule' end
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
