#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
export HOME=$tmp XDG_STATE_HOME=$tmp/.local/state HYPRLAND_INSTANCE_SIGNATURE=test
state=$XDG_STATE_HOME/omarchy
mkdir -p "$state/orbit/aspect" "$state/toggles/hypr"
luac -p hypr/shortcuts.lua
lua tests/test-orbit.lua
mkdir -p "$HOME/.config/omarchy/plugins"
ln -s "$PWD" "$HOME/.config/omarchy/plugins/io.github.vdrmrt.orbit"
lua tests/test-runtime.lua
cat > "$tmp/hyprctl" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  activeworkspace)
    id=$(cat "$HOME/active" 2>/dev/null || echo 1)
    touch "$HOME/captured"
    printf '{"id":%s,"tiledLayout":"dwindle"}' "$id" ;;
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
printf '#!/bin/sh\necho dwindle\n' > "$tmp/omarchy-hyprland-workspace-layout-default"
chmod +x "$tmp/omarchy-hyprland-workspace-layout-default"
for name in omarchy-shell omarchy-notification-send omarchy-restart-hyprctl omarchy-hyprland-toggle; do
  ln -s /usr/bin/true "$tmp/$name"
done
export PATH="$tmp:/usr/bin"
if FAIL_EVAL=1 hypr/orbit.sh cycle back; then exit 1; fi
[[ ! -e $state/workspace-layouts/1.lua ]]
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
exec 8>"$state/orbit/actions.lock"
flock -x 8
hypr/orbit.sh cycle 8>&- & queued=$!
for _ in {1..100}; do [[ -e $tmp/captured ]] && break; sleep .02; done
echo 1 > "$tmp/active"
flock -u 8
wait "$queued"
[[ $(hypr/orbit.sh current 11) == floating ]]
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
