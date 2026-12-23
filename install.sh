#!/usr/bin/env zsh
emulate -L zsh
setopt err_exit pipe_fail nounset

# antigravity-headroom-installer: install.sh
# Idempotent macOS installer for Antigravity + Headroom Proxy & MCP. Rolls back on failure.

SCRIPT_DIR="${0:A:h}"
source "$SCRIPT_DIR/lib/common.zsh"
LOG_DIR="${HOME}/Library/Logs"
START_TIMEOUT="${HEADROOM_START_TIMEOUT:-120}"

AUTO_YES=0
DRY_RUN=0
SKIP_DOCTOR=0
REPLACE_EXISTING=0
RULES_LANG=en
LANG_EXPLICIT=0

usage() {
  cat <<'USAGE'
Usage: ./install.sh [OPTIONS]

Options:
  -y, --yes            Approve all confirmation prompts automatically
  --dry-run            Show planned actions; changes nothing
  --language en|tr     Language of the rules added to GEMINI.md (default: en).
                       Also switches rules this installer added earlier
  --replace-existing   Replace a 'headroom' MCP entry this installer did not create
                       (uninstall.sh restores the old one)
  --skip-doctor        Skip the final doctor.sh verification
  --version            Show the installer version
  -h, --help           Show this help message

Environment:
  HEADROOM_BIN           Use this headroom executable instead of searching for one
  HEADROOM_PROXY_PORT    Proxy port (default 8787)
  HEADROOM_PROXY_HOST    Proxy host (default 127.0.0.1)
  HEADROOM_START_TIMEOUT Seconds to wait for a new proxy (default 120)
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -y|--yes) AUTO_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --replace-existing) REPLACE_EXISTING=1 ;;
    --skip-doctor) SKIP_DOCTOR=1 ;;
    --language) RULES_LANG="${2:-}"; LANG_EXPLICIT=1; (( $# > 1 )) && shift ;;
    --language=*) RULES_LANG="${1#*=}"; LANG_EXPLICIT=1 ;;
    --version) print "$VERSION"; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) print -u2 "Unknown option: $1"; usage >&2; exit 2 ;;
  esac
  shift
done

case "$RULES_LANG" in
  en) TEMPLATE_GEMINI="$SCRIPT_DIR/templates/GEMINI.md"; LANG_NAME=English ;;
  tr) TEMPLATE_GEMINI="$SCRIPT_DIR/templates/GEMINI.tr.md"; LANG_NAME=Turkish ;;
  *) print -r -u2 -- "--language must be 'en' or 'tr', got '$RULES_LANG'"; exit 2 ;;
esac

TAG=""
(( DRY_RUN )) && TAG="[DRY-RUN] "
info()  { print -r -- "[INFO]  ${TAG}$*"; }
warn()  { print -r -u2 -- "[WARN]  ${TAG}$*"; }
error() { print -r -u2 -- "[ERROR] ${TAG}$*"; }

confirm() {
  if (( DRY_RUN )); then info "Would ask: $1"; return 0; fi
  if (( AUTO_YES )); then info "Auto-approved: $1"; return 0; fi
  local reply=""
  read -r "reply?$1 [y/N]: " || true
  [[ "$reply" == [yY] || "$reply" == [yY][eE][sS] ]]
}

# --- Rollback -------------------------------------------------------------
typeset -a UNDO_FILES CREATED_DIRS SKIPPED
typeset -A UNDO_BACKUP
UNDO_FILES=(); CREATED_DIRS=(); SKIPPED=(); UNDO_BACKUP=()
AGENT_TOUCHED=0
AGENT_WAS_LOADED=0
CLI_INSTALLED=0
FINISHED=0
RUN_ID="$(date +%Y%m%d_%H%M%S)_$$"

make_dir() {
  local d="$1"
  local -a missing
  missing=()
  while [[ ! -d "$d" ]]; do missing=("$d" "${missing[@]}"); d="${d:h}"; done
  mkdir -p "$1"
  CREATED_DIRS+=("${missing[@]}")
}

# Remember how to undo a change to $1. Sets BACKUP to the copy, or "" for a new file.
protect() {
  BACKUP=""
  if [[ -e "$1" ]]; then
    BACKUP="${BACKUP_DIR}/${1:t}.${RUN_ID}"
    cp -p "$1" "$BACKUP"
    [[ "$1" == "$STATE_FILE" ]] || info "Backup created: $BACKUP"
  fi
  UNDO_FILES+=("$1")
  UNDO_BACKUP[$1]="$BACKUP"
}

on_exit() {
  local code=$?
  trap - EXIT INT TERM HUP
  (( FINISHED || DRY_RUN )) && exit $code
  setopt no_err_exit
  if (( ${#UNDO_FILES} || AGENT_TOUCHED || ${#CREATED_DIRS} )); then
    error "Installation failed. Rolling back..."
    local f b failed=0
    if (( AGENT_TOUCHED )); then
      stop_agent || { failed=1; error "Could not stop ${PLIST_LABEL}."; }
    fi
    for f in "${(@Oa)UNDO_FILES}"; do
      b="${UNDO_BACKUP[$f]}"
      if [[ -n "$b" ]]; then
        cat "$b" > "$f" || { failed=1; error "Could not restore $f. Your copy: $b"; }
      else
        rm -f "$f" || { failed=1; error "Could not remove $f"; }
      fi
    done
    if (( AGENT_WAS_LOADED )); then
      launchctl bootstrap "$LAUNCHD_DOMAIN" "$PLIST_PATH" || { failed=1; error "Could not reload $PLIST_PATH"; }
    fi
    (( failed )) || for b in "${(@v)UNDO_BACKUP}"; do [[ -n "$b" ]] && rm -f "$b"; done
    for f in "${(@Oa)CREATED_DIRS}"; do rmdir "$f" 2>/dev/null; done
    if (( failed )); then
      error "Rollback incomplete. See the messages above."
    else
      error "Rollback complete. Your previous configuration is back in place."
    fi
  else
    error "Installation stopped. No configuration was changed."
  fi
  (( CLI_INSTALLED )) && warn "The Headroom CLI that was just installed was kept. Remove it with: uv tool uninstall headroom-ai"
  (( code )) || code=1
  exit $code
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

die() { error "$1"; exit 1; }

# --- 1. Preconditions -----------------------------------------------------
[[ "$(uname -s)" == "Darwin" ]] || die "This installer supports macOS (Darwin) only."
(( EUID != 0 )) || die "Do not run this installer with sudo. It configures the current user only."
[[ "$PROXY_PORT" == <1-65535> ]] || die "HEADROOM_PROXY_PORT must be a port number, got '$PROXY_PORT'."
[[ "$START_TIMEOUT" == <1-3600> ]] || die "HEADROOM_START_TIMEOUT must be 1-3600 seconds, got '$START_TIMEOUT'."
[[ -f "$TEMPLATE_GEMINI" ]] || die "Template not found: $TEMPLATE_GEMINI"
find_python || die "Python 3.8+ is required. Install the Command Line Tools with: xcode-select --install"

# Read existing files first, so a broken one stops us before anything is changed.
config mcp-plan "$MCP_CONFIG" - - >/dev/null || exit 1
GEMINI_STATUS="$(config gemini-plan "$GEMINI_MD" "$TEMPLATE_GEMINI" "$RULES_LANG" "$LANG_EXPLICIT")" || exit 1

# --- 2. Proxy state -------------------------------------------------------
# healthy | unhealthy (something answers or hangs) | absent (connection refused)
probe_proxy() {
  local max_time="$1" raw rc=0 check
  PROXY_VER="unknown"
  PROXY_DETAIL=""
  raw="$(curl -s --max-time "$max_time" -w '\n%{http_code}' "${PROXY_URL}/health" 2>/dev/null)" || rc=$?
  if (( rc == 7 )); then PROXY_STATE=absent; return 0; fi
  PROXY_STATE=unhealthy
  if (( rc )); then PROXY_DETAIL="no valid answer within ${max_time}s (curl exit ${rc})"; return 0; fi
  if [[ "${raw##*$'\n'}" != 2?? ]]; then PROXY_DETAIL="HTTP ${raw##*$'\n'}"; return 0; fi
  check="$(config health "${raw%$'\n'*}")"
  PROXY_DETAIL="${check##*$'\n'}"
  PROXY_VER="${${check#*$'\n'}%%$'\n'*}"
  [[ "$check" == ok$'\n'* ]] && PROXY_STATE=healthy
  return 0
}

probe_proxy 5
if [[ "$PROXY_STATE" == unhealthy ]]; then
  info "Port ${PROXY_PORT} is in use but not healthy yet (${PROXY_DETAIL}). Retrying..."
  for _ in 1 2 3; do
    sleep 2
    probe_proxy 10
    [[ "$PROXY_STATE" == unhealthy ]] || break
  done
fi
if [[ "$PROXY_STATE" == unhealthy ]]; then
  die "Something is already using ${PROXY_URL} but is not a healthy Headroom proxy: ${PROXY_DETAIL}. Fix or stop it, or choose another HEADROOM_PROXY_PORT."
fi
if [[ "$PROXY_STATE" == absent ]]; then
  [[ "$PROXY_HOST" == (127.0.0.1|localhost) && -z "${HEADROOM_PROXY_URL:-}" ]] ||
    die "No proxy at ${PROXY_URL}. This installer only starts proxies on 127.0.0.1."
  OTHERS="$(config other-agents "$AGENTS_DIR" "$PLIST_LABEL" "$PROXY_PORT")"
  [[ -z "$OTHERS" ]] ||
    die "Another LaunchAgent already runs a Headroom proxy on port ${PROXY_PORT} but it is not answering: ${OTHERS//$'\n'/, }. Restart it (launchctl kickstart -k ${LAUNCHD_DOMAIN}/${OTHERS%%$'\n'*}) and run this again. A second agent would fight over the port."
fi

# --- 3. Headroom CLI ------------------------------------------------------
if [[ -n "${HEADROOM_BIN:-}" ]]; then
  [[ -x "$HEADROOM_BIN" ]] || die "HEADROOM_BIN is not executable: $HEADROOM_BIN"
  HEADROOM_BIN="${HEADROOM_BIN:a}"
else
  typeset -aU FOUND
  FOUND=()
  for c in "${(@s.:.)${AHI_SEARCH_DIRS:-${HOME}/.local/bin:/opt/homebrew/bin:/usr/local/bin}}"; do
    [[ -x "$c/headroom" ]] && FOUND+=("$c/headroom")
  done
  c="$(whence -p headroom || true)"
  [[ -n "$c" && -z "${AHI_SEARCH_DIRS:-}" ]] && FOUND+=("$c")
  HEADROOM_BIN=""
  BEST=""
  for c in "${FOUND[@]}"; do
    v="$(headroom_version "$c")"
    (( ${#FOUND} > 1 )) && info "Found headroom: $c (version: $v)"
    [[ "$v" == <->.<->.<-> ]] || v="0.0.0"
    if [[ -z "$BEST" || "$(print -rl -- "$v" "$BEST" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" != "$BEST" ]]; then
      BEST="$v"
      HEADROOM_BIN="$c"
    fi
  done
fi

if [[ -z "$HEADROOM_BIN" ]]; then
  warn "Headroom CLI not found."
  UV_BIN="$(whence -p uv || true)"
  for c in "${HOME}/.local/bin/uv" /opt/homebrew/bin/uv /usr/local/bin/uv; do
    [[ -z "$UV_BIN" && -x "$c" ]] && UV_BIN="$c"
  done
  [[ -n "$UV_BIN" ]] ||
    die "uv is needed to install the Headroom CLI. Install uv (https://docs.astral.sh/uv/getting-started/installation/) and run this again."
  confirm "Install ${HEADROOM_PACKAGE} with uv (about 700 MB)?" || die "The Headroom CLI is required."
  if (( DRY_RUN )); then
    info "Would run: uv tool install --python 3.13 '${HEADROOM_PACKAGE}'"
    HEADROOM_BIN="${HOME}/.local/bin/headroom"
    HEADROOM_VER="not installed"
  else
    "$UV_BIN" tool install --python 3.13 "$HEADROOM_PACKAGE" || die "uv could not install ${HEADROOM_PACKAGE}. See its output above."
    CLI_INSTALLED=1
    HEADROOM_BIN="$("$UV_BIN" tool dir --bin)/headroom"
    [[ -x "$HEADROOM_BIN" ]] || die "uv finished but $HEADROOM_BIN does not exist."
    HEADROOM_VER="$(headroom_version "$HEADROOM_BIN")"
  fi
else
  HEADROOM_VER="$(headroom_version "$HEADROOM_BIN")"
fi
info "Headroom CLI: $HEADROOM_BIN (version: $HEADROOM_VER)"

if (( ! DRY_RUN )); then
  config check-mcp "$HEADROOM_BIN" ||
    die "This Headroom CLI cannot serve MCP. If it was installed with uv, run: uv tool install --force --python 3.13 '${HEADROOM_PACKAGE}'"
  make_dir "$BACKUP_DIR"
  chmod 700 "$STATE_DIR" "$BACKUP_DIR"
  protect "$STATE_FILE"
fi

# --- 4. Proxy -------------------------------------------------------------
if [[ "$PROXY_STATE" == healthy ]]; then
  info "Using the Headroom proxy already running at ${PROXY_URL} (version: ${PROXY_VER}). It is not modified."
  if [[ "$HEADROOM_VER" != "$PROXY_VER" && "$PROXY_VER" != unknown && "$HEADROOM_VER" == <->.* ]]; then
    if is_tested_pair "$HEADROOM_VER" "$PROXY_VER"; then
      warn "Versions differ: CLI/MCP=${HEADROOM_VER}, proxy=${PROXY_VER}. This pair passed our compatibility test."
    else
      warn "Versions differ: CLI/MCP=${HEADROOM_VER}, proxy=${PROXY_VER}. This pair is untested."
    fi
  fi
elif confirm "Create and start LaunchAgent ${PLIST_LABEL} (Headroom proxy on port ${PROXY_PORT})?"; then
  if (( DRY_RUN )); then
    info "Would create $PLIST_PATH and start it with launchctl"
  else
    make_dir "$AGENTS_DIR"
    make_dir "$LOG_DIR"
    protect "$PLIST_PATH"
    if agent_loaded; then
      AGENT_WAS_LOADED=1
      AGENT_TOUCHED=1
      stop_agent || die "Could not stop the existing ${PLIST_LABEL} agent."
    fi
    config plist-write "$PLIST_PATH" "$PLIST_LABEL" "$HEADROOM_BIN" "$PROXY_PORT" "$LOG_DIR"
    AGENT_TOUCHED=1
    launchctl bootstrap "$LAUNCHD_DOMAIN" "$PLIST_PATH" ||
      die "launchctl could not start ${PLIST_LABEL}. A logged-in desktop session is required (not plain SSH)."
    info "Waiting up to ${START_TIMEOUT}s for the proxy (the first start can take about 20s)..."
    DEADLINE=$(( SECONDS + START_TIMEOUT ))
    while probe_proxy 5; [[ "$PROXY_STATE" != healthy ]]; do
      (( SECONDS < DEADLINE )) || {
        tail -5 "${LOG_DIR}/headroom-proxy.err.log" >&2 2>/dev/null || true
        die "The proxy did not become healthy within ${START_TIMEOUT}s. Log: ${LOG_DIR}/headroom-proxy.err.log"
      }
      sleep 1
    done
    info "Headroom proxy is healthy at ${PROXY_URL} (version: ${PROXY_VER})."
  fi
else
  SKIPPED+=("proxy")
  warn "Skipped the proxy. MCP needs a Headroom proxy at ${PROXY_URL}."
fi

# --- 5. Antigravity MCP config --------------------------------------------
MCP_PLAN="$(config mcp-plan "$MCP_CONFIG" "$HEADROOM_BIN" "$PROXY_URL")" || exit 1
if [[ "$MCP_PLAN" == same ]]; then
  info "$MCP_CONFIG already has this headroom entry. Nothing to do."
elif [[ "$MCP_PLAN" == foreign ]] && (( ! REPLACE_EXISTING )); then
  warn "$MCP_CONFIG already has a different 'headroom' entry. Keeping yours. Use --replace-existing to replace it."
elif confirm "Register the Headroom MCP server in ${MCP_CONFIG} (other servers are kept)?"; then
  if (( DRY_RUN )); then
    info "Would set mcpServers.headroom in $MCP_CONFIG"
  else
    make_dir "$GEMINI_CFG_DIR"
    protect "$MCP_CONFIG"
    config mcp-apply "$MCP_CONFIG" "$HEADROOM_BIN" "$PROXY_URL" "$BACKUP" || exit 1
    info "Updated $MCP_CONFIG"
  fi
else
  SKIPPED+=("MCP config")
fi

# --- 6. Global instructions -----------------------------------------------
case "$GEMINI_STATUS" in
  present) info "$GEMINI_MD already has the $LANG_NAME Headroom rules. Nothing to do." ;;
  keep:*) info "$GEMINI_MD already has ${GEMINI_STATUS#*:} Headroom rules. Keeping them. Use --language $RULES_LANG to switch to $LANG_NAME." ;;
  locked:*)
    SKIPPED+=("switch to $LANG_NAME rules")
    warn "The ${GEMINI_STATUS#*:} Headroom rules in $GEMINI_MD were edited or not added by this installer. Keeping them. Remove that section by hand, then run this again." ;;
  over_limit)
    SKIPPED+=("GEMINI.md rules")
    warn "$GEMINI_MD would exceed Antigravity's 24,000-byte limit. Shorten it and run this again." ;;
  *)
    if [[ "$GEMINI_STATUS" == switch:* ]]; then
      ACTION="replace the ${GEMINI_STATUS#*:} Headroom rules with the $LANG_NAME ones in"
    else
      ACTION="append the $LANG_NAME Headroom rules to"
    fi
    if confirm "${(U)ACTION[1]}${ACTION[2,-1]} ${GEMINI_MD} (your own content is kept)?"; then
      if (( DRY_RUN )); then
        info "Would $ACTION $GEMINI_MD"
      else
        make_dir "$GEMINI_DIR"
        protect "$GEMINI_MD"
        config gemini-apply "$GEMINI_MD" "$TEMPLATE_GEMINI" "$RULES_LANG" || exit 1
        info "Updated $GEMINI_MD"
      fi
    else
      SKIPPED+=("GEMINI.md rules")
    fi ;;
esac

if (( DRY_RUN )); then
  info "Dry run finished. Nothing was installed or changed."
  exit 0
fi

finish() {
  FINISHED=1
  local b="${UNDO_BACKUP[$STATE_FILE]:-}"
  [[ -z "$b" ]] || rm -f "$b"
}

# --- 7. Verify ------------------------------------------------------------
if (( ${#SKIPPED} )); then
  finish
  warn "Installation is INCOMPLETE. Skipped: ${(j:, :)SKIPPED}. Run ./install.sh again to finish."
  exit 3
fi
if (( SKIP_DOCTOR )); then
  finish
  info "Installed, but NOT verified (--skip-doctor). Run ./doctor.sh to check."
  exit 0
fi
info "Verifying with doctor.sh..."
( unset HEADROOM_BIN; HEADROOM_PROXY_URL="$PROXY_URL" "$SCRIPT_DIR/doctor.sh" ) || die "Verification failed. See the [FAIL] lines above."
finish
info "Installation complete. Restart Antigravity to load the MCP server."
