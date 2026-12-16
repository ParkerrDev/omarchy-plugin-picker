# Plugin Picker

Browse, heart and install Omarchy plugins from the bar or keyboard.

[Browse the marketplace](https://plugins.omarchy.org/)

<p align="center">
  <a href="https://plugins.omarchy.org/">
    <img src="https://api.microlink.io?url=https://plugins.omarchy.org/&amp;screenshot=true&amp;fullpage=true&amp;crop=center&amp;embed=screenshot.url" alt="Omarchy plugin marketplace" width="100%">
  </a>
</p>

[Watch the 17-second demo](https://raw.githubusercontent.com/ParkerrDev/omarchy-plugin-picker/master/assets/plugin-picker.mp4)

[![Plugin Picker showing the Omarchy catalog and install buttons](preview.webp)](https://raw.githubusercontent.com/ParkerrDev/omarchy-plugin-picker/master/assets/plugin-picker.mp4)

<details>
<summary><b>Search and keyboard controls</b></summary>

Click the puzzle piece in your bar to browse. Right-click it to see plugins you can install. With the optional menu integration, press **Super+Space** and type **browse plugins** or **install plugins**.

**Browse** searches the whole [Omarchy marketplace](https://plugins.omarchy.org/). **Install** shows eligible plugins you do not have yet. Search by name, author, tag or description.

Use the four arrow keys to move between cards and **Page Up** or **Page Down** to scroll. Each card shows the publisher and the plugin’s own preview. Entries without artwork get a monogram.

Click a card or press **Tab** to expand it. See the full preview, description, author, tags, license and installation method. The detail view distinguishes one-click installs from manual setup and shows compatibility issues or changes since verification. Click a tag to filter by it, or type `tag:bar` in search.

| While reading details | Action |
| --- | --- |
| Left or right arrow | Read the previous or next plugin |
| Up or down arrow, Page Up or Page Down | Scroll long descriptions and notices |
| Click the heart or press Ctrl+H | Send an anonymous heart to the marketplace |
| Click the repository or press Ctrl+C | Copy the source link |
| Esc or Tab | Return to the grid |

Choose **Hearted** or press **Ctrl+H** in the grid to filter your results. A heart is a one-time public reaction. The picker remembers it on this machine. **Esc** clears a search, leaves the filter or closes the picker. **Ctrl+R** refreshes the catalog.

**Click Install or press Enter to install and enable the selection.** A bar replaces your current bar. Plugins run as your user, with access to your files and desktop. Only choose publishers you trust. The verification label reflects the marketplace’s review of that revision. It cannot guarantee safety.

</details>

<details>
<summary><a name="install-on-omarchy"></a><b>Install on Omarchy</b></summary>

On Omarchy 4.6, install from the marketplace or run

```sh
omarchy plugin add https://github.com/ParkerrDev/omarchy-plugin-picker.git --enable
```

Click the puzzle piece in the bar. The picker uses Quickshell, Python 3.12 or newer, Git, curl and notify-send. It works without changes to your menu. For a keyboard shortcut or a bar without the button, use either command directly.

```sh
omarchy-shell shell summon io.github.parkerrdev.plugins '{"mode":"browse"}'
omarchy-shell shell summon io.github.parkerrdev.plugins '{"mode":"install"}'
```

**Optional Super+Space entries** can be added from the installed checkout.

```sh
cd ~/.config/omarchy/plugins/io.github.parkerrdev.plugins
./install.sh
```

This backs up the menu and manages only its own entries. If you already manage a standalone checkout, run the script there instead.

</details>

<details>
<summary><a name="agents"></a><b>Agents</b></summary>

For agent support install uv and run `./install.sh --agents` instead. It adds the **omarchy-plugins** skill and a private Python environment. To register the stdio server in Codex, run

```sh
codex mcp add omarchy-plugins -- \
  "${XDG_DATA_HOME:-$HOME/.local/share}/omarchy-plugins/venv/bin/python" \
  -B "$HOME/.config/omarchy/plugins/io.github.parkerrdev.plugins/plugin/server.py"
```

Other MCP clients can use the same command after the separator. Start a new agent session to pick up the registration. `browse` supports marketplace, installable and installed results. `manage_plugin` previews an exact ID by default. Applying an install or update requires the repository and commit from that preview. Enable, disable and remove are available for installed plugins. Removal moves a user directory into `~/.config/omarchy/plugin-backups` and returns the path. For recovery, move it back to its original ID under `~/.config/omarchy/plugins` if the destination is free, rescan and enable it. Use the original installer for linked plugins and complex bundles.

</details>

<details>
<summary><a name="how-it-works"></a><b>How it works</b></summary>

The picker fetches [catalog.json](https://plugins.omarchy.org/catalog.json) on demand and caches a compact copy for six hours. A failed refresh can use the last good copy. Searches stay local. The grid fetches WebP thumbnails for visible cards and the next row from the same site, with up to four requests at once. It caches up to 160 previews and refreshes them after a day. The list puts installable entries first, then prioritizes reviewed revisions and GitHub stars. An exact name or ID takes priority when searching.

Opening details reads anonymous [marketplace totals](https://github.com/omacom/omarchy-plugin-marketplace/blob/main/worker/README.md#api), cached for five minutes. The picker sends only deliberate heart reactions, with the plugin ID and reaction type. Searches, views and clipboard actions stay local. Receipts are in `$XDG_STATE_HOME/omarchy-plugins/hearts.json` (normally under `~/.local/state`). They are separate from browser storage. A repeated reaction from the same network may already be counted.

Every install and update requires a fresh marketplace response, even if the cached listing is only seconds old. If a refresh fails or the plugin is withdrawn or disabled, the change stops before download. The picker checks eligibility, stages a GitHub checkout, compares HEAD with the marketplace’s validated revision, checks the manifest ID and runs Omarchy validation before activation. Manual setup, unavailable and incompatible projects stay in Browse. The picker never executes the catalog’s command strings or runs project setup scripts. A revision mismatch calls for a refresh. Updates require a clean checkout with the matching origin and fast-forward history.

Changes reload Hyprland, check for configuration errors and reload shell settings and plugins. Open panels close. Desktop applications remain open. The worker checks readiness and plugin state after reload. Esc closes the picker without cancelling a change in progress. If activation fails after installation, check Plugins > Enable Plugin or remove the checkout.

</details>

<details>
<summary><a name="removal-and-tests"></a><b>Removal and tests</b></summary>

If you added menu or agent integration, first run `./install.sh --remove` from that checkout. If registered, run `codex mcp remove omarchy-plugins`. For the standard installation, run `omarchy plugin remove io.github.parkerrdev.plugins` from outside the plugin directory. The cache, menu backups and optional Python environment remain on disk.

Run `./check.sh` with uv, Node.js, ShellCheck and Omarchy. `./check.sh --desktop` also runs a read-only MCP test and a picker install against a disposable fixture in an isolated agent-ws desktop.

</details>

<details>
<summary><a name="license-and-credits"></a><b>License and credits</b></summary>

[MIT](LICENSE). The demo installs [Binary Clock by Vegard Andersen](https://github.com/WarmTies/omarchy-binary-clock) on an isolated desktop using a custom Omarchy theme. The picker follows your own theme. Marketplace previews belong to their respective creators.

</details>
