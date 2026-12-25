# Orbit Layout

**Stop working in the corner of your widescreen.** Orbit Layout puts your most important window exactly where it belongs — right in front of you. Widen your center window with a single shortcut, independently resize either side, and let new windows naturally arrange themselves around your workspace.

Keep your editor in focus, your documentation within reach and your terminal close by. Designed for **widescreen and ultrawide monitors**, Orbit gives you more room to work with less window management.

**No configuration required. Just install, enable and start using.**

![Orbit on an ultrawide desktop with two stacked center windows and two windows on each side](preview.webp)

[Features](#features) · [Install](#install) · [Quick start](#quick-start) · [Controls](#controls) · [Customize](#customize) · [Update or uninstall](#update-or-uninstall) · [Troubleshooting](#troubleshooting) · [Recovery](#recovery)

## Features

- **Centered tiling for wide displays.** Keep your main window in the middle while Orbit stacks companion windows on either side.
- **Drag windows into place.** Hold **Super** and left-drag. The window follows the pointer, and the layout previews the swap or insertion before you drop it.
- **Put any tile front and center.** Press **Super + Alt + C** to swap the focused tile with the top-center window. Press again to swap back.
- **Resize and rebalance with the mouse.** Drag either side of the center column independently. Double-click a column divider to equalize the side widths, or a row divider to equalize its two adjacent rows.
- **Keep a different setup on each workspace.** Orbit remembers divider positions and aspect presets per numbered workspace. Click the active workspace indicator to cycle layouts.

## Install

Install **Orbit Layout** from a terminal as your desktop user. The plugin
runs inside the Omarchy shell and registers its layout and shortcuts in
Hyprland. Review the repository before accepting the trust prompt.

```bash
omarchy plugin add https://github.com/vdrmrt/omarchy-orbit-layout.git --enable
```

When Omarchy asks where to place Orbit on the bar, choose one of these options.

- Press **Enter** to accept the default left section.
- Press **Esc** to replace the stock Workspaces widget in its exact position.
  If that widget is absent, Orbit uses the left section.
- Select another section to move the widget there.

Orbit leaves your Hyprland configuration files alone. Enabling the plugin
restores saved Orbit layouts. Other workspaces keep their current layout.

Tested with **Omarchy 4.6.2-1 and Hyprland 0.57.2**. Requires the Omarchy
shell, Hyprland with Lua layout support, Bash, GNU coreutils, jq, Lua and `flock` from
util-linux. No separate installer or compiled Hyprland plugin is required.

## Quick start

If you use custom Lua rules in Omarchy’s saved layout file for this
workspace, cycling layouts replaces that file. Orbit first backs it up
and shows the backup path in a notification. See [Recovery](#recovery).

1. On an empty numbered workspace using Dwindle, press **Super + Alt + L** once.
   The active workspace indicator changes to **◉**. From any other layout,
   press **Super + L** until you see it.
2. Open three tiled windows. Drag the divider to the left of the center
   window. The right column should keep its width.
3. Open three more windows. Focus the bottom center window and press
   **Super + Shift + ↑** to swap it with the top center window.
4. Hold **Super** and left-drag a side window onto the top-center tile to
   swap them. Double-click a shared divider to balance it.

## How windows fill the screen

The numbers show opening order with the default settings.

```text
One window                         Three windows
       ┌─────────────┐             ┌──────┬─────────────┬──────┐
       │             │             │      │             │      │
       │      1      │             │  2   │      1      │  3   │
       │             │             │      │             │      │
       └─────────────┘             └──────┴─────────────┴──────┘

Five windows                       Six windows
┌──────┬─────────────┬──────┐      ┌──────┬─────────────┬──────┐
│  2   │             │  3   │      │  2   │             │  3   │
│      │             │      │      │      │      1      │      │
├──────┤      1      ├──────┤      ├──────┤             ├──────┤
│  4   │             │  5   │      │  4   ├─────────────┤  5   │
│      │             │      │      │      │      6      │      │
└──────┴─────────────┴──────┘      └──────┴─────────────┴──────┘
```

With the aspect setting enabled, a lone window uses the selected ratio.
With it disabled, a lone window fills the available area. The second window
opens on the left, leaving space on the right for the third. Windows six
and up share the lower third of the center column, stacked vertically.

## Controls

**Super** is the Windows-logo key.

| Input | Result |
| --- | --- |
| Super + L or click the active workspace indicator | Dwindle → Floating → Scrolling → Orbit → Dwindle |
| Super + Alt + L | Cycle in reverse |
| Super + Shift + ← / → / ↑ / ↓ | Swap with a neighbor across the shared edge |
| Super + Alt + C | Swap the focused tiled window with the top center window |
| Super + left-drag a tiled window | Preview and drop it into a new slot on this Orbit workspace |
| Left-drag a vertical divider | Move one side of the center column independently |
| Left-drag a horizontal divider | Resize the two adjacent windows in that column |
| Double-click a vertical divider | Make the side columns equal while keeping the center width |
| Double-click a horizontal divider | Give the two adjacent windows equal heights |
| Super + Ctrl + Backspace | Toggle Omarchy's aspect setting across all workspaces |
| Super + Ctrl + Shift + Backspace | Cycle 1:1 → 4:3 → 3:2 → 16:9 → 1:1 on this Orbit workspace |

**Swapping.** When two windows share the requested edge, Orbit prefers
the greatest overlap, then the closest midpoint. At the outer edge, the
window stays put. Floating windows and other layouts use native swaps.
After promoting a window, press **Super + Alt + C** again while it is
focused in the top center to swap it back. A directional swap or a reload
ends that shortcut's ability to swap back.

**Rearranging by mouse.** Hold **Super** and left-drag a tiled window.
The grabbed window follows the pointer, and the gap in the layout previews
where it will land. Aim at the middle of a tile to swap, or near its top or
bottom edge to insert above or below it. The top-center tile always swaps.
When inserting into a different column, a window from the far end of that
column moves into the vacated slot. Release over a tile to save the order,
or outside the tiles to cancel the rearrangement. Floating windows and
other layouts use Hyprland's usual move.

**Resizing.** No modifier key is needed. Orbit saves divider positions
on release for each numbered workspace. Row heights are remembered per
column and stack size. Balanced dividers are saved the same way. Widths
are stored separately for aspect mode on and off. A lone window has no
shared divider.

**Resetting the width.** With aspect mode on, press **Super + Ctrl + Shift + Backspace** to apply the next preset to the center column or lone window.
Keep pressing to return to the original ratio.
This recenters the column and preserves row heights and the widths saved
with aspect mode off. Outside Orbit, the shortcut changes the global
preset. Orbit workspaces without a saved choice inherit that global value.

## Customize

Advanced users can edit the defaults at the top of
[hypr/geometry.lua](hypr/geometry.lua) in their installed plugin and run
`hyprctl reload`. Save a separate copy of your edits. Local changes can
block manager updates and are deleted when Omarchy removes the plugin.

| Setting | Default | Meaning |
| --- | --- | --- |
| `center_min_width` | `0.20` | Smallest center fraction with multiple windows |
| `center_max_width` | `0.80` | Upper limit when calculating the preset width |
| `default_width` | `0.50` | Initial center fraction with aspect mode off |
| `minimum_pixels` | `80` | Preferred minimum side width or row height, reduced when space is tight |
| `side_windows` | `2` | Windows per side before the lower center stack starts |
| `bottom_height` | `1 / 3` | Fraction of the center column shared by the extra windows |
| `aspect_ratios` | `{ '1:1', '4:3', '3:2', '16:9' }` | Preset order, using unique positive integer pairs |

For example, set `bottom_height = 0.40` to give the lower stack 40% of
the center column. Saved manual splits take precedence over defaults.

## Update or uninstall

Use Omarchy Plugins or the corresponding command below.

| Action | Command |
| --- | --- |
| Update | `omarchy plugin update io.github.vdrmrt.orbit` |
| Disable | `omarchy plugin disable io.github.vdrmrt.orbit` |
| Enable | `omarchy plugin enable io.github.vdrmrt.orbit` |
| Remove | `omarchy plugin remove io.github.vdrmrt.orbit` |

Disabling or removing Orbit restores the stock widget and reloads Hyprland
to restore your configured shortcuts. This also applies any pending edits
to your Hyprland configuration. Orbit workspaces fall back to Dwindle on
the tested version. Saved layout choices, presets, splits and custom rule
backups remain in the Omarchy state directory for reuse.

**Upgrading a pre-release installation.** Manager checkouts can update
directly. The old guarded loaders in `hyprland.lua` and `bindings.lua`
look for filenames that Orbit no longer provides, so they are inert. If
you installed a runtime copy from a development clone, use that clone's
uninstaller before adding Orbit through the manager. Keep your backups.

## Troubleshooting

Run these checks from the installed plugin directory.

```bash
cd "$HOME/.config/omarchy/plugins/io.github.vdrmrt.orbit"
hyprctl configerrors
omarchy-shell io.github.vdrmrt.orbit status
bash hypr/orbit.sh current
```

The first command should print no errors. The second replies `orbit` when
the widget is healthy, even on a Dwindle workspace. The third reports the
focused workspace's layout. Use `bash hypr/orbit.sh current 11` to check
workspace 11 without switching to it.

| Symptom | What to check |
| --- | --- |
| Orbit is missing or the icon is wrong | Compare the last two checks. Check `hyprctl eval 'assert(o.orbit_available)'` for `ok`. If the service is missing, restart with `omarchy restart shell`. |
| Dragging has no effect | Check `hyprctl getoption general:resize_on_border`. It must be enabled. Start on a shared border between tiled windows. |
| The aspect shortcut seems ineffective | Enable the global toggle first. On narrower screens several presets can reach the same maximum center width. |
| A position could not be saved | Check free space and write access in the Orbit state directory. Orbit warns once per configuration load. |
| An Omarchy update breaks the widget | Disable Orbit in Omarchy Plugins to restore the stock workspace widget. |

## Recovery

Find the backups with these commands.

```bash
state="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
ls -ltR "$state/orbit/backups"
```

- **Custom workspace rules.** Find the file named in the notification
  under `$state/orbit/backups/custom/`. For example, a file named
  `31.ABC12345.lua` belongs at `$state/workspace-layouts/31.lua`. Save
  the current rule elsewhere before copying the verified backup into place.
- **Interrupted removal.** If the shell stopped unexpectedly and shortcuts
  remain active after removal, run `hyprctl reload` to restore your usual bindings.

**Reset all divider positions on one workspace.** The following example
moves workspace 11's width and row files into a new backup directory.
This resets both width modes and all stack sizes. Change `id` first to
target another numbered workspace. Leave the aspect file in place.

```bash
state="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
id=11
(
  set -e
  mkdir -p "$state/orbit/backups"
  backup=$(mktemp -d "$state/orbit/backups/reset-$id.XXXXXXXX")
  echo "$backup"
  for kind in widths rows; do
    file="$state/orbit/$id.$kind"
    if [[ -f "$file" ]]; then mv -- "$file" "$backup/"; fi
  done
)
```

After a manual reset or restore, run `hyprctl reload` and
`hyprctl configerrors`. If you also restored the widget or bar configuration,
run `omarchy restart shell` once the configuration is clean.

## Development and compatibility

The repository is named `omarchy-orbit-layout`. The plugin ID is
`io.github.vdrmrt.orbit` and the Hyprland layout is `lua:orbit`.
Use the plugin ID for Omarchy commands and the installed directory name.

The layout runs in Hyprland's Lua process. [Workspaces.qml](Workspaces.qml)
inherits Omarchy's widget from `/usr/share/omarchy/shell/plugins/bar/widgets`.
The stock widget handles both horizontal and vertical bars.
[Service.qml](Service.qml) registers Orbit through `hyprctl eval` when the
shell enables the plugin and after each Hyprland configuration reload.
A single service handles all monitors. A saved Orbit workspace may briefly
show Dwindle before the shell finishes starting or reloading. The widget
uses the live tiled layout for open workspaces and preserves Omarchy's
floating override. A failed activation triggers one clean retry and a
final cleanup reload if the retry fails. Orbit only commits an aspect
change after the new session registers its layout and shortcuts.
If a saved workspace rule cannot be read or its mode cannot be determined,
Orbit leaves the global aspect preset unchanged.

Keyboard and bar actions capture their workspace before waiting on a shared
lock. Aspect changes check Hyprland errors before and after reload. Orbit
restores the prior files on reported failures. A forced kill or power loss
can interrupt recovery.

Under `$state/orbit/`, `<id>.widths` and `<id>.rows` store divider fractions.
The first line of `aspect/<id>` stores the ratio. New files include a revision
on the second line so a late drag cannot undo a preset reset. Legacy
one-line choices remain valid. Window order files are scoped to a Hyprland
session. [state.lua](hypr/state.lua) saves changes to window order when
windows enter or leave a workspace or change places. Repeated redraws
with the same order skip disk writes.

Orbit checks the opened file before reading any state. It skips symbolic
links and nonregular files. Each file is limited to 64 KiB and 1,024 lines,
with at most 4,096 bytes per line. Orbit reads global settings together on
activation and each workspace’s files together on first use. Each batch
has a 250 ms timeout.

Orbit stages window order and divider changes in private files in the
background. Hyprland commits only the latest snapshot for each file.
Keyboard and bar actions lock the Orbit state directory itself. Older
`actions.lock` files are ignored.

Failed saves retry after one second. The delay doubles up to 30 seconds.
Invalid or oversized snapshots stay in memory without retries. A later
valid change resumes saving. Reloading or exiting Hyprland discards
changes that have not yet been committed.

At startup and once a day, Orbit checks for session order files older
than seven days. It only removes files from inactive sessions and skips
cleanup if it cannot verify the running Hyprland instances. Presets, divider
positions, workspace rules and backups are kept.

Floating mode is an overlay on the tiled layout. Orbit reads literal
`o.workspace_mode` calls from saved rules without running the Lua again.
It ignores comments and text inside strings. It cannot infer the result
of computed values or conditional logic in custom rules.

Run the suite, validate the manifest and preview the widget from the project root.

```bash
bash tests/check.sh
omarchy plugin validate "$PWD"
omarchy agent look plugin "$PWD"
```

The tests use temporary state and simulated desktop commands for runtime
activation and rollback scenarios. With Quickshell installed, the suite also
checks recovery after a delayed cleanup event. The preview loads the actual packaged widget.

## License

Orbit is available under the [MIT license](LICENSE). The workspace widget
extends [Omarchy](https://github.com/omacom/omarchy)'s Workspaces widget.
The license includes the upstream copyright notice.
