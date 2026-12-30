# Builds ui/dist: compiled css, fonts, bundled data and icons. Nothing is loaded from the internet at run time.
import json, pathlib, shutil, subprocess, base64
here = pathlib.Path(__file__).resolve().parent
rust = here.parent / "rust"; v2 = here.parent / "v2"; ui = rust / "ui"; dist = ui / "dist"
(dist / "fonts").mkdir(parents=True, exist_ok=True); (dist / "icons").mkdir(exist_ok=True)
for f in ["index.html", "app.js"]: shutil.copy(ui / f, dist / f)

(here / "tailwind.config.js").write_text("""
module.exports = { content: ['%s/index.html', '%s/app.js'],
 theme: { extend: { colors: { surface: '#000000', 'surface-container-low': '#080808', 'surface-container': '#0E0E0E', 'surface-container-high': '#171717', 'on-surface-variant': '#B0B0B0', outline: '#595959', 'outline-variant': '#262626' },
  borderRadius: { sm: '6px', md: '14px', lg: '16px' } } } };
""" % (ui.as_posix(), ui.as_posix()))
faces = ""
for fam, pkg, subsets, weights in [("IBM Plex Sans Arabic", "ibm-plex-sans-arabic", ["arabic", "latin"], [400, 600, 700]), ("Source Code Pro", "source-code-pro", ["latin"], [500])]:
    for s in subsets:
        for w in weights:
            name = f"{pkg}-{s}-{w}-normal.woff2"
            shutil.copy(here / "node_modules/@fontsource" / pkg / "files" / name, dist / "fonts" / name)
            rng = "U+0600-06FF,U+0750-077F,U+FB50-FDFF,U+FE70-FEFF" if s == "arabic" else "U+0000-00FF,U+2000-206F,U+2190-21FF"
            faces += f"@font-face{{font-family:'{fam}';font-weight:{w};font-display:swap;src:url(fonts/{name}) format('woff2');unicode-range:{rng}}}\n"
subprocess.run(["npx", "tailwindcss", "-c", "tailwind.config.js", "-i", str(ui / "style.css"), "-o", str(dist / "app.css"), "--minify"], cwd=here, check=True, capture_output=True)
css = (dist / "app.css").read_text(); (dist / "app.css").write_text(faces + css)

load = lambda n: json.loads((v2 / "config" / f"{n}.json").read_text(encoding="utf-8-sig"))
names = ["dashboard","cleaning_services","build","tune","memory","sports_esports","monitor_heart","install_desktop","delete_sweep","apps","hard_drive","settings","update","album","radar","wand_stars","security","wifi","refresh","close","memory_alt","developer_board","deployed_code","folder","description","device_thermostat","gpp_maybe",
         "account_tree","alarm","flare","badge","battery_full","bedtime","block","bolt","bug_report","calculate","cancel","chat","checklist","cleaning_services","cloud_off","code","content_cut","dark_mode","delete","description","developer_board","devices","dns","dock_to_bottom","edit_note","error","feedback","folder_open","folder_shared","grid_view","groups","hard_drive","help","history","image","inventory_2","keyboard","lan","layers","local_shipping","location_on","lock","login","mail","medical_services","memory","mic","monitor","mouse","movie","movie_edit","music_note","newspaper","notifications","palette","partly_cloudy_day","photo_camera","playing_cards","public","record_voice_over","route","save","schedule","search","security","settings","manufacturing","shopping_bag","smart_toy","devices","sports_esports","stadia_controller","sticky_note_2","storefront","support_agent","swap_vert","terminal","tune","update","videogame_asset","visibility","visibility_off","widgets","window","work","timer","compare_arrows","usb"]
names = list(dict.fromkeys(names))
icons = {n: (here / f"node_modules/@material-symbols/svg-400/outlined/{n}.svg").read_text() for n in names}
data = dict(applications=load("applications"), tweaks=load("tweaks"), feature=load("feature"), appx=load("appx"), dns=load("dns"), preset=load("preset"), ar=load("lang"), icons=icons)
(dist / "data.js").write_text("window.NOX_DATA=" + json.dumps(data, ensure_ascii=False) + ";window.NOX_DATA.lang=window.NOX_LANG||'ar';", encoding="utf-8")

fallback = v2 / "config/icons"
missing = []
for key in data["applications"]:
    src = fallback / f"{key}.png"
    if not src.exists(): src = fallback / f"{key[len('WPFInstall'):]}.png"
    if src.exists(): shutil.copy(src, dist / "icons" / f"{key}.png")
    else: missing.append(key)
print("apps", len(data["applications"]), "without icon", missing)

# licence notices travel inside the exe
notice = (v2 / "LICENSE").read_text(encoding="utf-8-sig")
sdk = sorted(pathlib.Path.home().glob(".cargo/registry/src/*/webview2-com-sys-0.38.2/LICENSE*"))
notice += "\n\n" + "\n".join(p.read_text() for p in sdk) + "\nIncludes the Microsoft WebView2 loader, (c) Microsoft Corporation.\nFonts: IBM Plex Sans Arabic and Source Code Pro (SIL OFL 1.1). Icons: Material Symbols (Apache 2.0).\n"
(dist / "LICENSE.txt").write_text(notice, encoding="utf-8")
# the list of files the exe embeds
files = sorted(p for p in dist.rglob("*") if p.is_file())
rows = "".join(f'    ("{p.relative_to(dist).as_posix()}", include_bytes!(r"{p.resolve()}")),\n' for p in files)
(rust / "src" / "assets.rs").write_text(f"pub static ASSETS: &[(&str, &[u8])] = &[\n{rows}];\n")
print(sum(p.stat().st_size for p in files) // 1024, "KB")
