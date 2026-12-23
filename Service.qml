import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// One service per shell. The bar widget can have a separate instance per monitor.
Item {
  id: root
  property string phase: "inactive"
  property bool pending: false

  function activate(retry) {
    phase = retry ? "retrying" : "activating"
    load.running = true
  }

  function reloaded() {
    // An event can arrive before the corresponding hyprctl process exits.
    if (load.running || reload.running) {
      pending = true
      return
    }
    pending = false
    // Cleanup is complete only when Hyprland acknowledges its reload.
    // Even a very slow cleanup must never start another activation.
    if (phase === "cleanup") {
      phase = "inactive"
      return
    }
    activate(phase === "waitingRetry" || phase === "retrying")
  }

  function failed() {
    if (phase === "retrying") {
      phase = "cleanup"
      Quickshell.execDetached(["omarchy-notification-send", "Orbit", "Activation failed. Check the Omarchy shell log and reload Hyprland after correcting the error."])
    } else {
      phase = "waitingRetry"
    }
    // A failed activation can leave live Lua handlers. Start with a clean
    // configuration for the single retry and after a failed retry.
    reload.running = true
  }

  Process {
    id: reload
    command: ["hyprctl", "reload"]
    onExited: (code, status) => {
      if (root.pending) Qt.callLater(root.reloaded)
      else if (code !== 0) {
        root.phase = "reloadFailed"
        console.warn("Orbit could not reload Hyprland for recovery")
      }
    }
  }

  Process {
    id: load
    command: ["hyprctl", "eval",
      'dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/io.github.vdrmrt.orbit/hypr/runtime.lua")']
    stdout: StdioCollector { id: reply }
    onExited: (code, status) => {
      if (root.pending) {
        Qt.callLater(root.reloaded)
      } else if (code === 0 && reply.text.trim() === "ok") {
        root.phase = "active"
        // The widget may have read Dwindle before registration finished.
        Quickshell.execDetached(["omarchy-shell", "-q", "omarchy.workspaces", "refresh"])
      } else {
        console.warn("Orbit activation failed", reply.text.trim())
        root.failed()
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && event.name === "configreloaded") root.reloaded()
    }
  }

  // Session history only needs occasional maintenance, never per monitor.
  Timer {
    interval: 24 * 60 * 60 * 1000
    triggeredOnStart: true
    running: true
    repeat: true
    onTriggered: Quickshell.execDetached(["bash", Quickshell.env("HOME") +
      "/.config/omarchy/plugins/io.github.vdrmrt.orbit/hypr/orbit.sh", "cleanup-orders"])
  }

  Component.onCompleted: activate(false)
  Component.onDestruction: {
    if (phase !== "inactive") Quickshell.execDetached(["hyprctl", "reload"])
  }
}
