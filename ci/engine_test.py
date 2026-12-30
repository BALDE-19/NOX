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
kinds = {r["kind"] for r in rows}
for expect in ("folder", "shortcut", "registry", "service", "task", "startup"):
    if expect not in kinds: bad.append(f"leftovers missing kind: {expect}")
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
# ---- games and right-click actions
def ps(script):
    r = subprocess.run([exe, "-NoProfile", "-Command", script], capture_output=True, text=True)
    say(r.stdout + r.stderr); return r.stdout
ps(r"""
$s="C:\FakeSteam"; New-Item -ItemType Directory "$s\steamapps\common\Fake Shooter" -Force | Out-Null
Copy-Item $env:windir\System32\notepad.exe "$s\steamapps\common\Fake Shooter\shooter.exe"
Set-Content "$s\steamapps\appmanifest_10.acf" '"AppState" { "appid" "10" "name" "Fake Shooter" "installdir" "Fake Shooter" }'
New-Item HKCU:\Software\Valve\Steam -Force | Out-Null; New-ItemProperty HKCU:\Software\Valve\Steam -Name SteamPath -Value "c:/fakesteam" -Force | Out-Null
$e="$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests"; New-Item -ItemType Directory $e, C:\FakeEpic -Force | Out-Null
Copy-Item $env:windir\System32\notepad.exe C:\FakeEpic\quest.exe
@{DisplayName="Fake Quest";AppName="q";InstallLocation="C:\FakeEpic";LaunchExecutable="quest.exe"} | ConvertTo-Json | Set-Content "$e\q.item"
New-Item -ItemType Directory C:\OwnGame -Force | Out-Null; Copy-Item $env:windir\System32\PING.EXE C:\OwnGame\mygame.exe
New-Item -Path HKCU:\Software\Microsoft\Windows\CurrentVersion\Run -Force | Out-Null
New-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run -Name NoxStartTest -Value '"C:\OwnGame\mygame.exe"' -Force | Out-Null
""")
run({"cmd": "game.add", "path": r"C:\OwnGame\mygame.exe"})
lib = got(run({"cmd": "game.library"}), "library")
say("GAMES: " + json.dumps([(g["name"], g["source"], bool(g["icon"])) for g in lib.get("games", [])]))
say("CHECKS: " + json.dumps([(c["name"], c["on"]) for c in lib.get("checks", [])], ensure_ascii=False))
say("BACKGROUND: " + json.dumps([a["name"] for a in lib.get("apps", [])]))
own = next((g["id"] for g in lib.get("games", []) if g["name"] == "mygame"), None)
# a long running process stands in for a program to close
subprocess.Popen([r"C:\OwnGame\mygame.exe", "-n", "300", "127.0.0.1"], stdout=subprocess.DEVNULL)
time.sleep(2)
tasks = got(run({"cmd": "tasks.list"}), "tasks").get("rows", [])
pid = next((r["id"] for r in tasks if r["name"] == "mygame"), None)
run({"cmd": "proc.act", "id": pid, "action": "end"})
ps("'PROCESS GONE: ' + (-not (Get-Process mygame -ErrorAction SilentlyContinue))")
subprocess.Popen([r"C:\OwnGame\mygame.exe", "-n", "300", "127.0.0.1"], stdout=subprocess.DEVNULL)
time.sleep(2)
tasks = got(run({"cmd": "tasks.list"}), "tasks").get("rows", [])
pid = next((r["id"] for r in tasks if r["name"] == "mygame"), None)
run({"cmd": "proc.act", "id": pid, "action": "delete"})
ps("'FILE GONE: ' + (-not (Test-Path C:\\OwnGame\\mygame.exe))")
starts = got(run({"cmd": "startup.list"}), "startup").get("rows", [])
sid = next((r["id"] for r in starts if r["name"] == "NoxStartTest"), None)
if sid is None: bad.append("startup.remove setup (NoxStartTest not found in startup.list)")
run({"cmd": "startup.remove", "id": sid})
ps("'STARTUP GONE: ' + (-not (Get-ItemProperty HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run).PSObject.Properties['NoxStartTest'])")
quest = next((g["id"] for g in lib.get("games", []) if g["name"] == "Fake Shooter"), None)
ps(r"New-Item -ItemType Directory C:\LongGame -Force | Out-Null; Copy-Item $env:windir\System32\cmd.exe C:\LongGame\quest.exe -Force")
run({"cmd": "game.add", "path": "C:\\LongGame\\quest.exe"})
lib = got(run({"cmd": "game.library"}), "library")
mine = next((g["id"] for g in lib.get("games", []) if "LongGame" in g["id"]), None)
t = time.time()
run({"cmd": "game.play", "id": mine})
say(f"play took {time.time() - t:.1f}s")
ps("'GAME RUNNING, PRIORITY: ' + (Get-Process quest -ErrorAction SilentlyContinue | Select-Object -First 1).PriorityClass")
ps("Stop-Process -Name quest -Force -ErrorAction SilentlyContinue")
run({"cmd": "game", "on": False})
# ---- hide game overlays (Xbox Game Bar policy + a fake Discord settings.json) and display scale to 100%
ps("New-Item -ItemType Directory -Force (Join-Path $env:APPDATA discord) | Out-Null; '{\"IS_OVERLAY_ENABLED\": true, \"OTHER\": 1}' | Set-Content (Join-Path $env:APPDATA discord\\settings.json)")
say("OVERLAY STATUS BEFORE: " + json.dumps(got(run({"cmd": "overlay.status"}), "overlay")))
say("OVERLAY OFF: " + json.dumps(got(run({"cmd": "overlay.toggle", "off": True}), "overlay")))
say("OVERLAY POLICY (should be 0):")
ps("(Get-ItemProperty 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\GameDVR' -EA SilentlyContinue).AllowGameDVR")
say("DISCORD AFTER OFF:")
ps("Get-Content (Join-Path $env:APPDATA discord\\settings.json) -Raw")
say("OVERLAY ON AGAIN: " + json.dumps(got(run({"cmd": "overlay.toggle", "off": False}), "overlay")))
say("OVERLAY POLICY CLEARED:")
ps("(Get-ItemProperty 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\GameDVR' -EA SilentlyContinue).AllowGameDVR")
say("DISCORD RESTORED:")
ps("Get-Content (Join-Path $env:APPDATA discord\\settings.json) -Raw")
say("SCALE STATUS BEFORE: " + json.dumps(got(run({"cmd": "scale.status"}), "scale")))
say("SCALE ON: " + json.dumps(got(run({"cmd": "scale.toggle", "on": True}), "scale")))
say("SCALE DPI (should be 96):")
ps("(Get-ItemProperty 'HKCU:\\Control Panel\\Desktop\\WindowMetrics' -EA SilentlyContinue).AppliedDPI")
say("SCALE OFF: " + json.dumps(got(run({"cmd": "scale.toggle", "on": False}), "scale")))
say(f"FAILED SO FAR: {bad}")
# ---- temperatures (a virtual machine has no sensors: this checks download, driver and library loading)
say("TEMPS BEFORE: " + json.dumps(got(run({"cmd": "temps.read"}), "temps")))
say("TEMPS ENABLE: " + json.dumps(got(run({"cmd": "temps.enable"}, 600), "temps")))
say("TEMPS AGAIN: " + json.dumps(got(run({"cmd": "temps.read"}), "temps")))
r = subprocess.run([exe, "-NoProfile", "-Command", "Get-ChildItem 'C:\\Program Files\\NOX\\sensors' | % Name; Get-CimInstance Win32_SystemDriver -Filter \"Name='PawnIO'\" | % State"], capture_output=True, text=True)
say("SENSOR FILES: " + " ".join(r.stdout.split()) + r.stderr)
say("DEFENDER: " + json.dumps(got(run({"cmd": "defender.status"}), "defender")))
say("DEFENDER OFF/RESTART: " + json.dumps(got(run({"cmd": "defender.toggle", "on": False, "restart": True}), "defender")))
r = subprocess.run(["schtasks.exe", "/Query", "/TN", "NOX-RestoreDefender", "/V", "/FO", "LIST"], capture_output=True, text=True)
say("RESTORE TASK EXISTS: " + str(r.returncode == 0))
if r.returncode != 0: bad.append("defender.toggle restart (NOX-RestoreDefender task was not created)")
say("DEFENDER ON: " + json.dumps(got(run({"cmd": "defender.toggle", "on": True}), "defender")))
say("DEFENDER OFF/PERMANENT: " + json.dumps(got(run({"cmd": "defender.toggle", "on": False, "permanent": True}), "defender")))
r = subprocess.run([exe, "-NoProfile", "-Command",
    "(Get-ItemProperty 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows Defender' -EA SilentlyContinue).DisableAntiSpyware"],
    capture_output=True, text=True)
say("PERMANENT REGISTRY (should be 1): " + r.stdout.strip() + r.stderr.strip())
r = subprocess.run([exe, "-NoProfile", "-Command",
    "(schtasks.exe /Query /TN '\\Microsoft\\Windows\\Windows Defender\\Windows Defender Scheduled Scan' /V /FO LIST 2>&1 | Select-String 'Scheduled Task State')"],
    capture_output=True, text=True)
say("PERMANENT TASK (may be missing on this runner): " + r.stdout.strip() + r.stderr.strip())
say("DEFENDER ON AGAIN: " + json.dumps(got(run({"cmd": "defender.toggle", "on": True}), "defender")))
r = subprocess.run([exe, "-NoProfile", "-Command",
    "(Get-ItemProperty 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows Defender' -EA SilentlyContinue).DisableAntiSpyware"],
    capture_output=True, text=True)
say("PERMANENT REGISTRY CLEARED (should be empty): " + r.stdout.strip() + r.stderr.strip())
# ---- exportable health report (path given explicitly, to skip the save dialog under test)
run({"cmd": "report.health", "path": r"C:\NoxReport.txt"})
ps("'REPORT LINES: ' + (Get-Content C:\\NoxReport.txt -ErrorAction SilentlyContinue).Count")

# ---- driver backup and restore (dism export, then pnputil add-driver from the same folder)
run({"cmd": "drivers.backup"}, 180)
say("DRIVER BACKUP STATUS: " + json.dumps(got(run({"cmd": "drivers.status"}), "driverbackup")))
run({"cmd": "drivers.restore", "path": r"C:\ProgramData\NOX\drivers"}, 180)

# ---- duplicate file finder
ps(r"""
New-Item -ItemType Directory "$env:USERPROFILE\Documents\NoxDupTest" -Force | Out-Null
'same content for the duplicate finder test' * 500 | Set-Content "$env:USERPROFILE\Documents\NoxDupTest\a.txt"
Copy-Item "$env:USERPROFILE\Documents\NoxDupTest\a.txt" "$env:USERPROFILE\Documents\NoxDupTest\b.txt"
""")
dup = got(run({"cmd": "duplicates.scan"}, 120), "duplicates")
say("DUPLICATES FOUND: " + json.dumps(dup.get("groups", [])))
to_delete = [f["id"] for g in dup.get("groups", []) for f in g["files"] if not f["keep"]]
if not to_delete: bad.append("duplicates.scan (test pair not found)")
run({"cmd": "duplicates.delete", "ids": to_delete})
ps("'DUP FILES LEFT: ' + (Get-ChildItem \"$env:USERPROFILE\\Documents\\NoxDupTest\").Count")

# ---- weekly automatic cleanup (a real headless run of NOX.exe --auto-clean)
say("AUTOCLEAN STATUS BEFORE: " + json.dumps(got(run({"cmd": "autoclean.status"}), "autoclean")))
say("AUTOCLEAN ON: " + json.dumps(got(run({"cmd": "autoclean.toggle", "on": True}), "autoclean")))
r = subprocess.run(["schtasks.exe", "/Query", "/TN", "NOX-WeeklyClean"], capture_output=True, text=True)
say("AUTOCLEAN TASK EXISTS: " + str(r.returncode == 0))
if r.returncode != 0: bad.append("autoclean.toggle (NOX-WeeklyClean task was not created)")
ps("Remove-Item (Join-Path $env:LOCALAPPDATA NOX\\NOX-log.txt) -ErrorAction SilentlyContinue")
try:
    r = subprocess.run([str(root / "test" / "NOX.exe"), "--auto-clean"], capture_output=True, text=True, timeout=120)
    say(f"auto-clean run exit code: {r.returncode}")
except Exception as e:
    say(f"auto-clean run failed to start: {e}"); bad.append("--auto-clean (could not launch)")
log = ""
for attempt in range(5):
    log = ps("Get-Content (Join-Path $env:LOCALAPPDATA NOX\\NOX-log.txt) -ErrorAction SilentlyContinue")
    if "scheduled cleanup finished" in log: break
    time.sleep(1)
say("AUTOCLEAN LOG: " + log.strip())
if "scheduled cleanup finished" not in log: bad.append("--auto-clean (no success line in NOX-log.txt)")
say("AUTOCLEAN OFF: " + json.dumps(got(run({"cmd": "autoclean.toggle", "on": False}), "autoclean")))
r = subprocess.run(["schtasks.exe", "/Query", "/TN", "NOX-WeeklyClean"], capture_output=True, text=True)
say("AUTOCLEAN TASK GONE: " + str(r.returncode != 0))
if r.returncode == 0: bad.append("autoclean.toggle off (NOX-WeeklyClean task still exists)")

# ---- NOX Score + history
score = got(run({"cmd": "score.get"}), "score")
say("SCORE: " + json.dumps(score))
if not isinstance(score.get("score"), int) or not (0 <= score["score"] <= 100): bad.append("score.get (bad score value)")
if not score.get("history"): bad.append("score.get (no history recorded)")

# ---- battery health report (CI runners have no battery, so this just checks the "no battery" path)
battery = got(run({"cmd": "battery.report"}, 60), "battery")
say("BATTERY: " + json.dumps(battery))
if "known" not in battery: bad.append("battery.report (malformed reply)")

# ---- privacy cleaner
privacy = got(run({"cmd": "privacy.clean"}), "privacy_done")
say("PRIVACY: " + json.dumps(privacy))
if not privacy.get("ok"): bad.append("privacy.clean")

# ---- focus mode (mutes toast notifications, verified via the registry value it sets)
run({"cmd": "focus.start", "minutes": 1, "apps": []})
toast_off = ps("(Get-ItemProperty 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\PushNotifications').ToastEnabled")
say("FOCUS TOAST OFF: " + toast_off.strip())
if toast_off.strip() != "0": bad.append("focus.start (toasts not muted)")
run({"cmd": "focus.stop"})
toast_on = ps("(Get-ItemProperty 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\PushNotifications').ToastEnabled")
say("FOCUS TOAST ON: " + toast_on.strip())
if toast_on.strip() != "1": bad.append("focus.stop (toasts not restored)")

# ---- before/after cleanup comparison
compare = got(run({"cmd": "clean.compare", "ids": ["Temp"]}, 60), "compare")
say("COMPARE: " + json.dumps(compare))
if "before" not in compare or "after" not in compare: bad.append("clean.compare (malformed reply)")

# ---- external/USB drive quick scan (CI runners have no removable drive, so this checks the list call
# and that scanning a non-existent drive is rejected cleanly rather than crashing)
drives = got(run({"cmd": "drives.list"}), "drives")
say("REMOVABLE DRIVES: " + json.dumps(drives))
bogus = got(run({"cmd": "drives.scan", "letter": "Z:"}), "drivescan")
say("DRIVE SCAN (bogus): " + json.dumps(bogus))
if bogus.get("ok") is not False: bad.append("drives.scan (did not reject a missing drive)")

say(f"FAILED: {bad}")
p.kill()
