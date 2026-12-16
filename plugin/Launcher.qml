import QtQuick
import Quickshell
import qs.Ui
import qs.Commons as Commons

BarWidget {
  id: root
  moduleName: "io.github.parkerrdev.plugins"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property var barHost: bar

  function launch(mouseButton) {
    const payload = JSON.stringify({mode: mouseButton === Qt.RightButton ? "install" : "browse"})
    if (barHost?.shell && typeof barHost.shell.toggle === "function" && barHost.shell.toggle(moduleName, payload)) return
    Quickshell.execDetached(["omarchy-shell", "shell", "toggle", moduleName, payload])
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰐱"
    tooltipText: strings.t("browse")
    onPressed: function(mouseButton) { root.launch(mouseButton) }
  }
}
