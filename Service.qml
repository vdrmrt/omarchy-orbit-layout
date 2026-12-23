import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// One service per shell. The bar widget can have a separate instance per monitor.
Item {
  id: root
  property bool pending: false
  property bool registered: false
  property bool retrying: false

  function activate() {
    if (load.running) {
      pending = true
      return
    }
    pending = false
    registered = false
    load.running = true
  }

  Process {
    id: load
    command: ["hyprctl", "eval",
      'dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/io.github.vdrmrt.orbit/hypr/runtime.lua")']
    stdout: StdioCollector {
      onStreamFinished: {
        root.registered = text.trim() === "ok"
        if (!root.registered) console.warn("Orbit activation failed", text.trim())
      }
    }
    onExited: (code, status) => {
      if (root.pending) {
        Qt.callLater(root.activate)
        return
      }
      if (code === 0 && root.registered) {
        root.retrying = false
        // The widget may have read Dwindle before registration finished.
        Quickshell.execDetached(["omarchy-shell", "-q", "omarchy.workspaces", "refresh"])
        return
      }
      // A Lua error can leave live handlers behind. Reload once to retry
      // from scratch, then clean up without entering a reload loop.
      root.registered = false
      if (root.retrying) {
        skipCleanupEvent.restart()
        Quickshell.execDetached(["omarchy-notification-send", "Orbit", "Activation failed. Check the Omarchy shell log and reload Hyprland after correcting the error."])
      }
      root.retrying = true
      Quickshell.execDetached(["hyprctl", "reload"])
    }
  }

  Timer {
    id: skipCleanupEvent
    interval: 3000
    onTriggered: root.retrying = false
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || event.name !== "configreloaded") return
      if (skipCleanupEvent.running) {
        skipCleanupEvent.stop()
        root.retrying = false
        return
      }
      root.activate()
    }
  }

  Component.onCompleted: activate()
  // Restore the user's own bindings and layouts even if removed mid-activation.
  Component.onDestruction: {
    if (registered || load.running || retrying) Quickshell.execDetached(["hyprctl", "reload"])
  }
}
