fn main() {
    // The website's font (Inter, SIL Open Font License), so the app looks like the rest of ReThink. Copied, not kept
    // twice in the repository.
    let public = std::path::Path::new("../../server/public");
    for (from, to) in [("fonts/Inter.ttf", "ui/fonts/Inter.ttf"), ("licenses/Inter-OFL.txt", "ui/fonts/Inter-OFL.txt")] {
        let (from, to) = (public.join(from), std::path::Path::new(to));
        println!("cargo:rerun-if-changed={}", from.display());
        if from.exists() && !to.exists() {
            std::fs::create_dir_all(to.parent().unwrap()).unwrap();
            std::fs::copy(&from, to).unwrap();
        }
    }
    tauri_build::build()
}
