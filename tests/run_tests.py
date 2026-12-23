#!/usr/bin/env python3
"""Runs the scripts against throwaway HOME folders. Never touches the real HOME, launchd or port 8787.

Usage: python3 tests/run_tests.py [name-filter]
"""
import hashlib, http.server, json, os, shutil, signal, socket, socketserver, subprocess, sys, tempfile, threading, time, traceback
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HERE = os.path.join(REPO, "tests")
LABEL = "com.antigravity.headroom-proxy"
HEADING = "## Headroom MCP Usage Rules"
HEADING_TR = "## Headroom MCP Kullanım Kuralı"
STATE = "Library/Application Support/antigravity-headroom-installer/state.json"
TEMPLATE = {k: open(os.path.join(REPO, "templates", f), encoding="utf-8").read().rstrip() + "\n"
            for k, f in (("en", "GEMINI.md"), ("tr", "GEMINI.tr.md"))}
TESTS = []


def test(fn):
    TESTS.append(fn)
    return fn


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Server(http.server.ThreadingHTTPServer):
    server_bind = socketserver.TCPServer.server_bind  # skip HTTPServer's reverse DNS lookup, slow on CI
    daemon_threads = True


class Box:
    """One isolated user: HOME, fake launchctl on PATH, fake headroom in ~/.local/bin."""

    def __init__(self, name, home_name="home", headroom=True):
        self.root = os.path.realpath(tempfile.mkdtemp(prefix=f"ahi-{name}-"))
        self.home = os.path.join(self.root, home_name)
        self.port = free_port()
        self.servers = []
        os.makedirs(self.home)
        self.put("../bin/launchctl", src="fake_launchctl.py")
        if headroom:
            self.put(".local/bin/headroom", src="fake_headroom.py")
        self.cfg, self.md = ".gemini/config/mcp_config.json", ".gemini/GEMINI.md"
        self.plist = f"Library/LaunchAgents/{LABEL}.plist"

    def path(self, rel): return os.path.normpath(os.path.join(self.home, rel))
    def exists(self, rel): return os.path.exists(self.path(rel))

    def put(self, rel, text="", src=None):
        p = self.path(rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        if src:
            # absolute interpreter: PATH below is minimal
            body = open(os.path.join(HERE, src), encoding="utf-8").read().split("\n", 1)[1]
            text = f"#!{sys.executable}\n{body}"
        with open(p, "w", encoding="utf-8") as f: f.write(text)
        if src: os.chmod(p, 0o755)

    def get(self, rel):
        with open(self.path(rel), encoding="utf-8") as f: return f.read()

    def servers_json(self): return json.loads(self.get(self.cfg))["mcpServers"]

    def serve(self, body=b'{"status":"healthy","ready":true,"version":"0.30.0"}', code=200, delay=0):
        box = self
        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def do_GET(self):
                time.sleep(delay)
                try: self.send_response(code); self.end_headers(); self.wfile.write(body)
                except OSError: pass
        s = Server(("127.0.0.1", self.port), H)
        threading.Thread(target=s.serve_forever, daemon=True).start()
        box.servers.append(s)

    def env(self, **extra):
        e = {"HOME": self.home, "PATH": f"{self.root}/bin:/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
             "HEADROOM_PROXY_PORT": str(self.port), "AHI_SEARCH_DIRS": self.path(".local/bin"), "HEADROOM_START_TIMEOUT": "20"}
        e.update(extra)
        return e

    def run(self, script, *args, stdin="", **env):
        p = subprocess.run([os.path.join(REPO, script), *args], env=self.env(**env), input=stdin,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=100, cwd="/")
        self.last = p.stdout
        return p.returncode, p.stdout

    def snapshot(self):
        """Every path in HOME with type, mode, content hash and mtime."""
        out = {}
        for d, ds, fs in os.walk(self.home):
            for n in ds + fs + ["."]:
                p = os.path.join(d, n)
                st = os.lstat(p)
                h = hashlib.sha256(open(p, "rb").read()).hexdigest() if os.path.isfile(p) else ""
                out[os.path.relpath(p, self.home)] = (oct(st.st_mode), h, st.st_mtime_ns)
        out.pop("launchctl.log", None)
        # directories get a new mtime when launchctl.log (a test artefact) appears
        return {k: (v[0], v[1], v[2] if v[1] else 0) for k, v in out.items()}

    def content(self):
        return {k: v[:2] for k, v in self.snapshot().items()}

    def close(self):
        try: os.kill(int(self.get("fake_agent.pid")), signal.SIGKILL)
        except (OSError, ValueError): pass
        for s in self.servers: s.shutdown(); s.server_close()
        shutil.rmtree(self.root)


def eq(a, b): assert a == b, f"\n  got:  {a!r}\n  want: {b!r}"
def has(text, *wants):
    for w in wants: assert w in text, f"missing {w!r}"
def lacks(text, *bads):
    for w in bads: assert w not in text, f"unexpected {w!r}"


# --- install ---------------------------------------------------------------
@test
def clean_install_and_uninstall_leave_no_trace(b):
    before = b.content()
    rc, o = b.run("install.sh", "--yes"); eq(rc, 0); has(o, "FAIL=0", "owns port", "Installation complete.")
    eq(b.servers_json()["headroom"]["args"], ["mcp", "serve", "--proxy-url", f"http://127.0.0.1:{b.port}"])
    has(b.get(b.md), HEADING)
    rc, o = b.run("uninstall.sh", "--yes"); eq(rc, 0); has(o, "Uninstall complete.")
    assert not b.exists("fake_agent.pid") and not b.exists("fake_agent.stopping"), "agent still loaded"
    left = {k for k in b.content() if k not in before and os.path.isfile(b.path(k))}
    left = {k for k in left if "/backups/" not in k and not k.startswith("Library/Logs/") and k != "launchctl.log"}
    eq(left, set())

@test
def reinstall_changes_nothing(b):
    b.put(b.cfg, '{"mcpServers":{"other":{"command":"x"}}}'); b.put(b.md, "# Mine\n")
    eq(b.run("install.sh", "--yes")[0], 0); first = b.snapshot(); pid = b.get("fake_agent.pid")
    for _ in range(2):
        rc, o = b.run("install.sh", "--yes"); eq(rc, 0); has(o, "Nothing to do")
    eq(b.snapshot(), first); eq(b.get("fake_agent.pid"), pid); eq(b.get(b.md).count(HEADING), 1)

@test
def existing_config_is_kept_and_restored_byte_for_byte(b):
    b.serve(); cfg = '{ "theme":"ışık",\n\t"mcpServers": {"other": {"command":"x","env":{"K":"v"}}} }'; md = "# Kurallarım\n- satır"
    b.put(b.cfg, cfg); b.put(b.md, md); os.chmod(b.path(b.cfg), 0o600)
    eq(b.run("install.sh", "--yes")[0], 0)
    d = json.loads(b.get(b.cfg)); eq(d["theme"], "ışık"); eq(d["mcpServers"]["other"], {"command": "x", "env": {"K": "v"}})
    eq(os.stat(b.path(b.cfg)).st_mode & 0o777, 0o600); assert b.get(b.md).startswith(md)
    assert not b.exists(b.plist), "agent created although a proxy was running"
    eq(b.run("uninstall.sh", "--yes")[0], 0); eq(b.get(b.cfg), cfg); eq(b.get(b.md), md)

@test
def slow_healthy_proxy_gets_no_second_agent(b):
    b.serve(delay=3); rc, o = b.run("install.sh", "--yes", "--skip-doctor"); eq(rc, 0)
    has(o, "already running"); assert not b.exists(b.plist); lacks(o, "Installation complete")

@test
def hung_port_stops_without_changes(b):
    before = b.snapshot(); b.serve(code=503); rc, o = b.run("install.sh", "--yes"); eq(rc, 1)
    has(o, "HTTP 503", "No configuration was changed"); eq(b.snapshot(), before)

@test
def not_ready_proxy_stops_without_changes(b):
    before = b.snapshot(); b.serve(b'{"status":"healthy","ready":false}'); rc, o = b.run("install.sh", "--yes"); eq(rc, 1)
    has(o, "ready is false"); eq(b.snapshot(), before)

@test
def other_agent_on_same_port_blocks_install(b):
    b.put("Library/LaunchAgents/com.me.hr.plist", f'<plist version="1.0"><dict><key>Label</key><string>com.me.hr</string><key>ProgramArguments</key><array><string>python</string><string>-m</string><string>headroom.cli</string><string>proxy</string><string>--port</string><string>{b.port}</string></array></dict></plist>')
    before = b.snapshot(); rc, o = b.run("install.sh", "--yes"); eq(rc, 1); has(o, "com.me.hr", "kickstart"); eq(b.snapshot(), before)

@test
def foreign_mcp_entry_is_kept(b):
    b.serve(); cfg = json.dumps({"mcpServers": {"headroom": {"command": b.path(".local/bin/headroom"), "args": ["mcp", "serve"], "env": {"MY": "1"}}}})
    b.put(b.cfg, cfg); rc, o = b.run("install.sh", "--yes"); eq(rc, 0); has(o, "Keeping yours"); eq(b.get(b.cfg), cfg)
    b.run("uninstall.sh", "--yes"); eq(b.get(b.cfg), cfg)

@test
def replaced_entry_comes_back_on_uninstall(b):
    b.serve(); old = {"command": "/custom", "args": [], "env": {"MY": "1"}}
    b.put(b.cfg, json.dumps({"mcpServers": {"headroom": old}})); eq(b.run("install.sh", "--yes", "--replace-existing")[0], 0)
    assert b.servers_json()["headroom"] != old
    d = json.loads(b.get(b.cfg)); d["mcpServers"]["later"] = {"command": "y"}; b.put(b.cfg, json.dumps(d))
    eq(b.run("uninstall.sh", "--yes")[0], 0); eq(b.servers_json(), {"headroom": old, "later": {"command": "y"}})

@test
def own_entry_follows_a_port_change(b):
    b.serve(); b.put(b.cfg, '{"mcpServers":{"a":{"command":"x"}}}'); eq(b.run("install.sh", "--yes")[0], 0)
    b.port = free_port(); b.serve(); eq(b.run("install.sh", "--yes")[0], 0); has(b.get(b.cfg), str(b.port))
    b.run("uninstall.sh", "--yes"); eq(b.get(b.cfg), '{"mcpServers":{"a":{"command":"x"}}}')

@test
def broken_json_stops_without_changes(b):
    b.serve(); b.put(b.cfg, "{bad"); before = b.snapshot(); rc, o = b.run("install.sh", "--yes"); eq(rc, 1)
    has(o, "not valid JSON", "No configuration was changed"); lacks(o, "Traceback"); eq(b.snapshot(), before)

@test
def wrong_structure_stops_without_changes(b):
    b.serve(); b.put(b.cfg, '{"mcpServers":[1]}'); rc, o = b.run("install.sh", "--yes"); eq(rc, 1)
    has(o, "unexpected structure"); lacks(o, "Traceback"); eq(b.get(b.cfg), '{"mcpServers":[1]}')

@test
def empty_mcp_config_works(b):
    b.serve(); b.put(b.cfg, ""); eq(b.run("install.sh", "--yes")[0], 0); has(b.get(b.cfg), "headroom")

@test
def symlinked_configs_stay_symlinks(b):
    b.serve(); b.put("dot/m.json", "{}"); b.put("dot/G.md", "x\n"); os.makedirs(b.path(".gemini/config"))
    os.symlink(b.path("dot/m.json"), b.path(b.cfg)); os.symlink(b.path("dot/G.md"), b.path(b.md))
    eq(b.run("install.sh", "--yes")[0], 0); assert os.path.islink(b.path(b.cfg)) and os.path.islink(b.path(b.md)); has(b.get("dot/m.json"), "headroom")
    eq(b.run("uninstall.sh", "--yes")[0], 0); eq(b.get("dot/m.json"), "{}"); eq(b.get("dot/G.md"), "x\n")

@test
def gemini_over_limit_is_reported_incomplete(b):
    b.serve(); b.put(b.md, "x" * 23900); rc, o = b.run("install.sh", "--yes"); eq(rc, 3); has(o, "INCOMPLETE", "24,000"); eq(b.get(b.md), "x" * 23900)

@test
def home_with_special_characters(b):
    eq(b.run("install.sh", "--yes")[0], 0); has(b.last, "FAIL=0"); eq(b.run("uninstall.sh", "--yes")[0], 0); assert not b.exists(b.cfg)
home_with_special_characters.home = "Ayşe & <O'Neil> \\n 2"

@test
def answering_no_changes_nothing(b):
    before = b.content(); rc, o = b.run("install.sh", stdin="n\nn\nn\n"); eq(rc, 3); has(o, "INCOMPLETE")
    eq({k for k in b.content() if os.path.isfile(b.path(k))} - {"launchctl.log"}, {k for k in before if os.path.isfile(b.path(k))})

@test
def closed_stdin_counts_as_no(b):
    rc, o = b.run("install.sh"); eq(rc, 3); assert not b.exists(b.cfg) and not b.exists(b.plist)

@test
def bad_arguments(b):
    eq(b.run("install.sh", "--nope")[0], 2); eq(b.run("uninstall.sh", "--nope")[0], 2)
    rc, o = b.run("install.sh", "--yes", HEADROOM_PROXY_PORT="abc"); eq(rc, 1); has(o, "must be a port number")
    eq(b.run("install.sh", "--version")[1].strip(), "1.1.0")

@test
def no_headroom_and_no_uv(b):
    # Check first: with a system-wide uv the installer would really download Headroom.
    if os.path.exists("/opt/homebrew/bin/uv") or os.path.exists("/usr/local/bin/uv"): return "skip: uv is installed system-wide"
    before = b.snapshot(); rc, o = b.run("install.sh", "--yes")
    eq(rc, 1); has(o, "docs.astral.sh/uv"); eq(b.snapshot(), before)
no_headroom_and_no_uv.headroom = False

@test
def missing_cli_is_installed_with_proxy_and_mcp_extras(b):
    b.put("fake_src", src="fake_headroom.py")
    b.put(".local/bin/uv", ""); 
    with open(b.path(".local/bin/uv"), "w") as f:
        f.write('#!/bin/sh\necho "$*" >> "$HOME/uv.log"\nif [ "$2" = dir ]; then echo "$HOME/.local/bin"; else cp "$HOME/fake_src" "$HOME/.local/bin/headroom"; fi\n')
    os.chmod(b.path(".local/bin/uv"), 0o755)
    rc, o = b.run("install.sh", "--yes"); eq(rc, 0); has(b.get("uv.log"), "tool install --python 3.13 headroom-ai[proxy,mcp]==0.46.0")
missing_cli_is_installed_with_proxy_and_mcp_extras.headroom = False

# --- language --------------------------------------------------------------
def as_v1_0(b):
    """Turn the state into what v1.0.x wrote: Turkish section, no language field."""
    s = json.loads(b.get(STATE)); del s["gemini"]["language"]; b.put(STATE, json.dumps(s))

@test
def english_is_the_default(b):
    b.serve(); eq(b.run("install.sh", "--yes")[0], 0); has(b.last, "complete English Headroom rules"); eq(b.get(b.md), TEMPLATE["en"])

@test
def turkish_install_and_uninstall(b):
    b.serve(); b.put(b.md, "# Mine\n"); eq(b.run("install.sh", "--yes", "--language", "tr")[0], 0); has(b.last, "complete Turkish Headroom rules")
    eq(b.get(b.md), "# Mine\n\n" + TEMPLATE["tr"]); eq(b.run("uninstall.sh", "--yes")[0], 0); eq(b.get(b.md), "# Mine\n")

@test
def turkish_reinstall_changes_nothing(b):
    b.serve(); eq(b.run("install.sh", "--yes", "--language=tr")[0], 0); first = b.snapshot()
    for args in ([], ["--language", "tr"]): eq(b.run("install.sh", "--yes", *args)[0], 0); eq(b.snapshot(), first)

@test
def upgrade_from_v1_0_keeps_turkish_rules(b):
    b.serve(); b.put(b.md, "# Mine\n"); b.run("install.sh", "--yes", "--language", "tr"); as_v1_0(b); first = b.snapshot()
    rc, o = b.run("install.sh", "--yes"); eq(rc, 0); has(o, "Keeping them", "--language en", "complete Turkish"); eq(b.snapshot(), first)
    eq(b.run("uninstall.sh", "--yes")[0], 0); eq(b.get(b.md), "# Mine\n")

@test
def explicit_switch_replaces_only_our_section(b):
    b.serve(); b.put(b.md, "# Mine\n"); b.run("install.sh", "--yes", "--language", "tr"); as_v1_0(b); b.put(b.md, b.get(b.md) + "\n# Later\n")
    eq(b.run("install.sh", "--yes", "--language", "en")[0], 0); eq(b.get(b.md), "# Mine\n\n" + TEMPLATE["en"] + "\n# Later\n")
    eq(b.run("install.sh", "--yes", "--language", "tr")[0], 0); eq(b.get(b.md), "# Mine\n\n" + TEMPLATE["tr"] + "\n# Later\n")
    eq(b.run("uninstall.sh", "--yes")[0], 0); eq(b.get(b.md), "# Mine\n\n# Later\n")

@test
def switch_asks_first(b):
    b.serve(); b.run("install.sh", "--yes", "--language", "tr"); before = b.get(b.md)
    rc, o = b.run("install.sh", "--language", "en", stdin="n\n"); eq(rc, 3); has(o, "INCOMPLETE"); eq(b.get(b.md), before)

@test
def edited_or_unrecorded_rules_are_not_switched(b):
    b.serve(); b.put(b.md, TEMPLATE["tr"]); rc, o = b.run("install.sh", "--yes", "--language", "en"); eq(rc, 3); has(o, "by hand"); eq(b.get(b.md), TEMPLATE["tr"])
    b.put(b.md, "x\n"); b.run("install.sh", "--yes"); edited = b.get(b.md).replace("\n- ", "\n- EDITED ", 1); b.put(b.md, edited)
    rc, o = b.run("install.sh", "--yes", "--language", "tr"); eq(rc, 3); eq(b.get(b.md), edited)

@test
def failed_switch_is_rolled_back(b):
    b.serve(); b.run("install.sh", "--yes", "--language", "tr"); before = b.get(b.md), b.get(STATE); b.put("FAKE_MCP_BROKEN")
    rc, o = b.run("install.sh", "--yes", "--language", "en"); eq(rc, 1); has(o, "Rollback complete"); eq((b.get(b.md), b.get(STATE)), before)

@test
def bad_language(b):
    before = b.snapshot()
    for a in (["--language", "de"], ["--language"], ["--language="]): rc, o = b.run("install.sh", *a); eq(rc, 2); has(o, "must be 'en' or 'tr'")
    eq(b.snapshot(), before)

@test
def heading_mentioned_in_text_is_not_a_section(b):
    b.serve(); b.put(b.md, f"See `{HEADING}` later.\n"); eq(b.run("install.sh", "--yes")[0], 0); has(b.get(b.md), TEMPLATE["en"])

@test
def doctor_checks_language_and_text(b):
    b.serve(); b.run("install.sh", "--yes"); good = b.get(b.md)
    for text, rc_want, want in ((TEMPLATE["tr"], 1, "should have the English"), ("nothing\n", 1, "no Headroom rules"), (good.replace("expire", "x"), 0, "text differs"),
                                (good + TEMPLATE["tr"], 0, "both the English and the Turkish"), (good + "y" * 24000, 0, "exceeds"), (good, 0, "complete English")):
        b.put(b.md, text); rc, o = b.run("doctor.sh"); eq(rc, rc_want); has(o, want)

@test
def templates_do_not_overpromise(b):
    has(TEMPLATE["en"], HEADING, "Nothing is compressed automatically", "does not pass through Headroom", "### When not to call it", "headroom_retrieve", "Secrets"); has(TEMPLATE["tr"], HEADING_TR)

# --- dry run ---------------------------------------------------------------
def dry(b, script):
    read_log = lambda: b.get("launchctl.log") if b.exists("launchctl.log") else ""
    before, log = b.snapshot(), read_log(); rc, o = b.run(script, "--dry-run"); eq(rc, 0); eq(b.snapshot(), before)
    lacks(o, "complete.", "Installed", "Updated", "Removed", "Done:", "Backup created"); has(o, "Nothing was")
    assert all("[DRY-RUN]" in l for l in o.splitlines()), "a line has no [DRY-RUN] tag"
    lacks(read_log()[len(log):], "bootstrap", "bootout")

@test
def dry_run_install_on_clean_home(b): dry(b, "install.sh")
@test
def dry_run_install_without_headroom(b):
    b.put(".local/bin/uv", "#!/bin/sh\ntouch \"$HOME/UV_WAS_RUN\"\n"); os.chmod(b.path(".local/bin/uv"), 0o755); dry(b, "install.sh")
dry_run_install_without_headroom.headroom = False
@test
def dry_run_install_with_configs(b):
    b.serve(); b.put(b.cfg, '{"mcpServers":{"o":{}}}'); b.put(b.md, "x"); dry(b, "install.sh")
@test
def dry_run_switch(b):
    b.serve(); b.run("install.sh", "--yes", "--language", "tr"); before = b.snapshot()
    rc, o = b.run("install.sh", "--dry-run", "--language", "en"); eq(rc, 0); has(o, "Would replace the Turkish"); eq(b.snapshot(), before)
@test
def dry_run_uninstall(b): eq(b.run("install.sh", "--yes")[0], 0); dry(b, "uninstall.sh")

# --- rollback --------------------------------------------------------------
def rolled_back(b, *want):
    b.put(b.cfg, '{"mcpServers":{"o":{}}}'); b.put(b.md, "mine\n"); before = b.content()
    rc, o = b.run("install.sh", "--yes", HEADROOM_START_TIMEOUT="3"); eq(rc, 1); has(o, *want); lacks(o, "Installation complete")
    after = b.content(); after.pop("Library/Logs/headroom-proxy.log", 0); after.pop("Library/Logs/headroom-proxy.err.log", 0)
    for k in [k for k in after if k not in before and k.rstrip("/.").startswith("Library") and "Application" not in k and "LaunchAgents" not in k]: after.pop(k)
    eq(after, before); assert not b.exists("fake_agent.pid"), "agent still loaded"

@test
def rollback_when_launchctl_fails(b): b.put("FAKE_BOOTSTRAP_FAILS"); rolled_back(b, "launchctl could not start", "Rollback complete")
@test
def rollback_when_proxy_never_starts(b): b.put("FAKE_PROXY_BROKEN"); rolled_back(b, "did not become healthy", "FAKE-PROXY-CRASH", "Rollback complete")
@test
def rollback_when_doctor_fails(b): b.put("FAKE_MCP_BROKEN"); rolled_back(b, "FAKE-MCP-CRASH", "Verification failed", "Rollback complete")
@test
def cli_without_mcp_stops_before_changes(b): b.put("FAKE_NO_MCP"); rolled_back(b, "MCP SDK not installed", "headroom-ai[proxy,mcp]", "No configuration was changed")

@test
def rollback_when_interrupted(b):
    b.put("FAKE_PROXY_BROKEN"); b.put(b.md, "mine\n")
    p = subprocess.Popen([f"{REPO}/install.sh", "--yes"], env=b.env(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
    t = time.time()
    while not b.exists("fake_agent.pid") and time.time() - t < 20: time.sleep(.1)
    os.killpg(p.pid, signal.SIGINT); o = p.communicate(timeout=30)[0]; b.last = o
    eq(p.returncode, 130); has(o, "Rollback complete"); assert not b.exists(b.plist); assert not b.exists("fake_agent.pid"); eq(b.get(b.md), "mine\n")

@test
def failed_reinstall_restores_the_working_agent(b):
    eq(b.run("install.sh", "--yes")[0], 0); plist, cfg = b.get(b.plist), b.get(b.cfg); state = b.get("Library/Application Support/antigravity-headroom-installer/state.json")
    os.kill(int(b.get("fake_agent.pid")), signal.SIGKILL); time.sleep(.5)
    b.put("FAKE_PROXY_BROKEN"); rc, o = b.run("install.sh", "--yes", HEADROOM_START_TIMEOUT="3"); eq(rc, 1); has(o, "Rollback complete")
    eq((b.get(b.plist), b.get(b.cfg)), (plist, cfg)); eq(b.get("Library/Application Support/antigravity-headroom-installer/state.json"), state)
    assert b.exists("fake_agent.pid"), "old agent was not loaded again"

@test
def reinstall_replaces_an_agent_that_stopped_answering(b):
    eq(b.run("install.sh", "--yes")[0], 0); os.kill(int(b.get("fake_agent.pid")), signal.SIGKILL); time.sleep(.5)
    rc, o = b.run("install.sh", "--yes"); eq(rc, 0); has(o, "FAIL=0", "owns port")

# --- uninstall -------------------------------------------------------------
@test
def uninstall_without_install_keeps_everything(b):
    b.put(b.cfg, '{"mcpServers":{"headroom":{"command":"mine"}}}'); b.put(b.md, f"a\n\n{HEADING}\n\n1. mine\n"); before = b.content()
    rc, o = b.run("uninstall.sh", "--yes"); eq(rc, 0); has(o, "no record"); eq({k: v for k, v in b.content().items() if k != "launchctl.log"}, before)

@test
def uninstall_keeps_text_added_after_install(b):
    b.serve(); b.put(b.md, "# Mine\ntop\n"); b.run("install.sh", "--yes"); b.put(b.md, b.get(b.md) + "\n# My H1\nbottom\n")
    eq(b.run("uninstall.sh", "--yes")[0], 0); eq(b.get(b.md), "# Mine\ntop\n\n# My H1\nbottom\n")

@test
def uninstall_keeps_edited_items(b):
    b.serve(); b.run("install.sh", "--yes"); b.put(b.md, b.get(b.md).replace("\n- ", "\n- EDITED ", 1))
    d = json.loads(b.get(b.cfg)); d["mcpServers"]["headroom"]["env"] = {"A": "1"}; b.put(b.cfg, json.dumps(d))
    rc, o = b.run("uninstall.sh", "--yes"); eq(rc, 0); has(o, "edited after installation", "some items were kept"); has(b.get(b.md), "EDITED"); has(b.get(b.cfg), '"A"')

@test
def uninstall_leaves_other_agents(b):
    b.put("Library/LaunchAgents/com.me.x.plist", "x"); b.run("install.sh", "--yes"); b.run("uninstall.sh", "--yes")
    eq(os.listdir(b.path("Library/LaunchAgents")), ["com.me.x.plist"])

# --- doctor ----------------------------------------------------------------
@test
def doctor_reports_crash_looping_agent(b):
    b.serve(); b.run("install.sh", "--yes"); b.put(b.plist, f'<plist version="1.0"><dict><key>Label</key><string>{LABEL}</string><key>ProgramArguments</key><array><string>h</string><string>proxy</string><string>--port</string><string>{b.port}</string></array></dict></plist>')
    b.put("fake_agent.pid", "999999"); rc, o = b.run("doctor.sh"); os.unlink(b.path("fake_agent.pid")); eq(rc, 1); has(o, "restarting in a loop", "FAIL=1")

@test
def doctor_accepts_bare_command_name(b):
    b.serve(); b.put(b.cfg, '{"mcpServers":{"headroom":{"command":"headroom"}}}'); b.put(b.md, HEADING)
    rc, o = b.run("doctor.sh", PATH=b.path(".local/bin") + ":/usr/bin:/bin"); eq(rc, 0); has(o, "tested, compatible")

@test
def doctor_on_empty_home(b): rc, o = b.run("doctor.sh"); eq(rc, 1); has(o, "FAIL=4", "Skipping live MCP")

def health_case(name, want, ok=False, **srv):
    def fn(b):
        b.serve(**srv); b.put(b.cfg, json.dumps({"mcpServers": {"headroom": {"command": b.path(".local/bin/headroom")}}})); b.put(b.md, HEADING)
        rc, o = b.run("doctor.sh"); eq(rc, 0 if ok else 1); has(o, want); (lacks if ok else has)(o, "Skipping live MCP")
    fn.__name__ = "doctor_health_" + name; TESTS.append(fn)
G = {"status": "healthy", "ready": True, "version": "0.46.0"}
J = lambda **k: json.dumps({a: v for a, v in {**G, **k}.items() if v is not None}).encode()
health_case("ok", "status=healthy ready=true", ok=True, body=J())
health_case("untested_version", "untested combination", ok=True, body=J(version="9.9.9"))
health_case("http_500", "HTTP 500", code=500, body=J())
health_case("timeout", "curl exit 28", delay=5)
health_case("bad_json", "invalid JSON", body=b"<html>")
health_case("empty", "empty response body", body=b"")
health_case("array", "got list", body=b"[1]")
health_case("degraded", 'status is "degraded"', body=J(status="degraded"))
health_case("not_ready", "ready is false", body=J(ready=False))
health_case("ready_string", 'ready is "true"', body=J(ready="true"))
health_case("ready_one", "ready is 1", body=J(ready=1))
health_case("missing_fields", "missing field 'status'; missing field 'ready'", body=b"{}")


def run_one(fn):
    b = Box(fn.__name__[:20], getattr(fn, "home", "home"), getattr(fn, "headroom", True)); b.last = ""
    try:
        note = fn(b)
        return ("SKIP" if note else "PASS"), fn.__name__, note or ""
    except Exception as exc:
        where = traceback.extract_tb(exc.__traceback__)[1 if len(traceback.extract_tb(exc.__traceback__)) > 1 else 0].lineno
        return "FAIL", fn.__name__, f"line {where}: {type(exc).__name__}: {exc}\n--- output\n{b.last}"
    finally:
        b.close()


if __name__ == "__main__":
    chosen = [t for t in TESTS if len(sys.argv) < 2 or sys.argv[1] in t.__name__]
    start = time.time()
    with ThreadPoolExecutor(4) as pool: results = list(pool.map(run_one, chosen))
    for status, name, note in results: print(f"[{status}] {name}" + (f"  {note}" if note else ""))
    n = {s: sum(r[0] == s for r in results) for s in ("PASS", "FAIL", "SKIP")}
    print(f"---\nTests: PASS={n['PASS']} FAIL={n['FAIL']} SKIP={n['SKIP']} ({time.time() - start:.0f}s)")
    sys.exit(bool(n["FAIL"]) or not chosen)
