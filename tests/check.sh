#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
export HOME=$tmp XDG_STATE_HOME=$tmp/.local/state HYPRLAND_INSTANCE_SIGNATURE=test
state=$XDG_STATE_HOME/omarchy
mkdir -p "$state/orbit/aspect" "$state/toggles/hypr"
luac -p hypr/shortcuts.lua
# The old temporary and lock names must never redirect writes.
printf 'untouched\n' > "$tmp/sentinel"
ln -s "$tmp/sentinel" "$state/orbit/test-99.order.tmp"
ln -s "$tmp/sentinel" "$state/orbit/actions.lock"
ln -s "$tmp/sentinel" "$state/orbit/test-99.order"
mkfifo "$state/orbit/test-98.order" "$state/orbit/98.widths" "$state/orbit/aspect/98"
timeout 5 lua - <<'LUA'
local state = dofile('hypr/state.lua')
local path = os.getenv('XDG_STATE_HOME') .. '/omarchy/orbit/test-99.order'
local store = state.open(dofile('hypr/geometry.lua'))
assert(#store.read_order('99') == 0)
assert(#store.read_order('98') == 0)
store.center_ratio('98')
assert(not next(store.sizes('98')))
assert(os.remove(path))
local full = (('x'):rep(63)..'\n'):rep(1024)
assert(io.open(path, 'w')):write(full):close()
assert(#store.read_order('99') == 1024)
for _,data in ipairs({'x\n' .. ('y'):rep(4097), ('x\n'):rep(1025), 'x'..full, 'x\n\0'}) do
  assert(io.open(path, 'w')):write(data):close()
  assert(#store.read_order('99') == 0)
end
LUA
[[ ! -L $state/orbit/test-99.order && -L $state/orbit/test-99.order.tmp ]]
[[ $(<"$tmp/sentinel") == untouched ]]
# Check the actual shell worker stages a private file and always cleans up.
mkdir "$state/orbit/.orbit-Test"
cat > "$tmp/hyprctl" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ $1 == eval && $2 =~ [.]orbit-[[:alnum:]]+ ]]
file=${BASH_REMATCH[0]}/data
[[ -f $file && ! -L $file && $(<"$file") == sample ]]
touch "$HOME/worker-ran"
STUB
chmod +x "$tmp/hyprctl"
PATH="$tmp:$PATH" bash hypr/orbit.sh state-write 123 "$state/orbit" sample
[[ -e $tmp/worker-ran ]]
[[ $(find "$state/orbit" -name '.orbit-*' -printf '%f') == .orbit-Test ]]
echo 'Exclusive state writes and bounded regular-file reads passed'
ln -sf "$tmp/sentinel" "$state/orbit/test-99.order"
lua tests/test-orbit.lua
[[ ! -L $state/orbit/test-99.order && $(<"$tmp/sentinel") == untouched ]]
mkdir -p "$HOME/.config/omarchy/plugins"
ln -s "$PWD" "$HOME/.config/omarchy/plugins/io.github.vdrmrt.orbit"
lua tests/test-runtime.lua
cat > "$tmp/hyprctl" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  instances) cat "$HOME/instances" ;;
  activeworkspace)
    id=$(cat "$HOME/active" 2>/dev/null || echo 1)
    touch "$HOME/captured"
    printf '{"id":%s,"tiledLayout":"dwindle"}' "$id" ;;
  getoption) echo '{"str":"dwindle"}' ;;
  workspaces)
    mode=$(cat "$HOME/live" 2>/dev/null || echo dwindle)
    printf '[{"id":1,"tiledLayout":"%s"}]\n' "$mode" ;;
  plugin) echo '[{"name":"hyprbars"}]' ;;
  eval)
    sleep "${ORBIT_TEST_DELAY:-0}"
    if [[ -n ${FAIL_EVAL:-} ]]; then echo rejected; exit; fi
    if [[ $2 == assert*orbit_reload_pending* ]]; then
      if [[ -n ${FAIL_ACTIVATION:-} ]]; then exit 7; fi
      if [[ -e $HOME/starting ]]; then rm "$HOME/starting"; exit 7; fi
    elif [[ $2 == 'o.workspace_mode('* && $2 == *'workspace = "1"'* ]]; then
      mode=$(sed -n 's/.*mode = "\([a-z:]*\)".*/\1/p' <<< "$2")
      [[ $mode == floating ]] || echo "$mode" > "$HOME/live"
    fi
    echo ok ;;
  configerrors)
    if [[ -f $HOME/invalid ]]; then echo "simulated Lua error"; fi ;;
  reload)
    echo reload >> "$HOME/reloads"
    if [[ -n ${BAD_CONFIG:-} ]]; then
      if [[ -f $HOME/invalid ]]; then rm "$HOME/invalid"; else touch "$HOME/invalid"; fi
    fi
    echo ok
    sleep "${ORBIT_TEST_DELAY:-0}"
    [[ -z ${FAIL_RELOAD:-} ]] || exit 1 ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$tmp/hyprctl"
for name in omarchy-shell omarchy-notification-send omarchy-restart-hyprctl omarchy-hyprland-toggle; do
  ln -s /usr/bin/true "$tmp/$name"
done
export PATH="$tmp:/usr/bin"
# Only old order files belonging to confirmed inactive sessions are disposable.
(
  hash=0123456789abcdef0123456789abcdef01234567
  export HYPRLAND_INSTANCE_SIGNATURE=${hash}_101_1
  other=${hash}_102_2
  old=${hash}_103_3
  cd "$state/orbit"
  keep=("$HYPRLAND_INSTANCE_SIGNATURE-1.order" "$other-2.order" custom.order 3.widths 3.rows aspect/3)
  touch -d '9 days ago' "${keep[@]}" "$old-3.order"
  touch "$old-4.order"
  ln -s "$old-4.order" "$old-5.order"
  cd - >/dev/null
  for invalid in '[]' 'invalid' '[{"instance":"other"}]' '[{"instance":"'"$HYPRLAND_INSTANCE_SIGNATURE"'"},{}]'; do
    echo "$invalid" > "$HOME/instances"
    hypr/orbit.sh cleanup-orders 2>/dev/null
    [[ -f $state/orbit/$old-3.order ]]
  done
  printf '[{"instance":"%s"},{"instance":"%s"}]\n' "$HYPRLAND_INSTANCE_SIGNATURE" "$other" > "$HOME/instances"
  hypr/orbit.sh cleanup-orders
  cd "$state/orbit"
  [[ ! -e $old-3.order && -f $old-4.order && -L $old-5.order ]]
  for file in "${keep[@]}"; do [[ -f $file ]]; done
)
echo 'Inactive session cleanup and active session protection passed'
if FAIL_EVAL=1 hypr/orbit.sh cycle back; then exit 1; fi
[[ ! -e $state/workspace-layouts/1.lua ]]
mkdir -p "$state/workspace-layouts"
rule="$state/workspace-layouts/1.lua"
cat > "$rule" <<'LUA'
-- o.workspace_mode({ workspace = "1", mode = "floating" })
--[=[ o.workspace_mode({workspace=1, mode="floating"}) ]=]
local example = [[o.workspace_mode({workspace=1, mode="floating"})]]
local text = 'o.workspace_mode({workspace=1, mode="floating"})'
o.workspace_mode({workspace=2, mode="floating"})
error("the mode reader must never execute user code")
LUA
[[ $(hypr/orbit.sh current 1) == dwindle ]]
cat >> "$rule" <<'LUA'
o.workspace_mode({
  mode='floating', -- the underlying tiled layout is still Dwindle
  workspace='1',
})
LUA
[[ $(hypr/orbit.sh current 1) == floating ]]
echo "o.workspace_mode{workspace=1;mode='dwindle'}" >> "$rule"
[[ $(hypr/orbit.sh current 1) == dwindle ]]
rm "$rule"
echo "o.workspace_mode({default='floating'})" > "$state/workspace-layouts/default.lua"
[[ $(hypr/orbit.sh current 1) == floating ]]
rm "$state/workspace-layouts/default.lua"
echo 'Comments, strings, literal workspace rules and defaults passed'
for expected in floating scrolling orbit dwindle; do
  hypr/orbit.sh cycle
  [[ $(hypr/orbit.sh current 1) == "$expected" ]]
done
for expected in orbit scrolling floating dwindle; do
  hypr/orbit.sh cycle back
  [[ $(hypr/orbit.sh current) == "$expected" ]]
done
hypr/orbit.sh cycle back
hypr/orbit.sh aspect
[[ ! -e $state/orbit/aspect/1 ]]
touch "$state/toggles/hypr/single-window-aspect-ratio.lua"
touch "$state/orbit/1.rows"
printf 'widths_on_left 0.3\nwidths_off_right 0.7\n' > "$state/orbit/1.widths"
lua -e 'local a=dofile("hypr/geometry.lua").aspect_ratios; for i=1,#a do print(a[i%#a+1]) end' > "$tmp/ratios"
test -s "$tmp/ratios"
while read -r ratio; do
  hypr/orbit.sh aspect
  [[ $(head -1 "$state/orbit/aspect/1") == "$ratio" ]]
  [[ -n $(sed -n 2p "$state/orbit/aspect/1") ]]
  [[ $(tail -1 "$state/orbit/1.widths") == "widths_off_right 0.7" && -e $state/orbit/1.rows && -s $state/orbit/11.widths ]]
done < "$tmp/ratios"
[[ ! -e $state/single-window-aspect-choice ]]
hypr/orbit.sh cycle
hypr/orbit.sh aspect
[[ $(cat "$state/single-window-aspect-choice") == "$(head -1 "$tmp/ratios")" ]]
echo 'Layout cycles and aspect state passed'
# Two overlapping keyboard/bar commands should advance exactly twice.
export ORBIT_TEST_DELAY=0.1
pair() {
  local first second
  hypr/orbit.sh "$1" & first=$!
  hypr/orbit.sh "$1" & second=$!
  wait "$first"
  wait "$second"
}
pair cycle
[[ $(hypr/orbit.sh current) == scrolling ]]
hypr/orbit.sh cycle
[[ $(hypr/orbit.sh current) == orbit ]]
pair aspect
[[ $(head -1 "$state/orbit/aspect/1") == "$(sed -n '2p' "$tmp/ratios" | grep . || head -1 "$tmp/ratios")" ]]
unset ORBIT_TEST_DELAY

# A rejected mode change must restore the old rule, even when switching
# to the default would normally delete the file.
cp "$state/workspace-layouts/1.lua" "$tmp/mode"
if FAIL_EVAL=1 hypr/orbit.sh cycle; then exit 1; fi
cmp "$tmp/mode" "$state/workspace-layouts/1.lua"
printf 'widths_on_right 0.6\nwidths_off_left 0.1\n' > "$state/orbit/1.widths"
cp "$state/orbit/1.widths" "$tmp/widths"
cp "$state/orbit/aspect/1" "$tmp/aspect"
if FAIL_RELOAD=1 hypr/orbit.sh aspect; then exit 1; fi
cmp "$tmp/widths" "$state/orbit/1.widths"
cmp "$tmp/aspect" "$state/orbit/aspect/1"

# The widget must reflect the actual layout while activation is pending.
echo dwindle > "$tmp/live"
[[ $(hypr/orbit.sh current 1) == dwindle ]]
# If a persisted Orbit rule cannot be read, never fall back to a global edit.
cp "$state/single-window-aspect-choice" "$tmp/before-aspect"
cp "$rule" "$tmp/before-rule"
printf -- '--%04100d\n' 0 >> "$rule"
if hypr/orbit.sh aspect; then exit 1; fi
cmp "$tmp/before-aspect" "$state/single-window-aspect-choice"
mv "$rule" "$state/workspace-layouts/default.lua"
if hypr/orbit.sh aspect; then exit 1; fi
cmp "$tmp/before-aspect" "$state/single-window-aspect-choice"
rm "$state/workspace-layouts/default.lua"
echo 'o.workspace_mode({workspace=1, mode=computed_mode})' > "$rule"
if hypr/orbit.sh aspect; then exit 1; fi
cmp "$tmp/before-aspect" "$state/single-window-aspect-choice"
cp "$tmp/before-rule" "$rule"
echo 'Unreadable workspace and default rules leave the global preset alone'
cp "$state/single-window-aspect-choice" "$tmp/global"
if hypr/orbit.sh aspect; then exit 1; fi
cmp "$tmp/global" "$state/single-window-aspect-choice"
cmp "$tmp/aspect" "$state/orbit/aspect/1"
echo lua:orbit > "$tmp/live"
[[ $(hypr/orbit.sh current 1) == orbit ]]
: > "$tmp/reloads"
if FAIL_ACTIVATION=1 hypr/orbit.sh aspect; then exit 1; fi
cmp "$tmp/aspect" "$state/orbit/aspect/1"
[[ $(wc -l < "$tmp/reloads") == 2 ]]
touch "$tmp/starting"
hypr/orbit.sh aspect
[[ ! -e $tmp/starting ]]
cp "$tmp/aspect" "$state/orbit/aspect/1"
echo 'Live layout, delayed activation and failed reactivation rollback passed'

# A successful IPC request can report Lua errors. Restore and reload again.
: > "$tmp/reloads"
if BAD_CONFIG=1 hypr/orbit.sh aspect 2>"$tmp/error"; then exit 1; fi
grep -q 'simulated Lua error' "$tmp/error"
[[ $(wc -l < "$tmp/reloads") == 2 && ! -e $tmp/invalid ]]
cmp "$tmp/widths" "$state/orbit/1.widths"
cmp "$tmp/aspect" "$state/orbit/aspect/1"

# Test a real lock wait with a focus change and a second workspace.
echo 11 > "$tmp/active"
rm "$tmp/captured"
exec 8<"$state/orbit"
flock -x 8
hypr/orbit.sh cycle 8>&- & queued=$!
for _ in {1..100}; do [[ -e $tmp/captured ]] && break; sleep .02; done
echo 1 > "$tmp/active"
flock -u 8
wait "$queued"
[[ $(hypr/orbit.sh current 11) == floating ]]
[[ -L $state/orbit/actions.lock && $(<"$tmp/sentinel") == untouched ]]
cmp "$tmp/mode" "$state/workspace-layouts/1.lua"
hypr/orbit.sh --workspace 11 cycle
[[ $(hypr/orbit.sh current 11) == scrolling ]]

# Multi-line custom rules survive the switch in a separate recovery copy.
printf '%s\n' 'o.workspace_mode({ workspace = "31", mode = "master" })' \
  'hl.workspace_rule({ workspace = "31", layout = "master" })' > "$tmp/custom"
cp "$tmp/custom" "$state/workspace-layouts/31.lua"
hypr/orbit.sh --workspace 31 cycle
cmp "$tmp/custom" "$state/orbit/backups/custom"/31.*.lua
[[ $(hypr/orbit.sh current 31) == dwindle ]]
echo 'Queued focus, custom rule backups, Lua error recovery passed'

# Fail the atomic preset replacement. Allow the backup restore.
cat > "$tmp/mv" <<'STUB'
#!/usr/bin/env bash
if [[ $4 == */aspect/1 && $3 != *.backup ]]; then exit 1; fi
exec /usr/bin/mv "$@"
STUB
chmod +x "$tmp/mv"
if hypr/orbit.sh aspect; then exit 1; fi
cmp "$tmp/widths" "$state/orbit/1.widths"
cmp "$tmp/aspect" "$state/orbit/aspect/1"
[[ -z $(find "$state" -name '*.backup' -print -quit) ]]
echo 'Concurrent layout and aspect actions, failed writes, eval and reload rollback passed'

# Drive the actual service with fake Hyprland IPC. Deliver the cleanup event
# later than the former three-second timeout and check the service stops retrying.
if command -v quickshell >/dev/null; then
  mkdir "$tmp/service"
  cp Service.qml "$tmp/service/"
  cat > "$tmp/service/shell.qml" <<'QML'
import QtQuick
import Quickshell

ShellRoot {
  Service {
    id: service
    onPhaseChanged: {
      if (phase === "waitingRetry") retry.start()
      if (phase === "cleanup") delayed.start()
    }
  }
  Timer { id: retry; interval: 100; onTriggered: service.reloaded() }
  Timer {
    id: delayed
    interval: 3500
    onTriggered: {
      service.reloaded()
      if (service.phase === "inactive") console.log("CLEANUP_COMPLETE")
      Qt.quit()
    }
  }
}
QML
  : > "$tmp/reloads"
  if ! QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software FAIL_EVAL=1 \
    timeout 12 quickshell -p "$tmp/service" --no-color >"$tmp/service.log" 2>&1; then
    cat "$tmp/service.log"
    exit 1
  fi
  grep -q CLEANUP_COMPLETE "$tmp/service.log"
  [[ $(wc -l < "$tmp/reloads") == 2 ]]
  echo 'Delayed cleanup stopped after one retry'
fi
