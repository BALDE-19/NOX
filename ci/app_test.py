# Starts the real NOX.exe, clicks through its pages and keeps screenshots and the log.
import os, pathlib, shutil, subprocess, time
from playwright.sync_api import sync_playwright
root = pathlib.Path(__file__).resolve().parent.parent
res = root / "results"
report = open(res / "app.txt", "w", encoding="utf-8")
def say(text):
    print(text, flush=True); report.write(text + "\n"); report.flush()
env = dict(os.environ, WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=9222")
app = subprocess.Popen([str(root / "test" / "NOX.exe")], env=env)
try:
    with sync_playwright() as p:
        browser = None
        for _ in range(60):
            time.sleep(1)
            if app.poll() is not None: raise RuntimeError(f"NOX.exe exited with {app.returncode}")
            try: browser = p.chromium.connect_over_cdp("http://127.0.0.1:9222"); break
            except Exception: pass
        if not browser: raise RuntimeError("could not attach to the window")
        pages = []
        for _ in range(90):
            pages = [pg for c in browser.contexts for pg in c.pages]
            if pages: break
            time.sleep(1)
            browser = p.chromium.connect_over_cdp("http://127.0.0.1:9222")
        page = pages[0]
        page.wait_for_selector('#nav button[data-page="tasks"]')
        page.on("pageerror", lambda e: say(f"page error: {e}"))
        time.sleep(20)
        page.screenshot(path=str(res / "home.png"))
        for name in ["features", "tasks", "uninstall", "appx", "game", "tweaks", "install", "cleanup"]:
            page.click(f'#nav button[data-page="{name}"]'); time.sleep(12)
            page.screenshot(path=str(res / f"{name}.png"))
            say(f"{name}: {page.inner_text('#page')[:300]!r}")
        page.click('#nav button[data-page="cleanup"]'); time.sleep(1)
        page.click('#page button:has-text("فحص")')
        time.sleep(30)
        page.click('#page button:has-text("نظّف")'); time.sleep(30)
        page.screenshot(path=str(res / "scan.png"))
        page.click('#nav button[data-page="profiles"]'); time.sleep(3)
        page.click('#page button:has-text("افحص جهازي")'); time.sleep(20)
        page.screenshot(path=str(res / "profiles.png"))
        page.click('#nav button[data-page="storage"]'); time.sleep(1)
        page.click('#page button:has-text("افحص")'); time.sleep(20)
        page.screenshot(path=str(res / "storage.png"))
        page.click('#nav button[data-page="appx"]'); time.sleep(8)
        page.click('#page button:has-text("المحذوفة")'); time.sleep(1)
        page.screenshot(path=str(res / "appx_removed.png"))
        page.click('#nav button[data-page="game"]'); time.sleep(20)
        page.screenshot(path=str(res / "games.png"))
        say("game page: " + repr(page.inner_text("#page")[:600]))
        page.click('#nav button[data-page="tasks"]'); time.sleep(10)
        page.click('#page label.row >> nth=0', button="right"); time.sleep(1)
        page.screenshot(path=str(res / "menu.png"))
        say("menu: " + repr(page.inner_text("#ctx")))
        page.keyboard.press("Escape")
        page.click('#nav button[data-page="home"]'); time.sleep(8)
        page.screenshot(path=str(res / "temps.png"))
        page.click('#nav button[data-page="repair"]'); time.sleep(3)
        page.screenshot(path=str(res / "repair.png"))
        say("home: " + repr(page.inner_text("#page")[:400]))
        page.click('#lang'); time.sleep(2); page.screenshot(path=str(res / "english.png"))
        say("log panel: " + page.inner_text("#log")[-3000:])
except Exception as e:
    say(f"APP TEST FAILED: {e}")
finally:
    try:
        from PIL import ImageGrab
        ImageGrab.grab().save(res / "desktop.png")
    except Exception as e:
        say(f"no desktop picture: {e}")
    log = pathlib.Path(os.environ["LOCALAPPDATA"]) / "NOX" / "NOX-log.txt"
    if log.exists(): shutil.copy(log, res / "NOX-log.txt")
    else: say("no NOX-log.txt")
    subprocess.run(["taskkill", "/T", "/F", "/PID", str(app.pid)])
