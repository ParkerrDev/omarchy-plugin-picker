#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export UV_PROJECT_ENVIRONMENT="$tmp/venv"
uv lock --check
uv sync --frozen --quiet
"$tmp/venv/bin/ruff" check .
"$tmp/venv/bin/ruff" format --check .
shellcheck install.sh check.sh tests/desk.sh
omarchy plugin validate .
PYTHONPATH=plugin python3 -B -m unittest discover -s tests
python3 -B -c 'import integrate; print(integrate.merge("{}"))' > "$tmp/menu"
node tests/menu.cjs "$tmp/menu"
if [[ ${1:-} == --desktop ]]; then
  "$tmp/venv/bin/python" -B tests/stdio_check.py
  tests/desk.sh
fi
