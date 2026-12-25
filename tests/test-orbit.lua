assert(os.getenv("HYPRLAND_INSTANCE_SIGNATURE") == "test" and os.getenv("XDG_STATE_HOME") == os.getenv("HOME").."/.local/state", "Run via bash tests/check.sh")
local geometry = assert(loadfile('hypr/geometry.lua'))
local State = dofile('hypr/state.lua')
local function load_layout(options) return geometry(options, State) end
local configured = load_layout()
local fixture = {
  center_min_width=.2, center_max_width=.8, default_width=.5, side_windows=2,
  minimum_pixels=80, bottom_height=1/3, aspect_ratios={'1:1','4:3'},
}
local layout
local press, release, super_drag, pointer, active
local events = {}
o = {rebind=function(key, _, fn, opts)
  assert(key=='SUPER + mouse:272' and opts.mouse)
  super_drag=fn
end}
hl = {
  bind=function(key, fn, opts)
    assert(key=='mouse:272' and opts.non_consuming)
    if opts.release then release=fn else press=fn end
  end,
  on=function(event, fn) events[event]=fn end,
  get_config=function() return nil end,
  get_cursor_pos=function() return pointer end,
  get_monitor_at_cursor=function() return {active_workspace=active} end,
  get_active_special_workspace=function() return nil end,
  get_workspace_windows=function() return {} end,
  layout = { register = function(name, impl) assert(name == 'orbit'); layout = impl end } }
-- Simulate delivery of a worker callback without launching Hyprland.
local stage = os.getenv('XDG_STATE_HOME')..'/omarchy/orbit/.orbit-Test/data'
local function deliver(cmd)
  local ticket, data = cmd:match(" state%-write (%d+) '[^']+' '(.*)'$")
  assert(ticket and data, cmd)
  assert(io.open(stage, 'w')):write(data):close()
  State.commit(ticket, '.orbit-Test')
  os.remove(stage)
end
hl.exec_cmd = deliver
hl.timer = function() end
local reader = State.open(fixture)
State.save_order('99', {'a', 'b'})
assert(table.concat(reader.read_order('99')) == 'ab')
local function placement(options)
  load_layout(options)
  local first_extra = 2 + 2 * options.side_windows
  for n=0,math.max(10, first_extra) do
    local ctx = { area={x=10,y=20,w=2400,h=1000}, targets={} }
    for i=1,n do
      ctx.targets[i] = { place=function(self, b) self.box=b end }
    end
    layout.recalculate(ctx)
    for i=1,n do
      local b=ctx.targets[i].box
      assert(b and b.w>0 and b.h>0 and b.x>=10 and b.y>=20 and b.x+b.w<=2410.01 and b.y+b.h<=1020.01, 'invalid box '..n..':'..i)
    end
    if n>=3 then
      assert(ctx.targets[2].box.x < ctx.targets[1].box.x)
      assert(ctx.targets[3].box.x > ctx.targets[1].box.x)
    end
    if n>=first_extra then
      assert(math.abs(ctx.targets[1].box.h - 1000*(1-options.bottom_height))<0.001)
      assert(math.abs(ctx.targets[first_extra].box.y - (20+1000*(1-options.bottom_height)))<0.001)
    end
  end
end
placement(configured)
placement(fixture)
local custom = {center_min_width=.15, center_max_width=.85, default_width=.55,
  side_windows=3, minimum_pixels=100, bottom_height=.4, aspect_ratios={'5:4','2:1'}}
placement(custom)
custom.bottom_height = 1
assert(not pcall(load_layout,custom))
custom.bottom_height = .4
custom.aspect_ratios = {'1:0'}
assert(not pcall(load_layout,custom))
print('Configured and custom placement, invalid settings passed')
load_layout(fixture)

local ctx = { area={x=0,y=0,w=2400,h=900}, targets={} }
for i=1,6 do
  ctx.targets[i] = {
    window={workspace={name='1'}, stable_id=i, active=i==1},
    place=function(self,b) self.box=b end,
  }
end
layout.recalculate(ctx)
assert(layout.layout_msg(ctx, 'orbit-swap down'))
layout.recalculate(ctx)
assert(math.abs(ctx.targets[1].box.y - 600) < 0.001)
load_layout(fixture)
layout.recalculate(ctx)
assert(math.abs(ctx.targets[1].box.y - 600) < 0.001, 'order lost on reload')
assert(layout.layout_msg(ctx, 'orbit-swap up'))
layout.recalculate(ctx)
assert(ctx.targets[1].box.y == 0)
for _, direction in ipairs({'left', 'right'}) do
  assert(layout.layout_msg(ctx, 'orbit-swap '..direction))
  layout.recalculate(ctx)
  assert((ctx.targets[1].box.x < 600) == (direction == 'left'))
end
print('Orbit swaps and order restoration passed')

-- Nonzero monitor origin, two side stacks, and three center windows.
local function workspace(name)
  local ws = {name=name, tiled_layout='lua:orbit'}
  local c = {area={x=1920,y=120,w=2000,h=1200}, targets={}}
  for i=1,7 do
    c.targets[i] = {window={workspace=ws, stable_id=i}, place=function(self,b) self.box=b end}
  end
  layout.recalculate(c)
  return c
end
local function move(c,x,y,dx,dy)
  active = c.targets[1].window.workspace
  pointer = {x=x,y=y}
  press()
  pointer = {x=x+dx,y=y+dy}
  layout.recalculate(c)
  release()
  pointer = {x=0,y=0}
  layout.recalculate(c)
end
local function near(a,b) assert(math.abs(a-b)<0.001, a..' vs '..b) end
local c = workspace('11')
local t = c.targets
move(c,2420,240,100,0)
near(t[2].box.w,600)
near(t[3].box.w,500)
move(c,3420,240,-120,0)
near(t[2].box.w,600)
near(t[3].box.w,620)
near(t[1].box.w,780)
move(c,2120,720,0,-80)
near(t[2].box.h,520)
near(t[4].box.h,680)
near(t[3].box.h,600)
move(c,3500,720,0,100)
near(t[5].box.h,500)
move(c,2800,920,0,-100)
near(t[1].box.h,700)
near(t[6].box.h,300)
move(c,2800,1120,0,40)
near(t[6].box.h,340)
near(t[7].box.h,160)
move(c,2800,420,300,300)
near(t[1].box.w,780)
near(t[1].box.h,700)
load_layout(fixture)
local other = workspace('12').targets
near(other[2].box.w,500)
near(other[1].box.h,800)
layout.recalculate(c)
near(t[1].box.w,780)
near(t[1].box.h,700)
near(t[7].box.h,160)
move(c,2520,240,9999,0)
near(t[1].box.w,400)
near(t[3].box.w,620)
print('Independent border resizing, limits, reload and workspace isolation passed')

local promoted = workspace('51')
local pt = promoted.targets
pt[4].window.active = true
local center_box, side_box = pt[1].box, pt[4].box
assert(layout.layout_msg(promoted, 'orbit-promote'))
layout.recalculate(promoted)
near(pt[4].box.x, center_box.x)
near(pt[4].box.w, center_box.w)
near(pt[1].box.x, side_box.x)
near(pt[1].box.y, side_box.y)
assert(layout.layout_msg(promoted, 'orbit-promote'))
layout.recalculate(promoted)
near(pt[4].box.x, side_box.x)
near(pt[1].box.x, center_box.x)
assert(layout.layout_msg(promoted, 'orbit-promote'))
load_layout(fixture)
layout.recalculate(promoted)
near(pt[4].box.x, center_box.x)
assert(layout.layout_msg(promoted, 'orbit-promote'))
layout.recalculate(promoted)
near(pt[4].box.x, center_box.x)
print('Promotion swaps with the top center, reverses and persists its order')

local balanced = workspace('52')
local bt = balanced.targets
local click_timeout
hl.timer = function(callback, opts)
  if opts.timeout == 400 then click_timeout = callback end
end
hl.get_active_workspace = function() return active end
hl.dsp = {layout=function(msg) return msg end}
hl.dispatch = function(msg)
  assert(layout.layout_msg(balanced, msg))
  layout.recalculate(balanced)
end
local function click(x, y)
  pointer = {x=x, y=y}
  press()
  release()
end
move(balanced,2420,240,100,0)
click(2520,240)
near(bt[2].box.w,600)
click_timeout()
click(2520,240)
near(bt[2].box.w,600)
click(2520,300)
near(bt[2].box.w,600)
click(2520,300)
near(bt[2].box.w,550)
near(bt[3].box.w,550)
near(bt[1].box.w,900)

move(balanced,2750,920,0,-100)
move(balanced,2750,1120,0,40)
local center_height = bt[1].box.h
local rows_height = bt[6].box.h + bt[7].box.h
click(2750,1160)
move(balanced,2750,1160,0,-20)
near(bt[7].box.h,180)
click(2750,1140)
click(2750,1140)
near(bt[6].box.h,rows_height/2)
near(bt[7].box.h,rows_height/2)
near(bt[1].box.h,center_height)
near(bt[2].box.h,600)
load_layout(fixture)
layout.recalculate(balanced)
near(bt[2].box.w,550)
near(bt[6].box.h,rows_height/2)
hl.timer = function() end
print('Double-click balances columns and adjacent rows, ignoring slow clicks and drags')

local rearranged = workspace('53')
local rt = table.move(rearranged.targets, 1, #rearranged.targets, 1, {})
local live_windows = {}
for i, target in ipairs(rt) do live_windows[i] = target.window end
hl.get_workspace_windows = function() return live_windows end
local frame
hl.timer = function(callback, opts)
  if opts.timeout == 32 then frame = callback end
end
local native_drag = {}
local picked, lifted, held
hl.dsp.window = {drag=function() return native_drag end}
hl.dispatch = function(msg)
  if msg == native_drag then
    held = not held
    if held and picked then
      for i, target in ipairs(rearranged.targets) do
        if target == picked then lifted = table.remove(rearranged.targets, i); break end
      end
    elseif not held and lifted then
      table.insert(rearranged.targets, lifted)
      lifted = nil
    end
    layout.recalculate(rearranged)
    return {ok=true, request_release=held}
  end
  assert(layout.layout_msg(rearranged, msg))
  layout.recalculate(rearranged)
end
active = rt[1].window.workspace
local function grab(t)
  pointer = {x=t.box.x+t.box.w/2, y=t.box.y+t.box.h/2}
  picked = t
  assert(super_drag().request_release)
end
grab(rt[3])
pointer = {x=2600,y=350}
local floating_box = {x=2530,y=320,w=500,h=600}
lifted.box = floating_box
frame()
assert(rt[3].box == floating_box, 'Orbit moved the window during native drag')
near(rt[1].box.x,3420)
assert(reader.read_order('53')[1]=='1', 'preview saved the order')
super_drag()
assert(reader.read_order('53')[1]=='3', 'drop did not save the order')

grab(rt[5])
pointer = {x=2100,y=145}
frame()
near(rt[2].box.y,720)
near(rt[4].box.x,3420)
super_drag()
load_layout(fixture)
layout.recalculate(rearranged)
near(rt[5].box.y,120)
near(rt[2].box.y,720)

grab(rt[5])
pointer = {x=2100,y=1300}
frame()
near(rt[2].box.y,120)
pointer = {x=1800,y=150}
super_drag()
near(rt[5].box.y,120)

grab(rt[5])
pointer = {x=2600,y=350}
frame()
near(rt[3].box.x,1920)
local original_workspace = active
active = {name='54',tiled_layout='lua:orbit'}
events['workspace.active']()
active = original_workspace
events['workspace.active']()
super_drag()
near(rt[5].box.x,1920)
assert(table.concat(reader.read_order('53'), ',') == '3,5,1,2,4,6,7')

picked = nil
pointer = {x=2100,y=350}
assert(super_drag().request_release)
pointer = {x=2600,y=350}
super_drag()
assert(table.concat(reader.read_order('53'), ',') == '3,5,1,2,4,6,7')

local native_calls = 0
hl.dispatch = function(msg)
  assert(msg == native_drag)
  native_calls = native_calls + 1
  return {ok=true, request_release=native_calls % 2 == 1}
end
active = {name='54',tiled_layout='dwindle'}
assert(super_drag().request_release)
active = original_workspace
assert(not super_drag().request_release)
assert(native_calls == 2, 'native drag must end even when focus moves to Orbit')

pointer = {x=2100,y=350}
hl.get_workspace_windows = function()
  return {{floating=true, at={x=2000,y=300}, size={x=200,y=200}}}
end
assert(super_drag().request_release)
hl.get_workspace_windows = function() return {} end
assert(not super_drag().request_release)
assert(native_calls == 4, 'floating windows on Orbit must use the native drag')
hl.timer = function() end
print('Super drag previews, swaps, insertion, cancellation and native fallback passed')

-- Exercise long sessions and a reload where the first target arrives alone.
local state = os.getenv('XDG_STATE_HOME')..'/omarchy/'
local order = state..'orbit/test-1.order'
load_layout(fixture)
ctx.targets[1].window.active=true
for i=1,1000 do
  ctx.targets[3].window.stable_id = i+10
  layout.recalculate(ctx)
end
assert(layout.layout_msg(ctx,'orbit-swap down'))
local saved = {}
for id in io.lines(order) do saved[#saved+1]=id end
assert(#saved == #ctx.targets, 'closed windows retained')
local live = {}
for _, t in ipairs(ctx.targets) do live[#live+1]=t.window end
hl.get_workspace_windows=function() return live end
load_layout(fixture)
layout.recalculate({area=ctx.area, targets={ctx.targets[1]}})
layout.recalculate(ctx)
near(ctx.targets[1].box.y,600)
hl.get_workspace_windows=function() return {} end

-- A swapped window leaves and returns at the end of the layout. Reloading
-- must preserve the new order, including a replacement at equal count.
local moved = workspace('24')
local windows = moved.targets
windows[2].window.active = true
assert(layout.layout_msg(moved, 'orbit-swap right'))
local returning = table.remove(windows, 2)
layout.recalculate(moved)
table.insert(windows, returning)
layout.recalculate(moved)
assert(table.concat(reader.read_order('24'), ',') == '1,3,4,5,6,7,2')
load_layout(fixture)
layout.recalculate(moved)
near(windows[1].box.x, 2420)
windows[2].window.stable_id = 99
layout.recalculate(moved)
assert(table.concat(reader.read_order('24'), ',') == '1,4,5,6,7,2,99')
print('Window order after moving between workspaces passed')

-- Once enabled, the aspect preset must be read only on first placement.
local toggle = state..'toggles/hypr/single-window-aspect-ratio.lua'
assert(io.open(toggle,'w')):close()
local open, reads = io.popen, 0
io.popen = function(...)
  reads = reads + 1
  return open(...)
end
load_layout(fixture)
local warm = workspace('22')
assert(reads == 2, 'expected one global and one workspace state read')
io.popen=function() error('unexpected state read during recalculate') end
for i=1,100 do layout.recalculate(warm) end
io.popen=open
os.remove(toggle)

-- An atomic replacement failure leaves the last good split in place.
local notified = 0
hl.dsp={exec_cmd=function(cmd) return cmd end, layout=function(msg) return msg end}
hl.dispatch=function() notified=notified+1 end
load_layout(fixture)
local failed = workspace('23')
local timers, commands = {}, {}
hl.timer = function(callback, opts)
  assert(opts.type == 'oneshot')
  table.insert(timers, {run=callback, delay=opts.timeout})
end
hl.exec_cmd = function(command) table.insert(commands, command) end
local function tick(expected)
  local current = timers
  timers = {}
  for _,timer in ipairs(current) do
    assert(timer.delay == expected)
    timer.run()
  end
end
move(failed,2420,240,40,0)
move(failed,2460,240,40,0)
local returning = table.remove(failed.targets, 2)
layout.recalculate(failed)
table.insert(failed.targets, returning)
layout.recalculate(failed)
assert(#commands==2 and #timers==2 and notified==0)
assert(table.concat(reader.read_order('23'), ',') == '1,2,3,4,5,6,7')
for _, delay in ipairs({1000,2000,4000,8000,16000,30000}) do
  assert(#timers==2)
  tick(delay)
end
assert(notified==1)
for i=#commands,1,-1 do deliver(commands[i]) end
tick(30000)
assert(#timers==0)
assert(table.concat(reader.read_order('23'), ',') == '1,3,4,5,6,7,2')
load_layout(fixture)
layout.recalculate(failed)
near(failed.targets[1].box.x, 2500)

-- Only the newest snapshot can commit. Invalid data cancels any older
-- worker without arming another retry, and a valid later save still works.
commands = {}
State.save_order('23', {'old'})
State.save_order('23', {'new'})
assert(#commands==1)
deliver(commands[1])
assert(#commands==2 and reader.read_order('23')[1]=='1')
deliver(commands[2])
assert(reader.read_order('23')[1]=='new')
State.save_order('23', {'obsolete'})
State.save_order('23', {('x'):rep(4097)})
deliver(commands[3])
tick(1000)
assert(#commands==3 and #timers==0 and notified==2)
assert(reader.read_order('23')[1]=='new')
hl.exec_cmd = deliver
hl.timer = function() end
State.save_order('23', {'valid'})
assert(reader.read_order('23')[1]=='valid')
print('Window history, staged reload, cache and persistence retry passed')

-- A portrait display used to favor the opposite side over the center.
load_layout(fixture)
local portrait = workspace('31')
portrait.area = {x=0,y=0,w=1080,h=1920}
portrait.targets[7],portrait.targets[6]=nil,nil
local pt=portrait.targets
pt[4].window.active=true
layout.recalculate(portrait)
assert(layout.layout_msg(portrait,'orbit-swap right'))
layout.recalculate(portrait)
near(pt[4].box.x,270)
assert(layout.layout_msg(portrait,'orbit-swap up'))
layout.recalculate(portrait)
near(pt[4].box.x,270)
move(portrait,950,960,0,-300)
assert(layout.layout_msg(portrait,'orbit-swap right'))
layout.recalculate(portrait)
near(pt[4].box.x,810)
near(pt[4].box.y,660)

-- A saved left edge forces the right edge to clamp after changing screens.
-- Pulling left must leave the visible right divider exactly where it was.
assert(io.open(toggle,'w')):close()
load_layout(fixture)
assert(io.open(state..'orbit/32.widths','w')):write('widths_on_left 0.6\n'):close()
local screen=workspace('32')
screen.area={x=0,y=0,w=1200,h=1000}
layout.recalculate(screen)
near(screen.targets[2].box.w,720)
screen.area.w=3000
layout.recalculate(screen)
near(screen.targets[3].box.w,600)
move(screen,1800,400,-100,0)
near(screen.targets[2].box.w,1700)
near(screen.targets[3].box.w,600)
load_layout(fixture)
layout.recalculate(screen)
near(screen.targets[3].box.w,600)
os.remove(toggle)
print('Adjacent swaps and independent resizing after monitor changes passed')

-- A preset issued between pointer down and release wins over the old
-- drag, even if the user later cycles back to the same ratio.
local choice = state..'orbit/aspect/44'
local function preset(revision)
  assert(io.open(choice,'w')):write('1:1\n',revision,'\n'):close()
end
assert(io.open(toggle,'w')):close()
preset('first')
assert(io.open(state..'orbit/44.widths','w')):write('widths_off_left 0.3\n'):close()
load_layout(fixture)
local race=workspace('44')
local function left() return race.targets[2].box.w end
near(left(),400)
active=race.targets[1].window.workspace
pointer={x=2320,y=240}
press()
pointer.x=2410
layout.recalculate(race)
near(left(),490)
preset('second')
release()
load_layout(fixture)
layout.recalculate(race)
near(left(),400)
move(race,2320,240,50,0)
load_layout(fixture)
layout.recalculate(race)
near(left(),450)
os.remove(toggle)
load_layout(fixture)
layout.recalculate(race)
near(left(),600)
print('Late mouse release, current preset and disabled widths passed')

local commands = {}
o = {bind=function(key,desc,fn) commands[key]=fn end}
o.rebind=o.bind
hl.get_active_workspace=function() return {id=11} end
local dispatched
hl.dispatch=function(cmd) dispatched=cmd end
dofile('hypr/shortcuts.lua')
for key, action in pairs({['SUPER + L']='cycle',['SUPER + ALT + L']='cycle back',
    ['SUPER + CTRL + SHIFT + BACKSPACE']='aspect'}) do
  commands[key]()
  assert(dispatched:find('--workspace 11 '..action,1,true))
end
local focused = {workspace={tiled_layout='lua:orbit'}}
hl.get_active_window = function() return focused end
local promote = commands['SUPER + ALT + C']
promote()
assert(dispatched == 'orbit-promote')
dispatched = nil
focused.floating = true
promote()
assert(not dispatched)
focused.floating = false
focused.workspace.tiled_layout = 'dwindle'
promote()
assert(not dispatched)
