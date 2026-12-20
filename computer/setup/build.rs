// ReThink Setup carries the app's own installer (Tauri's, made by the app's build), named by RETHINK_INSTALLER when
// it's built. Without it (a quick check of the code) it carries nothing, and says so if it's run.
use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-env-changed=RETHINK_INSTALLER");
    let out = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR")).join("installer.exe");
    match env::var("RETHINK_INSTALLER") {
        Ok(path) if !path.is_empty() => {
            println!("cargo:rerun-if-changed={path}");
            fs::copy(&path, &out).unwrap_or_else(|e| panic!("couldn't read the installer at {path}: {e}"));
        }
        _ => fs::write(&out, b"").expect("couldn't write an empty installer"),
    }
    tauri_build::build()
}
