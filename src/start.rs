//! Start SOLIDWORKS as the vendor's desktop shortcut does. No browser and no Open button: the
//! vendor's launcher reuses the remembered sign-in, or shows its own sign-in window.
use crate::{cleanup, desktop, events, launch::{self, Hive}, paths::Paths, redact, registry::Value};
use anyhow::{bail, Context, Result};
use std::{collections::HashSet, fs, path::PathBuf, thread::sleep, time::{Duration, Instant}};

const SERVERS: &str = "Software\\Dassault Systemes\\SolidWorksPDM\\Servers\\3DEXPERIENCE";

#[derive(Debug, PartialEq)]
struct Platform {
    tenant: String,
    space: String,
    apps: String,
    registry: String,
}

/// https://oi1-usw1-makers-ifwe.3dexperience.3ds.com -> tenant OI1, region usw1-makers, and the
/// other services beside it.
fn from_address(url: &str) -> Option<Platform> {
    let host = url.trim().strip_prefix("https://")?.split(['/', ':', '?', '#']).next()?;
    let (name, domain) = host.split_once('.')?;
    let (tenant, rest) = name.split_once('-')?;
    let (region, _service) = rest.rsplit_once('-')?;
    (domain == "3dexperience.3ds.com" && !tenant.is_empty() && !region.is_empty()).then(|| Platform {
        tenant: tenant.to_uppercase(),
        space: format!("https://{tenant}-{region}-space.{domain}:443/enovia"),
        apps: format!("https://{tenant}-{region}-compass.{domain}:443/enovia/resources/AppsMngt"),
        registry: format!("https://{region}-registry.{domain}"),
    })
}

/// What the vendor saved at the last sign-in, else what follows from the platform address.
fn platform(paths: &Paths) -> Result<Platform> {
    let saved = |name: &str| match launch::reg_get(paths, Hive::User, SERVERS, name) {
        Some(Value::Sz(s)) if !s.is_empty() && !s.contains(['"', ' ']) => Some(s),
        _ => None,
    };
    if let (Some(tenant), Some(space), Some(apps), Some(registry)) =
        (saved("Tenant"), saved("SpaceURL"), saved("MyAppsURL"), saved("RegistryURL"))
    {
        return Ok(Platform { tenant: tenant.to_uppercase(), space, apps, registry });
    }
    let url = fs::read_to_string(paths.platform_url()).context("your platform address is not saved yet; run the setup assistant")?;
    from_address(&url).with_context(|| format!("cannot tell the platform's services from {}. It should look like \
        https://oi000123456-usw1-makers-ifwe.3dexperience.3ds.com", url.trim()))
}

fn arguments(p: &Platform) -> Vec<String> {
    let object = format!("-Url={} -Prfctx  --AppName=\"SWXCSWK_AP\" -MyAppsURL={} -tenant={} -monoapp -RegistryUrl={reg} -3DRegistryURL={reg}",
        p.space, p.apps, p.tenant, reg = p.registry);
    ["-run", "SWXDesktopLauncher.exe", "-object", &object, "-nowindow"].map(String::from).to_vec()
}

/// New whole lines of the log that SWXDesktopLauncher opened for this start.
struct SignInLog {
    dir: PathBuf,
    old: HashSet<PathBuf>,
    read: usize,
}

impl SignInLog {
    fn files(dir: &PathBuf) -> impl Iterator<Item = PathBuf> {
        fs::read_dir(dir).into_iter().flatten().flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|e| e == "log"))
    }
    fn new(paths: &Paths) -> Self {
        let dir = paths.sign_in_logs();
        Self { old: Self::files(&dir).collect(), dir, read: 0 }
    }
    fn next(&mut self) -> Vec<String> {
        let Some(file) = Self::files(&self.dir).filter(|f| !self.old.contains(f)).min() else { return vec![] };
        let data = fs::read(file).unwrap_or_default();
        let fresh = data.get(self.read..).unwrap_or_default();
        let Some(end) = fresh.iter().rposition(|b| *b == b'\n') else { return vec![] };
        self.read += end + 1;
        String::from_utf8_lossy(&fresh[..end]).replace('\0', "").lines().map(|l| l.trim_end().to_owned()).collect()
    }
}

/// The few lines worth showing: "14:18:43 [2164] info Login Success" and errors.
fn worth_showing(line: &str) -> bool {
    let text = line.splitn(4, ' ').nth(3).unwrap_or_default();
    ["Login", "PreLaunch", "Launch", "Run Begin", "Offline"].iter().any(|w| text.starts_with(w)) || line.contains("] error ")
}

fn free_memory_gb() -> f64 {
    let info = fs::read_to_string("/proc/meminfo").unwrap_or_default();
    info.lines().find_map(|l| l.strip_prefix("MemAvailable:")?.split_whitespace().next()?.parse::<f64>().ok()).unwrap_or(f64::MAX) / 1048576.0
}

/// Start SOLIDWORKS and return once its window is up. Reports each stage as it is reached.
pub fn run(paths: &Paths) -> Result<()> {
    if !paths.cad().is_file() {
        bail!("SOLIDWORKS is not installed yet; run the setup assistant");
    }
    let Some(_lock) = launch::cad_lock(paths)? else { bail!("SOLIDWORKS is already starting") };
    if cleanup::cad_running(paths) {
        bail!("SOLIDWORKS is already running. If you do not see it, try Alt+Tab");
    }
    // The launcher service lives in the prefix. If it answers but its server cannot be seen, then
    // /proc is hidden from us (a sandbox), and an open SOLIDWORKS would be missed. A second one can
    // use up the memory of the whole computer.
    if launch::launcher_answers() && !cleanup::server_running(paths) {
        bail!("cannot see which Windows programs are running, so starting SOLIDWORKS is not safe. Run swlauncher outside a sandbox");
    }
    let catstart = paths.catstart().context("the 3DEXPERIENCE platform is not installed; run the setup assistant")?;
    let arguments = arguments(&platform(paths)?);
    let memory = free_memory_gb();
    if memory < 3.0 {
        println!("Only {memory:.1} GB of memory is free. SOLIDWORKS will be slow; close your browser and other large programs.");
    }

    events::stage("services", "Starting the 3DEXPERIENCE Launcher...");
    desktop::cosmic_floating()?;
    desktop::systemctl(&["start", desktop::CLEANUP]);
    if !launch::launcher_answers() {
        desktop::systemctl(&["start", desktop::TRAY]);
        let start = Instant::now();
        while !launch::launcher_answers() {
            if start.elapsed() > Duration::from_secs(90) {
                println!("It does not answer yet; see `journalctl --user -u {}`. Continuing without it.", desktop::TRAY);
                break;
            }
            sleep(Duration::from_millis(500));
        }
    }

    events::stage("signin", "Signing in...");
    let mut log = SignInLog::new(paths);
    launch::spawn_gui(paths, &catstart, &arguments)?;
    let (start, mut seen, mut last_seen, mut signed_in, mut waiting) = (Instant::now(), false, Instant::now(), false, false);
    while !cleanup::cad_running(paths) {
        for line in log.next() {
            signed_in |= line.contains("Login Success");
            if worth_showing(&line) {
                println!("  {}", redact::line(&line));
            }
        }
        if cleanup::launching(paths) {
            (seen, last_seen) = (true, Instant::now());
        }
        if seen && last_seen.elapsed() > Duration::from_secs(10) {
            if signed_in {
                bail!("the vendor's launcher finished, but SOLIDWORKS did not start");
            }
            bail!("the sign-in window was closed, or the launcher stopped before you were signed in");
        }
        if !seen && start.elapsed() > Duration::from_secs(120) {
            bail!("the vendor's launcher did not start within 2 minutes; see {}", paths.home.join("logs/last-spawn.log").display());
        }
        if seen && !signed_in && !waiting && start.elapsed() > Duration::from_secs(30) {
            waiting = true;
            events::stage("waiting", "Waiting for you to sign in, in Dassault's window. It may be behind other windows.");
        }
        sleep(Duration::from_millis(400));
    }

    events::stage("opening", "Opening SOLIDWORKS. This takes about a minute...");
    let start = Instant::now();
    while !cleanup::cad_ready(paths) {
        if !cleanup::cad_running(paths) {
            bail!("SOLIDWORKS closed while it was starting");
        }
        // It may be waiting behind a dialog. That is for the user to see and answer.
        if start.elapsed() > Duration::from_secs(180) {
            println!("SOLIDWORKS runs, but its start page is not up yet. Look for a dialog with Alt+Tab.");
            break;
        }
        sleep(Duration::from_millis(500));
    }
    events::stage("ready", "SOLIDWORKS is open.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn services_follow_from_the_address() {
        let makers = from_address("https://oi000123456-usw1-makers-ifwe.3dexperience.3ds.com/#dashboard").unwrap();
        assert_eq!(makers, Platform {
            tenant: "OI000123456".into(),
            space: "https://oi000123456-usw1-makers-space.3dexperience.3ds.com:443/enovia".into(),
            apps: "https://oi000123456-usw1-makers-compass.3dexperience.3ds.com:443/enovia/resources/AppsMngt".into(),
            registry: "https://usw1-makers-registry.3dexperience.3ds.com".into(),
        });
        assert_eq!(from_address("https://r1132101234567-eu1-ifwe.3dexperience.3ds.com").unwrap().registry, "https://eu1-registry.3dexperience.3ds.com");
        for bad in ["https://www.3ds.com/", "https://a-b-ifwe.evil.com/", "nonsense"] {
            assert_eq!(from_address(bad), None, "{bad}");
        }
        let args = arguments(&makers).join(" ");
        assert!(args.contains("-tenant=OI000123456") && !args.to_lowercase().contains("cas="));
    }

    #[test]
    fn only_useful_log_lines_show() {
        assert!(worth_showing("14:18:43 [2164] info Login Success"));
        assert!(worth_showing("14:18:43 [2164] error x.cpp(1) nope"));
        assert!(!worth_showing("14:18:43 [2164] info SetCookie Url: x"));
        assert!(!worth_showing(""));
    }
}
