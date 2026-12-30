//! Pinned downloads: UMU, Proton, WebView2 and msxml6.
use crate::{events, hash, launch, paths::{self, Paths}};
use anyhow::{bail, Context, Result};
use std::{fs, io::IsTerminal, path::{Path, PathBuf}, process::Command, sync::{atomic::{AtomicBool, Ordering}, Arc}, time::{Duration, Instant}};

const UMU_URL: &str = "https://github.com/Open-Wine-Components/umu-launcher/releases/download/1.4.4/umu-launcher-1.4.4-zipapp.tar";
const UMU_TAR_SHA: &str = "eb590691841f7fad3fc3ad8fd5db4ccb87849fe7948e62b28ece7a4ee48cc851";
const PROTON_URL: &str = "https://github.com/Open-Wine-Components/umu-proton/releases/download/UMU-Proton-10.0-4/UMU-Proton-10.0-4.tar.gz";
const PROTON_SHA: &str = "62e99e029a18fa313e6fa63d42390918101730a940e3491c54d9d58cab887c69";
const WEBVIEW_URL: &str = "https://go.microsoft.com/fwlink/p/?LinkId=2124701";
const MSXML_URL: &str = "https://download.microsoft.com/download/2/7/7/277681BE-4048-4A58-ABBA-259C465B1699/msxml6-KB2957482-enu-amd64.exe";
const MSXML_SHA: &str = "260cd870851ffc3c6d10b71691f134e20d8d03ac26073bb36951eacb7aa85897";

/// Replacements for three of Proton's files, with the SHA-256 of the originals they were built for.
/// See wine/README.md.
const COMPAT: [(&str, &str, &[u8]); 3] = [
    ("ntdll.dll", "c4d2e96956434fcd0dd58d5a556e91f4dae27a00b5b1dbc1bb5f6f454c3e9e44", include_bytes!("../wine/ntdll.dll")),
    ("wininet.dll", "01bf670ada9240154dea1bf9db40bee100b94f91ee226ad94baecbfeac690f4f", include_bytes!("../wine/wininet.dll")),
    ("comdlg32.dll", "e44460cf0733e2f3c30cefac4c06307e4c263191b14621fec4a0c3691c403fec", include_bytes!("../wine/comdlg32.dll")),
];

/// (name inside the MSI, folder under C:\windows, installed name, SHA-256)
const MSXML_FILES: [(&str, &str, &str, &str); 4] = [
    ("msxml6.dll.1ECC0691_D2EB_4A33_9CBF_5487E5CB17DB", "system32", "msxml6.dll", "6fb5aead277001403cd01178346253455cdb9926b69f12ee99764ae358d7b21b"),
    ("msxml6r.dll.1ECC0691_D2EB_4A33_9CBF_5487E5CB17DB", "system32", "msxml6r.dll", "6e476a37fcff8ceab3ea9d08b381cc42238b00ad50b0fd05250b621c4ecdbce2"),
    ("msxml6.dll.86F857F6_A743_463D_B2FE_98CB5F727E09", "syswow64", "msxml6.dll", "66fb552089d28797ed74afbff5ab2c739828cf9abb10579a6641d5bd51cdec7b"),
    ("msxml6r.dll.86F857F6_A743_463D_B2FE_98CB5F727E09", "syswow64", "msxml6r.dll", "c4c3e734abbf54424f878457d93e4981f0ef19cfa974aeeacddfa916a508b185"),
];

fn run(cmd: &mut Command) -> Result<()> {
    let status = cmd.status().with_context(|| format!("running {:?}", cmd.get_program()))?;
    if !status.success() {
        bail!("{:?} failed ({status})", cmd.get_program());
    }
    Ok(())
}

/// Reports the size of a growing download while it exists.
struct Reporter(Arc<AtomicBool>);

impl Reporter {
    fn start(name: &str, part: &Path, url: &str) -> Self {
        let (stop, name, part, url) = (Arc::new(AtomicBool::new(false)), name.to_owned(), part.to_owned(), url.to_owned());
        let flag = stop.clone();
        std::thread::spawn(move || {
            let head = Command::new("curl").args(["-sIL", "--proto", "=https", "--max-time", "20"]).arg(&url).output();
            // The last length belongs to the file itself and not to a redirect.
            let total = head.ok().and_then(|o| String::from_utf8_lossy(&o.stdout).lines().rev()
                .find_map(|l| l.to_lowercase().strip_prefix("content-length:")?.trim().parse().ok())).unwrap_or(0);
            while !flag.load(Ordering::Relaxed) {
                events::progress(&name, fs::metadata(&part).map_or(0, |m| m.len()), total);
                std::thread::sleep(Duration::from_millis(500));
            }
        });
        Self(stop)
    }
}

impl Drop for Reporter {
    fn drop(&mut self) {
        self.0.store(true, Ordering::Relaxed);
    }
}

/// Download into the cache, resuming a partial file. A file that fails its pin is removed.
fn fetch(paths: &Paths, name: &str, url: &str, sha: Option<&str>) -> Result<PathBuf> {
    let file = paths.home.join("cache").join(name);
    fs::create_dir_all(file.parent().unwrap())?;
    if !file.exists() {
        println!("Downloading {name}...");
        let part = file.with_file_name(format!("{name}.part"));
        let progress = if std::io::stderr().is_terminal() { "--progress-bar" } else { "-sS" };
        let _reporter = events::windowed().then(|| Reporter::start(name, &part, url));
        run(Command::new("curl").args(["-fL", "--proto", "=https", "--proto-redir", "=https", "--retry", "3", "-C", "-", progress, "-o"]).arg(&part).arg(url))?;
        fs::rename(part, &file)?;
    }
    if let Some(want) = sha {
        let got = hash::file(&file)?;
        if got != want {
            fs::remove_file(&file)?;
            bail!("{name} has SHA-256 {got}, expected {want}; removed it");
        }
    }
    Ok(file)
}

pub fn installed(paths: &Paths) -> bool {
    // Your own Proton build is yours to patch.
    let own = std::env::var_os("SWLAUNCHER_PROTON").is_some();
    paths.umu().is_file() && paths.wine().is_file() && (own || compat_installed(&compat_folder(paths)))
}

fn compat_folder(paths: &Paths) -> PathBuf {
    paths.proton().join("files/lib/wine/x86_64-windows")
}

fn compat_installed(folder: &Path) -> bool {
    COMPAT.iter().all(|(name, _, ours)| fs::read(folder.join(name)).is_ok_and(|now| now == *ours))
}

/// Put the patched files in `folder`. Refuses unless each one is the stock file or already ours.
fn install_compat(folder: &Path) -> Result<()> {
    for (name, stock, ours) in COMPAT {
        let file = folder.join(name);
        let now = fs::read(&file).with_context(|| format!("reading {}", file.display()))?;
        if now == ours {
            continue;
        }
        if hash::bytes(&now) != stock {
            bail!("{} is not the file from UMU-Proton-10.0-4; leaving it alone", file.display());
        }
        fs::write(file.with_extension("dll.stock"), &now)?;
        paths::write_atomic(&file, ours)?;
    }
    Ok(())
}

pub fn install(paths: &Paths) -> Result<()> {
    fs::create_dir_all(&paths.home)?;
    if !paths.umu().is_file() {
        let tar = fetch(paths, "umu-launcher-1.4.4-zipapp.tar", UMU_URL, Some(UMU_TAR_SHA))?;
        run(Command::new("tar").arg("-xf").arg(&tar).arg("-C").arg(&paths.home))?;
    }
    if !paths.wine().is_file() {
        if std::env::var_os("SWLAUNCHER_PROTON").is_some() {
            bail!("SWLAUNCHER_PROTON does not point at a Proton build: {}", paths.proton().display());
        }
        let tar = fetch(paths, "UMU-Proton-10.0-4.tar.gz", PROTON_URL, Some(PROTON_SHA))?;
        println!("Extracting Proton...");
        // Extract aside, then move into place, so an interrupted run is not taken for a full one.
        let aside = paths.home.join("proton.partial");
        if aside.exists() {
            fs::remove_dir_all(&aside)?;
        }
        fs::create_dir_all(&aside)?;
        run(Command::new("tar").arg("-xzf").arg(&tar).arg("-C").arg(&aside))?;
        fs::rename(aside.join("UMU-Proton-10.0-4"), paths.proton())?;
        fs::remove_dir(&aside)?;
        fs::remove_file(tar)?;
    }
    if std::env::var_os("SWLAUNCHER_PROTON").is_none() && !compat_installed(&compat_folder(paths)) {
        println!("Installing the Wine fixes for the 3DEXPERIENCE sign-in and for opening files...");
        install_compat(&compat_folder(paths))?;
        // A prefix made with the stock files holds copies of them.
        let system32 = paths.c().join("windows/system32");
        if system32.join("ntdll.dll").is_file() {
            launch::stop_server(paths)?;
            install_compat(&system32)?;
        }
    }
    if !installed(paths) {
        bail!("UMU or Proton did not unpack as expected in {}", paths.home.display());
    }
    Ok(())
}

/// Evergreen, so Microsoft changes the file and it cannot be pinned. Fetched over HTTPS only.
pub fn webview_installer(paths: &Paths) -> Result<PathBuf> {
    fetch(paths, "MicrosoftEdgeWebView2RuntimeInstallerX64.exe", WEBVIEW_URL, None)
}

pub fn msxml_installed(paths: &Paths) -> bool {
    let windows = paths.c().join("windows");
    MSXML_FILES.iter().all(|(_, dir, name, sha)| hash::file(&windows.join(dir).join(name)).is_ok_and(|h| h == *sha))
}

pub fn install_msxml(paths: &Paths) -> Result<()> {
    let package = fetch(paths, "msxml6-KB2957482-enu-amd64.exe", MSXML_URL, Some(MSXML_SHA))?;
    let dir = paths.home.join("cache/msxml6");
    let mut out = std::ffi::OsString::from("-o");
    out.push(&dir);
    for archive in [package, dir.join("msxml6.msi")] {
        run(Command::new("7z").args(["x", "-y", "-bso0", "-bsp0"]).arg(&out).arg(&archive))?;
    }
    for (key, _, _, sha) in MSXML_FILES {
        if hash::file(&dir.join(key))? != sha {
            bail!("{key} is not the expected file");
        }
    }
    let windows = paths.c().join("windows");
    for (key, folder, name, _) in MSXML_FILES {
        let target = windows.join(folder).join(name);
        let backup = crate::patches::backup_path(&target, "wine-builtin");
        if target.exists() && !backup.exists() {
            fs::copy(&target, &backup)?;
        }
        // Rename into place: the current file may be a link into Proton.
        paths::write_atomic(&target, &fs::read(dir.join(key))?)?;
    }
    Ok(())
}

/// Unpack a ZIP safely. The zip crate checks each entry's CRC as it is read.
pub fn unzip(archive: &Path, target: &Path) -> Result<usize> {
    let mut zip = zip::ZipArchive::new(fs::File::open(archive)?)?;
    fs::create_dir_all(target)?;
    let root = fs::canonicalize(target)?;
    let total = zip.len();
    let mut told = Instant::now();
    for i in 0..total {
        if told.elapsed() > Duration::from_millis(500) {
            events::progress("Unpacking files", i as u64, total as u64);
            told = Instant::now();
        }
        let mut entry = zip.by_index(i)?;
        let name = entry.name().to_owned();
        let Some(rel) = entry.enclosed_name() else { bail!("unsafe path in ZIP: {name}") };
        if entry.is_symlink() || name.contains(['\\', ':']) {
            bail!("unsafe entry in ZIP: {name}");
        }
        let path = root.join(rel);
        let dir = if entry.is_dir() { path.as_path() } else { path.parent().unwrap() };
        fs::create_dir_all(dir)?;
        if !fs::canonicalize(dir)?.starts_with(&root) {
            bail!("a link in {} leads outside it", root.display());
        }
        if !entry.is_dir() {
            if entry.size() > 200 << 20 {
                println!("  [{}/{total}] {name}", i + 1);
            }
            let written = std::io::copy(&mut entry, &mut fs::File::create(&path)?).with_context(|| format!("extracting {name}"))?;
            if written != entry.size() {
                bail!("{name} is incomplete");
            }
        }
    }
    Ok(total)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn archive(dir: &Path, name: &str) -> PathBuf {
        let path = dir.join("a.zip");
        let mut z = zip::ZipWriter::new(fs::File::create(&path).unwrap());
        z.start_file(name, zip::write::SimpleFileOptions::default()).unwrap();
        z.write_all(b"hello hello hello").unwrap();
        z.finish().unwrap();
        path
    }

    #[test]
    fn wine_fixes_only_replace_known_files() {
        let dir = tempfile::tempdir().unwrap();
        for (name, _, ours) in COMPAT {
            // x64 PE files that Wine accepts as its own.
            assert_eq!((&ours[..2], &ours[64..80]), (&b"MZ"[..], &b"Wine builtin DLL"[..]), "{name}");
            fs::write(dir.path().join(name), b"something else").unwrap();
        }
        assert!(install_compat(dir.path()).is_err());
        assert_eq!(fs::read(dir.path().join("ntdll.dll")).unwrap(), b"something else");
        for (name, _, ours) in COMPAT {
            fs::write(dir.path().join(name), ours).unwrap();
        }
        assert!(compat_installed(dir.path()) && install_compat(dir.path()).is_ok());
    }

    #[test]
    fn unzip_checks_paths_and_contents() {
        let dir = tempfile::tempdir().unwrap();
        let out = dir.path().join("out");
        unzip(&archive(dir.path(), "x/y.txt"), &out).unwrap();
        assert_eq!(fs::read(out.join("x/y.txt")).unwrap(), b"hello hello hello");
        assert!(unzip(&archive(dir.path(), "../evil"), &out).is_err());
        assert!(!dir.path().join("evil").exists());

        std::os::unix::fs::symlink(dir.path(), out.join("link")).unwrap();
        assert!(unzip(&archive(dir.path(), "link/evil"), &out).is_err());
        assert!(!dir.path().join("evil").exists());

        // Flip one byte of the compressed data: the CRC check has to notice.
        let path = archive(dir.path(), "z.txt");
        let mut raw = fs::read(&path).unwrap();
        raw[38] ^= 0x10;
        fs::write(&path, raw).unwrap();
        assert!(unzip(&path, &out).is_err());
    }
}
