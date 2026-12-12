# Omarchy Plugins

Press **Super+Space** and type **browse plugins** or **install plugins**. Both actions also live in **Plugins**, alongside Omarchy’s existing controls.

**Browse** includes the whole [Omarchy marketplace](https://plugins.omarchy.org/). **Install** shows eligible plugins you do not have yet. Type a name, author, tag or description. Use the arrow keys to move through results. Click a name or press **Tab** for a screenshot when available, the source repository and setup notes. **Esc** returns to results, clears a search or closes the picker. **Ctrl+R** refreshes the catalog.

**Click Install or press Enter to install and enable the selection.** A bar replaces your current bar. Plugins run as your user, with access to your files and desktop. Only choose publishers you trust. The verification label reflects the marketplace’s review of that revision. It cannot guarantee safety.

## Setup

Use a running Omarchy 4.6 desktop with Python 3.12 or newer, Git, curl and notify-send. From this checkout run `./install.sh`. Setup adds a user overlay and a marked block in the menu extension. It backs up the menu before editing and preserves the original shortcut. Repeat setup after pulling new code.

For agent support install uv and run `./install.sh --agents` instead. It adds the **omarchy-plugins** skill and a private Python environment. To register the stdio server in Codex, run

```sh
codex mcp add omarchy-plugins -- \
  "${XDG_DATA_HOME:-$HOME/.local/share}/omarchy-plugins/venv/bin/python" \
  -B "$HOME/.config/omarchy/plugins/io.github.parkerrdev.plugins/plugin/server.py"
```

Other MCP clients can use the same command after the separator. Start a new agent session to pick up the registration. `browse` supports marketplace, installable and installed results. `manage_plugin` previews an exact ID by default. Applying an install or update requires the repository and commit from that preview. Enable, disable and remove are available for installed plugins. Removal moves a user directory into `~/.config/omarchy/plugin-backups` and returns the path. For recovery, move it back to its original ID under `~/.config/omarchy/plugins` if the destination is free, rescan and enable it. Use the original installer for linked plugins and complex bundles.

## How it works

The picker fetches [catalog.json](https://plugins.omarchy.org/catalog.json) on demand and caches a compact copy for six hours. A failed refresh can use the last good copy. Searches stay local. Details fetch thumbnails from the same site. The list puts installable entries first, then prioritizes reviewed revisions and GitHub stars. An exact name or ID takes priority when searching.

Install checks the listing, stages a GitHub checkout, compares HEAD with the marketplace’s validated revision, checks the manifest ID and runs Omarchy validation before activation. Manual setup, unavailable and incompatible projects stay in Browse. The picker never executes the catalog’s command strings or runs project setup scripts. A revision mismatch calls for a refresh. Updates require a clean checkout with the matching origin and fast-forward history.

Changes reload Hyprland, check for configuration errors and reload shell settings and plugins. Open panels close. Desktop applications remain open. The worker checks readiness and plugin state after reload. Esc closes the picker without cancelling a change in progress. If activation fails after installation, check Plugins > Enable Plugin or remove the checkout.

## Removal and tests

Run `./install.sh --remove` from this checkout to disable the picker and remove its managed files. If registered, run `codex mcp remove omarchy-plugins`. A marketplace checkout, the cached index, menu backups and the private Python environment remain on disk.

Run `./check.sh` with uv, Node.js, ShellCheck and Omarchy. `./check.sh --desktop` also runs a read-only MCP test and a picker install against a disposable fixture in an isolated agent-ws desktop.
