// Headless entry point for the weekly scheduled cleanup: no window, no webview, just the engine.
use serde_json::json;

use crate::{engine, journal, win};

pub fn run_auto_clean() {
    let data = win::env_path("LOCALAPPDATA").join("NOX");
    let _ = std::fs::create_dir_all(&data);
    let journal = journal::Journal::open(&data);
    journal.write("auto", "scheduled cleanup starting");
    let command = json!({
        "cmd": "clean",
        "ids": ["Temp", "Update", "Reports", "Thumbs", "Shader"],
        "measure": false,
        "lang": "ar",
        "manager": "Winget",
    });
    match engine::run_headless(&command, std::time::Duration::from_secs(600)) {
        Ok(done) => journal.write("auto", &format!("scheduled cleanup finished, ok={}", done["ok"])),
        Err(problem) => journal.write("auto", &format!("scheduled cleanup failed: {problem}")),
    }
}
