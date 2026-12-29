// A hidden Windows PowerShell that receives the engine, then one command per line, through stdin.
use std::io::{BufRead, BufReader, Write};
use std::os::windows::process::CommandExt;
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{channel, Sender};

use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use tao::event_loop::EventLoopProxy;

use crate::{win, UserEvent};

const ENGINE: &str = include_str!("../engine/engine.ps1");
// Checked on Windows PowerShell 5.1: the script goes on the command line. "-Command -" breaks ReadLine.
const BOOT: &str = "[Console]::Error.WriteLine('engine boot, PowerShell ' + $PSVersionTable.PSVersion); $t=[Console]::In.ReadLine(); . ([scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($t))))";
pub const NO_WINDOW: u32 = 0x0800_0000;

/// A synchronous, windowless run of a single engine command, for the scheduled auto-clean.
/// No proxy, no event loop: just spawn, wait for "ready", send the command, wait for "done".
pub fn run_headless(command: &Value, timeout: std::time::Duration) -> Result<Value, String> {
    let powershell = win::env_path("SystemRoot").join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
    let mut child = Command::new(powershell)
        .args(["-NoLogo", "-NoProfile", "-OutputFormat", "Text", "-ExecutionPolicy", "Bypass", "-Command", BOOT])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .creation_flags(NO_WINDOW)
        .spawn()
        .map_err(|e| e.to_string())?;
    let mut stdin = child.stdin.take().expect("piped");
    writeln!(stdin, "{}", STANDARD.encode(ENGINE)).and_then(|_| stdin.flush()).map_err(|e| e.to_string())?;

    let out = child.stdout.take().expect("piped");
    let (tx, rx) = channel::<Value>();
    std::thread::spawn(move || {
        read_lines(out, |line| {
            if let Some(message) = line.strip_prefix('\u{1e}').and_then(|protocol| serde_json::from_str::<Value>(protocol).ok()) {
                let _ = tx.send(message);
            }
        });
    });

    let deadline = std::time::Instant::now() + timeout;
    let wait_for = |rx: &std::sync::mpsc::Receiver<Value>, want: &str| -> Result<Value, String> {
        loop {
            let left = deadline.saturating_duration_since(std::time::Instant::now());
            if left.is_zero() {
                return Err("timed out".into());
            }
            match rx.recv_timeout(left) {
                Ok(message) if message["t"] == want => return Ok(message),
                Ok(_) => continue,
                Err(_) => return Err("the engine stopped answering".into()),
            }
        }
    };
    let result = (|| {
        wait_for(&rx, "ready")?;
        writeln!(stdin, "{}", STANDARD.encode(command.to_string())).and_then(|_| stdin.flush()).map_err(|e| e.to_string())?;
        wait_for(&rx, "done")
    })();
    let _ = child.kill();
    result
}

pub struct Worker {
    name: char,
    proxy: EventLoopProxy<UserEvent>,
    running: Option<(Child, Sender<String>)>,
    pub generation: u32,
    pub busy: bool,
    pub ready: bool,
}

impl Worker {
    pub fn new(name: char, proxy: EventLoopProxy<UserEvent>) -> Self {
        Worker { name, proxy, running: None, generation: 0, busy: false, ready: false }
    }

    pub fn send(&mut self, payload: &Value) {
        if !payload.is_object() {
            return;
        }
        if self.running.is_none() {
            if let Err(problem) = self.start() {
                let text = format!("ERROR Windows PowerShell could not start: {problem}");
                for message in [json!({"t":"log","line":text}), json!({"t":"done","cmd":payload["cmd"],"ok":false})] {
                    let _ = self.proxy.send_event(UserEvent::Engine { worker: self.name, generation: self.generation, message });
                }
                return;
            }
        }
        if payload.get("answer").is_none() {
            self.busy = true;
        }
        if let Some((_, input)) = &self.running {
            let _ = input.send(STANDARD.encode(payload.to_string()));
        }
    }

    fn start(&mut self) -> std::io::Result<()> {
        let powershell = win::env_path("SystemRoot").join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
        let mut child = Command::new(powershell)
            .args(["-NoLogo", "-NoProfile", "-OutputFormat", "Text", "-ExecutionPolicy", "Bypass", "-Command", BOOT])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .creation_flags(NO_WINDOW)
            .spawn()?;
        self.generation += 1;
        self.ready = false;

        let (proxy, name, generation) = (self.proxy.clone(), self.name, self.generation);
        std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_secs(60));
            let _ = proxy.send_event(UserEvent::Slow { worker: name, generation });
        });

        let mut stdin = child.stdin.take().expect("piped");
        let (sender, lines) = channel::<String>();
        std::thread::spawn(move || {
            if writeln!(stdin, "{}", STANDARD.encode(ENGINE)).and_then(|_| stdin.flush()).is_err() {
                return;
            }
            for line in lines {
                if writeln!(stdin, "{line}").and_then(|_| stdin.flush()).is_err() {
                    break;
                }
            }
        });

        let (name, generation) = (self.name, self.generation);
        let out = child.stdout.take().expect("piped");
        let proxy = self.proxy.clone();
        std::thread::spawn(move || {
            read_lines(out, |line| {
                let message = match line.strip_prefix('\u{1e}') {
                    Some(protocol) => serde_json::from_str(protocol).ok(),
                    None => plain(line),
                };
                if let Some(message) = message {
                    let _ = proxy.send_event(UserEvent::Engine { worker: name, generation, message });
                }
            });
            let _ = proxy.send_event(UserEvent::Died { worker: name, generation });
        });
        let err = child.stderr.take().expect("piped");
        let proxy = self.proxy.clone();
        std::thread::spawn(move || {
            read_lines(err, |line| {
                // everything on stderr goes to the log file, even what the window would hide as noise
                let message = json!({ "t": "err", "line": line.chars().take(2000).collect::<String>() });
                let _ = proxy.send_event(UserEvent::Engine { worker: name, generation, message });
            });
        });

        self.running = Some((child, sender));
        Ok(())
    }

    /// Ends the PowerShell and everything it started (winget, dism, sfc...)
    pub fn stop(&mut self) -> Option<i32> {
        let mut code = None;
        if let Some((mut child, _)) = self.running.take() {
            if self.busy {
                let taskkill = win::env_path("SystemRoot").join(r"System32\taskkill.exe");
                let _ = Command::new(taskkill).args(["/T", "/F", "/PID", &child.id().to_string()]).creation_flags(NO_WINDOW).status();
            }
            let _ = child.kill();
            code = child.wait().ok().and_then(|status| status.code());
        }
        self.generation += 1;
        self.busy = false;
        code
    }
}

/// Splits on both line ends, because installers redraw their progress with a bare carriage return
fn read_lines(source: impl std::io::Read, mut each: impl FnMut(&str)) {
    let mut reader = BufReader::new(source);
    let mut buffer = Vec::new();
    while matches!(reader.read_until(b'\n', &mut buffer), Ok(n) if n > 0) {
        // tools such as sfc write UTF-16, which shows up as NUL padded text
        buffer.retain(|b| *b != 0);
        for part in String::from_utf8_lossy(&buffer).split(['\r', '\n']) {
            if !part.trim().is_empty() {
                each(part);
            }
        }
        buffer.clear();
    }
}

fn plain(line: &str) -> Option<Value> {
    let text = line.trim();
    let noise = text.len() < 3 || text.starts_with("#< CLIXML") || text.starts_with("<Objs") || text.contains(['█', '▒']);
    (!noise).then(|| json!({ "t": "log", "line": text }))
}
