//! Runs `swlauncher <command>` below the window, and measures whether anything is happening.
use crate::{cleanup, events, paths::Paths};
use anyhow::{Context, Result};
use serde_json::Value;
use std::{
    collections::{HashMap, HashSet}, fs, io::{BufRead, BufReader, Read, Write}, os::unix::process::CommandExt,
    process::{Child, ChildStdin, Command, Stdio}, sync::{atomic::{AtomicBool, Ordering}, mpsc::{channel, Receiver, Sender}, Arc},
    thread, time::{Duration, Instant},
};

pub enum Msg {
    Line(String),
    Event(Value),
    Activity(Activity),
    /// The command ended: did it succeed?
    Exit(bool),
}

/// What the command and the Windows programs did in the last two seconds.
#[derive(Debug, Default)]
pub struct Activity {
    /// Percent of one processor core.
    pub cpu: u64,
    /// Bytes per second.
    pub written: u64,
    /// The busiest program.
    pub name: String,
}

pub struct Worker {
    pid: i32,
    stdin: ChildStdin,
    pub messages: Receiver<Msg>,
    stop: Arc<AtomicBool>,
}

impl Worker {
    pub fn start(paths: &Paths, args: &[&str]) -> Result<Self> {
        let mut child = Command::new(program()?).args(args)
            .env(events::ENV, "1").env("SWLAUNCHER_HOME", &paths.home)
            .stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped())
            // Its own group, so Stop reaches curl and winetricks as well.
            .process_group(0).spawn().context("starting the worker")?;
        let (tx, messages) = channel();
        let (pid, stop) = (child.id() as i32, Arc::new(AtomicBool::new(false)));
        let readers = [reader(child.stdout.take().unwrap(), tx.clone()), reader(child.stderr.take().unwrap(), tx.clone())];
        let stdin = child.stdin.take().unwrap();
        thread::spawn({ let (tx, stop) = (tx.clone(), stop.clone()); let paths = Paths { home: paths.home.clone() };
            move || measure(&paths, pid, &tx, &stop) });
        thread::spawn({ let stop = stop.clone(); move || finish(child, readers, &tx, &stop) });
        Ok(Self { pid, stdin, messages, stop })
    }

    pub fn answer(&mut self, text: &str) {
        let _ = writeln!(self.stdin, "{}", text.replace('\n', " "));
    }

    /// End the command and its helpers. The vendor's own installer and SOLIDWORKS keep running.
    pub fn stop(&self) {
        if !self.stop.load(Ordering::Relaxed) {
            unsafe { libc::killpg(self.pid, libc::SIGTERM) };
        }
    }
}

/// Tests put a stand-in here. Release builds always run themselves.
fn program() -> Result<std::path::PathBuf> {
    #[cfg(debug_assertions)]
    if let Some(p) = std::env::var_os("SWLAUNCHER_WORKER") {
        return Ok(p.into());
    }
    Ok(std::env::current_exe()?)
}

/// Lines end with \n, or with \r in progress displays.
fn reader(from: impl Read + Send + 'static, tx: Sender<Msg>) -> thread::JoinHandle<()> {
    thread::spawn(move || {
        let mut from = BufReader::new(from);
        let mut raw = Vec::new();
        while from.read_until(b'\n', &mut raw).is_ok_and(|n| n > 0) {
            let text = String::from_utf8_lossy(&raw);
            for line in text.split(['\n', '\r']).filter(|l| !l.trim().is_empty()) {
                let msg = match line.strip_prefix(events::MARK).map(serde_json::from_str) {
                    Some(Ok(event)) => Msg::Event(event),
                    _ => Msg::Line(crate::redact::line(line.trim_end())),
                };
                if tx.send(msg).is_err() {
                    return;
                }
            }
            raw.clear();
        }
    })
}

fn finish(mut child: Child, readers: [thread::JoinHandle<()>; 2], tx: &Sender<Msg>, stop: &AtomicBool) {
    let ok = child.wait().is_ok_and(|s| s.success());
    stop.store(true, Ordering::Relaxed);
    // Read what is left. A program that outlives the command can hold the pipe open, so not forever.
    let start = Instant::now();
    while readers.iter().any(|r| !r.is_finished()) && start.elapsed() < Duration::from_secs(2) {
        thread::sleep(Duration::from_millis(20));
    }
    let _ = tx.send(Msg::Exit(ok));
}

/// Processor ticks and bytes written so far, and the program's name.
fn usage(pid: i32) -> Option<(u64, u64, String, i32)> {
    let stat = String::from_utf8_lossy(&fs::read(format!("/proc/{pid}/stat")).ok()?).into_owned();
    let (open, close) = (stat.find('(')?, stat.rfind(')')?);
    let f: Vec<&str> = stat[close + 2..].split(' ').collect();
    let io = fs::read_to_string(format!("/proc/{pid}/io")).unwrap_or_default();
    let written = io.lines().find_map(|l| l.strip_prefix("wchar: ")?.parse().ok()).unwrap_or(0);
    Some((f.get(11)?.parse::<u64>().ok()? + f.get(12)?.parse::<u64>().ok()?, written, stat[open + 1..close].to_owned(), f.get(1)?.parse().ok()?))
}

fn measure(paths: &Paths, root: i32, tx: &Sender<Msg>, stop: &AtomicBool) {
    let hertz = unsafe { libc::sysconf(libc::_SC_CLK_TCK) } as f64;
    let mut before: HashMap<i32, (u64, u64)> = HashMap::new();
    let mut last = Instant::now();
    while !stop.load(Ordering::Relaxed) {
        // The command and everything below it, and the prefix's Windows programs.
        let all: Vec<i32> = fs::read_dir("/proc").into_iter().flatten().flatten().filter_map(|e| e.file_name().to_str()?.parse().ok()).collect();
        let stats: HashMap<i32, _> = all.into_iter().filter_map(|p| Some((p, usage(p)?))).collect();
        let windows: HashMap<i32, String> = cleanup::processes(paths).into_iter().map(|p| (p.pid, p.name)).collect();
        let mut chosen: HashSet<i32> = windows.keys().copied().chain([root]).collect();
        loop {
            let more: Vec<i32> = stats.iter().filter(|(p, s)| !chosen.contains(p) && chosen.contains(&s.3)).map(|(p, _)| *p).collect();
            if more.is_empty() { break }
            chosen.extend(more);
        }
        let seconds = last.elapsed().as_secs_f64().max(0.1);
        last = Instant::now();
        let (mut now, mut sum, mut top) = (HashMap::new(), Activity::default(), 0);
        for pid in chosen {
            let Some((ticks, written, name, _)) = stats.get(&pid) else { continue };
            // A program that was not there last time has no rate yet.
            if let Some((t, w)) = before.get(&pid) {
                let ticks = ticks.saturating_sub(*t);
                sum.cpu += (ticks as f64 / hertz / seconds * 100.0) as u64;
                sum.written += (written.saturating_sub(*w) as f64 / seconds) as u64;
                if ticks > top {
                    (top, sum.name) = (ticks, windows.get(&pid).unwrap_or(name).clone());
                }
            }
            now.insert(pid, (*ticks, *written));
        }
        let first = before.is_empty();
        before = now;
        if !first && tx.send(Msg::Activity(sum)).is_err() {
            return;
        }
        for _ in 0..20 {
            if stop.load(Ordering::Relaxed) { return }
            thread::sleep(Duration::from_millis(100));
        }
    }
}
