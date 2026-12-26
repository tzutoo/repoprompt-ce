#!/usr/bin/env python3
"""Unit tests for Scripts/platform_host.py and cross-OS debug_app_process helpers."""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import platform_host  # noqa: E402


class PlatformHostTests(unittest.TestCase):
    def test_host_os_normalization(self) -> None:
        self.assertEqual(platform_host.host_os("darwin"), "macos")
        self.assertEqual(platform_host.host_os("linux"), "linux")
        self.assertEqual(platform_host.host_os("linux2"), "linux")
        self.assertEqual(platform_host.host_os("win32"), "windows")

    def test_host_arch_normalization(self) -> None:
        self.assertEqual(platform_host.host_arch("arm64"), "arm64")
        self.assertEqual(platform_host.host_arch("aarch64"), "arm64")
        self.assertEqual(platform_host.host_arch("x86_64"), "x86_64")
        self.assertEqual(platform_host.host_arch("AMD64"), "x86_64")

    def test_conductor_state_root_per_os(self) -> None:
        home = Path("/Users/tester")
        self.assertEqual(
            platform_host.default_conductor_state_root(platform_name="darwin", env={}, home=home),
            home / "Library" / "Application Support" / "RepoPrompt CE" / "Conductor",
        )
        self.assertEqual(
            platform_host.default_conductor_state_root(
                platform_name="linux",
                env={"XDG_STATE_HOME": "/tmp/xdg-state"},
                home=home,
            ),
            Path("/tmp/xdg-state/repoprompt-ce/conductor"),
        )
        self.assertEqual(
            platform_host.default_conductor_state_root(
                platform_name="linux",
                env={},
                home=home,
            ),
            home / ".local" / "state" / "repoprompt-ce" / "conductor",
        )
        self.assertEqual(
            platform_host.default_conductor_state_root(
                platform_name="win32",
                env={"LOCALAPPDATA": "/Users/tester/AppData/Local"},
                home=home,
            ),
            Path("/Users/tester/AppData/Local/RepoPrompt CE/Conductor"),
        )

    def test_file_lock_exclusive_contention_and_unlock(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            lock_path = Path(tmp) / "test.lock"
            with lock_path.open("a+b") as first, lock_path.open("a+b") as second:
                platform_host.lock_file(first.fileno(), exclusive=True, nonblocking=True)
                with self.assertRaises(BlockingIOError):
                    platform_host.lock_file(second.fileno(), exclusive=True, nonblocking=True)
                platform_host.unlock_file(first.fileno())
                platform_host.lock_file(second.fileno(), exclusive=True, nonblocking=True)
                platform_host.unlock_file(second.fileno())

    def test_is_process_alive(self) -> None:
        self.assertTrue(platform_host.is_process_alive(os.getpid()))
        self.assertFalse(platform_host.is_process_alive(-1))


if __name__ == "__main__":
    unittest.main()
