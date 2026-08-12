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
| A developer working on this repo | [Local development](#local-development) |

## Requirements

- Windows 10 (64-bit) or Windows 11
- An Administrator account (registering a background service needs one prompt)
- A NeuralNexus API key starting with `sk-`, from
  [your account settings](https://api.neuralnexus.site/docs#POST/signup)
- Network access to `api.neuralnexus.site`

Python is **not** required — the installer ships its own.

---

## Quick start

1. Download `NeuralNexusMCPSetup.exe` from the releases page.
2. Double-click it.
3. Windows will show **"Windows protected your PC"**. This installer is not yet
   code-signed. Click **More info** → **Run anyway**.
4. Approve the Administrator prompt.
5. Paste your API key (starts with `sk-`).
6. Choose the folder to share.
7. Done. The service starts immediately and runs whenever the PC is on.

To check on it later, open **NeuralNexus MCP Manager** from the Start menu.

> **Using OneDrive?** If the folder you shared is synced by OneDrive, right-click
> it in File Explorer and choose **"Always keep on this device"**. Files kept
> online-only are placeholders on disk, and the background service cannot
> download them on demand.

### Installing from the repository instead

If you have the source rather than the packaged installer:

1. Download the repo zip and **extract the whole archive** to a folder
   (do not double-click the `.cmd` from inside the zip window — Windows then
   only unpacks that one file and install will fail looking for `scripts\`).
2. Open the extracted folder. You should see `Install NeuralNexus MCP.cmd`
   next to a `scripts` folder.
3. Double-click `Install NeuralNexus MCP.cmd`.

It requests Administrator rights, creates a virtual environment, asks for your
API key and folder, then registers and starts the service. This path needs
Python 3.11+ already installed and on `PATH`.

---

## Day-to-day commands

Run these from the install folder (or the repo). The manager does not need
Administrator rights for read-only commands.

| Command | What it does |
|---|---|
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

You can also manage the service from **Services** (`services.msc`) — look for
**NeuralNexus MCP**.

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

Use **Apps → Installed apps → NeuralNexus MCP → Uninstall**, or double-click
`Uninstall NeuralNexus MCP.cmd` in the repo. Either way you are asked whether to
delete your saved settings and API key.

From a command line:

```powershell
.\neuralnexus-mcp.cmd uninstall              # service only
.\scripts\uninstall.ps1 -Purge               # also .venv, config, and logs
```

---

## Troubleshooting

| Problem | What to try |
|---------|-------------|
| "Windows protected your PC" on the installer | Expected — the installer is unsigned. **More info** → **Run anyway** |
| "Access is denied" managing the service | Run from an Administrator PowerShell, or use `Install NeuralNexus MCP.cmd`, which elevates itself |
| Service will not start | `.\neuralnexus-mcp.cmd status`, then `.\neuralnexus-mcp.cmd logs` |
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
neuralnexus-mcp.cmd / .ps1      Main user entrypoint (menu + commands)
scripts/lib.ps1                 Platform seam: service lifecycle, env, logs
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
