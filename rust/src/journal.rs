// A plain text record of what was asked and what the engine answered, to find out what fails.
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Instant;

use crate::win;

pub struct Journal {
    file: PathBuf,
    started: Instant,
}

impl Journal {
    /// Keeps earlier runs, so the log can be sent after NOX was reopened
    pub fn open(data: &Path) -> Self {
        let file = data.join("NOX-log.txt");
        if std::fs::metadata(&file).is_ok_and(|m| m.len() > 1_000_000) {
            let _ = std::fs::rename(&file, data.join("NOX-log-old.txt"));
        }
        let journal = Journal { file, started: Instant::now() };
        journal.write("app", &format!("========== NOX {} started {} ==========", env!("CARGO_PKG_VERSION"), win::now()));
        let hook = journal.file.clone();
        std::panic::set_hook(Box::new(move |info| append(&hook, &format!("PANIC {info}"))));
        journal
    }

    pub fn write(&self, worker: &str, line: &str) {
        append(&self.file, &format!("{:8.1}s [{worker}] {line}", self.started.elapsed().as_secs_f32()));
    }

    /// Opens the folder with the log selected, ready to be attached to a message
    pub fn show(&self) {
        let explorer = win::env_path("SystemRoot").join("explorer.exe");
        let _ = Command::new(explorer).arg(format!("/select,{}", self.file.display())).spawn();
    }
}

fn append(file: &Path, line: &str) {
    if let Ok(mut out) = std::fs::OpenOptions::new().create(true).append(true).open(file) {
        let _ = write!(out, "{line}\r\n");
    }
}
