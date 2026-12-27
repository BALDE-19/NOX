// Live numbers for the dashboard, read natively so they cost next to nothing.
use std::os::windows::process::CommandExt;
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use serde_json::json;
use sysinfo::{Disks, Networks, System};
use tao::event_loop::EventLoopProxy;

use crate::{engine::NO_WINDOW, win, UserEvent};

const EVERY: Duration = Duration::from_secs(2);

pub fn start(proxy: EventLoopProxy<UserEvent>, hidden: Arc<AtomicBool>) {
    std::thread::spawn(move || {
        let mut system = System::new();
        let mut disks = Disks::new_with_refreshed_list();
        let mut networks = Networks::new_with_refreshed_list();
        let drive = format!("{}\\", std::env::var("SystemDrive").unwrap_or_else(|_| "C:".into()));
        let smi = win::env_path("SystemRoot").join(r"System32\nvidia-smi.exe");
        let mut last = Instant::now();
        let mut tick = 0u32;
        let mut gpu: (Option<u32>, Option<u32>) = (None, None);
        system.refresh_cpu_usage();
        loop {
            std::thread::sleep(EVERY);
            if hidden.load(Ordering::Relaxed) {
                continue;
            }
            system.refresh_cpu_usage();
            system.refresh_memory();
            disks.refresh(true);
            networks.refresh(true);
            let seconds = last.elapsed().as_secs_f64().max(0.1);
            last = Instant::now();

            // NVIDIA's own tool is the only dependable temperature source that needs no extra driver
            if tick % 3 == 0 && smi.is_file() {
                let answer = Command::new(&smi)
                    .args(["--query-gpu=utilization.gpu,temperature.gpu", "--format=csv,noheader,nounits"])
                    .creation_flags(NO_WINDOW)
                    .output();
                if let Ok(answer) = answer {
                    let text = String::from_utf8_lossy(&answer.stdout);
                    let mut parts = text.lines().next().unwrap_or("").split(',').map(|p| p.trim().parse::<u32>().ok());
                    gpu = (parts.next().flatten(), parts.next().flatten());
                }
            }
            tick += 1;

            let disk = disks.iter().find(|d| d.mount_point().to_string_lossy().eq_ignore_ascii_case(&drive));
            // the adapter carrying the most traffic is the one in use
            let adapter = networks
                .iter()
                .filter(|(_, n)| n.ip_networks().iter().any(|i| i.addr.is_ipv4() && !i.addr.is_loopback() && !i.addr.to_string().starts_with("169.254")))
                .max_by_key(|(_, n)| n.total_received());
            let ip = adapter.and_then(|(_, n)| n.ip_networks().iter().find(|i| i.addr.is_ipv4()).map(|i| i.addr.to_string()));

            let data = json!({
                "cpu": system.global_cpu_usage(),
                "ramTotal": system.total_memory(),
                "ramUsed": system.used_memory(),
                "diskTotal": disk.map(|d| d.total_space()),
                "diskFree": disk.map(|d| d.available_space()),
                "connected": adapter.is_some(),
                "down": adapter.map(|(_, n)| n.received() as f64 / seconds),
                "up": adapter.map(|(_, n)| n.transmitted() as f64 / seconds),
                "ip": ip,
                "gpu": gpu.0,
                "gpuTemp": gpu.1,
                "uptime": System::uptime(),
            });
            if proxy.send_event(UserEvent::Live(data)).is_err() {
                break;
            }
        }
    });
}
