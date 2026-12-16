import QtQuick
import Quickshell
import Quickshell.Io
import "services"

ShellRoot {
  id: host
  property var picker: null
  property var config: ({})
  property int reloads: 0
  property var component: Qt.createComponent(Quickshell.env("PICKER_QML"))
  property PluginRegistry registry: PluginRegistry {
    firstPartyDir: Quickshell.env("HOME") + "/empty"
    deferWatcher: true
    shellConfigProvider: () => host.config
    shellConfigMutator: fn => {
      let next = JSON.parse(JSON.stringify(host.config))
      fn(next)
      host.config = next
    }
  }
  function hide(id) {
    if (picker) picker.destroy()
    picker = null
  }
  IpcHandler {
    target: "shell"
    function listPlugins(): string {
      return JSON.stringify(Object.keys(host.registry.installedPlugins).map(id => ({
        id: id, enabled: host.registry.isEnabled(id), firstParty: false, canDisable: true,
        name: host.registry.installedPlugins[id].name, kinds: host.registry.installedPlugins[id].kinds
      })))
    }
    function rescanPlugins(): void { host.registry.rescan() }
    function desktopReady(): bool { return !host.registry.scanning }
    function reloadConfig(): string { host.reloads++; return "ok" }
    function reloadPlugins(): void { host.reloads++; host.hide(""); host.registry.rescan() }
    function enablePlugin(id: string, placement: string): string {
      return host.registry.setEnabled(id,true,JSON.parse(placement)) ? "ok" : "unknown"
    }
    function setPluginEnabled(id: string, value: string): string {
      return host.registry.setEnabled(id,value === "true") ? "ok" : "unknown"
    }
    function summon(id: string, payload: string): string {
      if (id !== "io.github.parkerrdev.plugins" || host.picker) return "unknown"
      if (host.component.status !== Component.Ready) return host.component.errorString()
      host.picker = host.component.createObject(null, {shell:host})
      host.picker.open(payload)
      return "ok"
    }
    function step(): string {
      const p = host.picker
      if (!p) return "closed|" + host.reloads + "|" + JSON.stringify(host.config)
      return [p.ready,p.mode,p.total,p.current?.id,p.detail?.id,p.error,p.stage,p.picture,p.heartCount,p.detail?.hearted,p.favorites].join("|")
    }
  }
}
