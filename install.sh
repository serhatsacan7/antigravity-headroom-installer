#!/usr/bin/env zsh
emulate -L zsh
setopt err_exit pipe_fail nounset

# antigravity-headroom-installer: install.sh
# Idempotent, portable macOS + zsh installer for Antigravity + Headroom Proxy & MCP.

SCRIPT_DIR="${0:A:h}"
TEMPLATE_GEMINI="$SCRIPT_DIR/templates/GEMINI.md"

PROXY_HOST="${HEADROOM_PROXY_HOST:-127.0.0.1}"
PROXY_PORT="${HEADROOM_PROXY_PORT:-8787}"
PROXY_URL="http://${PROXY_HOST}:${PROXY_PORT}"

GEMINI_DIR="${HOME}/.gemini"
GEMINI_MD="${GEMINI_DIR}/GEMINI.md"
GEMINI_CFG_DIR="${GEMINI_DIR}/config"
MCP_CONFIG="${GEMINI_CFG_DIR}/mcp_config.json"

PLIST_LABEL="com.antigravity.headroom-proxy"
PLIST_PATH="${HOME}/Library/LaunchAgents/${PLIST_LABEL}.plist"
LOG_DIR="${HOME}/Library/Logs"

AUTO_YES=0
DRY_RUN=0
SKIP_DOCTOR=0

usage() {
  cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Options:
  -y, --yes          Approve all confirmation prompts automatically
  --dry-run          Show planned actions without modifying any files
  --skip-doctor      Skip final doctor.sh verification
  -h, --help         Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -y|--yes) AUTO_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --skip-doctor) SKIP_DOCTOR=1 ;;
    -h|--help) usage; exit 0 ;;
    *) print -u2 "Unknown option: $1"; usage; exit 2 ;;
  esac
  shift
done

info()  { print "[INFO]  $*"; }
warn()  { print -u2 "[WARN]  $*"; }
error() { print -u2 "[ERROR] $*"; }

confirm() {
  local prompt="$1"
  if (( DRY_RUN )); then
    info "[DRY-RUN] Would ask confirmation: $prompt"
    return 0
  fi
  if (( AUTO_YES )); then
    info "Auto-approved: $prompt"
    return 0
  fi
  local reply=""
  read -r "reply?${prompt} [y/N]: "
  [[ "$reply" == [yY] || "$reply" == [yY][eE][sS] ]]
}

backup_file() {
  local target="$1"
  if [[ -f "$target" ]]; then
    local ts
    ts="$(date +%Y%m%d_%H%M%S)"
    local bak="${target}.bak.${ts}"
    if (( DRY_RUN )); then
      info "[DRY-RUN] Would backup $target -> $bak"
    else
      cp -p "$target" "$bak"
      info "Backup created: $bak"
    fi
  fi
}

# 1. OS & Shell check
if [[ "$(uname -s)" != "Darwin" ]]; then
  error "This installer supports macOS (Darwin) only."
  exit 1
fi

# 2. Detect Homebrew & Python3
BREW_BIN=""
for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [[ -x "$candidate" ]]; then
    BREW_BIN="$candidate"
    break
  fi
done
if [[ -z "$BREW_BIN" ]] && command -v brew >/dev/null 2>&1; then
  BREW_BIN="$(command -v brew)"
fi
if [[ -n "$BREW_BIN" ]]; then
  info "Homebrew detected: $BREW_BIN"
else
  warn "Homebrew not found. Continuing with PATH / uv / python3 detection."
fi

PYTHON_BIN=""
for candidate in /opt/homebrew/bin/python3 /usr/local/bin/python3 /usr/bin/python3; do
  if [[ -x "$candidate" ]]; then
    PYTHON_BIN="$candidate"
    break
  fi
done
if [[ -z "$PYTHON_BIN" ]] && command -v python3 >/dev/null 2>&1; then
  PYTHON_BIN="$(command -v python3)"
fi
if [[ -z "$PYTHON_BIN" ]]; then
  error "python3 is required for safe JSON and MCP verification."
  exit 1
fi

# 3. Detect existing Headroom CLI installations (handle multiple versions safely)
typeset -a FOUND_HEADROOM
FOUND_HEADROOM=()
for candidate in \
  "${HOME}/.local/bin/headroom" \
  "/opt/homebrew/bin/headroom" \
  "/usr/local/bin/headroom"
do
  if [[ -x "$candidate" ]]; then
    FOUND_HEADROOM+=("$candidate")
  fi
done
if command -v headroom >/dev/null 2>&1; then
  local cmd_hr
  cmd_hr="$(command -v headroom)"
  if (( ${FOUND_HEADROOM[(Ie)$cmd_hr]} == 0 )); then
    FOUND_HEADROOM+=("$cmd_hr")
  fi
fi

HEADROOM_BIN=""
HEADROOM_VER=""
if (( ${#FOUND_HEADROOM[@]} > 1 )); then
  warn "Multiple headroom binaries found:"
  for bin in "${FOUND_HEADROOM[@]}"; do
    local ver
    ver="$("$bin" --version 2>/dev/null | awk '{print $NF}' || echo unknown)"
    warn "  - $bin (version: $ver)"
  done
fi

if (( ${#FOUND_HEADROOM[@]} >= 1 )); then
  # Pick the highest semver binary if multiple exist
  HEADROOM_BIN="$("$PYTHON_BIN" - "${FOUND_HEADROOM[@]}" <<'PY'
import subprocess, sys, re
best_bin = sys.argv[1]
best_ver = (-1,)
for b in sys.argv[1:]:
    try:
        out = subprocess.check_output([b, "--version"], text=True, stderr=subprocess.STDOUT).strip()
        m = re.search(r"(\d+)\.(\d+)\.(\d+)", out)
        ver = tuple(int(x) for x in m.groups()) if m else (0, 0, 0)
    except Exception:
        ver = (0, 0, 0)
    if ver > best_ver:
        best_ver = ver
        best_bin = b
print(best_bin)
PY
)"
  HEADROOM_VER="$("$HEADROOM_BIN" --version 2>/dev/null | awk '{print $NF}' || echo unknown)"
  info "Selected Headroom CLI: $HEADROOM_BIN (version: $HEADROOM_VER)"
else
  warn "Headroom CLI not found on this machine."
  if confirm "Install headroom-ai CLI now (via uv or brew)?"; then
    if (( DRY_RUN )); then
      info "[DRY-RUN] Would install headroom-ai CLI"
      HEADROOM_BIN="${HOME}/.local/bin/headroom"
    elif command -v uv >/dev/null 2>&1; then
      uv tool install headroom-ai
      HEADROOM_BIN="${HOME}/.local/bin/headroom"
    elif [[ -n "$BREW_BIN" ]]; then
      "$BREW_BIN" install headroom-ai || {
        error "Homebrew install failed. Install uv (https://docs.astral.sh/uv/) and run: uv tool install headroom-ai"
        exit 1
      }
      HEADROOM_BIN="$(command -v headroom)"
    else
      error "Neither uv nor Homebrew is available to install headroom-ai."
      exit 1
    fi
    HEADROOM_VER="$("$HEADROOM_BIN" --version 2>/dev/null | awk '{print $NF}' || echo unknown)"
    info "Installed Headroom CLI: $HEADROOM_BIN (version: $HEADROOM_VER)"
  else
    error "Headroom CLI is required. Aborting."
    exit 1
  fi
fi

# 4. Headroom Proxy health check & reliable startup
check_proxy_health() {
  curl -sf --max-time 2 "${PROXY_URL}/health" 2>/dev/null || true
}

HEALTH_JSON="$(check_proxy_health)"
if [[ -n "$HEALTH_JSON" ]]; then
  PROXY_VER="$("$PYTHON_BIN" -c 'import json,sys; print(json.loads(sys.argv[1]).get("version","unknown"))' "$HEALTH_JSON" 2>/dev/null || echo unknown)"
  info "Headroom Proxy is already healthy at ${PROXY_URL} (version: ${PROXY_VER})."
  if [[ "$HEADROOM_VER" != "unknown" && "$PROXY_VER" != "unknown" && "$HEADROOM_VER" != "$PROXY_VER" ]]; then
    warn "Version difference detected: CLI/MCP=${HEADROOM_VER}, running Proxy=${PROXY_VER}."
    warn "Keep your LaunchAgent/proxy binary aligned if you want matching versions."
  fi
else
  warn "Headroom Proxy is not responding at ${PROXY_URL}."
  if confirm "Create and start LaunchAgent (${PLIST_LABEL}) for Headroom Proxy on port ${PROXY_PORT}?"; then
    if (( DRY_RUN )); then
      info "[DRY-RUN] Would create $PLIST_PATH and load via launchctl"
    else
      mkdir -p "${HOME}/Library/LaunchAgents" "$LOG_DIR"
      backup_file "$PLIST_PATH"
      cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${PLIST_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${HEADROOM_BIN}</string>
    <string>proxy</string>
    <string>--port</string>
    <string>${PROXY_PORT}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ThrottleInterval</key>
  <integer>10</integer>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>${HOME}/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>StandardOutPath</key>
  <string>${LOG_DIR}/headroom-proxy.log</string>
  <key>StandardErrorPath</key>
  <string>${LOG_DIR}/headroom-proxy.err.log</string>
</dict>
</plist>
EOF
      launchctl bootout "gui/$(id -u)/${PLIST_LABEL}" 2>/dev/null || true
      launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"
      info "Waiting for Headroom Proxy health check..."
      local ok=0
      for _ in {1..15}; do
        HEALTH_JSON="$(check_proxy_health)"
        if [[ -n "$HEALTH_JSON" ]]; then
          ok=1
          break
        fi
        sleep 1
      done
      if (( ! ok )); then
        error "Headroom Proxy failed to become healthy at ${PROXY_URL}/health. Check ${LOG_DIR}/headroom-proxy.err.log"
        exit 1
      fi
      info "Headroom Proxy is healthy at ${PROXY_URL}."
    fi
  else
    warn "Skipped Proxy startup. Ensure Headroom Proxy is running at ${PROXY_URL} before using MCP."
  fi
fi

# 5. Safely configure Antigravity mcp_config.json (idempotent, preserves existing servers)
mkdir -p "$GEMINI_CFG_DIR"
MCP_NEEDS_UPDATE="$("$PYTHON_BIN" - "$MCP_CONFIG" "$HEADROOM_BIN" "$PROXY_URL" <<'PY'
import json, os, sys
cfg_path, hr_bin, proxy_url = sys.argv[1:4]
desired = {"command": hr_bin, "args": ["mcp", "serve", "--proxy-url", proxy_url]}
if not os.path.exists(cfg_path):
    print("yes")
    sys.exit(0)
with open(cfg_path, "r", encoding="utf-8") as f:
    data = json.load(f)
current = data.get("mcpServers", {}).get("headroom")
print("no" if current == desired else "yes")
PY
)"

if [[ "$MCP_NEEDS_UPDATE" == "no" ]]; then
  info "Antigravity mcp_config.json already has identical headroom MCP entry (idempotent skip)."
else
  if confirm "Update ${MCP_CONFIG} to register Headroom MCP (preserving all existing MCP servers)?"; then
    backup_file "$MCP_CONFIG"
    if (( DRY_RUN )); then
      info "[DRY-RUN] Would upsert mcpServers.headroom in $MCP_CONFIG"
    else
      "$PYTHON_BIN" - "$MCP_CONFIG" "$HEADROOM_BIN" "$PROXY_URL" <<'PY'
import json, os, sys
cfg_path, hr_bin, proxy_url = sys.argv[1:4]
data = {}
if os.path.exists(cfg_path):
    with open(cfg_path, "r", encoding="utf-8") as f:
        content = f.read().strip()
        if content:
            data = json.loads(content)
if not isinstance(data.get("mcpServers"), dict):
    data["mcpServers"] = {}
data["mcpServers"]["headroom"] = {
    "command": hr_bin,
    "args": ["mcp", "serve", "--proxy-url", proxy_url],
}
with open(cfg_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
      info "Updated $MCP_CONFIG (existing mcpServers preserved)."
    fi
  else
    warn "Skipped mcp_config.json update."
  fi
fi

# 6. Safely append Headroom instructions to ~/.gemini/GEMINI.md (idempotent, preserves existing content)
if [[ ! -f "$TEMPLATE_GEMINI" ]]; then
  error "Template not found: $TEMPLATE_GEMINI"
  exit 1
fi

GEMINI_STATUS="$("$PYTHON_BIN" - "$GEMINI_MD" "$TEMPLATE_GEMINI" <<'PY'
import os, sys
gemini_md, tmpl = sys.argv[1:3]
with open(tmpl, "rb") as f:
    tmpl_bytes = f.read()
if not os.path.exists(gemini_md):
    print("create")
    sys.exit(0)
with open(gemini_md, "rb") as f:
    cur_bytes = f.read()
if b"## Headroom MCP Kullan\xc4\xb1m Kural\xc4\xb1" in cur_bytes:
    print("present")
elif len(cur_bytes) + len(tmpl_bytes) + 2 > 24000:
    print("over_limit")
else:
    print("append")
PY
)"

case "$GEMINI_STATUS" in
  present)
    info "${GEMINI_MD} already contains '## Headroom MCP Kullanım Kuralı' (idempotent skip)."
    ;;
  over_limit)
    warn "${GEMINI_MD} would exceed the 24,000-byte Antigravity per-file rule limit if appended."
    warn "Consider placing rules in ${GEMINI_CFG_DIR}/rules/headroom.md instead."
    ;;
  create|append)
    if confirm "Append Headroom global instructions to ${GEMINI_MD} (preserving all existing content)?"; then
      backup_file "$GEMINI_MD"
      if (( DRY_RUN )); then
        info "[DRY-RUN] Would ${GEMINI_STATUS} Headroom rules in $GEMINI_MD"
      else
        mkdir -p "$GEMINI_DIR"
        "$PYTHON_BIN" - "$GEMINI_MD" "$TEMPLATE_GEMINI" <<'PY'
import os, sys
gemini_md, tmpl = sys.argv[1:3]
with open(tmpl, "r", encoding="utf-8") as f:
    tmpl_text = f.read().rstrip() + "\n"
existing = ""
if os.path.exists(gemini_md):
    with open(gemini_md, "r", encoding="utf-8") as f:
        existing = f.read()
with open(gemini_md, "w", encoding="utf-8") as f:
    if existing:
        f.write(existing.rstrip("\n") + "\n\n" + tmpl_text)
    else:
        f.write(tmpl_text)
PY
        info "Updated $GEMINI_MD (existing instructions preserved)."
      fi
    else
      warn "Skipped GEMINI.md update."
    fi
    ;;
esac

# 7. Run doctor.sh verification
if (( ! DRY_RUN && ! SKIP_DOCTOR )); then
  info "Running post-install verification (doctor.sh)..."
  HEADROOM_BIN="$HEADROOM_BIN" HEADROOM_PROXY_URL="$PROXY_URL" "$SCRIPT_DIR/doctor.sh"
fi

info "Installation complete."
