"""Add the picker without replacing the user's JSONC, shortcut or plugin controls."""

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
HOME = Path.home()
CONFIG = HOME / ".config/omarchy"
ID = "io.github.parkerrdev.plugins"
PLUGIN = CONFIG / "plugins" / ID
RUNTIME = Path(os.getenv("XDG_DATA_HOME") or HOME / ".local/share") / "omarchy-plugins"
SKILLS = (
    Path(os.getenv("CODEX_HOME") or HOME / ".codex") / "skills"
).resolve() / "omarchy-plugins"
BEGIN = "  // omarchy-plugins begin "
END = "  // omarchy-plugins end\n"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def entries():
    menu = {"plugins": {"icon": "󰐱", "label": "Plugins", "target": "setup.plugin"}}
    for mode, icon in (("browse", "󰍉"), ("install", "󰇚")):
        payload = json.dumps({"mode": mode}, separators=(",", ":"))
        menu["plugins." + mode] = {
            "parent": "setup.plugin",
            "label": mode.title(),
            "icon": icon,
            "searchTerms": [
                mode + " plugins",
                mode + " plugin",
                "plugin marketplace",
                "omarchy plugins",
            ],
            "description": mode.title() + " Omarchy plugins from the marketplace",
            "action": f"omarchy-shell shell summon {ID} '{payload}'",
        }
    return menu


def parse(raw):
    plain = re.sub(r"(?m)^[ \t]*//[^\n]*", lambda m: " " * len(m[0]), raw)
    data = json.loads(re.sub(r",(\s*[}\]])", r"\1", plain))
    if not isinstance(data, dict):
        raise ValueError("Expected a JSONC object")
    wrapped = isinstance(data.get("items"), dict)
    root = re.search(r'"items"\s*:\s*\{' if wrapped else r"\{", plain)
    if not root:
        raise ValueError("Missing menu root")
    return (data["items"] if wrapped else data), root.end()


def merge(raw, remove=False):
    if BEGIN in raw:
        start = raw.index(BEGIN)
        stamp, tail = raw[start + len(BEGIN) :].split("\n", 1)
        body, tail = tail.split(END, 1)
        if digest(body.encode()) != stamp or raw[start - 1] != "\n":
            raise ValueError("Preserving edited plugin menu entries.")
        raw = raw[: start - 1] + tail
    data, pos = parse(raw)
    if remove:
        return raw
    rows = entries()
    if data.keys() & rows.keys():
        raise ValueError("Preserving an existing Plugins menu.")
    body = "".join(
        f"  {json.dumps(k)}: {json.dumps(v, ensure_ascii=False)},\n"
        for k, v in rows.items()
    )
    result = (
        raw[:pos] + "\n" + BEGIN + digest(body.encode()) + "\n" + body + END + raw[pos:]
    )
    if parse(result)[0] != data | rows:
        raise ValueError("Menu verification failed.")
    return result


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
    tmp = Path(f.name)
    tmp.chmod(path.stat().st_mode & 0o777 if path.exists() else 0o644)
    tmp.replace(path)


def shell(*args):
    return subprocess.check_output(
        ["omarchy-shell", "shell", *args], text=True, timeout=5
    ).strip()


def enable():
    # Updating a loaded overlay briefly takes the IPC endpoint offline.
    deadline = time.monotonic() + 15
    rescanned = False
    while time.monotonic() < deadline:
        try:
            if not rescanned:
                shell("rescanPlugins")
                rescanned = True
            rows = {p["id"]: p for p in json.loads(shell("listPlugins"))}
            if ID in rows:
                kinds = set(rows[ID]["kinds"])
                if kinds == {"overlay", "bar-widget"}:
                    if rows[ID]["enabled"]:
                        return
                    subprocess.run(
                        ["omarchy", "plugin", "enable", ID], check=True, timeout=8
                    )
                elif kinds != {"overlay"}:
                    raise ValueError("Plugin ID collision")
        except (subprocess.SubprocessError, json.JSONDecodeError):
            rescanned = False
        time.sleep(0.15)
    raise ValueError("Picker did not enable. Check the Omarchy shell and retry.")


def install(remove=False, agents=False):
    state = RUNTIME / "integration.json"
    previous = json.loads(state.read_text()) if state.exists() else {}
    menu = CONFIG / "extensions/omarchy-menu.jsonc"
    if menu.is_symlink():
        menu = menu.resolve(strict=True)
    original = menu.read_bytes() if menu.exists() else b"{}\n"
    updated = merge(original.decode(), remove).encode()
    files = {}
    if PLUGIN.resolve() != HERE:
        if PLUGIN.is_symlink() or (PLUGIN.exists() and not previous.get("standalone")):
            raise ValueError(
                "Preserving existing installation. Run setup from the plugin checkout."
            )
        for src in [
            HERE / "manifest.json",
            *(HERE / "plugin").glob("*.py"),
            HERE / "plugin/Picker.qml",
            HERE / "plugin/Launcher.qml",
            HERE / "plugin/mark.svg",
            *(HERE / "plugin/i18n").glob("*.json"),
        ]:
            files[PLUGIN / src.relative_to(HERE)] = src
    elif previous.get("standalone"):
        raise ValueError(
            "Remove the standalone install before switching to a checkout."
        )
    if agents or previous.get("agents"):
        src = HERE / "skills/omarchy-plugins"
        for file in src.rglob("*"):
            if file.is_file():
                files[SKILLS / file.relative_to(src)] = file
    old = previous.get("files", {})
    for path in files:
        if path.is_symlink() or (
            path.exists() and digest(path.read_bytes()) != old.get(str(path))
        ):
            raise ValueError(f"Preserving unrelated or modified file {path}")
    if menu.exists() and menu.read_bytes() != original:
        raise ValueError("Menu changed. Retry setup.")
    if updated != original:
        if menu.exists():
            write(RUNTIME / f"menu-{time.time_ns()}.jsonc", original)
        write(menu, updated)
    if remove:
        if previous and any(
            p["id"] == ID and p["enabled"] for p in json.loads(shell("listPlugins"))
        ):
            subprocess.run(["omarchy", "plugin", "disable", ID], check=True)
        for path in files:
            if str(path) in old:
                path.unlink(missing_ok=True)
        for folder in (
            PLUGIN / "plugin/i18n",
            PLUGIN / "plugin",
            PLUGIN,
            SKILLS / "agents",
            SKILLS,
        ):
            if folder.is_dir() and not any(folder.iterdir()):
                folder.rmdir()
        state.unlink(missing_ok=True)
        shell("rescanPlugins")
        return
    hashes = {}
    for path, src in files.items():
        content = src.read_bytes()
        hashes[str(path)] = digest(content)
        if hashes[str(path)] != old.get(str(path)) or not path.exists():
            write(path, content)
    write(
        state,
        json.dumps(
            dict(
                files=hashes,
                standalone=PLUGIN.resolve() != HERE,
                agents=agents or previous.get("agents", False),
            )
        ).encode(),
    )
    enable()


if __name__ == "__main__":
    install("--remove" in sys.argv, "--agents" in sys.argv)
