"""Offline regression checks for the reviewed Blood input and notice inventory."""
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.blood_review import ROOT, check_feed, check_inputs


class Review(unittest.TestCase):
    def setUp(self):
        self.review = json.loads((ROOT / "security/blood-review.json").read_text())
        self.rows = [{"ghsa_id": key, "updated_at": stamp}
                     for key, stamp in self.review["advisories"].items()]

    def test_current(self):
        check_inputs(self.review, ROOT, self.review["toolchain"])
        check_feed(self.review, self.rows[::-1])

    def test_notice_changes_require_review(self):
        for rows in ([], self.rows[:-1], self.rows + self.rows,
                     self.rows + [{"ghsa_id":"new", "updated_at":"now"}],
                     [dict(self.rows[0], updated_at="changed")] + self.rows[1:]):
            with self.assertRaises(ValueError):
                check_feed(self.review, rows)

    def test_dependency_changes_require_review(self):
        with self.assertRaises(ValueError):
            check_inputs(self.review, ROOT, "other")
        self.review["inputs"]["package.lock"] = "changed"
        with self.assertRaises(ValueError):
            check_inputs(self.review, ROOT, self.review["toolchain"])


if __name__ == "__main__":
    unittest.main()
