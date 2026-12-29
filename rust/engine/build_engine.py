# Joins the NOX functions, configs and the headless shim into engine.ps1
import base64, glob, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
src = root.parent / "v2"
parts = [pathlib.Path(f).read_text(encoding="utf-8-sig") for f in sorted(glob.glob(str(src / "functions" / "**" / "*.ps1"), recursive=True))]
parts.append((root / "engine" / "uninstall.ps1").read_text(encoding="utf-8-sig"))
parts.append((root / "engine" / "extra.ps1").read_text(encoding="utf-8-sig"))
parts.append((root / "engine" / "games.ps1").read_text(encoding="utf-8-sig"))
parts.append((root / "engine" / "sensors.ps1").read_text(encoding="utf-8-sig"))
parts.append((root / "engine" / "health.ps1").read_text(encoding="utf-8-sig"))
parts.append((root / "engine" / "shim.ps1").read_text(encoding="utf-8-sig"))
b64 = lambda p: base64.b64encode(p.read_text(encoding="utf-8-sig").encode()).decode()
parts.append("$script:noxConfigs = @{}")
for name in ["applications", "appx", "dns", "feature", "preset", "tweaks"]:
    parts.append(f'$script:noxConfigs["{name}"] = "{b64(src / "config" / (name + ".json"))}"')
parts.append(f'$script:noxAutounattend = "{b64(src / "tools" / "autounattend.xml")}"')
parts.append("Start-NoxEngine")
(root / "engine" / "engine.ps1").write_text("\n".join(parts), encoding="utf-8")
