# antigravity-headroom-installer

Portable macOS (`zsh`) installer, health checker (`doctor.sh`), and safe uninstaller for **Antigravity + Headroom Proxy & MCP**.

## Package Structure

```text
antigravity-headroom-installer/
├── README.md
├── install.sh
├── doctor.sh
├── uninstall.sh
└── templates/
    └── GEMINI.md
```

## Quick Start

```zsh
chmod +x install.sh doctor.sh uninstall.sh
./install.sh --dry-run   # Preview all actions without changing anything
./install.sh             # Interactive install with confirmation prompts
./doctor.sh              # Verify CLI, Proxy, MCP config, GEMINI.md, and 3-tool SHA-256 round-trip
```

### Non-Interactive Mode

```zsh
./install.sh --yes
./uninstall.sh --yes
```

## What `install.sh` Does

1. Checks macOS (`Darwin`), Homebrew (`/opt/homebrew/bin` or `/usr/local/bin`), and `python3`.
2. Detects existing `headroom` binaries (`~/.local/bin/headroom`, `/opt/homebrew/bin/headroom`, `/usr/local/bin/headroom`). If multiple versions exist, selects the newest semver binary and warns about version skew.
3. Checks `http://127.0.0.1:8787/health` (override with `HEADROOM_PROXY_HOST` / `HEADROOM_PROXY_PORT`). If no proxy is running, asks confirmation to create and load `~/Library/LaunchAgents/com.antigravity.headroom-proxy.plist`.
4. Backs up `~/.gemini/config/mcp_config.json` and idempotently upserts `mcpServers.headroom` while preserving all other MCP servers.
5. Backs up `~/.gemini/GEMINI.md` and idempotently appends `templates/GEMINI.md` (`## Headroom MCP Kullanım Kuralı`) while preserving all existing instructions and checking the 24,000-byte per-file limit.
6. Runs `doctor.sh` to verify all 3 MCP tools (`headroom_compress`, `headroom_retrieve`, `headroom_stats`) and JSON compress/retrieve SHA-256 integrity.

## Notes on Proxy vs MCP Version Differences

If Homebrew and `uv` both installed `headroom` on the target Mac, the running Proxy (`0.30.x`) and the MCP CLI (`0.46.x`) may have different versions. `install.sh` and `doctor.sh` detect and report this skew without breaking existing LaunchAgents.
