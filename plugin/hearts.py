"""Public marketplace totals and deliberate, single positive reactions."""

import fcntl
import json
import os
import subprocess
import time
from pathlib import Path

import catalog

API = "https://api.omarchyplugins.com/v1/"
STATE = (
    Path(os.getenv("XDG_STATE_HOME") or Path.home() / ".local/state")
    / "omarchy-plugins"
)
RECEIPT = STATE / "hearts.json"
LIMIT = 4 * 1024 * 1024


def valid(key):
    return catalog.identifier(key) and key.lower() not in (
        "constructor",
        "prototype",
        "__proto__",
    )


def request(key=None):
    args = [
        "curl",
        "-q",
        "--fail",
        "--silent",
        "--compressed",
        "--proto",
        "=https",
        "--max-time",
        "8",
        "--max-filesize",
        str(LIMIT),
        "--user-agent",
        "Omarchy-Plugin-Picker/1.1",
        "--header",
        "Accept: application/json",
    ]
    if key is not None:
        if not valid(key):
            raise ValueError("Invalid plugin ID")
        args.extend(
            [
                "--header",
                "Origin: " + catalog.SITE.rstrip("/"),
                "--header",
                "Content-Type: application/json",
                "--data-binary",
                json.dumps({"pluginId": key, "type": "heart"}),
            ]
        )
    args.append(API + ("events" if key is not None else "stats"))
    data = subprocess.check_output(args, timeout=10)
    if len(data) > LIMIT:
        raise ValueError("Oversize marketplace response")
    result = json.loads(data)
    if not isinstance(result, dict):
        raise ValueError("Invalid marketplace response")
    return result


def counts(row):
    if not isinstance(row, dict):
        return {}
    return {
        k: row[k]
        for k in ("hearts", "views", "copies")
        if type(row.get(k)) is int and 0 <= row[k] < 2**53
    }


def stats(key):
    # Fetch one public aggregate, without sending the selection or search terms.
    path = catalog.CACHE / "engagement.json"
    saved = None
    try:
        if path.stat().st_size <= LIMIT:
            saved = json.loads(path.read_bytes())
            if not isinstance(saved, dict):
                saved = None
            if saved and 0 <= time.time() - path.stat().st_mtime < 300:
                return counts(saved.get(key, dict(hearts=0, views=0, copies=0)))
    except (OSError, ValueError, RecursionError):
        pass
    try:
        rows = request().get("plugins")
        if not isinstance(rows, dict) or len(rows) > catalog.MAX_ROWS:
            raise ValueError("Invalid stats")
        catalog.save(path, json.dumps(rows).encode())
        return counts(rows.get(key, dict(hearts=0, views=0, copies=0)))
    except (OSError, ValueError, RecursionError, subprocess.SubprocessError):
        return counts((saved or {}).get(key))


def saved():
    try:
        if RECEIPT.stat().st_size <= LIMIT:
            entries = json.loads(RECEIPT.read_bytes())
            if isinstance(entries, dict):
                return {
                    key: n
                    for key, n in entries.items()
                    if valid(key) and type(n) is int and -1 <= n < 2**53
                }
    except (OSError, ValueError, RecursionError):
        pass
    return {}


def record(key):
    if not valid(key):
        raise ValueError("Invalid plugin ID")
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (STATE / "hearts.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        entries = saved()
        if key in entries:
            return {"hearts": entries[key]}
        result = request(key)
        numbers = counts(result.get("plugin"))
        if result.get("recorded") is False and result.get("reason") == "repeat":
            numbers = {}
        elif result.get("recorded") is not True or "hearts" not in numbers:
            raise ValueError("Heart was not accepted")
        entries[key] = numbers.get("hearts", -1)
        catalog.save(RECEIPT, json.dumps(entries).encode())
        return numbers
