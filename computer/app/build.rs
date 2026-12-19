fn main() {
    // The commands the dashboard's iPhone Checks page may use: each gets a permission ("allow-check-now" and so on),
    // granted to the dashboard window in main.rs (PAGE_COMMANDS), and to nothing else.
    tauri_build::try_build(tauri_build::Attributes::new().app_manifest(tauri_build::AppManifest::new().commands(&[
        "status", "claim", "claim_status", "cancel_claim", "pair", "prepare_backups", "check_now", "unlink", "set_autostart",
    ])))
    .expect("couldn't build ReThink's window settings")
}
