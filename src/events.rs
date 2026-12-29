//! What a running command tells its user, and what it asks. In a terminal that is plain text. Below
//! a window (SWLAUNCHER_UI=1) the same calls also print marked JSON lines, which `ui::worker` reads,
//! and answers arrive as single lines on stdin.
use anyhow::{bail, Context, Result};
use serde_json::{json, Value};
use std::{io::{self, IsTerminal, Write}, sync::OnceLock};

/// Starts a line that is meant for the window and not for the log.
pub const MARK: char = '\u{1e}';
pub const ENV: &str = "SWLAUNCHER_UI";

pub fn windowed() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os(ENV).is_some())
}

fn emit(event: Value) {
    if windowed() {
        println!("{MARK}{event}");
    }
}

pub fn step(id: &str, state: &str) {
    emit(json!({"ev": "step", "id": id, "state": state}));
}

/// Where a launch is: services, signin, opening, ready.
pub fn stage(id: &str, text: &str) {
    println!("{text}");
    emit(json!({"ev": "stage", "id": id, "text": text}));
}

/// `total` is 0 when it is not known.
pub fn progress(what: &str, done: u64, total: u64) {
    emit(json!({"ev": "progress", "what": what, "done": done, "total": total}));
}

fn answer(kind: &str, text: &str, prompt: &str) -> Result<String> {
    if windowed() {
        emit(json!({"ev": "ask", "kind": kind, "text": text}));
    } else {
        if !io::stdin().is_terminal() {
            bail!("this step needs you: {text} Run it in a terminal, or use `swlauncher assistant`");
        }
        print!("{prompt}");
        io::stdout().flush()?;
    }
    let mut line = String::new();
    if io::stdin().read_line(&mut line).context("reading the answer")? == 0 {
        bail!("stopped while waiting for an answer");
    }
    Ok(line.trim().to_owned())
}

pub fn pause(text: &str) -> Result<()> {
    answer("pause", text, &format!("{text}\nPress Enter when that is done (Ctrl-C to stop here): ")).map(drop)
}

pub fn ask(text: &str) -> Result<String> {
    answer("text", text, &format!("{text} "))
}

pub fn yes(text: &str) -> Result<bool> {
    Ok(answer("yesno", text, &format!("{text} [y/N] "))?.to_lowercase().starts_with('y'))
}

/// Windows only: show the 3DEXPERIENCE site inside the window. Returns "ok", "firefox" when the user
/// prefers that, or the path of an installer ZIP.
pub fn website(text: &str) -> Result<String> {
    answer("website", text, "")
}
