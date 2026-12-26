import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// osborn-touch: click-through overlay that flashes a ripple where the
// touchscreen is tapped. Fed by osborn-touchd (reads the touchscreen evdev,
// maps raw coordinates to Hyprland logical coordinates and calls
// `qs ipc -p <this dir> call osborn.touch tap X Y`).
ShellRoot {
  id: root
  property int nextId: 1
  // Follow the current Omarchy theme accent (colors.toml accent/blue).
  property string accent: "#7aa2f7"

  function updateAccent(raw) {
    var lines = String(raw || "").split("\n")
    var blue = ""
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/^\s*([a-zA-Z_]+)\s*=\s*"#?([0-9a-fA-F]{6})"/)
      if (!m) continue
      if (m[1] === "accent") { accent = "#" + m[2]; return }
      if (m[1] === "blue") blue = "#" + m[2]
    }
    if (blue !== "") accent = blue
  }

  FileView {
    id: colorsFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme/colors.toml"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.updateAccent(text())
  }
  // Theme switches retarget the current/theme symlink; poll-reload the file
  // so the accent follows even if the inotify watch is lost during the switch.
  Timer {
    id: colorReload
    interval: 2500
    running: true
    repeat: true
    onTriggered: colorsFile.reload()
  }

  ListModel { id: tapModel }

  function addTap(x, y) {
    var id = nextId++
    tapModel.append({ "tx": x, "ty": y, "tapId": id })
    while (tapModel.count > 16) tapModel.remove(0)
  }
  function removeTap(id) {
    for (var i = 0; i < tapModel.count; i++) {
      if (tapModel.get(i).tapId === id) { tapModel.remove(i); return }
    }
  }

  IpcHandler {
    target: "osborn.touch"
    function tap(x: int, y: int): string { root.addTap(x, y); return "ok" }
  }

  // osborn-touchd reads the touchscreen evdev and prints "X Y" logical
  // coordinates of every tap; no per-tap IPC process is needed.
  Process {
    id: touchReader
    command: ["/usr/local/bin/osborn-touchd", "--stream"]
    running: true
    stdout: SplitParser {
      onRead: function(line) {
        var parts = String(line).trim().split(/\s+/)
        if (parts.length >= 2) {
          var x = parseInt(parts[0], 10)
          var y = parseInt(parts[1], 10)
          if (isFinite(x) && isFinite(y)) root.addTap(x, y)
        }
      }
    }
    onExited: restartReader.restart()
  }
  Timer {
    id: restartReader
    interval: 800
    repeat: false
    onTriggered: touchReader.running = true
  }

  Variants {
    model: Quickshell.screens
    PanelWindow {
      required property var modelData
      screen: modelData
      anchors { top: true; left: true; right: true; bottom: true }
      color: "transparent"
      exclusionMode: ExclusionMode.Ignore
      mask: Region {}
      WlrLayershell.namespace: "osborn-touch"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      Repeater {
        model: tapModel
        Item {
          required property real tx
          required property real ty
          required property int tapId
          x: tx
          y: ty
          width: 1
          height: 1
          Rectangle {
            id: ring
            anchors.centerIn: parent
            width: 46
            height: 46
            radius: 23
            color: "transparent"
            border.color: root.accent
            border.width: 3
            opacity: 0.95
            scale: 0.45
            ParallelAnimation {
              running: true
              NumberAnimation { target: ring; property: "scale"; from: 0.45; to: 1.6; duration: 420; easing.type: Easing.OutCubic }
              NumberAnimation { target: ring; property: "opacity"; from: 0.95; to: 0.0; duration: 420; easing.type: Easing.OutCubic }
            }
            Timer { id: removeTimer; interval: 440; running: true; onTriggered: root.removeTap(tapId) }
          }
          Rectangle {
            anchors.centerIn: parent
            width: 14
            height: 14
            radius: 7
            color: root.accent
            opacity: 0.85
            SequentialAnimation on opacity {
              running: true
              NumberAnimation { from: 0.85; to: 0.0; duration: 280 }
            }
          }
        }
      }
    }
  }
}
