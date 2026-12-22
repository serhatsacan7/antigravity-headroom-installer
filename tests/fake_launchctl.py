#!/usr/bin/env python3
"""Stand-in for launchctl so tests never touch the real launchd. Really starts and stops the job."""
import os, plistlib, signal, subprocess, sys, time
home = os.environ["HOME"]; pidfile = home + "/fake_agent.pid"
with open(home + "/launchctl.log", "a") as f: f.write(" ".join(sys.argv[1:]) + "\n")
cmd = sys.argv[1]
# Like the real one, bootout returns at once while the job stays loaded until it has exited.
stopping = home + "/fake_agent.stopping"
if os.path.exists(stopping):
    if time.time() < float(open(stopping).read()):
        if cmd == "bootstrap": sys.exit("Bootstrap failed: 5: Input/output error")
        print("\tstate = SIGTERMed"); sys.exit()
    os.unlink(stopping)
if cmd == "bootstrap":
    if os.path.exists(home + "/FAKE_BOOTSTRAP_FAILS"): sys.exit("Bootstrap failed: 5: Input/output error")
    with open(sys.argv[3], "rb") as f: d = plistlib.load(f)
    p = subprocess.Popen(d["ProgramArguments"], stdin=subprocess.DEVNULL, stdout=open(d["StandardOutPath"], "a"),
                         stderr=open(d["StandardErrorPath"], "a"), start_new_session=True)
    open(pidfile, "w").write(str(p.pid))
elif not os.path.exists(pidfile): sys.exit(113)
elif cmd == "print": print("\tpid = " + open(pidfile).read())
elif cmd == "bootout":
    try: os.kill(int(open(pidfile).read()), signal.SIGTERM)
    except ProcessLookupError: pass
    os.unlink(pidfile)
    open(stopping, "w").write(str(time.time() + 1.5))
