//! Find this prefix's Wine processes, and close what SOLIDWORKS leaves behind after it exits.
//!
//! The rules come from SM4L's cad_cleanup.py. An open CAD is never touched, however idle it is:
//! it may hold unsaved work.
use crate::paths::Paths;
use anyhow::Result;
use std::{collections::{HashMap, HashSet}, fs, path::{Path, PathBuf}, thread::sleep, time::{Duration, Instant}};

pub const CAD: &str = "sldworks.exe";
const LAUNCHERS: [&str; 3] = ["swxdesktoplauncher.exe", "enoplmcsaclient.exe", "catstart.exe"];
const LEFTOVERS: [&str; 3] = ["viewserverv6.exe", "sldprocmon.exe", "sldexitapp.exe"];
const WEBVIEW: &str = "msedgewebview2.exe";
const WEBVIEW_OWNERS: [&str; 2] = ["--webview-exe-name=swxdesktoplauncher.exe", "--webview-exe-name=sldworks.exe"];
/// Only closed when they descend from something above.
const CHILDREN: [&str; 3] = ["conhost.exe", WEBVIEW, "swcefsubproc.exe"];

/// Quiet time after CAD exits before anything is closed.
const IDLE: f64 = 10.0;
/// A launch chain younger than this may be a sign-in in progress.
const MIN_AGE: f64 = 180.0;
/// A CAD whose main thread is gone for this long hung while exiting.
const HUNG: f64 = 45.0;
/// Wine programs that outlive their wineserver by this long are orphans.
const ORPHAN: f64 = 15.0;

#[derive(Debug, Clone)]
pub struct Proc {
    pub pid: i32,
    pub ppid: i32,
    /// Lower-case file name of the Windows program.
    pub name: String,
    /// Lower-case command line. It can hold sign-in tickets: never print it.
    cmd: String,
    zombie: bool,
    age: f64,
}

fn exe_name(argv: &[u8]) -> String {
    let parts: Vec<&[u8]> = argv.split(|&b| b == 0).collect();
    // Wine starts the launcher below ENOPLMCSAClient with an empty argv[0] and a bare name.
    if parts.len() > 1 && parts[0].is_empty() && parts[1] == b"SWXDesktopLauncher" {
        return "swxdesktoplauncher.exe".into();
    }
    let line = String::from_utf8_lossy(argv).to_lowercase().replace('\0', " ");
    let line = line.trim().trim_start_matches('"');
    line.find(".exe").map(|end| line[..end + 4].rsplit(['\\', '/']).next().unwrap().to_owned()).unwrap_or_default()
}

fn uses_prefix(environ: &[u8], dirs: &[PathBuf]) -> bool {
    use std::os::unix::ffi::OsStrExt;
    environ.split(|&b| b == 0).filter_map(|e| e.strip_prefix(b"WINEPREFIX=")).any(|v| {
        let p = Path::new(std::ffi::OsStr::from_bytes(v));
        dirs.contains(&fs::canonicalize(p).unwrap_or_else(|_| p.into()))
    })
}

fn prefix_dirs(paths: &Paths) -> Vec<PathBuf> {
    [paths.prefix(), paths.pfx()].into_iter().map(|d| fs::canonicalize(&d).unwrap_or(d)).collect()
}

fn pids() -> impl Iterator<Item = PathBuf> {
    fs::read_dir("/proc").into_iter().flatten().flatten().map(|e| e.path())
        .filter(|p| p.file_name().is_some_and(|n| n.as_encoded_bytes().iter().all(u8::is_ascii_digit)))
}

pub fn server_running(paths: &Paths) -> bool {
    let dirs = prefix_dirs(paths);
    pids().any(|p| {
        fs::read_to_string(p.join("comm")).is_ok_and(|c| c.trim() == "wineserver")
            && fs::read(p.join("environ")).is_ok_and(|e| uses_prefix(&e, &dirs))
    })
}

fn read_proc(dir: &Path, dirs: &[PathBuf], uptime: f64, hertz: f64) -> Option<Proc> {
    let stat = String::from_utf8_lossy(&fs::read(dir.join("stat")).ok()?).into_owned();
    let fields: Vec<&str> = stat[stat.rfind(')')? + 2..].split(' ').collect();
    let zombie = fields[0] == "Z";
    // A zombie main thread has no cmdline or environ, but the process's other threads still do.
    let mut sources = vec![dir.to_path_buf()];
    if zombie {
        sources.extend(fs::read_dir(dir.join("task")).into_iter().flatten().flatten().map(|t| t.path()));
    }
    let (raw, env) = sources.iter().find_map(|s| {
        let raw = fs::read(s.join("cmdline")).ok().filter(|r| !r.is_empty())?;
        Some((raw, fs::read(s.join("environ")).ok()?))
    })?;
    let name = exe_name(&raw);
    if name.is_empty() || !uses_prefix(&env, dirs) {
        return None;
    }
    Some(Proc {
        pid: dir.file_name()?.to_str()?.parse().ok()?,
        ppid: fields[1].parse().ok()?,
        name,
        cmd: String::from_utf8_lossy(&raw).to_lowercase().replace('\0', " "),
        zombie,
        age: uptime - fields.get(19)?.parse::<f64>().ok()? / hertz,
    })
}

/// The Wine programs running in this prefix.
pub fn processes(paths: &Paths) -> Vec<Proc> {
    let dirs = prefix_dirs(paths);
    let uptime = fs::read_to_string("/proc/uptime").ok()
        .and_then(|u| u.split(' ').next()?.parse().ok()).unwrap_or(0.0);
    let hertz = unsafe { libc::sysconf(libc::_SC_CLK_TCK) } as f64;
    pids().filter_map(|p| read_proc(&p, &dirs, uptime, hertz))
        // umu-run and Proton's own scripts carry the .exe path as an argument.
        .filter(|p| !p.cmd.contains("umu-run") && !p.cmd.contains("/proton ") && !p.cmd.contains("pressure-vessel") && !p.cmd.contains("pv-adverb") && !p.cmd.contains("srt-bwrap"))
        .collect()
}

/// SOLIDWORKS starts its page renderers once the main window is up.
pub fn cad_ready(paths: &Paths) -> bool {
    processes(paths).iter().any(|p| p.name == "swcefsubproc.exe" && p.cmd.contains("--type=renderer"))
}

/// The vendor's launch chain, between the click and SOLIDWORKS itself.
pub fn launching(paths: &Paths) -> bool {
    processes(paths).iter().any(|p| LAUNCHERS.contains(&&*p.name))
}

pub fn cad_running(paths: &Paths) -> bool {
    processes(paths).iter().any(|p| p.name == CAD)
}

/// What to close now. `exited` is the time since this run saw CAD exit, if it did.
fn plan(procs: &[Proc], exited: Option<f64>) -> Vec<Proc> {
    if procs.iter().any(|p| p.name == CAD) || exited.is_some_and(|t| t < IDLE) {
        return vec![];
    }
    let parents: HashMap<i32, i32> = procs.iter().map(|p| (p.pid, p.ppid)).collect();
    let roots: HashSet<i32> = procs.iter().filter(|p| {
        LAUNCHERS.contains(&&*p.name) || LEFTOVERS.contains(&&*p.name)
            || (p.name == WEBVIEW && WEBVIEW_OWNERS.iter().any(|o| p.cmd.contains(o)))
    }).map(|p| p.pid).collect();
    let below_root = |p: &Proc| {
        let mut up = p.ppid;
        for _ in 0..8 {
            if roots.contains(&up) {
                return true;
            }
            let Some(&next) = parents.get(&up) else { return false };
            up = next;
        }
        false
    };
    // Young, and not something that was already there when CAD exited.
    let young = |p: &Proc| p.age < MIN_AGE && exited.is_none_or(|t| p.age < t);
    let chosen: Vec<Proc> = procs.iter()
        .filter(|p| roots.contains(&p.pid) || (CHILDREN.contains(&&*p.name) && below_root(p))).cloned().collect();
    if chosen.iter().any(|p| LAUNCHERS.contains(&&*p.name) && young(p)) {
        return vec![]; // a start or sign-in is in progress
    }
    chosen.into_iter().filter(|p| !young(p)).collect()
}

fn close(paths: &Paths, chosen: &[Proc], why: &str) {
    for p in chosen {
        println!("closing {} (pid {}): {why}", p.name, p.pid);
        unsafe { libc::kill(p.pid, libc::SIGTERM) };
    }
    sleep(Duration::from_secs(3));
    let alive: HashMap<i32, String> = processes(paths).into_iter().map(|p| (p.pid, p.name)).collect();
    for p in chosen {
        // Compare the name too, in case the pid was reused.
        if alive.get(&p.pid) == Some(&p.name) {
            println!("{} (pid {}) needed SIGKILL", p.name, p.pid);
            unsafe { libc::kill(p.pid, libc::SIGKILL) };
        }
    }
}

pub fn once(paths: &Paths, dry_run: bool) {
    let chosen = plan(&processes(paths), None);
    if chosen.is_empty() {
        println!("Nothing to close.");
    } else if dry_run {
        chosen.iter().for_each(|p| println!("would close {} (pid {}, {:.0} s old)", p.name, p.pid, p.age));
    } else {
        close(paths, &chosen, "left over");
    }
}

/// Run until stopped, as swlauncher-cleanup.service.
pub fn watch(paths: &Paths) -> Result<()> {
    let (mut was_running, mut exited, mut orphaned) = (false, None::<Instant>, None::<Instant>);
    let mut hung: HashMap<i32, Instant> = HashMap::new();
    let since = |t: &Instant| t.elapsed().as_secs_f64();
    loop {
        let procs = processes(paths);
        let running = procs.iter().any(|p| p.name == CAD);
        if was_running && !running {
            exited = Some(Instant::now());
        }
        was_running = running;

        let zombies: Vec<Proc> = procs.iter().filter(|p| p.name == CAD && p.zombie).cloned().collect();
        hung.retain(|pid, _| zombies.iter().any(|z| z.pid == *pid));
        zombies.iter().for_each(|z| { hung.entry(z.pid).or_insert_with(Instant::now); });
        let stuck: Vec<Proc> = zombies.into_iter().filter(|z| since(&hung[&z.pid]) > HUNG).collect();

        if procs.is_empty() || server_running(paths) {
            orphaned = None;
        } else {
            orphaned.get_or_insert_with(Instant::now);
        }

        if !stuck.is_empty() {
            close(paths, &stuck, "hung while exiting");
        } else if orphaned.as_ref().is_some_and(|t| since(t) > ORPHAN) {
            close(paths, &procs, "its wineserver is gone");
        } else {
            let chosen = plan(&procs, exited.as_ref().map(since));
            if !chosen.is_empty() {
                close(paths, &chosen, "left over after CAD exited");
            }
        }
        sleep(Duration::from_secs(5));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(pid: i32, ppid: i32, name: &str, age: f64) -> Proc {
        Proc { pid, ppid, name: name.into(), cmd: name.into(), zombie: false, age }
    }
    fn closes(procs: &[Proc], exited: Option<f64>) -> Vec<i32> {
        plan(procs, exited).iter().map(|p| p.pid).collect()
    }

    #[test]
    fn names() {
        assert_eq!(exe_name(b"C:\\Program Files\\SW\\SLDWORKS.exe\0-x\0"), "sldworks.exe");
        assert_eq!(exe_name(b"\0SWXDesktopLauncher\0-Prfctx\0"), "swxdesktoplauncher.exe");
        assert_eq!(exe_name(b"/usr/bin/bash\0"), "");
    }

    #[test]
    fn open_cad_and_fresh_exits_are_left_alone() {
        let old = p(2, 1, "catstart.exe", 900.0);
        assert!(closes(&[old.clone(), p(3, 1, CAD, 900.0)], None).is_empty());
        assert!(closes(std::slice::from_ref(&old), Some(5.0)).is_empty());
        assert_eq!(closes(&[old], Some(11.0)), [2]);
    }

    #[test]
    fn services_stay_and_children_follow_their_parent() {
        let procs = [
            p(1, 0, "3dexperiencelauncher.exe", 900.0), p(2, 0, "explorer.exe", 900.0),
            p(3, 0, "swxdesktoplauncher.exe", 900.0), p(4, 3, "conhost.exe", 900.0),
            p(5, 1, "conhost.exe", 900.0), p(6, 4, WEBVIEW, 900.0),
        ];
        assert_eq!(closes(&procs, None), [3, 4, 6]);
    }

    #[test]
    fn a_sign_in_in_progress_blocks_everything() {
        let procs = [p(1, 0, "viewserverv6.exe", 900.0), p(2, 0, "catstart.exe", 20.0)];
        assert!(closes(&procs, None).is_empty());
        assert!(closes(&procs, Some(60.0)).is_empty()); // started after the exit
        assert_eq!(closes(&procs, Some(15.0)), [1, 2]); // was there before the exit
    }
}
