"""Windows-aware path normalisation for the shared-folder allow-list.

The allow-list in ``src/server/app.py`` is the only thing standing between the
avatar and the rest of the disk, and it decides membership with
``Path.resolve()`` plus ``Path.is_relative_to()``. That pairing is sound on
Linux and macOS but leaks on Windows, because several distinct strings can name
the same file and ``is_relative_to`` is a pure string comparison:

* ``C:\\Users\\Evan\\Docs`` and ``c:\\users\\evan\\docs`` are the same folder,
  but compare unequal — a legitimate request gets denied.
* ``C:\\PROGRA~1\\x`` is the 8.3 alias of ``C:\\Program Files\\x``. It resolves
  to a real file while comparing as outside every allowed root — a denied path
  gets served.
* ``report.csv:hidden`` names an alternate data stream inside ``report.csv``.
  ``resolve()`` keeps the suffix, so a stream is reachable through a file that
  merely looks allowed.
* ``CON``, ``NUL``, ``COM1`` and friends open devices rather than files, and do
  so from any directory — including an allowed one.

Every helper here is a no-op on non-Windows platforms, so the same code path
runs in all three ports and the behaviour stays testable off-Windows.
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path

IS_WINDOWS = sys.platform == "win32"

# Device names are reserved with or without an extension, in any directory.
_RESERVED_DEVICE_NAMES = frozenset(
    {"CON", "PRN", "AUX", "NUL"}
    | {f"COM{i}" for i in range(1, 10)}
    | {f"LPT{i}" for i in range(1, 10)}
)

# A drive-letter colon is legitimate only as the second character of the path.
_DRIVE_PREFIX = re.compile(r"^[A-Za-z]:")


class UnsafePathError(ValueError):
    """Raised for a path Windows would resolve to something unintended."""


def contains_alternate_data_stream(path_str: str) -> bool:
    """True when a colon appears anywhere but the drive-letter prefix."""
    if not IS_WINDOWS:
        return False
    remainder = _DRIVE_PREFIX.sub("", path_str, count=1)
    return ":" in remainder


def uses_reserved_device_name(path_str: str) -> bool:
    """True when any component names a DOS device (CON, NUL, COM1, ...)."""
    if not IS_WINDOWS:
        return False
    for part in re.split(r"[\\/]+", path_str):
        if not part:
            continue
        # "NUL", "NUL.txt" and "NUL   " all reach the device.
        stem = part.split(".", 1)[0].rstrip(" .").upper()
        if stem in _RESERVED_DEVICE_NAMES:
            return True
    return False


def is_unc_path(path_str: str) -> bool:
    r"""True for \\server\share style paths."""
    if not IS_WINDOWS:
        return False
    return path_str.startswith("\\\\") or path_str.startswith("//")


def expand_short_name(path: Path) -> Path:
    """Expand an 8.3 short path (PROGRA~1) to its long form.

    Without this, a short path resolves to a real file while string-comparing
    as outside every allowed root, which would defeat the allow-list.
    """
    if not IS_WINDOWS:
        return path
    try:
        import ctypes
        from ctypes import wintypes

        get_long_path_name = ctypes.windll.kernel32.GetLongPathNameW
        get_long_path_name.argtypes = [wintypes.LPCWSTR, wintypes.LPWSTR, wintypes.DWORD]
        get_long_path_name.restype = wintypes.DWORD

        raw = str(path)
        needed = get_long_path_name(raw, None, 0)
        if not needed:
            return path
        buffer = ctypes.create_unicode_buffer(needed)
        if not get_long_path_name(raw, buffer, needed):
            return path
        return Path(buffer.value)
    except Exception:
        # A path that does not exist yet cannot be expanded; comparing the
        # unexpanded form is the safe fallback because it can only deny.
        return path


def normalize_for_comparison(path: Path) -> str:
    """Case-fold and expand a path so allow-list comparison is meaningful."""
    return os.path.normcase(str(expand_short_name(path)))


def assert_safe_path(path_str: str) -> None:
    """Reject Windows path forms that would escape or bypass the allow-list.

    Called before resolution, on the raw user-supplied string, because
    ``Path.resolve()`` normalises away some of the evidence.
    """
    if not IS_WINDOWS:
        return
    if contains_alternate_data_stream(path_str):
        raise UnsafePathError(
            f"Alternate data streams are not allowed: {path_str}"
        )
    if uses_reserved_device_name(path_str):
        raise UnsafePathError(f"Reserved device name is not allowed: {path_str}")
    if is_unc_path(path_str):
        raise UnsafePathError(
            f"Network (UNC) paths are not allowed: {path_str}. Map the share to "
            "a drive letter and share that folder instead."
        )


def is_within_root(path: Path, root: Path) -> bool:
    """Allow-list membership test that is correct on Windows.

    Compares normalised strings on Windows (case-insensitive, short names
    expanded) and defers to ``Path.is_relative_to`` elsewhere.
    """
    if not IS_WINDOWS:
        return path.is_relative_to(root)

    normalized_path = normalize_for_comparison(path)
    normalized_root = normalize_for_comparison(root).rstrip("\\/")
    if normalized_path == normalized_root:
        return True
    # The separator guard stops "C:\\datastore" matching root "C:\\data".
    return normalized_path.startswith(normalized_root + os.sep)
