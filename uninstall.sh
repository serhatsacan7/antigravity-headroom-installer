#!/usr/bin/env zsh
emulate -L zsh
setopt err_exit pipe_fail nounset

# antigravity-headroom-installer: uninstall.sh
# Removes only what install.sh recorded in its state file, plus its own LaunchAgent.

SCRIPT_DIR="${0:A:h}"
source "$SCRIPT_DIR/lib/common.zsh"

AUTO_YES=0
DRY_RUN=0

usage() {
  cat <<'USAGE'
Usage: ./uninstall.sh [OPTIONS]

Options:
  -y, --yes     Approve all confirmation prompts automatically
  --dry-run     Show planned removals; changes nothing
  -h, --help    Show this help message
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -y|--yes) AUTO_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) print -u2 "Unknown option: $1"; usage >&2; exit 2 ;;
  esac
  shift
done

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

backup() {
  mkdir -p "$BACKUP_DIR"
  chmod 700 "$STATE_DIR" "$BACKUP_DIR"
  local b="${BACKUP_DIR}/${1:t}.before-uninstall.$(date +%Y%m%d_%H%M%S)_$$"
  cp -p "$1" "$b"
  info "Backup created: $b"
}

find_python || { error "Python 3.8+ is required. Nothing was changed."; exit 1; }

KEPT=0
# remove_part NAME FILE COMMAND
remove_part() {
  local what="$1" file="$2" cmd="$3" plan
  plan="$(config "$cmd" "$file" plan)" || { error "$what was not changed."; KEPT=1; return 0; }
  case "$plan" in
    none) info "No Headroom $what in $file." ;;
    foreign) info "Keeping the Headroom $what in $file: this installer has no record of adding it." ;;
    modified) KEPT=1; warn "Keeping the Headroom $what in $file: it was edited after installation. Remove it by hand if you want." ;;
    remove|restore)
      if ! confirm "${(C)plan} the Headroom $what in ${file}?"; then
        KEPT=1
      elif (( DRY_RUN )); then
        info "Would ${plan} the Headroom $what in $file"
      else
        backup "$file"
        config "$cmd" "$file" apply >/dev/null || { error "Could not change $file."; exit 1; }
        info "Done: ${plan} Headroom $what in $file"
      fi ;;
  esac
}

remove_part "MCP entry" "$MCP_CONFIG" mcp-remove
remove_part "section" "$GEMINI_MD" gemini-remove

# The label is unique to this installer, so the file is ours even without a state record.
if [[ -f "$PLIST_PATH" ]]; then
  if ! confirm "Stop and remove LaunchAgent ${PLIST_PATH}?"; then
    KEPT=1
  elif (( DRY_RUN )); then
    info "Would stop ${PLIST_LABEL} and remove $PLIST_PATH"
  else
    backup "$PLIST_PATH"
    if agent_loaded; then
      launchctl bootout "${LAUNCHD_DOMAIN}/${PLIST_LABEL}" || { error "Could not stop ${PLIST_LABEL}. $PLIST_PATH was kept."; exit 1; }
    fi
    rm -f "$PLIST_PATH"
    info "Removed LaunchAgent $PLIST_PATH"
  fi
else
  info "This installer's LaunchAgent is not present. Other Headroom proxies are left alone."
fi

if (( DRY_RUN )); then
  info "Dry run finished. Nothing was removed or changed."
  exit 0
fi
if (( KEPT )); then
  warn "Finished, but some items were kept. See above."
else
  rm -f "$STATE_FILE"
  info "Uninstall complete."
fi
[[ -d "$BACKUP_DIR" ]] && info "Backups are in: $BACKUP_DIR (delete them when you no longer need them)"
info "The headroom CLI and its data (~/.headroom) were not removed. To remove a uv install: uv tool uninstall headroom-ai"
