#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=$(mktemp -d)
desk=$(agent-ws new "plugin-$$")
cleanup() {
  agent-ws close "$desk" >/dev/null
  rm -rf "$d"
}
trap cleanup EXIT
mkdir -p "$d"/{shell,bin,empty,.config/omarchy/plugins,.cache/omarchy-plugins,fixture}
for item in /usr/share/omarchy/shell/*; do
  if [[ $(basename "$item") != shell.qml ]]; then ln -s "$item" "$d/shell/"; fi
done
ln -s /usr/share/omarchy/default "$d/default"
ln -s /usr/share/omarchy/config "$d/config"
cp tests/shell.qml "$d/shell/"
ln -s /usr/bin/true "$d/bin/notify-send"
git init -q -b master "$d/fixture"
sed 's/io.github.parkerrdev.plugins/example.fixture/g' manifest.json > "$d/fixture/manifest.json"
mkdir "$d/fixture/plugin"
cp plugin/Launcher.qml "$d/fixture/plugin/"
echo -e 'import QtQuick\nItem {}' > "$d/fixture/plugin/Picker.qml"
git -C "$d/fixture" add .
git -C "$d/fixture" -c user.name=ParkerrDev -c user.email=114211845+ParkerrDev@users.noreply.github.com commit -qm "test plugin"
rev=$(git -C "$d/fixture" rev-parse HEAD)
python3 -B - "$d" "$rev" <<'PY'
import json,sys
from pathlib import Path
sys.path.insert(0,"plugin")
import catalog
rows=[dict(row,preview="",artwork="") for row in catalog.load()[0][:50]]
(Path(sys.argv[1])/"grid").write_text("\n".join(row["id"] for row in rows))
fixture=dict(rows[0],id="example.fixture",name="<b>Fixture</b>",repo="https://github.com/example/fixture",revision=sys.argv[2],kind="Overlay",preview="",tags=["fixture"],description="Test description")
(Path(sys.argv[1])/".cache/omarchy-plugins/index-v2.json").write_text(json.dumps([fixture]+rows))
live = dict(fixture,sourceType="community",status="Available",installAvailable=True,
            repositoryLayout="root-plugin",upstreamCheckStatus="passed",
            upstreamObservedCommit=sys.argv[2],upstreamValidatedCommit=sys.argv[2])
(Path(sys.argv[1])/"catalog.json").write_text(json.dumps({"plugins":[live]}))
PY
cat > "$d/bin/curl" <<'CURL'
#!/bin/bash
case ${!#} in
  https://api.omarchyplugins.com/v1/stats)
    echo '{"plugins":{"example.fixture":{"views":20,"hearts":3,"copies":5}}}'
    exit 0 ;;
  https://api.omarchyplugins.com/v1/events)
    echo sent >> "$HOME/heart-events"
    echo '{"recorded":true,"plugin":{"views":20,"hearts":4,"copies":5}}'
    exit 0 ;;
  https://plugins.omarchy.org/catalog.json) ;;
  *) exit 1 ;;
esac
touch "$HOME/fetched"
cat "$HOME/catalog.json"
CURL
chmod +x "$d/bin/curl"
qml="$PWD/plugin/Picker.qml"
if [[ $# -gt 0 ]]; then qml=$1; fi
cat > "$d/client" <<'CLIENT'
set -eu
case "$1" in
  host) exec qs -p "$HOME/shell" --no-color > "$HOME/log" 2>&1 ;;
  open) omarchy-shell shell summon io.github.parkerrdev.plugins "{\"mode\":\"$2\"}" > "$HOME/open" 2>&1 ;;
  step) omarchy-shell shell step > "$HOME/step" 2>/dev/null ;;
esac
CLIENT
on_desk() {
  agent-ws run --desk "$desk" env "PATH=$d/bin:$PATH" HOME="$d" XDG_STATE_HOME="$d/.local/state" XDG_CACHE_HOME="$d/.cache" \
    OMARCHY_PATH="$d" PICKER_QML="file://$qml" GIT_CONFIG_COUNT=1 \
    "GIT_CONFIG_KEY_0=url.file://$d/fixture.insteadOf" "GIT_CONFIG_VALUE_0=https://github.com/example/fixture.git" \
    bash "$d/client" "$@"
}
wait_for() {
  for _ in {1..40}; do
    on_desk step
    sleep 0.17
    if grep -qF "$1" "$d/step" 2>/dev/null; then return; fi
  done
  cat "$d"/{step,open,log} >&2
  exit 1
}
on_desk host
wait_for closed
on_desk open browse
wait_for 'true|browse|'
if [[ -n ${PICKER_DEBUG:-} ]]; then
  echo "$desk $d" > "$PICKER_DEBUG"
  for _ in {1..360}; do [[ ! -e "$PICKER_DEBUG" ]] && break; sleep 1; done
  exit 0
fi
mapfile -t grid < "$d/grid"
agent-ws key "$desk" Right
wait_for "true|browse|51|${grid[0]}|"
agent-ws key "$desk" Down
wait_for "true|browse|51|${grid[3]}|"
agent-ws key "$desk" Left
wait_for "true|browse|51|${grid[2]}|"
agent-ws key "$desk" Up
wait_for "true|browse|51|example.fixture|"
agent-ws type "$desk" 'example.fixture'
wait_for 'true|browse|1|example.fixture'
agent-ws key "$desk" Tab
wait_for 'example.fixture|example.fixture'
wait_for '|3|false|'
test ! -e "$d/heart-events"
agent-ws key "$desk" ctrl+h
wait_for '|4|true|'
agent-ws key "$desk" ctrl+h Escape
wait_for 'true|browse|1|example.fixture|||'
agent-ws key "$desk" Escape
wait_for 'true|browse|51|'
agent-ws key "$desk" ctrl+h
wait_for 'true|browse|1|example.fixture'
agent-ws key "$desk" Tab
wait_for '|4|true|'
test "$(wc -l < "$d/heart-events")" -eq 1
agent-ws key "$desk" Escape
wait_for 'true|browse|1|example.fixture|||'
agent-ws key "$desk" Escape
agent-ws key "$desk" Escape
wait_for closed
on_desk open install
wait_for 'true|install|'
agent-ws type "$desk" 'example.fixture'
wait_for 'true|install|1|example.fixture'
test ! -e "$d/fetched"
agent-ws key "$desk" Return
wait_for 'closed|2|'
grep -Fq 'example.fixture' "$d/step"
test -f "$d/fetched"
test -f "$d/.config/omarchy/plugins/example.fixture/manifest.json"
if grep -E 'ReferenceError|TypeError|Binding loop|Unable to assign|is not a function' "$d/log"; then exit 1; fi
echo "Passed grid navigation, search, details, hearts, install, enable and reload on a nested desk."
