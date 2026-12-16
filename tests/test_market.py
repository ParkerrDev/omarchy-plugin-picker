import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import catalog
import manage

import integrate

ROOT = Path(__file__).resolve().parents[1]
URL = "https://github.com/example/demo"
KEY = "example.demo"


def item(**changes):
    return dict(
        {
            "id": KEY,
            "name": "<b>Clock</b>",
            "repo": URL,
            "author": "Café",
            "installCommand": "never execute this",
            "tags": ["time"],
            "kind": "Overlay",
            "status": "Available",
            "installAvailable": True,
            "sourceType": "community",
            "upstreamCheckStatus": "passed",
            "repositoryLayout": "root-plugin",
            "upstreamObservedCommit": "e" * 40,
            "upstreamValidatedCommit": "e" * 40,
        },
        **changes,
    )


class Market(unittest.TestCase):
    def test_search(self):
        first = catalog.project(item())
        self.assertEqual(first["name"], "<b>Clock</b>")
        self.assertNotIn("installCommand", first)
        second = catalog.project(item(id="two", name="Clock", status="Manual setup"))
        search = catalog.Search([first, second], {KEY: {"enabled": False}})
        self.assertEqual(search.page("clock")["rows"][0]["id"], "two")
        self.assertEqual(search.page("time CAFÉ", offset=1)["rows"][0]["id"], "two")
        self.assertEqual(search.page(mode="install")["total"], 0)
        self.assertEqual(catalog.Search([first], {}).page(mode="install")["total"], 1)

    def test_detail_metadata_and_tag_filter(self):
        first = catalog.project(
            item(
                name="Simple",
                tags=["bar", "bar", "", None],
                license="MIT",
                repositoryUpdatedAt="2026-12-14T00:00:00Z",
                previewImage="assets/img/plugins/demo-detail.webp",
                verificationCoverage="update-unverified",
                verificationCommit="a" * 40,
                omarchyCompat={
                    "status": "needs-fixes",
                    "issues": ["qt612-unqualified-color"],
                },
            )
        )
        manual = catalog.project(
            item(
                id="two",
                name="Bar clock",
                tags=["date"],
                status="Manual setup",
                installNote="Follow the guide",
                verificationStatus="verified",
                verificationCommit="e" * 40,
            )
        )
        self.assertEqual(first["tags"], ["bar"])
        self.assertEqual(first["updated"], "2026-12-14")
        self.assertTrue(first["changed"])
        self.assertFalse(first["reviewed"])
        self.assertEqual(first["issues"], "qt612-unqualified-color")
        self.assertEqual(first["artwork"], "assets/img/plugins/demo-detail.webp")
        self.assertEqual(manual["status"], "manual")
        self.assertEqual(manual["note"], "Follow the guide")
        self.assertTrue(manual["reviewed"])
        self.assertFalse(manual["verified"])
        search = catalog.Search([first, manual], {})
        self.assertEqual(search.page("tag:BAR")["total"], 1)
        self.assertEqual(search.page(favorites={"two"})["rows"][0]["id"], "two")
        self.assertEqual(search.page(favorites={"two"}, mode="install")["total"], 0)
        self.assertEqual(search.page(favorites=set())["total"], 0)

    def test_unsafe_or_malformed_detail_data(self):
        row = catalog.project(
            item(
                license=7,
                previewImage="https://unknown.invalid/file.webp",
                omarchyCompat={"issues": False},
                upstreamCheckStatus="failed",
                tags=["ok"] * 40,
            )
        )
        self.assertEqual(row["status"], "incompatible")
        self.assertEqual(row["artwork"], "")
        self.assertEqual(row["license"], "")
        self.assertEqual(row["issues"], "")
        self.assertEqual(row["tags"], ["ok"])

    def test_data_boundaries(self):
        for key in (
            "..",
            "../test",
            "-help",
            "bad/name",
            "omarchy.fake",
            "x;date",
            "a" * 129,
        ):
            self.assertNotEqual(
                (catalog.project(item(id=key)) or {}).get("status"), "available"
            )
        for change in (
            dict(installAvailable=False),
            dict(repo=URL + "?test"),
            dict(repo="file:///tmp/x"),
            dict(repo=URL + "/../../a"),
            dict(repo="https://github.com@other.test/user/a"),
            dict(upstreamCheckStatus="failed"),
            dict(upstreamValidatedCommit="0" * 40),
            dict(status="Status unknown"),
            dict(repositoryLayout="suite"),
        ):
            self.assertNotEqual(catalog.project(item(**change))["status"], "available")
        self.assertEqual(catalog.preview("assets/img/plugins/../../file.webp"), "")
        with self.assertRaises(ValueError):
            catalog.parse(json.dumps({"plugins": [item(), item()]}))

    def test_cache_fallback(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(catalog, "CACHE", Path(tmp)),
            patch.object(catalog, "download") as fetch,
        ):
            fetch.return_value = json.dumps({"plugins": [item()]}).encode()
            good, stale = catalog.load()
            self.assertFalse(stale)
            fetch.return_value = b"{}"
            self.assertEqual(catalog.load(True), (good, True))
            self.assertEqual(catalog.load(), (good, False))
            self.assertEqual(fetch.call_count, 2)

    def test_grid_art(self):
        path = "assets/img/plugins/clock-card.webp"
        data = b"RIFF" + bytes(4) + b"WEBP" + b"body"
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(catalog, "CACHE", Path(tmp)),
            patch.object(catalog, "download", return_value=data) as fetch,
        ):
            for bad in ["", "../escape.webp", "https://example.com/demo.webp", None]:
                self.assertEqual(catalog.preview(bad), "")
            self.assertEqual(catalog.preview(path, cached_only=True), "")
            fetch.assert_not_called()
            image = catalog.preview(path)
            self.assertTrue(image.startswith(Path(tmp).as_uri() + "/images/"))
            self.assertEqual(catalog.preview(path, cached_only=True), image)
            self.assertEqual(catalog.preview(path), image)
            fetch.assert_called_once()
            os.utime(next(Path(tmp).glob("images/*.webp")), (0, 0))
            fetch.return_value = b"<html>"
            self.assertEqual(catalog.preview(path), image)
            self.assertEqual(catalog.preview("assets/img/plugins/invalid.webp"), "")

    def test_merge(self):
        for raw in [
            "{}\n",
            '// { hello\n{"items":{\n "a":{"label":"ok"},\n}}',
            '{\n // another menu\n "toolbox":{"label":"Tools"},\n}',
        ]:
            new = integrate.merge(raw)
            self.assertEqual(integrate.merge(new), new)
            self.assertEqual(integrate.merge(new, True), raw)
            with self.assertRaises(ValueError):
                integrate.merge(new.replace("Browse", "Test"))
        with self.assertRaises(ValueError):
            integrate.merge('{"plugins":{}}')

    def test_upgrade_waits_for_shell_and_new_manifest(self):
        prior = dict(id=integrate.ID, kinds=["overlay"], enabled=True)
        current = dict(prior, kinds=["overlay", "bar-widget"])
        replies = [
            "",
            subprocess.CalledProcessError(1, "omarchy-shell"),
            "",
            json.dumps([prior]),
            json.dumps([dict(current, enabled=False)]),
            json.dumps([current]),
        ]
        with (
            patch.object(integrate, "shell", side_effect=replies),
            patch.object(integrate.time, "sleep"),
            patch.object(integrate.subprocess, "run") as run,
        ):
            integrate.enable()
            run.assert_called_once_with(
                ["omarchy", "plugin", "enable", integrate.ID], check=True, timeout=8
            )

    def test_install_remove(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = home / "cfg"
            menu = config / "extensions/omarchy-menu.jsonc"
            original = b'{\n  // my menu\n  "existing": {},\n}\n'
            integrate.write(menu, original)
            with (
                patch.multiple(
                    integrate,
                    CONFIG=config,
                    PLUGIN=config / "plugins" / integrate.ID,
                    RUNTIME=home / "data",
                    SKILLS=home / "skills",
                ),
                patch.object(integrate, "enable"),
                patch.object(integrate, "shell", return_value="[]"),
            ):
                integrate.install(agents=True)
                integrate.install(agents=True)
                self.assertTrue((home / "skills/SKILL.md").exists())
                self.assertTrue((integrate.PLUGIN / "plugin/mark.svg").is_file())
                integrate.install(remove=True)
                self.assertFalse((home / "skills/SKILL.md").exists())
                self.assertEqual(menu.read_bytes(), original)

    def test_setup_files_never_run(self):
        with (
            patch.object(manage, "inventory", return_value={}),
            patch.object(
                catalog,
                "load",
                return_value=([catalog.project(item(status="Manual setup"))], False),
            ),
            patch.object(manage, "deploy") as deploy,
        ):
            with self.assertRaises(ValueError):
                manage.plan("install", KEY)
            deploy.assert_not_called()


class Changes(unittest.TestCase):
    load_catalog = staticmethod(catalog.load)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)
        self.repo = self.path / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "master")
        self.manifest = json.loads((ROOT / "manifest.json").read_text())
        self.manifest.update(
            id=KEY,
            version="1.0.0",
            kinds=["overlay"],
            entryPoints={"overlay": "Demo.qml"},
        )
        (self.repo / "Demo.qml").write_text("import QtQuick\nItem {}\n")
        self.commit()
        self.local = {}
        self.steps = []
        self.enterContext(patch.object(manage, "ROOT", self.path / "plugins"))
        self.enterContext(patch.object(catalog, "CACHE", self.path / "cache"))
        self.enterContext(
            patch.object(manage, "inventory", side_effect=lambda: self.local.copy())
        )
        self.load = self.enterContext(
            patch.object(
                catalog, "load", side_effect=lambda **kwargs: ([self.row], False)
            )
        )
        self.enterContext(
            patch.dict(
                os.environ,
                {
                    "GIT_CONFIG_COUNT": "1",
                    "GIT_CONFIG_KEY_0": f"url.file://{self.repo}.insteadOf",
                    "GIT_CONFIG_VALUE_0": URL + ".git",
                },
            )
        )
        self.real = manage.run
        self.enterContext(patch.object(manage, "run", side_effect=self.run_cmd))

    def git(self, *args):
        return subprocess.check_output(
            [
                "git",
                "-c",
                "user.name=ParkerrDev",
                "-c",
                "user.email=114211845+ParkerrDev@users.noreply.github.com",
                *args,
            ],
            cwd=self.repo,
            text=True,
        ).strip()

    def commit(self):
        (self.repo / "manifest.json").write_text(json.dumps(self.manifest))
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")
        self.rev = self.git("rev-parse", "HEAD")
        self.row = catalog.project(
            item(upstreamObservedCommit=self.rev, upstreamValidatedCommit=self.rev)
        )

    def run_cmd(self, *args, **kw):
        if args[0] == "git" or args[:3] == ("omarchy", "plugin", "validate"):
            if "get-url" in args:
                return URL + ".git"
            return self.real(*args, **kw)
        self.steps.append(args)
        if args[-1] == "rescanPlugins":
            self.local = (
                {KEY: dict(enabled=False, firstParty=False, canDisable=True)}
                if (manage.ROOT / KEY).exists()
                else {}
            )
        if args[:2] == ("omarchy", "plugin"):
            self.local[KEY]["enabled"] = args[2] == "enable"
        if args[-1] == "desktopReady":
            return "true"
        return "" if args[-1] == "configerrors" else "ok"

    def test_lifecycle(self):
        self.assertEqual(manage.plan("install", KEY)["revision"], self.rev)
        self.assertEqual(self.steps, [])
        with self.assertRaises(ValueError):
            manage.apply("install", KEY, URL, "a" * 40)
        self.assertTrue(manage.apply("install", KEY, URL, self.rev)["after"]["enabled"])
        self.assertEqual(
            self.steps[-5:],
            [
                ("hyprctl", "reload"),
                ("hyprctl", "configerrors"),
                ("omarchy-shell", "shell", "reloadConfig"),
                ("omarchy-shell", "shell", "reloadPlugins"),
                ("omarchy-shell", "shell", "desktopReady"),
            ],
        )
        with self.assertRaises(ValueError):
            manage.apply("install", KEY, URL, self.rev)
        self.assertFalse(manage.apply("disable", KEY)["after"]["enabled"])
        self.assertFalse(manage.apply("disable", KEY)["changed"])
        self.assertTrue(manage.apply("enable", KEY)["after"]["enabled"])
        self.manifest["version"] = "1.1.0"
        self.commit()
        self.assertTrue(manage.apply("update", KEY, URL, self.rev)["changed"])
        self.assertFalse(manage.apply("update", KEY, URL, self.rev)["changed"])
        (manage.ROOT / KEY / "own").write_text("keep")
        with self.assertRaises(ValueError):
            manage.plan("update", KEY)
        saved = manage.apply("remove", KEY)
        self.assertEqual((Path(saved["backup"]) / "own").read_text(), "keep")
        self.assertFalse((manage.ROOT / KEY).exists())

    def test_apply_requires_current_eligibility(self):
        # Keep the repository and revision identical throughout. Only the
        # upstream listing changes after a successful preview.
        for action in ("install", "update"):
            if action == "update":
                manage.apply("install", KEY, URL, self.rev)
                self.manifest["version"] = "1.1.0"
                self.commit()
            for change in ("offline", "malformed", "withdrawn", "disabled"):
                with (
                    self.subTest(action=action, change=change),
                    patch.object(catalog, "load", self.load_catalog),
                    patch.object(catalog, "download") as download,
                    patch.object(manage, "deploy") as deploy,
                ):
                    cached = catalog.CACHE / "index-v2.json"
                    catalog.save(cached, json.dumps([self.row]).encode())
                    preview = manage.plan(action, KEY)
                    download.assert_not_called()
                    if change == "offline":
                        download.side_effect = OSError("offline")
                        os.utime(cached, (0, 0))
                    elif change == "malformed":
                        download.return_value = b"{}"
                    else:
                        live = [item(id="another.valid")]
                        if change == "disabled":
                            live.append(
                                item(
                                    upstreamObservedCommit=self.rev,
                                    upstreamValidatedCommit=self.rev,
                                    installAvailable=False,
                                )
                            )
                        download.return_value = json.dumps({"plugins": live}).encode()
                    with self.assertRaisesRegex(ValueError, "eligibility|compatible"):
                        manage.apply(action, KEY, preview["repo"], preview["revision"])
                    download.assert_called_once_with("catalog.json", catalog.LIMIT)
                    deploy.assert_not_called()

    def test_wrong_manifest(self):
        self.manifest["id"] = "someone.else"
        self.commit()
        with self.assertRaisesRegex(ValueError, "does not match"):
            manage.apply("install", KEY, URL, self.rev)
        self.assertFalse((manage.ROOT / KEY).exists())
        self.assertEqual(self.steps, [])

    def test_revision_changed(self):
        self.row["revision"] = "1" * 40
        with self.assertRaisesRegex(ValueError, "repository changed"):
            manage.apply("install", KEY, URL, "1" * 40)
        self.assertFalse((manage.ROOT / KEY).exists())

    def test_protected(self):
        for key in ("", manage.SELF, "-u", "../demo"):
            with self.assertRaises(ValueError):
                manage.plan("disable", key)
        self.local[KEY] = dict(enabled=True, firstParty=True, canDisable=False)
        for action in ("disable", "remove", "update"):
            with self.assertRaises(ValueError):
                manage.plan(action, KEY)
        self.assertFalse(self.steps)
