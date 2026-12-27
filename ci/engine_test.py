# Drives the engine under Windows PowerShell 5.1 the same way NOX.exe does, one process per command.
import base64, json, os, pathlib, queue, subprocess, sys, threading, time
root = pathlib.Path(__file__).resolve().parent.parent
engine = (root / "rust" / "engine" / "engine.ps1").read_bytes()
BOOT = ("[Console]::Error.WriteLine('engine boot, PowerShell ' + $PSVersionTable.PSVersion); $t=[Console]::In.ReadLine(); "
        ". ([scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($t))))")
exe = os.path.join(os.environ["SystemRoot"], r"System32\WindowsPowerShell\v1.0\powershell.exe")
out = open(root / "results" / "engine.txt", "w", encoding="utf-8")

def say(text):
    print(text, flush=True); out.write(text + "\n"); out.flush()

p = subprocess.Popen([exe, "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-OutputFormat", "Text", "-Command", BOOT],
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
lines = queue.Queue()
threading.Thread(target=lambda: [lines.put(l) for l in iter(p.stdout.readline, b"")], daemon=True).start()

def send(text):
    p.stdin.write(text.encode() + b"\n"); p.stdin.flush()

def wait_any(limit):
    return wait(None, limit)

def wait(kind, limit):
    end = time.time() + limit
    while time.time() < end:
        try: line = lines.get(timeout=1).decode("utf-8", "replace").rstrip("\r\n")
        except queue.Empty:
            if p.poll() is not None: say(f"ENGINE EXITED {p.returncode}"); return None
            continue
        if not line.strip(): continue
        if not line.startswith("\x1e"): say("  out: " + line[:400]); continue
        m = json.loads(line[1:])
        say("  msg: " + json.dumps(m, ensure_ascii=False)[:600])
        if m["t"] == "ask": send(base64.b64encode(b'{"answer":"Yes"}').decode())
        if kind is None or m["t"] == kind: return m
    say(f"TIMEOUT waiting for {kind}"); return None

start = time.time()
send(base64.b64encode(engine).decode())
if not wait("ready", 120): sys.exit(1)
say(f"ready after {time.time() - start:.1f}s")
commands = [{"cmd": c} for c in ("static", "tasks.list", "apps.list", "appx.list", "startup.list", "game.status", "tweaks.state", "space.scan")]
commands += [{"cmd": "clean", "ids": ["Temp", "Thumbs"], "measure": True}, {"cmd": "clean", "ids": ["Temp", "Thumbs"], "measure": False},
             {"cmd": "tweaks.apply", "ids": ["WPFTweaksTelemetry"], "dns": "Default"}, {"cmd": "tweaks.undo", "ids": ["WPFTweaksTelemetry"]},
             {"cmd": "game", "on": True}, {"cmd": "game", "on": False}, {"cmd": "report"}, {"cmd": "drivers", "install": False}]
bad = []
for command in commands:
    say("> " + json.dumps(command)); t = time.time()
    send(base64.b64encode(json.dumps({"lang": "ar", "manager": "Winget", **command}).encode()).decode())
    done = wait("done", 240)
    say(f"  took {time.time() - t:.1f}s")
    if not done or not done["ok"]: bad.append(command["cmd"])
    if not done: break

# ---- the newer features, checked against the real system
def fake(mode):
    r = subprocess.run([exe, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(root / "ci" / "fake_app.ps1"), mode], capture_output=True, text=True)
    say(r.stdout + r.stderr)

def run(command, limit=240):
    say("> " + json.dumps(command))
    send(base64.b64encode(json.dumps({"lang": "ar", "manager": "Winget", **command}).encode()).decode())
    seen = []
    end = time.time() + limit
    while time.time() < end:
        m = wait_any(int(end - time.time()) + 1)
        if not m: break
        seen.append(m)
        if m["t"] == "done":
            if not m["ok"]: bad.append(command["cmd"])
            return seen
    bad.append(command["cmd"]); return seen

def got(seen, kind):
    return next((m for m in seen if m["t"] == kind), {})

fake("make")
apps = got(run({"cmd": "apps.list"}), "apps").get("rows", [])
app_id = next((r["id"] for r in apps if r["name"] == "NoxTestApp"), None)
say(f"APP LISTED: {bool(app_id)}")
rows = got(run({"cmd": "apps.uninstall", "id": app_id}), "leftovers").get("rows", [])
say("LEFTOVERS FOUND: " + json.dumps([(r["kind"], r["name"]) for r in rows]))
run({"cmd": "apps.purge", "ids": [r["id"] for r in rows]})
top = got(run({"cmd": "files.list"}), "files").get("rows", [])
say("TOP: " + json.dumps([(r["name"], r["mb"], r["keep"]) for r in top]))
victim = [r["id"] for r in top if r["name"] in ("NoxDeleteMe", "AppData")]
run({"cmd": "files.delete", "ids": victim})
fake("check")
say("ADVICE: " + json.dumps(got(run({"cmd": "profile.scan"}), "advice"), ensure_ascii=False))
for name in ("weak", "strong", "gaming"):
    run({"cmd": "profile.apply", "name": name}, 600)
    run({"cmd": "profile.undo"}, 600)
preset = json.loads((root / "v2" / "config" / "preset.json").read_text(encoding="utf-8-sig"))
run({"cmd": "tweaks.apply", "ids": preset["Standard"], "dns": "Default"}, 600)
run({"cmd": "tweaks.undo", "ids": [i for i in preset["Standard"] if "DiskCleanup" not in i]}, 600)
say(f"FAILED: {bad}")
p.kill()
