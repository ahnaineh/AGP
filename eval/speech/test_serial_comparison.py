"""Process ownership controls; these tests never load speech models."""
import subprocess
import sys
import unittest
from unittest.mock import patch

from run_serial_comparison import monitor, prevent_idle_sleep


class IdleSleepRequestTest(unittest.TestCase):
    def test_prior_state_is_restored_after_success_or_interruption(self):
        for interrupted in (False, True):
            calls = []
            prior = 0x80000002
            def set_state(flags):
                calls.append(flags)
                return prior
            try:
                with prevent_idle_sleep(set_state, windows=True) as requested:
                    self.assertTrue(requested)
                    if interrupted:
                        raise KeyboardInterrupt()
            except KeyboardInterrupt:
                self.assertTrue(interrupted)
            self.assertEqual(calls, [0x80000001, prior])

    def test_rejected_request_is_not_claimed_active(self):
        calls = []
        def rejected(flags):
            calls.append(flags)
            return 0
        with self.assertRaises(OSError):
            with prevent_idle_sleep(rejected, windows=True):
                self.fail('A rejected request cannot enter the protected block')
        self.assertEqual(calls, [0x80000001])

    def test_non_windows_does_not_call_native_api(self):
        def unavailable(_):
            self.fail('Non-Windows must not invoke the Windows API')
        with prevent_idle_sleep(unavailable, windows=False) as requested:
            self.assertFalse(requested)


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

    def test_power_request_failure_also_reaps_child(self):
        process, row = self.child('import time; time.sleep(30)'), self.row()
        with patch('run_serial_comparison.prevent_idle_sleep', side_effect=OSError('power request rejected')):
            with self.assertRaises(OSError):
                monitor(process, row, 30, lambda: None)
        self.assertIsNotNone(process.poll())


if __name__ == '__main__':
    unittest.main()
