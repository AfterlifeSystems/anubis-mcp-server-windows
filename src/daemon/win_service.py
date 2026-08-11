"""Windows Service host for the NeuralNexus MCP daemon.

This is the Windows counterpart to the systemd unit on Ubuntu and the launchd
agent on macOS. It runs the identical ``_run_daemon`` coroutine; the only job
of this module is to translate Service Control Manager lifecycle calls into
that coroutine's existing startup and shutdown path.

Two Windows-specific constraints shape the design:

1. ``SvcStop`` is invoked on a different thread from the one running the event
   loop, so it cannot touch the asyncio stop event directly. It hands the work
   to the loop with ``call_soon_threadsafe``.
2. The SCM never sends SIGTERM. Without the injected stop event the service
   could only ever be force-killed, which would skip the unregister call and
   leave a stale device registered with the API.

The service is registered against the interpreter directly (``python.exe
win_service.py``) rather than pywin32's ``pythonservice.exe`` helper, because
the shipped build runs an embedded Python where that helper is not reliably
locatable.
"""

from __future__ import annotations

import asyncio
import logging
import os
import sys
import threading
from pathlib import Path

# The service starts with an unpredictable working directory, so the repo root
# must be on sys.path before any src.* import can succeed.
ROOT_DIR = Path(__file__).resolve().parents[2]
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

import servicemanager  # noqa: E402
import win32event  # noqa: E402
import win32service  # noqa: E402
import win32serviceutil  # noqa: E402

from src.daemon.__main__ import _run_daemon  # noqa: E402
from src.daemon.config import Credentials, DaemonConfig  # noqa: E402
from src.daemon.logging_setup import configure_logging  # noqa: E402

logger = logging.getLogger(__name__)

PRODUCTION_SERVICE_NAME = "NeuralNexusMCP"
DEVELOPMENT_SERVICE_NAME = "NeuralNexusMCPDev"


class _BaseNeuralNexusService(win32serviceutil.ServiceFramework):
    """Shared lifecycle for the production and development services."""

    _svc_name_ = PRODUCTION_SERVICE_NAME
    _svc_display_name_ = "NeuralNexus MCP"
    _svc_description_ = (
        "Shares the folders you chose with your NeuralNexus avatar over an "
        "outbound connection. No inbound ports are opened."
    )
    _is_development = False

    def __init__(self, args: list[str]) -> None:
        super().__init__(args)
        self._stop_requested = win32event.CreateEvent(None, 0, 0, None)
        self._loop: asyncio.AbstractEventLoop | None = None
        self._stop_event: asyncio.Event | None = None
        self._ready = threading.Event()
        self._exit_code = 0

    # -- SCM callbacks -------------------------------------------------

    def SvcStop(self) -> None:
        self.ReportServiceStatus(win32service.SERVICE_STOP_PENDING)
        logger.info("Stop requested by the Service Control Manager.")

        # Wait briefly for startup to publish the loop, otherwise a stop that
        # races startup would fall through to a hard kill.
        self._ready.wait(timeout=15)
        if self._loop is not None and self._stop_event is not None:
            self._loop.call_soon_threadsafe(self._stop_event.set)
        win32event.SetEvent(self._stop_requested)

    def SvcDoRun(self) -> None:
        configure_logging(to_file=True, dev=self._is_development)
        servicemanager.LogMsg(
            servicemanager.EVENTLOG_INFORMATION_TYPE,
            servicemanager.PYS_SERVICE_STARTED,
            (self._svc_name_, ""),
        )
        try:
            self._exit_code = self._run()
        except Exception:
            logger.exception("NeuralNexus MCP service terminated with an error.")
            self._exit_code = 1
        finally:
            servicemanager.LogMsg(
                servicemanager.EVENTLOG_INFORMATION_TYPE,
                servicemanager.PYS_SERVICE_STOPPED,
                (self._svc_name_, ""),
            )
        if self._exit_code:
            # A non-zero exit is what triggers the SCM recovery actions.
            self.ReportServiceStatus(
                win32service.SERVICE_STOPPED,
                win32ExitCode=win32service.ERROR_SERVICE_SPECIFIC_ERROR,
                svcExitCode=self._exit_code,
            )

    # -- daemon plumbing -----------------------------------------------

    def _capture_loop(
        self,
        loop: asyncio.AbstractEventLoop,
        stop_event: asyncio.Event,
    ) -> None:
        self._loop = loop
        self._stop_event = stop_event
        self._ready.set()

    def _run(self) -> int:
        os.chdir(ROOT_DIR)

        credentials = Credentials.load()
        if credentials is None:
            logger.error(
                "No API key found in %s. Re-run the installer or "
                "`python -m src.daemon setup` before starting the service.",
                os.getenv("NEURALNEXUS_MCP_CONFIG_DIR", "the config directory"),
            )
            self._ready.set()
            return 1

        config = DaemonConfig.load()
        try:
            return asyncio.run(
                _run_daemon(
                    config,
                    credentials,
                    install_signal_handlers=False,
                    on_ready=self._capture_loop,
                )
            )
        finally:
            # Unblock SvcStop even if startup failed before on_ready fired.
            self._ready.set()


class NeuralNexusMcpService(_BaseNeuralNexusService):
    _svc_name_ = PRODUCTION_SERVICE_NAME
    _svc_display_name_ = "NeuralNexus MCP"
    _is_development = False


class NeuralNexusMcpDevService(_BaseNeuralNexusService):
    _svc_name_ = DEVELOPMENT_SERVICE_NAME
    _svc_display_name_ = "NeuralNexus MCP (development)"
    _is_development = True


def _service_class(dev: bool) -> type[_BaseNeuralNexusService]:
    return NeuralNexusMcpDevService if dev else NeuralNexusMcpService


def main(argv: list[str] | None = None) -> int:
    """Entry point for both the SCM dispatcher and manual service commands."""
    argv = list(sys.argv if argv is None else argv)

    dev = "--dev" in argv
    if dev:
        argv.remove("--dev")
    service_class = _service_class(dev)

    if len(argv) == 1:
        # Started by the SCM with no arguments: hand over to the dispatcher.
        servicemanager.Initialize()
        servicemanager.PrepareToHostSingle(service_class)
        servicemanager.StartServiceCtrlDispatcher()
        return 0

    win32serviceutil.HandleCommandLine(service_class, argv=argv)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
