//! The install, as steps that each check whether they are already done. Rerunning is always safe.
use crate::{browser, cleanup, desktop, events::{self, ask, pause, yes}, hash, launch::{self, Hive}, patches, paths::{self, Bundled, Paths, BUNDLED}, registry::Value, runtime};
use anyhow::{bail, Context, Result};
use std::{
    fs, io::{self, Write}, path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering}, thread, time::{Duration, Instant},
};

struct Step {
    id: &'static str,
    label: &'static str,
    done: fn(&Paths) -> bool,
    act: fn(&Paths) -> Result<()>,
}

const STEPS: &[Step] = &[
    Step { id: "runtime", label: "UMU 1.4.4 and UMU-Proton-10.0-4 (491 MB download)", done: runtime::installed, act: runtime::install },
    Step { id: "prefix", label: "Wine prefix", done: prefix_done, act: launch::create_prefix },
    Step { id: "dotnet", label: ".NET Framework 4.8 (download, slow)", done: dotnet_done, act: dotnet },
    Step { id: "win11", label: "Prefix reports Windows 11", done: win11_done, act: win11 },
    Step { id: "tweaks", label: "Registry fixes for CAD, WebView2 and sign-in links", done: tweaks_done, act: tweaks },
    Step { id: "header-guard", label: "Fix for CAD's startup crash in comctl32", done: |p| patches::comctl_applied(&p.header_dll()), act: header_guard },
    Step { id: "msxml6", label: "Microsoft msxml6 for Save As 3MF (download)", done: runtime::msxml_installed, act: msxml },
    Step { id: "webview2", label: "WebView2 runtime (download)", done: |p| p.webview().is_some(), act: webview },
    Step { id: "browser", label: "Sign in and download the installer [you]", done: browser_done, act: browser_step },
    Step { id: "media", label: "Installer unpacked [you, if the ZIP is not in Downloads]", done: media_done, act: media },
    Step { id: "platform", label: "SOLIDWORKS and 3DEXPERIENCE platform [you, vendor installer]", done: platform_done, act: platform },
    Step { id: "launcher", label: "Launcher service allowed to show windows", done: launcher_done, act: launcher },
    Step { id: "cad", label: "SOLIDWORKS is in place [R2026x: you, then automatic]", done: |p| p.cad().is_file(), act: cad },
    Step { id: "desktop", label: "Desktop icon and menu entries", done: desktop::installed, act: desktop::install },
];

/// (id, label, done) of every step.
#[cfg(feature = "ui")]
pub fn states(paths: &Paths) -> Vec<(&'static str, &'static str, bool)> {
    STEPS.iter().map(|s| (s.id, s.label, (s.done)(paths))).collect()
}

pub fn plan(paths: &Paths) {
    for step in STEPS {
        println!("{}  {:<13} {}", if (step.done)(paths) { "done" } else { "todo" }, step.id, step.label);
    }
}

pub fn run(paths: &Paths, until: Option<&str>) -> Result<()> {
    if until.is_some_and(|u| !STEPS.iter().any(|s| s.id == u)) {
        bail!("no such step; `swlauncher setup --plan` lists them");
    }
    for step in STEPS {
        if !(step.done)(paths) {
            println!("\n== {}", step.label);
            events::step(step.id, "running");
            (step.act)(paths).with_context(|| format!("stopped at step '{}'. Run `swlauncher setup` again to continue from here", step.id))?;
            if !(step.done)(paths) {
                bail!("step '{}' ran, but its result is not there. Run `swlauncher setup` again to retry it", step.id);
            }
        }
        println!("done  {}", step.label);
        events::step(step.id, "done");
        if until == Some(step.id) {
            return Ok(());
        }
    }
    println!("\nEverything is installed. Start it with `swlauncher run` or from the app menu.");
    Ok(())
}

// ---- prefix ----------------------------------------------------------------------------------

fn prefix_done(p: &Paths) -> bool {
    launch::prefix_ready(p) && p.c().join("users/steamuser/Desktop").exists()
}

fn dotnet_done(p: &Paths) -> bool {
    // Winetricks installs 4.0 first, which already brings RegAsm.exe. It writes the marker after 4.8.
    p.c().join("windows/dotnet48.installed.workaround").exists() && p.c().join("windows/Microsoft.NET/Framework64/v4.0.30319/RegAsm.exe").is_file()
}

fn dotnet(p: &Paths) -> Result<()> {
    launch::stop_server(p)?;
    println!("Installing with winetricks. This takes about 10 minutes and prints little.\n\
        A \"Bad system call\" line can appear and is often harmless.");
    // Wine programs occasionally die at startup here (SIGSYS), which can end winetricks early.
    // The exit status is unreliable, so the installed files decide whether to try again.
    for attempt in 1..=3 {
        if attempt > 1 {
            println!("\n.NET did not finish installing. Trying again ({attempt} of 3)...");
        }
        launch::umu(p).args(["winetricks", "-q", "dotnet48"]).stdin(std::process::Stdio::null()).status()?;
        launch::stop_server(p)?;
        if dotnet_done(p) {
            break;
        }
    }
    Ok(())
}

const WINDOWS_NT: &str = "Software\\Microsoft\\Windows NT\\CurrentVersion";

fn win11_done(p: &Paths) -> bool {
    matches!(launch::reg_get(p, Hive::System, WINDOWS_NT, "CurrentBuild"), Some(Value::Sz(b)) if b.parse::<u32>().is_ok_and(|b| b >= 22000))
}

fn win11(p: &Paths) -> Result<()> {
    launch::wine(p).args(["winecfg.exe", "-v", "win11"]).status()?;
    launch::stop_server(p)
}

// ---- registry --------------------------------------------------------------------------------

fn tweak_list(p: &Paths) -> Vec<(Hive, &'static str, &'static str, Value)> {
    let sz = |s: &str| Value::Sz(s.into());
    const CAD: &str = "Software\\Wine\\AppDefaults\\sldworks.exe\\DllOverrides";
    const WEBVIEW: &str = "Software\\Wine\\AppDefaults\\msedgewebview2.exe\\DllOverrides";
    const POLICY: &str = "Software\\Policies\\Microsoft\\Edge\\WebView2\\AdditionalBrowserArguments";
    // Without software rendering the embedded sign-in page stays blank.
    const FLAGS: &str = "--use-gl=angle --use-angle=swiftshader";
    vec![
        // Themed checkboxes and radio buttons lose their labels in CAD's panels.
        (Hive::User, "Software\\Microsoft\\Windows\\CurrentVersion\\ThemeManager", "ThemeActive", sz("0")),
        (Hive::User, CAD, "comctl32", sz("native,builtin")),
        (Hive::User, CAD, "msxml6", sz("native,builtin")),
        (Hive::User, WEBVIEW, "dxgi", sz("builtin")),
        (Hive::User, WEBVIEW, "d3d11", sz("builtin")),
        (Hive::System, POLICY, "ENOPLMCSAClient.exe", sz(FLAGS)),
        (Hive::System, POLICY, "SWXDesktopLauncher.exe", sz(FLAGS)),
        // "Enhanced graphics performance" leaves the viewport black.
        (Hive::User, "Software\\SolidWorks\\SOLIDWORKS 2026\\Performance", "Use Performance Pipeline 2020", Value::Dword(0)),
        (Hive::User, "Software\\SolidWorks\\SOLIDWORKS 2027\\Performance", "Use Performance Pipeline 2020", Value::Dword(0)),
        (Hive::User, "Software\\Wine\\WineBrowser", "Browsers", sz(&p.opener().display().to_string())),
    ]
}

fn tweaks_done(p: &Paths) -> bool {
    tweak_list(p).iter().all(|(hive, key, name, value)| launch::reg_get(p, *hive, key, name).as_ref() == Some(value))
        && launch::open_url_script(p).is_ok_and(|want| fs::read(p.opener()).is_ok_and(|now| now == want))
}

fn tweaks(p: &Paths) -> Result<()> {
    paths::write_executable(&p.opener(), &launch::open_url_script(p)?)?;
    launch::stop_server(p)?;
    for (hive, key, name, value) in tweak_list(p) {
        launch::reg_set(p, hive, key, &[(name, value)])?;
    }
    Ok(())
}

fn header_guard(p: &Paths) -> Result<()> {
    launch::stop_server(p)?;
    patches::apply_comctl(&p.header_dll())
}

fn msxml(p: &Paths) -> Result<()> {
    launch::stop_server(p)?;
    runtime::install_msxml(p)
}

fn webview(p: &Paths) -> Result<()> {
    let installer = runtime::webview_installer(p)?;
    launch::spawn_gui(p, &installer, &["/silent".into(), "/install".into()])?;
    println!("Installing WebView2...");
    // The installer hands over to child processes, so wait for its result.
    wait_for(Duration::from_secs(900), || {
        p.webview().is_some() && !cleanup::processes(p).iter().any(|x| x.name.starts_with("microsoftedge"))
    }).context("WebView2 did not appear within 15 minutes")?;
    launch::stop_server(p)
}

fn wait_for(limit: Duration, mut ready: impl FnMut() -> bool) -> Result<()> {
    let start = Instant::now();
    while !ready() {
        if start.elapsed() > limit {
            bail!("timed out");
        }
        thread::sleep(Duration::from_secs(1));
    }
    Ok(())
}

// ---- vendor parts ----------------------------------------------------------------------------

fn browser_done(p: &Paths) -> bool {
    p.home.join("signed-in").exists()
}

fn browser_step(p: &Paths) -> Result<()> {
    if !p.platform_url().exists() {
        println!("You need your own 3DEXPERIENCE platform address. It is in your Makers welcome email,\n\
            and in the address bar when you open your dashboard.");
        while let Err(e) = browser::save_url(p, &ask("Your 3DEXPERIENCE platform address:")?) {
            println!("{e:#}");
        }
    }
    if events::windowed() {
        let answer = events::website("Sign in, then download the installer.")?;
        if answer != "firefox" {
            if let Err(e) = browser::prepare(p) {
                println!("No Firefox profile ({e:#}). Links from SOLIDWORKS will open in your default browser.");
            }
            fs::write(p.home.join("signed-in"), "")?;
            return Ok(());
        }
    }
    println!("Firefox opens in a separate profile. Sign in there, then download the installer:\n\
        \x20 Compass > All Apps > Members Control Center > Configure Apps Installation (gear)\n\
        \x20 > 3DEXPERIENCE SOLIDWORKS Desktop > Full > Download   (about 27 GB)\n\
        Close that Firefox window when the download has finished.");
    browser::open(p, false)?;
    if yes("Did you sign in successfully?")? {
        fs::write(p.home.join("signed-in"), "")?;
    }
    Ok(())
}

/// Files the vendor's manifest lists, with their SHA-256. The n-th <CD> is folder n beside folder 1.
fn manifest(media_1: &Path) -> Result<Vec<(PathBuf, String)>> {
    let path = media_1.join("0data/MediaContent.xml");
    let raw = fs::read_to_string(&path).with_context(|| format!("reading {}", path.display()))?;
    let options = roxmltree::ParsingOptions { allow_dtd: true, ..Default::default() };
    let xml = roxmltree::Document::parse_with_options(raw.trim_start_matches('\u{feff}'), options)?;
    let mut files = Vec::new();
    for (i, cd) in xml.descendants().filter(|n| n.has_tag_name("CD")).enumerate() {
        let folder = media_1.with_file_name((i + 1).to_string());
        for f in cd.descendants().filter(|n| n.has_tag_name("File")) {
            if let Some(rel) = f.attribute("path") {
                files.push((folder.join(rel.trim_start_matches('/')), f.attribute("hash").unwrap_or_default().to_lowercase()));
            }
        }
    }
    if files.is_empty() {
        bail!("the media manifest lists no files");
    }
    Ok(files)
}

fn media_problem(p: &Paths) -> Option<String> {
    let Some(media) = p.media_1() else {
        return Some(format!("no extracted media below {}", p.media().display()));
    };
    if let Err(e) = fs::read(media.join("setup.exe")).map_err(Into::into).and_then(|d| patches::patched_setup(&d)) {
        return Some(format!("{e:#}"));
    }
    match manifest(&media) {
        Err(e) => Some(format!("{e:#}")),
        Ok(files) => files.iter().find(|(f, _)| !f.is_file()).map(|(f, _)| format!("{} is missing", f.display())),
    }
}

/// The media can be deleted once the platform is installed.
fn media_done(p: &Paths) -> bool {
    platform_done(p) || media_problem(p).is_none()
}

pub const MEDIA_NAME: &str = "SOLIDWORKS_3DEXP_Desktop.Full";

fn is_media(f: &Path) -> bool {
    let n = f.file_name().unwrap_or_default().to_string_lossy();
    n.starts_with(MEDIA_NAME) && n.ends_with(".zip")
}

pub fn newest_media(dir: &Path) -> Result<Option<PathBuf>> {
    let mut found: Vec<PathBuf> = fs::read_dir(dir)?.flatten().map(|e| e.path()).filter(|f| is_media(f)).collect();
    found.sort();
    Ok(found.pop())
}

fn media(p: &Paths) -> Result<()> {
    if p.media_1().is_none() {
        let zip = match newest_media(&paths::downloads()?)? {
            Some(zip) => zip,
            None => {
                println!("No {MEDIA_NAME}*.zip in your Downloads folder.\n\
                    Get it with `swlauncher browser`: Compass > All Apps > Members Control Center >\n\
                    Configure Apps Installation > 3DEXPERIENCE SOLIDWORKS Desktop > Full > Download.");
                let given = if events::windowed() {
                    // The download may finish while the site is on screen; then the answer is "ok".
                    match events::website("Download the installer, or choose the ZIP if you already have it.")?.as_str() {
                        "ok" => paths::downloads()?,
                        "firefox" => { browser::open(p, false)?; paths::downloads()? }
                        path => path.into(),
                    }
                } else {
                    PathBuf::from(ask("If you have it elsewhere, give its folder or path (Enter to stop):")?)
                };
                if given.as_os_str().is_empty() {
                    bail!("the platform media is not downloaded yet");
                }
                if given.is_dir() {
                    newest_media(&given)?.with_context(|| format!("no {MEDIA_NAME}*.zip in {}", given.display()))?
                } else if is_media(&given) && given.is_file() {
                    given
                } else {
                    bail!("{} is not a {MEDIA_NAME}*.zip file", given.display());
                }
            }
        };
        println!("Extracting {} (about 28 GB, checked as it goes)...", zip.display());
        let aside = p.media().join("extracting.partial");
        if aside.exists() {
            fs::remove_dir_all(&aside)?; // our own unfinished extraction
        }
        runtime::unzip(&zip, &aside)?;
        fs::rename(&aside, p.media().join("full"))?;
    }
    media_problem(p).map_or(Ok(()), |why| bail!("{why}"))
}

/// `swlauncher verify-media`: read everything and compare with the vendor's own hashes.
pub fn verify_media(p: &Paths) -> Result<()> {
    if let Some(why) = media_problem(p) {
        bail!("{why}");
    }
    let files = manifest(&p.media_1().unwrap())?;
    for (i, (file, want)) in files.iter().enumerate() {
        print!("\r{}/{}", i + 1, files.len());
        io::stdout().flush()?;
        if hash::file(file)? != *want {
            bail!("{} does not match the vendor's hash", file.display());
        }
    }
    println!("\rAll {} files match the vendor's hashes.", files.len());
    Ok(())
}

fn platform_done(p: &Paths) -> bool {
    p.home.join("platform-installed").exists() && p.catsys().is_some()
}

/// Patch CATSysTS.dll whenever the installer writes a stock copy, until `stop` is set.
fn guard_catsys(p: &Paths, stop: &AtomicBool) {
    let mut seen: Option<(String, Instant)> = None;
    let mut told = String::new();
    while !stop.load(Ordering::Relaxed) {
        thread::sleep(Duration::from_millis(300));
        let Some(dll) = p.catsys() else { continue };
        let Ok(data) = fs::read(&dll) else { continue };
        if patches::catsys_patched(&data) {
            continue;
        }
        // A known hash proves the copy is complete. Otherwise wait until it stops changing.
        if !patches::catsys_known(&data) {
            let sha = hash::bytes(&data);
            match &seen {
                Some((old, since)) if *old == sha => if since.elapsed() < Duration::from_secs(3) { continue },
                _ => { seen = Some((sha, Instant::now())); continue }
            }
        }
        match patches::apply_catsys(&dll) {
            Ok(()) => println!("\n[patched CATSysTS.dll]"),
            Err(e) if told != e.to_string() => {
                told = e.to_string();
                println!("\n[CATSysTS.dll not patched: {e:#}]");
            }
            Err(_) => {}
        }
    }
}

/// Run cad-msi.exe and return the code it reports.
fn msi_helper(p: &Paths, args: &[String]) -> Result<String> {
    let helper = p.home.join("bin/cad-msi.exe");
    paths::write_executable(&helper, patches::CAD_MSI)?;
    let result = p.c().join("swlauncher-msi-result.txt");
    let _ = fs::remove_file(&result);
    launch::spawn_gui(p, &helper, args)?;
    let mut last_seen = Instant::now();
    loop {
        match fs::read_to_string(&result) {
            Ok(code) if !code.is_empty() => return Ok(code),
            _ => {}
        }
        if cleanup::processes(p).iter().any(|x| x.name == "cad-msi.exe") {
            last_seen = Instant::now();
        } else if last_seen.elapsed() > Duration::from_secs(120) {
            bail!("the MSI helper is not running and left no result; see {}", p.home.join("logs/last-spawn.log").display());
        }
        thread::sleep(Duration::from_secs(1));
    }
}

fn windows_path(p: &Paths, file: &Path) -> Result<String> {
    Ok(format!("C:\\{}", file.strip_prefix(p.c())?.display().to_string().replace('/', "\\")))
}

/// Fix a package that the platform installer is about to run: switch off its ZIP step, do that step
/// here, and select all features. It is replaced in one move, so the installer never sees half a file.
fn prepare_bundled(p: &Paths, package: &Bundled) -> Result<()> {
    let platform = p.bundled(package).with_context(|| format!("{} is not unpacked", package.msi))?;
    let msi = platform.join(package.msi);
    let copy = msi.with_file_name("swlauncher-patching.msi");
    fs::copy(&msi, &copy)?;
    let code = msi_helper(p, &["--patch-only".into(), windows_path(p, &copy)?])?;
    if code != "0" {
        bail!("it could not be patched (code {code})");
    }
    fs::rename(&copy, &msi)?;
    runtime::unzip(&msi.with_file_name("spatialiop.zip"), &platform.join(package.unzip_to))?;
    Ok(())
}

pub fn prepare_all_bundled(p: &Paths) -> Result<()> {
    BUNDLED.iter().try_for_each(|b| prepare_bundled(p, b))
}

/// Prepare the bundled packages each time the installer writes one, until `stop` is set.
fn guard_bundled(p: &Paths, stop: &AtomicBool) {
    let stamp = |b: &Bundled| {
        let msi = p.bundled(b)?.join(b.msi);
        let of = |f: PathBuf| fs::metadata(f).and_then(|m| Ok((m.len(), m.modified()?))).ok();
        Some((of(msi.clone())?, of(msi.with_file_name("spatialiop.zip"))?))
    };
    let mut state = BUNDLED.map(|b| (b, None, None, Instant::now()));
    while !stop.load(Ordering::Relaxed) {
        thread::sleep(Duration::from_millis(500));
        for (package, handled, seen, since) in &mut state {
            let now = stamp(package);
            if now != *seen {
                (*seen, *since) = (now, Instant::now());
            }
            if now.is_none() || now == *handled || since.elapsed() < Duration::from_secs(4) {
                continue; // absent, done, or still being written
            }
            let name = Path::new(package.msi).file_stem().unwrap_or_default().to_string_lossy();
            match prepare_bundled(p, package) {
                Ok(()) => println!("\n[prepared the {name} package]"),
                Err(e) => println!("\n[{name} package not prepared, so its install will fail: {e:#}]"),
            }
            *handled = stamp(package);
        }
    }
}

/// Copy what the vendor's installer writes in its own log to ours, until `stop` is set.
fn follow_vendor(p: &Paths, stop: &AtomicBool) {
    let logs = || -> Vec<PathBuf> {
        let below = |d: PathBuf| fs::read_dir(d).into_iter().flatten().flatten().map(|e| e.path()).collect::<Vec<_>>();
        below(p.dassault()).into_iter().flat_map(|d| below(d.join("InstallData/log"))).map(|d| d.join("Everything.log")).collect()
    };
    let mut seen: std::collections::HashMap<PathBuf, usize> = logs().into_iter()
        .map(|f| { let n = fs::metadata(&f).map_or(0, |m| m.len() as usize); (f, n) }).collect();
    while !stop.load(Ordering::Relaxed) {
        thread::sleep(Duration::from_secs(1));
        for file in logs() {
            let Ok(data) = fs::read(&file) else { continue };
            let from = seen.entry(file).or_default();
            let fresh = data.get(*from..).unwrap_or_default();
            // Whole lines only; the rest comes with the next round.
            let Some(end) = fresh.iter().rposition(|b| *b == b'\n') else { continue };
            for line in String::from_utf8_lossy(&fresh[..end]).lines().map(|l| l.trim_matches(['\0', '\r', ' '])).filter(|l| !l.is_empty()) {
                println!("  vendor: {line}");
            }
            *from += end + 1;
        }
    }
}

fn platform(p: &Paths) -> Result<()> {
    let media = p.media_1().context("the media is gone")?;
    let patched = patches::patched_setup(&fs::read(media.join("setup.exe"))?)?;
    let setup = media.join(patches::PATCHED_SETUP);
    paths::write_atomic(&setup, &patched)?;

    println!("The vendor installer opens now. IMPORTANT, on its first run:\n\
        \x20 * Choose the edition your licence covers, and keep the default folder. For Makers that\n\
        \x20   is XWB, 3DEXPERIENCE SOLIDWORKS Professional. Others can end in License error 20.\n\
        \x20 * For updates choose ON DEMAND, not automatic. Automatic makes the install fail with\n\
        \x20   error 1603, and the installer remembers that choice. R2027x has no such choice: it\n\
        \x20   installs SOLIDWORKS in the same run, and this program prepares that package for it.\n\
        If it stops at \"Compilation of OM dictionaries\", click Restart installation: this program\n\
        patches the file involved each time the installer writes it. Keep it running.");
    let stop = AtomicBool::new(false);
    let answer = thread::scope(|s| -> Result<()> {
        s.spawn(|| guard_catsys(p, &stop));
        s.spawn(|| guard_bundled(p, &stop));
        s.spawn(|| follow_vendor(p, &stop));
        let result = launch::spawn_gui(p, &setup, &[]).and_then(|_| pause("The vendor installer is open in its own window. Come back here when it has finished."));
        stop.store(true, Ordering::Relaxed);
        result
    });
    answer?;
    if p.catsys().is_none() {
        bail!("the platform is not installed; see {}", p.home.join("logs").display());
    }
    if yes("Did the installer say it finished successfully?")? {
        fs::write(p.home.join("platform-installed"), "")?;
    }
    Ok(())
}

const SERVICE: &str = "System\\CurrentControlSet\\Services\\3DEXPERIENCELauncher";
const SERVICE_FILE_KEY: &str = "System\\ControlSet001\\Services\\3DEXPERIENCELauncher";

/// The key as system.reg stores it: CurrentControlSet is normally a link to ControlSet001.
fn service_key(p: &Paths) -> Option<&'static str> {
    [SERVICE_FILE_KEY, SERVICE].into_iter().find(|k| launch::reg_get(p, Hive::System, k, "Type").is_some())
}

fn launcher_done(p: &Paths) -> bool {
    service_key(p).is_some_and(|k| launch::reg_get(p, Hive::System, k, "Type") == Some(Value::Dword(0x110)))
}

fn launcher(p: &Paths) -> Result<()> {
    launch::stop_server(p)?;
    let key = service_key(p).context("the 3DEXPERIENCELauncher service is not registered; the platform install is incomplete")?;
    // Wine runs services on a hidden desktop unless they have the interactive flag (0x100).
    launch::reg_set(p, Hive::System, key, &[("Type", Value::Dword(0x110))])
}

const MSI_SHA: &str = "f0ab874d24fd70842764ef90ca0293406d6c322cd3329f230ce80d564a5b91c4";
const SPATIAL_SHA: &str = "3a5584aa82d821a7426da919b02d309cea1afd7f9e540c3e23a9eab43358ccda";

fn cad(p: &Paths) -> Result<()> {
    if p.bundled(&BUNDLED[0]).is_some() {
        bail!("this platform release installs SOLIDWORKS itself, but {} is missing. Its install log is below InstallData/log in the platform's folder", p.cad().display());
    }
    if p.cad_data().is_none() {
        desktop::install(p)?;
        desktop::systemctl(&["start", desktop::TRAY]);
        pause("SOLIDWORKS itself comes from the vendor's Installation Manager. In another terminal run\n\
            `swlauncher browser`, click Install/Open for SOLIDWORKS Design, and let it download.\n\
            The manager's own install fails at the end (\"InstallSpatialIOP\"). That is expected.")?;
    }
    let data = p.cad_data().context("no downloaded solidworks.msi in the prefix's Downloads folder")?;
    let (msi, zip) = (data.join("solidworks.msi"), data.join("spatialiop.zip"));
    if hash::file(&msi)? != MSI_SHA || hash::file(&zip)? != SPATIAL_SHA {
        println!("This is not the 2026 SP3.0 build that the workaround was made for. The helper still checks\n\
            that the MSI contains the action it replaces.");
        if !yes("Try it anyway?")? {
            bail!("stopped before changing anything");
        }
    }
    let count = runtime::unzip(&zip, &p.cad().with_file_name("spiop").join("files"))?;
    println!("Extracted {count} entries of spatialiop.zip.");
    let copy = data.join("swlauncher-preextracted.msi");
    fs::copy(&msi, &copy)?;

    println!("Installing SOLIDWORKS. This takes a long time and shows no window.");
    let code = msi_helper(p, &[windows_path(p, &copy)?])?;
    // 3010: success, restart wanted.
    if code != "0" && code != "3010" {
        bail!("the SOLIDWORKS MSI failed with code {code}; see {}", p.c().join("swlauncher-cad-msi.log").display());
    }
    fs::remove_file(copy)?;
    launch::stop_server(p)
}

// ---- doctor ----------------------------------------------------------------------------------

/// What this machine has and lacks: (fine, text).
pub fn checks(p: &Paths) -> Result<Vec<(bool, String)>> {
    let mut out = Vec::new();
    let on_path = |tool: &str| std::env::var_os("PATH").is_some_and(|v| std::env::split_paths(&v).any(|d| d.join(tool).is_file()));
    let mut line = |ok: bool, text: String| out.push((ok, text));
    for (tool, why) in [("python3", "umu-run is a Python program"), ("curl", "downloads"), ("7z", "unpacks msxml6"),
        ("tar", "unpacks Proton"), ("firefox", "optional: sign-in outside the window, and links from SOLIDWORKS"), ("flatpak", "lets sign-in links leave UMU's container")] {
        line(on_path(tool), format!("{tool} ({why})"));
    }
    // Ubuntu blocks this for programs without an AppArmor profile; the .deb brings one.
    line(std::process::Command::new("unshare").args(["-Ur", "true"]).stderr(std::process::Stdio::null()).status().is_ok_and(|s| s.success()),
        "user namespaces (the container around Wine needs them; on Ubuntu, install the .deb package)".into());
    let meminfo = fs::read_to_string("/proc/meminfo")?;
    let kb = |key: &str| meminfo.lines().find(|l| l.starts_with(key)).and_then(|l| l.split_whitespace().nth(1)?.parse::<f64>().ok()).unwrap_or(0.0);
    let ram = kb("MemTotal:") / 1048576.0;
    line(ram > 15.0, format!("{ram:.1} GB RAM (SOLIDWORKS asks for 16 GB; with less, keep to small parts and close other apps)"));
    let existing = p.home.ancestors().find(|d| d.exists()).unwrap();
    let c = std::ffi::CString::new(existing.as_os_str().as_encoded_bytes())?;
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    if unsafe { libc::statvfs(c.as_ptr(), &mut st) } == 0 {
        let free = st.f_bavail as f64 * st.f_frsize as f64 / 1e9;
        line(free > 120.0, format!("{free:.0} GB free (the ZIP and its extracted copy take 28 GB each, then CAD on top)"));
    }
    line(std::env::var_os("DISPLAY").is_some(), "X display (Wine draws through XWayland)".into());
    Ok(out)
}

pub fn doctor(p: &Paths) -> Result<()> {
    for (ok, text) in checks(p)? {
        println!("{}  {text}", if ok { "ok  " } else { "WARN" });
    }
    println!("\nHome: {}", p.home.display());
    plan(p);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn step_ids_are_unique() {
        let ids: std::collections::HashSet<_> = STEPS.iter().map(|s| s.id).collect();
        assert_eq!(ids.len(), STEPS.len());
    }

    #[test]
    fn only_the_platform_zip_counts_as_media() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("HF_NativeApps_3DEXP_Cloud.Full-CP0359V6R2027x.HF0.24.Windows64.zip"), "").unwrap();
        fs::write(dir.path().join("SOLIDWORKS_3DEXP_Desktop.Full-X.Windows64.zip.part"), "").unwrap();
        assert_eq!(newest_media(dir.path()).unwrap(), None);
        let good = dir.path().join("SOLIDWORKS_3DEXP_Desktop.Full-CP0490V6R2026x.HF5.9.Windows64.zip");
        fs::write(&good, "").unwrap();
        assert_eq!(newest_media(dir.path()).unwrap(), Some(good));
    }

    #[test]
    fn manifest_maps_cds_to_folders() {
        let dir = tempfile::tempdir().unwrap();
        let one = dir.path().join("1");
        fs::create_dir_all(one.join("0data")).unwrap();
        fs::write(one.join("0data/MediaContent.xml"), "<?xml version=\"1.0\"?><M><CD><File path=\"/a\" hash=\"AB\"/></CD><CD><File path=\"b/c\" hash=\"cd\"/></CD></M>").unwrap();
        assert_eq!(manifest(&one).unwrap(), [(one.join("a"), "ab".into()), (dir.path().join("2/b/c"), "cd".into())]);
    }
}
