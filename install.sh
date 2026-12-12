#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
data="${XDG_DATA_HOME:-$HOME/.local/share}/omarchy-plugins"
plugin="$HOME/.config/omarchy/plugins/io.github.parkerrdev.plugins"
case "${1:-}" in
  --remove)
    python3 -B integrate.py --remove
    echo "Removed the picker integration. If registered, remove the server with codex mcp remove omarchy-plugins."
    exit ;;
  --agents)
    UV_PROJECT_ENVIRONMENT="$data/venv" uv sync --frozen --no-dev
    ;;
  '') ;;
  *) echo "Usage: ./install.sh [--agents|--remove]" >&2; exit 2 ;;
esac
omarchy plugin validate .
python3 -B integrate.py "$@"
if [[ ${1:-} == --agents ]]; then
  echo "MCP command: $data/venv/bin/python -B $plugin/plugin/server.py"
fi
echo "Open Super+Space > Plugins > Browse or Install."
