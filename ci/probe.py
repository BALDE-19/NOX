# Which NuGet packages does the sensor library need on .NET Framework, and does it load in PowerShell 5.1?
import hashlib, io, os, pathlib, re, subprocess, urllib.request, zipfile
root = pathlib.Path(__file__).resolve().parent.parent
out = open(root / "results" / "probe.txt", "w", encoding="utf-8")
def say(t): print(t, flush=True); out.write(t + "\n")
folder = pathlib.Path(r"C:\sensors"); folder.mkdir(exist_ok=True)
seen = {}
def version_tuple(v): return tuple(int(x) for x in re.findall(r"\d+", v.split("-")[0]))
def get(name, version):
    name = name.lower()
    if name in seen and version_tuple(seen[name]) >= version_tuple(version): return
    seen[name] = version
    data = urllib.request.urlopen(f"https://api.nuget.org/v3-flatcontainer/{name}/{version}/{name}.{version}.nupkg").read()
    z = zipfile.ZipFile(io.BytesIO(data))
    names = z.namelist()
    if name == "librehardwaremonitorlib": say("FILES " + str([n for n in names if n.endswith(".dll")]))
    lib = None
    for target in ("net472", "net471", "net47", "net462", "net461", "net46", "net45", "netstandard2.0"):
        found = [n for n in names if n.startswith(f"lib/{target}/") and n.endswith(".dll")]
        if found: lib = found; break
    say(f"PACKAGE {name} {version} sha256={hashlib.sha256(data).hexdigest()} files={lib}")
    for n in lib or []: (folder / n.rsplit('/', 1)[1]).write_bytes(z.read(n))
    spec = z.read(next(n for n in names if n.endswith(".nuspec"))).decode("utf-8-sig")
    groups = re.findall(r'<group targetFramework="([^"]+)"\s*(?:/>|>(.*?)</group>)', spec, re.S)
    for wanted in (".NETFramework4.7.2", ".NETFramework4.6.2", ".NETFramework4.6.1", ".NETFramework4.6", ".NETFramework4.5", ".NETStandard2.0"):
        body = next((b for f, b in groups if f == wanted), None)
        if body is not None:
            for dep, ver in re.findall(r'<dependency id="([^"]+)" version="\[?([^",\])]+)', body): get(dep, ver)
            return
get("LibreHardwareMonitorLib", "0.9.6")
script = r'''
$ErrorActionPreference = "Continue"
Get-ChildItem C:\sensors\*.dll | ForEach-Object { try { Add-Type -Path $_.FullName -ErrorAction Stop } catch { "load $($_.Name): $($_.Exception.Message)" } }
$c = New-Object LibreHardwareMonitor.Hardware.Computer
$c.IsCpuEnabled = $true; $c.IsGpuEnabled = $true
try { $c.Open(); "opened"; foreach ($h in $c.Hardware) { $h.Update(); "hardware $($h.HardwareType) $($h.Name) sensors=$($h.Sensors.Count) temps=$(@($h.Sensors | Where-Object SensorType -eq 'Temperature').Count)" } } catch { "open failed: $($_.Exception.ToString())" }
$c.Close()
'''
(folder / "t.ps1").write_text(script)
exe = os.path.join(os.environ["SystemRoot"], r"System32\WindowsPowerShell\v1.0\powershell.exe")
r = subprocess.run([exe, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(folder / "t.ps1")], capture_output=True, text=True, timeout=200)
say(r.stdout + r.stderr)
r = subprocess.run("winget --version && winget show namazso.PawnIO --accept-source-agreements", shell=True, capture_output=True, text=True, timeout=200)
say(r.stdout[-1500:] + r.stderr[-500:])
