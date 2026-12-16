"""Public marketplace data. No install commands or HTML enter the picker."""

import contextlib
import hashlib
import json
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path

CACHE = Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache") / "omarchy-plugins"
SITE = "https://plugins.omarchy.org/"
LIMIT = 48 * 1024 * 1024
MAX_ROWS = 24000
ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}")
REPO = re.compile(
    r"https://github\.com/[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}"
)
SHA = re.compile(r"[a-f0-9]{40}")
THUMB = re.compile(r"assets/img/plugins/[\w.-]{1,180}\.webp", re.ASCII)


def identifier(value):
    return isinstance(value, str) and ID.fullmatch(value) and ".." not in value


def clean(value, limit=128):
    if not isinstance(value, str):
        return ""
    return " ".join(
        re.sub(
            r"[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2066-\u2069]",
            " ",
            value[:limit],
        ).split()
    )


def download(path, limit):
    # curl enforces a total deadline and byte ceiling even on chunked responses.
    result = subprocess.run(
        [
            "curl",
            "-q",
            "--fail",
            "--compressed",
            "--silent",
            "--max-time",
            "18" if path == "catalog.json" else "6",
            "--max-filesize",
            str(limit),
            "--proto",
            "=https",
            SITE + path,
        ],
        stdout=subprocess.PIPE,
        timeout=21,
    )
    if result.returncode or not 0 < len(result.stdout) <= limit:
        raise ValueError("Marketplace unavailable. Try refreshing again.")
    return result.stdout


def save(path, data):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
    Path(f.name).replace(path)


def preview(path, *, cached_only=False):
    if not isinstance(path, str) or not THUMB.fullmatch(path) or ".." in path:
        return ""
    target = CACHE / "images" / (hashlib.sha256(path.encode()).hexdigest() + ".webp")
    try:
        if time.time() - target.stat().st_mtime < 86400:
            return target.as_uri()
    except FileNotFoundError:
        pass
    if cached_only:
        return ""
    try:
        data = download(path, 2 * 1024 * 1024)
        if data[:4] != b"RIFF" or data[8:12] != b"WEBP":
            raise ValueError("Preview unavailable")
        save(target, data)
        # Parallel downloads can trim the same cache.
        with contextlib.suppress(FileNotFoundError):
            files = sorted(
                target.parent.glob("*.webp"), key=lambda p: p.stat().st_mtime
            )
            for old in files[:-160]:
                old.unlink(missing_ok=True)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        if not target.is_file():
            return ""
    return target.as_uri()


def project(p):
    if not isinstance(p, dict) or not identifier(p.get("id")):
        return None
    key = p["id"]
    repo = p.get("repo")
    if (
        not isinstance(repo, str)
        or not REPO.fullmatch(repo)
        or ".." in repo
        or repo.endswith("/.")
    ):
        repo = ""
    revision = p.get("upstreamValidatedCommit")
    status = p.get("status")
    ready = bool(
        repo
        and p.get("sourceType") == "community"
        and not key.startswith("omarchy.")
        and status == "Available"
        and p.get("installAvailable") is True
        and p.get("repositoryLayout") == "root-plugin"
        and p.get("upstreamCheckStatus") == "passed"
        and isinstance(revision, str)
        and SHA.fullmatch(revision)
        and revision == p.get("upstreamObservedCommit")
    )
    tags = p.get("tags")
    thumbnail = clean(p.get("previewThumbnail"), 220)
    detail = clean(p.get("previewImage"), 220)
    compat = p.get("omarchyCompat")
    compat = compat if isinstance(compat, dict) else {}
    observed = p.get("upstreamObservedCommit")
    checked = p.get("verificationCommit")
    verified = bool(
        isinstance(observed, str)
        and SHA.fullmatch(observed)
        and p.get("verificationStatus") == "verified"
        and checked == observed
    )
    return dict(
        id=key,
        name=clean(p.get("name")) or key,
        description=clean(p.get("description"), 540),
        repo=repo,
        author=clean(p.get("author")),
        kind=clean(p.get("kind"), 48),
        version=clean(p.get("version"), 48),
        category=clean(p.get("category"), 56),
        tags=list(dict.fromkeys(filter(None, (clean(t, 40) for t in tags[:20]))))
        if isinstance(tags, list)
        else [],
        artwork=detail if THUMB.fullmatch(detail) and ".." not in detail else "",
        license=clean(p.get("license"), 64),
        updated=clean(p.get("repositoryUpdatedAt"), 32)[:10],
        compatibility=clean(compat.get("status"), 40),
        issues=" ".join(clean(i, 48) for i in compat["issues"][:6])
        if isinstance(compat.get("issues"), list)
        else "",
        problem=clean(p.get("upstreamCheckError"), 360),
        changed=p.get("verificationCoverage") == "update-unverified",
        checked=checked[:8]
        if isinstance(checked, str) and SHA.fullmatch(checked)
        else "",
        observed=observed[:8]
        if isinstance(observed, str) and SHA.fullmatch(observed)
        else "",
        reviewed=verified,
        preview=thumbnail if THUMB.fullmatch(thumbnail) else "",
        status="incompatible"
        if p.get("upstreamCheckStatus") == "failed"
        else "available"
        if ready
        else {
            "Built in": "builtin",
            "Manual setup": "manual",
            "Compatibility failed": "incompatible",
        }.get(status, "unavailable"),
        note="" if ready else clean(p.get("installNote"), 400),
        verified=bool(
            ready
            and p.get("verificationStatus") == "verified"
            and p.get("verificationCommit") == revision
        ),
        revision=revision if ready else "",
        stars=p["stars"]
        if type(p.get("stars")) is int and 0 <= p["stars"] <= 10000000
        else 0,
    )


def parse(data):
    if len(data) > LIMIT:
        raise ValueError("Catalog too large")
    doc = json.loads(data)
    plugins = doc.get("plugins") if isinstance(doc, dict) else None
    if not isinstance(plugins, list) or not 0 < len(plugins) <= MAX_ROWS:
        raise ValueError("Unexpected marketplace format")
    rows = {}
    for item in plugins:
        row = project(item)
        if not row or row["id"] in rows:
            raise ValueError("Invalid or duplicate plugin ID")
        rows[row["id"]] = row
    if not any(x["status"] == "available" for x in rows.values()):
        raise ValueError("No installable entries in catalog")
    return sorted(
        rows.values(),
        key=lambda r: (
            r["status"] != "available",
            not r["verified"],
            -r["stars"],
            r["name"].casefold(),
        ),
    )


def cached_rows(data):
    rows = json.loads(data)
    if not isinstance(rows, list) or not 0 < len(rows) <= MAX_ROWS:
        raise ValueError("Invalid cache")
    for row in rows:
        if (
            not isinstance(row, dict)
            or not identifier(row.get("id"))
            or not all(
                isinstance(row.get(k), str) and len(row[k]) <= 540
                for k in (
                    "name",
                    "description",
                    "version",
                    "status",
                    "repo",
                    "preview",
                    "note",
                    "kind",
                    "category",
                    "author",
                    "revision",
                    "artwork",
                    "license",
                    "updated",
                    "compatibility",
                    "problem",
                    "issues",
                    "checked",
                    "observed",
                )
            )
            or not all(
                type(row.get(k)) is bool for k in ("changed", "reviewed", "verified")
            )
            or type(row.get("stars")) is not int
            or not isinstance(row.get("tags"), list)
            or len(row["tags"]) > 20
            or not all(isinstance(t, str) and len(t) <= 40 for t in row["tags"])
        ):
            raise ValueError("Invalid cached plugin")
    return rows


def load(refresh=False):
    path = CACHE / "index-v2.json"
    try:
        if path.stat().st_size > LIMIT:
            raise ValueError("Oversize cache")
        cached = cached_rows(path.read_bytes())
        age = time.time() - path.stat().st_mtime
        if not refresh and 0 <= age < 21600:
            return cached, False
    except (OSError, ValueError, RecursionError):
        cached = None
    try:
        data = download("catalog.json", LIMIT)
        rows = parse(data)
        save(path, json.dumps(rows, ensure_ascii=False).encode())
        return rows, False
    except (OSError, ValueError, RecursionError, subprocess.TimeoutExpired):
        if cached:
            return cached, True
        raise ValueError("Could not load the marketplace. Refresh to retry.") from None


def words(row):
    return (
        " ".join(
            [
                row[k]
                for k in (
                    "name",
                    "id",
                    "description",
                    "author",
                    "repo",
                    "kind",
                    "category",
                )
            ]
            + row["tags"]
        )
        .casefold()
        .replace("-", " ")
        .replace("_", " ")
    )


class Search:
    def __init__(self, rows, installed):
        self.index = []
        for row in rows:
            local = installed.get(row["id"])
            state = (
                "enabled" if local and local["enabled"] else "disabled" if local else ""
            )
            self.index.append((dict(row, installed=state), words(row)))

    def page(self, query="", mode="browse", offset=0, limit=40, favorites=None):
        if not 0 <= offset <= MAX_ROWS or not 1 <= limit <= 100 or len(query) > 200:
            raise ValueError("Search is out of range")
        match = query.strip().casefold()
        tag = match[4:].strip() if match.startswith("tag:") else ""
        terms = [] if tag else match.replace("-", " ").replace("_", " ").split()
        hits = [
            r
            for r, hay in self.index
            if (
                mode != "install" or (not r["installed"] and r["status"] == "available")
            )
            and (favorites is None or r["id"] in favorites)
            and (not tag or any(tag == value.casefold() for value in r["tags"]))
            and (not terms or all(word in hay for word in terms))
        ]
        if match:

            def score(row):
                name = row["name"].casefold()
                if match in (name, row["id"].casefold()):
                    return 0
                if name.startswith(match):
                    return 1
                return 2 if all(t in name for t in terms) else 3

            hits.sort(key=score)
        return dict(rows=hits[offset : offset + limit], total=len(hits), offset=offset)
