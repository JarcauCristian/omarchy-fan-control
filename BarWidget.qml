import QtQuick
import QtQuick.Controls
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "scr4pp.fans"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // The detector runs unprivileged from the plugin folder; speed changes go
  // through the root-owned copy that `fanctl install` puts in /usr/local/bin.
  readonly property string localTool: String(Qt.resolvedUrl("bin/fanctl")).replace(/^file:\/\//, "")
  readonly property string privilegedTool: "/usr/local/bin/fanctl"

  readonly property int refreshSec: Math.max(2, Number(settings.refreshIntervalSec) || 5)
  readonly property bool showRpm: settings.showRpm === true

  property var fans: []
  property bool loaded: false
  property bool popupOpen: false
  property string errorText: ""
  property bool needsSetup: false
  // A fan whose slider was just moved keeps the user's value until the next
  // read confirms it, so the knob doesn't jump back while the EC catches up.
  property var pending: ({})

  readonly property var spinning: fans.filter(f => f.rpm !== null)
  readonly property int maxRpm: spinning.reduce((m, f) => Math.max(m, f.rpm), 0)
  readonly property bool anyManual: fans.some(f => f.mode === "manual" || f.mode === "full")

  function close() { popupOpen = false }

  function refresh() { if (!listProc.running) listProc.running = true }

  function sanitizeFans(raw) {
    if (!(raw instanceof Array)) return []
    var out = []
    for (var i = 0; i < raw.length && out.length < 32; i++) {
      var f = raw[i]
      if (!f || typeof f.id !== "string" || !/^[a-z0-9]+\/[a-z0-9]+$/.test(f.id)) continue
      out.push({
        id: f.id,
        label: String(f.label || f.id).slice(0, 48),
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

  function setSpeed(id, percent) {
    var p = Object.assign({}, pending); p[id] = Math.round(percent); pending = p
    runPrivileged(["set", id, String(Math.round(percent))])
  }

  function setAuto(id) {
    pending = ({})
    runPrivileged(["auto", id])
  }

  function modeText(f) {
    if (f.mode === "manual" && f.percent !== null) return strings.t("mode.manual").arg(Commons.I18n.formatNumber(f.percent))
    if (f.mode === "full") return strings.t("mode.full")
    if (f.mode === "auto") return strings.t("mode.auto")
    return strings.t("mode.unknown")
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: listProc
    command: [root.localTool, "list"]
    stdout: StdioCollector {
      onStreamFinished: {
        var parsed = []
        try { parsed = JSON.parse(String(text || "[]")) } catch (e) { parsed = [] }
        root.fans = root.sanitizeFans(parsed)
        root.loaded = true
      }
    }
  }

  Process {
    id: writeProc
    stderr: StdioCollector { id: writeErr }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        var msg = String(writeErr.text || "").trim().split("\n")[0].slice(0, 160)
        // sudo -n fails with exit 1 and "a password is required" when the
        // sudoers rule is missing; a missing binary reads "command not found".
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
    interval: (root.popupOpen ? 2 : root.refreshSec) * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  onPopupOpenChanged: if (popupOpen) refresh()

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.showRpm && root.spinning.length > 0
      ? "󰈐 " + Commons.I18n.formatNumber(root.maxRpm)
      : (root.anyManual ? "󱑮" : "󰈐")
    active: root.anyManual
    tooltipText: root.fans.length === 0
      ? strings.t("tooltip.none")
      : strings.t("tooltip").arg(root.spinning.map(f => f.label + " " + Commons.I18n.formatNumber(f.rpm)).join(", ") || strings.tn("fanCount", root.fans.length).arg(root.fans.length))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.setAuto("all")
      else root.popupOpen = !root.popupOpen
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(320))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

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

      // Many fans (desktops with several headers) scroll inside a capped area
      // instead of growing the card past the screen.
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
          spacing: Style.space(10)

      Repeater {
        model: root.fans

        Column {
          id: fanRow
          required property var modelData
          width: fanColumn.width
          spacing: Style.space(4)

          readonly property int shownPercent: root.pending[modelData.id] !== undefined
            ? root.pending[modelData.id]
            : (modelData.percent !== null ? modelData.percent : 0)

          Item {
            width: parent.width
            height: Math.max(nameText.implicitHeight, autoButton.implicitHeight)

            Column {
              anchors.left: parent.left
              anchors.right: autoButton.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter

              Text {
                id: nameText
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
            value: fanRow.shownPercent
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

      Button {
        visible: root.fans.some(f => f.controllable)
        width: parent.width
        bordered: true
        text: strings.t("allAuto")
        onClicked: root.setAuto("all")
      }
    }
  }
}
