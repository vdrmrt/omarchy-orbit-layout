# Orbit

Orbit is a centered tiling layout for Omarchy and Hyprland. It’s especially
useful on **widescreen and ultrawide monitors**. Keep your editor directly
in front of you at a comfortable reading width, with documentation on the
left and a terminal on the right. Drag either divider to resize that side
without moving the opposite one.

![Orbit on an ultrawide desktop with two stacked center windows and two windows on each side](preview.webp)

[Install](#install) · [Quick start](#quick-start) · [Controls](#controls) · [Customize](#customize) · [Troubleshooting](#troubleshooting) · [Recovery](#recovery)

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

## Install

Tested with **Omarchy 4.6.2-1 and Hyprland 0.57.2**. Use a running
Omarchy desktop with Lua configuration, Python 3, Bash, jq, Lua with
`luac`, and `flock` from util-linux. No compiled Hyprland plugin is required.

**Manual setup required.** Omarchy downloads the widget. Run the installer
as your desktop user to register the Lua layout, enable its shortcuts and
replace the stock workspace widget. If prompted to enable the widget while
adding it, choose **No**. If Omarchy already downloaded Orbit, skip the first
command.

```bash
omarchy plugin add https://github.com/vdrmrt/orbit-layout.git
cd ~/.config/omarchy/plugins/io.github.vdrmrt.orbit
./install.sh --dry-run
./install.sh
```

**Installing from a development clone** also works. Run both installer commands
above from your clone instead of adding the plugin through Omarchy. This
copies the runtime files into the plugin directory. Use one installation
method at a time. For a 0.1.0 upgrade, run the installer from your updated
clone. It backs up and migrates an unmodified `vdrmrt.workspaces` installation
and stops if it finds local changes.

The dry run checks compatibility, runs tests and lists proposed changes.
The installer expects one active `require("default.hypr.toggles")` statement
and one stock or Orbit workspace widget in `~/.config/omarchy/shell.json`.

**Installation reloads Hyprland and restarts the Omarchy shell.** The
installer backs up the files it changes, adds loaders to `hyprland.lua`
and `bindings.lua` under `~/.config/hypr/`, and installs the widget and
layout under `~/.config/omarchy/plugins/io.github.vdrmrt.orbit/`. It updates the
bar entry if needed. Omarchy's packaged files stay untouched.

## Quick start

1. On a numbered workspace using Dwindle, press **Super + Alt + L** once.
   The active workspace indicator changes to **◉**. From any other layout,
   press **Super + L** until you see it.
2. Open three tiled windows. Drag the divider to the left of the center
   window. The right column should keep its width.
3. Open three more windows. Focus the bottom center window and press
   **Super + Shift + ↑** to swap it with the top center window.

If the workspace uses custom Lua rules, cycling replaces those rules.
Orbit saves a verified copy first and shows its path in a notification.
See [Recovery](#recovery).

## Controls

**Super** is the Windows-logo key.

| Input | Result |
| --- | --- |
| Super + L or click the active workspace indicator | Dwindle → Floating → Scrolling → Orbit → Dwindle |
| Super + Alt + L | Cycle in reverse |
| Super + Shift + ← / → / ↑ / ↓ | Swap with a neighbor across the shared edge |
| Left-drag a vertical divider | Move one side of the center column independently |
| Left-drag a horizontal divider | Resize the two adjacent windows in that column |
| Super + Ctrl + Backspace | Toggle Omarchy's aspect setting across all workspaces |
| Super + Ctrl + Shift + Backspace | Cycle 1:1 → 4:3 → 3:2 → 16:9 → 1:1 |

**Swapping.** When two windows share the requested edge, Orbit prefers
the greatest overlap, then the closest midpoint. At the outer edge, the
window stays put. Floating windows and other layouts use native swaps.

**Resizing.** No modifier key is needed. Orbit saves divider positions
on release for each numbered workspace. Row heights are remembered per
column and stack size. Widths are stored separately for aspect mode on
and off. A lone window has no shared divider.

**Resetting the width.** Enable the aspect setting, then cycle the preset
on the Orbit workspace. Cycle back to the original ratio if desired.
This recenters the column and preserves row heights and the widths saved
with aspect mode off. Outside Orbit, the shortcut changes the global
preset. Orbit workspaces without a saved choice inherit that global value.

## Customize

Edit the settings at the top of [hypr/layout.lua](hypr/layout.lua) in the
development clone, then run `./install.sh`. Keep your changes in that clone.
Local edits in a manager checkout can block updates and are deleted when
Omarchy removes the plugin.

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

For a manager installation, run the following from a terminal. The last
step reloads Hyprland and restarts the shell even when the loaders are
already current. The installer backup covers setup changes. It cannot
undo a Git update that already completed.

```bash
omarchy plugin update io.github.vdrmrt.orbit
cd ~/.config/omarchy/plugins/io.github.vdrmrt.orbit
./install.sh --dry-run
./install.sh
```

To remove Orbit, **run the uninstaller before removing the checkout**.
Save local edits first. Continue to the last command only after the
uninstaller succeeds.

```bash
cd ~/.config/omarchy/plugins/io.github.vdrmrt.orbit
./uninstall.sh --dry-run
./uninstall.sh
cd ~
omarchy plugin remove io.github.vdrmrt.orbit
```

For a development clone, update the source with `git pull --ff-only` and
run the installer commands from the clone. To remove it, run only the
two uninstaller commands there. The uninstaller removes copied runtime
files and keeps Git checkouts intact.

Both methods restore the stock widget and remove managed loaders and
standard Orbit workspace rules. Those workspaces follow Omarchy's default
layout. Saved presets, divider positions and backups remain available.
Custom workspace rules require manual restoration.

If you removed the plugin through Omarchy first, reload Hyprland. The
loaders skip missing files. Add the plugin again and run the removal
sequence above to clean up the remaining loaders and Orbit rules.

## Troubleshooting

Run these checks from the project directory.

```bash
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
| Orbit is missing or the icon is wrong | Compare the last two checks. If the widget is unavailable, run `./install.sh --dry-run`. If compatible, restart it with `omarchy restart shell`. |
| Dragging has no effect | Check `hyprctl getoption general:resize_on_border`. It must be enabled. Start on a shared border between tiled windows. |
| The aspect shortcut seems ineffective | Enable the global toggle first. On narrower screens several presets can reach the same maximum center width. |
| A position could not be saved | Check free space and write access in the Orbit state directory. Orbit warns once per configuration load. |
| An Omarchy update breaks the widget | Run the installer dry run. If it reports missing widget methods, use the uninstall dry run to review the return to the stock widget. |

## Recovery

Find the backups with these commands.

```bash
state="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
ls -lt "$state/orbit/backups"
```

- **Custom workspace rules.** Find the file named in the notification
  under `$state/orbit/backups/custom/`. For example, a file named
  `31.ABC12345.lua` belongs at `$state/workspace-layouts/31.lua`. Save
  the current rule elsewhere before copying the verified backup into place.
- **Failed installation or update.** The installer attempts to restore its
  changes and reload the desktop. If manual recovery is needed, use the
  timestamped directory printed by that operation. Its `config/` mirrors
  `~/.config/` and its `state/` mirrors `$state/`. Only backed-up files
  appear there. Compare files first and merge newer personal edits.
- **Returning to the legacy implementation.** Uninstall the current version
  first. Use the original migration backup for the widget and Lua loaders,
  and the uninstall backup for removed workspace rules. Verify that the
  old `~/.config/hypr/orbit.lua` and helper scripts still exist. The migration
  left them in place and the backup may depend on them.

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

The layout runs in Hyprland's Lua process. [Workspaces.qml](Workspaces.qml)
inherits Omarchy's widget from `/usr/share/omarchy/shell/plugins/bar/widgets`.
The stock widget handles both horizontal and vertical bars.
Its internal methods can change across releases. The installer checks the
expected interface and verifies both the stock refresh route and Orbit's
own status route after installation.

Keyboard and bar actions capture their workspace before waiting on a shared
lock. Aspect changes check Hyprland errors before and after reload. Orbit
restores the prior files on reported failures. A forced kill or power loss
can interrupt recovery.

Under `$state/orbit/`, `<id>.widths` and `<id>.rows` store divider fractions.
The first line of `aspect/<id>` stores the ratio. New files include a revision
on the second line so a late drag cannot undo a preset reset. Legacy
one-line choices remain valid. Window order files are scoped to a Hyprland
session and survive configuration reloads.

Run the suite, validate the manifest and preview the widget from the project root.

```bash
bash tests/check.sh
omarchy plugin validate "$PWD"
omarchy agent look plugin "$PWD"
```

The tests use temporary state and simulated desktop commands for installer
and rollback scenarios. The preview loads the actual packaged widget.

## License

Orbit is available under the [MIT license](LICENSE). The workspace widget
extends [Omarchy](https://github.com/omacom/omarchy)'s Workspaces widget.
The license includes the upstream copyright notice.
