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
  readonly property bool compact: total > 0 && total <= columns
  readonly property var current: list.currentIndex >= 0 && list.currentIndex < results.count ? results.get(list.currentIndex) : null
  readonly property color ink: Commons.Color.menu.text
  readonly property color accent: Commons.Color.menu.selectedText
  readonly property int pad: Style.spacing.rowPaddingX
  readonly property int line: Math.max(Style.space(34), Style.font.body + Style.spacing.lg * 2)
  readonly property int gap: Style.space(12)
  readonly property int columns: Math.max(1, Math.min(3, Math.floor((column.width + gap) / Style.space(226))))
  readonly property int caption: Math.max(Style.space(58), Style.font.body + Style.font.bodySmall + 3 * Style.spacing.lg)
  readonly property int room: Math.max(caption + gap, panel.height - 2 * Style.gapsOut - card.contentTopInset
    - card.contentBottomInset - 3 * line - 3 * Style.spacing.md)
  readonly property int rows: room >= 2 * (caption + Style.space(92)) + gap ? 2 : 1
  readonly property int row: Math.min(Math.floor((room + gap) / rows),
    caption + gap + Math.round((list.cellWidth - gap) * 9 / 16))
  readonly property int capacity: rows * columns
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
    thumbnails.stop()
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
    }
    engine.write(JSON.stringify({serial: ++serial, query: field.text, mode: mode, offset: offset, refresh: refresh}) + "\n")
  }

  function receive(msg) {
    if (!opened) return
    if (msg.serial !== undefined && msg.serial !== serial) return
    if (msg.preview) {
      const url = msg.url.startsWith("file:///") ? msg.url : ""
      for (let i = 0; i < results.count; ++i) {
        if (results.get(i).preview === msg.preview) {
          results.setProperty(i, "art", url)
          results.setProperty(i, "failed", !url)
        }
      }
      if (detail?.preview === msg.preview) picture = url
    } else if (msg.error) {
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
      if (!msg.offset) results.clear()
      for (let entry of msg.rows) {
        delete entry.tags
        entry.failed = false
        results.append(entry)
      }
      if (!msg.offset) {
        list.currentIndex = results.count ? 0 : -1
        list.positionViewAtBeginning()
      }
      thumbnails.restart()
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
    return !!entry && !entry.installed && entry.status === "available"
  }

  function show(entry) {
    if ((stage || waiting || error) && entry) return
    detail = entry
    picture = entry?.art || ""
    copied = false
    thumbnails.restart()
  }

  function fetchVisible() {
    if (!opened || waiting || stage || !engine.running) return
    const first = Math.max(0, Math.floor((list.contentY - list.originY) / row)) * columns
    const paths = []
    if (detail?.preview && !picture) paths.push(detail.preview)
    for (let i = first; i < Math.min(results.count, first + capacity + columns); ++i) {
      const item = results.get(i)
      if (item.preview && !item.art && !item.failed) paths.push(item.preview)
    }
    engine.write(JSON.stringify({images:paths}) + "\n")
  }

  function navigate(key) {
    if (!results.count) return
    const rtl = Commons.I18n.rightToLeft ? -1 : 1
    let step = 0
    if (key === Qt.Key_Left || key === Qt.Key_Right) step = key === Qt.Key_Left ? -rtl : rtl
    else if (key === Qt.Key_Up || key === Qt.Key_Down) step = key === Qt.Key_Up ? -columns : columns
    else step = key === Qt.Key_PageUp ? -capacity : capacity
    list.currentIndex = Math.max(0, Math.min(results.count - 1, list.currentIndex + step))
    list.positionViewAtIndex(list.currentIndex, GridView.Contain)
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
  Timer { id: thumbnails; interval: 140; onTriggered: root.fetchVisible() }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.body
    verticalAlignment: Text.AlignVCenter
    elide: Text.ElideRight
  }

  component Monogram: Rectangle {
    id: logo
    required property var entry
    readonly property string name: entry?.name || ""
    readonly property int seed: {
      const key = entry?.id || name
      let value = 0
      for (let i = 0; i < key.length; ++i) value = (value * 31 + key.charCodeAt(i)) >>> 0
      return value & 0x7fffffff
    }
    readonly property real hue: (seed % 360) / 360
    readonly property color tint: Qt.hsla(hue, 0.8, 0.8, 1)
    gradient: Gradient {
      orientation: Gradient.Horizontal
      GradientStop { position: 0; color: Qt.hsla(logo.hue, 0.55, 0.15, 1) }
      GradientStop { position: 1; color: Qt.hsla(logo.hue, 0.46, 0.29, 1) }
    }
    Label {
      anchors.left: parent.left
      anchors.leftMargin: parent.width * 0.09
      anchors.verticalCenter: parent.verticalCenter
      font.pixelSize: Math.round(Math.min(parent.height * 0.47, parent.width * 0.24))
      font.bold: true
      color: logo.tint
      text: logo.name.split(/[ ._-]+/).slice(0,2).map(part => Array.from(part)[0] || "").join("").toUpperCase()
    }
    Grid {
      anchors.right: parent.right
      anchors.rightMargin: parent.width * 0.08
      anchors.verticalCenter: parent.verticalCenter
      columns: 5
      spacing: Math.ceil(logo.height / 40)
      Repeater {
        model: 25
        Rectangle {
          required property int index
          width: Math.floor(Math.min(logo.height, logo.width * 0.46) * 0.11)
          height: width
          radius: width * 0.21
          color: logo.tint
          opacity: (logo.seed >>> index) & 1 ? 0.85 : 0.12
        }
      }
    }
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
        } else if (!ctrl && [Qt.Key_Left, Qt.Key_Right, Qt.Key_Down, Qt.Key_Up, Qt.Key_PageDown, Qt.Key_PageUp].includes(k)) {
          root.navigate(k)
        } else return
        event.accepted = true
      }
    }

    BorderSurface {
      id: card
      width: Math.min(Style.space(860), panel.width - 2 * Style.gapsOut)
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
            text: root.detail ? (Commons.I18n.rightToLeft ? "" : "") : ""
            font.pixelSize: Style.font.title
            Accessible.name: root.detail ? strings.t("back") : strings.t(root.mode)
            onClicked: root.show(null)
          }
          Image {
            anchors.centerIn: home
            visible: !root.detail
            source: Qt.resolvedUrl("mark.svg")
            width: Math.round(root.line * 0.64)
            height: width
            sourceSize: Qt.size(width, height)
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
          height: (root.compact && !root.detail ? 1 : root.rows) * root.row - root.gap
            + (root.detail ? root.line + column.spacing : 0)
          Label {
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            visible: !root.detail && !results.count
            text: root.error || strings.t(root.waiting ? "loading" : "empty")
          }
          GridView {
            id: list
            width: parent.width + root.gap
            height: parent.height + root.gap
            cellWidth: Math.floor(width / root.columns)
            cellHeight: root.row
            clip: true
            visible: !root.detail
            model: results
            boundsBehavior: Flickable.StopAtBounds
            highlightMoveDuration: 0
            keyNavigationEnabled: false
            onContentYChanged: {
              thumbnails.restart()
              if (contentY + height > contentHeight - 2 * root.row) root.nextPage()
            }
            onWidthChanged: thumbnails.restart()
            onHeightChanged: thumbnails.restart()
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
            delegate: Item {
              id: cell
              required property int index
              required property string art
              readonly property var entry: results.get(index)
              readonly property bool selected: GridView.isCurrentItem
              readonly property bool available: root.canInstall(entry)
              readonly property string owner: (entry?.repo || "").split("/")[3] || entry?.author || entry?.kind || ""
              width: list.cellWidth
              height: list.cellHeight

              Rectangle {
                id: tile
                width: parent.width - root.gap
                height: parent.height - root.gap
                color: cell.selected ? Commons.Color.menu.selectedBackground : Qt.alpha(root.ink, 0.05)
                radius: Math.min(Style.cornerRadius, Style.space(12))
                border.color: cell.selected ? root.accent : Qt.alpha(root.ink, 0.13)
                border.width: cell.selected ? Math.max(2, Style.space(2)) : 1
                opacity: hover.pressed && hover.containsMouse ? 0.75 : 1

                Item {
                  id: cover
                  anchors { left: parent.left; top: parent.top; right: parent.right; margins: Style.space(5) }
                  height: Math.max(0, tile.height - root.caption - Style.space(5))
                  clip: true
                  Rectangle { anchors.fill: parent; color: "#101013" }
                  Loader {
                    anchors.fill: parent
                    active: artwork.status !== Image.Ready
                    sourceComponent: Monogram { entry: cell.entry }
                  }
                  Image {
                    id: artwork
                    anchors.fill: parent
                    asynchronous: true
                    source: cell.art
                    sourceSize: Qt.size(720, 450)
                    fillMode: Image.PreserveAspectFit
                    visible: status === Image.Ready
                  }
                  Rectangle {
                    anchors { bottom: parent.bottom; right: parent.right; margins: Style.spacing.sm }
                    width: warning.implicitWidth + Style.spacing.lg * 2
                    height: warning.implicitHeight + Style.spacing.sm * 2
                    color: "#e0181818"
                    visible: cell.available && !cell.entry.verified
                    radius: Math.min(Style.cornerRadius, Style.space(5))
                    Label {
                      id: warning
                      anchors.centerIn: parent
                      text: strings.t("unverified")
                      font.pixelSize: Style.font.bodySmall
                      color: "#ffdb92"
                    }
                  }
                }
                MouseArea {
                  id: hover
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { list.currentIndex = cell.index; root.show(cell.entry) }
                }
                Item {
                  anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: root.pad; rightMargin: root.pad }
                  height: root.caption
                  Column {
                    anchors.left: parent.left
                    anchors.right: control.left
                    anchors.rightMargin: Style.spacing.md
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.spacing.xxs
                    Label {
                      width: parent.width
                      text: cell.entry?.name || ""
                      font.bold: true
                      elide: Text.ElideMiddle
                      color: cell.selected ? root.accent : root.ink
                    }
                    Label {
                      width: parent.width
                      text: cell.owner
                      font.pixelSize: Style.font.bodySmall
                      elide: Text.ElideMiddle
                      opacity: 0.76
                    }
                  }
                  Rectangle {
                    id: control
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(parent.width * 0.48, button.implicitWidth + 2 * Style.spacing.lg)
                    height: root.line - Style.spacing.sm
                    radius: Math.min(Style.cornerRadius, Style.space(7))
                    color: !cell.available ? "transparent" : cell.selected ? root.accent : Qt.alpha(root.accent, 0.12)
                    Action {
                      id: button
                      anchors.fill: parent
                      text: root.label(cell.entry)
                      font.pixelSize: Style.font.bodySmall
                      font.bold: cell.available
                      color: !cell.available ? root.ink : cell.selected ? Commons.Color.menu.background : root.accent
                      enabled: !root.stage && !root.waiting
                      Accessible.name: text + " " + (cell.entry?.name || "")
                      onClicked: { list.currentIndex = cell.index; root.accept(cell.entry) }
                    }
                  }
                }
              }
            }
          }

          Column {
            visible: !root.detail && root.total === 1 && root.columns > 1
            x: list.cellWidth + root.pad
            width: Math.max(0, parent.width - x - root.pad)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.lg
            Label {
              width: parent.width
              text: [root.current?.kind, root.current?.version].filter(Boolean).join("  ·  ")
              color: root.accent
              font.bold: true
            }
            Label {
              width: parent.width
              text: root.current?.description || root.current?.note || ""
              wrapMode: Text.Wrap
              maximumLineCount: 4
            }
            Label {
              width: parent.width
              text: root.current?.repo || root.current?.id || ""
              font.pixelSize: Style.font.bodySmall
              opacity: 0.72
              elide: Text.ElideMiddle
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
                height: Math.min(info.height * 0.54, Style.space(260))
                Label {
                  anchors.centerIn: parent
                  visible: image.status !== Image.Ready
                  text: strings.t(root.detail?.failed || image.status === Image.Error ? "noPreview" : "getting")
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
