//! ReThink for Computers: ReThink's dashboard in a window of its own, the iPhone checks' setup window, and the
//! menu-bar or tray icon. The work is in rethink-core.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::future::Future;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use rethink_core::api::{Api, ApiError, ClaimStatus};
use rethink_core::backup::BackupError;
use rethink_core::check::{self, Checker, Stage};
use rethink_core::iphone::PhoneError;
use rethink_core::store::{Iphone, Store, StoreError};
use rethink_core::CheckError;
use serde::Serialize;
use tauri::menu::{Menu, MenuItem};
use tauri::path::BaseDirectory;
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager, State, WindowEvent};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt};

/// How often the iPhone is checked, when it can be reached.
const CHECK_EVERY: i64 = 4 * 3600;
/// After a check that couldn't reach it, when to try again.
const RETRY_AFTER: i64 = 20 * 60;

struct Shared {
    checker: Arc<Checker>,
    busy: Arc<tokio::sync::Mutex<()>>,
    live: Mutex<Live>,
    /// A link code the dashboard handed over (the parent chose to check an iPhone from this computer), until the
    /// setup window takes it.
    pending: Mutex<Option<String>>,
}

#[derive(Clone, Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
struct Live {
    checking: bool,
    stage: String,
    progress: f64,
}

#[derive(Debug, Serialize)]
struct UiError {
    code: &'static str,
    message: String,
}

impl UiError {
    fn new(code: &'static str, message: impl Into<String>) -> UiError {
        UiError { code, message: message.into() }
    }
}

impl From<CheckError> for UiError {
    fn from(e: CheckError) -> UiError {
        let code = match &e {
            CheckError::Phone(PhoneError::NoService) => "no-service",
            CheckError::Phone(PhoneError::HasBackupPassword) => "backup-password",
            CheckError::Phone(PhoneError::NotTrusted) => "not-trusted",
            CheckError::Phone(PhoneError::NotFound) => "not-found",
            CheckError::Backup(BackupError::WrongPassword) | CheckError::Backup(BackupError::NeedsPassword) => "wrong-password",
            CheckError::Api(ApiError::Unlinked) => "unlinked",
            CheckError::Api(ApiError::Offline(_)) => "offline",
            CheckError::Store(StoreError::Locked) => "locked",
            _ => "error",
        };
        UiError::new(code, sentence(&e.to_string()))
    }
}

/// "the iPhone isn't…" as a sentence for the window.
fn sentence(s: &str) -> String {
    let mut c = s.chars();
    let mut out = match c.next() {
        Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
        None => String::new(),
    };
    if !out.ends_with(['.', '!', '?']) {
        out.push('.');
    }
    out
}

/// Runs work with the iPhone on its own thread and runtime (the iPhone library's futures can stay on one thread).
async fn on_own_thread<T, F, Fut>(f: F) -> Result<T, UiError>
where
    F: FnOnce() -> Fut + Send + 'static,
    Fut: Future<Output = T>,
    T: Send + 'static,
{
    let (tx, rx) = tokio::sync::oneshot::channel();
    std::thread::spawn(move || {
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().expect("a runtime");
        let _ = tx.send(rt.block_on(f()));
    });
    rx.await.map_err(|_| UiError::new("error", "Something went wrong. Try again."))
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct StatusView {
    /// link, approve, connect, backups or home.
    screen: &'static str,
    child_name: Option<String>,
    iphone: Option<Iphone>,
    last_check: Option<i64>,
    last_error: Option<String>,
    next_check: Option<i64>,
    computer_name: String,
    os: &'static str,
    photos: bool,
    autostart: bool,
    live: Live,
}

#[tauri::command]
fn status(app: AppHandle, s: State<'_, Arc<Shared>>) -> StatusView {
    let store = &s.checker.store;
    let st = store.state();
    let secrets = store.secrets().unwrap_or_default();
    let screen = if secrets.device_token.is_none() {
        if st.claim_id.is_some() { "approve" } else { "link" }
    } else if st.iphone.is_none() || secrets.pairing.is_none() {
        "connect"
    } else if secrets.backup_password.is_none() {
        "backups"
    } else {
        "home"
    };
    StatusView {
        screen,
        child_name: st.child_name.clone(),
        iphone: st.iphone.clone(),
        last_check: st.last_check,
        last_error: st.last_error.clone().map(|e| sentence(&e)),
        next_check: next_check(&st),
        computer_name: check::this_computer().0,
        os: std::env::consts::OS,
        photos: s.checker.photos_available(),
        autostart: app.autolaunch().is_enabled().unwrap_or(false),
        live: s.live.lock().unwrap().clone(),
    }
}

fn next_check(st: &rethink_core::store::State) -> Option<i64> {
    let after_success = st.last_check.map(|t| t + CHECK_EVERY).unwrap_or(0);
    let after_attempt = st.last_attempt.map(|t| t + RETRY_AFTER).unwrap_or(0);
    Some(after_success.max(after_attempt).max(check::now()))
}

#[tauri::command]
async fn claim(code: String, s: State<'_, Arc<Shared>>) -> Result<String, UiError> {
    let digits: String = code.chars().filter(|c| c.is_ascii_digit()).collect();
    if digits.len() != 6 {
        return Err(UiError::new("code", "Type the 6-digit code from ReThink."));
    }
    Ok(s.checker.claim(&digits).await?)
}

#[tauri::command]
async fn claim_status(s: State<'_, Arc<Shared>>) -> Result<String, UiError> {
    Ok(match s.checker.claim_status().await? {
        ClaimStatus::Waiting => "waiting".into(),
        ClaimStatus::Approved { .. } => "approved".into(),
        ClaimStatus::Ended(why) => format!("ended:{why}"),
    })
}

#[tauri::command]
fn cancel_claim(s: State<'_, Arc<Shared>>) -> Result<(), UiError> {
    let store = &s.checker.store;
    let mut st = store.state();
    st.claim_id = None;
    store.save_state(&st).map_err(CheckError::from)?;
    Ok(())
}

#[tauri::command]
async fn pair(app: AppHandle, s: State<'_, Arc<Shared>>) -> Result<Iphone, UiError> {
    let checker = s.checker.clone();
    let _busy = s.busy.clone().try_lock_owned().map_err(|_| UiError::new("busy", "ReThink is checking the iPhone. Try again when it's done."))?;
    on_own_thread(move || async move {
        checker.pair(move |what| {
            let _ = app.emit_to(SETUP, "pair-waiting", what.to_string());
        })
        .await
    })
    .await?
    .map_err(UiError::from)
}

#[tauri::command]
async fn prepare_backups(password: Option<String>, s: State<'_, Arc<Shared>>) -> Result<(), UiError> {
    let checker = s.checker.clone();
    let _busy = s.busy.clone().try_lock_owned().map_err(|_| UiError::new("busy", "ReThink is checking the iPhone. Try again when it's done."))?;
    on_own_thread(move || async move { checker.prepare_backups(password).await }).await?.map_err(UiError::from)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ReportView {
    messages: usize,
    pictures: usize,
    alerts: usize,
}

#[tauri::command]
async fn check_now(app: AppHandle, s: State<'_, Arc<Shared>>) -> Result<ReportView, UiError> {
    run_check(app, s.inner().clone()).await
}

async fn run_check(app: AppHandle, s: Arc<Shared>) -> Result<ReportView, UiError> {
    let busy = s.busy.clone().try_lock_owned().map_err(|_| UiError::new("busy", "ReThink is already checking the iPhone."))?;
    let set = {
        let (app, s) = (app.clone(), s.clone());
        move |checking: bool, stage: &str, progress: f64| {
            let live = Live { checking, stage: stage.into(), progress };
            *s.live.lock().unwrap() = live.clone();
            let _ = app.emit_to(SETUP, "live", live);
        }
    };
    set(true, "finding", 0.0);
    let stage = {
        let set = set.clone();
        Arc::new(move |st: Stage| match st {
            Stage::Finding => set(true, "finding", 0.0),
            Stage::BackingUp(p) => set(true, "backing-up", p),
            Stage::Reading => set(true, "reading", 100.0),
            Stage::Sending => set(true, "sending", 100.0),
        }) as Arc<dyn Fn(Stage) + Send + Sync>
    };
    let checker = s.checker.clone();
    let result = on_own_thread(move || async move {
        let _busy = busy;
        checker.check(stage).await
    })
    .await;
    set(false, "", 0.0);
    let report = result?.map_err(UiError::from);
    if matches!(&report, Err(e) if e.code == "unlinked") {
        // The parent removed this computer: start again from the beginning.
        let _ = s.checker.store.erase();
    }
    let _ = app.emit_to(SETUP, "changed", ());
    report.map(|r| ReportView { messages: r.messages, pictures: r.pictures, alerts: r.alerts })
}

#[tauri::command]
async fn unlink(s: State<'_, Arc<Shared>>) -> Result<(), UiError> {
    let _busy = s.busy.clone().try_lock_owned().map_err(|_| UiError::new("busy", "ReThink is checking the iPhone. Try again when it's done."))?;
    Ok(s.checker.unlink().await?)
}

/// The link code the dashboard handed over, if there's one waiting: the setup window links with it.
#[tauri::command]
fn take_pending_link(s: State<'_, Arc<Shared>>) -> Option<String> {
    s.pending.lock().ok().and_then(|mut p| p.take())
}

#[tauri::command]
fn set_autostart(app: AppHandle, on: bool) -> Result<bool, UiError> {
    let a = app.autolaunch();
    let r = if on { a.enable() } else { a.disable() };
    r.map_err(|e| UiError::new("error", e.to_string()))?;
    Ok(a.is_enabled().unwrap_or(on))
}

/// The setup window (this app's own pages, which can use its commands); the dashboard window is "main".
const SETUP: &str = "setup";

fn show(app: &AppHandle) {
    show_window(app, "main");
}

fn show_window(app: &AppHandle, label: &str) {
    if let Some(w) = app.get_webview_window(label) {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

/**
 * The main window: ReThink's dashboard, the website as it is on a computer, from ReThink's server. It can't use this
 * app's commands, and it can only go to ReThink's own pages (and Cloudflare's robot check). One address is special:
 * when the parent chooses to check an iPhone from this computer, the dashboard goes to /desktop/iphone with a fresh
 * link code, which is handed to the setup window, and the dashboard stays where it is.
 */
fn dashboard(app: &AppHandle) -> tauri::Result<()> {
    let site: tauri::Url = rethink_core::api::server().parse().expect("ReThink's address");
    let home = site.clone();
    let handle = app.clone();
    // On Windows and Linux the window has ReThink's own title bar, drawn by the dashboard, instead of the system's (a
    // Mac keeps its own). If the dashboard can't draw it (no connection, say), the system's comes back.
    let framed = cfg!(not(target_os = "macos"));
    let drawn = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let seen = drawn.clone();
    // The dashboard may move, minimise, maximise and close its own window, for its title bar, and nothing else.
    app.add_capability(tauri::ipc::CapabilityBuilder::new("dashboard-window")
        .remote(format!("{}://{}/*", site.scheme(), site.authority()))
        .window("main")
        .permission("core:window:allow-start-dragging")
        .permission("core:window:allow-minimize")
        .permission("core:window:allow-toggle-maximize")
        .permission("core:window:allow-is-maximized")
        .permission("core:window:allow-close"))?;
    tauri::WebviewWindowBuilder::new(app, "main", tauri::WebviewUrl::External(home))
        .title("ReThink")
        .inner_size(1200.0, 820.0)
        .min_inner_size(760.0, 560.0)
        .center()
        .visible(false)
        .decorations(!framed)
        // Tells the dashboard it's in this app, so it offers to check an iPhone from here, signs in with Google in
        // the computer's browser, and draws the window's title bar. Nothing else is shared.
        .initialization_script(if framed {
            "window.RETHINK_DESKTOP = { iphoneChecks: true, google: true, frame: \"buttons\" };"
        } else {
            "window.RETHINK_DESKTOP = { iphoneChecks: true, google: true };"
        })
        .on_page_load(move |window, payload| {
            if framed && payload.event() == tauri::webview::PageLoadEvent::Finished {
                let drawn = drawn.clone();
                tauri::async_runtime::spawn(async move {
                    tokio::time::sleep(Duration::from_millis(2500)).await;
                    if !drawn.load(std::sync::atomic::Ordering::SeqCst) { let _ = window.set_decorations(true); }
                });
            }
        })
        .on_navigation(move |to| {
            // The dashboard has drawn its title bar.
            if to.origin() == site.origin() && to.path() == "/desktop/frame" {
                seen.store(true, std::sync::atomic::Ordering::SeqCst);
                if let Some(w) = handle.get_webview_window("main") { let _ = w.set_decorations(false); }
                return false;
            }
            if to.origin() == site.origin() && to.path() == "/desktop/google" {
                let keep: Vec<(String, String)> = to.query_pairs().filter(|(k, _)| k == "state" || k == "challenge" || k == "terms")
                    .map(|(k, v)| (k.into_owned(), v.into_owned())).collect();
                google_sign_in(handle.clone(), site.clone(), keep);
                return false;
            }
            if to.origin() == site.origin() && to.path() == "/desktop/iphone" {
                let code: String = to.query_pairs().find(|(k, _)| k == "code").map(|(_, v)| v.chars().filter(|c| c.is_ascii_digit()).take(6).collect()).unwrap_or_default();
                if code.len() == 6 {
                    let s = handle.state::<Arc<Shared>>();
                    if let Ok(mut p) = s.pending.lock() { *p = Some(code); }
                    let _ = handle.emit_to(SETUP, "pending-link", ());
                    show_window(&handle, SETUP);
                }
                return false;
            }
            to.origin() == site.origin() || to.host_str() == Some("challenges.cloudflare.com")
        })
        .build()?;
    Ok(())
}

/**
 * Sign in with Google, in the computer's own browser (Google doesn't sign in inside apps). The browser comes back to
 * a one-time address on this computer only (127.0.0.1, a port of its own); its answer goes to the dashboard, which
 * checks it's for the sign-in it started and finishes it with a secret only the dashboard has.
 */
fn google_sign_in(app: AppHandle, site: tauri::Url, query: Vec<(String, String)>) {
    use std::io::{Read, Write};
    std::thread::spawn(move || {
        let Ok(listener) = std::net::TcpListener::bind(("127.0.0.1", 0)) else { return };
        let Ok(port) = listener.local_addr().map(|a| a.port()) else { return };
        let Ok(mut start) = site.join("/v1/auth/google/start") else { return };
        start.query_pairs_mut().append_pair("app", "desktop").append_pair("port", &port.to_string()).extend_pairs(query.iter());
        if open_in_browser(start.as_str()).is_err() || listener.set_nonblocking(true).is_err() { return; }
        let until = std::time::Instant::now() + Duration::from_secs(10 * 60);
        while std::time::Instant::now() < until {
            let mut stream = match listener.accept() {
                Ok((stream, _)) => stream,
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => { std::thread::sleep(Duration::from_millis(200)); continue; }
                Err(_) => return,
            };
            let _ = stream.set_nonblocking(false);
            let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
            let mut buf = [0u8; 4096];
            let n = stream.read(&mut buf).unwrap_or(0);
            let head = String::from_utf8_lossy(&buf[..n]);
            let path = head.lines().next().and_then(|l| l.strip_prefix("GET ")).and_then(|l| l.split(' ').next()).unwrap_or("");
            let Some(q) = path.strip_prefix("/google?") else {
                let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                continue;
            };
            // Only what the dashboard needs, encoded again.
            let Ok(mut answer) = tauri::Url::parse(&format!("http://answer/?{q}")) else { return };
            let pairs: Vec<(String, String)> = answer.query_pairs().filter(|(k, _)| k == "code" || k == "state" || k == "error")
                .map(|(k, v)| (k.into_owned(), v.into_owned())).collect();
            answer.query_pairs_mut().clear().extend_pairs(pairs.iter());
            let signed_in = pairs.iter().any(|(k, _)| k == "code");
            let page = format!("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>ReThink</title></head>\
<body style=\"margin:0;padding:64px 16px;background:#f4f5f7;font-family:-apple-system,Segoe UI,Roboto,sans-serif;color:#111;text-align:center\">\
<p style=\"font-size:22px;font-weight:600;margin:0 0 8px\">{}</p><p style=\"color:#5e6573;margin:0\">You can close this tab and go back to ReThink.</p></body></html>",
                if signed_in { "Signed in with Google" } else { "Didn't sign in with Google" });
            let _ = stream.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{page}", page.len()).as_bytes());
            let mut back = site.clone();
            back.set_path("/");
            back.set_query(None);
            back.set_fragment(Some(&format!("google&{}", answer.query().unwrap_or(""))));
            if let Some(w) = app.get_webview_window("main") { let _ = w.navigate(back); }
            show(&app);
            return;
        }
    });
}

/// Opens an address in the computer's own browser.
fn open_in_browser(url: &str) -> std::io::Result<()> {
    #[cfg(target_os = "windows")]
    let mut c = std::process::Command::new("rundll32.exe");
    #[cfg(target_os = "windows")]
    c.args(["url.dll,FileProtocolHandler", url]);
    #[cfg(target_os = "macos")]
    let mut c = std::process::Command::new("/usr/bin/open");
    #[cfg(target_os = "macos")]
    c.arg(url);
    #[cfg(all(unix, not(target_os = "macos")))]
    let mut c = std::process::Command::new("xdg-open");
    #[cfg(all(unix, not(target_os = "macos")))]
    c.arg(url);
    c.spawn().map(|_| ())
}

/// Checks when one is due, in the background, for as long as the app runs.
fn schedule(app: AppHandle, s: Arc<Shared>) {
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(20)).await;
        loop {
            let st = s.checker.store.state();
            let ready = {
                let secrets = s.checker.store.secrets().unwrap_or_default();
                secrets.device_token.is_some() && secrets.pairing.is_some() && secrets.backup_password.is_some() && st.iphone.is_some()
            };
            if ready && next_check(&st).is_some_and(|t| t <= check::now()) {
                let _ = run_check(app.clone(), s.clone()).await;
            }
            tokio::time::sleep(Duration::from_secs(5 * 60)).await;
        }
    });
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show(app)))
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, Some(vec!["--hidden"])))
        .setup(|app| {
            let store = Store::open(&Store::default_dir())?;
            let model = app.path().resolve("resources/photo_check.onnx", BaseDirectory::Resource).ok();
            let checker = Arc::new(Checker::new(store, Api::new(), model.as_deref()));
            let shared = Arc::new(Shared {
                checker, busy: Arc::new(tokio::sync::Mutex::new(())), live: Mutex::new(Live::default()), pending: Mutex::new(None),
            });
            app.manage(shared.clone());
            // The setup window draws its own title bar on Windows and Linux too (ui/app.js).
            #[cfg(not(target_os = "macos"))]
            if let Some(w) = app.get_webview_window(SETUP) { let _ = w.set_decorations(false); }
            dashboard(app.handle())?;

            let open = MenuItem::with_id(app, "open", "Open ReThink", true, None::<&str>)?;
            let iphone = MenuItem::with_id(app, "iphone", "iPhone Checks…", true, None::<&str>)?;
            let check_now_item = MenuItem::with_id(app, "check", "Check the iPhone Now", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Quit ReThink", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&open, &iphone, &check_now_item, &quit])?;
            let mut tray = TrayIconBuilder::with_id("main").tooltip("ReThink").menu(&menu).on_menu_event(|app, event| match event.id.as_ref() {
                "open" => show(app),
                "iphone" => show_window(app, SETUP),
                "check" => {
                    let app = app.clone();
                    let s = app.state::<Arc<Shared>>().inner().clone();
                    tauri::async_runtime::spawn(async move {
                        let _ = run_check(app, s).await;
                    });
                }
                "quit" => app.exit(0),
                _ => {}
            });
            if let Some(icon) = app.default_window_icon() {
                tray = tray.icon(icon.clone());
            }
            tray.build(app)?;

            // Opened at login, it stays in the menu bar or tray; opened by the person, it shows its window.
            if !std::env::args().any(|a| a == "--hidden") {
                show(app.handle());
            }
            schedule(app.handle().clone(), shared);
            Ok(())
        })
        .on_window_event(|window, event| {
            // Closing the window keeps ReThink checking in the background.
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .invoke_handler(tauri::generate_handler![status, claim, claim_status, cancel_claim, pair, prepare_backups, check_now, unlink, set_autostart, take_pending_link])
        .run(tauri::generate_context!())
        .expect("ReThink couldn't start");
}
