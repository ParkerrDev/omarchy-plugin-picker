import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root
  property var shell: null
  property var manifest: null
  property bool opened: false
  property string mode: "browse"
  property string helper: decodeURIComponent(String(Qt.resolvedUrl("picker.py")).replace(/^file:\/\//, ""))
  property int serial: 0
  property int total: 0
  property bool waiting: true
  property bool more: false
  property bool stale: false
  property string error: ""
  property string stage: ""
  property string installing: ""
  property var detail: null
  property string picture: ""
  property bool copied: false
  readonly property var current: list.currentIndex >= 0 && list.currentIndex < results.count ? results.get(list.currentIndex) : null
  readonly property color ink: Commons.Color.menu.text
  readonly property color accent: Commons.Color.menu.selectedText
  readonly property int pad: Style.spacing.rowPaddingX
  readonly property int line: Math.max(Style.space(34), Style.font.body + Style.spacing.lg * 2)
  readonly property int row: line + Style.font.bodySmall + Style.spacing.sm
  readonly property int capacity: Math.max(1, Math.min(7, Math.floor((panel.height - 2 * Style.gapsOut
    - card.contentTopInset - card.contentBottomInset - 3 * line - 3 * Style.spacing.md) / row)))
  readonly property bool ready: opened && panel.contentRevealed && field.activeFocus && !waiting
  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  ListModel { id: results }

  function open(payload) {
    if (opened) return
    let params = {}
    try { params = JSON.parse(payload || "{}") } catch (e) {}
    mode = params?.mode === "install" ? "install" : "browse"
    opened = true
    waiting = true
    engine.running = true
    Qt.callLater(() => field.forceActiveFocus())
  }

  function close() {
    opened = false
    serial++
    debounce.stop()
    engine.running = false
    show(null)
    results.clear()
    field.clear()
    total = 0
    more = false
    error = ""
    stage = ""
    stale = false
  }

  function dismiss() {
    close()
    if (shell) shell.hide(manifest ? manifest.id : "io.github.parkerrdev.plugins")
  }

  function ask(offset, refresh) {
    if (!opened || !engine.running || stage) return
    debounce.stop()
    error = ""
    if (offset) more = true
    else {
      waiting = true
      more = false
      results.clear()
      total = 0
    }
    engine.write(JSON.stringify({serial: ++serial, query: field.text, mode: mode, offset: offset, refresh: refresh}) + "\n")
  }

  function receive(msg) {
    if (!opened) return
    if (msg.serial !== undefined && msg.serial !== serial) return
    if (msg.error) {
      error = msg.error
      waiting = false
      more = false
      stage = ""
    } else if (msg.stage === "reloading") dismiss()
    else if (msg.stage) stage = msg.stage
    else if (msg.done) dismiss()
    else if (msg.serial === serial) {
      stale = msg.stale
      total = msg.total
      for (let entry of msg.rows) {
        delete entry.tags
        results.append(entry)
      }
      if (!msg.offset) list.currentIndex = results.count ? 0 : -1
      waiting = false
      more = false
    }
  }

  function label(entry) {
    if (!entry) return ""
    if (entry.installed) return strings.t(entry.installed)
    return strings.t(entry.status === "available" && entry.kind === "Bar" ? "bar" : entry.status)
  }

  function canInstall(entry) {
    return entry && !entry.installed && entry.status === "available"
  }

  function show(entry) {
    if ((stage || waiting) && entry) return
    preview.running = false
    detail = entry
    picture = ""
    copied = false
    if (entry && entry.preview) {
      preview.command = ["python3", "-B", helper, "preview", entry.preview]
      preview.running = true
    }
  }

  function copySource() {
    if (!detail?.repo) return
    Quickshell.clipboardText = detail.repo
    copied = true
  }

  function accept(entry) {
    if (waiting || !entry || stage || error) return
    if (!canInstall(entry)) {
      if (!detail) show(entry)
      return
    }
    installing = entry.name
    stage = "downloading"
    engine.write(JSON.stringify({install: entry.id, repo: entry.repo, revision: entry.revision}) + "\n")
  }

  function refresh() {
    if (stage) return
    show(null)
    if (!engine.running) engine.running = true
    else ask(0, true)
  }

  function nextPage() {
    if (!waiting && !more && !detail && !stage && !error && results.count < total)
      ask(results.count, false)
  }

  Timer { id: debounce; interval: 35; onTriggered: root.ask(0, false) }
  Process {
    id: engine
    command: ["python3", "-B", root.helper, "menu"]
    stdinEnabled: true
    onStarted: root.ask(0, false)
    stdout: SplitParser {
      onRead: data => {
        try { root.receive(JSON.parse(data)) }
        catch (e) { root.receive({error: strings.t("failed")}) }
      }
    }
    onExited: if (root.opened) root.receive({error: strings.t("failed")})
  }
  Process {
    id: preview
    stdout: StdioCollector {
      onStreamFinished: {
        if (!root.detail || !text.trim()) return
        const response = JSON.parse(text)
        if (response.path === root.detail.preview && response.url.startsWith("file:///")) root.picture = response.url
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.body
    verticalAlignment: Text.AlignVCenter
    elide: Text.ElideRight
  }

  component Action: Label {
    id: control
    signal clicked()
    height: root.line
    width: implicitWidth + 2 * root.pad
    horizontalAlignment: Text.AlignHCenter
    color: hit.containsMouse ? root.accent : root.ink
    opacity: !enabled ? 0.62 : hit.pressed && hit.containsMouse ? 0.5 : 1
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: if (enabled) clicked()
    MouseArea {
      id: hit
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: control.clicked()
    }
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "omarchy-menu"
    Rectangle { anchors.fill: parent; color: Commons.Color.menu.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    Item {
      id: keys
      Keys.onPressed: event => {
        const k = event.key
        const ctrl = event.modifiers & Qt.ControlModifier
        if (k === Qt.Key_Escape) {
          if (root.stage) root.dismiss()
          else if (root.detail) root.show(null)
          else if (field.text) field.clear()
          else root.dismiss()
        } else if (root.stage) {
          event.accepted = true
          return
        } else if (ctrl && k === Qt.Key_R) root.refresh()
        else if (k === Qt.Key_Tab) root.show(root.detail ? null : root.current)
        else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
          if (!event.isAutoRepeat) root.accept(root.detail || root.current)
        } else if (root.detail) {
          if (ctrl && k === Qt.Key_C) root.copySource()
          else if (k === Qt.Key_Down || k === Qt.Key_Up)
            info.contentY = Math.max(0, Math.min(info.contentHeight - info.height, info.contentY + (k === Qt.Key_Down ? root.line : -root.line)))
        } else if ([Qt.Key_Down, Qt.Key_Up, Qt.Key_PageDown, Qt.Key_PageUp].includes(k)) {
          let step = k === Qt.Key_Down ? 1 : k === Qt.Key_Up ? -1 : k === Qt.Key_PageDown ? root.capacity : -root.capacity
          if (results.count) list.currentIndex = Math.max(0, Math.min(results.count - 1, list.currentIndex + step))
        } else return
        event.accepted = true
      }
    }

    BorderSurface {
      id: card
      width: Math.min(Style.space(550), panel.width - 2 * Style.gapsOut)
      height: column.implicitHeight + contentTopInset + contentBottomInset
      anchors.centerIn: parent
      radius: Style.cornerRadius
      color: Commons.Color.menu.background
      borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))
      padding: Style.spacing.panelPadding
      MouseArea { anchors.fill: parent }

      Column {
        id: column
        x: card.contentLeftInset
        y: card.contentTopInset
        width: card.width - card.contentLeftInset - card.contentRightInset
        spacing: Style.spacing.md

        Item {
          width: parent.width
          height: root.line
          Action {
            id: home
            width: root.line
            enabled: !!root.detail && !root.stage
            text: root.detail ? (Commons.I18n.rightToLeft ? "" : "") : "󰐱"
            font.pixelSize: Style.font.title
            Accessible.name: root.detail ? strings.t("back") : strings.t(root.mode)
            onClicked: root.show(null)
          }
          Label {
            anchors.left: home.right
            anchors.right: count.left
            height: parent.height
            text: root.detail?.name || strings.t(root.mode)
            font.bold: true
            font.pixelSize: Style.font.heading
          }
          Label {
            id: count
            anchors.right: reload.left
            height: parent.height
            width: Math.min(implicitWidth, parent.width * 0.34)
            opacity: 0.72
            font.pixelSize: Style.font.bodySmall
            text: root.detail ? root.detail.version : root.waiting || root.error ? "" :
              strings.tn("total",root.total).arg(Commons.I18n.formatNumber(root.total))
          }
          Action {
            id: reload
            anchors.right: parent.right
            width: root.line
            enabled: !root.waiting && !root.stage
            text: "󰑐"
            Accessible.name: strings.t("refresh")
            onClicked: root.refresh()
          }
        }

        Item {
          width: parent.width
          opacity: root.detail ? 0 : 1
          height: root.detail ? 0 : root.line
          Rectangle {
            anchors.fill: parent
            color: root.ink
            opacity: 0.06
            radius: Math.min(Style.cornerRadius, Style.space(8))
          }
          Label {
            anchors.fill: parent
            leftPadding: root.pad
            text: strings.t("search")
            opacity: 0.6
            visible: !field.text
          }
          TextInput {
            id: field
            anchors.fill: parent
            focus: true
            color: root.ink
            leftPadding: root.pad
            rightPadding: root.pad
            clip: true
            maximumLength: 200
            selectByMouse: true
            readOnly: !!root.stage || !!root.detail
            font.family: Style.font.menuFamily
            font.pixelSize: Style.font.body
            verticalAlignment: TextInput.AlignVCenter
            Keys.forwardTo: [keys]
            onTextChanged: if (root.opened && !root.stage) {
              root.serial++
              root.waiting = true
              debounce.restart()
            }
          }
        }

        Item {
          width: parent.width
          height: root.capacity * root.row + (root.detail ? root.line + column.spacing : 0)
          Label {
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            visible: !root.detail && !results.count
            text: root.error || strings.t(root.waiting ? "loading" : "empty")
          }
          ListView {
            id: list
            anchors.fill: parent
            clip: true
            visible: !root.detail
            model: results
            boundsBehavior: Flickable.StopAtBounds
            highlightMoveDuration: 0
            highlightResizeDuration: 0
            onContentYChanged: if (contentY + height > contentHeight - 4 * root.row) root.nextPage()
            HoverHandler {
              id: pointer
              property point previous: Qt.point(-1,-1)
              onPointChanged: {
                const pos = point.position
                if (previous.x >= 0 && (previous.x !== pos.x || previous.y !== pos.y)
                    && !root.waiting && !root.stage && !list.moving) {
                  const hit = list.indexAt(pos.x, pos.y + list.contentY)
                  if (hit >= 0) list.currentIndex = hit
                }
                previous = Qt.point(pos.x, pos.y)
              }
            }
            delegate: Rectangle {
              id: cell
              required property int index
              readonly property var entry: results.get(index)
              readonly property bool selected: ListView.isCurrentItem
              width: list.width
              height: root.row
              radius: Math.min(Style.cornerRadius,Style.space(9))
              color: selected ? Commons.Color.menu.selectedBackground : "transparent"
              opacity: hover.pressed && hover.containsMouse ? 0.65 : 1
              MouseArea {
                id: hover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { list.currentIndex = cell.index; root.show(cell.entry) }
              }
              Column {
                anchors.left: parent.left
                anchors.leftMargin: root.pad
                anchors.right: button.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.xxs
                Row {
                  width: parent.width
                  spacing: Style.spacing.lg
                  Label {
                    id: entryName
                    width: Math.min(implicitWidth, parent.width * 0.58)
                    text: cell.entry?.name || ""
                    color: cell.selected ? root.accent : root.ink
                    font.bold: cell.selected
                  }
                  Label {
                    width: Math.max(0, parent.width - entryName.width - parent.spacing - Style.spacing.sm)
                    readonly property string owner: (cell.entry?.repo || "").split("/")[3] || cell.entry?.author || ""
                    text: root.canInstall(cell.entry) && !cell.entry.verified ? strings.t("publisher").arg(owner) : owner
                    font.pixelSize: Style.font.bodySmall
                    opacity: 0.7
                  }
                }
                Label {
                  width: parent.width
                  text: cell.entry?.description || cell.entry?.kind || ""
                  font.pixelSize: Style.font.bodySmall
                  opacity: 0.78
                }
              }
              Action {
                id: button
                anchors.right: parent.right
                height: parent.height
                width: Math.min(parent.width * 0.32, Math.max(Style.space(112), implicitWidth + 2 * root.pad))
                text: cell.selected && root.canInstall(cell.entry) ? strings.t("enter").arg(root.label(cell.entry)) : root.label(cell.entry)
                font.pixelSize: Style.font.bodySmall
                color: root.canInstall(cell.entry) ? root.accent : root.ink
                enabled: !root.stage && !root.waiting
                Accessible.name: text + " " + (cell.entry?.name || "")
                onClicked: { list.currentIndex = cell.index; root.accept(cell.entry) }
              }
            }
          }

          Flickable {
            id: info
            visible: !!root.detail
            anchors.fill: parent
            contentHeight: specs.implicitHeight
            onVisibleChanged: contentY = 0
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Column {
              id: specs
              x: root.pad
              width: info.width - 2 * root.pad
              spacing: Style.spacing.lg
              Label { width: parent.width; text: root.detail?.repo || root.detail?.id || ""; color: root.accent; elide: Text.ElideMiddle }
              Label {
                width: parent.width
                text: root.detail ? [root.detail.kind, root.detail.id, strings.t(root.detail.status === "available" ? (root.detail.verified ? "verified" : "unverified") : root.detail.status)].join("  ·  ") : ""
                font.pixelSize: Style.font.bodySmall
                opacity: 0.78
              }
              Item {
                width: parent.width
                visible: !!root.detail?.preview
                height: Math.min(info.height * 0.54, Style.space(195))
                Label {
                  anchors.centerIn: parent
                  visible: image.status !== Image.Ready
                  text: strings.t(preview.running || image.status === Image.Loading ? "getting" : "noPreview")
                }
                Image {
                  id: image
                  source: root.picture
                  anchors.fill: parent
                  asynchronous: true
                  fillMode: Image.PreserveAspectFit
                  sourceSize: Qt.size(1024,720)
                }
              }
              Label { width: parent.width; text: root.detail?.description || ""; wrapMode: Text.Wrap; elide: Text.ElideNone }
              Label {
                width: parent.width
                visible: !!text
                text: root.detail?.note || ""
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                opacity: 0.8
              }
              Action { visible: !!root.detail?.repo; text: strings.t(root.copied ? "copied" : "source"); onClicked: root.copySource() }
            }
          }
        }

        Item {
          width: parent.width
          height: root.line
          Label {
            anchors.left: parent.left
            anchors.leftMargin: root.pad
            anchors.right: hint.left
            height: parent.height
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
            maximumLineCount: 2
            opacity: 0.84
            text: root.stage ? strings.t(root.stage).arg(root.installing) : root.error ? (results.count ? root.error : "") : strings.t(root.stale ? "stale" : "trust")
          }
          Action {
            id: hint
            anchors.right: parent.right
            visible: !root.stage
            font.pixelSize: Style.font.bodySmall
            color: root.accent
            text: root.error ? strings.t("retry") : root.detail ? (root.canInstall(root.detail) ? strings.t("enter").arg(root.label(root.detail)) : root.label(root.detail)) : strings.t("details")
            enabled: !!root.error || (!root.waiting && (root.detail ? !!root.canInstall(root.detail) : !!root.current))
            onClicked: {
              if (root.error) root.refresh()
              else if (root.detail) root.accept(root.detail)
              else root.show(root.current)
            }
          }
        }
      }
    }
  }
}
