"use strict";
// Everything that comes from the computer (names, paths, messages) is inserted with textContent only.
const D = window.NOX_DATA;               // configs, translations and icons, generated at build time
const $ = (id) => document.getElementById(id);
const S = { lang: D.lang === "en" ? "en" : "ar", page: "home", manager: "Winget", busy: false, live: {}, stat: null, defender: null,
  sel: { apps: new Set(), tweaks: new Set(), appx: new Set(), features: new Set(), clean: new Set(["Temp", "Update", "Reports", "Thumbs", "Shader"]), tasks: new Set(), files: new Set(), bg: new Set(), dup: new Set() },
  cache: {}, filter: {}, log: [], junk: "", gameOn: false, iso: null, showIp: false };

const T = (en, ar) => (S.lang === "en" ? en : ar);
const tr = (text) => (S.lang === "en" ? text : D.ar[text] || text);
const desc = (text) => { const lines = String(text || "").split("\n"); return S.lang === "ar" ? lines[0] : lines.slice(1).join(" ") || lines[0]; };

function el(tag, attrs, ...kids) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (k === "class") node.className = v;
    else if (k.startsWith("on")) node.addEventListener(k.slice(2), v);
    else if (v === true) node.setAttribute(k, "");
    else if (v !== false && v != null) node.setAttribute(k, v);
  }
  for (const kid of kids.flat(Infinity)) if (kid != null && kid !== false) node.append(kid);
  return node;
}
function icon(name) {
  const box = el("span", { class: "inline-flex" });
  box.innerHTML = D.icons[name] || D.icons.apps;   // bundled SVG only
  box.firstChild.classList.add("ico");
  return box;
}
const post = (message) => window.ipc && window.ipc.postMessage(JSON.stringify(message));

// ------------------------------------------------------------------ engine
// "j" runs the changes one at a time, "q" only reads so lists stay quick while a job runs
const query = (cmd, extra) => post({ worker: "q", payload: { cmd, lang: S.lang, manager: S.manager, ...extra } });
function job(cmd, extra, after) {
  if (S.busy) { redraw(S.page); say(T("Wait for the current job to finish, or press Stop.", "استنى العملية الحالية تخلص، أو اكبس إيقاف.")); return; }
  S.busy = true; S.after = after || null;
  progress(T("Starting...", "جاري البدء..."), -1);
  post({ worker: "j", payload: { cmd, lang: S.lang, manager: S.manager, ...extra } });
}
function progress(text, percent) {
  if (text) $("status").textContent = text;
  const bar = $("bar");
  bar.classList.toggle("indeterminate", percent < 0);
  if (percent >= 0) bar.style.width = percent + "%";
  $("stop").classList.toggle("hidden", !S.busy);
}
function say(line) {
  S.log.push(line); if (S.log.length > 600) S.log.shift();
  $("log").textContent = S.log.join("\n"); $("log").scrollTop = $("log").scrollHeight;
  $("status").textContent = line;
}
function modal(title, text, ask, answer) {
  $("modalTitle").textContent = title; $("modalText").textContent = text;
  $("modalNo").classList.toggle("hidden", !ask);
  $("modalNo").textContent = T("Cancel", "إلغاء");
  $("modalYes").textContent = ask ? T("Yes, continue", "آه، كمّل") : T("OK", "تمام");
  const close = (yes) => { $("modal").classList.replace("flex", "hidden"); if (answer) answer(yes); };
  $("modalYes").onclick = () => close(true); $("modalNo").onclick = () => close(false);
  $("modal").classList.replace("hidden", "flex");
  (ask ? $("modalNo") : $("modalYes")).focus();
}

// interface mistakes also reach the log file
window.addEventListener("error", (e) => post({ host: "error", text: `${e.message} (${e.lineno}:${e.colno})` }));
window.addEventListener("unhandledrejection", (e) => post({ host: "error", text: String(e.reason) }));

window.nox = {
  on(worker, m) {
    if (m.t === "err") { return; }
    switch (m.t) {
      case "log": say(m.line); break;
      case "progress": if (worker === "j") progress(m.status, m.percent); break;
      case "ask": modal(m.title, m.message, true, (yes) => post({ worker, payload: { answer: yes ? "Yes" : "No" } })); break;
      case "msg": modal(m.title, m.message, false); break;
      case "done":
        if (worker !== "j") break;
        S.busy = false; progress(m.ok ? T("Done.", "خلص.") : T("Finished with errors, open the log.", "خلص مع أخطاء، افتح السجل."), 100);
        if (S.after) S.after(); S.after = null; break;
      case "static": S.stat = m.data; S.defender = m.defender; redraw("home"); break;
      case "game": S.gameOn = m.on; document.body.classList.toggle("still", m.on); redraw("game"); break;
      case "overlay": S.overlayOff = m.off; redraw("game"); break;
      case "scale": S.scaleOn = m.on; redraw("game"); break;
      case "startup": S.cache.startup = m.rows; redraw("game"); break;
      case "tasks": S.cache.tasks = m.rows; redraw("tasks"); break;
      case "apps": S.cache.apps = m.rows; redraw("uninstall"); break;
      case "leftovers": S.sel.left = new Set(m.rows.map((r) => r.id)); S.left = m; go("uninstall"); break;
      case "purged": S.left = null; redraw("uninstall"); query("apps.list"); break;
      case "files": S.cache.files = m; S.sel.files = new Set(); redraw("storage"); break;
      case "advice": S.advice = m; redraw("profiles"); break;
      case "profile": S.profile = m.active; redraw("profiles"); break;
      case "library": S.cache.library = m; redraw("game"); break;
      case "temps": tempsAsked = 0; S.temps = m; if (S.page === "home") { redraw("home"); } break;
      case "defender": S.defender2 = m; S.defender = m.on; if (S.page === "repair") redraw("repair"); break;
      case "driverbackup": S.driverBackup = m; if (S.page === "repair") redraw("repair"); break;
      case "duplicates": S.dup = m; S.sel.dup = new Set(m.groups.flatMap((g) => g.files.filter((f) => !f.keep).map((f) => f.id))); redraw("storage"); break;
      case "autoclean": S.autoClean = m; if (S.page === "cleanup") redraw("cleanup"); break;
      case "space": S.cache.space = m.rows; redraw("storage"); break;
      case "tweaks": S.cache.tweaks = m; redraw("tweaks"); break;
      case "appx": S.cache.appx = m; redraw("appx"); break;
      case "selected": S.sel[m.group] = new Set(m.ids); redraw(m.group === "apps" ? "install" : "tweaks"); break;
      case "imported":
        for (const group of ["apps", "tweaks", "appx"]) {
          const known = group === "apps" ? D.applications : group === "tweaks" ? D.tweaks : D.appx;
          S.sel[group] = new Set(m.ids.filter((id) => known[id]));
        }
        redraw(S.page); break;
      case "iso": S.iso = m; redraw("iso"); break;
      case "score": S.score = m; if (S.page === "home") redraw("home"); break;
      case "battery": S.battery = m; if (S.page === "profiles") redraw("profiles"); break;
      case "privacy_done": if (S.page === "cleanup") redraw("cleanup"); break;
      case "focus": S.focus = m; if (S.page === "cleanup") redraw("cleanup"); break;
      case "compare": S.compare = m; redraw("home"); break;
      case "drives": S.drives = m; if (S.page === "storage") redraw("storage"); break;
      case "drivescan": S.driveScan = m; if (S.page === "storage") redraw("storage"); break;
    }
  },
  live(data) { S.live = data; if (S.page === "home") liveUpdate(); },
  silent() { say(T("The engine is not answering. Press \"Log file\" and send it.", "المحرك ما عم يرد. اكبس \"ملف السجل\" وابعته.")); openLog(true); },
  died(worker) { if (worker === "q") say(T("The engine stopped while reading. Press \"Log file\".", "المحرك وقف وهو بيقرأ. اكبس \"ملف السجل\".")); if (worker === "j") { S.busy = false; progress(T("The engine stopped. It restarts with the next action.", "المحرك وقف. بيرجع يشتغل مع أول عملية."), 0); } },
  hidden(on) { S.away = on; document.body.classList.toggle("still", on || S.gameOn); }
};

// ------------------------------------------------------------------ building blocks
const head = (title, note, ...actions) => el("div", { class: "flex flex-wrap items-center gap-3 mb-4" },
  el("div", { class: "me-auto" }, el("h1", { class: "text-2xl font-bold" }, title), note ? el("p", { class: "muted mt-1" }, note) : null), actions);
const btn = (label, onclick, main, name) => el("button", { type: "button", class: main ? "btn-main !py-2" : "btn", onclick }, name ? icon(name) : null, label);
const grid = (cols, ...kids) => el("div", { class: "grid gap-3 " + cols }, kids);
const action = (name, title, note, run) => el("button", { type: "button", class: "card text-start flex items-start gap-3", onclick: run },
  icon(name), el("span", {}, el("span", { class: "block font-semibold text-sm" }, title), note ? el("span", { class: "block muted mt-1" }, note) : null));
function check(set, id, ...content) {
  const box = el("input", { type: "checkbox", onchange: (e) => { e.target.checked ? set.add(id) : set.delete(id); e.target.closest("label").classList.toggle("sel", e.target.checked); } });
  box.checked = set.has(id);
  return el("label", { class: "row cursor-pointer" + (set.has(id) ? " sel" : "") }, box, content);
}
const two = (title, note) => el("span", { class: "min-w-0 me-auto" }, el("span", { class: "block text-sm font-semibold truncate", dir: "auto" }, title), note ? el("span", { class: "block muted", dir: "auto" }, note) : null);
const picture = (src, name) => (src ? el("img", { class: "pic", src, alt: "", loading: "lazy" }) : icon(name || "apps"));
function search(key, redrawList) {
  const input = el("input", { type: "text", class: "w-full mb-3", placeholder: T("Search...", "بحث..."), "aria-label": T("Search", "بحث") });
  input.value = S.filter[key] || "";
  let wait;
  input.addEventListener("input", () => { S.filter[key] = input.value; clearTimeout(wait); wait = setTimeout(redrawList, 180); });
  return input;
}
const matches = (key, text) => !S.filter[key] || String(text).toLowerCase().includes(S.filter[key].toLowerCase());
const loading = () => el("p", { class: "muted p-4" }, T("Reading from your PC...", "جاري القراءة من جهازك..."));
function listPage(key, make) {
  const box = el("div", { class: "flex flex-col gap-2" });
  const fill = () => box.replaceChildren(...make());
  fill();
  return [search(key, fill), box];
}

// ------------------------------------------------------------------ pictures
const APPX = {"WPFAppxMicrosoft_WindowsFeedbackHub": ["feedback", "إرسال الملاحظات لمايكروسوفت"], "WPFAppxMicrosoft_GetHelp": ["help", "مساعدة ودعم مايكروسوفت"], "WPFAppxMicrosoft_OutlookForWindows": ["mail", "البريد والتقويم"], "WPFAppxMSTeams": ["groups", "محادثات واجتماعات"], "WPFAppxClipchamp_Clipchamp": ["movie_edit", "تعديل الفيديو"], "WPFAppxMicrosoft_MicrosoftOfficeHub": ["work", "مدخل تطبيقات أوفيس"], "WPFAppxMicrosoft_ZuneMusic": ["music_note", "مشغل الصوت والفيديو"], "WPFAppxMicrosoft_BingSearch": ["search", "بحث Bing"], "WPFAppxMicrosoftCorporationII_QuickAssist": ["support_agent", "مساعدة عن بُعد"], "WPFAppxMicrosoft_WindowsDevHome": ["code", "أدوات المبرمجين"], "WPFAppxMicrosoft_WindowsCrossDevice": ["devices", "ربط الموبايل"], "WPFAppxMicrosoft_Todos": ["checklist", "قائمة المهام"], "WPFAppxMicrosoft_PowerAutomateDesktop": ["account_tree", "أتمتة المهام"], "WPFAppxMicrosoft_YourPhone": ["devices", "ربط التلفون"], "WPFAppxMicrosoft_MicrosoftStickyNotes": ["sticky_note_2", "ملاحظات لاصقة"], "WPFAppxMicrosoft_WindowsSoundRecorder": ["mic", "مسجل الصوت"], "WPFAppxMicrosoft_WindowsAlarms": ["alarm", "الساعة والمنبه"], "WPFAppxMicrosoft_Paint": ["palette", "الرسام"], "WPFAppxMicrosoft_WindowsNotepad": ["edit_note", "المفكرة"], "WPFAppxMicrosoft_ScreenSketch": ["content_cut", "أداة القص"], "WPFAppxMicrosoft_Copilot": ["smart_toy", "المساعد الذكي"], "WPFAppxMicrosoft_WindowsCalculator": ["calculate", "الآلة الحاسبة"], "WPFAppxMicrosoft_WindowsCamera": ["photo_camera", "الكاميرا"], "WPFAppxMicrosoft_WindowsPhotos": ["image", "الصور"], "WPFAppxMicrosoft_BingNews": ["newspaper", "الأخبار"], "WPFAppxMicrosoft_BingWeather": ["partly_cloudy_day", "الطقس"], "WPFAppxMicrosoft_GamingApp": ["stadia_controller", "تطبيق Xbox"], "WPFAppxMicrosoft_XboxGamingOverlay": ["videogame_asset", "شريط الألعاب"], "WPFAppxMicrosoft_XboxIdentityProvider": ["badge", "تسجيل دخول Xbox (لازم لبعض الألعاب)"], "WPFAppxMicrosoft_XboxSpeechToTextOverlay": ["record_voice_over", "تحويل كلام اللاعبين لنص"], "WPFAppxMicrosoft_Xbox_TCUI": ["chat", "محادثة Xbox داخل الألعاب"], "WPFAppxMicrosoft_StartExperiencesApp": ["window", "محتوى قائمة ابدأ"], "WPFAppxMicrosoft_MicrosoftSolitaireCollection": ["playing_cards", "ألعاب الورق"], "WPFAppxMicrosoft_ZuneVideo": ["movie", "أفلام وتلفزيون"]};
const PICS = [["activity", "history"], ["hibern", "bedtime"], ["widget", "widgets"], ["start menu", "window"], ["store", "storefront"], ["location", "location_on"], ["service", "manufacturing"], ["svchost", "memory"], ["brave", "public"], ["edge", "public"], ["rdp", "devices"], ["consumer", "shopping_bag"], ["telemetry", "visibility_off"], ["delivery", "local_shipping"], ["bitlocker", "lock"], ["utc", "schedule"], ["time", "schedule"], ["onedrive", "cloud_off"], ["gallery", "image"], ["visual", "flare"], ["reserved", "hard_drive"], ["restore", "history"], ["end task", "cancel"], ["storage sense", "hard_drive"], [" ai", "smart_toy"], ["wpbt", "developer_board"], ["companion", "devices"], ["razer", "mouse"], ["logitech", "mouse"], ["notification", "notifications"], ["adobe", "block"], ["right-click", "mouse"], ["cleanup", "cleaning_services"], ["temporary", "delete"], ["ipv", "lan"], ["teredo", "lan"], ["search", "search"], ["background", "layers"], ["explorer", "folder_open"], ["folder", "folder_open"], ["bsod", "error"], ["battery", "battery_full"], ["dark", "dark_mode"], ["extension", "description"], ["hidden", "visibility"], ["logon", "login"], ["login", "login"], ["outlook", "mail"], ["scrollbar", "swap_vert"], ["multiplane", "monitor"], ["mouse", "mouse"], ["num lock", "keyboard"], ["snapping", "grid_view"], ["sleep", "bedtime"], ["settings home", "settings"], ["lock", "lock"], ["sticky", "keyboard"], ["taskbar", "dock_to_bottom"], ["task view", "grid_view"], ["game", "sports_esports"], ["long path", "route"], ["dns", "dns"], ["o&o", "security"], ["ultimate", "bolt"], ["performance", "bolt"], [".net", "code"], ["ntp", "schedule"], ["hyper", "dns"], ["media", "music_note"], ["wsl", "terminal"], ["nfs", "folder_shared"], ["registry", "save"], ["recovery", "medical_services"], ["sandbox", "inventory_2"], ["ssh", "terminal"], ["browser", "public"], ["discord", "chat"], ["recycle", "delete"], ["shader", "memory"], ["thumbnail", "image"], ["crash", "bug_report"], ["update", "update"], ["component", "widgets"], ["windows.old", "history"], ["temp", "delete"]];
const picFor = (text) => { const t = " " + String(text).toLowerCase(); const hit = PICS.find(([word]) => t.includes(word)); return hit ? hit[1] : "tune"; };
const chip = (name) => el("span", { class: "chip" }, icon(name));

// ------------------------------------------------------------------ dashboard
const ltr = (text) => "\u2066" + text + "\u2069";   // keeps numbers and units in order inside Arabic
const gb = (bytes) => ltr((bytes / 1073741824).toFixed(1) + " GB");
const rate = (b) => ltr(b >= 1048576 ? (b / 1048576).toFixed(1) + " MB/s" : Math.round((b || 0) / 1024) + " KB/s");
function ring(id, size) {
  const box = el("div", { class: "relative flex items-center justify-center shrink-0", style: `width:${size}px;height:${size}px` });
  box.innerHTML = `<svg width="${size}" height="${size}" viewBox="0 0 72 72" aria-hidden="true"><circle cx="36" cy="36" r="30" fill="none" stroke="#262626" stroke-width="4.5"/><circle id="${id}Ring" class="ring" cx="36" cy="36" r="30" fill="none" stroke="#fff" stroke-width="4.5" stroke-linecap="round" stroke-dasharray="188.5" stroke-dashoffset="188.5"/></svg>`;
  box.append(el("span", { id: id + "Pct", class: "absolute text-sm font-semibold", dir: "ltr" }, "-"));
  return box;
}
function setRing(id, pct) {
  if (!$(id + "Ring")) return;
  const known = pct != null && !Number.isNaN(pct);
  $(id + "Ring").setAttribute("stroke-dashoffset", known ? 188.5 * (1 - Math.min(100, pct) / 100) : 188.5);
  $(id + "Pct").textContent = known ? Math.round(pct) + "%" : "-";
}
const setText = (id, text) => { if ($(id)) $(id).textContent = text; };
function statCard(id, name, title, delay) {
  return el("article", { class: "card enter flex flex-col gap-3 " + (id === "gpu" || id === "net" ? "col-span-3" : "col-span-3 xl:col-span-2"), style: `animation-delay:${delay}ms` },
    el("header", { class: "flex items-center gap-2" }, icon(name), el("h2", { class: "font-semibold text-sm me-auto" }, title), el("span", { id: id + "Tag", class: "muted", dir: "ltr" })),
    el("div", { class: "flex items-center gap-3" }, ring(id, 64), el("div", { class: "min-w-0 ms-auto text-end" }, el("div", { id: id + "Big", class: "font-semibold truncate", dir: "ltr" }, "-"), el("div", { id: id + "Small", class: "muted" }))),
    el("footer", { class: "flex justify-between gap-2 pt-2 border-t border-outline-variant muted" }, el("span", { id: id + "FootL" }), el("span", { id: id + "FootR", class: "text-white", dir: "ltr" })));
}
function liveUpdate() {
  const L = S.live, s = S.stat || {};
  if (L.ramTotal) {
    setRing("ram", (100 * L.ramUsed) / L.ramTotal); setText("ramBig", gb(L.ramUsed)); setText("ramSmall", T("of ", "من أصل ") + gb(L.ramTotal));
  }
  if (L.diskTotal) {
    const used = L.diskTotal - L.diskFree;
    setRing("disk", (100 * used) / L.diskTotal); setText("diskBig", gb(used)); setText("diskSmall", T("of ", "من أصل ") + gb(L.diskTotal));
    setText("diskFootR", gb(L.diskFree));
  }
  setRing("cpu", L.cpu); setText("cpuFootR", s.CpuCores || "-");
  setRing("gpu", L.gpu != null ? L.gpu : s.GpuUse); setText("gpuFootR", L.gpuTemp != null ? L.gpuTemp + " °C" : "-");
  showTemps();
  setText("netBig", "↓ " + rate(L.down)); setText("netSmall", "↑ " + rate(L.up));
  setRing("net", null); setText("netPct", L.connected ? "ON" : "OFF");
  setText("netFootR", S.showIp ? L.ip || "-" : "••••••••");
  if (L.uptime != null) setText("uptime", Math.floor(L.uptime / 3600) + T("h ", " س ") + Math.floor((L.uptime % 3600) / 60) + T("m", " د"));
}
const degrees = (t) => (t == null ? "-" : ltr(t + " °C"));
function showTemps() {
  const t = S.temps || {}, gpu = t.gpu != null ? t.gpu : S.live.gpuTemp;
  for (const [id, value] of [["tempCpu", t.cpu], ["tempGpu", gpu]]) {
    setText(id, degrees(value));
    const note = $(id + "Note");
    if (note) note.textContent = value == null ? "" : value >= 85 ? T("Hot", "حامي") : value >= 70 ? T("Warm", "دافي") : T("Normal", "طبيعي");
  }
}
// asks only while the dashboard is in front, and never twice before an answer
let tempsAsked = 0;
setInterval(() => {
  const state = S.temps && S.temps.state;
  if (S.page !== "home" || document.hidden || S.away || state === "missing" || Date.now() - tempsAsked < 20000) return;
  tempsAsked = Date.now();
  query("temps.read");
}, 4000);
function tempCard() {
  const state = S.temps && S.temps.state;
  const one = (id, label) => el("div", { class: "flex-1 text-center" }, el("p", { class: "muted" }, label), el("p", { id, class: "text-3xl font-bold my-1" }, "-"), el("p", { id: id + "Note", class: "muted" }));
  return el("section", { class: "card mb-4" },
    el("div", { class: "flex flex-wrap items-center gap-3 mb-2" }, chip("device_thermostat"), el("h2", { class: "font-semibold me-auto" }, T("Temperatures", "الحرارة")),
      state === "missing" || state === "nodriver" ? btn(T("Enable processor temperature", "شغّل قراءة حرارة المعالج"), () => job("temps.enable"), true) : null),
    el("div", { class: "flex gap-4" }, one("tempCpu", T("Processor", "المعالج")), one("tempGpu", T("Graphics card", "كرت الشاشة"))));
}
function scoreCard() {
  const sc = S.score;
  const history = (sc && sc.history) || [];
  const points = history.map((h) => h.score);
  const path = points.length > 1 ? points.map((v, i) => `${(i / (points.length - 1)) * 100},${40 - (v / 100) * 36}`).join(" ") : "";
  return el("section", { class: "card enter !p-5 mb-4 flex flex-wrap items-center gap-4" },
    ring("score", 64),
    el("div", { class: "min-w-0" },
      el("p", { class: "font-semibold" }, T("NOX Score", "نقطة NOX")),
      el("p", { class: "muted" }, T("How healthy your PC looks right now.", "وضع جهازك الصحي هسا."))),
    points.length > 1 ? (() => { const box = el("div", { class: "ms-auto" }); box.innerHTML = `<svg width="120" height="40" viewBox="0 0 100 40"><polyline points="${path}" fill="none" stroke="#fff" stroke-width="2"/></svg>`; return box; })() : null,
    S.compare ? el("p", { class: "muted w-full" }, T(`Last cleanup: ${S.compare.before.score} → ${S.compare.after.score}`, `آخر تنظيف: ${S.compare.before.score} ← ${S.compare.after.score}`)) : null,
    btn(T("Clean + compare", "نظّف وقارن"), () => job("clean.compare", { ids: [...S.sel.clean] }), false, "compare_arrows"),
    btn(T("Refresh", "حدّث"), () => query("score.get"), false, "refresh"));
}
function pageHome() {
  const s = S.stat || {};
  if (!S._scoreAsked) { S._scoreAsked = true; query("score.get"); }
  const quick = (label, value, id) => el("div", { class: "flex justify-between items-center px-3 py-2 rounded-md border border-outline-variant bg-surface-container-low" }, el("span", { class: "muted" }, label), el("span", { id, class: "text-sm" }, value));
  const banner = el("section", { class: "card enter !p-6 mb-4" },
    el("div", { class: "flex flex-wrap items-center gap-4" },
      el("div", { class: "me-auto" }, el("h1", { class: "text-2xl font-bold" }, T("Your PC at a glance", "جهازك بنظرة وحدة")),
        el("p", { class: "muted mt-1" }, (s.User ? ltr(s.User + " @ " + s.Computer) + "  •  " : "") + T("Check first, then clean.", "افحص أول وبعدين نظّف."))),
      btn(T("Scan junk", "افحص الملفات الزايدة"), () => job("clean", { ids: [...S.sel.clean], measure: true }), false, "radar"),
      el("button", { type: "button", class: "btn-main pulse-glow text-lg !px-8", onclick: () => job("clean", { ids: [...S.sel.clean], measure: false }) }, icon("wand_stars"), T("Clean now", "نظّف الآن"))),
    el("div", { class: "grid grid-cols-2 xl:grid-cols-4 gap-3 pt-4 mt-4 border-t border-outline-variant" },
      quick(T("Microsoft Defender", "حماية Defender"), S.defender == null ? "-" : S.defender ? T("On", "شغالة") : T("Off", "مطفية")),
      quick(T("Game Mode", "وضع الألعاب"), S.gameOn ? T("On", "شغال") : T("Off", "مطفي")),
      quick(T("Uptime", "شغال من"), "-", "uptime"),
      el("button", { type: "button", class: "btn", onclick: () => job("full") }, icon("build"), T("Full care", "صيانة شاملة"))));
  const cards = grid("grid-cols-6", statCard("disk", "hard_drive", T("Storage", "التخزين"), 80), statCard("ram", "memory_alt", T("Memory", "الرام"), 120),
    statCard("cpu", "developer_board", T("Processor", "المعالج"), 160), statCard("gpu", "deployed_code", T("Graphics", "كرت الشاشة"), 200), statCard("net", "wifi", T("Network", "الشبكة"), 240));
  queueMicrotask(() => {
    setText("diskTag", s.DiskKind || ""); setText("diskFootL", T("Free", "الفاضي"));
    setText("ramTag", [s.RamType, s.RamSpeed ? s.RamSpeed + " MHz" : ""].filter(Boolean).join(" • "));
    setText("ramFootL", T("Slots", "المنافذ")); setText("ramFootR", s.RamSlots ? s.RamUsedSlots + " / " + s.RamSlots : "-");
    setText("cpuBig", s.CpuName || "-"); setText("cpuFootL", T("Cores / threads", "الأنوية / الخيوط"));
    setText("gpuBig", s.GpuName || "-"); setText("gpuSmall", s.GpuDriver ? T("Driver ", "تعريف ") + s.GpuDriver : ""); setText("gpuFootL", T("Temperature", "الحرارة"));
    setText("netTag", [s.NetKind, s.NetSpeed, s.Ping != null ? s.Ping + " ms" : ""].filter(Boolean).join(" • "));
    if ($("netFootL")) $("netFootL").replaceChildren(el("button", { type: "button", class: "hover:text-white underline", onclick: () => { S.showIp = !S.showIp; liveUpdate(); } }, T("Show / hide IP", "إظهار / إخفاء IP")));
    liveUpdate();
    if (S.score) setRing("score", S.score.score);
  });
  return [banner, scoreCard(), tempCard(), cards];
}

// ------------------------------------------------------------------ pages
function pageCleanup() {
  const names = [["Temp", "Temporary files", "الملفات المؤقتة"], ["Update", "Windows Update cache", "كاش تحديثات ويندوز"], ["Reports", "Crash reports and dumps", "تقارير وملفات الأعطال"],
    ["Thumbs", "Thumbnail and icon cache", "كاش الصور المصغرة والأيقونات"], ["Shader", "Graphics shader cache", "كاش Shader لكرت الشاشة"], ["Browsers", "Browser cache", "كاش المتصفحات"],
    ["Apps", "Discord, Steam, Teams, Spotify cache", "كاش Discord و Steam و Teams و Spotify"], ["Bin", "Recycle Bin", "سلة المحذوفات"], ["Components", "Old Windows components", "مكونات ويندوز القديمة"], ["WindowsOld", "Windows.old folder", "مجلد Windows.old"]];
  return [head(T("Cleanup", "التنظيف"), T("Scan shows the size first.", "الفحص بيفرجيك الحجم قبل الحذف."),
    btn(T("Scan", "فحص"), () => job("clean", { ids: [...S.sel.clean], measure: true }), false, "radar"),
    btn(T("Clean", "نظّف"), () => job("clean", { ids: [...S.sel.clean], measure: false }), true, "cleaning_services")),
    el("section", { class: "card mb-4 flex flex-wrap items-center gap-3" }, chip("schedule"),
      el("div", { class: "me-auto" }, el("p", { class: "font-semibold" }, T("Weekly automatic cleanup", "تنظيف أسبوعي تلقائي")),
        el("p", { class: "muted" }, T("Cleans temp files, update cache and shader cache every Sunday at 3 AM, with no window.", "بينظّف الملفات المؤقتة وكاش التحديثات وكاش Shader كل أحد الساعة 3 فجرًا، من غير ما يفتح نافذة."))),
      (() => { const box = el("input", { type: "checkbox", class: "switch", "aria-label": T("Weekly automatic cleanup", "تنظيف أسبوعي تلقائي"), onchange: (e) => job("autoclean.toggle", { on: e.target.checked }, () => query("autoclean.status")) }); box.checked = !!(S.autoClean && S.autoClean.on); return box; })()),
    el("section", { class: "card mb-4 flex flex-wrap items-center gap-3" }, chip("visibility_off"),
      el("div", { class: "me-auto" }, el("p", { class: "font-semibold" }, T("Privacy cleaner", "منظّف الخصوصية")),
        el("p", { class: "muted" }, T("Clears recent files, jump lists, clipboard and search/run history.", "بيمسح الملفات الأخيرة وJump Lists والكليبورد وسجل البحث والتشغيل."))),
      btn(T("Clean privacy traces", "نظّف آثار الخصوصية"), () => job("privacy.clean"), false, "visibility_off")),
    focusCard(),
    grid("grid-cols-1 lg:grid-cols-2", names.map(([id, en, ar]) => check(S.sel.clean, id, chip(picFor(en)), two(T(en, ar)))))];
}
function focusCard() {
  const on = S.focus && S.focus.on;
  let minutes = 25;
  return el("section", { class: "card mb-4 flex flex-wrap items-center gap-3" }, chip("timer"),
    el("div", { class: "me-auto" }, el("p", { class: "font-semibold" }, T("Focus / study mode", "وضع تركيز/مذاكرة")),
      el("p", { class: "muted" }, T("Mutes notifications for a while and closes apps you pick.", "بتكتم الإشعارات لفترة وتسكّر برامج بتحددها."))),
    on ? btn(T("Stop focus mode", "وقّف وضع التركيز"), () => job("focus.stop")) :
      [el("input", { type: "number", min: 5, max: 180, value: 25, style: "width:70px", "aria-label": T("Minutes", "دقايق"), onchange: (e) => (minutes = +e.target.value || 25) }),
       btn(T("Start", "ابدأ"), () => job("focus.start", { minutes, apps: [] }), true, "timer")]);
}
function featureItems(category) { return Object.entries(D.feature).filter(([, v]) => v.category === category); }
function defenderCard() {
  const d = S.defender2;
  if (!d) return el("p", { class: "muted mb-4" }, loading().textContent);
  if (!d.known) return el("p", { class: "muted mb-4" }, T("Microsoft Defender is not on this PC.", "Microsoft Defender مش موجود على جهازك."));
  const toggle = (on, restart, permanent) => job("defender.toggle", { on, restart, permanent }, () => query("defender.status"));
  const state = d.permanent ? T("(off completely)", "(مطفية تماماً)") : d.on ? T("(on)", "(شغالة)") : T("(off)", "(مطفية)");
  const info = el("div", { class: "me-auto" },
    el("p", { class: "font-semibold" }, T("Real-time protection", "الحماية الفورية"), "  ", state),
    el("p", { class: "muted" }, d.tamper ? T("Tamper Protection is on: turning it off from here is blocked.", "Tamper Protection شغالة: تطفيتها من هون محظور.") : T("Switch it off only for a program that needs it, and remember to turn it back on.", "طفّيها بس لبرنامج محتاج هيك، وما تنسى ترجعها.")));
  const action = (d.on && !d.permanent)
    ? [btn(T("Turn off until restart", "أطفي لحد إعادة التشغيل"), () => toggle(false, true, false)),
       btn(T("Turn off", "أطفي"), () => toggle(false, false, false)),
       btn(T("Turn off completely", "أطفي تماماً"), () => toggle(false, false, true))]
    : btn(T("Turn on", "شغّل"), () => toggle(true, false, false), true);
  return el("div", { class: "card mb-4 flex flex-wrap items-center gap-3" }, chip(d.on ? "security" : "gpp_maybe"), info, action);
}
function pageRepair() {
  const fixes = featureItems("Fixes").filter(([id]) => !["WPFPanelDISM", "WPFFixesNetwork", "WPFFixesUpdate"].includes(id));
  return [head(T("Repair and protection", "الإصلاح والحماية")),
    el("h2", { class: "font-semibold mb-2" }, T("Viruses (Microsoft Defender)", "الفيروسات (Microsoft Defender)")),
    defenderCard(),
    grid("grid-cols-1 lg:grid-cols-3 mb-5",
      action("security", T("Quick scan and remove", "فحص سريع وحذف"), "", () => job("security", { mode: "quick" })),
      action("security", T("Full scan and remove", "فحص كامل وحذف"), T("Can take hours", "ممكن ياخذ ساعات"), () => job("security", { mode: "full" })),
      action("security", T("Offline scan", "فحص قبل الإقلاع"), T("Restarts the PC", "بيعيد تشغيل الجهاز"), () => job("security", { mode: "offline" }))),
    el("h2", { class: "font-semibold mb-2" }, T("Windows", "ويندوز")),
    grid("grid-cols-1 lg:grid-cols-3",
      action("build", T("Repair Windows", "إصلاح ويندوز"), "CHKDSK + DISM + SFC", () => job("repair")),
      action("apps", T("Install missing libraries", "نزّل الملفات الناقصة"), "VC++ • .NET • DirectX", () => job("runtimes")),
      action("wifi", T("Reset network", "إعادة ضبط الشبكة"), "", () => job("network")),
      action("update", T("Fix Windows Update", "إصلاح تحديثات ويندوز"), "", () => job("updatefix")),
      action("refresh", T("Restore point", "نقطة استعادة"), "", () => job("restorepoint")),
      action("refresh", T("Reset this PC", "إعادة ضبط الجهاز"), T("Official Windows reset", "أداة ويندوز الرسمية"), () => job("reset")),
      action("save", T("Back up drivers", "نسخ التعريفات احتياطي"), S.driverBackup && S.driverBackup.count ? T(S.driverBackup.count + " saved", S.driverBackup.count + " محفوظ") : T("Before you reformat", "قبل الفورمات"), () => job("drivers.backup", {}, () => query("drivers.status"))),
      action("history", T("Restore drivers", "استرجاع التعريفات"), T("After a fresh Windows install", "بعد تركيب ويندوز جديد"), () => job("drivers.restore")),
      fixes.map(([id, v]) => action(picFor(v.Content), tr(v.Content), desc(v.Description), () => job("feature", { id }))))];
}
function pageTweaks() {
  const state = S.cache.tweaks || { toggles: {}, combos: {} };
  // essentials first, the risky group last
  const rank = (name) => ["Essential", "Customize", "Performance", "Advanced"].findIndex((word) => name.includes(word));
  const all = [...new Set(Object.values(D.tweaks).map((v) => v.category))].sort((x, y) => rank(x) - rank(y));
  const group = all.includes(S.group) ? S.group : all[0];

  const refresh = () => query("tweaks.state");
  // a search looks through every group
  const make = () => (S.filter.tweaks ? all : [group]).flatMap((category) => {
    const items = Object.entries(D.tweaks).filter(([id, v]) => v.category === category && id !== "WPFchangedns" && matches("tweaks", tr(v.Content) + " " + v.Content));
    if (!items.length) return [];
    return [el("h2", { class: "font-semibold mt-3" }, tr(category.replace("z__", ""))), grid("grid-cols-1 xl:grid-cols-2", items.map(([id, v]) => {
      const pic = chip(picFor(v.Content));
      const text = two(tr(v.Content), desc(v.Description));
      if (v.Type === "Toggle") {
        const box = el("input", { type: "checkbox", class: "switch", "aria-label": tr(v.Content), onchange: (e) => job("toggle", { id, on: e.target.checked }, refresh) });
        box.checked = !!state.toggles[id];
        return el("label", { class: "row cursor-pointer" }, pic, text, box);
      }
      if (v.Type === "Combobox") {
        const options = String(v.ComboItems).split("|").length > 1 ? String(v.ComboItems).split("|") : String(v.ComboItems).split(" ");
        const select = el("select", { "aria-label": tr(v.Content), onchange: (e) => job("combo", { id, state: e.target.value }, refresh) }, options.map((o) => el("option", { value: o }, o)));
        select.value = state.combos[id] || options[0];
        return el("div", { class: "row" }, pic, text, select);
      }
      if (v.Type === "Button") {
        const run = id === "WPFOOSUbutton" ? () => job("oosu") : () => job("ultimate", { on: id === "WPFAddUltPerf" });
        return el("div", { class: "row" }, pic, text, btn(T("Run", "شغّل"), run));
      }
      return check(S.sel.tweaks, id, pic, text);
    }))];
  });
  const dns = el("select", { "aria-label": "DNS" }, ["Default", "DHCP", "Fastest", ...Object.keys(D.dns)].map((n) => el("option", { value: n }, n === "Default" ? T("DNS: no change", "DNS: بدون تغيير") : "DNS: " + n)));
  dns.value = S.dns || "Default"; dns.onchange = () => { S.dns = dns.value; };
  const preset = (name) => () => { S.sel.tweaks = new Set(D.preset[name] || []); redraw("tweaks"); };
  return [head(T("Tweaks", "التويكات"), T("Switches apply at once. Ticked items apply with the button.", "المفاتيح بتتطبق فوراً، والمعلّم بيتطبق بالزر."), dns,
    btn(T("Apply", "طبّق"), () => job("tweaks.apply", { ids: [...S.sel.tweaks], dns: S.dns || "Default" }, refresh), true),
    btn(T("Undo", "تراجع"), () => job("tweaks.undo", { ids: [...S.sel.tweaks] }, refresh))),
    el("div", { class: "flex flex-wrap gap-2 mb-3" }, btn(T("Standard", "الأساسي"), preset("Standard")), btn(T("Minimal", "الخفيف"), preset("Minimal")), btn(T("Advanced", "المتقدم"), preset("Advanced")),
      btn(T("Clear", "مسح التحديد"), () => { S.sel.tweaks.clear(); redraw("tweaks"); }), btn(T("Detect applied", "اكشف المطبّق"), () => job("tweaks.detect")),
      btn(T("Save", "حفظ"), () => job("export", { ids: [...S.sel.tweaks] })), btn(T("Load", "تحميل"), () => job("import"))),
    el("div", { class: "flex flex-wrap gap-2 mb-3" }, all.map((c) => btn(tr(c.replace("z__", "")), () => { S.group = c; redraw("tweaks"); }, c === group))),
    ...listPage("tweaks", make)];
}
function pageDrivers() {
  return [head(T("My PC and drivers", "جهازي والتعريفات"), T("Drivers come from Windows Update only.", "التعريفات من Windows Update الرسمي بس.")),
    grid("grid-cols-1 lg:grid-cols-3",
      action("radar", T("Device report", "تقرير الجهاز"), T("Disk health, driver problems, crashes", "صحة الأقراص، مشاكل التعريفات، الأعطال"), () => { openLog(true); job("report"); }),
      action("memory", T("Search for drivers", "ابحث عن تعريفات"), "", () => { openLog(true); job("drivers", { install: false }); }),
      action("memory", T("Install drivers", "ثبّت التعريفات"), T("Makes a restore point first", "بيعمل نقطة استعادة أول"), () => { openLog(true); job("drivers", { install: true }); }),
      action("description", T("Export system report", "صدّر تقرير النظام"), "JSON", () => job("envreport")))];
}
// ------------------------------------------------------------------ right-click menu
function closeMenu() { const m = $("ctx"); if (m) m.remove(); }
function withMenu(node, items) {
  node.addEventListener("contextmenu", (e) => {
    e.preventDefault(); e.stopPropagation(); closeMenu();
    const box = el("div", { id: "ctx", role: "menu" }, items.map(([label, name, run]) => el("button", { type: "button", role: "menuitem", onclick: () => { closeMenu(); run(); } }, icon(name), label)));
    document.body.append(box);
    box.style.left = Math.max(8, Math.min(e.clientX, innerWidth - box.offsetWidth - 8)) + "px";
    box.style.top = Math.max(8, Math.min(e.clientY, innerHeight - box.offsetHeight - 8)) + "px";
  });
  return node;
}
addEventListener("contextmenu", (e) => { e.preventDefault(); closeMenu(); });
addEventListener("click", (e) => { if (!e.target.closest("#ctx")) closeMenu(); });
addEventListener("keydown", (e) => { if (e.key === "Escape") closeMenu(); });
addEventListener("scroll", closeMenu, true);
addEventListener("blur", closeMenu);

function pageGame() {
  const lib = S.cache.library, rows = S.cache.startup, tab = S.gameTab || "games";
  const reload = () => { query("startup.list"); query("game.status"); query("overlay.status"); query("scale.status"); job("game.library"); };
  const refresh = () => job("game.library");
  const tabButton = (value, label) => btn(label, () => { S.gameTab = value; redraw("game"); }, tab === value);
  const hero = el("div", { class: "card mb-3" }, el("div", { class: "flex flex-wrap items-center gap-3" },
    chip("sports_esports"),
    el("div", { class: "me-auto" }, el("p", { class: "text-xl font-bold" }, S.gameOn ? T("Game mode is ON", "وضع الألعاب شغال") : T("Game mode is off", "وضع الألعاب مطفي")),
      el("p", { class: "muted" }, T("Press Play on a game and NOX does the rest.", "اكبس العب على أي لعبة و NOX بيعمل الباقي."))),
    S.gameOn ? btn(T("Turn off (restore)", "أطفي (رجّع إعداداتي)"), () => job("game", { on: false }, reload)) : btn(T("Turn on", "شغّل"), () => job("game", { on: true }, reload), true, "sports_esports")),
    lib ? el("div", { class: "flex flex-wrap gap-2 mt-3" }, lib.checks.map((c) => el("span", { class: "pill" + (c.on ? " on" : "") }, (c.on ? "✓ " : "○ ") + c.name))) : null);
  const extras = el("div", { class: "card mb-3 flex flex-wrap items-center gap-4" },
    el("div", { class: "me-auto" }, el("p", { class: "font-semibold" }, T("Hide game overlays", "إخفاء اوفرليهات الألعاب")),
      el("p", { class: "muted" }, T("Hides the Xbox Game Bar and Discord overlay while you play. Doesn't touch Defender, the firewall or Windows Update.", "بتخفي Xbox Game Bar واوفرلاي Discord وقت اللعب. ما بتلمس Defender ولا الفايروول ولا تحديثات ويندوز."))),
    btn(S.overlayOff ? T("Show overlays again", "رجّع الاوفرليهات") : T("Hide overlays", "اخفيها"), () => job("overlay.toggle", { off: !S.overlayOff }, reload), !S.overlayOff),
    el("div", { class: "me-auto" }, el("p", { class: "font-semibold" }, T("Display scale 100%", "مقياس الشاشة 100%")),
      el("p", { class: "muted" }, T("Some games look or feel off at a scaled display. Needs a sign-out once to fully apply.", "بعض الألعاب بتبين أو بتحس غلط لما الشاشة مقيسة. بدها تسجيل خروج ورجوع مرة وحدة عشان تطبق."))),
    btn(S.scaleOn ? T("Restore my scale", "رجّع المقياس") : T("Set to 100%", "اضبطها 100%"), () => job("scale.toggle", { on: !S.scaleOn }, reload), !S.scaleOn));
  const tabs = el("div", { class: "flex flex-wrap gap-2 mb-3" }, tabButton("games", T("My games", "ألعابي")), tabButton("apps", T("Background programs", "برامج الخلفية")), tabButton("startup", T("Startup", "بدء التشغيل")),
    el("span", { class: "me-auto" }),
    tab === "games" ? [btn(T("Add a game", "أضف لعبة"), () => job("game.add"), false, "videogame_asset"), btn(T("Refresh", "تحديث"), refresh, false, "refresh")] : null,
    tab === "apps" ? [btn(T("Select all", "حدد الكل"), () => { S.sel.bg = new Set((lib ? lib.apps : []).map((a) => a.id)); redraw("game"); }),
      btn(T("Close selected", "سكّر المحدد"), () => job("game.close", { ids: [...S.sel.bg] }, () => S.sel.bg.clear()), true, "close")] : null);
  let body;
  if (tab === "startup") {
    body = rows ? listPage("startup", () => rows.filter((r) => matches("startup", r.name)).map((r) => {
      const box = el("input", { type: "checkbox", class: "switch", "aria-label": r.name, onchange: (e) => job("startup.set", { id: r.id, on: e.target.checked }, reload) });
      box.checked = r.on;
      return withMenu(el("label", { class: "row cursor-pointer" }, picture(r.icon), two(r.name, r.on ? T("On", "شغال") : T("Off", "موقوف")), box), [
        [r.on ? T("Disable", "عطّل") : T("Enable", "فعّل"), "settings", () => job("startup.set", { id: r.id, on: !r.on }, reload)],
        [T("Open file location", "افتح مكان الملف"), "folder", () => query("startup.open", { id: r.id })],
        [T("Remove from startup", "احذف من بدء التشغيل"), "delete_sweep", () => job("startup.remove", { id: r.id }, reload)]]);
    })) : [loading()];
  } else if (!lib) body = [loading()];
  else if (tab === "apps") {
    body = [grid("grid-cols-2 xl:grid-cols-3", lib.apps.map((a) => check(S.sel.bg, a.id, el("span", { class: "chip" }, picture(a.icon)), two(a.name, ltr(a.mb + " MB")))))];
  } else {
    body = [lib.games.length ? grid("grid-cols-2 lg:grid-cols-3 xl:grid-cols-4", lib.games.map((g) => {
      const play = () => job("game.play", { id: g.id }, reload);
      const menu = [[T("Play", "العب"), "sports_esports", play], [T("Open file location", "افتح مكان الملف"), "folder", () => job("game.open", { id: g.id })]];
      if (g.id.startsWith("own:")) menu.push([T("Remove from the list", "شيلها من القائمة"), "close", () => job("game.forget", { id: g.id })]);
      return withMenu(el("div", { class: "card flex flex-col items-center gap-2 text-center" },
        el("span", { class: "chip big" }, g.icon ? picture(g.icon) : icon("stadia_controller")),
        el("p", { class: "font-semibold text-sm break-words", dir: "auto" }, g.name), el("p", { class: "muted" }, g.source || T("Added by you", "إنت ضفتها")),
        btn(T("Play", "العب"), play, true)), menu);
    })) : el("p", { class: "muted p-4" }, T("No Steam or Epic games found. Press \"Add a game\" and pick its file.", "ما لقينا ألعاب Steam أو Epic. اكبس \"أضف لعبة\" واختار ملفها."))];
  }
  return [head(T("Game mode", "وضع الألعاب"), ""), hero, extras, tabs, ...body];
}
function pageTasks() {
  const rows = S.cache.tasks;
  const again = () => { S.sel.tasks.clear(); query("tasks.list"); };
  return [head(T("Task manager", "مدير المهام"), T("Right-click a program for more.", "اكبس يمين على أي برنامج لخيارات أكتر."), btn(T("Refresh", "تحديث"), () => query("tasks.list"), false, "refresh"),
    btn(T("End selected", "إنهاء المحدد"), () => job("tasks.kill", { ids: [...S.sel.tasks] }, again), true)),
    ...(rows ? listPage("tasks", () => rows.filter((r) => matches("tasks", r.name)).map((r) => {
      const content = [picture(r.icon), two(r.name, "PID " + r.id), el("span", { class: "text-sm", dir: "ltr" }, r.mb + " MB")];
      const act = (action) => () => job("proc.act", { id: r.id, action }, again);
      const node = r.protected ? el("div", { class: "row opacity-60" }, el("span", { class: "w-4" }), content) : check(S.sel.tasks, r.id, content);
      return withMenu(node, [...(r.protected ? [] : [[T("End task", "إنهاء"), "cancel", act("end")], [T("Close window", "سكّر"), "close", act("close")]]),
        [T("Open file location", "افتح مكان الملف"), "folder", act("open")], ...(r.protected ? [] : [[T("Delete the program", "احذف البرنامج"), "delete_sweep", act("delete")]])]);
    })) : [loading()])];
}
function pageInstall() {
  const make = () => {
    const groups = {};
    for (const [id, a] of Object.entries(D.applications)) if (matches("install", a.content + " " + a.category)) (groups[a.category] = groups[a.category] || []).push([id, a]);
    return Object.keys(groups).sort().flatMap((c) => [el("h2", { class: "font-semibold mt-3" }, tr(c)), grid("grid-cols-2 xl:grid-cols-3", groups[c].map(([id, a]) =>
      check(S.sel.apps, id, el("img", { class: "pic", src: "icons/" + encodeURIComponent(id) + ".png", alt: "", loading: "lazy" }), two(a.content + (a.foss ? "  · FOSS" : ""), a.description))))]);
  };
  const manager = el("select", { "aria-label": T("Package manager", "مدير الحزم"), onchange: (e) => { S.manager = e.target.value; } }, el("option", { value: "Winget" }, "WinGet"), el("option", { value: "Choco" }, "Chocolatey"));
  manager.value = S.manager;
  const run = (act) => () => job("pkg", { action: act, ids: [...S.sel.apps] });
  return [head(T("Install programs", "تثبيت البرامج"), "", manager, btn(T("Install", "ثبّت"), run("install"), true, "install_desktop"), btn(T("Uninstall", "احذف"), run("uninstall"))),
    el("div", { class: "flex flex-wrap gap-2 mb-3" }, btn(T("Upgrade all", "حدّث الكل"), run("upgrade")), btn(T("Detect installed", "اكشف المثبّت"), () => job("pkg.installed")),
      btn(T("Clear", "مسح التحديد"), () => { S.sel.apps.clear(); redraw("install"); }), btn(T("Save", "حفظ"), () => job("export", { ids: [...S.sel.apps] })), btn(T("Load", "تحميل"), () => job("import"))),
    ...listPage("install", make)];
}
function pageLeftovers() {
  const { app, rows } = S.left, close = () => { S.left = null; redraw("uninstall"); query("apps.list"); };
  const kinds = { folder: T("Folder", "مجلد"), shortcut: T("Shortcut", "اختصار"), registry: T("Registry", "ريجستري"), startup: T("Startup", "بدء التشغيل"), service: T("Service", "خدمة"), task: T("Scheduled task", "مهمة مجدولة") };
  return [head(T("Leftovers of ", "بقايا ") + app, rows.length ? T("Check the list before removing.", "راجع القائمة قبل المسح.") : T("Nothing was left behind.", "ما ضل إشي من البرنامج."),
    rows.length ? btn(T("Remove selected", "امسح المحدد"), () => job("apps.purge", { ids: [...S.sel.left] }), true, "delete_sweep") : null,
    btn(T("Close", "إغلاق"), close)),
    el("div", { class: "flex flex-col gap-2" }, rows.map((r) => check(S.sel.left, r.id, icon(r.kind === "folder" ? "folder" : "description"), two(r.name, kinds[r.kind]))))];
}
function pageUninstall() {
  if (S.left) return pageLeftovers();
  const rows = S.cache.apps;
  return [head(T("Uninstall programs", "إزالة البرامج"), "", btn(T("Refresh", "تحديث"), () => query("apps.list"), false, "refresh"), btn(T("Built-in Windows apps", "تطبيقات ويندوز المدمجة"), () => go("appx"))),
    ...(rows ? listPage("apps", () => rows.filter((r) => matches("apps", r.name)).map((r) =>
      withMenu(el("div", { class: "row" }, picture(r.icon), two(r.name, [r.version, r.mb ? r.mb + " MB" : ""].filter(Boolean).join("  •  ")), btn(T("Remove completely", "احذف من الجذور"), () => job("apps.uninstall", { id: r.id }))), [
        [T("Remove completely", "احذف من الجذور"), "delete_sweep", () => job("apps.uninstall", { id: r.id })], [T("Open file location", "افتح مكان الملف"), "folder", () => query("apps.open", { id: r.id })]]))) : [loading()])];
}
function pageAppx() {
  const data = S.cache.appx;
  const title = T("Built-in Windows apps", "تطبيقات ويندوز المدمجة");
  if (!data) return [head(title, ""), loading()];
  const all = Object.entries(D.appx), has = (id) => !!data.installed[id];
  const here = S.appxTab !== "gone";
  const shown = () => all.filter(([id, a]) => has(id) === here && matches("appx", a.Content));
  const tab = (value, label, count) => btn(label + " (" + count + ")", () => { S.appxTab = value; S.sel.appx.clear(); redraw("appx"); }, (value === "gone") !== here);
  const present = all.filter(([id]) => has(id)).length;
  const make = () => [grid("grid-cols-2 xl:grid-cols-3", shown().map(([id, a]) => check(S.sel.appx, id,
    data.icons[id] ? el("span", { class: "chip" }, picture(data.icons[id])) : chip((APPX[id] || ["apps"])[0]),
    two(a.Content, S.lang === "ar" && APPX[id] ? APPX[id][1] : desc(a.Description)))))];
  const picked = () => ({ ids: [...S.sel.appx] });
  return [head(title, here ? T("These are on your PC.", "هدول موجودين على جهازك.") : T("These are not on your PC.", "هدول مش موجودين على جهازك."),
    here ? btn(T("Remove", "احذف"), () => job("appx.remove", picked(), () => query("appx.list")), true, "delete_sweep")
      : btn(T("Reinstall", "رجّعها"), () => job("appx.install", picked(), () => query("appx.list")), true, "install_desktop"),
    here ? btn(T("Recommended", "المقترح"), () => { S.sel.appx = new Set((D.preset.AppxDefault || []).filter(has)); redraw("appx"); }) : null,
    btn(T("Select all", "حدد الكل"), () => { S.sel.appx = new Set(shown().map(([id]) => id)); redraw("appx"); }),
    btn(T("Clear", "مسح التحديد"), () => { S.sel.appx.clear(); redraw("appx"); })),
    el("div", { class: "flex gap-2 mb-3" }, tab("here", T("Installed", "الموجودة"), present), tab("gone", T("Removed", "المحذوفة"), all.length - present)),
    ...listPage("appx", make)];
}
function pageStorage() {
  const f = S.cache.files;
  const open = (extra) => { S.sel.files = new Set(); job("files.list", extra); };
  const size = (mb) => (mb >= 1024 ? (mb / 1024).toFixed(2) + " GB" : mb + " MB");
  return [head(T("Storage", "التخزين"), T("Biggest first. Deleted items go to the Recycle Bin.", "الأكبر أولاً. اللي بتمسحه بيروح لسلة المحذوفات."),
    f && f.rows.length ? btn(T("Delete selected", "امسح المحدد"), () => job("files.delete", { ids: [...S.sel.files] }), false, "delete_sweep") : null,
    btn(T("Scan", "افحص"), () => open({}), true, "hard_drive")),
    f ? el("div", { class: "flex items-center gap-2 mb-2" }, f.top ? null : btn(T("Back", "رجوع"), () => open({ path: f.parent })), el("span", { class: "muted select-text", dir: "ltr" }, f.path)) : null,
    el("div", { class: "flex flex-col gap-2 mb-5" }, (f ? f.rows : []).map((r) => {
      const box = el("input", { type: "checkbox", "aria-label": r.name, disabled: r.keep, onchange: (e) => { e.target.checked ? S.sel.files.add(r.id) : S.sel.files.delete(r.id); } });
      box.checked = S.sel.files.has(r.id);
      const menu = [...(r.folder ? [[T("Open", "ادخل"), "folder_open", () => open({ id: r.id })]] : []), ...(r.keep ? [] : [[T("Delete", "امسح"), "delete_sweep", () => job("files.delete", { ids: [r.id] })]])];
      return withMenu(el("div", { class: "row" }, box, icon(r.folder ? "folder" : "description"), two(r.name, r.keep ? T("Protected. Open it to delete what is inside.", "محمي. ادخل عليه وامسح من جوّا.") : ""),
        el("span", { class: "text-sm", dir: "ltr" }, size(r.mb)), r.folder ? btn(T("Open", "ادخل"), () => open({ id: r.id })) : null), menu);
    })),
    duplicatesCard(), driveCard()];
}
function driveCard() {
  if (!S.drives) { query("drives.list"); }
  const drives = (S.drives && S.drives.items) || [];
  return el("section", { class: "card mt-4" },
    el("div", { class: "flex flex-wrap items-center gap-3 mb-3" }, chip("usb"),
      el("h2", { class: "font-semibold me-auto" }, T("External / USB drive quick scan", "فحص سريع لفلاشة/قرص خارجي")),
      btn(T("Refresh list", "حدّث القائمة"), () => query("drives.list"))),
    !drives.length ? el("p", { class: "muted" }, T("No external drive plugged in.", "ما في قرص خارجي موصول.")) :
      drives.map((d) => el("div", { class: "row" }, icon("usb"), two(d.letter + "  " + (d.label || ""), T(`${d.freeMb} MB free of ${d.totalMb} MB`, `${d.freeMb} ميجا فاضي من ${d.totalMb} ميجا`)),
        btn(T("Clean temp files", "نظّف الملفات المؤقتة"), () => job("drives.scan", { letter: d.letter })))),
    S.driveScan && S.driveScan.ok ? el("p", { class: "muted mt-2" }, T(`Freed ${S.driveScan.freedMb} MB from ${S.driveScan.letter}.`, `تحرر ${S.driveScan.freedMb} ميجا من ${S.driveScan.letter}.`)) : null);
}
function duplicatesCard() {
  const d = S.dup;
  const toggle = (id, on) => { on ? S.sel.dup.add(id) : S.sel.dup.delete(id); redraw("storage"); };
  return el("section", { class: "card" },
    el("div", { class: "flex flex-wrap items-center gap-3 mb-3" }, chip("content_cut"),
      el("h2", { class: "font-semibold me-auto" }, T("Duplicate files", "الملفات المكررة")),
      d && d.groups.length ? btn(T("Delete selected", "امسح المحدد") + ` (${S.sel.dup.size})`, () => job("duplicates.delete", { ids: [...S.sel.dup] }), false, "delete_sweep") : null,
      btn(T("Scan for duplicates", "افحص عن ملفات مكررة"), () => job("duplicates.scan"), true, "content_cut")),
    !d ? el("p", { class: "muted" }, T("Looks in Documents, Downloads, Pictures, Videos, Music and the Desktop.", "بيفحص داخل المستندات والتنزيلات والصور والفيديو والموسيقى وسطح المكتب.")) :
    !d.groups.length ? el("p", { class: "muted" }, T("No duplicates found.", "ما في ملفات مكررة.")) :
    el("div", { class: "flex flex-col gap-3" },
      el("p", { class: "muted" }, T(`${d.groups.length} group(s), about ${d.reclaimMb} MB can be freed.`, `${d.groups.length} مجموعة، ممكن نحرر حوالي ${d.reclaimMb} ميجا.`)),
      d.groups.map((g) => el("div", { class: "rounded-md border border-outline-variant p-2" },
        g.files.map((f) => {
          const box = el("input", { type: "checkbox", "aria-label": f.path, disabled: f.keep, onchange: (e) => toggle(f.id, e.target.checked) });
          box.checked = S.sel.dup.has(f.id);
          return el("label", { class: "row cursor-pointer" }, box, icon("description"), two(f.path.split("\\").pop(), f.keep ? T("Kept (oldest copy)", "محفوظة (أقدم نسخة)") : f.path), el("span", { class: "text-sm" }, g.mb + " MB"));
        })))));
}
const PROFILES = [
  ["weak", "memory", "Weak PC", "جهاز ضعيف", "Lighter visuals, fewer background apps and services", "مؤثرات أخف، وبرامج وخدمات أقل بالخلفية"],
  ["strong", "settings", "Strong PC", "جهاز قوي", "Keeps the looks; privacy, fewer services, high performance", "بيخلي الشكل؛ خصوصية وخدمات أقل وأداء عالي"],
  ["gaming", "sports_esports", "Gaming", "ألعاب", "Game mode: high performance, no background recording, no mouse acceleration", "وضع الألعاب: أداء عالي، بدون تسجيل بالخلفية ولا تسارع ماوس"]];
function pageProfiles() {
  const a = S.advice, name = (id) => { const p = PROFILES.find((x) => x[0] === id); return p ? T(p[2], p[3]) : ""; };
  return [head(T("Profiles", "البروفيلات"), S.profile ? T("Active: ", "المفعّل: ") + name(S.profile) : T("One ready setup for your kind of PC. A restore point is made first.", "إعداد جاهز حسب جهازك. بينعمل نقطة استعادة قبلها."),
    S.profile ? btn(T("Undo profile", "ألغِ البروفايل"), () => job("profile.undo")) : null,
    btn(T("Export health report", "صدّر تقرير الصحة"), () => job("report.health"), false, "description"),
    btn(T("Battery health", "صحة البطارية"), () => job("battery.report"), false, "battery_full"),
    btn(T("Check my PC", "افحص جهازي"), () => job("profile.scan"), true, "radar")),
    S.battery && S.battery.known === false ? el("p", { class: "muted mb-3" }, T("This PC has no battery.", "هاد الجهاز بدون بطارية.")) : null,
    S.battery && S.battery.known ? el("div", { class: "card mb-3 flex items-center gap-3" }, chip("battery_full"),
      el("p", {}, T(`Battery health: ${S.battery.healthPercent ?? "?"}% of its original capacity.`, `صحة البطارية: ${S.battery.healthPercent ?? "؟"}% من سعتها الأصلية.`))) : null,
    a ? el("div", { class: "card mb-3" }, el("p", { class: "font-bold mb-2" }, T("Best for this PC: ", "الأنسب لجهازك: ") + name(a.profile)),
      a.facts.map((x) => el("p", { class: "muted", dir: "auto" }, x)), a.tips.map((x) => el("p", { class: "mt-1 text-sm" }, "• " + x)),
      el("div", { class: "mt-3" }, btn(T("Apply it", "طبّقه"), () => job("profile.apply", { name: a.profile }), true))) : null,
    grid("grid-cols-1 lg:grid-cols-3", PROFILES.map(([id, pic, en, ar, noteEn, noteAr]) =>
      action(pic, T(en, ar) + (S.profile === id ? "  ✓" : ""), T(noteEn, noteAr), () => job("profile.apply", { name: id }))))];
}
function pageFeatures() {
  const toInstall = featureItems("Features").filter(([, v]) => v.Type !== "Button");
  const section = (title, items) => [el("h2", { class: "font-semibold mt-5 mb-2" }, title), grid("grid-cols-2 xl:grid-cols-3", items.map(([id, v]) => action(picFor(v.Content), tr(v.Content), desc(v.Description), () => job("feature", { id }))))];
  return [head(T("Windows features", "ميزات ويندوز"), "", btn(T("Install selected", "ثبّت المحدد"), () => job("features.install", { ids: [...S.sel.features] }), true)),
    grid("grid-cols-1 xl:grid-cols-2", toInstall.map(([id, v]) => check(S.sel.features, id, chip(picFor(v.Content)), two(tr(v.Content), desc(v.Description))))),
    section(tr("Legacy Windows Panels"), featureItems("Legacy Windows Panels")), section(tr("Remote Access"), featureItems("Remote Access"))];
}
function pageUpdates() {
  return [head(T("Windows updates", "تحديثات ويندوز")), grid("grid-cols-1 lg:grid-cols-3",
    action("update", T("Default", "الافتراضي"), T("Normal Windows behaviour", "سلوك ويندوز العادي"), () => job("updates", { mode: "default" })),
    action("security", T("Security only (recommended)", "الأمنية بس (الأفضل)"), T("Delays feature updates", "بيأخر تحديثات الميزات"), () => job("updates", { mode: "security" })),
    action("close", T("Disable updates", "تعطيل التحديثات"), T("Not safe", "مش آمن"), () => job("updates", { mode: "disable" })))];
}
function pageIso() {
  const i = S.iso || { editions: [], usb: [], edition: 0 };
  const edition = el("select", { class: "w-full", "aria-label": T("Edition", "الإصدار") }, i.editions.map((e, n) => el("option", { value: n }, e)));
  edition.value = String(i.edition);
  const drivers = el("input", { type: "checkbox" });
  const usb = el("select", { class: "w-full", "aria-label": "USB" }, i.usb.map((e, n) => el("option", { value: n }, e)));
  const step = (title, ...kids) => el("section", { class: "card flex flex-col gap-3 mb-3" }, el("h2", { class: "font-semibold" }, title), kids);
  return [head(T("Windows 11 Creator", "صانع Windows 11"), T("Start from an official Windows 11 ISO.", "ابدأ من ملف ISO رسمي لويندوز 11."),
    btn(T("Download the ISO from Microsoft", "نزّل ISO من Microsoft"), () => query("isodownload")), btn(T("Resume", "أكمل السابق"), () => job("iso.resume")), btn(T("Start over", "من الأول"), () => job("iso.reset"))),
    step("1. " + T("Choose the ISO", "اختار ملف ISO"), el("p", { class: "muted select-text", dir: "ltr" }, i.path || ""), el("div", { class: "flex gap-2" }, btn(T("Browse", "تصفّح"), () => job("iso.browse")), btn(T("Mount and verify", "افحص الملف"), () => job("iso.verify")))),
    step("2. " + T("Modify", "التعديل"), edition, el("label", { class: "flex gap-2 text-sm" }, drivers, T("Add this PC's drivers", "ضيف تعريفات هاد الجهاز")),
      el("div", {}, btn(T("Modify", "عدّل"), () => { openLog(true); job("iso.modify", { edition: Number(edition.value || 0), drivers: drivers.checked }); }))),
    step("3. " + T("Output", "الناتج"), el("div", { class: "flex gap-2" }, btn(T("Save as ISO", "احفظ ISO"), () => job("iso.export")), btn(T("Find USB drives", "دوّر على فلاشة"), () => job("iso.usb.list"))), usb,
      el("div", {}, btn(T("Write to USB (erases it)", "اكتب على الفلاشة (بيمسحها)"), () => job("iso.usb.write", { index: Number(usb.value || 0) }))))];
}

// ------------------------------------------------------------------ navigation
const PAGES = [
  ["home", "dashboard", "Dashboard", "لوحة التحكم", pageHome],
  ["cleanup", "cleaning_services", "Cleanup", "التنظيف", pageCleanup, () => query("autoclean.status")],
  ["repair", "build", "Repair & security", "الإصلاح والحماية", pageRepair, () => { query("defender.status"); query("drivers.status"); }],
  ["tweaks", "tune", "Tweaks", "التويكات", pageTweaks, () => query("tweaks.state")],
  ["profiles", "radar", "Profiles", "البروفيلات", pageProfiles, () => query("profile.status")],
  ["drivers", "memory", "Drivers", "التعريفات", pageDrivers],
  ["game", "sports_esports", "Game mode", "وضع الألعاب", pageGame, () => { query("startup.list"); query("game.status"); query("overlay.status"); query("scale.status"); if (!S.busy) job("game.library"); }],
  ["tasks", "monitor_heart", "Task manager", "مدير المهام", pageTasks, () => query("tasks.list")],
  ["install", "install_desktop", "Install", "تثبيت البرامج", pageInstall],
  ["uninstall", "delete_sweep", "Uninstall", "إزالة البرامج", pageUninstall, () => query("apps.list")],
  ["appx", "apps", "Windows apps", "تطبيقات ويندوز", pageAppx, () => query("appx.list")],
  ["storage", "hard_drive", "Storage", "التخزين", pageStorage],
  ["features", "settings", "Windows features", "ميزات ويندوز", pageFeatures],
  ["updates", "update", "Updates", "التحديثات", pageUpdates],
  ["iso", "album", "Windows 11 Creator", "صانع Windows 11", pageIso]
];
function redraw(id) {
  if (S.page !== id) return;
  const page = $("page"), top = page.scrollTop;
  page.replaceChildren(...PAGES.find((p) => p[0] === id)[4]().flat(Infinity).filter(Boolean));
  page.scrollTop = top;
}
function go(id) {
  S.page = id;
  for (const b of $("nav").children) b.classList.toggle("on", b.dataset.page === id);
  redraw(id); $("page").scrollTop = 0;
  const load = PAGES.find((p) => p[0] === id)[5];
  if (load) load();
}
function openLog(open) {
  $("log").classList.toggle("hidden", !open);
  $("logToggle").textContent = (open ? "▾ " : "▴ ") + T("Log", "السجل");
}
function paintShell() {
  document.documentElement.lang = S.lang; document.documentElement.dir = S.lang === "ar" ? "rtl" : "ltr";
  $("tagline").textContent = T("PC care and tuning", "إدارة وتحسين النظام");
  $("lang").textContent = S.lang === "ar" ? "English" : "العربية";
  $("stop").textContent = T("Stop", "إيقاف");
  $("logFile").textContent = T("Log file", "ملف السجل");
  $("nav").replaceChildren(...PAGES.map(([id, name, en, ar]) => el("button", { type: "button", class: "nav" + (S.page === id ? " on" : ""), "data-page": id, onclick: () => go(id) }, icon(name), T(en, ar))));
  openLog(!$("log").classList.contains("hidden"));
}
(function start() {
  const sky = $("sky");
  // fixed positions from a small generator, so the sky looks the same on every start
  let seed = 7; const rnd = () => (seed = (seed * 48271) % 2147483647) / 2147483647;
  for (let n = 0; n < 16; n++) {
    const size = 1.2 + rnd() * 1.6;
    sky.append(el("span", { class: "star", style: `top:${rnd() * 96}%;left:${rnd() * 98}%;width:${size}px;height:${size}px;--dur:${3.5 + rnd() * 2.5}s;--delay:${rnd() * 3}s` }));
  }
  $("lang").onclick = () => { S.lang = S.lang === "ar" ? "en" : "ar"; post({ host: "lang", value: S.lang }); paintShell(); if (!S.busy) $("status").textContent = ""; redraw(S.page); };
  $("logToggle").onclick = () => openLog($("log").classList.contains("hidden"));
  $("stop").onclick = () => modal("NOX", T("Stop the running job? A half-finished change may need to be run again.", "نوقف العملية؟ التغيير اللي ما خلص ممكن يلزمه إعادة."), true, (yes) => { if (yes) post({ host: "stop" }); });
  addEventListener("blur", () => window.nox.hidden(true));
  addEventListener("focus", () => window.nox.hidden(false));
  $("logFile").onclick = () => post({ host: "logfile" });
  paintShell(); go("home");
  post({ host: "ready" });
  query("static"); query("game.status");
})();
