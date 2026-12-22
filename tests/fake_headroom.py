#!/usr/bin/env python3
"""Stand-in for the headroom CLI: --version, 'mcp serve' and 'proxy'. Behaviour comes from FAKE_* files next to HOME."""
import hashlib, http.server, json, os, socketserver, sys, time
flag = lambda n: os.path.exists(os.path.join(os.environ["HOME"], "FAKE_" + n))
a = sys.argv[1:]
if a[:1] == ["--version"]:
    print("headroom, version 0.46.0"); sys.exit()
if a[:2] == ["mcp", "serve"]:
    if flag("NO_MCP"): sys.exit("ImportError: MCP SDK not installed. Install with: pip install mcp")
    store = {}
    for line in sys.stdin:
        m = json.loads(line)
        if "id" not in m: continue
        if m["method"] == "initialize": r = {"capabilities": {}}
        elif m["method"] == "tools/list":
            if flag("MCP_BROKEN"): sys.exit("FAKE-MCP-CRASH")
            r = {"tools": [{"name": "headroom_" + n} for n in ("compress", "retrieve", "stats")]}
        else:
            n, g = m["params"]["name"], m["params"]["arguments"]
            if n.endswith("compress"):
                h = hashlib.sha256(g["content"].encode()).hexdigest()[:24]; store[h] = g["content"]; o = {"hash": h}
            elif n.endswith("retrieve"): o = {"original_content": store[g["hash"]]}
            else: o = {"ok": 1}
            r = {"content": [{"type": "text", "text": json.dumps(o)}]}
        print(json.dumps({"jsonrpc": "2.0", "id": m["id"], "result": r}), flush=True)
if a[:1] == ["proxy"]:
    if flag("PROXY_BROKEN"): sys.exit("FAKE-PROXY-CRASH")
    time.sleep(1)
    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *x): pass
        def do_GET(self):
            self.send_response(200); self.end_headers()
            self.wfile.write(b'{"status":"healthy","ready":true,"version":"0.46.0"}')
    class Server(http.server.ThreadingHTTPServer):
        server_bind = socketserver.TCPServer.server_bind  # skip HTTPServer's reverse DNS lookup, slow on CI
    Server(("127.0.0.1", int(a[a.index("--port") + 1])), H).serve_forever()
