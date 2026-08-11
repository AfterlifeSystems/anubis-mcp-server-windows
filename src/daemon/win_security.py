"""Windows file-permission helpers.

The Unix builds of this server protect the saved API key with
``path.chmod(0o600)``. On Windows that call silently succeeds while changing
nothing meaningful — ``chmod`` only toggles the read-only attribute, so the
credentials file stays readable by every other account on the machine. The
credential is a plaintext ``sk-`` key, so this module replaces that no-op with
a real access-control list.
"""

from __future__ import annotations

import logging
import os
import subprocess
import sys
from pathlib import Path

logger = logging.getLogger(__name__)

IS_WINDOWS = sys.platform == "win32"


def _restrict_with_pywin32(path: Path) -> bool:
    """Rewrite the file's DACL to owner + SYSTEM only. True when applied."""
    try:
        import ntsecuritycon
        import win32api
        import win32security
    except ImportError:
        return False

    try:
        user_sid, _domain, _type = win32security.LookupAccountName(
            "", win32api.GetUserNameEx(win32api.NameSamCompatible)
        )
        system_sid = win32security.ConvertStringSidToSid("S-1-5-18")

        # A fresh, empty DACL. Building it from scratch rather than editing the
        # inherited one is the point: the inherited entries are exactly what
        # grants other local accounts access.
        dacl = win32security.ACL()
        for sid in (user_sid, system_sid):
            dacl.AddAccessAllowedAce(
                win32security.ACL_REVISION,
                ntsecuritycon.FILE_ALL_ACCESS,
                sid,
            )

        descriptor = win32security.GetFileSecurity(
            str(path), win32security.DACL_SECURITY_INFORMATION
        )
        descriptor.SetSecurityDescriptorDacl(1, dacl, 0)
        win32security.SetFileSecurity(
            str(path),
            # PROTECTED_DACL_SECURITY_INFORMATION severs inheritance, so the
            # parent folder's permissive entries cannot flow back in.
            win32security.DACL_SECURITY_INFORMATION
            | win32security.PROTECTED_DACL_SECURITY_INFORMATION,
            descriptor,
        )
        return True
    except Exception as exc:  # pragma: no cover - depends on live Windows ACLs
        logger.debug("pywin32 ACL tightening failed for %s: %s", path, exc)
        return False


def _restrict_with_icacls(path: Path) -> bool:
    """Fallback for runtimes without pywin32. True when icacls succeeded."""
    username = os.getenv("USERNAME")
    if not username:
        return False
    try:
        subprocess.run(
            ["icacls", str(path), "/inheritance:r"],
            check=True,
            capture_output=True,
        )
        subprocess.run(
            ["icacls", str(path), "/grant:r", f"{username}:F", "SYSTEM:F"],
            check=True,
            capture_output=True,
        )
        return True
    except (OSError, subprocess.CalledProcessError) as exc:  # pragma: no cover
        logger.debug("icacls ACL tightening failed for %s: %s", path, exc)
        return False


def restrict_file_to_owner(path: Path) -> None:
    """Restrict a file to its owner (and SYSTEM), across platforms.

    On Windows the DACL is rewritten and inheritance is severed. Everywhere
    else this is the original ``chmod(0o600)``, so the same call site works in
    all three ports and the credential is never left world-readable.

    Failure is logged rather than raised: an unprotected credentials file is
    worth a warning, but not worth aborting a working install over.
    """
    if not IS_WINDOWS:
        path.chmod(0o600)
        return

    if _restrict_with_pywin32(path) or _restrict_with_icacls(path):
        return

    logger.warning(
        "Could not restrict permissions on %s. Other accounts on this computer "
        "may be able to read your NeuralNexus API key.",
        path,
    )
