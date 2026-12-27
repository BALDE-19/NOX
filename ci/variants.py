# Which way of starting Windows PowerShell delivers the engine and then commands through stdin?
import base64, os, pathlib, subprocess, tempfile, time
root = pathlib.Path(__file__).resolve().parent.parent
out = open(root / "results" / "variants.txt", "w", encoding="utf-8")
exe = os.path.join(os.environ["SystemRoot"], r"System32\WindowsPowerShell\v1.0\powershell.exe")
BOOT = "$t=[Console]::In.ReadLine(); . ([scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($t))))"
body = """[Console]::Out.WriteLine("ready")
while ($true) { $l = [Console]::In.ReadLine(); if ($null -eq $l) { exit }; [Console]::Out.WriteLine("got " + $l); [Console]::Out.Flush() }
"""
tmp = pathlib.Path(tempfile.mkdtemp())
base = [exe, "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-OutputFormat", "Text"]
b64 = lambda s: base64.b64encode(s.encode()).decode()
for size in (100, 1_000_000):
    script = "# " + "x" * size + "\n" + body
    (tmp / "e.ps1").write_text(script, encoding="utf-8-sig")
    variants = {
        "command": (base + ["-Command", BOOT], [b64(script)]),
        "stdin-dash": (base + ["-Command", "-"], [BOOT, b64(script)]),
        "encoded": (base + ["-EncodedCommand", base64.b64encode(BOOT.encode("utf-16-le")).decode()], [b64(script)]),
        "file": (base + ["-File", str(tmp / "e.ps1")], []),
    }
    for name, (args, first) in variants.items():
        p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        for line in first: p.stdin.write(line.encode() + b"\n")
        p.stdin.flush(); time.sleep(6)
        for word in ("one", "two"):
            p.stdin.write(word.encode() + b"\n"); p.stdin.flush(); time.sleep(2)
        time.sleep(4); p.kill()
        text = p.communicate()[0].decode("utf-8", "replace")
        line = f"{name} size={size}: ready={'ready' in text} one={'got one' in text} two={'got two' in text} :: {text[:300]!r}"
        print(line); out.write(line + "\n")
