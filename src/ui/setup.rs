//! The setup assistant: the steps on the left, the current one with its notes on the right, or the
//! 3DEXPERIENCE site, and the live log below.
use super::{card, clear, label, log::Log, note_card, show_folder, site::{self, Site}, size, worker::{Msg, Worker}};
use crate::{notes, paths::Paths, setup};
use adw::prelude::*;
use gtk::{gio, glib};
use std::{cell::{Cell, RefCell}, fs, rc::Rc, time::Duration};

#[derive(Clone, Copy, PartialEq)]
enum State { Todo, Running, Asking, Done, Failed }

struct Row {
    id: &'static str,
    title: &'static str,
    state: Cell<State>,
    icon: gtk::Image,
    spinner: gtk::Spinner,
}

struct Assistant {
    paths: Rc<Paths>,
    window: adw::ApplicationWindow,
    list: gtk::ListBox,
    rows: Vec<Row>,
    /// The step on display; None is the overview.
    shown: Cell<Option<usize>>,
    title: gtk::Label,
    /// Questions, errors and results of the run.
    now: gtk::Box,
    progress: gtk::ProgressBar,
    notes: gtk::Box,
    split: gtk::Paned,
    pages: gtk::Stack,
    site_button: gtk::ToggleButton,
    site_bar: gtk::Box,
    site: RefCell<Option<Rc<Site>>>,
    go: gtk::Button,
    halt: gtk::Button,
    log: Rc<Log>,
    worker: RefCell<Option<Worker>>,
    /// The running command waits for the site: signed in, or the ZIP.
    wants_site: Cell<bool>,
    halted: Cell<bool>,
    last_error: RefCell<String>,
    hinted: RefCell<Vec<&'static str>>,
}

pub fn open(app: &adw::Application, paths: Rc<Paths>, show_site: bool) {
    let list = gtk::ListBox::builder().css_classes(["navigation-sidebar"]).build();
    let entry = |text: &str, icon: &gtk::Image, spinner: &gtk::Spinner| {
        let row = gtk::Box::builder().spacing(10).margin_top(7).margin_bottom(7).build();
        row.append(icon);
        row.append(spinner);
        row.append(&gtk::Label::builder().label(text).xalign(0.0).wrap(true).build());
        list.append(&row);
    };
    let hidden = || gtk::Spinner::builder().visible(false).build();
    entry("Overview", &gtk::Image::from_icon_name("go-home-symbolic"), &hidden());
    let rows: Vec<Row> = setup::states(&paths).into_iter().map(|(id, title, _)| {
        // The bracketed hints are for the terminal.
        let title = title.split(" [").next().unwrap();
        let row = Row { id, title, state: Cell::new(State::Todo), icon: gtk::Image::new(), spinner: hidden() };
        entry(title, &row.icon, &row.spinner);
        row
    }).collect();
    let side = gtk::ScrolledWindow::builder().child(&list).hscrollbar_policy(gtk::PolicyType::Never).width_request(270).build();

    let title = label("", &["title-1"]);
    let now = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(12).build();
    let progress = gtk::ProgressBar::builder().show_text(true).visible(false).build();
    let notes = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(10).build();
    let step = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(16)
        .margin_start(28).margin_end(28).margin_top(20).margin_bottom(24).build();
    for part in [title.upcast_ref::<gtk::Widget>(), now.upcast_ref(), progress.upcast_ref(), notes.upcast_ref()] {
        step.append(part);
    }
    let step = adw::Clamp::builder().maximum_size(820).child(&step).build();
    let step = gtk::ScrolledWindow::builder().child(&step).hscrollbar_policy(gtk::PolicyType::Never).build();

    let site_bar = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(8)
        .margin_start(12).margin_end(12).margin_top(8).margin_bottom(8).build();
    let site_page = gtk::Box::new(gtk::Orientation::Vertical, 0);
    site_page.append(&site_bar);
    let pages = gtk::Stack::builder().transition_type(gtk::StackTransitionType::Crossfade).build();
    pages.add_named(&step, Some("step"));
    pages.add_named(&site_page, Some("site"));

    let log = Log::new(&paths);
    let right = gtk::Paned::builder().orientation(gtk::Orientation::Vertical).start_child(&pages).end_child(&log.root)
        .position(520).resize_end_child(true).shrink_start_child(false).shrink_end_child(false).hexpand(true).build();
    let body = gtk::Box::builder().build();
    body.append(&side);
    body.append(&gtk::Separator::new(gtk::Orientation::Vertical));
    body.append(&right);

    let go = gtk::Button::builder().css_classes(["suggested-action"]).build();
    let halt = gtk::Button::builder().label("Stop").tooltip_text("Stop here. You can continue later").visible(false).build();
    let site_button = gtk::ToggleButton::builder().label("3DEXPERIENCE site").tooltip_text("Show your 3DEXPERIENCE site in this window").build();
    let window_title = adw::WindowTitle::new("SOLIDWORKS Setup", concat!("Version ", env!("CARGO_PKG_VERSION")));
    let header = adw::HeaderBar::new();
    header.set_title_widget(Some(&window_title));
    header.pack_start(&go);
    header.pack_start(&halt);
    header.pack_end(&site_button);
    let frame = adw::ToolbarView::builder().content(&body).build();
    frame.add_top_bar(&header);
    let window = adw::ApplicationWindow::builder().application(app).title("SOLIDWORKS Setup").content(&frame)
        .default_width(1180).default_height(800).build();

    let me = Rc::new(Assistant {
        paths, window, list, rows, shown: Cell::new(None), title, now, progress, notes, split: right, pages, site_button, site_bar,
        site: RefCell::default(), go, halt, log, worker: RefCell::default(), wants_site: Cell::new(false), halted: Cell::new(false),
        last_error: RefCell::default(), hinted: RefCell::default(),
    });
    me.refresh();
    me.list.connect_row_selected({ let me = me.clone(); move |_, row| {
        if let Some(row) = row {
            me.site_button.set_active(false);
            me.show(usize::try_from(row.index() - 1).ok());
        }
    }});
    me.go.connect_clicked({ let me = me.clone(); move |_| if me.complete() { me.launch() } else { me.start() } });
    me.halt.connect_clicked({ let me = me.clone(); move |_| {
        me.halted.set(true);
        if let Some(w) = &*me.worker.borrow() { w.stop() }
    }});
    me.site_button.connect_toggled({ let me = me.clone(); move |b| {
        // The site needs the room more than the log does.
        me.split.set_position(if b.is_active() { me.split.height() - 170 } else { me.split.height() * 2 / 3 });
        if b.is_active() { me.show_site() } else { me.pages.set_visible_child_name("step") }
    }});
    me.window.connect_close_request({ let me = me.clone(); move |_| me.closing() });
    me.show(None);
    me.window.present();
    if show_site {
        me.site_button.set_active(true);
    }
}

impl Assistant {
    fn complete(&self) -> bool {
        self.rows.iter().all(|r| r.state.get() == State::Done)
    }

    fn set(&self, i: usize, state: State) {
        let row = &self.rows[i];
        row.state.set(state);
        let busy = state == State::Running;
        row.spinner.set_visible(busy);
        row.spinner.set_spinning(busy);
        row.icon.set_visible(!busy);
        row.icon.set_icon_name(Some(match state {
            State::Todo | State::Running => "content-loading-symbolic",
            State::Asking => "dialog-question-symbolic",
            State::Done => "object-select-symbolic",
            State::Failed => "dialog-error-symbolic",
        }));
        row.icon.set_css_classes(match state { State::Done => &["success"], State::Failed => &["error"], State::Asking => &["accent"], _ => &["dim-label"] });
    }

    /// Look at the disk again: which steps are done?
    fn refresh(&self) {
        for (i, (_, _, done)) in setup::states(&self.paths).into_iter().enumerate() {
            self.set(i, if done { State::Done } else { State::Todo });
        }
        self.go.set_label(if self.complete() { "Start SOLIDWORKS" } else if self.rows[0].state.get() == State::Done { "Continue setup" } else { "Start setup" });
    }

    fn select(&self, step: Option<usize>) {
        self.list.select_row(self.list.row_at_index(step.map_or(0, |i| i as i32 + 1)).as_ref());
        self.show(step);
    }

    fn show(&self, step: Option<usize>) {
        self.shown.set(step);
        clear(&self.notes);
        let Some(i) = step else {
            self.title.set_label(if self.complete() { "Everything is installed" } else { "Install SOLIDWORKS for Makers" });
            if self.complete() {
                self.notes.append(&label("Start SOLIDWORKS here, or from its icon on the desktop and in the app menu.", &[]));
            }
            notes::START.iter().for_each(|n| self.notes.append(&note_card(n)));
            self.notes.append(&label("This computer", &["title-4"]));
            for (ok, text) in setup::checks(&self.paths).unwrap_or_default() {
                let line = gtk::Box::builder().spacing(8).build();
                let icon = gtk::Image::from_icon_name(if ok { "object-select-symbolic" } else { "dialog-warning-symbolic" });
                icon.set_css_classes(&[if ok { "success" } else { "warning" }]);
                line.append(&icon);
                line.append(&label(&text, &[]));
                self.notes.append(&line);
            }
            return;
        };
        let row = &self.rows[i];
        self.title.set_label(row.title);
        let state = match row.state.get() {
            State::Todo => "Not done yet",
            State::Running => "Running. The log below shows what it does",
            State::Asking => "Waiting for you",
            State::Done => "Done",
            State::Failed => "Failed",
        };
        self.notes.append(&label(state, &["dim-label"]));
        let notes = notes::for_step(row.id);
        if !notes.is_empty() {
            self.notes.append(&label("Good to know", &["title-4"]));
            notes.iter().for_each(|n| self.notes.append(&note_card(n)));
        }
    }

    fn start(self: &Rc<Self>) {
        if self.worker.borrow().is_some() {
            return;
        }
        clear(&self.now);
        self.last_error.borrow_mut().clear();
        self.hinted.borrow_mut().clear();
        self.halted.set(false);
        self.log.begin(&self.paths, "setup");
        match Worker::start(&self.paths, &["setup"]) {
            Ok(w) => *self.worker.borrow_mut() = Some(w),
            Err(e) => return self.failed(&format!("{e:#}")),
        }
        self.go.set_visible(false);
        self.halt.set_visible(true);
        let me = self.clone();
        glib::timeout_add_local(Duration::from_millis(100), move || {
            // At most a few hundred lines at a time, so a chatty step cannot freeze the window.
            for _ in 0..300 {
                let Some(msg) = me.worker.borrow().as_ref().and_then(|w| w.messages.try_recv().ok()) else { return glib::ControlFlow::Continue };
                match msg {
                    Msg::Line(line) => me.line(&line),
                    Msg::Activity(a) => me.log.measured(&a),
                    Msg::Event(e) => me.event(&e),
                    Msg::Exit(ok) => { me.ended(ok); return glib::ControlFlow::Break }
                }
            }
            glib::ControlFlow::Continue
        });
    }

    fn line(&self, line: &str) {
        self.log.add(line);
        if let Some(e) = line.strip_prefix("Error: ") {
            *self.last_error.borrow_mut() = e.to_owned();
        } else if let Some(hint) = notes::hint(line) {
            // Say it once, next to the step, while it is happening.
            if !self.hinted.borrow().contains(&hint) {
                self.hinted.borrow_mut().push(hint);
                self.now.append(&card("", &[label("About a line in the log", &["heading"]).upcast_ref(), label(hint, &[]).upcast_ref()]));
            }
        }
    }

    fn event(self: &Rc<Self>, e: &serde_json::Value) {
        let text = e["text"].as_str().unwrap_or_default();
        match e["ev"].as_str().unwrap_or_default() {
            "step" => {
                let Some(i) = self.rows.iter().position(|r| e["id"] == r.id) else { return };
                self.progress.set_visible(false);
                if e["state"] == "running" {
                    clear(&self.now);
                    self.set(i, State::Running);
                    self.select(Some(i));
                } else {
                    self.set(i, State::Done);
                }
            }
            "progress" => {
                let (done, total) = (e["done"].as_u64().unwrap_or(0), e["total"].as_u64().unwrap_or(0));
                let what = e["what"].as_str().unwrap_or_default();
                self.progress.set_visible(true);
                self.progress.set_fraction(if total > 0 { (done as f64 / total as f64).min(1.0) } else { 0.0 });
                let count = |n: u64| if what.starts_with("Unpacking") { n.to_string() } else { size(n) };
                self.progress.set_text(Some(&if total > 0 { format!("{what}: {} of {}", count(done), count(total)) } else { format!("{what}: {}", count(done)) }));
            }
            "ask" => self.ask(e["kind"].as_str().unwrap_or_default(), text),
            _ => {}
        }
    }

    fn answer(&self, text: &str) {
        self.log.asking.set(false);
        self.wants_site.set(false);
        clear(&self.now);
        clear(&self.site_bar);
        if let Some(i) = self.rows.iter().position(|r| r.state.get() == State::Asking) {
            self.set(i, State::Running);
            if self.shown.get() == Some(i) {
                self.show(Some(i));
            }
        }
        self.site_button.set_active(false);
        if let Some(w) = &mut *self.worker.borrow_mut() {
            w.answer(text);
        }
    }

    fn button(self: &Rc<Self>, text: &str, main: bool, run: impl Fn(&Rc<Self>) + 'static) -> gtk::Button {
        let (button, run) = (gtk::Button::with_label(text), Rc::new(run));
        if main {
            button.add_css_class("suggested-action");
        }
        // Most answers remove the button, which has to wait until GTK is done with the click.
        button.connect_clicked({ let me = self.clone(); move |_| {
            let (me, run) = (me.clone(), run.clone());
            glib::idle_add_local_once(move || run(&me));
        }});
        button
    }

    fn ask(self: &Rc<Self>, kind: &str, text: &str) {
        self.log.asking.set(true);
        self.progress.set_visible(false);
        if let Some(i) = self.rows.iter().position(|r| r.state.get() == State::Running) {
            self.set(i, State::Asking);
            self.select(Some(i));
        }
        // The user may be in another window by now.
        if !self.window.is_active() {
            let note = gio::Notification::new("SOLIDWORKS setup needs you");
            note.set_body(Some(text));
            if let Some(app) = self.window.application() { app.send_notification(Some("ask"), &note) }
        }
        let buttons = gtk::Box::builder().spacing(8).build();
        let question = label(text, &["heading"]);
        let parts: Vec<gtk::Widget> = match kind {
            "website" => {
                self.wants_site.set(true);
                self.site_button.set_active(true);
                self.show_site();
                self.site_prompt(text);
                return;
            }
            "text" => {
                let entry = gtk::Entry::builder().hexpand(true).activates_default(false).build();
                entry.connect_activate({ let me = self.clone(); move |e| if !e.text().trim().is_empty() { me.answer(&e.text()) } });
                let ok = self.button("Continue", true, { let entry = entry.clone(); move |me| if !entry.text().trim().is_empty() { me.answer(&entry.text()) } });
                buttons.append(&entry);
                buttons.append(&ok);
                glib::idle_add_local_once(move || { entry.grab_focus(); });
                vec![question.upcast(), buttons.upcast()]
            }
            "yesno" => {
                buttons.append(&self.button("Yes", true, |me| me.answer("y")));
                buttons.append(&self.button("No", false, |me| me.answer("n")));
                vec![question.upcast(), buttons.upcast()]
            }
            _ => {
                buttons.append(&self.button("It has finished", true, |me| me.answer("")));
                vec![question.upcast(), buttons.upcast()]
            }
        };
        self.now.append(&card("ask", &parts.iter().collect::<Vec<_>>()));
    }

    /// What to do on the site, above it.
    fn site_prompt(self: &Rc<Self>, text: &str) {
        clear(&self.site_bar);
        let guide = label("1. Sign in.   2. Compass (top left) > All Apps > Members Control Center > gear \"Configure Apps Installation\" > \
            3DEXPERIENCE SOLIDWORKS Desktop > Full > Download (about 27 GB).   Not Install, not Open, not Delta.", &[]);
        let buttons = gtk::Box::builder().spacing(8).build();
        buttons.append(&self.button("Continue", true, |me| {
            if me.site.borrow().as_ref().is_some_and(|s| s.downloading()) {
                me.tell("The download is still running", "Setup continues by itself when it is complete.");
            } else if site::have_media().is_some() {
                me.answer("ok");
            } else {
                me.tell("The installer is not in your Downloads folder yet", "Download it from the site, or choose the ZIP if it is somewhere else.");
            }
        }));
        buttons.append(&self.button("Choose the ZIP...", false, |me| {
            let filter = gtk::FileFilter::new();
            filter.add_suffix("zip");
            let me2 = me.clone();
            gtk::FileDialog::builder().title("Choose SOLIDWORKS_3DEXP_Desktop.Full...zip").default_filter(&filter).build()
                .open(Some(&me.window), gio::Cancellable::NONE, move |chosen| {
                    if let Some(path) = chosen.ok().and_then(|f| f.path()) { me2.answer(&path.to_string_lossy()) }
                });
        }));
        buttons.append(&self.button("Use Firefox instead", false, |me| me.answer("firefox")));
        let heading = label(text, &["heading"]);
        self.site_bar.append(&card("ask", &[heading.upcast_ref(), guide.upcast_ref(), buttons.upcast_ref()]));
    }

    fn show_site(self: &Rc<Self>) {
        self.pages.set_visible_child_name("site");
        if self.site.borrow().is_none() {
            let site = Site::new(&self.paths);
            if let Some(page) = self.pages.child_by_name("site").and_downcast::<gtk::Box>() { page.append(&site.root) }
            site.on_finished({ let me = Rc::downgrade(self); move || {
                if let Some(me) = me.upgrade().filter(|me| me.wants_site.get()) { me.answer("ok") }
            }});
            *self.site.borrow_mut() = Some(site);
        }
        match fs::read_to_string(self.paths.platform_url()) {
            Ok(url) => self.site.borrow().as_ref().unwrap().load(url.trim()),
            Err(_) => {
                self.site_button.set_active(false);
                self.tell("Your platform address is not known yet", "Start the setup. It asks for the address when it needs it.");
            }
        }
    }

    fn tell(&self, title: &str, body: &str) {
        let dialog = adw::AlertDialog::new(Some(title), Some(body));
        dialog.add_response("ok", "OK");
        dialog.present(Some(&self.window));
    }

    fn ended(self: &Rc<Self>, ok: bool) {
        *self.worker.borrow_mut() = None;
        self.wants_site.set(false);
        clear(&self.site_bar);
        self.progress.set_visible(false);
        self.halt.set_visible(false);
        self.go.set_visible(true);
        let failed_at = self.rows.iter().position(|r| matches!(r.state.get(), State::Running | State::Asking));
        self.refresh();
        if ok {
            clear(&self.now);
            self.log.idle("Finished.");
            self.select(None);
            if self.complete() {
                self.now.append(&card("good", &[label("SOLIDWORKS is ready.", &["heading"]).upcast_ref(),
                    self.button("Start SOLIDWORKS", true, |me| me.launch()).upcast_ref()]));
            }
        } else if self.halted.get() {
            clear(&self.now);
            self.log.idle("Stopped. Continue whenever you like.");
            self.select(failed_at);
        } else {
            if let Some(i) = failed_at {
                self.set(i, State::Failed);
                self.select(Some(i));
            }
            let reason = self.last_error.borrow().clone();
            self.failed(if reason.is_empty() { "It ended without saying why." } else { &reason });
        }
    }

    fn failed(self: &Rc<Self>, reason: &str) {
        self.log.idle("Stopped after an error.");
        self.site_button.set_active(false);
        clear(&self.now);
        let text = label(reason, &[]);
        text.set_selectable(true);
        let buttons = gtk::Box::builder().spacing(8).build();
        buttons.append(&self.button("Try again", true, |me| me.start()));
        buttons.append(&self.button("Open the logs", false, |me| show_folder(&me.paths.home.join("logs"))));
        let hint = label(notes::hint(reason).unwrap_or("The red lines in the log below usually say why. Steps that are done stay done."), &["heading"]);
        self.now.append(&card("failed", &[label("This step failed", &["title-4"]).upcast_ref(), text.upcast_ref(), hint.upcast_ref(), buttons.upcast_ref()]));
        self.window.present();
    }

    fn launch(&self) {
        if let Ok(exe) = std::env::current_exe() {
            let _ = std::process::Command::new(exe).arg("launch").spawn();
        }
    }

    fn closing(self: &Rc<Self>) -> glib::Propagation {
        let downloading = self.site.borrow().as_ref().is_some_and(|s| s.downloading());
        if self.worker.borrow().is_none() && !downloading {
            return glib::Propagation::Proceed;
        }
        let installing = self.rows.iter().any(|r| r.id == "platform" && matches!(r.state.get(), State::Running | State::Asking));
        let body = if installing { "The vendor's installer needs this window: without it, SOLIDWORKS fails with error 1603." }
            else if downloading { "The download stops and has to start over." }
            else { "The current step stops. You can continue later." };
        let dialog = adw::AlertDialog::new(Some("Stop the setup?"), Some(body));
        dialog.add_responses(&[("stay", "Keep going"), ("stop", "Stop")]);
        dialog.set_response_appearance("stop", adw::ResponseAppearance::Destructive);
        dialog.set_close_response("stay");
        let me = self.clone();
        dialog.connect_response(Some("stop"), move |_, _| {
            if let Some(w) = me.worker.borrow_mut().take() { w.stop() }
            me.window.destroy();
        });
        dialog.present(Some(&self.window));
        glib::Propagation::Stop
    }
}
