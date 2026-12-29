//! Where everything lives. One self-contained directory, so removing it removes the install.
use anyhow::{bail, Context, Result};
use std::{env, fs, path::{Path, PathBuf}};

pub struct Paths {
    pub home: PathBuf,
}

fn user_home() -> Result<PathBuf> {
    env::var_os("HOME").map(PathBuf::from).context("HOME is not set")
}

pub fn data_home() -> Result<PathBuf> {
    Ok(match env::var_os("XDG_DATA_HOME").filter(|v| !v.is_empty()) {
        Some(dir) => dir.into(),
        None => user_home()?.join(".local/share"),
    })
}

pub fn config_home() -> Result<PathBuf> {
    Ok(match env::var_os("XDG_CONFIG_HOME").filter(|v| !v.is_empty()) {
        Some(dir) => dir.into(),
        None => user_home()?.join(".config"),
    })
}

pub fn downloads() -> Result<PathBuf> {
    Ok(user_home()?.join("Downloads"))
}

/// A package the R2027x platform installer runs that unzips spatialiop.zip. Paths are inside the
/// platform folder; the ZIP lies beside the MSI and belongs in `unzip_to`.
pub struct Bundled {
    pub msi: &'static str,
    pub unzip_to: &'static str,
}

pub const BUNDLED: [Bundled; 2] = [
    Bundled { msi: "win_b64/resources/MSI/SolidWorks/SOLIDWORKS.msi", unzip_to: "SOLIDWORKS/spiop/files" },
    Bundled { msi: "win_b64/resources/MSI/Visualize/SOLIDWORKS Visualize.msi", unzip_to: "Visualize/Plugins/sp.x" },
];

impl Paths {
    /// $SWLAUNCHER_HOME, or ~/.local/share/swlauncher.
    pub fn new() -> Result<Self> {
        let home = match env::var_os("SWLAUNCHER_HOME").filter(|v| !v.is_empty()) {
            Some(dir) => PathBuf::from(dir),
            None => data_home()?.join("swlauncher"),
        };
        if !home.is_absolute() {
            bail!("SWLAUNCHER_HOME must be an absolute path");
        }
        Ok(Self { home })
    }

    /// WINEPREFIX as UMU sees it. Proton keeps the real Wine prefix in pfx/ below it.
    pub fn prefix(&self) -> PathBuf { self.home.join("prefix") }
    pub fn pfx(&self) -> PathBuf { self.prefix().join("pfx") }
    pub fn c(&self) -> PathBuf { self.pfx().join("drive_c") }
    pub fn umu(&self) -> PathBuf { self.home.join("umu/umu-run") }
    /// `runtime` patches the plain folder. The -tls copy is from before it did, and still works.
    /// SWLAUNCHER_PROTON selects any other build.
    pub fn proton(&self) -> PathBuf {
        env::var_os("SWLAUNCHER_PROTON").map(PathBuf::from)
            .unwrap_or_else(|| {
                let patched = self.home.join("UMU-Proton-10.0-4-tls");
                if patched.is_dir() { patched } else { self.home.join("UMU-Proton-10.0-4") }
            })
    }
    pub fn wine(&self) -> PathBuf { self.proton().join("files/bin/wine64") }
    pub fn wineserver(&self) -> PathBuf { self.proton().join("files/bin/wineserver") }
    pub fn media(&self) -> PathBuf { self.home.join("media") }
    pub fn browser_profile(&self) -> PathBuf { self.home.join("firefox-profile") }
    pub fn platform_url(&self) -> PathBuf { self.home.join("platform-url") }
    #[cfg(feature = "ui")]
    pub fn webview_data(&self) -> PathBuf { self.home.join("site-profile") }
    pub fn opener(&self) -> PathBuf { self.home.join("bin/open-url") }
    pub fn dassault(&self) -> PathBuf { self.c().join("Program Files/Dassault Systemes") }

    /// R2026x platforms download SOLIDWORKS separately. From R2027x the platform installer brings it
    /// along and installs it inside its own folder.
    pub fn cad(&self) -> PathBuf {
        let folder = self.bundled(&BUNDLED[0]).unwrap_or_else(|| self.dassault().join("SOLIDWORKS Apps 2026"));
        folder.join("SOLIDWORKS/sldworks.exe")
    }

    /// The platform folder, if its installer has unpacked this package there.
    pub fn bundled(&self, package: &Bundled) -> Option<PathBuf> {
        subdirs(&self.dassault()).into_iter().rev()
            .filter(|d| name(d).starts_with("SOLIDWORKS 3DEXPERIENCE R"))
            .find(|d| d.join(package.msi).is_file())
    }

    pub fn tray(&self) -> PathBuf { self.dassault().join("3DEXPERIENCE Launcher/3DEXPERIENCELauncherSysTray.exe") }
    pub fn header_dll(&self) -> PathBuf {
        self.c().join("windows/winsxs/amd64_microsoft.windows.common-controls_6595b64144ccf1df_6.0.2600.2982_none_deadbeef/comctl32.dll")
    }

    /// The platform's CATSysTS.dll, in whichever 3DEXPERIENCE release folder is installed.
    pub fn catsys(&self) -> Option<PathBuf> {
        subdirs(&self.dassault()).into_iter().rev()
            .filter(|d| name(d).starts_with("SOLIDWORKS 3DEXPERIENCE R"))
            .map(|d| d.join("win_b64/code/bin/CATSysTS.dll"))
            .find(|p| p.is_file())
    }

    /// Folder 1 of the extracted media: the one holding setup.exe.
    pub fn media_1(&self) -> Option<PathBuf> {
        subdirs(&self.media()).into_iter().rev()
            .filter(|d| !name(d).ends_with(".partial"))
            .flat_map(|d| { let inner = subdirs(&d).into_iter().map(|s| s.join("1")); std::iter::once(d.join("1")).chain(inner).collect::<Vec<_>>() })
            .find(|d| d.join("setup.exe").is_file())
    }

    /// The CAD payload that the vendor's Installation Manager downloads into the prefix.
    pub fn cad_data(&self) -> Option<PathBuf> {
        subdirs(&self.c().join("users/steamuser/Downloads/3DEXPERIENCE SOLIDWORKS Downloads")).into_iter().rev()
            .map(|d| d.join("swwi/data"))
            .find(|d| d.join("solidworks.msi").is_file())
    }

    /// The vendor's own starter, as its desktop shortcut uses it.
    pub fn catstart(&self) -> Option<PathBuf> {
        Some(self.catsys()?.with_file_name("CATSTART.exe")).filter(|f| f.is_file())
    }

    /// Where SWXDesktopLauncher writes one log for each start.
    pub fn sign_in_logs(&self) -> PathBuf {
        self.c().join("users/steamuser/AppData/Roaming/DassaultSystemes/SWXDesktopLauncher")
    }

    pub fn webview(&self) -> Option<PathBuf> {
        subdirs(&self.c().join("Program Files (x86)/Microsoft/EdgeWebView/Application")).into_iter()
            .map(|d| d.join("msedgewebview2.exe")).find(|p| p.is_file())
    }
}

fn name(p: &Path) -> String {
    p.file_name().unwrap_or_default().to_string_lossy().into_owned()
}

/// Sorted subdirectories; empty when the directory is missing.
fn subdirs(dir: &Path) -> Vec<PathBuf> {
    let mut out: Vec<_> = fs::read_dir(dir).into_iter().flatten().flatten()
        .map(|e| e.path()).filter(|p| p.is_dir()).collect();
    out.sort();
    out
}

/// Replace a file in one step, so a crash never leaves half of it. Keeps the old file's mode.
pub fn write_atomic(path: &Path, data: &[u8]) -> Result<()> {
    let mut tmp = path.as_os_str().to_owned();
    tmp.push(".swlauncher-tmp");
    let tmp = PathBuf::from(tmp);
    fs::write(&tmp, data).with_context(|| format!("writing {}", tmp.display()))?;
    if let Ok(meta) = fs::metadata(path) {
        fs::set_permissions(&tmp, meta.permissions())?;
    }
    fs::rename(&tmp, path).with_context(|| format!("replacing {}", path.display()))
}

pub fn write_executable(path: &Path, data: &[u8]) -> Result<()> {
    use std::os::unix::fs::PermissionsExt;
    fs::create_dir_all(path.parent().unwrap())?;
    write_atomic(path, data)?;
    Ok(fs::set_permissions(path, fs::Permissions::from_mode(0o755))?)
}
