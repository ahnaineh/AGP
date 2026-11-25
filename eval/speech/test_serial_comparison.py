"""Process ownership controls; these tests never load speech models."""
import subprocess
import sys
import unittest

from run_serial_comparison import monitor


class ChildMonitoringTest(unittest.TestCase):
    def child(self, code):
        return subprocess.Popen([getattr(sys, '_base_executable', sys.executable), '-c', code], stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def row(self):
        return dict(status='running', memory_samples=0, peak_resident_bytes=0,
                    peak_commit_bytes=None, minimum_available_system_bytes=None)

    def test_timeout_reaps_child(self):
        process, row = self.child('import time; time.sleep(30)'), self.row()
        monitor(process, row, 0.1, lambda: None, sample_memory=lambda _: None)
        self.assertEqual(row['status'], 'timed-out')
        self.assertIsNotNone(process.poll())
        self.assertNotEqual(row['exit_code'], 0)

    def test_monitor_failure_also_reaps_child(self):
        process, row = self.child('import time; time.sleep(30)'), self.row()
        def unavailable(_):
            raise OSError('sampler unavailable')
        with self.assertRaises(OSError):
            monitor(process, row, 30, lambda: None, sample_memory=unavailable)
        self.assertIsNotNone(process.poll())

    def test_child_failure_is_not_rewritten_as_success(self):
        process, row = self.child('raise SystemExit(9)'), self.row()
        monitor(process, row, 10, lambda: None, sample_memory=lambda _: None)
        self.assertEqual(row['exit_code'], 9)


if __name__ == '__main__':
    unittest.main()
