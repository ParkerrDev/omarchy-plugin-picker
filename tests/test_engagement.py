import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import catalog
import hearts

KEY = "sample.calendar"


class Hearts(unittest.TestCase):
    def setUp(self):
        tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(catalog, "CACHE", tmp / "cache"))
        self.enterContext(
            patch.multiple(
                hearts, STATE=tmp / "state", RECEIPT=tmp / "state/hearts.json"
            )
        )

    def test_public_counts_do_not_report_a_view(self):
        totals = {"hearts": 7, "views": 15, "copies": 2}
        with patch("hearts.subprocess.check_output") as send:
            send.return_value = json.dumps({"plugins": {KEY: totals}}).encode()
            self.assertEqual(hearts.stats(KEY), totals)
            self.assertEqual(hearts.stats("sample.other")["hearts"], 0)
            send.assert_called_once()
            args = send.call_args.args[0]
            self.assertEqual(args[-1], hearts.API + "stats")
            self.assertNotIn(KEY, " ".join(args))
            self.assertNotIn("--data-binary", args)
            self.assertFalse(hearts.RECEIPT.exists())

    def test_one_explicit_heart_survives_reopening(self):
        with patch("hearts.subprocess.check_output") as send:
            send.return_value = b'{"recorded":true,"plugin":{"hearts":8}}'
            self.assertEqual(hearts.record(KEY), {"hearts": 8})
            self.assertEqual(hearts.saved(), {KEY: 8})
            self.assertEqual(hearts.record(KEY), {"hearts": 8})
            send.assert_called_once()
            args = send.call_args.args[0]
            self.assertEqual(args[-1], hearts.API + "events")
            self.assertEqual(json.loads(args[-2]), {"pluginId": KEY, "type": "heart"})

    def test_repeat_does_not_invent_a_count(self):
        with patch.object(
            hearts, "request", return_value={"recorded": False, "reason": "repeat"}
        ) as send:
            self.assertEqual(hearts.record(KEY), {})
            self.assertEqual(hearts.saved(), {KEY: -1})
            hearts.record(KEY)
            send.assert_called_once()

    def test_failure_does_not_write_a_receipt(self):
        with patch.object(hearts, "request") as send:
            for value in [
                {"recorded": False},
                {"recorded": True, "plugin": {"hearts": True}},
                {},
            ]:
                send.return_value = value
                with self.assertRaises(ValueError):
                    hearts.record(KEY)
            self.assertEqual(hearts.saved(), {})
            send.reset_mock()
            for key in ["../x", "constructor", "prototype", "", None]:
                with self.assertRaises(ValueError):
                    hearts.record(key)
            send.assert_not_called()
