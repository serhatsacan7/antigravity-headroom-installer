#!/usr/bin/env zsh
emulate -L zsh
setopt err_exit pipe_fail nounset

# antigravity-headroom-installer: uninstall.sh
# Safe, confirmation-gated uninstaller that preserves user MCP servers and GEMINI.md content.

GEMINI_MD="${HOME}/.gemini/GEMINI.md"
MCP_CONFIG="${HOME}/.gemini/config/mcp_config.json"
PLIST_LABEL="com.antigravity.headroom-proxy"
PLIST_PATH="${HOME}/Library/LaunchAgents/${PLIST_LABEL}.plist"

AUTO_YES=0
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: ./uninstall.sh [OPTIONS]

Options:
  -y, --yes     Approve all confirmation prompts automatically
  --dry-run     Show planned removals without modifying any files
  -h, --help    Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -y|--yes) AUTO_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) print -u2 "Unknown option: $1"; usage; exit 2 ;;
  esac
  shift
done

info() { print "[INFO]  $*"; }
warn() { print -u2 "[WARN]  $*"; }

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

# 1. Remove only mcpServers.headroom from mcp_config.json
if [[ -f "$MCP_CONFIG" && -n "$PYTHON_BIN" ]]; then
  HAS_HR="$("$PYTHON_BIN" -c 'import json,sys; d=json.load(open(sys.argv[1])); print("yes" if "headroom" in d.get("mcpServers",{}) else "no")' "$MCP_CONFIG" 2>/dev/null || echo no)"
  if [[ "$HAS_HR" == "yes" ]]; then
    if confirm "Remove 'headroom' from ${MCP_CONFIG} (preserving other MCP servers)?"; then
      backup_file "$MCP_CONFIG"
      if (( ! DRY_RUN )); then
        "$PYTHON_BIN" - "$MCP_CONFIG" <<'PY'
import json, sys
p = sys.argv[1]
with open(p, "r", encoding="utf-8") as f:
    data = json.load(f)
if isinstance(data.get("mcpServers"), dict):
    data["mcpServers"].pop("headroom", None)
with open(p, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
        info "Removed 'headroom' from $MCP_CONFIG."
      fi
    fi
  else
    info "No 'headroom' entry found in $MCP_CONFIG."
  fi
fi

# 2. Remove only the Headroom section from ~/.gemini/GEMINI.md
if [[ -f "$GEMINI_MD" && -n "$PYTHON_BIN" ]]; then
  HAS_SEC="$("$PYTHON_BIN" -c 'import sys; print("yes" if b"## Headroom MCP Kullan\xc4\xb1m Kural\xc4\xb1" in open(sys.argv[1],"rb").read() else "no")' "$GEMINI_MD")"
  if [[ "$HAS_SEC" == "yes" ]]; then
    if confirm "Remove '## Headroom MCP Kullanım Kuralı' section from ${GEMINI_MD} (preserving all other rules)?"; then
      backup_file "$GEMINI_MD"
      if (( ! DRY_RUN )); then
        "$PYTHON_BIN" - "$GEMINI_MD" <<'PY'
import re, sys
p = sys.argv[1]
with open(p, "r", encoding="utf-8") as f:
    text = f.read()
cleaned = re.sub(
    r"\n*## Headroom MCP Kullanım Kuralı\n(?:(?!\n## ).)*\n?",
    "\n",
    text,
    flags=re.DOTALL,
)
with open(p, "w", encoding="utf-8") as f:
    f.write(cleaned.rstrip() + "\n" if cleaned.strip() else "")
PY
        info "Removed Headroom section from $GEMINI_MD."
      fi
    fi
  else
    info "No Headroom section found in $GEMINI_MD."
  fi
fi

# 3. Stop and remove only the LaunchAgent created by this installer
if [[ -f "$PLIST_PATH" ]]; then
  if confirm "Unload and remove LaunchAgent ${PLIST_PATH}?"; then
    backup_file "$PLIST_PATH"
    if (( ! DRY_RUN )); then
      launchctl bootout "gui/$(id -u)/${PLIST_LABEL}" 2>/dev/null || true
      rm -f "$PLIST_PATH"
      info "Removed LaunchAgent $PLIST_PATH."
    fi
  fi
else
  info "Installer LaunchAgent not present ($PLIST_PATH). External proxies (if any) are left untouched."
fi

info "Uninstall complete. Note: headroom CLI binary itself was not uninstalled."
