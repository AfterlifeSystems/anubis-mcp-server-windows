"""Register, configure, and control the NeuralNexus MCP Windows Service.

Separate from ``win_service`` (which *is* the service) so that installing and
managing the service never imports the service host itself.

This module is the Windows equivalent of ``install_systemd_unit`` on Ubuntu and
``install_launchd_service`` on macOS, and it carries the same responsibility
those functions have: bake every path into the service definition as an
absolute value. Neither systemd nor launchd expands ``~``, and the Windows
Service has a stricter version of the same problem — it runs as LocalSystem, so
``%APPDATA%`` and ``~`` resolve to the system profile rather than the user's.
"""

from __future__ import annotations

import logging
import os
import subprocess
import sys
import winreg
from pathlib import Path

import win32service
import win32serviceutil

from src.daemon.win_service import (
    DEVELOPMENT_SERVICE_NAME,
    PRODUCTION_SERVICE_NAME,
    NeuralNexusMcpDevService,
    NeuralNexusMcpService,
)

logger = logging.getLogger(__name__)

ROOT_DIR = Path(__file__).resolve().parents[2]
SERVICE_MODULE = ROOT_DIR / "src" / "daemon" / "win_service.py"

# Restart after 5s, again after 5s, then back off to 60s; reset the counter
# after a day without a failure. Mirrors systemd Restart=on-failure/RestartSec=5
# and launchd KeepAlive + ThrottleInterval 5.
RECOVERY_ACTIONS = "restart/5000/restart/5000/restart/60000"
RECOVERY_RESET_SECONDS = "86400"

# Environment variables worth forwarding into the service. Anything absent from
# the caller's environment is skipped rather than written empty.
FORWARDED_ENVIRONMENT_VARIABLES = (
    "NEURALNEXUS_MCP_CONFIG_DIR",
    "NEURALNEXUS_MCP_LOG_DIR",
    "NEURALNEXUS_API_BASE_URL",
    "MCP_HOST",
    "MCP_PATH",
    "MCP_SERVER_NAME",
    "MCP_WATCHED_ROOTS",
    "HEALTH_DATA_DIR",
    "PORT",
)


def service_name(*, dev: bool = False) -> str:
    return DEVELOPMENT_SERVICE_NAME if dev else PRODUCTION_SERVICE_NAME


def _service_class(dev: bool):
    return NeuralNexusMcpDevService if dev else NeuralNexusMcpService


def _python_executable() -> str:
    """The interpreter the service should run.

    ``pythonw.exe`` is preferred so no console window flashes, but a service
    has no desktop session anyway; the real reason is that it keeps behaviour
    identical whether the service is started by the SCM or run by hand.
    """
    executable = Path(sys.executable)
    windowless = executable.with_name("pythonw.exe")
    return str(windowless if windowless.exists() else executable)


def _registry_key_path(name: str) -> str:
    return rf"SYSTEM\CurrentControlSet\Services\{name}"


def _write_service_environment(name: str, environment: dict[str, str]) -> None:
    """Persist environment variables into the service's registry key.

    A Windows Service has no equivalent of systemd's ``EnvironmentFile`` or the
    ``bash -c 'set -a; . .env'`` wrapper the launchd plist uses, so the values
    are written as the REG_MULTI_SZ ``Environment`` value the SCM reads.
    """
    if not environment:
        return
    entries = [f"{key}={value}" for key, value in sorted(environment.items())]
    with winreg.OpenKey(
        winreg.HKEY_LOCAL_MACHINE,
        _registry_key_path(name),
        0,
        winreg.KEY_SET_VALUE,
    ) as key:
        winreg.SetValueEx(key, "Environment", 0, winreg.REG_MULTI_SZ, entries)


def _collect_environment(config_dir: str | None) -> dict[str, str]:
    environment: dict[str, str] = {}
    for variable in FORWARDED_ENVIRONMENT_VARIABLES:
        value = os.getenv(variable)
        if value:
            environment[variable] = os.path.expandvars(value)
    if config_dir:
        # Explicit argument wins: this is the user-profile path the installer
        # captured while running elevated, and the service cannot derive it.
        environment["NEURALNEXUS_MCP_CONFIG_DIR"] = str(
            Path(os.path.expandvars(config_dir)).expanduser()
        )
    return environment


def _apply_recovery_actions(name: str) -> None:
    try:
        subprocess.run(
            [
                "sc.exe",
                "failure",
                name,
                f"reset={RECOVERY_RESET_SECONDS}",
                f"actions={RECOVERY_ACTIONS}",
            ],
            check=True,
            capture_output=True,
        )
    except (OSError, subprocess.CalledProcessError) as exc:
        logger.warning(
            "Could not configure automatic restart for %s: %s. The service will "
            "still run, but will not restart itself if it crashes.",
            name,
            exc,
        )


def install_service(*, dev: bool = False, config_dir: str | None = None) -> int:
    """Register the service with the SCM (requires Administrator)."""
    name = service_name(dev=dev)
    service_class = _service_class(dev)
    class_string = f"{service_class.__module__}.{service_class.__name__}"

    exe_arguments = f'"{SERVICE_MODULE}"'
    if dev:
        exe_arguments += " --dev"

    try:
        win32serviceutil.InstallService(
            class_string,
            name,
            service_class._svc_display_name_,
            startType=win32service.SERVICE_AUTO_START,
            exeName=_python_executable(),
            exeArgs=exe_arguments,
            description=service_class._svc_description_,
            # Delayed start keeps the daemon from competing with logon work and
            # from racing the network stack on a cold boot.
            delayedstart=True,
        )
    except Exception as exc:
        print(f"Failed to install the {name} service: {exc}", file=sys.stderr)
        print(
            "Installing a Windows Service requires an Administrator prompt.",
            file=sys.stderr,
        )
        return 1

    _write_service_environment(name, _collect_environment(config_dir))
    _apply_recovery_actions(name)
    print(f"Installed the {name} service.")
    return 0


def uninstall_service(*, dev: bool = False) -> int:
    name = service_name(dev=dev)
    stop_service(dev=dev, quiet=True)
    try:
        win32serviceutil.RemoveService(name)
    except Exception as exc:
        print(f"Failed to remove the {name} service: {exc}", file=sys.stderr)
        return 1
    print(f"Removed the {name} service.")
    return 0


def start_service(*, dev: bool = False) -> int:
    name = service_name(dev=dev)
    try:
        win32serviceutil.StartService(name)
    except Exception as exc:
        print(f"Failed to start {name}: {exc}", file=sys.stderr)
        return 1
    print(f"Started {name}.")
    return 0


def stop_service(*, dev: bool = False, quiet: bool = False) -> int:
    name = service_name(dev=dev)
    try:
        win32serviceutil.StopService(name)
    except Exception as exc:
        if not quiet:
            print(f"Failed to stop {name}: {exc}", file=sys.stderr)
        return 1
    if not quiet:
        print(f"Stopped {name}.")
    return 0


def restart_service(*, dev: bool = False) -> int:
    stop_service(dev=dev, quiet=True)
    return start_service(dev=dev)


def service_status(*, dev: bool = False) -> str:
    """Human-readable SCM state, or 'not installed'."""
    name = service_name(dev=dev)
    try:
        state = win32serviceutil.QueryServiceStatus(name)[1]
    except Exception:
        return "not installed"
    return {
        win32service.SERVICE_STOPPED: "stopped",
        win32service.SERVICE_START_PENDING: "starting",
        win32service.SERVICE_STOP_PENDING: "stopping",
        win32service.SERVICE_RUNNING: "running",
        win32service.SERVICE_CONTINUE_PENDING: "continuing",
        win32service.SERVICE_PAUSE_PENDING: "pausing",
        win32service.SERVICE_PAUSED: "paused",
    }.get(state, f"unknown ({state})")


def is_installed(*, dev: bool = False) -> bool:
    return service_status(dev=dev) != "not installed"
