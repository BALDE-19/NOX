// NOX: a small native window around the bundled interface. System changes are made by a hidden
// Windows PowerShell running the embedded NOX engine, so nothing is written next to the exe.
#![windows_subsystem = "windows"]

mod assets;
mod autorun;
mod engine;
mod journal;
mod stats;
mod win;

use std::borrow::Cow;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde_json::{json, Value};
use tao::dpi::LogicalSize;
use tao::event::{Event, WindowEvent};
use tao::event_loop::{ControlFlow, EventLoopBuilder};
use tao::platform::windows::{IconExtWindows, WindowBuilderExtWindows};
use tao::window::{Icon, Theme, WindowBuilder};
use wry::http::{header::CONTENT_TYPE, Request, Response};
use wry::{WebContext, WebViewBuilder};

pub enum UserEvent {
    Ipc(String),
    Engine { worker: char, generation: u32, message: Value },
    Slow { worker: char, generation: u32 },
    Died { worker: char, generation: u32 },
    Live(Value),
}

const ORIGIN: &str = "http://nox.localhost/";

fn serve(request: Request<Vec<u8>>) -> Response<Cow<'static, [u8]>> {
    let path = request.uri().path().trim_start_matches('/').replace("%20", " ").replace("%2B", "+");
    let found = assets::ASSETS.iter().find(|(name, _)| *name == path);
    let mime = match path.rsplit('.').next() {
        Some("html") => "text/html; charset=utf-8",
        Some("js") => "text/javascript; charset=utf-8",
        Some("css") => "text/css; charset=utf-8",
        Some("png") => "image/png",
        Some("woff2") => "font/woff2",
        _ => "application/octet-stream",
    };
    let (status, body): (u16, &'static [u8]) = match found {
        Some((_, bytes)) => (200, bytes),
        None => (404, b""),
    };
    Response::builder().status(status).header(CONTENT_TYPE, mime).body(Cow::Borrowed(body)).unwrap()
}

fn main() {
    if std::env::args().any(|a| a == "--auto-clean") {
        autorun::run_auto_clean();
        return;
    }
    if let Err(problem) = run() {
        win::error(&format!(
            "NOX could not start.\n\n{problem}\n\nIf this is about WebView2, install the \"Microsoft Edge WebView2 Runtime\" and open NOX again.\nhttps://developer.microsoft.com/microsoft-edge/webview2/"
        ));
    }
}

fn run() -> Result<(), Box<dyn std::error::Error>> {
    win::load_webview_loader()?;

    let data = win::env_path("LOCALAPPDATA").join("NOX");
    std::fs::create_dir_all(&data)?;
    let language_file = data.join("language.txt");
    let journal = journal::Journal::open(&data);
    let language = match std::fs::read_to_string(&language_file) {
        Ok(text) if text.trim() == "en" => "en",
        _ => "ar",
    };

    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let icon = Icon::from_resource(1, None).ok();
    let window = WindowBuilder::new()
        .with_title("NOX")
        .with_inner_size(LogicalSize::new(1280.0, 800.0))
        .with_min_inner_size(LogicalSize::new(940.0, 620.0))
        .with_theme(Some(Theme::Dark))
        .with_window_icon(icon.clone())
        .with_taskbar_icon(icon)
        .build(&event_loop)?;

    let proxy = event_loop.create_proxy();
    let mut context = WebContext::new(Some(data.join("webview")));
    let webview = WebViewBuilder::new_with_web_context(&mut context)
        .with_custom_protocol("nox".into(), |_id, request| serve(request))
        .with_url("nox://localhost/index.html")
        .with_background_color((0, 0, 0, 255))
        .with_devtools(false)
        .with_initialization_script(format!("window.NOX_LANG='{language}';"))
        // the page can ask for administrator work, so it never leaves its own bundled files
        .with_navigation_handler(|url| url.starts_with(ORIGIN) || url.starts_with("nox://localhost/"))
        .with_new_window_req_handler(|_, _| wry::NewWindowResponse::Deny)
        .with_ipc_handler(move |request: Request<String>| {
            let from = request.uri().to_string();
            if from.starts_with(ORIGIN) || from.starts_with("nox://localhost/") {
                let _ = proxy.send_event(UserEvent::Ipc(request.into_body()));
            }
        })
        .build(&window)?;

    let hidden = Arc::new(AtomicBool::new(false));
    stats::start(event_loop.create_proxy(), hidden.clone());
    let mut jobs = engine::Worker::new('j', event_loop.create_proxy());
    let mut reads = engine::Worker::new('q', event_loop.create_proxy());

    event_loop.run(move |event, _, flow| {
        *flow = ControlFlow::Wait;
        let script = |text: String| {
            let _ = webview.evaluate_script(&text);
        };
        match event {
            Event::WindowEvent { event: WindowEvent::CloseRequested, .. } => {
                if jobs.busy && !win::confirm("A job is still running. Close NOX and stop it?\nفي عملية شغالة. نسكر NOX ونوقفها؟") {
                    return;
                }
                jobs.stop();
                reads.stop();
                *flow = ControlFlow::Exit;
            }
            Event::WindowEvent { event: WindowEvent::Resized(size), .. } => {
                let minimized = size.width == 0 || size.height == 0;
                if hidden.swap(minimized, Ordering::Relaxed) != minimized {
                    script(format!("window.nox&&nox.hidden({minimized})"));
                }
            }
            Event::UserEvent(UserEvent::Ipc(body)) => {
                let Ok(message) = serde_json::from_str::<Value>(&body) else { return };
                match message["host"].as_str() {
                    Some("lang") => {
                        let value = if message["value"] == "en" { "en" } else { "ar" };
                        let _ = std::fs::write(&language_file, value);
                    }
                    Some("logfile") => journal.show(),
                    Some("error") => journal.write("ui", message["text"].as_str().unwrap_or("")),
                    Some("stop") => {
                        jobs.stop();
                        script("window.nox&&nox.died('j')".into());
                    }
                    Some("ready") => {
                        if let Ok(exe) = std::env::current_exe() {
                            reads.send(&json!({ "cmd": "shortcut", "path": exe.to_string_lossy() }));
                        }
                    }
                    _ => {
                        let payload = &message["payload"];
                        journal.write(message["worker"].as_str().unwrap_or("?"), &format!("> {}", payload["cmd"].as_str().unwrap_or("answer")));
                        if message["worker"] == "j" {
                            win::allow_dialogs_in_front();
                            jobs.send(payload);
                        } else {
                            reads.send(payload);
                        }
                    }
                }
            }
            Event::UserEvent(UserEvent::Engine { worker, generation, message }) => {
                let owner = if worker == 'j' { &mut jobs } else { &mut reads };
                if generation != owner.generation {
                    return;
                }
                if message["t"] == "ready" {
                    owner.ready = true;
                }
                if message["t"] == "done" {
                    owner.busy = false;
                }
                if message["t"] == "err" {
                    journal.write(&worker.to_string(), &format!("stderr: {}", message["line"].as_str().unwrap_or("")));
                }
                match message["t"].as_str() {
                    Some("msg") => journal.write(&worker.to_string(), &format!("message: {}", message["message"].as_str().unwrap_or(""))),
                    Some("log") => journal.write(&worker.to_string(), message["line"].as_str().unwrap_or("")),
                    Some("done") => journal.write(&worker.to_string(), &format!("< {} ok={}", message["cmd"].as_str().unwrap_or(""), message["ok"])),
                    Some("ready") => journal.write(&worker.to_string(), "engine ready"),
                    _ => {}
                }
                script(format!("window.nox&&nox.on('{worker}',{message})"));
            }
            Event::UserEvent(UserEvent::Slow { worker, generation }) => {
                let owner = if worker == 'j' { &jobs } else { &reads };
                if generation == owner.generation && !owner.ready {
                    journal.write(&worker.to_string(), "no answer from the engine after 60s");
                    script("window.nox&&nox.silent()".into());
                }
            }
            Event::UserEvent(UserEvent::Died { worker, generation }) => {
                let owner = if worker == 'j' { &mut jobs } else { &mut reads };
                if generation == owner.generation {
                    let code = owner.stop();
                    journal.write(&worker.to_string(), &format!("engine stopped unexpectedly, exit code {code:?}"));
                    script(format!("window.nox&&nox.died('{worker}')"));
                }
            }
            Event::UserEvent(UserEvent::Live(data)) => script(format!("window.nox&&nox.live({data})")),
            _ => {}
        }
    });
}
