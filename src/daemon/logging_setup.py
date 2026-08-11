"""Logging configuration shared by the console daemon and the Windows Service.

The Unix ports let the init system capture stdout — systemd to the journal,
launchd to a StandardOutPath file. The Windows Service Control Manager does
neither: a service has no console, and ``sys.stdout`` can be ``None``, which
makes ``logging.basicConfig()`` alone both useless and a potential crash. So
the daemon owns its own rotating log file instead.
"""

from __future__ import annotations

import logging
import logging.handlers
import os
import sys
from pathlib import Path

LOG_FORMAT = "%(asctime)s %(levelname)s %(name)s: %(message)s"
MAX_LOG_BYTES = 5 * 1024 * 1024
LOG_BACKUP_COUNT = 3


def log_directory(*, dev: bool = False) -> Path:
    """Where the daemon writes its log file.

    On Windows this deliberately is not %APPDATA%: the service runs as
    LocalSystem and would resolve that to the system profile, so the log would
    land somewhere the user cannot find. %PROGRAMDATA% is machine-wide and
    writable by the service, and the user can still open it.
    """
    override = os.getenv("NEURALNEXUS_MCP_LOG_DIR")
    if override:
        return Path(os.path.expandvars(override)).expanduser()

    name = "neuralnexus-mcp-dev" if dev else "neuralnexus-mcp"
    if sys.platform == "win32":
        program_data = os.getenv("PROGRAMDATA", r"C:\ProgramData")
        return Path(program_data) / "NeuralNexus" / name / "logs"
    return Path.home() / ".local" / "state" / name


def log_file_path(*, dev: bool = False) -> Path:
    return log_directory(dev=dev) / "daemon.log"


def configure_logging(
    verbose: bool = False,
    *,
    to_file: bool = False,
    dev: bool = False,
) -> None:
    """Configure root logging for either the console or the service host."""
    level = logging.DEBUG if verbose else logging.INFO
    root_logger = logging.getLogger()
    root_logger.setLevel(level)
    for handler in list(root_logger.handlers):
        root_logger.removeHandler(handler)

    formatter = logging.Formatter(LOG_FORMAT)

    if to_file:
        path = log_file_path(dev=dev)
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            file_handler = logging.handlers.RotatingFileHandler(
                path,
                maxBytes=MAX_LOG_BYTES,
                backupCount=LOG_BACKUP_COUNT,
                encoding="utf-8",
            )
            file_handler.setFormatter(formatter)
            root_logger.addHandler(file_handler)
        except OSError:
            # Losing the log file must not stop the daemon from serving.
            pass

    # A service can have sys.stderr set to None, which would make StreamHandler
    # raise on the first record it writes.
    if sys.stderr is not None:
        stream_handler = logging.StreamHandler()
        stream_handler.setFormatter(formatter)
        root_logger.addHandler(stream_handler)

    if not root_logger.handlers:
        root_logger.addHandler(logging.NullHandler())
