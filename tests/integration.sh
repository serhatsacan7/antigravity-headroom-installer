#!/usr/bin/env zsh
# End-to-end test with the REAL launchd and the REAL headroom CLI, in a throwaway HOME.
# Uses its own LaunchAgent label and port, so an existing Headroom setup is not touched.
# Usage: tests/integration.sh [path-to-headroom]
setopt err_exit pipe_fail nounset
REPO="${0:A:h:h}"
REAL="$(whence -p "${1:-headroom}")"; REAL="${REAL:a}"
T="$(mktemp -d)"; T="${T:A}"
export AHI_LABEL="com.antigravity.headroom-proxy.test-$$"
export HEADROOM_PROXY_PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
cleanup() { launchctl bootout "gui/$(id -u)/$AHI_LABEL" 2>/dev/null || true; rm -rf "$T"; }
trap cleanup EXIT
mkdir -p "$T/.local/bin" "$T/.gemini/config"
# launchd gives jobs the real HOME, so pin the throwaway one here.
print -r -- "#!/bin/sh
HOME='$T' HEADROOM_TELEMETRY=off exec '$REAL' \"\$@\"" > "$T/.local/bin/headroom"
chmod +x "$T/.local/bin/headroom"
export HOME="$T" HEADROOM_BIN="$T/.local/bin/headroom"
print -r -- '{"mcpServers": {"other": {"command": "x"}}}' > "$T/.gemini/config/mcp_config.json"
print -r -- '# Mine' > "$T/.gemini/GEMINI.md"
cp -R "$T/.gemini" "$T/before"
cd "$REPO"
print "=== install (English default)"; ./install.sh --yes
grep -qx '## Headroom MCP Usage Rules' "$T/.gemini/GEMINI.md"
print "=== reinstall"; ./install.sh --yes
print "=== uninstall"; ./uninstall.sh --yes
diff -r "$T/before" "$T/.gemini"
if git rev-parse -q --verify v1.0.1 >/dev/null; then
  print "=== upgrade from the real v1.0.1"
  mkdir "$T/old"; git archive v1.0.1 | tar -x -C "$T/old"
  "$T/old/install.sh" --yes
  cp "$T/.gemini/GEMINI.md" "$T/v101.md"
  ./install.sh --yes
  cmp "$T/.gemini/GEMINI.md" "$T/v101.md"
  print "=== switch to English"; ./install.sh --yes --language en
  grep -qx '## Headroom MCP Usage Rules' "$T/.gemini/GEMINI.md"
  if grep -q 'Kullanım Kuralı' "$T/.gemini/GEMINI.md"; then print "[FAIL] Turkish rules left behind"; exit 1; fi
  ./uninstall.sh --yes
  diff -r "$T/before" "$T/.gemini"
else
  print "[SKIP] upgrade: tag v1.0.1 not available"
fi
if launchctl print "gui/$(id -u)/$AHI_LABEL" >/dev/null 2>&1; then print "[FAIL] agent still loaded"; exit 1; fi
[[ -z "$(/usr/sbin/lsof -nP -tiTCP:$HEADROOM_PROXY_PORT -sTCP:LISTEN)" ]]
print "[PASS] integration: install, reinstall, upgrade, language switch, uninstall; configs identical, agent and port gone"
