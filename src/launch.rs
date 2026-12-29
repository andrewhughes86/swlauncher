//! Starting programs in the prefix, and the wineserver rules that make it work.
//!
//! * fsync and esync stay off: WebView2 signals events through handles without SYNCHRONIZE.
//! * The persistent wineserver starts on the host, before UMU builds its container. A server inside
//!   one container cannot write the memory of processes in the next one.
//! * That server must not start until the prefix has Proton's default registry, or it replaces the
//!   registry with a nearly empty one when it exits.
use crate::{cleanup, paths::{self, Paths}, patches, registry::{Registry, Value}};
use anyhow::{bail, Context, Result};
use std::{
    fs::{self, File}, os::{fd::AsRawFd, unix::{fs::PermissionsExt, process::CommandExt}},
    path::{Path, PathBuf}, process::{Child, Command, Stdio}, time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

#[derive(Clone, Copy)]
pub enum Hive { User, System }

/// Proton's default registry has about 17,000 keys. One clobbered by an early server has about 80.
const MIN_KEYS: usize = 5000;

pub fn hive_path(paths: &Paths, hive: Hive) -> PathBuf {
    paths.pfx().join(match hive { Hive::User => "user.reg", Hive::System => "system.reg" })
}

pub fn prefix_ready(paths: &Paths) -> bool {
    Registry::open(&hive_path(paths, Hive::System))
        .is_ok_and(|r| r.keys() >= MIN_KEYS && r.has_key_below("Software\\Classes\\CLSID"))
}

/// Proton leaves these out, and CAD's file dialogs crash without a Desktop folder.
fn ensure_folders(paths: &Paths) -> Result<()> {
    let users = paths.c().join("users");
    if users.is_dir() {
        for dir in ["Desktop", "Documents", "Downloads", "Pictures", "Music", "Videos"] {
            let dir = users.join("steamuser").join(dir);
            if dir.symlink_metadata().is_err() {
                fs::create_dir_all(dir)?;
            }
        }
        fs::create_dir_all(users.join("Public/Desktop"))?;
        fs::create_dir_all(users.join("Public/Documents"))?;
    }
    Ok(())
}

fn need_runtime(paths: &Paths) -> Result<()> {
    for file in [paths.umu(), paths.wineserver(), paths.wine()] {
        if !file.is_file() {
            bail!("{} is missing; run `swlauncher setup` first", file.display());
        }
    }
    Ok(())
}

/// umu-run with the settings every launch into this prefix has to share.
pub fn umu(paths: &Paths) -> Command {
    let mut cmd = Command::new(paths.umu());
    cmd.env("WINEPREFIX", paths.prefix()).env("GAMEID", "umu-default").env("PROTONPATH", paths.proton())
        .env("PROTON_NO_FSYNC", "1").env("PROTON_NO_ESYNC", "1")
        .env("PROTON_USE_XALIA", "0").env("PROTON_VERB", "run")
        .current_dir(&paths.home);
    if std::env::var_os("WINEDEBUG").is_none() {
        cmd.env("WINEDEBUG", "-all");
    }
    cmd
}

/// Proton's Wine run directly on the host. Good for console tools; it returns real exit codes.
pub fn wine(paths: &Paths) -> Command {
    let mut cmd = Command::new(paths.wine());
    cmd.env("WINEPREFIX", paths.pfx()).env("WINEFSYNC", "0").env("WINEESYNC", "0");
    if std::env::var_os("WINEDEBUG").is_none() {
        cmd.env("WINEDEBUG", "-all");
    }
    cmd
}

fn server(paths: &Paths, arg: &str) -> Command {
    let mut cmd = Command::new(paths.wineserver());
    cmd.arg(arg).env("WINEPREFIX", paths.pfx()).env("WINEFSYNC", "0").env("WINEESYNC", "0");
    cmd
}

fn wait_server_gone(paths: &Paths, limit: Duration) -> bool {
    let start = Instant::now();
    while cleanup::server_running(paths) {
        if start.elapsed() > limit {
            return false;
        }
        std::thread::sleep(Duration::from_millis(200));
    }
    true
}

pub fn create_prefix(paths: &Paths) -> Result<()> {
    need_runtime(paths)?;
    if !prefix_ready(paths) {
        println!("Creating the Proton prefix. The first run also downloads UMU's runtime...");
        fs::create_dir_all(paths.prefix())?;
        // umu-run's exit status is unreliable here; the registry check below decides.
        umu(paths).arg(paths.proton().join("files/lib/wine/x86_64-windows/cmd.exe"))
            .args(["/c", "exit", "0"]).status().context("running umu-run")?;
        if !wait_server_gone(paths, Duration::from_secs(60)) {
            stop_server(paths)?;
        }
        if !prefix_ready(paths) {
            bail!("the prefix at {} has no healthy registry. Move it aside and try again", paths.prefix().display());
        }
    }
    ensure_folders(paths)
}

/// Stops the prefix's server, which also writes the registry to disk. Ends every program in it.
pub fn stop_server(paths: &Paths) -> Result<()> {
    if cleanup::cad_running(paths) {
        bail!("SOLIDWORKS is running. Save your work and close it first");
    }
    if cad_lock(paths)?.is_none() {
        bail!("SOLIDWORKS is starting. Wait for it, then close it first");
    }
    if cleanup::server_running(paths) {
        server(paths, "-k").status()?;
        if !wait_server_gone(paths, Duration::from_secs(30)) {
            bail!("the prefix's wineserver did not stop");
        }
    }
    Ok(())
}

fn start_server(paths: &Paths) -> Result<()> {
    if cleanup::server_running(paths) {
        return Ok(());
    }
    // The server holds a descriptor for every object of every client.
    unsafe {
        let mut lim = libc::rlimit { rlim_cur: 0, rlim_max: 0 };
        if libc::getrlimit(libc::RLIMIT_NOFILE, &mut lim) == 0 {
            lim.rlim_cur = lim.rlim_max;
            libc::setrlimit(libc::RLIMIT_NOFILE, &lim);
        }
    }
    let status = server(paths, "-p").stdin(Stdio::null()).status()?;
    // 2 means another server won the race, which is fine.
    if !status.success() && status.code() != Some(2) {
        bail!("wineserver failed to start ({status})");
    }
    Ok(())
}

/// Fixes that a Proton prefix refresh can undo. Needs the server stopped.
fn reapply_fixes(paths: &Paths) -> Result<()> {
    if cleanup::server_running(paths) {
        return Ok(());
    }
    let mut reg = Registry::open(&hive_path(paths, Hive::User))?;
    let theme = "Software\\Microsoft\\Windows\\CurrentVersion\\ThemeManager";
    if reg.has_key(theme) && reg.get(theme, "ThemeActive") != Some(Value::Sz("0".into())) {
        reg.set(theme, "ThemeActive", &Value::Sz("0".into()));
        reg.save()?;
    }
    let dll = paths.header_dll();
    if patches::backup_path(&dll, "pre-header-guard").exists() && !patches::comctl_applied(&dll) {
        patches::apply_comctl(&dll)?;
        println!("Re-applied the comctl32 fix after a prefix refresh.");
    }
    Ok(())
}

/// Get the prefix ready for GUI programs, with its persistent server on the host.
fn prepare(paths: &Paths) -> Result<()> {
    create_prefix(paths)?;
    reapply_fixes(paths)?;
    start_server(paths)
}

fn log_dir(paths: &Paths) -> Result<PathBuf> {
    let root = paths.home.join("logs");
    fs::create_dir_all(&root)?;
    // Logs can contain sign-in URLs.
    fs::set_permissions(&root, fs::Permissions::from_mode(0o700))?;
    let now = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
    let dir = root.join(format!("run-{now}-{}", std::process::id()));
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

fn gui_command(paths: &Paths, exe: &Path, args: &[String]) -> Result<Command> {
    let exe = fs::canonicalize(exe).with_context(|| format!("{} not found", exe.display()))?;
    prepare(paths)?;
    let logs = log_dir(paths)?;
    println!("Log folder: {}", logs.display());
    let mut cmd = umu(paths);
    cmd.arg(&exe).args(args).env("PROTON_LOG", "1").env("PROTON_LOG_DIR", &logs)
        .current_dir(exe.parent().unwrap());
    Ok(cmd)
}

/// Start a GUI program and keep going. The umu process may outlive the program, so callers judge
/// the outcome by its results and not by this child.
pub fn spawn_gui(paths: &Paths, exe: &Path, args: &[String]) -> Result<Child> {
    let mut cmd = gui_command(paths, exe, args)?;
    let log = File::create(paths.home.join("logs/last-spawn.log"))?;
    Ok(cmd.stdin(Stdio::null()).stdout(log.try_clone()?).stderr(log).process_group(0).spawn()?)
}

/// Replace this process with a GUI program.
pub fn exec_gui(paths: &Paths, exe: &Path, args: &[String]) -> Result<()> {
    Err(gui_command(paths, exe, args)?.exec().into())
}

/// Held while CAD is starting or open. None when another `swlauncher run` has it.
pub fn cad_lock(paths: &Paths) -> Result<Option<File>> {
    fs::create_dir_all(&paths.home)?;
    let file = File::create(paths.home.join("cad.lock"))?;
    let got = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0;
    Ok(got.then_some(file))
}

pub fn reg_get(paths: &Paths, hive: Hive, key: &str, name: &str) -> Option<Value> {
    Registry::open(&hive_path(paths, hive)).ok()?.get(key, name)
}

/// Set registry values. Edits the files directly when no server runs, and asks Wine when one does.
pub fn reg_set(paths: &Paths, hive: Hive, key: &str, values: &[(&str, Value)]) -> Result<()> {
    if !cleanup::server_running(paths) {
        let mut reg = Registry::open(&hive_path(paths, hive))?;
        values.iter().for_each(|(name, value)| reg.set(key, name, value));
        return reg.save();
    }
    let root = match hive { Hive::User => "HKCU", Hive::System => "HKLM" };
    for (name, value) in values {
        let (kind, data) = match value {
            Value::Sz(s) => ("REG_SZ", s.clone()),
            Value::Dword(d) => ("REG_DWORD", format!("{d:#x}")),
            Value::Other(_) => bail!("unsupported registry type"),
        };
        let status = wine(paths).args(["reg.exe", "add", &format!("{root}\\{key}"), "/v", name, "/t", kind, "/d", &data, "/f"])
            .stdout(Stdio::null()).status()?;
        if !status.success() {
            bail!("could not set {root}\\{key}\\{name}");
        }
    }
    Ok(())
}

/// Take the display variables from the live session: a service may have started with older ones.
pub fn adopt_session_display() {
    let Ok(out) = Command::new("systemctl").args(["--user", "show-environment"]).output() else { return };
    for line in String::from_utf8_lossy(&out.stdout).lines() {
        if let Some((key @ ("DISPLAY" | "WAYLAND_DISPLAY" | "XAUTHORITY"), value)) = line.split_once('=') {
            std::env::set_var(key, value);
        }
    }
}

/// The vendor launcher answers here once its service is up. The website's Open button calls it.
/// The vendor service ignores requests whose Host header lacks the port.
pub fn launcher_answers() -> bool {
    use std::io::{Read, Write};
    let Ok(mut s) = std::net::TcpStream::connect_timeout(&([127, 0, 0, 1], 20250).into(), Duration::from_secs(1)) else { return false };
    let _ = s.set_read_timeout(Some(Duration::from_secs(2)));
    let mut reply = [0; 5];
    s.write_all(b"HEAD / HTTP/1.1\r\nHost: 127.0.0.1:20250\r\nConnection: close\r\n\r\n").is_ok() && s.read_exact(&mut reply).is_ok() && &reply == b"HTTP/"
}

pub fn exec_tray(paths: &Paths) -> Result<()> {
    adopt_session_display();
    if launcher_answers() {
        println!("The 3DEXPERIENCE Launcher is already running.");
        return Ok(());
    }
    if !paths.tray().is_file() {
        bail!("the 3DEXPERIENCE Launcher is not installed yet; run `swlauncher setup`");
    }
    let helper = paths.home.join("bin/launcher-tray.exe");
    crate::paths::write_executable(&helper, patches::TRAY)?;
    let tray = paths.tray().strip_prefix(paths.c())?.display().to_string().replace('/', "\\");
    exec_gui(paths, &helper, &[format!("C:\\{tray}")])
}

pub fn open_url_script(paths: &Paths) -> Result<Vec<u8>> {
    let me = std::env::current_exe()?;
    let client = paths::data_home()?.join("umu/steamrt3/pressure-vessel/bin/steam-runtime-launch-client");
    let quote = |p: &Path| format!("'{}'", p.display().to_string().replace('\'', "'\\''"));
    Ok(format!(
        "#!/bin/sh\n# Written by swlauncher. Wine calls this with a URL, from inside UMU's container or on the host.\n\
         [ -d /run/pressure-vessel ] || exec env SWLAUNCHER_HOME={home} {me} open-url \"$1\"\n\
         exec {client} --host -- env SWLAUNCHER_HOME={home} {me} open-url \"$1\"\n",
        home = quote(&paths.home), me = quote(&me), client = quote(&client)).into_bytes())
}
