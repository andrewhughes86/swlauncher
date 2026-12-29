//! The live log, and the line above it that says whether something is happening.
use super::{duration, show_folder, size, worker::Activity};
use crate::paths::Paths;
use adw::prelude::*;
use std::{cell::{Cell, RefCell}, fs::File, io::Write, rc::Rc, time::{Instant, SystemTime, UNIX_EPOCH}};

const KEEP: i32 = 4000;

pub struct Log {
    pub root: gtk::Box,
    view: gtk::TextView,
    activity: gtk::Label,
    spinner: gtk::Spinner,
    file: RefCell<Option<File>>,
    started: Cell<Instant>,
    /// A question is open, so silence is expected.
    pub asking: Cell<bool>,
    /// The last time a line arrived or a program did work.
    moved: Cell<Instant>,
}

#[derive(Clone, Copy)]
enum Kind { Plain, Dim, Good, Bad }

fn kind(line: &str) -> Kind {
    let l = line.to_lowercase();
    // Proton prints these on every start.
    if ["protonfixes", "pressure-vessel-wrap", "proton: ", "fsync", "gst-plugin", "log folder:", "/proc/self/fd"].iter().any(|n| l.contains(n)) {
        Kind::Dim
    } else if ["error", "failed", "failure", "cannot", "not patched", "not prepared", "warn"].iter().any(|n| l.contains(n)) && !l.contains("0 errors") {
        Kind::Bad
    } else if l.starts_with("done ") || l.contains("login success") || l.contains("[p") || l.contains("is open") {
        Kind::Good
    } else {
        Kind::Plain
    }
}

fn clock() -> String {
    gtk::glib::DateTime::now_local().and_then(|t| t.format("%H:%M:%S")).map(|s| s.into()).unwrap_or_default()
}

impl Log {
    pub fn new(paths: &Paths) -> Rc<Self> {
        let view = gtk::TextView::builder().editable(false).cursor_visible(false).wrap_mode(gtk::WrapMode::WordChar)
            .left_margin(12).right_margin(12).top_margin(6).bottom_margin(6).css_classes(["log"]).build();
        let buffer = view.buffer();
        for (name, colour) in [("dim", "#8a8f98"), ("good", "#2ea26c"), ("bad", "#e5534b")] {
            buffer.create_tag(Some(name), &[("foreground", &colour)]);
        }
        buffer.create_mark(Some("end"), &buffer.end_iter(), false);
        let scroll = gtk::ScrolledWindow::builder().child(&view).vexpand(true).min_content_height(120).build();
        let activity = gtk::Label::builder().xalign(0.0).hexpand(true).ellipsize(gtk::pango::EllipsizeMode::End).build();
        let spinner = gtk::Spinner::new();
        let copy = gtk::Button::builder().icon_name("edit-copy-symbolic").tooltip_text("Copy the log. Sign-in details are already removed").css_classes(["flat"]).build();
        let folder = gtk::Button::builder().icon_name("folder-open-symbolic").tooltip_text("Open the folder with all logs").css_classes(["flat"]).build();
        let bar = gtk::Box::builder().spacing(8).margin_start(12).margin_end(6).margin_top(4).build();
        bar.append(&spinner);
        bar.append(&activity);
        bar.append(&copy);
        bar.append(&folder);
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).css_classes(["log-pane"]).build();
        root.append(&bar);
        root.append(&scroll);

        let text = buffer.clone();
        copy.connect_clicked(move |b| b.clipboard().set_text(&text.text(&text.start_iter(), &text.end_iter(), false)));
        let logs = paths.home.join("logs");
        folder.connect_clicked(move |_| show_folder(&logs));
        let log = Rc::new(Self { root, view, activity, spinner, file: RefCell::default(), started: Cell::new(Instant::now()), asking: Cell::new(false), moved: Cell::new(Instant::now()) });
        log.idle("Nothing is running.");
        log
    }

    /// A new run: also keep its log in a private file.
    pub fn begin(&self, paths: &Paths, name: &str) {
        use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
        let dir = paths.home.join("logs");
        let _ = std::fs::create_dir_all(&dir);
        let _ = std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700));
        let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
        *self.file.borrow_mut() = File::options().create(true).append(true).mode(0o600).open(dir.join(format!("{name}-{now}.log"))).ok();
        self.started.set(Instant::now());
        self.asking.set(false);
        self.moved.set(Instant::now());
        self.spinner.start();
        self.activity.set_label("Starting...");
    }

    pub fn add(&self, line: &str) {
        self.moved.set(Instant::now());
        let time = clock();
        if let Some(f) = self.file.borrow_mut().as_mut() {
            let _ = writeln!(f, "{time} {line}");
        }
        let buffer = self.view.buffer();
        // Follow the end only if the user has not scrolled up to read.
        let follow = self.view.vadjustment().is_none_or(|a| a.value() + a.page_size() >= a.upper() - 40.0);
        buffer.insert_with_tags_by_name(&mut buffer.end_iter(), &format!("{time}  "), &["dim"]);
        let mut end = buffer.end_iter();
        match kind(line) {
            Kind::Plain => buffer.insert(&mut end, line),
            Kind::Dim => buffer.insert_with_tags_by_name(&mut end, line, &["dim"]),
            Kind::Good => buffer.insert_with_tags_by_name(&mut end, line, &["good"]),
            Kind::Bad => buffer.insert_with_tags_by_name(&mut end, line, &["bad"]),
        }
        buffer.insert(&mut buffer.end_iter(), "\n");
        if buffer.line_count() > KEEP {
            if let Some(mut cut) = buffer.iter_at_line(buffer.line_count() - KEEP) {
                buffer.delete(&mut buffer.start_iter(), &mut cut);
            }
        }
        if follow {
            self.view.scroll_to_mark(&buffer.mark("end").unwrap(), 0.0, false, 0.0, 1.0);
        }
    }

    pub fn measured(&self, a: &Activity) {
        let busy = a.cpu >= 5 || a.written > 500_000;
        if busy {
            self.moved.set(Instant::now());
        }
        let total = duration(self.started.get().elapsed().as_secs());
        let quiet = self.moved.get().elapsed().as_secs();
        self.activity.set_label(&if busy {
            let disk = if a.written > 500_000 { format!(", writing {}/s", size(a.written)) } else { String::new() };
            format!("Working for {total}: {} uses {}% of a core{disk}", a.name, a.cpu)
        } else if self.asking.get() {
            "Waiting for you".into()
        } else if quiet < 20 {
            format!("Working for {total}")
        } else {
            format!("Quiet for {} (running for {total}). It may be waiting for you, or for the network", duration(quiet))
        });
    }

    pub fn idle(&self, text: &str) {
        self.spinner.stop();
        self.activity.set_label(text);
    }
}

#[cfg(test)]
mod tests {
    use super::{kind, Kind};

    #[test]
    fn noise_is_dim_and_trouble_is_red() {
        assert!(matches!(kind("ProtonFixes[1] WARN: Skipping fix execution."), Kind::Dim));
        assert!(matches!(kind("SOLIDWORKS Install failed code:1603"), Kind::Bad));
        assert!(matches!(kind("done  Wine prefix"), Kind::Good));
        assert!(matches!(kind("Extracting Proton..."), Kind::Plain));
    }
}
