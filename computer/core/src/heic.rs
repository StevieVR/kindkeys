//! HEIC pictures, the iPhone camera's usual kind, turned into JPEG with the computer's own HEIC support, so they can
//! be checked like any other: macOS's sips, Windows' imaging (which reads HEIC with Microsoft's HEIF and HEVC
//! extensions, on most PCs already), or heif-convert or ImageMagick on Linux. No HEIC decoder ships with ReThink.

use std::path::Path;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// How long one picture may take, before it's left unchecked.
const TIME_LIMIT: Duration = Duration::from_secs(30);

/// Is this a HEIF picture (HEIC is HEIF with HEVC inside)? Told by its first bytes, not its name.
pub fn is_heif(b: &[u8]) -> bool {
    b.len() > 12 && &b[4..8] == b"ftyp" && matches!(&b[8..12], b"heic" | b"heix" | b"hevc" | b"hevx" | b"heim" | b"heis" | b"hevm" | b"hevs" | b"mif1" | b"msf1")
}

/// The picture as a JPEG, or None if this computer can't read HEIC (or it took too long).
pub fn to_jpeg(heic: &[u8]) -> Option<Vec<u8>> {
    let dir = tempfile::tempdir().ok()?;
    let src = dir.path().join("picture.heic");
    let dst = dir.path().join("picture.jpg");
    std::fs::write(&src, heic).ok()?;
    if !convert(&src, &dst) {
        return None;
    }
    std::fs::read(&dst).ok().filter(|b| !b.is_empty())
}

#[cfg(target_os = "macos")]
fn convert(src: &Path, dst: &Path) -> bool {
    let mut c = Command::new("/usr/bin/sips");
    c.args(["-s", "format", "jpeg"]).arg(src).arg("--out").arg(dst);
    run(c)
}

#[cfg(target_os = "windows")]
fn convert(src: &Path, dst: &Path) -> bool {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let quote = |p: &Path| format!("'{}'", p.display().to_string().replace('\'', "''"));
    // WPF's decoder uses Windows' own imaging codecs. Sent as -EncodedCommand, so nothing in it is read as a command.
    let script = format!(
        "$ErrorActionPreference='Stop'; Add-Type -AssemblyName PresentationCore; \
         $s=[IO.File]::OpenRead({src}); try {{ \
         $d=[Windows.Media.Imaging.BitmapDecoder]::Create($s,[Windows.Media.Imaging.BitmapCreateOptions]::None,[Windows.Media.Imaging.BitmapCacheOption]::OnLoad); \
         $e=New-Object Windows.Media.Imaging.JpegBitmapEncoder; $e.QualityLevel=85; \
         $e.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($d.Frames[0])); \
         $f=[IO.File]::Create({dst}); try {{ $e.Save($f) }} finally {{ $f.Close() }} }} finally {{ $s.Close() }}",
        src = quote(src),
        dst = quote(dst),
    );
    let utf16: Vec<u8> = script.encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
    let mut c = Command::new("powershell.exe");
    c.args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-EncodedCommand", &base64(&utf16)]);
    c.creation_flags(CREATE_NO_WINDOW);
    run(c)
}

#[cfg(all(unix, not(target_os = "macos")))]
fn convert(src: &Path, dst: &Path) -> bool {
    let mut heif = Command::new("heif-convert");
    heif.args(["-q", "85"]).arg(src).arg(dst);
    if run(heif) {
        return true;
    }
    let mut magick = Command::new("magick");
    magick.arg(src).arg(dst);
    if run(magick) {
        return true;
    }
    let mut convert = Command::new("convert");
    convert.arg(src).arg(dst);
    run(convert)
}

/// Runs a converter quietly, stopping it if it takes too long. True if it finished without an error.
fn run(mut c: Command) -> bool {
    let Ok(mut child) = c.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn() else { return false };
    let start = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(status)) => return status.success(),
            Ok(None) if start.elapsed() < TIME_LIMIT => std::thread::sleep(Duration::from_millis(50)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return false;
            }
        }
    }
}

#[cfg(any(target_os = "windows", test))]
fn base64(b: &[u8]) -> String {
    const A: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(b.len().div_ceil(3) * 4);
    for c in b.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        for (i, shift) in [18, 12, 6, 0].into_iter().enumerate() {
            out.push(if i <= c.len() { A[(n >> shift & 63) as usize] as char } else { '=' });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tells_heif_by_its_first_bytes() {
        let mut heic = vec![0, 0, 0, 24];
        heic.extend_from_slice(b"ftypheic\0\0\0\0mif1heic");
        assert!(is_heif(&heic));
        let mut avif = vec![0, 0, 0, 24];
        avif.extend_from_slice(b"ftypavif\0\0\0\0");
        assert!(!is_heif(&avif));
        assert!(!is_heif(b"\xFF\xD8\xFF\xE0 a jpeg"));
        assert!(!is_heif(b"short"));
    }

    #[test]
    fn base64_as_powershell_reads_it() {
        assert_eq!(base64(b""), "");
        assert_eq!(base64(b"f"), "Zg==");
        assert_eq!(base64(b"fo"), "Zm8=");
        assert_eq!(base64(b"foo"), "Zm9v");
        assert_eq!(base64(b"foobar"), "Zm9vYmFy");
    }

    #[test]
    fn nothing_that_isnt_a_picture_comes_back() {
        assert!(to_jpeg(b"not a picture at all").is_none());
    }
}
