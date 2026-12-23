import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// One service per shell. The bar widget can have a separate instance per monitor.
Item {
  id: root
  property bool pending: false
  property bool registered: false

  function activate() {
    if (load.running) {
      pending = true
      return
    }
    pending = false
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
      if (root.pending) Qt.callLater(root.activate)
      else if (code !== 0 || !root.registered)
        Quickshell.execDetached(["omarchy-notification-send", "Orbit", "Could not activate the layout. Check hyprctl configerrors and the Omarchy shell log."])
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && event.name === "configreloaded") root.activate()
    }
  }

  Component.onCompleted: activate()
  // Reload the user's own bindings and layouts, including any custom overrides.
  // Never depend on a plugin file here. Removal can delete it immediately.
  Component.onDestruction: {
    if (registered || load.running) Quickshell.execDetached(["hyprctl", "reload"])
  }
}
