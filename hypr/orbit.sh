#!/usr/bin/env bash
set -euo pipefail

# Lua's standard file API cannot check a descriptor's type or request
# exclusive creation. Keep these operations in the existing shell helper.
if [[ ${1:-} == state-read ]]; then
  shift
  export LC_ALL=C
  # Return one NUL-terminated record per path. An empty record means
  # unavailable, while '+' alone represents an existing empty file.
  for path in "$@"; do
    if [[ ! -L ${path%/*} && ! -L $path && -f $path ]] &&
       exec 3<"$path" && [[ -f /proc/self/fd/3 && ! -L $path && $path -ef /proc/self/fd/3 ]]; then
      # read succeeds only on a NUL or hitting the limit. Accept EOF only.
      status=0
      IFS= read -r -d '' -n 65537 data <&3 || status=$?
      exec 3<&-
      if (( status == 1 )); then printf '+%s' "$data"; fi
    fi
    printf '\0'
  done
  exit 0
fi

if [[ ${1:-} == state-write ]]; then
  # Only the current Lua generation can commit a staged snapshot. The
  # callback receives a numeric ticket and a generated name, never file data.
  [[ $2 =~ ^[0-9]+$ && ! -L $3 && -d $3 ]]
  unset CDPATH
  cd -P -- "$3"
  umask 077
  tmp=$(mktemp -d .orbit-XXXXXXXXXX)
  trap 'rm -f -- "$tmp/data"; rm -d -- "$tmp"' EXIT
  set -C
  printf '%s' "$4" >"$tmp/data"
  hyprctl eval "if o.orbit_commit then o.orbit_commit('$2', '$tmp') end" >/dev/null
  exit 0
fi

state="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
layouts="$state/workspace-layouts"
dir=$(dirname "$0")
cycle=(dwindle floating scrolling lua:orbit)
toggle="$HOME/.local/state/omarchy/toggles/hypr/single-window-aspect-ratio.lua"
# Order files belong to one compositor session. Leave preferences, backups
# and unfamiliar filenames alone, even when they are much older.
if [[ ${1:-} == cleanup-orders ]]; then
  orders="$state/orbit"
  [[ -d $orders && ! -L $orders && -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || exit 0
  active=$(hyprctl instances -j | jq -ser --arg self "$HYPRLAND_INSTANCE_SIGNATURE" '
    select(length == 1) | .[0] | select(type == "array") |
    map(.instance) | select(all(.[]; type == "string" and test("^[a-zA-Z0-9_-]+$"))) |
    select(index($self) != null) | .[]') || exit 0
  declare -A running=()
  while IFS= read -r session; do running[$session]=1; done <<< "$active"
  while IFS= read -r -d '' path; do
    [[ ${path##*/} =~ ^([a-f0-9]{40}_[0-9]+_[0-9]+)-[0-9]+\.order$ ]] || continue
    session=${BASH_REMATCH[1]}
    [[ -n ${running[$session]:-} ]] && continue
    [[ -f $path && ! -L $path ]] && rm -f -- "$path"
  done < <(find "$orders" -maxdepth 1 -type f -name '*.order' -mmin +10080 -print0)
  exit 0
fi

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
      if [[ $current != lua:orbit ]]; then return 0; fi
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

# Lock the directory itself. No lock file is opened, created or truncated.
[[ ! -L $state/orbit ]] || exit 1
if [[ $action == cycle || $action == aspect ]]; then
  trap finish_change EXIT
  mkdir -p "$state/orbit"
  exec 9<"$state/orbit"
  flock -x 9
elif [[ $action == current && -d $state/orbit ]]; then
  exec 9<"$state/orbit"
  flock -s 9
fi

# Re-read this workspace's layout under the lock, even if focus changed.
live_layout() {
  hyprctl workspaces -j | jq -r --argjson id "$id" 'first(.[] | select(.id == $id) | .tiledLayout) // ""'
}
tiled=$(live_layout)
mode_file="$layouts/$id.lua"
# Hyprland reports the underlying tiled layout even in floating mode.
read_mode() {
  lua - "$dir/state.lua" "$layouts/$1.lua" "$1" "$action" <<'LUA'
local mode, err = dofile(arg[1]).read_mode(arg[2], arg[3])
if err or (arg[4] == 'aspect' and not mode) then os.exit(1) end
if mode then print(mode) end
LUA
}

current=
default=
# An absent rule can inherit the default. A failed read must never make
# an aspect shortcut intended for Orbit change the global preset.
if [[ $action == aspect && -d $layouts && ! -x $layouts ]]; then
  failure='Cannot access saved workspace layouts. The aspect setting was left unchanged.'
  exit 1
fi
if [[ -e $mode_file || -L $mode_file ]]; then
  if ! current=$(read_mode "$id") && [[ $action != current ]]; then
    failure="Could not read the layout for workspace $id. No changes made."
    exit 1
  fi
fi
if [[ ( -e $layouts/default.lua || -L $layouts/default.lua ) && ( -z $current || $action == cycle ) ]]; then
  if ! default=$(read_mode default) && [[ $action != current ]]; then
    failure='Could not read the default workspace layout. No changes made.'
    exit 1
  fi
fi
current=${current:-${default:-${tiled:-dwindle}}}
# Use saved state for closed workspaces and for floating, which Hyprland
# represents as an overlay on the underlying tiled layout.
saved_mode=$current
if [[ $current != floating && -n $tiled ]]; then current=$tiled; fi

write_state() {
  local tmp
  mkdir -p "$(dirname "$1")"
  tmp=$(mktemp "$1.XXXXXX")
  if ! printf '%s\n' "$2" > "$tmp" || ! mv -fT -- "$tmp" "$1"; then
    rm -f -- "$tmp"
    return 1
  fi
}

read_preset() {
  lua - "$dir/state.lua" "$1" <<'LUA'
local value = dofile(arg[1]).read_line(arg[2])
if not value then os.exit(1) end
print(value)
LUA
}

aspect() {
  local choice="$state/single-window-aspect-choice" label="Single-window" value next
  # A shortcut queued across a reload must never overwrite global settings
  # just because the workspace has temporarily fallen back to Dwindle.
  if [[ $saved_mode == lua:orbit && $current != lua:orbit ]]; then
    failure='Orbit is not active on this workspace. The aspect setting was left unchanged.'
    return 1
  fi
  value=
  if [[ $current == lua:orbit ]]; then
    if [[ ! -f $toggle ]]; then
      omarchy-notification-send 'Enable the single-window aspect toggle first (Super + Ctrl + Backspace).'
      return
    fi
    label="Orbit workspace $id"
    [[ ! -L $state/orbit/aspect ]] || return 1
    choice="$state/orbit/aspect/$id"
  fi
  if [[ -e $choice || -L $choice ]]; then
    value=$(read_preset "$choice")
  elif [[ -e $state/single-window-aspect-choice ]]; then
    value=$(read_preset "$state/single-window-aspect-choice")
  fi
  next=$(lua - "$dir/geometry.lua" "$value" <<'LUA'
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
  if [[ $current == lua:orbit ]]; then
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
  current) echo "${current#lua:}"; exit ;;
  aspect) aspect; exit ;;
  cycle) direction=${2:-next} ;;
  *) echo 'Usage: orbit.sh current [id] | cycle [back] | aspect' >&2; exit 2 ;;
esac
[[ $direction == next || $direction == back ]] || exit 2
step=1
if [[ $direction == back ]]; then step=-1; fi
count=${#cycle[@]}
mode=dwindle
for i in "${!cycle[@]}"; do
  if [[ ${cycle[i]} == "$current" ]]; then
    mode=${cycle[(i + step + count) % count]}
    break
  fi
done
target=${mode#lua:}
if [[ $target == orbit ]] && [[ $(hyprctl eval 'assert(o.orbit_available)') != ok ]]; then
  failure="Orbit is not registered. Check hyprctl configerrors and restart the Omarchy shell."
  exit 1
fi
printf -v rule 'o.workspace_mode({ workspace = "%s", mode = "%s" })' "$id" "$mode"
# Persist first so an I/O failure cannot leave Hyprland ahead of the bar.
if [[ -z $default ]]; then
  default=$(hyprctl getoption general.layout -j | jq -r '.str // "dwindle"')
fi
remember "$mode_file"
# Only plain, generated mode statements are disposable. Preserve all other
# Lua verbatim outside workspace-layouts, where Omarchy cannot execute it.
recovery=
if [[ -f $mode_file ]]; then
  managed=false
  for known in "${cycle[@]}"; do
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
