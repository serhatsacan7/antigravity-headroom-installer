# Shared by install.sh, doctor.sh and uninstall.sh.

VERSION="1.0.0"
# Combinations covered by a real compress/retrieve round-trip. See README "Version compatibility".
TESTED_CLI_VERSIONS=(0.46.0)
TESTED_PROXY_VERSIONS=(0.30.0 0.46.0)
HEADROOM_PACKAGE="headroom-ai[proxy,mcp]==0.46.0"

PROXY_HOST="${HEADROOM_PROXY_HOST:-127.0.0.1}"
PROXY_PORT="${HEADROOM_PROXY_PORT:-8787}"
PROXY_URL="${HEADROOM_PROXY_URL:-http://${PROXY_HOST}:${PROXY_PORT}}"

GEMINI_DIR="${HOME}/.gemini"
GEMINI_MD="${GEMINI_DIR}/GEMINI.md"
GEMINI_CFG_DIR="${GEMINI_DIR}/config"
MCP_CONFIG="${GEMINI_CFG_DIR}/mcp_config.json"
STATE_DIR="${HOME}/Library/Application Support/antigravity-headroom-installer"
STATE_FILE="${STATE_DIR}/state.json"
BACKUP_DIR="${STATE_DIR}/backups"
AGENTS_DIR="${HOME}/Library/LaunchAgents"
PLIST_LABEL="${AHI_LABEL:-com.antigravity.headroom-proxy}"
PLIST_PATH="${AGENTS_DIR}/${PLIST_LABEL}.plist"
LAUNCHD_DOMAIN="gui/$(id -u)"

# On a Mac without Command Line Tools /usr/bin/python3 is a stub that opens an install dialog.
find_python() {
  PYTHON_BIN=""
  local c
  for c in /opt/homebrew/bin/python3 /usr/local/bin/python3 "$(command -v python3 || true)" /usr/bin/python3; do
    [[ -n "$c" && -x "$c" ]] || continue
    [[ "$c" == /usr/bin/python3 ]] && ! xcode-select -p >/dev/null 2>&1 && continue
    if "$c" -I -c 'import sys; sys.exit(sys.version_info < (3, 8))' >/dev/null 2>&1; then
      PYTHON_BIN="$c"
      return 0
    fi
  done
  return 1
}

config() { "$PYTHON_BIN" -I "$SCRIPT_DIR/lib/config.py" "$STATE_FILE" "$@"; }

headroom_version() {
  local out
  out="$("$1" --version 2>/dev/null)" || { print unknown; return 0; }
  print -r -- "${${out%%$'\n'*}##* }"
}

is_tested_pair() {
  (( ${TESTED_CLI_VERSIONS[(Ie)$1]} && ${TESTED_PROXY_VERSIONS[(Ie)$2]} ))
}

listener_pid() { /usr/sbin/lsof -nP -tiTCP:"$1" -sTCP:LISTEN 2>/dev/null | head -1 || true; }

agent_pid() {
  launchctl print "${LAUNCHD_DOMAIN}/${PLIST_LABEL}" 2>/dev/null | awk '$1=="pid" && $2=="=" {print $3; exit}' || true
}

agent_loaded() { launchctl print "${LAUNCHD_DOMAIN}/${PLIST_LABEL}" >/dev/null 2>&1; }

# launchctl bootout returns before the job has exited, and bootstrap fails until it has. Wait for it.
stop_agent() {
  agent_loaded || return 0
  launchctl bootout "${LAUNCHD_DOMAIN}/${PLIST_LABEL}" || true
  local deadline=$(( SECONDS + 30 ))
  while agent_loaded; do
    (( SECONDS < deadline )) || return 1
    sleep 0.3
  done
}
