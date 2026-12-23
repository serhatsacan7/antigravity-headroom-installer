# Headroom for Antigravity

**English** | [Türkçe](README.tr.md)

[![Release](https://img.shields.io/github/v/release/serhatsacan7/headroom-for-antigravity)](https://github.com/serhatsacan7/headroom-for-antigravity/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS](https://img.shields.io/badge/macOS-15%20%7C%2026%20%7C%2027-lightgrey)

**A complete Headroom setup, configuration, verification, and cleanup workflow for Google Antigravity.**

Headroom for Antigravity is a macOS installer that connects Google Antigravity to [Headroom](https://github.com/headroomlabs-ai/headroom), a local context-compression proxy and MCP server. The Antigravity agent gets tools to compress large JSON, logs and command output, and to retrieve the original later.

| Step | What you get |
|---|---|
| **Setup** | Headroom CLI and a local proxy that starts at login; an existing proxy is reused |
| **Configuration** | MCP server entry, plus clear rules for when the agent should and should not compress |
| **Verification** | `doctor.sh` compresses a sample, retrieves it and compares SHA-256 hashes |
| **Cleanup** | Rollback on failure, and an uninstaller that removes only what was added |

**What it does not do:** it does not compress your Antigravity traffic automatically, and it does not route model requests through the proxy. The agent calls the tools on demand. See [When does compression help?](#when-does-compression-help) and [how it works](docs/ARCHITECTURE.md).

This is an independent project. It is not affiliated with Google or Headroom Labs.

## Requirements

- macOS with a logged-in desktop session (a plain SSH session cannot start the LaunchAgent)
- Python 3.8+ (comes with the Command Line Tools: `xcode-select --install`)
- The `headroom` CLI, or [uv](https://docs.astral.sh/uv/getting-started/installation/) so the installer can install it (about 700 MB)

## How to install Headroom in Google Antigravity

```zsh
git clone https://github.com/serhatsacan7/headroom-for-antigravity.git
cd headroom-for-antigravity
./install.sh --dry-run   # shows the plan, changes nothing
./install.sh             # asks before each change
```

Then restart Antigravity. Check the setup at any time with `./doctor.sh`.

Run it as your normal user, without `sudo`. Each macOS account needs its own install.

| Option | Effect |
|---|---|
| `--dry-run` | Show the plan only |
| `-y`, `--yes` | Answer yes to every question |
| `--language en\|tr` | Language of the rules added to `GEMINI.md`. Default: `en` |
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
| `~/.gemini/GEMINI.md` | Appends the agent rules: [English](templates/GEMINI.md) by default, [Turkish](templates/GEMINI.tr.md) with `--language tr`. |
| `~/Library/LaunchAgents/com.antigravity.headroom-proxy.plist` | Created **only if** nothing is listening on the port and no other LaunchAgent runs a Headroom proxy there. |
| `~/Library/Application Support/antigravity-headroom-installer/` | Record of the changes, and backups. |
| Headroom CLI | Installed with uv only if missing: `headroom-ai[proxy,mcp]==0.46.0` |

- **Existing proxy:** used as it is. It is never stopped, upgraded or reconfigured.
- **Existing `headroom` MCP entry:** kept, unless you pass `--replace-existing`.
- **Running it again:** changes nothing if everything is already in place.
- **Failure or Ctrl-C:** files and the LaunchAgent go back to their previous state. A CLI that uv just installed is kept, and the installer says so.

## Upgrade from v1.0.x

```zsh
git pull
./install.sh
```

v1.0.x installed the rules in Turkish. Running the installer again **keeps them**. To switch to English:

```zsh
./install.sh --language en
```

It asks first and replaces only the section it added. If you edited that section, it is left alone and the installer tells you.

## Uninstall

```zsh
./uninstall.sh --dry-run
./uninstall.sh
```

It removes only what the installer recorded. Config files you have not touched since installation are restored byte for byte. Entries you edited, or that the installer did not add, are kept and reported. The Headroom CLI, `~/.headroom` data, logs in `~/Library/Logs/headroom-proxy*.log` and the backups stay.

If you installed a copy from before v1.0.0, there is no record of its changes: the LaunchAgent is still removed, but delete the `headroom` MCP entry and the `## Headroom MCP Kullanım Kuralı` section of `GEMINI.md` by hand.

## Version compatibility

The CLI/MCP server and the proxy can come from different installations, for example uv and an older pip install started by your own LaunchAgent. The installer reports a difference and never changes versions by itself.

Tested by compressing content, then retrieving it **through the proxy** from a client with a separate store, and comparing it with the original:

| CLI/MCP | Proxy | Result |
|---|---|---|
| 0.46.0 | 0.46.0 | Compatible |
| 0.46.0 | 0.30.0 | Compatible |
| other | other | Not tested: `doctor.sh` warns |

This covers the three MCP tools (`headroom_compress`, `headroom_retrieve`, `headroom_stats`). It does not mean that an old proxy has the features or fixes of a newer one.

## Do I need this, or is `headroom mcp install` enough?

Headroom has its own command for the MCP entry: `headroom mcp install --agent antigravity`. If you already run a Headroom proxy and only want the tools registered, use that. This project covers the steps around it.

| | `headroom mcp install --agent antigravity` | This installer |
|---|---|---|
| Registers the MCP server and keeps other servers | Yes | Yes |
| Installs the Headroom CLI if missing | No | Yes, with uv |
| Starts the proxy and keeps it running after login | No (`headroom install apply` is separate) | Yes, with a LaunchAgent, if none is running |
| Tells the agent when to use the tools, and when not to (`GEMINI.md`) | No | Yes, in English or Turkish |
| Tests a compress/retrieve round trip | No | Yes |
| Platforms | Those Headroom supports | macOS only |

Compared with Headroom 0.46.0 on 23 December 2026.

## FAQ

### Does this compress everything Antigravity sends to the model?

No. The Antigravity IDE does not let you route its built-in models through a proxy, so nothing is compressed automatically. The agent calls the Headroom tools on demand, guided by the rules added to `GEMINI.md`.

### When does compression help?

When large, repetitive content is replaced by its compressed version from then on: a handoff, a notes file or later steps of a long task. In our check, a 30-row JSON sample shrinks from 1,359 to 446 tokens (67% fewer, Headroom 0.46.0). Prose and source code usually shrink little or not at all.

It does not help for content you need once. `headroom_compress` takes the full content as an argument, which itself costs tokens, and it cannot remove text that is already in the conversation. The token counts it reports describe that content, not your bill. Filtering or limiting output at the source is often the better first step, and the installed rules say so.

### Is compression lossless?

The compressed text can leave lines and values out, but Headroom keeps the original locally and `headroom_retrieve` returns it by hash. Originals expire, after about an hour by default, so read the source again if retrieval fails.

### Does my data leave my Mac?

The MCP server and the proxy run on your Mac, and the proxy started by this installer listens only on `127.0.0.1`. Whatever the agent puts in its context still goes to the model provider. Headroom's anonymous telemetry beacon is on by default; `headroom telemetry --show` prints exactly what it sends, and `HEADROOM_BEACON=off` disables it.

### Where is Antigravity's MCP configuration file?

At `~/.gemini/config/mcp_config.json`, under `mcpServers`. Older versions used `~/.gemini/antigravity/mcp_config.json`, which this installer does not edit.

### Does it work on Windows or Linux?

No. It relies on macOS LaunchAgents. On other systems, install Headroom and run `headroom mcp install --agent antigravity`.

### Does it work with Claude Code, Cursor or Codex?

This installer configures Antigravity only. Headroom supports other agents directly; see [its documentation](https://docs.headroomlabs.ai/docs).

## Troubleshooting

| Message | Meaning |
|---|---|
| `LaunchAgent … cannot start: port … belongs to another process` | Two proxies compete for the port. Run `./uninstall.sh`, or remove the agent you do not want. |
| `Another LaunchAgent already runs a Headroom proxy` | Your own agent exists but is not answering. Restart it with the printed command. |
| `This Headroom CLI cannot serve MCP` | Headroom was installed without the `mcp` extra. Run the printed command. |
| `GEMINI.md should have the … rules` | The rules section was removed or replaced after installation. Run `./install.sh` again. |
| `The proxy did not become healthy` | See `~/Library/Logs/headroom-proxy.err.log`. |

## Tests

```zsh
python3 tests/run_tests.py               # throwaway HOME folders, fake launchctl and headroom
tests/integration.sh ~/.local/bin/headroom   # real launchd and real headroom, separate label and port
```

### Results for v1.1.0 (23 December 2026)

[Clean-Mac run](https://github.com/serhatsacan7/headroom-for-antigravity/actions/runs/51285370105) of commit `f26c972` on fresh GitHub-hosted machines without uv, Headroom or `~/.gemini`. Only documentation changed after that commit.

| Scenario | macOS 15.8 Intel | macOS 15.8 Apple silicon | macOS 26.7 Apple silicon |
|---|---|---|---|
| Test suite (64 tests: both languages, reinstall, switching, rollback, dry run, uninstall) | Pass | Pass | Pass |
| `--dry-run` creates no files | Pass | Pass | Pass |
| Clean install: uv, real Headroom 0.46.0, real launchd, `doctor.sh` | Pass | Pass | Pass |
| Second install leaves the configs identical | Pass | Pass | Pass |
| Second macOS account, sharing the running proxy | Pass | Pass | Pass |
| Uninstall removes configs, agent and proxy | Pass | Pass | Pass |
| Turkish install and uninstall | Pass | Pass | Pass |
| Upgrade from v1.0.1 keeps the Turkish rules; `--language en` switches them | Pass | Pass | Pass |
| Account without a desktop session: clear error, rolled back | Pass | Pass | Pass |

On macOS 27.2 (Apple silicon, a Mac already in use): 63 tests passed and 1 was skipped (uv was installed), and `tests/integration.sh` passed.

### Verified manually inside Antigravity

The three MCP tools were invoked by hand inside Antigravity with v1.1.0. Tool execution and content retrieval worked, and the retrieved content matched the original. This was one small payload, not an automated test. See [the verification evidence](docs/VERIFICATION_EVIDENCE.md).

### Not tested

- How closely the Antigravity agent follows the rules in `GEMINI.md`. This has not been measured.
- The effect on total Antigravity token consumption. It remains unverified; a controlled A/B benchmark is pending.
- A second account with its own desktop session, and two accounts that each want their own proxy. They need different values of `HEADROOM_PROXY_PORT`.
- The LaunchAgent after a logout or restart.
- macOS 14 and older, and a Mac without the Command Line Tools.
- Headroom versions other than those listed above.

## Contributing

Reports from setups listed under [Not tested](#not-tested) are the most useful contribution right now, including reports that the tools did not help. See [CONTRIBUTING.md](CONTRIBUTING.md), or ask in [Discussions](https://github.com/serhatsacan7/headroom-for-antigravity/discussions).

## About the name

This repository was called `antigravity-headroom-installer` until 23 December 2026. Old links redirect here, and the installer still uses the old name for its data folder.

## License

[MIT](LICENSE)
