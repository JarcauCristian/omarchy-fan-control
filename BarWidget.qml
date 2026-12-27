import QtQuick
import QtQuick.Controls
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Built on Panel + KeyboardPanel (not BarWidget + PopupCard) so the bar's
// Tab / Shift+Tab cycle includes it: Bar.switchPanelFrom only walks widgets
// that expose open(), close() and `opened`.
Panel {
  id: root
  moduleName: "scr4pp.fans"
  ipcTarget: "scr4pp.fans"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // The detector runs unprivileged from the plugin folder; speed changes go
  // through the root-owned copy that `fanctl install` puts in /usr/local/bin.
  readonly property string localTool: String(Qt.resolvedUrl("bin/fanctl")).replace(/^file:\/\//, "")
  readonly property string privilegedTool: "/usr/local/bin/fanctl"

  readonly property int refreshSec: Math.max(2, Number(setting("refreshIntervalSec", 5)) || 5)
  readonly property color selectedFill: bar ? Style.selectedFillFor(bar.foreground, Commons.Color.accent) : "transparent"

  property var fans: []
  property bool loaded: false
  property string errorText: ""
  property bool needsSetup: false
  // A fan whose slider was just moved keeps the user's value until the next
  // read confirms it, so the knob doesn't jump back while the EC catches up.
  property var pending: ({})

  // Keyboard cursor over the controllable fans, then the "all to auto" row.
  property int cursor: 0
  property bool cursorActive: false
  readonly property var controllable: fans.filter(f => f.controllable)
  readonly property int rowCount: controllable.length + (controllable.length > 0 ? 1 : 0)
  readonly property string cursorId: cursorActive && cursor < controllable.length ? controllable[cursor].id : ""
  readonly property bool cursorOnAllAuto: cursorActive && controllable.length > 0 && cursor === controllable.length

  readonly property bool anyManual: fans.some(f => f.mode === "manual" || f.mode === "full")

  // The fan being renamed. The list is left alone meanwhile, since a refresh
  // rebuilds the rows and would throw away the field being typed in.
  property string editingId: ""
  property string nameError: ""

  function startRename(id) {
    if (id === "" || nameProc.running) return
    nameError = ""
    editingId = id
  }

  function finishRename(id, text) {
    if (editingId === "" || editingId !== id) return
    var name = String(text).trim().slice(0, 48)
    editingId = ""
    keyCatcher.forceActiveFocus()
    var f = fans.find(f => f.id === id)
    if (!f || name === f.label) return
    // Typing the default again, like clearing the field, drops the name.
    if (name === f.defaultLabel) name = ""
    fans = fans.map(f => f.id === id ? Object.assign({}, f, { label: name || f.defaultLabel }) : f)
    nameProc.command = [localTool, "name", id, name]
    nameProc.running = true
  }

  function cancelRename() {
    editingId = ""
    keyCatcher.forceActiveFocus()
  }

  function refresh() { if (editingId === "" && !nameProc.running && !listProc.running) listProc.running = true }

  function sanitizeFans(raw) {
    if (!(raw instanceof Array)) return []
    var out = []
    for (var i = 0; i < raw.length && out.length < 32; i++) {
      var f = raw[i]
      if (!f || typeof f.id !== "string" || !/^[a-z0-9]+\/[a-z0-9]+$/.test(f.id)) continue
      out.push({
        id: f.id,
        label: String(f.label || f.id).slice(0, 48),
        defaultLabel: String(f.defaultLabel || f.label || f.id).slice(0, 48),
        source: String(f.source || "").slice(0, 48),
        rpm: typeof f.rpm === "number" && isFinite(f.rpm) ? Math.max(0, Math.round(f.rpm)) : null,
        percent: typeof f.percent === "number" && isFinite(f.percent) ? Math.max(0, Math.min(100, Math.round(f.percent))) : null,
        mode: ["auto", "manual", "full", "unknown"].indexOf(f.mode) >= 0 ? f.mode : "unknown",
        controllable: f.controllable === true,
        note: String(f.note || "").slice(0, 80)
      })
    }
    return out
  }

  function runPrivileged(args) {
    if (writeProc.running) return
    errorText = ""
    writeProc.command = ["sudo", "-n", privilegedTool].concat(args)
    writeProc.running = true
  }

  function shownPercent(f) {
    if (pending[f.id] !== undefined) return pending[f.id]
    return f.percent !== null ? f.percent : 0
  }

  function setSpeed(id, percent) {
    var p = Object.assign({}, pending); p[id] = Math.max(0, Math.min(100, Math.round(percent))); pending = p
    runPrivileged(["set", id, String(p[id])])
  }

  function setAuto(id) {
    pending = ({})
    runPrivileged(["auto", id])
  }

  // Arrow keys nudge the speed on screen at once and send it once they stop,
  // rather than one sudo call per key press.
  property string nudgeId: ""
  function nudge(delta) {
    var id = cursorId
    if (id === "") return
    var f = controllable[cursor]
    var p = Object.assign({}, pending)
    p[id] = Math.max(0, Math.min(100, shownPercent(f) + delta))
    pending = p
    nudgeId = id
    nudgeTimer.restart()
  }

  function moveCursor(dy) {
    if (rowCount === 0) return
    if (!cursorActive) { cursorActive = true; cursor = 0; return }
    cursor = (cursor + dy + rowCount) % rowCount
  }

  function activateCursor() {
    if (!cursorActive) return
    if (cursorOnAllAuto) setAuto("all")
    else if (cursorId !== "") setAuto(cursorId)
  }

  function modeText(f) {
    // Driven at full speed and still not turning: nothing is on this header,
    // or whatever is there reports no speed.
    if (f.rpm === 0 && f.percent === 100) return strings.t("noSignal")
    if (f.mode === "manual" && f.percent !== null) return strings.t("mode.manual").arg(Commons.I18n.formatNumber(f.percent))
    if (f.mode === "full") return strings.t("mode.full")
    if (f.mode === "auto") return strings.t("mode.auto")
    return strings.t("mode.unknown")
  }

  onOpenedChanged: if (opened) {
    cursorActive = false
    cursor = 0
    nameError = ""
    refresh()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  } else editingId = ""
  onRowCountChanged: if (cursor >= rowCount) cursor = Math.max(0, rowCount - 1)

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: listProc
    command: [root.localTool, "list"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (root.editingId !== "" || nameProc.running) return
        var parsed = []
        try { parsed = JSON.parse(String(text || "[]")) } catch (e) { parsed = [] }
        root.fans = root.sanitizeFans(parsed)
        root.loaded = true
      }
    }
  }

  Process {
    id: nameProc
    stderr: StdioCollector { id: nameErr }
    onExited: function(exitCode) {
      root.nameError = exitCode === 0 ? "" : (String(nameErr.text || "").trim().split("\n")[0].slice(0, 160) || String(exitCode))
      Qt.callLater(root.refresh)
    }
  }

  Process {
    id: writeProc
    stderr: StdioCollector { id: writeErr }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        var msg = String(writeErr.text || "").trim().split("\n")[0].slice(0, 160)
        // sudo -n fails with "a password is required" when the sudoers rule is
        // missing; a missing binary reads "command not found".
        root.needsSetup = /password is required|not found|No such file/.test(msg)
        root.errorText = root.needsSetup ? "" : msg
        root.pending = ({})
      } else {
        root.needsSetup = false
      }
      root.refresh()
    }
  }

  Timer {
    id: nudgeTimer
    interval: 450
    onTriggered: if (root.nudgeId !== "" && root.pending[root.nudgeId] !== undefined)
      root.setSpeed(root.nudgeId, root.pending[root.nudgeId])
  }

  Timer {
    interval: (root.opened ? 2 : root.refreshSec) * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.anyManual ? "󱑮" : "󰈐"
    active: root.anyManual
    tooltipText: root.fans.length === 0
      ? strings.t("tooltip.none")
      : strings.t("tooltip").arg(root.fans.filter(f => f.rpm !== null)
          .map(f => f.label + " " + strings.t("rpm").arg(Commons.I18n.formatNumber(f.rpm))).join(", ")
          || strings.tn("fanCount", root.fans.length).arg(root.fans.length))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.setAuto("all")
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(320))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: root.editingId !== ""
      onMoveRequested: function(dx, dy) {
        if (dy !== 0) root.moveCursor(dy)
        else if (root.cursorActive && root.cursorId !== "") root.nudge(dx * 5)
        else root.moveCursor(0)
      }
      onActivateRequested: root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "a" || t === "A") root.cursorId !== "" ? root.setAuto(root.cursorId) : root.setAuto("all")
        else if (t === "n" || t === "N") root.startRename(root.cursorId)
        else if (t === "r" || t === "R") root.refresh()
      }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(10)

        Text {
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }

        Text {
          visible: root.loaded && root.fans.length === 0
          width: parent.width
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
          text: strings.t("none")
          color: Commons.Color.popups.text
          opacity: 0.7
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        // Many fans (desktops with several headers) scroll inside a capped
        // area instead of growing the card past the screen.
        Flickable {
          id: fanList
          width: parent.width
          height: Math.min(fanColumn.implicitHeight, Style.space(360))
          contentWidth: width
          contentHeight: fanColumn.implicitHeight
          clip: true
          interactive: contentHeight > height
          boundsBehavior: Flickable.StopAtBounds
          ScrollBar.vertical: ScrollBar { policy: fanList.interactive ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

          Column {
            id: fanColumn
            width: fanList.width - (fanList.interactive ? Style.space(10) : 0)
            spacing: Style.space(6)

            Repeater {
              model: root.fans

              Rectangle {
                id: fanRow
                required property var modelData
                readonly property bool hasCursor: root.cursorId === modelData.id
                width: fanColumn.width
                implicitHeight: rowContent.implicitHeight + Style.space(12)
                radius: Style.space(6)
                color: hasCursor ? root.selectedFill : "transparent"

                onHasCursorChanged: if (hasCursor) {
                  var top = y, bottom = y + height
                  if (top < fanList.contentY) fanList.contentY = top
                  else if (bottom > fanList.contentY + fanList.height) fanList.contentY = bottom - fanList.height
                }

                Column {
                  id: rowContent
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(6)
                  anchors.rightMargin: Style.space(6)
                  spacing: Style.space(4)

                  Item {
                    width: parent.width
                    height: Math.max(labels.implicitHeight, autoButton.implicitHeight, nameField.visible ? nameField.implicitHeight : 0)

                    TextField {
                      id: nameField
                      anchors.left: parent.left
                      anchors.right: autoButton.left
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      visible: root.editingId === fanRow.modelData.id
                      foreground: Commons.Color.popups.text
                      maximumLength: 48
                      placeholderText: fanRow.modelData.defaultLabel
                      onVisibleChanged: if (visible) {
                        text = fanRow.modelData.label
                        selectAll()
                        // Focus doesn't hold in the pass that shows the field.
                        Qt.callLater(function() { if (nameField.visible) nameField.forceActiveFocus() })
                      }
                      // Taken as keys, not through accepted(): that lets Return
                      // travel on to the panel, which would set the fan to auto.
                      Keys.onReturnPressed: root.finishRename(fanRow.modelData.id, text)
                      Keys.onEnterPressed: root.finishRename(fanRow.modelData.id, text)
                      Keys.onTabPressed: root.finishRename(fanRow.modelData.id, text)
                      Keys.onEscapePressed: root.cancelRename()
                      onEditingFinished: root.finishRename(fanRow.modelData.id, text)
                    }

                    Column {
                      id: labels
                      visible: !nameField.visible
                      anchors.left: parent.left
                      anchors.right: renameButton.left
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter

                      Text {
                        width: parent.width
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: fanRow.modelData.label
                        color: Commons.Color.popups.text
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: true
                      }
                      Text {
                        width: parent.width
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: (fanRow.modelData.rpm !== null
                                ? strings.t("rpm").arg(Commons.I18n.formatNumber(fanRow.modelData.rpm)) + " · "
                                : "") + root.modeText(fanRow.modelData)
                        color: Commons.Color.popups.text
                        opacity: 0.7
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                      }
                    }

                    PanelActionButton {
                      id: renameButton
                      visible: !nameField.visible
                      anchors.right: autoButton.left
                      anchors.rightMargin: Style.space(6)
                      anchors.verticalCenter: parent.verticalCenter
                      iconText: "\u{F03EB}"
                      tooltipText: strings.t("rename")
                      foreground: Commons.Color.popups.text
                      onClicked: root.startRename(fanRow.modelData.id)
                    }

                    Button {
                      id: autoButton
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      visible: fanRow.modelData.controllable
                      bordered: true
                      text: strings.t("auto")
                      selected: fanRow.modelData.mode === "auto"
                      onClicked: root.setAuto(fanRow.modelData.id)
                    }
                  }

                  PanelSlider {
                    visible: fanRow.modelData.controllable
                    width: parent.width
                    bar: root.bar
                    minimum: 0
                    maximum: 100
                    step: 5
                    integer: true
                    value: root.shownPercent(fanRow.modelData)
                    fillColor: Commons.Color.popups.text
                    knobColor: Commons.Color.popups.text
                    onReleased: function(v) { root.setSpeed(fanRow.modelData.id, Math.round(v / 5) * 5) }
                  }

                  Text {
                    visible: !fanRow.modelData.controllable
                    width: parent.width
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: fanRow.modelData.note !== "" && fanRow.modelData.note !== "read-only"
                      ? fanRow.modelData.note : strings.t("readOnly")
                    color: Commons.Color.popups.text
                    opacity: 0.6
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                  }
                }
              }
            }
          }
        }

        Text {
          visible: root.needsSetup || root.errorText !== ""
          width: parent.width
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
          text: root.needsSetup ? strings.t("setupNeeded").arg(root.localTool) : strings.t("failed").arg(root.errorText)
          color: Commons.Color.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Text {
          visible: root.nameError !== ""
          width: parent.width
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
          text: strings.t("renameFailed").arg(root.nameError)
          color: Commons.Color.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Button {
          visible: root.controllable.length > 0
          width: parent.width
          bordered: true
          hasCursor: root.cursorOnAllAuto
          text: strings.t("allAuto")
          onClicked: root.setAuto("all")
        }

        Text {
          visible: root.controllable.length > 0
          width: parent.width
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
          text: strings.t("keys")
          color: Commons.Color.popups.text
          opacity: 0.5
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }
    }
  }
}
