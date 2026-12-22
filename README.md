# antigravity-headroom-installer

Installer, health check and uninstaller that connect **Google Antigravity** to **[Headroom](https://github.com/headroomlabs-ai/headroom)** (local context-compression proxy + MCP server) on macOS.

This is an independent project. It is not affiliated with Google or Headroom Labs.

## Requirements

- macOS with a logged-in desktop session (a plain SSH session cannot start the LaunchAgent)
- Python 3.8+ (comes with the Command Line Tools: `xcode-select --install`)
- The `headroom` CLI, or [uv](https://docs.astral.sh/uv/getting-started/installation/) so the installer can install it (about 700 MB)

## Install

```zsh
git clone https://github.com/serhatsacan7/antigravity-headroom-installer.git
cd antigravity-headroom-installer
./install.sh --dry-run   # shows the plan, changes nothing
./install.sh             # asks before each change
```

Then restart Antigravity. Check the setup at any time with `./doctor.sh`.

Run it as your normal user, without `sudo`. Each macOS account needs its own install.

| Option | Effect |
|---|---|
| `--dry-run` | Show the plan only |
| `-y`, `--yes` | Answer yes to every question |
| `--replace-existing` | Replace a `headroom` MCP entry that this installer did not create |
| `--skip-doctor` | Skip the final verification |

| Variable | Default |
|---|---|
| `HEADROOM_BIN` | newest `headroom` in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` or `PATH` |
| `HEADROOM_PROXY_PORT` / `HEADROOM_PROXY_HOST` | `8787` / `127.0.0.1` |
| `HEADROOM_START_TIMEOUT` | `120` seconds |

Exit codes of `install.sh`: `0` installed, `1` failed and rolled back, `2` bad option, `3` incomplete because a step was declined or skipped.

## What it changes

| Item | Change |
|---|---|
| `~/.gemini/config/mcp_config.json` | Adds `mcpServers.headroom`. Other servers and settings are kept. |
| `~/.gemini/GEMINI.md` | Appends the section in [`templates/GEMINI.md`](templates/GEMINI.md) (written in Turkish; edit it before installing if you prefer another language). |
| `~/Library/LaunchAgents/com.antigravity.headroom-proxy.plist` | Created **only if** nothing is listening on the port and no other LaunchAgent runs a Headroom proxy there. |
| `~/Library/Application Support/antigravity-headroom-installer/` | Record of the changes, and backups. |
| Headroom CLI | Installed with uv only if missing: `headroom-ai[proxy,mcp]==0.46.0` |

- **Existing proxy:** used as it is. It is never stopped, upgraded or reconfigured.
- **Existing `headroom` MCP entry:** kept, unless you pass `--replace-existing`.
- **Running it again:** changes nothing if everything is already in place.
- **Failure or Ctrl-C:** files and the LaunchAgent go back to their previous state. A CLI that uv just installed is kept, and the installer says so.

Headroom itself has a telemetry beacon. Run `headroom telemetry` to see what it sends and how to turn it off.

## Uninstall

```zsh
./uninstall.sh --dry-run
./uninstall.sh
```

It removes only what the installer recorded. Config files you have not touched since installation are restored byte for byte. Entries you edited, or that the installer did not add, are kept and reported. The Headroom CLI, `~/.headroom` data, logs in `~/Library/Logs/headroom-proxy*.log` and the backups stay.

If you installed a copy from before v1.0.0, there is no record of its changes: the LaunchAgent is still removed, but delete the `headroom` MCP entry and the `## Headroom MCP Kullanım Kuralı` section by hand.

## Version compatibility

The CLI/MCP server and the proxy can come from different installations, for example uv and an older pip install started by your own LaunchAgent. The installer reports a difference and never changes versions by itself.

Tested by compressing content, then retrieving it **through the proxy** from a client with a separate store, and comparing it with the original:

| CLI/MCP | Proxy | Result |
|---|---|---|
| 0.46.0 | 0.46.0 | Compatible |
| 0.46.0 | 0.30.0 | Compatible |
| other | other | Not tested: `doctor.sh` warns |

This covers the three MCP tools (`headroom_compress`, `headroom_retrieve`, `headroom_stats`). It does not mean that an old proxy has the features or fixes of a newer one.

## Troubleshooting

| Message | Meaning |
|---|---|
| `LaunchAgent … cannot start: port … belongs to another process` | Two proxies compete for the port. Run `./uninstall.sh`, or remove the agent you do not want. |
| `Another LaunchAgent already runs a Headroom proxy` | Your own agent exists but is not answering. Restart it with the printed command. |
| `This Headroom CLI cannot serve MCP` | Headroom was installed without the `mcp` extra. Run the printed command. |
| `The proxy did not become healthy` | See `~/Library/Logs/headroom-proxy.err.log`. |

## Tests

```zsh
python3 tests/run_tests.py               # throwaway HOME folders, fake launchctl and headroom
tests/integration.sh ~/.local/bin/headroom   # real launchd and real headroom, separate label and port
```

### Results for v1.0.0 (23 December 2026)

[Clean-Mac run](https://github.com/serhatsacan7/antigravity-headroom-installer/actions/runs/51188061805) on fresh GitHub-hosted machines without uv, Headroom or `~/.gemini`:

| Scenario | macOS 15.8 Intel | macOS 15.8 Apple silicon | macOS 26.7 Apple silicon |
|---|---|---|---|
| Test suite (51 tests) | Pass | Pass | Pass |
| `--dry-run` creates no files | Pass | Pass | Pass |
| Stops with instructions when uv is missing | Pass | Pass | Pass |
| Clean install: uv, real Headroom 0.46.0, real launchd, `doctor.sh` | Pass | Pass | Pass |
| Second install leaves the configs identical | Pass | Pass | Pass |
| Second macOS account, sharing the running proxy | Pass | Pass | Pass |
| Uninstall removes configs, agent and proxy | Pass | Pass | Pass |
| Account without a desktop session: clear error, rolled back | Pass | Pass | Pass |

On macOS 27.2 (Apple silicon, a Mac already in use): the test suite passed with 50 tests and 1 skipped (uv was installed), and `tests/integration.sh` passed.

v1.0.1 adds the license and changes the version number; the installer logic is the same as in v1.0.0. The test suite and `tests/integration.sh` were run again for it on macOS 27.2 only.

### Not tested

- The Antigravity app itself loading the MCP server. `doctor.sh` talks to the server directly, over the same stdio protocol.
- A second account with its own desktop session, and two accounts that each want their own proxy. They need different values of `HEADROOM_PROXY_PORT`.
- The LaunchAgent after a logout or restart.
- macOS 14 and older, and a Mac without the Command Line Tools.
- Headroom versions other than those listed above.

## License

[MIT](LICENSE)
