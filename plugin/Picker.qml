pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root
  readonly property var menuColors: Commons.Color.menu
  readonly property var typeface: Style.font
  readonly property var sizes: Style.spacing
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
  property bool favorites: false
  property string pendingHeart: ""
  property string feedback: ""
  property var counts: ({})
  readonly property int heartCount: Math.max(detail?.knownHearts ?? -1, counts.hearts ?? -1)
  readonly property color actionFill: Qt.rgba(accent.r, accent.g, accent.b, 1)
  readonly property color actionText: contrast(actionFill)
  readonly property color inactiveFill: Qt.tint(Qt.rgba(menuColors.background.r, menuColors.background.g, menuColors.background.b, 1), Qt.alpha(accent, 0.19))
  readonly property color inactiveText: contrast(inactiveFill)
  readonly property color love: contrast(ink) === "#000000" ? "#ff97ab" : "#ac2144"

  function contrast(fill) {
    function linear(value) {
      return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)
    }
    const luma = 0.2126 * linear(fill.r) + 0.7152 * linear(fill.g) + 0.0722 * linear(fill.b)
    return luma > 0.179 ? "#000000" : "#ffffff"
  }
  readonly property bool compact: total > 0 && total <= columns
  readonly property var current: list.currentIndex >= 0 && list.currentIndex < results.count ? results.get(list.currentIndex) : null
  readonly property color ink: root.menuColors.text
  readonly property color accent: root.menuColors.selectedText
  readonly property int pad: root.sizes.rowPaddingX
  readonly property int line: Math.max(Style.space(34), root.typeface.body + root.sizes.lg * 2)
  readonly property int gap: Style.space(12)
  readonly property int columns: Math.max(1, Math.min(3, Math.floor((column.width + gap) / Style.space(226))))
  readonly property int caption: Math.max(Style.space(58), root.typeface.body + root.typeface.bodySmall + 3 * root.sizes.lg)
  readonly property int room: Math.max(caption + gap, panel.height - 2 * Style.gapsOut - card.contentTopInset
    - card.contentBottomInset - 3 * line - 3 * root.sizes.md)
  readonly property int rows: room >= 2 * (caption + Style.space(92)) + gap ? 2 : 1
  readonly property int row: Math.min(Math.floor((room + gap) / rows),
    caption + gap + Math.round((list.cellWidth - gap) * 9 / 16))
  readonly property int capacity: rows * columns
  readonly property bool ready: opened && panel.contentRevealed && field.activeFocus && !waiting
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  ListModel { id: results }

  function open(payload) {
    if (opened) return
    let params = {}
    try { params = JSON.parse(payload || "{}") } catch (e) {}
    mode = params?.mode === "install" ? "install" : "browse"
    favorites = false
    pendingHeart = ""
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
    engine.write(JSON.stringify({serial: ++serial, query: field.text, mode: mode, favorites: favorites, offset: offset, refresh: refresh}) + "\n")
  }

  function receive(msg) {
    if (!opened) return
    if (msg.serial !== undefined && msg.serial !== serial) return
    if (msg.engagement) {
      if (msg.reaction) {
        pendingHeart = ""
        if (msg.ok) {
          for (let i = 0; i < results.count; i++) {
            if (results.get(i).id !== msg.engagement) continue
            results.setProperty(i, "hearted", true)
            if (msg.numbers.hearts >= 0) results.setProperty(i, "knownHearts", msg.numbers.hearts)
          }
        }
        if (detail?.id === msg.engagement)
          feedback = strings.t(!msg.ok ? "heartError" : msg.numbers.hearts >= 0 ? "sent" : "counted")
      }
      if (msg.ok && detail?.id === msg.engagement)
        counts = Object.assign({}, counts, msg.numbers)
    } else if (msg.preview) {
      const url = msg.url.startsWith("file:///") ? msg.url : ""
      for (let i = 0; i < results.count; ++i) {
        if (results.get(i).preview === msg.preview) {
          results.setProperty(i, "art", url)
          results.setProperty(i, "failed", !url)
        }
      }
      if (url && (detail?.artwork === msg.preview || (detail?.preview === msg.preview && !picture))) picture = url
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
        entry.tagList = JSON.stringify(entry.tags)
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
    info.contentY = 0
    feedback = ""
    counts = ({})
    if (entry && entry.status !== "builtin")
      engine.write(JSON.stringify({stats: entry.id}) + "\n")
    copied = false
    thumbnails.restart()
  }

  function react() {
    if (pendingHeart || !detail || detail.hearted || stage || detail.status === "builtin") return
    pendingHeart = detail.id
    feedback = ""
    engine.write(JSON.stringify({heart: detail.id}) + "\n")
  }

  function filterHearts() {
    if (stage || waiting || detail) return
    favorites = !favorites
    ask(0, false)
    field.forceActiveFocus()
  }

  function searchTag(tag) {
    if (stage) return
    show(null)
    favorites = false
    field.text = "tag:" + tag
    field.forceActiveFocus()
    field.selectAll()
  }

  function moveDetail(step) {
    if (!detail || waiting || stage) return
    const next = list.currentIndex + step
    if (next < 0 || next >= results.count) return
    list.currentIndex = next
    list.positionViewAtIndex(next, GridView.Contain)
    show(results.get(next))
    if (next >= results.count - root.columns && results.count < total && !more)
      ask(results.count, false)
  }

  function fetchVisible() {
    if (!opened || waiting || stage || !engine.running) return
    const first = Math.max(0, Math.floor((list.contentY - list.originY) / row)) * columns
    const paths = []
    if (detail?.artwork) paths.push(detail.artwork)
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
    font.family: root.typeface.menuFamily
    font.pixelSize: root.typeface.body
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
    readonly property bool hovered: hit.containsMouse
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
    Rectangle { anchors.fill: parent; color: root.menuColors.scrim }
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
          else if (root.favorites) root.filterHearts()
          else root.dismiss()
        } else if (root.stage) {
          event.accepted = true
          return
        } else if (ctrl && k === Qt.Key_R) root.refresh()
        else if (ctrl && k === Qt.Key_H && !event.isAutoRepeat) {
          if (root.detail) root.react()
          else root.filterHearts()
        }
        else if (k === Qt.Key_Tab) root.show(root.detail ? null : root.current)
        else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
          if (!event.isAutoRepeat) root.accept(root.detail || root.current)
        } else if (root.detail) {
          if (ctrl && k === Qt.Key_C) root.copySource()
          else if (k === Qt.Key_Left || k === Qt.Key_Right)
            root.moveDetail((k === Qt.Key_Left ? -1 : 1) * (Commons.I18n.rightToLeft ? -1 : 1))
          else if (k === Qt.Key_PageDown || k === Qt.Key_PageUp)
            info.contentY = Math.max(0, Math.min(info.contentHeight - info.height, info.contentY + (k === Qt.Key_PageDown ? info.height : -info.height)))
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
      color: root.menuColors.background
      borderSpec: Border.surfaceSpec("menu", "border", root.menuColors.border, Math.max(1, Style.space(2)))
      padding: root.sizes.panelPadding
      MouseArea { anchors.fill: parent }

      Column {
        id: column
        x: card.contentLeftInset
        y: card.contentTopInset
        width: card.width - card.contentLeftInset - card.contentRightInset
        spacing: root.sizes.md

        Item {
          width: parent.width
          height: root.line
          Action {
            id: home
            width: root.line
            enabled: !!root.detail && !root.stage
            text: root.detail ? (Commons.I18n.rightToLeft ? "" : "") : ""
            font.pixelSize: root.typeface.title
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
            font.pixelSize: root.typeface.heading
          }
          Label {
            id: count
            anchors.right: heartsButton.left
            height: parent.height
            width: Math.min(implicitWidth, parent.width * 0.34)
            opacity: 0.72
            font.pixelSize: root.typeface.bodySmall
            text: root.detail ? root.detail.version : root.waiting || root.error ? "" :
              strings.tn("total",root.total).arg(Commons.I18n.formatNumber(root.total))
          }
          Action {
            id: heartsButton
            anchors.right: reload.left
            readonly property bool active: root.detail ? root.detail.hearted : root.favorites
            visible: root.detail?.status !== "builtin"
            enabled: !root.stage && !root.waiting && !(root.detail && (root.pendingHeart || active))
            width: visible ? Math.min(parent.width * 0.31, implicitWidth + 2 * root.pad) : 0
            color: active ? root.love : root.ink
            opacity: active ? 1 : enabled ? 1 : 0.6
            text: root.detail ? (root.pendingHeart === root.detail.id ? "…" : (active ? "  " : "  ") +
                (root.heartCount >= 0 ? Commons.I18n.formatNumber(root.heartCount) : strings.t(active ? "hearted" : "heart"))) :
                (active ? "  " : "  ") + strings.t("hearted")
            Accessible.name: strings.t(root.detail ? (active ? "hearted" : "heart") : "filterHearts")
            onClicked: root.detail ? root.react() : root.filterHearts()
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
            font.family: root.typeface.menuFamily
            font.pixelSize: root.typeface.body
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
          height: root.detail ? Math.min(root.room + root.line + column.spacing - root.gap,
            Math.max(Style.space(285), info.contentHeight)) :
            (root.compact ? 1 : root.rows) * root.row - root.gap
          Label {
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            visible: !root.detail && !results.count
            text: root.error || strings.t(root.waiting ? "loading" : root.favorites && !field.text ? "noHearts" : "empty")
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
                color: cell.selected ? root.menuColors.selectedBackground : Qt.alpha(root.ink, 0.05)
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
                    anchors { top: parent.top; right: parent.right; margins: root.sizes.sm }
                    visible: !!cell.entry?.hearted
                    width: Style.space(26)
                    height: width
                    radius: width / 2
                    color: "#e0181818"
                    Label { anchors.centerIn: parent; text: ""; color: "#ff97ab" }
                  }
                  Rectangle {
                    anchors { bottom: parent.bottom; right: parent.right; margins: root.sizes.sm }
                    width: warning.implicitWidth + root.sizes.lg * 2
                    height: warning.implicitHeight + root.sizes.sm * 2
                    color: "#e0181818"
                    visible: cell.available && !cell.entry.verified
                    radius: Math.min(Style.cornerRadius, Style.space(5))
                    Label {
                      id: warning
                      anchors.centerIn: parent
                      text: strings.t("unverified")
                      font.pixelSize: root.typeface.bodySmall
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
                    anchors.rightMargin: root.sizes.md
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: root.sizes.xxs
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
                      font.pixelSize: root.typeface.bodySmall
                      elide: Text.ElideMiddle
                      opacity: 0.76
                    }
                  }
                  Rectangle {
                    id: control
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(parent.width * 0.48, button.implicitWidth + 2 * root.sizes.lg)
                    height: root.line - root.sizes.sm
                    radius: Math.min(Style.cornerRadius, Style.space(7))
                    color: !cell.available ? "transparent" : cell.selected ? root.actionFill : root.inactiveFill
                    Action {
                      id: button
                      anchors.fill: parent
                      text: root.label(cell.entry)
                      font.pixelSize: root.typeface.bodySmall
                      font.bold: cell.available
                      color: !cell.available ? root.ink : cell.selected ? root.actionText : root.inactiveText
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
            spacing: root.sizes.lg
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
              font.pixelSize: root.typeface.bodySmall
              opacity: 0.72
              elide: Text.ElideMiddle
            }
          }

          Flickable {
            id: info
            visible: !!root.detail
            anchors.fill: parent
            contentHeight: details.implicitHeight + 2 * root.sizes.md
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            readonly property bool wide: width >= Style.space(630)
            readonly property var entry: root.detail
            readonly property bool builtin: entry?.status === "builtin"
            readonly property var tags: entry ? JSON.parse(entry.tagList) : []
            readonly property string compat: {
              const issues = entry?.issues || ""
              const notes = []
              if (issues.includes("qt612-unqualified-color")) notes.push(strings.t("qtColor"))
              if (issues.includes("third-party-service-restricted")) notes.push(strings.t("service"))
              if (issues.includes("second-quickshell-process")) notes.push(strings.t("secondShell"))
              if (entry?.compatibility === "needs-fixes" && !notes.length) notes.push(strings.t("fixes"))
              return notes.join(" ")
            }
            component Paragraph: Label {
              width: parent.width
              wrapMode: Text.Wrap
              elide: Text.ElideNone
              visible: text.length > 0
            }
            component Fact: Row {
              required property string title
              required property string value
              visible: value.length > 0
              width: parent.width
              spacing: root.sizes.md
              Label {
                width: Math.min(parent.width * 0.37, Style.space(106))
                text: parent.title
                font.pixelSize: root.typeface.bodySmall
                opacity: 0.72
              }
              Paragraph {
                width: parent.width - x
                text: parent.value
                font.pixelSize: root.typeface.bodySmall
              }
            }

            Flow {
              id: details
              x: root.pad
              y: root.sizes.md
              width: info.width - 2 * root.pad
              spacing: Style.space(22)
              Column {
                id: visuals
                width: info.wide ? Math.floor((details.width - details.spacing) * 0.48) : details.width
                spacing: root.sizes.lg
                Rectangle {
                  width: parent.width
                  height: Math.min(Math.round(width * 0.59), Style.space(242))
                  color: "#101013"
                  clip: true
                  Loader {
                    anchors.fill: parent
                    active: image.status !== Image.Ready && !!root.detail
                    sourceComponent: Monogram { entry: root.detail }
                  }
                  Image {
                    id: image
                    source: root.picture
                    anchors.fill: parent
                    asynchronous: true
                    fillMode: Image.PreserveAspectFit
                    sourceSize: Qt.size(1120,720)
                  }
                }
                Column {
                  width: parent.width
                  spacing: root.sizes.sm
                  Fact { title: strings.t("publisher"); value: info.entry?.author || info.entry?.repo.split("/")[3] || "" }
                  Fact { title: strings.t("category"); value: [info.entry?.category, info.entry?.kind].filter((x,i,a) => x && a.indexOf(x) === i).join(" · ") }
                  Fact { title: strings.t("license"); value: info.entry?.license || "" }
                  Fact { title: strings.t("updated"); value: info.entry?.updated || "" }
                  Fact { title: strings.t("pluginId"); value: info.entry?.id || "" }
                }
                Action {
                  id: copyRepo
                  visible: !!info.entry?.repo
                  width: parent.width
                  horizontalAlignment: Text.AlignLeft
                  font.pixelSize: root.typeface.bodySmall
                  text: root.copied ? strings.t("copied") : "  " + (info.entry?.repo || "").replace("https://github.com/", "")
                  elide: Text.ElideMiddle
                  Accessible.name: strings.t("source") + " " + (info.entry?.repo || "")
                  onClicked: root.copySource()
                }
              }
              Column {
                width: info.wide ? details.width - details.spacing - visuals.width : details.width
                spacing: root.sizes.lg
                Paragraph {
                  text: info.entry?.description || ""
                  font.pixelSize: root.typeface.body
                }
                Flow {
                  visible: info.tags.length > 0
                  width: parent.width
                  spacing: root.sizes.sm
                  Repeater {
                    model: info.tags
                    Rectangle {
                      required property string modelData
                      height: Style.space(26)
                      width: Math.min(parent.width, tag.implicitWidth + 2 * root.sizes.lg)
                      radius: Math.min(Style.cornerRadius, Style.space(5))
                      color: Qt.alpha(root.ink, 0.09)
                      Action {
                        id: tag
                        anchors.fill: parent
                        font.pixelSize: root.typeface.bodySmall
                        text: parent.modelData
                        Accessible.name: strings.t("searchTag").arg(text)
                        onClicked: root.searchTag(text)
                      }
                    }
                  }
                }
                Rectangle { width: parent.width; height: 1; color: Qt.alpha(root.ink, 0.18) }
                Column {
                  width: parent.width
                  spacing: root.sizes.sm
                  Paragraph {
                    font.bold: true
                    text: !info.entry ? "" : strings.t(info.entry.status === "available" ? "oneClick" : info.entry.status)
                      + (info.entry.installed ? "  ·  " + strings.t(info.entry.installed) : "")
                  }
                  Paragraph {
                    text: info.entry?.note || ""
                    font.pixelSize: root.typeface.bodySmall
                  }
                  Paragraph {
                    text: info.entry?.problem || ""
                    font.pixelSize: root.typeface.bodySmall
                  }
                  Paragraph {
                    text: info.entry?.kind === "Bar" && info.entry?.status === "available" ? strings.t("barNotice") : ""
                    font.pixelSize: root.typeface.bodySmall
                  }
                }
                Column {
                  width: parent.width
                  spacing: root.sizes.sm
                  visible: !info.builtin && !!info.entry
                  Paragraph {
                    font.bold: true
                    text: strings.t(info.entry?.changed ? "changed" : info.entry?.reviewed ? "snapshot" : "unverified")
                        + (info.entry?.observed ? "  ·  " + info.entry.observed : "")
                  }
                  Paragraph {
                    text: info.entry?.changed ? strings.t("changedNote").arg(info.entry.checked || "…") :
                      strings.t(info.entry?.reviewed ? "snapshotNote" : "unverifiedNote")
                    font.pixelSize: root.typeface.bodySmall
                    opacity: 0.86
                  }
                  Paragraph {
                    text: info.compat
                    font.pixelSize: root.typeface.bodySmall
                  }
                }
                Paragraph {
                  text: [info.entry?.stars ? " " + Commons.I18n.formatNumber(info.entry.stars) + " GitHub" : "",
                       root.counts.views >= 0 ? strings.t("views").arg(Commons.I18n.formatNumber(root.counts.views)) : "",
                       root.counts.copies >= 0 ? strings.t("copies").arg(Commons.I18n.formatNumber(root.counts.copies)) : ""].filter(Boolean).join("   ·   ")
                  font.pixelSize: root.typeface.bodySmall
                  opacity: 0.74
                }
              }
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
            font.pixelSize: root.typeface.bodySmall
            wrapMode: Text.Wrap
            maximumLineCount: 2
            opacity: 0.84
            text: {
              if (root.stage) return strings.t(root.stage).arg(root.installing)
              if (root.error) return results.count ? root.error : ""
              if (root.detail && root.feedback) return root.feedback
              if (heartsButton.hovered) return strings.t(root.detail ? "heartHint" : "filterHint")
              if (root.detail && copyRepo.hovered) return strings.t("copyHint")
              if (root.stale) return strings.t("stale")
              return strings.t(root.detail && !root.canInstall(root.detail) ? "moveHint" : "trust")
            }
          }
          Action {
            id: hint
            anchors.right: parent.right
            visible: !root.stage
            font.pixelSize: root.typeface.bodySmall
            readonly property bool primary: !root.error && !!root.detail && root.canInstall(root.detail)
            color: primary ? root.actionText : root.accent
            font.bold: primary
            Rectangle {
              anchors.fill: parent
              visible: hint.primary
              radius: Math.min(Style.cornerRadius, Style.space(7))
              color: root.actionFill
              z: -1
            }
            text: root.error ? strings.t("retry") : root.detail ? (root.canInstall(root.detail) ? strings.t("enter").arg(root.label(root.detail)) : strings.t("back")) : strings.t("details")
            enabled: !!root.error || (!root.waiting && !!root.current)
            onClicked: {
              if (root.error) root.refresh()
              else if (root.detail && !root.canInstall(root.detail)) root.show(null)
              else if (root.detail) root.accept(root.detail)
              else root.show(root.current)
            }
          }
        }
      }
    }
  }
}
