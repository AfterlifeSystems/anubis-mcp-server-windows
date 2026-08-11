"""Tests for the Windows-specific path allow-list hardening.

The allow-list is the only boundary between the avatar and the rest of the
disk, so each rejection rule gets a test. The pure string predicates are
exercised on every platform by patching the IS_WINDOWS flag — otherwise this
whole module would be dead code off-Windows, which is where it is developed.
"""

from __future__ import annotations

import sys
from pathlib import Path

import pytest

from src.server import win_paths
from src.server.app import _resolve_allowed_path
from src.server.win_paths import (
    UnsafePathError,
    assert_safe_path,
    contains_alternate_data_stream,
    is_unc_path,
    is_within_root,
    uses_reserved_device_name,
)


@pytest.fixture
def windows_semantics(monkeypatch: pytest.MonkeyPatch) -> None:
    """Force the Windows code paths on so the rules are testable anywhere."""
    monkeypatch.setattr(win_paths, "IS_WINDOWS", True)


# --- alternate data streams -------------------------------------------------


@pytest.mark.parametrize(
    "path_str",
    [
        r"C:\data\report.csv:hidden",
        r"C:\data\report.csv:$DATA",
        r"data\report.csv:stream",
    ],
)
def test_alternate_data_stream_detected(
    path_str: str, windows_semantics: None
) -> None:
    assert contains_alternate_data_stream(path_str)


@pytest.mark.parametrize(
    "path_str",
    [r"C:\data\report.csv", r"data\report.csv", r"C:\Users\evan\Documents"],
)
def test_plain_paths_have_no_alternate_data_stream(
    path_str: str, windows_semantics: None
) -> None:
    """A drive-letter colon must not be mistaken for a stream separator."""
    assert not contains_alternate_data_stream(path_str)


# --- reserved device names --------------------------------------------------


@pytest.mark.parametrize(
    "path_str",
    [
        r"C:\data\CON",
        r"C:\data\NUL.txt",
        r"C:\data\COM1",
        r"C:\data\lpt9",
        r"C:\data\con.csv",
        r"C:\data\NUL   ",
    ],
)
def test_reserved_device_names_detected(
    path_str: str, windows_semantics: None
) -> None:
    assert uses_reserved_device_name(path_str)


@pytest.mark.parametrize(
    "path_str",
    [r"C:\data\CONTACTS.csv", r"C:\data\console.log", r"C:\data\report.csv"],
)
def test_names_merely_starting_with_a_device_name_are_allowed(
    path_str: str, windows_semantics: None
) -> None:
    assert not uses_reserved_device_name(path_str)


# --- UNC --------------------------------------------------------------------


def test_unc_paths_detected(windows_semantics: None) -> None:
    assert is_unc_path(r"\\fileserver\share\data")
    assert not is_unc_path(r"C:\share\data")


def test_assert_safe_path_rejects_each_unsafe_form(
    windows_semantics: None,
) -> None:
    for path_str in (
        r"C:\data\report.csv:hidden",
        r"C:\data\NUL",
        r"\\fileserver\share\data",
    ):
        with pytest.raises(UnsafePathError):
            assert_safe_path(path_str)


def test_assert_safe_path_accepts_ordinary_paths(
    windows_semantics: None,
) -> None:
    assert_safe_path(r"C:\Users\evan\Documents\report.csv")


def test_assert_safe_path_is_inert_off_windows(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """A colon is a legal filename character on Linux and macOS."""
    monkeypatch.setattr(win_paths, "IS_WINDOWS", False)
    assert_safe_path("/home/evan/odd:name.csv")


# --- allow-list membership --------------------------------------------------


@pytest.mark.skipif(sys.platform != "win32", reason="Windows path semantics")
def test_allow_list_is_case_insensitive_on_windows() -> None:
    """Windows paths differing only by case name the same folder.

    A case-sensitive comparison would deny a legitimate request.
    """
    root = Path(r"C:\Users\Evan\Documents")
    assert is_within_root(Path(r"c:\users\evan\documents\report.csv"), root)


@pytest.mark.skipif(sys.platform != "win32", reason="Windows path semantics")
def test_sibling_directory_with_shared_prefix_is_rejected() -> None:
    """C:\\datastore must not match the root C:\\data."""
    assert not is_within_root(Path(r"C:\datastore\secret.csv"), Path(r"C:\data"))


def test_root_itself_is_within_root(tmp_path: Path) -> None:
    assert is_within_root(tmp_path, tmp_path)


def test_parent_directory_is_not_within_root(tmp_path: Path) -> None:
    child = tmp_path / "shared"
    child.mkdir()
    assert not is_within_root(tmp_path, child)


# --- end-to-end through the tool gatekeeper ---------------------------------


def test_empty_allowed_roots_denies_every_path() -> None:
    """The security property the Unix ports also assert.

    An empty allow-list must deny, never fall open — otherwise the whole disk
    becomes readable the moment the last shared folder goes missing.
    """
    from fastmcp.exceptions import ResourceError

    with pytest.raises(ResourceError):
        _resolve_allowed_path("/etc/passwd", ())


def test_path_outside_allowed_root_is_denied(tmp_path: Path) -> None:
    from fastmcp.exceptions import ResourceError

    shared = tmp_path / "shared"
    shared.mkdir()
    outside = tmp_path / "private"
    outside.mkdir()

    with pytest.raises(ResourceError, match="Path not allowed"):
        _resolve_allowed_path(str(outside / "secret.csv"), (shared,))


def test_path_inside_allowed_root_is_permitted(tmp_path: Path) -> None:
    shared = tmp_path / "shared"
    shared.mkdir()
    target = shared / "report.csv"
    target.write_text("a,b\n1,2\n", encoding="utf-8")

    assert _resolve_allowed_path(str(target), (shared,)) == target.resolve()


def test_parent_traversal_out_of_root_is_denied(tmp_path: Path) -> None:
    """`..` must be resolved before the membership test, not after."""
    from fastmcp.exceptions import ResourceError

    shared = tmp_path / "shared"
    shared.mkdir()
    (tmp_path / "secret.csv").write_text("x", encoding="utf-8")

    with pytest.raises(ResourceError, match="Path not allowed"):
        _resolve_allowed_path(str(shared / ".." / "secret.csv"), (shared,))
