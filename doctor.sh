#!/usr/bin/env zsh
emulate -L zsh
setopt err_exit pipe_fail nounset

# antigravity-headroom-installer: doctor.sh
# Read-only health & end-to-end MCP verification (3 tools + JSON compress/retrieve SHA-256 check).

SCRIPT_DIR="${0:A:h}"
source "$SCRIPT_DIR/lib/common.zsh"

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

pass() { (( ++PASS_COUNT )); print -r -- "[PASS] $*"; }
warn() { (( ++WARN_COUNT )); print -r -u2 -- "[WARN] $*"; }
fail() { (( ++FAIL_COUNT )); print -r -u2 -- "[FAIL] $*"; }
summary() {
  print -- "---"
  print "Summary: PASS=${PASS_COUNT} WARN=${WARN_COUNT} FAIL=${FAIL_COUNT}"
}

# 1. OS check
if [[ "$(uname -s)" == "Darwin" ]]; then
  pass "macOS detected ($(sw_vers -productVersion 2>/dev/null || echo Darwin))"
else
  fail "Unsupported OS: $(uname -s)"
fi

# 2. Python3 check
if find_python; then
  pass "python3 available: $PYTHON_BIN"
else
  fail "Python 3.8+ not found (remaining checks require it). Install with: xcode-select --install"
  summary
  exit 1
fi

# 3. Check mcp_config.json
MCP_CMD=""
if [[ -f "$MCP_CONFIG" ]]; then
  MCP_CMD="$("$PYTHON_BIN" - "$MCP_CONFIG" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
hr = data.get("mcpServers", {}).get("headroom")
if isinstance(hr, dict) and hr.get("command"):
    print(hr["command"])
PY
)" || MCP_CMD=""
  if [[ -n "$MCP_CMD" ]]; then
    pass "mcp_config.json has headroom entry -> $MCP_CMD"
  else
    fail "mcp_config.json unreadable or missing mcpServers.headroom"
  fi
else
  fail "mcp_config.json not found at $MCP_CONFIG"
fi

# 4. Resolve Headroom CLI
HEADROOM_BIN="${HEADROOM_BIN:-$MCP_CMD}"
# A bare command name is valid in mcp_config.json; resolve it through PATH.
[[ "$HEADROOM_BIN" == */* ]] || HEADROOM_BIN="$(whence -p "${HEADROOM_BIN:-headroom}" || true)"

CLI_VER="unknown"
if [[ -n "$HEADROOM_BIN" && -x "$HEADROOM_BIN" ]]; then
  CLI_VER="$(headroom_version "$HEADROOM_BIN")"
  pass "Headroom CLI executable: $HEADROOM_BIN (version: $CLI_VER)"
else
  fail "Headroom CLI not found or not executable: ${HEADROOM_BIN:-unset}"
fi

# 5. Check GEMINI.md global instructions
if [[ -f "$GEMINI_MD" ]]; then
  GEMINI_CHECK="$("$PYTHON_BIN" - "$GEMINI_MD" <<'PY'
import sys
with open(sys.argv[1], "rb") as f:
    b = f.read()
has_section = b"## Headroom MCP Kullan\xc4\xb1m Kural\xc4\xb1" in b
print(f"{len(b)}:{1 if has_section else 0}")
PY
)" || GEMINI_CHECK="0:0"
  local g_bytes="${GEMINI_CHECK%%:*}"
  local g_has="${GEMINI_CHECK##*:}"
  if [[ "$g_has" == "1" ]]; then
    if (( g_bytes <= 24000 )); then
      pass "GEMINI.md contains Headroom rules (${g_bytes}/24000 bytes)"
    else
      warn "GEMINI.md contains Headroom rules but exceeds 24,000 bytes (${g_bytes} bytes)"
    fi
  else
    fail "GEMINI.md unreadable or missing '## Headroom MCP Kullanım Kuralı'"
  fi
else
  fail "GEMINI.md not found at $GEMINI_MD"
fi

# 6. Check Proxy /health (2xx + valid JSON + status == "healthy" + ready is boolean true)
PROXY_READY=0
PROXY_VER="unknown"
HEALTH_URL="${PROXY_URL}/health"
CURL_RC=0
# Body, then the HTTP code on the last line. curl's own error message goes to stderr.
HEALTH_RAW="$(curl -sS --max-time 3 -w '\n%{http_code}' "$HEALTH_URL")" || CURL_RC=$?
HTTP_CODE="${HEALTH_RAW##*$'\n'}"
HEALTH_JSON="${HEALTH_RAW%$'\n'*}"
if (( CURL_RC != 0 )); then
  fail "Headroom Proxy request failed at ${HEALTH_URL} (curl exit ${CURL_RC}, see curl error above)"
elif [[ "$HTTP_CODE" != 2?? ]]; then
  fail "Headroom Proxy returned HTTP ${HTTP_CODE} at ${HEALTH_URL}"
else
  # Output: line 1 = ok|bad, line 2 = version, line 3 = detail
  HEALTH_CHECK="$(config health "$HEALTH_JSON")" || HEALTH_CHECK=$'bad\nunknown\nhealth validator crashed (see error above)'
  HEALTH_VERDICT="${HEALTH_CHECK%%$'\n'*}"
  HEALTH_REST="${HEALTH_CHECK#*$'\n'}"
  PROXY_VER="${HEALTH_REST%%$'\n'*}"
  HEALTH_DETAIL="${HEALTH_REST#*$'\n'}"
  if [[ "$HEALTH_VERDICT" == "ok" ]]; then
    PROXY_READY=1
    pass "Headroom Proxy healthy at ${HEALTH_URL} (${HEALTH_DETAIL})"
  else
    fail "Headroom Proxy not healthy at ${HEALTH_URL}: ${HEALTH_DETAIL}"
  fi
  if [[ "$CLI_VER" != "unknown" && "$PROXY_VER" != "unknown" && "$CLI_VER" != "$PROXY_VER" ]]; then
    if is_tested_pair "$CLI_VER" "$PROXY_VER"; then
      warn "Version skew: CLI/MCP=${CLI_VER} vs Proxy=${PROXY_VER} (tested, compatible)"
    else
      warn "Version skew: CLI/MCP=${CLI_VER} vs Proxy=${PROXY_VER} (untested combination)"
    fi
  fi
fi

# 7. Our LaunchAgent, if installed, must be the process that owns the port. If another proxy
#    owns it, launchd restarts ours forever and the two race for the port at the next login.
if [[ -f "$PLIST_PATH" ]]; then
  AGENT_PORT="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments' "$PLIST_PATH" 2>/dev/null | awk 'p{print $1; exit} $1=="--port"{p=1}')" || AGENT_PORT=""
  AGENT_PID="$(agent_pid)"
  OWNER_PID="$(listener_pid "${AGENT_PORT:-$PROXY_PORT}")"
  OWNER_PPID="$(ps -o ppid= -p "${OWNER_PID:-0}" 2>/dev/null | tr -d ' ')" || OWNER_PPID=""
  if [[ -n "$OWNER_PID" && -n "$AGENT_PID" && ( "$OWNER_PID" == "$AGENT_PID" || "$OWNER_PPID" == "$AGENT_PID" ) ]]; then
    pass "LaunchAgent ${PLIST_LABEL} owns port ${AGENT_PORT} (pid ${AGENT_PID})"
  elif ! agent_loaded; then
    warn "LaunchAgent ${PLIST_LABEL} is installed but not loaded"
  elif [[ -n "$OWNER_PID" ]]; then
    fail "LaunchAgent ${PLIST_LABEL} cannot start: port ${AGENT_PORT} belongs to another process (pid ${OWNER_PID}: $(ps -o command= -p "$OWNER_PID" 2>/dev/null)). It is restarting in a loop; run ./uninstall.sh or remove that agent"
  else
    fail "LaunchAgent ${PLIST_LABEL} is loaded but nothing listens on port ${AGENT_PORT}"
  fi
fi

# 8. End-to-end MCP stdio check (3 tools + JSON compress/retrieve SHA-256)
if [[ -n "$HEADROOM_BIN" && -x "$HEADROOM_BIN" ]] && (( PROXY_READY )); then
  MCP_RESULT="$("$PYTHON_BIN" - "$HEADROOM_BIN" "$PROXY_URL" <<'PY'
import hashlib, json, subprocess, sys, threading

hr_bin, proxy_url = sys.argv[1:3]
proc = subprocess.Popen(
    [hr_bin, "mcp", "serve", "--proxy-url", proxy_url],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=None,  # inherit: server errors stay visible on the terminal
    text=True,
)
# A hung server must not block the remaining output and summary.
def on_timeout():
    print("MCP server timed out after 60s; killing it", file=sys.stderr)
    proc.kill()

watchdog = threading.Timer(60, on_timeout)
watchdog.daemon = True
watchdog.start()

def rpc(req_id, method, params=None):
    msg = {"jsonrpc": "2.0", "id": req_id, "method": method}
    if params is not None:
        msg["params"] = params
    proc.stdin.write(json.dumps(msg) + "\n")
    proc.stdin.flush()
    while True:
        line = proc.stdout.readline()
        if not line:
            raise RuntimeError(f"EOF waiting for {method}")
        data = json.loads(line)
        if data.get("id") == req_id:
            if "error" in data:
                raise RuntimeError(f"{method} error: {data['error']}")
            return data["result"]

try:
    rpc(1, "initialize", {
        "protocolVersion": "2024-11-05",
        "capabilities": {},
        "clientInfo": {"name": "headroom-doctor", "version": "1.0.0"},
    })
    proc.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")
    proc.stdin.flush()

    tools_res = rpc(2, "tools/list", {})
    names = {t["name"] for t in tools_res.get("tools", [])}
    required = {"headroom_compress", "headroom_retrieve", "headroom_stats"}
    missing = required - names
    if missing:
        raise RuntimeError(f"Missing MCP tools: {sorted(missing)}")

    payload = json.dumps([
        {"id": i, "service": "doctor-check", "region": "us-east-1", "status": "OK", "latency_ms": 20 + (i % 5)}
        for i in range(1, 31)
    ], indent=2)
    orig_sha = hashlib.sha256(payload.encode("utf-8")).hexdigest()

    comp_res = rpc(3, "tools/call", {"name": "headroom_compress", "arguments": {"content": payload}})
    comp_text = comp_res["content"][0]["text"]
    comp_json = json.loads(comp_text)
    h = comp_json["hash"]

    retr_res = rpc(4, "tools/call", {"name": "headroom_retrieve", "arguments": {"hash": h}})
    retr_json = json.loads(retr_res["content"][0]["text"])
    retr_sha = hashlib.sha256(retr_json["original_content"].encode("utf-8")).hexdigest()
    if orig_sha != retr_sha:
        raise RuntimeError(f"SHA-256 mismatch: {orig_sha} != {retr_sha}")

    stats_res = rpc(5, "tools/call", {"name": "headroom_stats", "arguments": {}})
    if not stats_res.get("content"):
        raise RuntimeError("Empty headroom_stats output")

    print(json.dumps({
        "tools": sorted(required),
        "original_tokens": comp_json.get("original_tokens"),
        "compressed_tokens": comp_json.get("compressed_tokens"),
        "savings_percent": comp_json.get("savings_percent"),
        "transforms": comp_json.get("transforms"),
        "sha256_match": True,
    }))
finally:
    watchdog.cancel()
    proc.terminate()
    proc.wait(timeout=5)
PY
)" || MCP_RESULT=""

  if [[ -n "$MCP_RESULT" ]]; then
    pass "MCP 3-tool & SHA-256 round-trip verified: $MCP_RESULT"
  else
    fail "MCP end-to-end verification failed"
  fi
else
  warn "Skipping live MCP round-trip check (CLI unavailable, or Proxy not healthy and ready)"
fi

summary
if (( FAIL_COUNT > 0 )); then
  exit 1
fi
exit 0
