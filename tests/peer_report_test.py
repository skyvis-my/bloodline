"""Check the published matrix and ensure the report fails closed on drift."""
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'bench/dx/features'))
from contract_report import validate


class PeerReport(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows = [json.loads(line) for line in
                    (ROOT / 'security/peers/contracts.jsonl').read_text().splitlines()]

    def test_complete_matrix(self):
        self.assertEqual(len(validate(reversed(self.rows))), 11)

    def test_requires_every_pair_once(self):
        with self.assertRaises(ValueError):
            validate(self.rows[:-1])
        with self.assertRaises(ValueError):
            validate(self.rows[:-1] + self.rows[:1])

    def test_recomputes_verdict(self):
        for changes in (dict(status=404), dict(json_matches=False), dict(protected=False),
                        dict(media='text/plain'), dict(allow='POST'), dict(expected=401),
                        dict(required=False), dict(matches=False), dict(case='unknown')):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                validate([self.rows[0] | changes, *self.rows[1:]])

    def test_policy_exemption_is_peer_only(self):
        for app in ('bloodline', 'express'):
            rows = [r | dict(required=False, matches=False, status=415)
                    if r['name'] == app and r['case'] == 'wrong media' else r
                    for r in self.rows]
            if app == 'bloodline':
                with self.assertRaises(ValueError):
                    validate(rows)
            else:
                self.assertEqual(validate(rows)[app][0], 415)


if __name__ == '__main__':
    unittest.main()
