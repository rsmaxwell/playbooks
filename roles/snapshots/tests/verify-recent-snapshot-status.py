#!/usr/bin/python3
"""Read-only fixture tests for the recent snapshot status table."""
import contextlib
import importlib.util
import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

FILES = Path(__file__).resolve().parents[1] / 'files'


def load(filename, name):
    spec = importlib.util.spec_from_file_location(name, FILES / filename)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


m = load('btrfs-snapshot-manager.py', 'recent_snapshot_manager')
report = load('btrfs-backup-status.py', 'recent_snapshot_report')
STAMPS = [f'20261206-{hour:02d}0000Z' for hour in range(1, 8)]


class RecentStatus(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.config = m.Config(root, root / 'lock', None,
            (m.SnapshotSource('@data', root / 'data'),
             m.SnapshotSource('@other', root / 'other')),
            m.RetentionPolicy(48, 14, 12, 24, 5, 30),
            m.VerificationPolicy(False, '', '', '', None),
            required_snapshot_sources=('@data',))

    def add(self, source, *stamps):
        for stamp in stamps:
            (self.config.snapshot_root / source / stamp).mkdir(parents=True)

    def status(self):
        out = io.StringIO()
        with patch.object(m, 'preflight'), patch.object(m, 'filesystem_type', return_value='btrfs'), \
             patch.object(m, 'qgroup_status', return_value=['qgroups_status=ok']), \
             patch.object(m, 'list_managed', wraps=m.list_managed) as scan, contextlib.redirect_stdout(out):
            m.show_status(self.config)
        self.assertEqual(scan.call_count, len(self.config.sources))
        text = out.getvalue()
        table = text.split('RECENT BTRFS SNAPSHOTS (LATEST 5)\n', 1)[1]
        rows = [line.split() for line in table.splitlines() if line[:1].isdigit()]
        return text, rows

    def test_latest_five_including_incomplete_and_optional(self):
        self.add('@data', *STAMPS[:6])
        self.add('@other', STAMPS[4], STAMPS[6])
        text, rows = self.status()
        self.assertEqual([r[0] for r in rows], STAMPS[-1:-6:-1])
        self.assertEqual(rows[0], [STAMPS[6], 'INCOMPLETE', '@other'])
        self.assertEqual(rows[1], [STAMPS[5], 'COMPLETE', '@data'])
        self.assertEqual(rows[2], [STAMPS[4], 'COMPLETE', '@data,@other'])
        self.assertIn('complete_timestamp_sets=6;incomplete_timestamp_sets=1', text)
        self.assertIn('qgroups_status=ok', text)
        self.assertIn('managed_snapshots=6', text)

    def test_fewer_than_five(self):
        self.add('@data', *STAMPS[:2])
        _, rows = self.status()
        self.assertEqual([r[0] for r in rows], STAMPS[:2][::-1])

    def test_empty(self):
        text, rows = self.status()
        self.assertEqual(rows, [])
        self.assertIn('No entries', text)
        self.assertIn('complete_timestamp_sets=0;incomplete_timestamp_sets=0', text)

    def test_full_list_not_truncated(self):
        self.add('@data', *STAMPS)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            m.show_list(self.config)
        for stamp in STAMPS:
            self.assertIn(stamp, out.getvalue())

    def test_summary_parser_unchanged(self):
        self.add('@data', *STAMPS)
        text, _ = self.status()
        summary = text.split('\nRECENT BTRFS SNAPSHOTS', 1)[0]
        self.assertEqual(report.parse_manager_status(text), report.parse_manager_status(summary))


if __name__ == '__main__':
    unittest.main(verbosity=2)
