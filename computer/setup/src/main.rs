// ReThink Setup: installs ReThink for Computers on Windows, in a window with ReThink's own look (ui/). It carries the
// app's own installer (Tauri's, made by the app's build; see build.rs) and runs it quietly, which puts ReThink in the
// person's own programs folder (no administrator needed), adds it to the Start menu and the desktop, closes it first
// if it's open, and lists it in Settings > Apps for uninstalling. Windows without WebView2 (some old Windows 10) can't
// show this window, so there the carried installer runs as it is, and adds WebView2 itself.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;
use std::time::Duration;

use serde::Serialize;
use winreg::enums::HKEY_CURRENT_USER;
use winreg::RegKey;

/// The app's own installer, for this version.
static INSTALLER: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/installer.exe"));
const VERSION: &str = env!("CARGO_PKG_VERSION");
/// Where the app's installer lists ReThink once it's installed (for the person only, so under HKEY_CURRENT_USER).
const UNINSTALL_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Uninstall\ReThink";
const NO_WINDOW: u32 = 0x0800_0000;

/// What the window asks first: this version, and what's on the computer already.
#[derive(Serialize)]
struct Info {
    version: &'static str,
    /// "new", "update" (an older one), "same" or "newer"
    state: &'static str,
    installed: Option<String>,
}

/// ReThink as it's installed now: its version and its program.
fn installed() -> Option<(String, PathBuf)> {
    let key = RegKey::predef(HKEY_CURRENT_USER).open_subkey(UNINSTALL_KEY).ok()?;
    let version: String = key.get_value("DisplayVersion").ok()?;
    let dir: String = key.get_value("InstallLocation").ok()?;
    let program: String = key.get_value("MainBinaryName").unwrap_or_else(|_| "rethink.exe".into());
    Some((version, PathBuf::from(dir.trim_matches('"')).join(program)))
}

fn numbers(version: &str) -> Vec<u64> {
    version.split(['.', '-', '+']).map_while(|n| n.parse().ok()).collect()
}

#[tauri::command]
fn info() -> Info {
    let found = installed().filter(|(_, program)| program.exists()).map(|(v, _)| v);
    let state = match &found {
        None => "new",
        Some(v) => match numbers(v).cmp(&numbers(VERSION)) {
            std::cmp::Ordering::Less => "update",
            std::cmp::Ordering::Equal => "same",
            std::cmp::Ordering::Greater => "newer",
        },
    };
    Info { version: VERSION, state, installed: found }
}

/// Puts the carried installer in a folder of its own in the temporary files, runs it (quietly, or as it is), and
/// tidies it away again.
fn run_installer(quietly: bool) -> Result<(), String> {
    if INSTALLER.is_empty() {
        return Err("This copy of ReThink Setup has nothing to install. Download it again from the ReThink website.".into());
    }
    let dir = std::env::temp_dir().join(format!("ReThink Setup {}", std::process::id()));
    let path = dir.join("ReThink installer.exe");
    std::fs::create_dir_all(&dir)
        .and_then(|_| std::fs::write(&path, INSTALLER))
        .map_err(|e| format!("ReThink Setup couldn't unpack ReThink ({e}). Check there's space on this computer, then try again."))?;
    let mut command = Command::new(&path);
    if quietly {
        command.arg("/S").creation_flags(NO_WINDOW);
    }
    let status = command.status();
    let _ = std::fs::remove_dir_all(&dir);
    match status {
        Ok(s) if s.success() => Ok(()),
        // The installer stops (2) when ReThink is open and won't close, or a newer one is installed.
        Ok(s) if s.code() == Some(2) => Err("ReThink is open and couldn't be closed. Quit it from its icon by the clock, then try again.".into()),
        Ok(s) => Err(format!("The installer stopped before it finished (code {}). Try again.", s.code().unwrap_or(-1))),
        Err(e) => Err(format!("The installer couldn't start ({e}). Your antivirus may have stopped it.")),
    }
}

#[tauri::command]
async fn install() -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(|| run_installer(true)).await.map_err(|e| e.to_string())??;
    match installed() {
        Some((_, program)) if program.exists() => Ok(()),
        _ => Err("The installer finished, but ReThink wasn't found afterwards. Try again.".into()),
    }
}

#[tauri::command]
fn open_app(app: tauri::AppHandle) -> Result<(), String> {
    let (_, program) = installed().filter(|(_, p)| p.exists()).ok_or("ReThink isn't installed yet.")?;
    let mut command = Command::new(&program);
    if let Some(dir) = program.parent() {
        command.current_dir(dir);
    }
    command.spawn().map_err(|e| format!("ReThink couldn't be opened ({e})."))?;
    app.exit(0);
    Ok(())
}

// The window's own buttons, and moving it (it has no system title bar).
#[tauri::command]
fn drag(window: tauri::WebviewWindow) {
    let _ = window.start_dragging();
}

#[tauri::command]
fn minimize(window: tauri::WebviewWindow) {
    let _ = window.minimize();
}

#[tauri::command]
fn quit(app: tauri::AppHandle) {
    app.exit(0);
}

/// The page is drawn: show the window (hidden until then, so it never flashes white).
#[tauri::command]
fn ready(window: tauri::WebviewWindow) {
    let _ = window.show();
    let _ = window.set_focus();
}

fn main() {
    if tauri::webview_version().is_err() {
        let _ = run_installer(false);
        return;
    }
    tauri::Builder::default()
        .setup(|app| {
            let window = tauri::WebviewWindowBuilder::new(app.handle(), "setup", tauri::WebviewUrl::App("index.html".into()))
                .title("ReThink Setup")
                .inner_size(480.0, 300.0)
                .resizable(false)
                .maximizable(false)
                .decorations(false)
                .shadow(true)
                .center()
                .visible(false)
                // The window's browser keeps its files with the temporary files, not beside the person's programs.
                .data_directory(std::env::temp_dir().join("ReThink Setup"))
                .build()?;
            // In case the page never says it's ready, the window shows anyway.
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_secs(4));
                let _ = window.show();
            });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![info, install, open_app, drag, minimize, quit, ready])
        .run(tauri::generate_context!())
        .expect("ReThink Setup couldn't start");
}
