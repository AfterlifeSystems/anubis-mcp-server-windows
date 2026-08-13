# NeuralNexus MCP — Windows

Share folders on your Windows PC with your NeuralNexus avatar, so it can read
your own files and answer questions about them.

This is the Windows build of the NeuralNexus MCP server. Companion builds exist
for [Ubuntu](https://github.com/AfterlifeSystems/anubis-mcp-server-ubuntu-desktop)
and [macOS](https://github.com/AfterlifeSystems/anubis-mcp-server-mac-os).
**Your avatar can use several of them at once** — a Windows desktop, a Mac
laptop, and a Linux box all register as separate devices and stay connected
independently.

Your PC connects **outbound** to `api.neuralnexus.site`. There is no Cloudflare
account, no port forwarding, no inbound firewall rule, and no public IP.

![Example](imgs/example.png)

---

## Who this is for

| You are | Read |
|---|---|
| Someone who just wants it working | [Quick start](#quick-start) |
| Already installed, want to change something | [The manager window](#the-manager-window) |
| A developer working on this repo | [Local development](#local-development) |

## Requirements

- Windows 10 (64-bit) or Windows 11
- An Administrator account (registering a background service needs one prompt)
- A NeuralNexus API key starting with `sk-`, from
  [your account settings](https://api.neuralnexus.site/docs#POST/signup)
- Network access to `api.neuralnexus.site`
- Python 3.11+ installed and on `PATH`
  ([python.org](https://www.python.org/downloads/windows/) — tick **"Add
  python.exe to PATH"** during setup). The packaged installer would ship its
  own, but it is [not published yet](#a-packaged-installer-is-not-published-yet).

---

## Quick start

1. On the [repository page](https://github.com/AfterlifeSystems/anubis-mcp-server-windows),
   choose **Code → Download ZIP**.
2. Right-click the downloaded zip → **Extract All…** and pick a folder.

   > **Extract the whole archive first.** If you double-click a `.cmd` while
   > still looking *inside* the zip, Windows unpacks only that one file to a
   > temp folder, and it fails because the `scripts` folder is not there.

3. Open the extracted folder. You should see `Install NeuralNexus MCP.cmd`
   next to a `scripts` folder.
4. Double-click **`Install NeuralNexus MCP.cmd`**.
5. Approve the Administrator prompt — registering a background service needs it.
6. Paste your API key (starts with `sk-`) and choose the folder to share.
7. Done. The service starts immediately and runs whenever the PC is on.

To check on it later, double-click **`NeuralNexus MCP Manager.cmd`**.

> **Using OneDrive?** If the folder you shared is synced by OneDrive, right-click
> it in File Explorer and choose **"Always keep on this device"**. Files kept
> online-only are placeholders on disk, and the background service cannot
> download them on demand.

### A packaged installer is not published yet

`installer\` holds a complete Inno Setup build that produces a single
`NeuralNexusMCPSetup.exe` bundling its own Python, so end users would need no
Python and no extraction step. It has not been built and released yet, so the
extract-and-double-click route above is the way to install today. See
[Building the installer](#building-the-installer) if you want to produce one.

---

## The manager window

Double-click **`NeuralNexus MCP Manager.cmd`** (or run `.\neuralnexus-mcp.cmd gui`)
for a window that covers everything most people need:

- whether the service is running, and whether it starts with Windows
- **Start**, **Stop**, and **Restart**
- the list of shared folders, with **Add folder…** and **Stop sharing**
- a live tail of the log
- first-run setup — API key and folder — if the service is not configured yet

The manager runs as you, not as Administrator. It asks for Administrator once
per action that controls the service, and folder changes need no prompt at all
because your settings live in your own profile.

---

## Day-to-day commands

Everything in the manager window is also available from a terminal. Run these
from the install folder (or the repo).

| Command | What it does |
|---|---|
| `.\neuralnexus-mcp.cmd gui` | Open the manager window |
| `.\neuralnexus-mcp.cmd` | Interactive menu |
| `.\neuralnexus-mcp.cmd status` | Service state and current settings |
| `.\neuralnexus-mcp.cmd start` | Start the service |
| `.\neuralnexus-mcp.cmd stop` | Stop the service |
| `.\neuralnexus-mcp.cmd restart` | Restart the service |
| `.\neuralnexus-mcp.cmd folders` | List shared folders |
| `.\neuralnexus-mcp.cmd add-folder "C:\path"` | Share another folder |
| `.\neuralnexus-mcp.cmd remove-folder "C:\path"` | Stop sharing a folder |
| `.\neuralnexus-mcp.cmd logs` | Follow the log file |
| `.\neuralnexus-mcp.cmd uninstall` | Remove the service |

None of these need an elevated window: `start`, `stop`, `restart`, `install`,
and `uninstall` request Administrator for themselves, and the rest do not need
it. You can also manage the service from **Services** (`services.msc`) — look
for **NeuralNexus MCP**.

### Logs

```
C:\ProgramData\NeuralNexus\neuralnexus-mcp\logs\daemon.log
```

Or follow it live with `.\neuralnexus-mcp.cmd logs`.

The log lives under `%PROGRAMDATA%` rather than your user folder because the
service runs as `LocalSystem` and cannot write to your `%APPDATA%`.

### Where your settings live

```
%APPDATA%\neuralnexus-mcp\config.json        settings, device id, shared folders
%APPDATA%\neuralnexus-mcp\credentials.json   your API key
```

`credentials.json` holds a plaintext key, so it is locked down to your account
and `SYSTEM` with a restrictive ACL that does not inherit from its parent.

---

## How the service account affects you

This build runs as a **Windows Service**, which is what lets it start on boot
without anyone logging in. A service does not run inside your logon session,
which has two consequences worth knowing:

- The installer records the **absolute** path of your config folder and your
  shared folders while it runs as you. The service cannot work them out on its
  own — as `LocalSystem` it would resolve `%APPDATA%` and `~` to the system
  profile.
- OneDrive Files On-Demand placeholders will not hydrate for the service (see
  the note in [Quick start](#quick-start)).

If you move your profile or your shared folder to a new path, re-run
`add-folder` / `remove-folder` rather than editing paths by hand.

---

## Non-interactive / scripted install

```powershell
$env:NEURALNEXUS_API_KEY    = "sk-..."
$env:NEURALNEXUS_WATCH_FOLDER = "C:\Users\you\Documents\health"
.\scripts\install.ps1
```

Or drive the daemon directly:

```powershell
.\.venv\Scripts\python.exe -m src.daemon setup `
    --non-interactive --api-key sk-... --watch "C:\path\to\data"
.\.venv\Scripts\python.exe -m src.daemon install-service `
    --config-dir "$env:APPDATA\neuralnexus-mcp"
```

---

## How it works

```
   Your Windows PC                              api.neuralnexus.site
  ┌───────────────────────────┐                ┌──────────────────────┐
  │  NeuralNexus MCP service  │                │                      │
  │  127.0.0.1:8000/mcp       │                │   Your avatar        │
  │                           │                │                      │
  │  outbound WebSocket  ─────┼───────────────▶│   /mcp/relay         │
  │  (no inbound ports)       │◀───────────────┼── proxy requests     │
  └───────────────────────────┘                └──────────────────────┘
```

1. The service runs a local MCP server bound to `127.0.0.1` only.
2. It opens an outbound WebSocket to `wss://api.neuralnexus.site/mcp/relay`.
3. The API sends `proxy` messages down that socket; the service replays them
   against the local MCP server and returns a `proxy_response`.
4. Every 30 seconds it sends a heartbeat so the API knows the device is alive.

Only the folders you shared are reachable, and only through five read-only
tools: `list_all_files`, `get_file_info`, `preview_data`, `read_file_bytes`,
and `read_files_for_sandbox`. Nothing writes to your disk.

### Connection modes

| Mode | Use |
|---|---|
| `relay` (default) | Outbound WebSocket. No port forwarding. |
| `local` | Local-only, for development against a local Anubis. |

---

## Local development

Development uses a **separate service, config directory, and port** from
production, so the two never collide.

```powershell
copy .env.dev.example .env.dev
# edit NEURALNEXUS_API_BASE_URL, PORT, NEURALNEXUS_MCP_CONFIG_DIR

.\scripts\dev.ps1 start
.\scripts\dev.ps1 status
.\scripts\dev.ps1 logs
.\scripts\dev.ps1 stop
.\scripts\dev.ps1 restart
```

| | Production | Development |
|---|---|---|
| Service | `NeuralNexusMCP` | `NeuralNexusMCPDev` |
| Env file | `.env` | `.env.dev` |
| Config | `%APPDATA%\neuralnexus-mcp` | `%APPDATA%\neuralnexus-mcp-dev` |
| Port | 8000 | 9990 |

### Foreground MCP only (no service, no relay)

```powershell
$env:MCP_REQUIRE_DEVICE_AUTH = "false"
.\.venv\Scripts\python.exe -m src.server.app
```

### Daemon CLI (advanced)

```powershell
.\.venv\Scripts\python.exe -m src.daemon setup       # interactive first-time config
.\.venv\Scripts\python.exe -m src.daemon start       # MCP + relay in the foreground
.\.venv\Scripts\python.exe -m src.daemon status
.\.venv\Scripts\python.exe -m src.daemon configure
.\.venv\Scripts\python.exe -m src.daemon login
.\.venv\Scripts\python.exe -m src.daemon service-status
```

### Tests

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements.dev.txt
.\.venv\Scripts\python.exe -m pytest tests\ -v
```

The suite runs on any platform. Tests that assert Windows ACL or path
semantics skip themselves elsewhere, and the Windows path rules are also
exercised off-Windows by patching the platform flag.

### Building the installer

Needs a Windows machine with [Inno Setup 6](https://jrsoftware.org/isdl.php):

```powershell
.\installer\build_installer.ps1
# -> dist\NeuralNexusMCPSetup.exe
```

The build downloads an embedded CPython, enables `site-packages` in its `._pth`
file, vendors every dependency at build time, and packs the result. The
resulting installer needs no network access and no Python on the target machine.

**No release has been published yet**, which is why [Quick start](#quick-start)
documents the extract-and-double-click route instead. To publish one, run the
build above on Windows and attach `dist\NeuralNexusMCPSetup.exe` to a GitHub
release; then the quick start can become "download the exe and run it". The
output is unsigned, so SmartScreen warns on first run until it is signed with an
Authenticode certificate.

---

## API contract (Anubis / backend developers)

The local daemon expects these endpoints on the API:

| Endpoint | Purpose |
|----------|---------|
| `WSS /mcp/relay` | Outbound relay; API sends `proxy` messages, daemon returns `proxy_response` |
| `POST /mcp/register` | HTTP registration / pending consent |
| `POST /mcp/heartbeat` | Keep-alive (every ~30s) |
| `POST /mcp/unregister` | Clean shutdown |

All requests carry the user's key in an `API-KEY` header.

### Relay registration (WebSocket)

```json
{
  "type": "register",
  "connection_mode": "relay",
  "device_id": "...",
  "device_secret": "mcp_dev_...",
  "server_name": "Windows-OS-Filesystem",
  "transport": "streamable_http",
  "allowed_roots": ["C:\\Users\\you\\Documents\\health"],
  "local_mcp_url": "http://127.0.0.1:8000"
}
```

### HTTP registration (`connection_mode: relay`)

```json
{
  "connection_mode": "relay",
  "transport": "relay",
  "mcp_url": "https://api.neuralnexus.site/mcp/relay/<device_id>",
  "device_secret": "mcp_dev_...",
  "device_id": "...",
  "allowed_roots": ["C:\\Users\\you\\Documents\\health"],
  "server_name": "Windows-OS-Filesystem"
}
```

`server_name` is what distinguishes this device from the user's Mac and Linux
devices, so it must stay `Windows-OS-Filesystem` unless `MCP_SERVER_NAME`
overrides it.

---

## Uninstall

Double-click `Uninstall NeuralNexus MCP.cmd`, or use **Advanced → Uninstall
NeuralNexus MCP** in the manager window. Either way you are asked whether to
delete your saved settings and API key. (Once a packaged installer is published,
**Apps → Installed apps → NeuralNexus MCP → Uninstall** does the same thing.)

From a command line:

```powershell
.\neuralnexus-mcp.cmd uninstall              # service only
.\scripts\uninstall.ps1 -Purge               # also .venv, config, and logs
```

---

## Troubleshooting

| Problem | What to try |
|---------|-------------|
| A `.cmd` window flashes and vanishes, or "The argument '.\scripts\install.ps1' … does not exist" | You ran it from inside the zip window. Extract the whole archive first, then run it from the extracted folder — the `.cmd` needs the `scripts` folder beside it |
| "Windows protected your PC" | Expected on downloaded files — **More info** → **Run anyway**, or right-click the file → Properties → **Unblock** |
| "Access is denied" managing the service | Use the manager window or `neuralnexus-mcp.cmd`, which request Administrator per action; `Install NeuralNexus MCP.cmd` elevates itself |
| Service will not start | `.\neuralnexus-mcp.cmd status`, then `.\neuralnexus-mcp.cmd logs` — or read the log pane in the manager window |
| Reading OneDrive files hangs or fails | The file is online-only — right-click the folder → **Always keep on this device** |
| Avatar sees no folders | `.\neuralnexus-mcp.cmd folders`; a folder that was deleted or is on an unplugged drive is dropped automatically |
| Tool calls say "Path not allowed" | The path is outside every shared folder. Add it with `add-folder` |
| Network paths rejected | `\\server\share` is not supported. Map it to a drive letter and share that |
| `.ps1` will not run on double-click | Expected — use the `.cmd` files, which set the execution policy for that one call |
| Settings in the wrong place | The service runs as `LocalSystem`; re-run the installer so it records your profile path again |
| Dev vs prod confusion | Prod: `neuralnexus-mcp.cmd` + `.env` + `%APPDATA%\neuralnexus-mcp` · Dev: `scripts\dev.ps1` + `.env.dev` + `%APPDATA%\neuralnexus-mcp-dev` |

---

## Project layout (high overview)

```
Install NeuralNexus MCP.cmd     Double-click installer for non-developers
Uninstall NeuralNexus MCP.cmd   Double-click uninstaller
NeuralNexus MCP Manager.cmd     Double-click launcher for the manager window
manager.ps1                     The manager window (Windows Forms)
neuralnexus-mcp.cmd / .ps1      Console entrypoint (menu + commands)
scripts/lib.ps1                 Platform seam: service lifecycle, env, logs
scripts/action.ps1              One operation per process, elevated on demand
scripts/                        install, stop, uninstall, dev helpers
installer/                      Embedded-Python build + Inno Setup wizard
src/daemon/                     Setup, relay, registration, Windows Service host
src/server/                     Local MCP HTTP server + path allow-list
.env.example                    Optional production overrides
.env.dev.example                Local Anubis / dev template
```

---

## Reference Documentation

- [LangChain MCP docs](https://docs.langchain.com/oss/python/langchain/mcp)
- [FastMCP quickstart](https://gofastmcp.com/getting-started/quickstart)
