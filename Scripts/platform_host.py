#!/usr/bin/env python3
"""Cross-platform host utilities for RepoPrompt CE developer tooling (macOS, Linux, Windows)."""

from __future__ import annotations

import ctypes
import errno
import getpass
import os
import platform
import sys
import tempfile
from pathlib import Path
from typing import Mapping

try:
    import fcntl as _fcntl
except ImportError:
    _fcntl = None

try:
    import msvcrt as _msvcrt
except ImportError:
    _msvcrt = None


def host_os(platform_name: str | None = None) -> str:
    value = (platform_name or sys.platform).lower()
    if value == "darwin":
        return "macos"
    if value.startswith("linux"):
        return "linux"
    if value in {"win32", "cygwin", "msys"}:
        return "windows"
    return value


def host_arch(machine_name: str | None = None) -> str:
    value = (machine_name or platform.machine()).lower()
    if value in {"arm64", "aarch64"}:
        return "arm64"
    if value in {"x86_64", "amd64", "x64"}:
        return "x86_64"
    return value or "unknown"


def default_conductor_state_root(
    *,
    platform_name: str | None = None,
    env: Mapping[str, str] | None = None,
    home: Path | None = None,
) -> Path:
    os_name = host_os(platform_name)
    environ = env if env is not None else os.environ
    home_dir = home if home is not None else Path.home()
    if os_name == "macos":
        return home_dir / "Library" / "Application Support" / "RepoPrompt CE" / "Conductor"
    if os_name == "windows":
        local_app_data = environ.get("LOCALAPPDATA")
        base = Path(local_app_data) if local_app_data else (home_dir / "AppData" / "Local")
        return base / "RepoPrompt CE" / "Conductor"
    xdg_state = environ.get("XDG_STATE_HOME")
    base = Path(xdg_state) if xdg_state else (home_dir / ".local" / "state")
    return base / "repoprompt-ce" / "conductor"


def default_global_lock_dir(
    *,
    platform_name: str | None = None,
    env: Mapping[str, str] | None = None,
) -> Path:
    os_name = host_os(platform_name)
    environ = env if env is not None else os.environ
    if os_name == "windows":
        temp_root = Path(environ.get("TEMP") or environ.get("TMP") or tempfile.gettempdir())
        user = (environ.get("USERNAME") or getpass.getuser() or "user").replace("\\", "_")
        return temp_root / f"repoprompt-ce-dev-locks-{user}"
    uid = os.getuid() if hasattr(os, "getuid") else 0
    return Path(f"/tmp/repoprompt-ce-dev-locks-{uid}")


def lock_file(fd: int, *, exclusive: bool = True, nonblocking: bool = False) -> None:
    """Acquire an advisory lock on file descriptor `fd` across POSIX and Windows."""
    if _fcntl is not None:
        flags = _fcntl.LOCK_EX if exclusive else _fcntl.LOCK_SH
        if nonblocking:
            flags |= _fcntl.LOCK_NB
        _fcntl.flock(fd, flags)
        return
    if _msvcrt is not None:
        os.lseek(fd, 0, os.SEEK_SET)
        mode = _msvcrt.LK_NBLCK if nonblocking else _msvcrt.LK_LOCK
        try:
            _msvcrt.locking(fd, mode, 1)
        except OSError as exc:
            if nonblocking and exc.errno in {errno.EACCES, errno.EAGAIN, errno.EDEADLK}:
                raise BlockingIOError(errno.EWOULDBLOCK, str(exc)) from exc
            raise
        return
    raise RuntimeError("No file locking backend available on this platform")


def unlock_file(fd: int) -> None:
    """Release an advisory lock on file descriptor `fd` across POSIX and Windows."""
    if _fcntl is not None:
        _fcntl.flock(fd, _fcntl.LOCK_UN)
        return
    if _msvcrt is not None:
        os.lseek(fd, 0, os.SEEK_SET)
        _msvcrt.locking(fd, _msvcrt.LK_UNLCK, 1)
        return
    raise RuntimeError("No file locking backend available on this platform")


def is_process_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    if host_os() == "windows":
        PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
        STILL_ACTIVE = 259
        kernel32 = ctypes.windll.kernel32
        handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, int(pid))
        if not handle:
            return False
        try:
            exit_code = ctypes.c_ulong(0)
            if not kernel32.GetExitCodeProcess(handle, ctypes.byref(exit_code)):
                return False
            return exit_code.value == STILL_ACTIVE
        finally:
            kernel32.CloseHandle(handle)
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def linux_list_pids() -> list[int]:
    proc_root = Path("/proc")
    if not proc_root.is_dir():
        return []
    pids: list[int] = []
    for entry in proc_root.iterdir():
        if entry.name.isdigit():
            pids.append(int(entry.name))
    return pids


def linux_process_name(pid: int) -> str | None:
    try:
        return Path(f"/proc/{pid}/comm").read_text(encoding="utf-8", errors="replace").strip() or None
    except OSError:
        return None


def linux_process_path(pid: int) -> Path:
    return Path(f"/proc/{pid}/exe").resolve(strict=True)
