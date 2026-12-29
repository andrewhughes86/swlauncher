//! Install and run SOLIDWORKS for Makers on Linux. A Rust take on SM4L (github.com/nomadsgalaxy/SM4L).
mod browser;
mod cleanup;
mod desktop;
mod events;
mod hash;
mod launch;
#[cfg(feature = "ui")]
mod notes;
mod patches;
mod paths;
mod pe;
mod redact;
mod registry;
mod runtime;
mod setup;
mod start;
#[cfg(feature = "ui")]
mod ui;

use anyhow::Result;
use clap::{Parser, Subcommand};
use std::{path::PathBuf, time::Duration};

#[derive(Parser)]
#[command(version, about = "Install and run SOLIDWORKS for Makers on Linux through UMU/Proton")]
struct Cli {
    #[command(subcommand)]
    command: Option<Cmd>,
}

#[derive(Subcommand)]
enum Cmd {
    /// Check this machine and show install progress
    Doctor,
    /// Install everything, step by step. Safe to rerun
    Setup {
        /// Only list the steps and whether they are done
        #[arg(long)]
        plan: bool,
        /// Stop after this step
        #[arg(long, value_name = "STEP")]
        until: Option<String>,
    },
    /// Open the launcher window and start SOLIDWORKS
    #[cfg(feature = "ui")]
    Launch,
    /// Open the setup assistant: the same steps as `setup`, in a window
    #[cfg(feature = "ui")]
    Assistant {
        /// Go straight to your 3DEXPERIENCE site
        #[arg(long)]
        site: bool,
    },
    /// Start SOLIDWORKS from a terminal and wait until it closes
    Run {
        /// Return once SOLIDWORKS is open
        #[arg(long)]
        no_wait: bool,
    },
    /// Open your 3DEXPERIENCE platform in the Windows-identifying Firefox profile
    Browser {
        /// Your platform address; saved for next time
        url: Option<String>,
        /// Only check, without a window, that the profile identifies as Windows
        #[arg(long)]
        check: bool,
    },
    /// Start the 3DEXPERIENCE Launcher that the website's Open button talks to
    Tray,
    /// Stop everything in the prefix. Refuses while SOLIDWORKS is open
    Stop,
    /// Close what SOLIDWORKS left running after it exited
    Cleanup {
        #[arg(long)]
        dry_run: bool,
        #[arg(long, conflicts_with = "dry_run")]
        watch: bool,
    },
    /// Check the extracted media against the vendor's hashes (reads 28 GB)
    VerifyMedia,
    /// Run a Windows GUI program in the prefix
    Exec {
        exe: PathBuf,
        #[arg(trailing_var_arg = true, allow_hyphen_values = true)]
        args: Vec<String>,
    },
    /// Run Proton's wine directly, for console tools such as `reg.exe query ...`
    Wine {
        #[arg(trailing_var_arg = true, allow_hyphen_values = true, required = true)]
        args: Vec<String>,
    },
    /// Prepare the SOLIDWORKS package inside the platform (setup does this by itself)
    #[command(hide = true)]
    PrepareCad,
    #[command(hide = true)]
    OpenUrl { url: String },
}

fn main() -> std::process::ExitCode {
    match command() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(e) => {
            // One line, which the windows can pick up as the reason.
            eprintln!("Error: {}", format!("{e:#}").replace('\n', " "));
            std::process::ExitCode::FAILURE
        }
    }
}

fn command() -> Result<()> {
    // Exit quietly when output is piped into something like `head`.
    unsafe { libc::signal(libc::SIGPIPE, libc::SIG_DFL) };
    let paths = paths::Paths::new()?;
    let Some(command) = Cli::parse().command else {
        #[cfg(feature = "ui")]
        return if paths.cad().is_file() { ui::launcher(paths) } else { ui::assistant(paths, false) };
        #[cfg(not(feature = "ui"))]
        return { <Cli as clap::CommandFactory>::command().print_help()?; Ok(()) };
    };
    match command {
        #[cfg(feature = "ui")]
        Cmd::Launch => ui::launcher(paths),
        #[cfg(feature = "ui")]
        Cmd::Assistant { site } => ui::assistant(paths, site),
        Cmd::Doctor => setup::doctor(&paths),
        Cmd::Setup { plan: true, .. } => { setup::plan(&paths); Ok(()) }
        Cmd::Setup { until, .. } => setup::run(&paths, until.as_deref()),
        Cmd::Run { no_wait } => run(&paths, !no_wait),
        Cmd::Browser { url, check } => {
            if let Some(url) = url {
                browser::save_url(&paths, &url)?;
            }
            browser::open(&paths, check)
        }
        Cmd::Tray => launch::exec_tray(&paths),
        Cmd::Stop => {
            launch::stop_server(&paths)?;
            desktop::systemctl(&["stop", desktop::TRAY, desktop::CLEANUP]);
            Ok(())
        }
        Cmd::Cleanup { watch: true, .. } => cleanup::watch(&paths),
        Cmd::Cleanup { dry_run, .. } => { cleanup::once(&paths, dry_run); Ok(()) }
        Cmd::VerifyMedia => setup::verify_media(&paths),
        Cmd::Exec { exe, args } => launch::exec_gui(&paths, &exe, &args),
        Cmd::Wine { args } => {
            let status = launch::wine(&paths).args(args).status()?;
            std::process::exit(status.code().unwrap_or(1))
        }
        Cmd::PrepareCad => setup::prepare_all_bundled(&paths),
        Cmd::OpenUrl { url } => browser::open_url(&paths, &url),
    }
}

/// `swlauncher run` in a terminal stays until SOLIDWORKS closes.
fn run(paths: &paths::Paths, wait: bool) -> Result<()> {
    start::run(paths)?;
    while wait && cleanup::cad_running(paths) {
        std::thread::sleep(Duration::from_secs(2));
    }
    if wait {
        println!("SOLIDWORKS closed.");
    }
    Ok(())
}
