"""One plugin per transaction. Omarchy owns placement, enablement and shell state."""

import fcntl
import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

import catalog

ROOT = Path.home() / ".config/omarchy/plugins"
SELF = "io.github.parkerrdev.plugins"
ACTIONS = ("install", "update", "enable", "disable", "remove")


def run(*args, timeout=12, cwd=None):
    env = dict(
        os.environ,
        GIT_TERMINAL_PROMPT="0",
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL=os.devnull,
        GIT_LFS_SKIP_SMUDGE="1",
        GIT_ASKPASS="/bin/false",
    )
    try:
        result = subprocess.run(
            args,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            errors="replace",
            cwd=cwd,
            env=env,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired:
        raise ValueError(
            f"{args[0]} timed out. Check installed plugins before retrying."
        ) from None
    if result.returncode:
        hint = catalog.clean(result.stderr or result.stdout, 220)
        raise ValueError(hint or f"{args[0]} failed")
    return result.stdout.strip()


def git(path, *args):
    return run(
        "git",
        "-c",
        "core.hooksPath=/dev/null",
        "-c",
        "http.followRedirects=false",
        *args,
        cwd=path,
        timeout=90,
    )


def inventory():
    rows = json.loads(run("omarchy-shell", "shell", "listPlugins"))
    return {x["id"]: x for x in rows if catalog.identifier(x.get("id"))}


def wait_for(key, expected):
    for _ in range(35):
        item = inventory().get(key)
        if expected == "absent" and not item:
            return
        if item and (expected == "present" or item["enabled"] is expected):
            return
        time.sleep(0.12)
    raise ValueError(
        f"Omarchy did not report {key} as {expected}. Check installed plugins."
    )


def reload_desktop():
    run("hyprctl", "reload")
    errors = run("hyprctl", "configerrors")
    if run("omarchy-shell", "shell", "reloadConfig") != "ok":
        raise ValueError("Shell settings did not reload.")
    run("omarchy-shell", "shell", "reloadPlugins")
    for _ in range(50):
        if run("omarchy-shell", "shell", "desktopReady") == "true":
            break
        time.sleep(0.15)
    else:
        raise ValueError("Omarchy did not report a ready desktop.")
    if errors:
        raise ValueError(
            "Hyprland reported configuration errors. Check hyprctl configerrors."
        )


def listing(key, *, require_current):
    # A preview may use the browse cache. Applying a change must recheck
    # eligibility even if the cached commit still matches the repository.
    rows, stale = catalog.load(refresh=require_current)
    if require_current and stale:
        raise ValueError(
            "Could not verify current marketplace eligibility. Retry online."
        )
    item = next((row for row in rows if row["id"] == key), None)
    if (
        not item
        or item["status"] != "available"
        or not catalog.REPO.fullmatch(item["repo"])
        or ".." in item["repo"]
        or not catalog.SHA.fullmatch(item["revision"])
        or key.startswith("omarchy.")
    ):
        raise ValueError(
            "No compatible one-click listing. Check Browse for setup instructions."
        )
    return item, stale


def plan(action, key, *, require_current=False):
    if action not in ACTIONS or not catalog.identifier(key) or key == SELF:
        raise ValueError("Choose one exact plugin ID other than the picker itself.")
    current = inventory().get(key)
    target = ROOT / key
    result = {"id": key, "action": action, "before": current, "reload": True}
    if action == "install":
        if current or target.exists() or target.is_symlink():
            raise ValueError("Already installed. Use the installed plugin's controls.")
    elif not current:
        raise ValueError("Plugin is not installed.")
    elif (
        action in ("disable", "remove")
        and current["enabled"]
        and not current["canDisable"]
    ):
        raise ValueError("Select a replacement bar before removing the active one.")
    if action in ("update", "remove"):
        if current["firstParty"] or target.is_symlink() or not target.is_dir():
            raise ValueError(
                "Keep built-ins and linked plugins with their original installer."
            )
        if json.loads((target / "manifest.json").read_text()).get("id") != key:
            raise ValueError("Installed folder and manifest disagree.")
    if action in ("install", "update"):
        row, stale = listing(key, require_current=require_current)
        result.update(
            {k: row[k] for k in ("repo", "revision", "verified", "kind", "version")}
        )
        result["cachedFallback"] = stale
        if action == "update":
            if (
                not (target / ".git").is_dir()
                or git(target, "remote", "get-url", "origin")
                .removesuffix(".git")
                .lower()
                != row["repo"].lower()
            ):
                raise ValueError("The installed origin differs from this listing.")
            if git(target, "status", "--porcelain"):
                raise ValueError("Preserve local changes before updating.")
            result["previousRevision"] = git(target, "rev-parse", "HEAD")
    return result


def checkout(directory, job):
    # Verify the fetched commit and ID before placing any code in the watched tree.
    git(
        directory,
        "clone",
        "--quiet",
        "--no-checkout",
        "--single-branch",
        "--no-tags",
        "--",
        job["repo"] + ".git",
        ".",
    )
    if git(directory, "rev-parse", "HEAD") != job["revision"]:
        raise ValueError(
            "The repository changed. Refresh the catalog before installing."
        )
    git(directory, "checkout", "--quiet", "HEAD")
    manifest = directory / "manifest.json"
    if manifest.is_symlink() or manifest.stat().st_size > 262144:
        raise ValueError("Invalid manifest.")
    data = json.loads(manifest.read_bytes())
    if data.get("id") != job["id"]:
        raise ValueError("The repository does not match the selected plugin.")
    if ("bar" in data.get("kinds", [])) != (job["kind"] == "Bar"):
        raise ValueError("The bar replacement differs from the listing.")
    run("omarchy", "plugin", "validate", directory)


def deploy(job, progress):
    key = job["id"]
    target = ROOT / key
    ROOT.mkdir(parents=True, exist_ok=True)
    progress("downloading")
    with tempfile.TemporaryDirectory(prefix=".plugins-", dir=ROOT) as tmp:
        stage = Path(tmp) / "source"
        stage.mkdir()
        checkout(stage, job)
        if job["action"] == "update":
            if (
                git(target, "status", "--porcelain")
                or git(target, "rev-parse", "HEAD") != job["previousRevision"]
            ):
                raise ValueError("Installed checkout changed during download.")
            git(target, "fetch", "--quiet", str(stage), "HEAD")
            git(target, "merge-base", "--is-ancestor", "HEAD", job["revision"])
            git(target, "merge", "--ff-only", job["revision"])
            return
        if key in inventory() or target.exists() or target.is_symlink():
            raise ValueError("Plugin already exists.")
        stage.rename(target)
    progress("enabling")
    try:
        run("omarchy-shell", "shell", "rescanPlugins")
        wait_for(key, "present")
        run("omarchy", "plugin", "enable", key)
        wait_for(key, True)
    except (ValueError, OSError) as exc:
        raise ValueError(
            f"Installed {key}, but could not verify activation. {exc}"
        ) from exc


def apply(action, key, repo="", revision="", progress=lambda step: None):
    catalog.CACHE.mkdir(parents=True, exist_ok=True)
    with (catalog.CACHE / "change.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("Another plugin change is running.") from None
        job = plan(action, key, require_current=True)
        before = job["before"]
        expected = action in ("install", "enable")
        if action in ("install", "update"):
            if (repo, revision) != (job["repo"], job["revision"]):
                raise ValueError("The listing changed. Preview it again.")
            if action == "update":
                expected = before["enabled"]
                if job["previousRevision"] == revision:
                    return dict(job, changed=False, reload=False)
            deploy(job, progress)
        elif action == "remove":
            # Retain the checkout and local files outside the shell's discovery path.
            backup = ROOT.parent / "plugin-backups" / f"{key}-{time.time_ns()}"
            backup.parent.mkdir(parents=True, exist_ok=True)
            if before["enabled"]:
                run("omarchy", "plugin", "disable", key)
                wait_for(key, False)
            (ROOT / key).rename(backup)
            job["backup"] = str(backup)
            run("omarchy-shell", "shell", "rescanPlugins")
            expected = "absent"
        else:
            if before["enabled"] == expected:
                return dict(job, changed=False, reload=False)
            run("omarchy", "plugin", action, key)
        progress("reloading")
        try:
            reload_desktop()
            wait_for(key, expected)
        except (ValueError, OSError) as exc:
            raise ValueError(
                f"{key} changed. Could not confirm the desktop reload. {exc}"
            ) from exc
        return dict(job, changed=True, after=inventory().get(key))
