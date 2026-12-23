#!/usr/bin/env bash
set -euo pipefail

state="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
layouts="$state/workspace-layouts"
toggle="$HOME/.local/state/omarchy/toggles/hypr/single-window-aspect-ratio.lua"
# The widget and bindings capture the target at input time. Standalone
# invocations take a snapshot before waiting for another operation.
id=
if [[ ${1:-} == --workspace ]]; then
  id=${2:?workspace required}
  shift 2
fi
action=${1:-current}
if [[ $action == current && -n ${2:-} ]]; then id=$2; fi
if [[ -z $id ]]; then
  id=$(hyprctl activeworkspace -j | jq -er '.id')
fi
[[ $id =~ ^[1-9][0-9]*$ ]] || exit 2

# The bar and keyboard can launch overlapping commands. Lock before reading
# the current mode, and release before any shell refresh or notification.
declare -a paths=() backups=()
committed=0
reload_started=0
failure='Could not apply or save the workspace change.'

config_clean() {
  local errors
  errors=$(hyprctl configerrors) || return 1
  if [[ -n ${errors//[[:space:]]/} ]]; then
    printf '%s\n' "$errors" >&2
    return 1
  fi
}

# Wait for the service in the new Lua state. A successful reload request
# can return before Hyprland has even discarded the previous registration.
reload_runtime() {
  local attempt reply actual
  [[ $(hyprctl eval 'o.orbit_reload_pending = true') == ok ]] || return 1
  reload_checked || return 1
  for attempt in {1..50}; do
    reply=$(hyprctl eval 'assert(o.orbit_available and not o.orbit_reload_pending)' 2>/dev/null) || reply=
    if [[ $reply == ok ]]; then
      config_clean || return 1
      if [[ $current != orbit ]]; then return 0; fi
      actual=$(live_layout) || return 1
      # Focus may have moved and the target may have closed during reload.
      if [[ -z $actual || $actual == lua:orbit ]]; then return 0; fi
    fi
    sleep .05
  done
  failure='Orbit did not reactivate. Restoring the previous aspect setting.'
  return 1
}

reload_checked() {
  local reply
  reply=$(hyprctl reload) || return 1
  [[ $reply == ok ]] && config_clean
}

finish_change() {
  local result=$? i failed=0
  trap - EXIT
  set +e
  for ((i=${#paths[@]}-1; i>=0; i--)); do
    if (( committed )); then
      if [[ -n ${backups[i]} ]]; then rm -f -- "${backups[i]}"; fi
    elif [[ -n ${backups[i]} ]]; then
      mv -fT -- "${backups[i]}" "${paths[i]}" || failed=1
    else
      rm -f -- "${paths[i]}" || failed=1
    fi
  done
  # A successful IPC request can still leave Lua configuration errors.
  # Reapply the restored files if a reload had already started.
  if (( !committed && reload_started && !failed )); then
    if ! reload_checked; then
      failure='Saved settings restored. Hyprland still reports a reload problem. Check hyprctl configerrors.'
    fi
  fi
  exec 9>&-
  if (( failed )); then
    omarchy-notification-send 'Orbit' 'Could not restore workspace state. Check the .backup files.'
    exit 1
  elif (( result && !committed )); then
    omarchy-notification-send Orbit "$failure"
  fi
  exit "$result"
}

# Backups live next to their originals, so restoration is an atomic rename.
remember() {
  local path=$1 backup=''
  if [[ -e $path ]]; then
    [[ -f $path && ! -L $path ]] || return 1
    backup=$(mktemp "$path.XXXXXX.backup")
    if ! cp -p -- "$path" "$backup"; then
      rm -f -- "$backup"
      return 1
    fi
  fi
  paths+=("$path")
  backups+=("$backup")
}

commit() {
  committed=1
  flock -u 9
}

if [[ $action == cycle || $action == aspect ]]; then
  trap finish_change EXIT
  mkdir -p "$state/orbit"
  exec 9>"$state/orbit/actions.lock"
  flock -x 9
elif [[ $action == current && -f $state/orbit/actions.lock ]]; then
  # The bar should never see an uncommitted mode during a failed update.
  exec 9<"$state/orbit/actions.lock"
  flock -s 9
fi

# Re-read this workspace's layout under the lock, even if focus changed.
live_layout() {
  hyprctl workspaces -j | jq -r --argjson id "$id" 'first(.[] | select(.id == $id) | .tiledLayout) // ""'
}
tiled=$(live_layout)
mode_file="$layouts/$id.lua"
# Floating can have a tiled layout underneath it. Omarchy's own parser
# only accepts letters and therefore misses the colon in lua:orbit.
current=
if [[ -f $mode_file ]]; then
  current=$(sed -n 's/.*mode = "\([a-z:]*\)".*/\1/p' "$mode_file")
fi
case $current in
  floating|scrolling|dwindle|master|lua:orbit) ;;
  *) if [[ -f $layouts/default.lua ]]; then
       current=$(omarchy-hyprland-workspace-layout-default)
     else
       current=${tiled:-dwindle}
     fi ;;
esac
# Use saved state for closed workspaces and for floating, which Hyprland
# represents as an overlay on the underlying tiled layout.
saved_mode=$current
if [[ $current != floating && -n $tiled ]]; then current=$tiled; fi
[[ $current != lua:orbit ]] || current=orbit

write_state() {
  local tmp
  mkdir -p "$(dirname "$1")"
  tmp=$(mktemp "$1.XXXXXX")
  if ! printf '%s\n' "$2" > "$tmp" || ! mv -fT -- "$tmp" "$1"; then
    rm -f -- "$tmp"
    return 1
  fi
}

aspect() {
  local choice="$state/single-window-aspect-choice" label="Single-window" value next
  # A shortcut queued across a reload must never overwrite global settings
  # just because the workspace has temporarily fallen back to Dwindle.
  if [[ $saved_mode == lua:orbit && $current != orbit ]]; then
    failure='Orbit is not active on this workspace. The aspect setting was left unchanged.'
    return 1
  fi
  value=$(cat "$choice" 2>/dev/null || true)
  if [[ $current == orbit ]]; then
    if [[ ! -f $toggle ]]; then
      omarchy-notification-send 'Enable the single-window aspect toggle first (Super + Ctrl + Backspace).'
      return
    fi
    label="Orbit workspace $id"
    choice="$state/orbit/aspect/$id"
    if [[ -s $choice ]]; then value=$(head -n 1 "$choice"); fi
  fi
  next=$(lua - "$(dirname "$0")/geometry.lua" "$value" <<'LUA'
local ratios = dofile(arg[1]).aspect_ratios
local index = 1
for i, ratio in ipairs(ratios) do
  if ratio == arg[2] then index = i; break end
end
print(ratios[index % #ratios + 1])
LUA
)
  if ! config_clean; then
    failure='Resolve existing Hyprland configuration errors before changing the aspect ratio.'
    return 1
  fi
  remember "$choice"
  if [[ $current == orbit ]]; then
    # Change the preset and invalidate earlier drags in one atomic rename.
    # Lua alone writes widths, so a late drag can never undo a preset reset.
    local revision
    revision=$(cat /proc/sys/kernel/random/uuid)
    write_state "$choice" "$next"$'\n'"$revision"
  else
    write_state "$choice" "$next"
  fi
  reload_started=1
  if [[ ! -f $toggle ]]; then
    remember "$toggle"
    omarchy-hyprland-toggle single-window-aspect-ratio on
    [[ -f $toggle ]] || return 1
  fi
  # The Omarchy toggle helper can suppress a reload failure.
  reload_runtime
  commit
  omarchy-notification-send -g '' "$label aspect: $next" || true
}

case $action in
  current) echo "$current"; exit ;;
  aspect) aspect; exit ;;
  cycle) direction=${2:-next} ;;
  *) echo 'Usage: orbit.sh current [id] | cycle [back] | aspect' >&2; exit 2 ;;
esac
[[ $direction == next || $direction == back ]] || exit 2
if [[ $direction == next ]]; then
  case "$current" in dwindle) target=floating ;; floating) target=scrolling ;; scrolling) target=orbit ;; orbit) target=dwindle ;; *) target=dwindle ;; esac
else
  case "$current" in dwindle) target=orbit ;; orbit) target=scrolling ;; scrolling) target=floating ;; floating) target=dwindle ;; *) target=dwindle ;; esac
fi
if [[ $target == orbit ]] && [[ $(hyprctl eval 'assert(o.orbit_available)') != ok ]]; then
  failure="Orbit is not registered. Check hyprctl configerrors and restart the Omarchy shell."
  exit 1
fi
mode=$target
[[ $target != orbit ]] || mode=lua:orbit
printf -v rule 'o.workspace_mode({ workspace = "%s", mode = "%s" })' "$id" "$mode"
# Persist first so an I/O failure cannot leave Hyprland ahead of the bar.
default=$(omarchy-hyprland-workspace-layout-default)
remember "$mode_file"
# Only plain, generated mode statements are disposable. Preserve all other
# Lua verbatim outside workspace-layouts, where Omarchy cannot execute it.
recovery=
if [[ -f $mode_file ]]; then
  managed=false
  for known in dwindle floating scrolling lua:orbit; do
    if printf 'o.workspace_mode({ workspace = "%s", mode = "%s" })\n' "$id" "$known" | cmp -s - "$mode_file"; then
      managed=true
      break
    fi
  done
  if [[ $managed == false ]]; then
    mkdir -p "$state/orbit/backups/custom"
    recovery=$(mktemp "$state/orbit/backups/custom/$id.XXXXXXXX.lua")
    cp -- "$mode_file" "$recovery"
    cmp -s "$mode_file" "$recovery"
  fi
fi
if [[ $mode == "$default" ]]; then
  rm -f -- "$mode_file"
else
  write_state "$mode_file" "$rule"
fi
reply=$(hyprctl eval "$rule")
[[ $reply == ok ]] || exit 1
commit
omarchy-shell -q omarchy.workspaces refresh || true
omarchy-shell -q omarchy.dock refresh || true
if [[ -n $recovery ]]; then
  omarchy-notification-send Orbit "Saved workspace $id custom rules to $recovery" || true
fi
omarchy-notification-send 'Workspace layout' "${target^}" || true
if [[ $target == floating ]] && ! hyprctl plugin list -j 2>/dev/null | jq -e 'any(.[]?; .name == "hyprbars")' >/dev/null; then
  omarchy-restart-hyprctl
fi
