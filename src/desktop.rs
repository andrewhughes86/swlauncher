//! Menu entry and systemd user units.
use crate::{pe, paths::{config_home, data_home, write_executable, Paths}};
use anyhow::{bail, Result};
use std::{fs, path::PathBuf, process::Command};

pub const TRAY: &str = "swlauncher-tray.service";
pub const CLEANUP: &str = "swlauncher-cleanup.service";

fn me() -> Result<String> {
    let me = std::env::current_exe()?.display().to_string();
    if me.contains(['\n', '"', '\\', '`', '$', '%']) {
        bail!("the path of this program has characters that menu entries and units cannot hold: {me}");
    }
    Ok(me)
}

/// The names match the windows' application IDs, so docks show the right icon.
pub const LAUNCH_ID: &str = "io.github.swlauncher.Launch";
pub const SETUP_ID: &str = "io.github.swlauncher.Setup";
/// The ID that Proton gives every window here. Claiming it gives SOLIDWORKS its name and icon in docks.
const WINDOW_CLASS: &str = "steam_app_default";
const ICON: &str = include_str!("../assets/swlauncher.svg");

/// SOLIDWORKS' own icon, read from the installed program. It is the vendor's, so it is not shipped here.
fn vendor_icon(paths: &Paths) -> Option<Vec<u8>> {
    pe::icon_png(&fs::read(paths.cad()).ok()?).ok().map(<[u8]>::to_vec)
}

/// Every file this program adds to the desktop: menu entries, their icon, and the icon on the
/// desktop itself.
fn files(paths: &Paths) -> Result<Vec<(PathBuf, Vec<u8>)>> {
    let (me, home) = (me()?, paths.home.display());
    let data = data_home()?;
    // A full path: a stale icon-theme.cache hides new icons that are only named.
    let icon_file = paths.home.join("swlauncher.svg");
    let icon = icon_file.display();
    let vendor = vendor_icon(paths);
    let vendor_file = paths.home.join("solidworks.png");
    let cad_icon = if vendor.is_some() { vendor_file.display() } else { icon_file.display() };
    // `env` keeps a non-default home working from the menu.
    let exec = |command: &str| format!("env \"SWLAUNCHER_HOME={home}\" \"{me}\" {command}");
    let ui = cfg!(feature = "ui");
    let launch = format!("[Desktop Entry]\nType=Application\nName=SOLIDWORKS\nComment=Sign in and start SOLIDWORKS\n\
        Exec={}\nIcon={cad_icon}\nTerminal={}\nCategories=Graphics;Engineering;\nStartupNotify=true\nStartupWMClass={WINDOW_CLASS}\nActions=stop;\n\n\
        [Desktop Action stop]\nName=Stop everything\nExec={}\n", exec(if ui { "launch" } else { "run" }), !ui, exec("stop")).into_bytes();
    let mut files = vec![(icon_file.clone(), ICON.into()),
        (data.join(format!("applications/{LAUNCH_ID}.desktop")), launch.clone())];
    files.extend(vendor.map(|png| (vendor_file.clone(), png)));
    if ui {
        files.push((data.join(format!("applications/{SETUP_ID}.desktop")), format!("[Desktop Entry]\nType=Application\n\
            Name=SOLIDWORKS Setup\nComment=Install or repair SOLIDWORKS for Makers\nExec={}\nIcon={icon}\nTerminal=false\n\
            Categories=Graphics;Engineering;\nStartupNotify=true\n", exec("assistant")).into_bytes()));
    }
    if let Some(desktop) = desktop_folder() {
        files.push((desktop.join("SOLIDWORKS.desktop"), launch));
    }
    Ok(files)
}

/// The user's desktop folder, unless it is missing or turned off (then xdg-user-dir names $HOME).
fn desktop_folder() -> Option<PathBuf> {
    let out = Command::new("xdg-user-dir").arg("DESKTOP").output().ok()?;
    let dir = PathBuf::from(String::from_utf8(out.stdout).ok()?.trim());
    (dir.is_dir() && Some(dir.as_os_str()) != std::env::var_os("HOME").as_deref()).then_some(dir)
}

fn unit_dir() -> Result<PathBuf> {
    Ok(config_home()?.join("systemd/user"))
}

fn units(paths: &Paths) -> Result<[(&'static str, String); 2]> {
    let (me, home) = (me()?, paths.home.display());
    // KillMode=process: the wineserver, and CAD itself when the website's Open button starts it,
    // live in the tray unit's cgroup. Stopping the unit must not take unsaved work with it.
    Ok([
        (TRAY, format!("[Unit]\nDescription=3DEXPERIENCE Launcher for SOLIDWORKS (swlauncher)\nAfter=graphical-session.target\n\n\
            [Service]\nEnvironment=\"SWLAUNCHER_HOME={home}\"\nExecStart=\"{me}\" tray\nKillMode=process\n")),
        (CLEANUP, format!("[Unit]\nDescription=Close SOLIDWORKS leftovers after it exits (swlauncher)\n\n\
            [Service]\nEnvironment=\"SWLAUNCHER_HOME={home}\"\nExecStart=\"{me}\" cleanup --watch\nRestart=on-failure\nRestartSec=30\n")),
    ])
}

pub fn installed(paths: &Paths) -> bool {
    let same = |path: PathBuf, want: &[u8]| fs::read(path).is_ok_and(|t| t == want);
    (|| -> Result<bool> {
        let dir = unit_dir()?;
        Ok(files(paths)?.into_iter().all(|(path, text)| same(path, &text)) && units(paths)?.iter().all(|(n, t)| same(dir.join(n), t.as_bytes())))
    })().unwrap_or(false)
}

/// The units are started by `swlauncher run`, not at login: the launcher holds memory all day.
pub fn install(paths: &Paths) -> Result<()> {
    for (path, text) in files(paths)? {
        if path.extension().is_some_and(|e| e == "desktop") {
            write_executable(&path, &text)?; // desktops only trust an executable entry
        } else {
            fs::create_dir_all(path.parent().unwrap())?;
            fs::write(path, text)?;
        }
    }
    let _ = fs::remove_file(data_home()?.join("applications/swlauncher.desktop")); // the name up to 0.1
    let dir = unit_dir()?;
    fs::create_dir_all(&dir)?;
    for (name, text) in units(paths)? {
        fs::write(dir.join(name), text)?;
    }
    systemctl(&["daemon-reload"]);
    cosmic_floating()?;
    Ok(())
}

/// COSMIC's auto-tiling gives each SOLIDWORKS popup its own tile. Keep Proton's windows floating.
/// COSMIC applies this at once. Rules the user already has are left alone.
pub fn cosmic_floating() -> Result<()> {
    let config = config_home()?.join("cosmic");
    if !config.is_dir() {
        return Ok(());
    }
    let rules = config.join("com.system76.CosmicSettings.WindowRules/v1/tiling_exception_custom");
    if rules.exists() {
        if !fs::read_to_string(&rules)?.contains("steam_app_default") {
            println!("To stop COSMIC tiling SOLIDWORKS popups, add steam_app_default to its floating window exceptions.");
        }
        return Ok(());
    }
    fs::create_dir_all(rules.parent().unwrap())?;
    fs::write(rules, "[(appid: \"^steam_app_default$\", title: \".*\", enabled: true)]\n")?;
    Ok(())
}

pub fn systemctl(args: &[&str]) -> bool {
    Command::new("systemctl").arg("--user").args(args).status().is_ok_and(|s| s.success())
}
