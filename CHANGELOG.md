# Changelog

## 1.0.3

- Rearrange tiles with **Super + left-drag**. The window follows the pointer while Orbit previews the new slot. Drop near a tile edge to insert above or below it, or in the middle to swap.
- Press **Super + Alt + C** to swap the focused tile with the top-center window. Press again from the center to swap back.
- Double-click a shared divider to balance it. Vertical dividers equalize the sides while preserving the center width. Horizontal dividers equalize the two adjacent rows. Orbit saves the new sizes per workspace.

## 1.0.2

- Update the README and plugin descriptions to highlight the center width shortcut, independent resizing and setup without configuration files.

## 1.0.1

- Batch initial state reads and move file writes out of layout callbacks.
- Keep the global aspect preset unchanged when workspace rules cannot be read.
- Stop retrying invalid or oversized snapshots and resume on the next valid change.

## 1.0.0

- Enable the workspace widget, Lua layout and shortcuts together through Omarchy Plugins.
- Restore Orbit after Hyprland reloads without editing personal configuration files.
- Restore configured shortcuts on disable or removal and retain workspace preferences.
- Show **Orbit Layout** in Omarchy Plugins and keep the ID `io.github.vdrmrt.orbit`.
- Default the bar placement prompt to the left section. Press Esc to keep the stock widget’s position.
- Check that Orbit is registered before cycling into it.
- Protect saved layouts with exclusive temporary files, directory locking and bounded reads.
- Retry failed saves of window order and divider positions while Hyprland is running.
- Clean up inactive session order files older than seven days.
- Adopt the MIT license.

## 0.1.0

- Introduced centered tiling with alternating side stacks and a lower center stack.
- Added per-workspace presets, independent border resizing, directional swaps and workspace-button cycling.
