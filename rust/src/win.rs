// The few Windows calls NOX needs.
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use windows_sys::Win32::System::LibraryLoader::{LoadLibraryExW, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR, LOAD_LIBRARY_SEARCH_SYSTEM32};
use windows_sys::Win32::UI::WindowsAndMessaging::{AllowSetForegroundWindow, MessageBoxW, ASFW_ANY, IDYES, MB_ICONERROR, MB_ICONWARNING, MB_OK, MB_YESNO};

/// Microsoft's WebView2 loader, carried inside the exe so NOX stays one file
const LOADER: &[u8] = include_bytes!("../vendor/webview2-com-sys-0.38.2/x64/WebView2Loader.dll");

fn wide(text: impl AsRef<std::ffi::OsStr>) -> Vec<u16> {
    text.as_ref().encode_wide().chain(Some(0)).collect()
}

pub fn env_path(name: &str) -> PathBuf {
    std::env::var_os(name).map(PathBuf::from).unwrap_or_default()
}

pub fn load_webview_loader() -> Result<(), String> {
    // NOX runs as administrator, so the DLL goes where only an administrator can write
    let folder = env_path("ProgramFiles").join("NOX");
    let file = folder.join("WebView2Loader.dll");
    if std::fs::read(&file).map(|found| found != LOADER).unwrap_or(true) {
        std::fs::create_dir_all(&folder).map_err(|e| format!("{}: {e}", folder.display()))?;
        std::fs::write(&file, LOADER).map_err(|e| format!("{}: {e}", file.display()))?;
    }
    load(&file)
}

fn load(file: &Path) -> Result<(), String> {
    let name = wide(file);
    let module = unsafe { LoadLibraryExW(name.as_ptr(), std::ptr::null_mut(), LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32) };
    if module.is_null() {
        Err(format!("{}: {}", file.display(), std::io::Error::last_os_error()))
    } else {
        Ok(())
    }
}

fn message(text: &str, style: u32) -> i32 {
    unsafe { MessageBoxW(std::ptr::null_mut(), wide(text).as_ptr(), wide("NOX").as_ptr(), style) }
}

/// Lets the file pickers opened by the engine come to the front instead of hiding behind NOX
pub fn allow_dialogs_in_front() {
    unsafe { AllowSetForegroundWindow(ASFW_ANY) };
}

pub fn error(text: &str) {
    message(text, MB_OK | MB_ICONERROR);
}

pub fn confirm(text: &str) -> bool {
    message(text, MB_YESNO | MB_ICONWARNING) == IDYES
}

pub fn now() -> String {
    let mut t = unsafe { std::mem::zeroed::<windows_sys::Win32::Foundation::SYSTEMTIME>() };
    unsafe { windows_sys::Win32::System::SystemInformation::GetLocalTime(&mut t) };
    format!("{}-{:02}-{:02} {:02}:{:02}:{:02}", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond)
}
