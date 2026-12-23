import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "file:///usr/share/omarchy/shell/plugins/bar/widgets" as Stock

// Inherit monitor handling, workspace buttons, scrolling and IPC from Omarchy.
Stock.Workspaces {
  id: root
  readonly property string script: decodeURIComponent(Qt.resolvedUrl("hypr/orbit.sh").toString().slice(7))

  // The stock widget also answers omarchy.workspaces. Verify this instance.
  ShellIpc {
    target: "io.github.vdrmrt.orbit"
    function status(): string {
      var mode = root.modeCache[root.activeWorkspaceId()]
      return mode && root.modeGlyph("orbit") === "◉" ? "orbit" : "waiting"
    }
  }

  function modeGlyph(mode) {
    if (mode === "orbit") return "◉"
    if (mode === "scrolling") return "󰝥"
    if (mode === "floating") return "󰔶"
    return "󱓻"
  }

  function readMode() {
    if (modeProc.running) {
      root.modeStale = true
      return
    }
    var id = root.activeWorkspaceId()
    if (id === -1) return
    root.modeProcWorkspace = id
    root.modeProcGeneration = root.modeGeneration
    modeProc.command = ["bash", root.script, "current", String(id)]
    modeProc.running = true
  }

  function cycleLayout() {
    if (!root.bar) return
    var id = root.activeWorkspaceId()
    if (!Number.isInteger(id) || id < 1) return
    var command = "bash " + Util.shellQuote(root.script) + " --workspace " + id + " cycle"
    if (root.monitor && !root.monitor.focused) {
      command = "hyprctl dispatch " + Util.shellQuote("hl.dsp.focus({ monitor = \"" + root.monitorName + "\" })") + " >/dev/null && " + command
    }
    root.bar.run(command)
  }

  Process {
    id: modeProc
    stdout: StdioCollector {
      onStreamFinished: {
        var mode = text.trim()
        // A read that started before a refresh may predate the change.
        if (!mode || root.modeProcGeneration !== root.modeGeneration) return
        root.modeCache[root.modeProcWorkspace] = mode
        if (root.modeProcWorkspace === root.activeWorkspaceId()) root.activeMode = mode
      }
    }
    onExited: {
      if (!root.modeStale) return
      root.modeStale = false
      // Deferred: the process still reports running while it signals exit.
      Qt.callLater(root.showActiveMode)
    }
  }

}
