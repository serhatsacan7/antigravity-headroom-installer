"""Config edits for antigravity-headroom-installer. Standard library only, Python 3.8+.

Every change is recorded in a state file so uninstall removes only what install added.
Usage: config.py STATE COMMAND [ARGS...]   Exit 3 = refused, nothing written.
"""
import hashlib
import json
import os
import plistlib
import subprocess
import sys
import tempfile

HEADING = "## Headroom MCP Kullanım Kuralı"
GEMINI_LIMIT = 24000


def refuse(msg):
    print(msg, file=sys.stderr)
    sys.exit(3)


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None
    except OSError as exc:
        refuse(f"Cannot read {path}: {exc.strerror}")


def write(path, data, mode=None):
    """Atomic write that follows symlinks and keeps the file's permissions."""
    real = os.path.realpath(path)
    if mode is None:
        mode = os.stat(real).st_mode & 0o777 if os.path.exists(real) else 0o644
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".ahi-")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.chmod(tmp, mode)
        os.replace(tmp, real)
    except BaseException:
        os.unlink(tmp)
        raise


def sha(data):
    return hashlib.sha256(data).hexdigest()


def load_state():
    raw = read(STATE)
    if raw is None:
        return {}
    try:
        state = json.loads(raw)
        assert isinstance(state, dict)
        return state
    except (ValueError, AssertionError):
        refuse(f"Installer state file is corrupt: {STATE}")


def save_state(state):
    write(STATE, (json.dumps(state, indent=2, ensure_ascii=False) + "\n").encode(), 0o600)


def load_mcp(path):
    raw = read(path)
    if raw is None or not raw.strip():
        return raw, {}
    try:
        data = json.loads(raw.decode("utf-8"))
    except ValueError as exc:
        refuse(f"{path} is not valid JSON ({exc}). Fix it first; it was not changed.")
    if not isinstance(data, dict) or not isinstance(data.get("mcpServers", {}), dict):
        refuse(f"{path} has an unexpected structure (mcpServers must be an object). It was not changed.")
    return raw, data


def dump(data):
    return (json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode()


def wanted(binary, url):
    return {"command": binary, "args": ["mcp", "serve", "--proxy-url", url]}


def mcp_plan(path, binary, url):
    """same | add | update (our own older entry) | foreign (someone else's entry)"""
    _, data = load_mcp(path)
    current = data.get("mcpServers", {}).get("headroom")
    if current is None:
        print("add")
    elif current == wanted(binary, url):
        print("same")
    elif current == load_state().get("mcp", {}).get("entry"):
        print("update")
    else:
        print("foreign")


def mcp_apply(path, binary, url, backup):
    raw, data = load_mcp(path)
    state = load_state()
    old = state.get("mcp")
    servers = data.setdefault("mcpServers", {})
    current = servers.get("headroom")
    if old and current == old["entry"]:  # updating our own entry: keep the original "before" facts
        record = dict(old)
        if raw is None or sha(raw) != old.get("sha_after"):
            record["backup"] = None
    else:
        record = {"previous": current, "created": raw is None, "backup": backup or None}
    servers["headroom"] = wanted(binary, url)
    out = dump(data)
    record.update(path=path, entry=servers["headroom"], sha_after=sha(out))
    write(path, out)
    state["mcp"] = record
    save_state(state)


def mcp_remove(path, apply):
    """Prints what was (or would be) done."""
    state = load_state()
    record = state.get("mcp")
    raw, data = load_mcp(path)
    current = data.get("mcpServers", {}).get("headroom")
    if current is None:
        result = "none"
    elif not record:
        result = "foreign"
    elif current != record["entry"]:
        result = "modified"
    else:
        result = "restore" if record.get("previous") is not None else "remove"
        if apply:
            original = read(record["backup"]) if record.get("backup") else None
            if sha(raw) == record["sha_after"] and original is not None:
                write(path, original)  # untouched since install: byte-exact restore
            else:
                if record.get("previous") is not None:
                    data["mcpServers"]["headroom"] = record["previous"]
                else:
                    del data["mcpServers"]["headroom"]
                if record.get("created") and data == {"mcpServers": {}}:
                    os.unlink(path)
                else:
                    write(path, dump(data))
    if apply and record and result != "modified":
        del state["mcp"]
        save_state(state)
    print(result)


def gemini_plan(path, template):
    current = read(path) or b""
    if HEADING.encode() in current:
        print("present")
    elif len(current) + len(read(template)) + 2 > GEMINI_LIMIT:
        print("over_limit")
    else:
        print("append")


def gemini_apply(path, template):
    raw = read(path)
    current = raw or b""
    text = read(template).decode("utf-8").rstrip() + "\n"
    sep = "" if not current else "\n" if current.endswith(b"\n") else "\n\n"
    added = sep + text
    write(path, current + added.encode())
    state = load_state()
    state["gemini"] = {"path": path, "added": added, "created": raw is None}
    save_state(state)


def gemini_remove(path, apply):
    state = load_state()
    record = state.get("gemini")
    current = read(path) or b""
    if HEADING.encode() not in current:
        result = "none"
    elif not record:
        result = "foreign"
    else:
        added = record["added"].encode()
        if current.count(added) != 1:
            result = "modified"
        else:
            result = "remove"
            if apply:
                rest = current.replace(added, b"")
                if not rest and record.get("created"):
                    os.unlink(path)
                else:
                    write(path, rest)
    if apply and record and result != "modified":
        del state["gemini"]
        save_state(state)
    print(result)


def plist_write(path, label, binary, port, log_dir):
    home = os.environ["HOME"]
    write(path, plistlib.dumps({
        "Label": label,
        "ProgramArguments": [binary, "proxy", "--host", "127.0.0.1", "--port", port],
        "RunAtLoad": True,
        "KeepAlive": True,
        "ThrottleInterval": 30,
        "EnvironmentVariables": {
            "PATH": f"{home}/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        },
        "StandardOutPath": f"{log_dir}/headroom-proxy.log",
        "StandardErrorPath": f"{log_dir}/headroom-proxy.err.log",
    }), 0o644)


def other_agents(agents_dir, own_label, port):
    """LaunchAgents, other than ours, that start a Headroom proxy on this port."""
    if not os.path.isdir(agents_dir):
        return
    for name in sorted(os.listdir(agents_dir)):
        if not name.endswith(".plist"):
            continue
        try:
            with open(os.path.join(agents_dir, name), "rb") as f:
                data = plistlib.load(f)
            args = [str(a) for a in data.get("ProgramArguments", [])]
        except Exception:
            continue
        if data.get("Label") == own_label or "proxy" not in args or "headroom" not in " ".join(args):
            continue
        used = "8787"
        for i, arg in enumerate(args):
            if arg in ("--port", "-p") and i + 1 < len(args):
                used = args[i + 1]
            elif arg.startswith("--port="):
                used = arg.split("=", 1)[1]
        if used == port:
            print(data.get("Label", name))


def health(body):
    """Line 1 ok|bad, line 2 version, line 3 detail."""
    def report(verdict, version, detail):
        print(verdict, version, detail, sep="\n")
        sys.exit(0)

    if not body.strip():
        report("bad", "unknown", "empty response body")
    try:
        data = json.loads(body)
    except ValueError as exc:
        report("bad", "unknown", f"invalid JSON: {exc}; body starts with {ascii(body[:80])}")
    if not isinstance(data, dict):
        report("bad", "unknown", f"expected a JSON object, got {type(data).__name__}")
    version = data.get("version")
    if not isinstance(version, str) or not version.strip():
        version = "unknown"
    version = " ".join(version.split())
    problems = []
    if "status" not in data:
        problems.append("missing field 'status'")
    elif data["status"] != "healthy":
        problems.append(f"status is {json.dumps(data['status'])}, expected \"healthy\"")
    if "ready" not in data:
        problems.append("missing field 'ready'")
    elif data["ready"] is not True:
        problems.append(f"ready is {json.dumps(data['ready'])}, expected boolean true")
    if problems:
        report("bad", version, "; ".join(problems))
    report("ok", version, f"status=healthy ready=true version={version}")


def check_mcp(binary):
    """The plain headroom-ai package has no MCP SDK; find out before changing anything."""
    try:
        proc = subprocess.run([binary, "mcp", "serve"], stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    except subprocess.TimeoutExpired:
        refuse(f"'{binary} mcp serve' did not exit within 60s")
    except OSError as exc:
        refuse(f"Cannot run {binary}: {exc}")
    if proc.returncode:
        lines = proc.stdout.decode("utf-8", "replace").strip().splitlines() or ["no output"]
        refuse(f"'{binary} mcp serve' failed: {lines[-1]}")


STATE = sys.argv[1]
command, args = sys.argv[2], sys.argv[3:]
{
    "mcp-plan": mcp_plan,
    "mcp-apply": mcp_apply,
    "mcp-remove": lambda p, a: mcp_remove(p, a == "apply"),
    "gemini-plan": gemini_plan,
    "gemini-apply": gemini_apply,
    "gemini-remove": lambda p, a: gemini_remove(p, a == "apply"),
    "plist-write": plist_write,
    "other-agents": other_agents,
    "health": health,
    "check-mcp": check_mcp,
}[command](*args)
