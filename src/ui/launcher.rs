//! The window behind the desktop icon: starts SOLIDWORKS at once and shows how far it is.
use super::{card, clear, label, log::Log, note_card, worker::{Msg, Worker}};
use crate::{cleanup, notes, paths::Paths};
use adw::prelude::*;
use gtk::glib;
use std::{cell::{Cell, RefCell}, process::Command, rc::Rc, time::Duration};

const STAGES: [(&str, &str); 3] = [("services", "Start services"), ("signin", "Sign in"), ("opening", "Open SOLIDWORKS")];

struct Launcher {
    paths: Rc<Paths>,
    window: adw::ApplicationWindow,
    title: gtk::Label,
    detail: gtk::Label,
    rows: Vec<(gtk::Image, gtk::Spinner)>,
    outcome: gtk::Box,
    again: gtk::Button,
    log: Rc<Log>,
    worker: RefCell<Option<Worker>>,
    stage: Cell<usize>,
    /// The last lines, for the reason of a failure.
    last: RefCell<String>,
}

pub fn open(app: &adw::Application, paths: Rc<Paths>) {
    let title = label("Starting SOLIDWORKS", &["title-1"]);
    let detail = label("", &["dim-label"]);
    let head = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(12)
        .margin_start(24).margin_end(24).margin_top(6).margin_bottom(18).build();
    head.append(&title);
    head.append(&detail);
    let steps = gtk::Box::builder().spacing(22).margin_top(4).margin_bottom(4).build();
    let rows = STAGES.iter().map(|(_, name)| {
        let row = gtk::Box::builder().spacing(8).build();
        let (icon, spinner) = (gtk::Image::from_icon_name("content-loading-symbolic"), gtk::Spinner::builder().visible(false).build());
        row.append(&icon);
        row.append(&spinner);
        row.append(&gtk::Label::new(Some(name)));
        steps.append(&row);
        (icon, spinner)
    }).collect();
    head.append(&steps);
    let outcome = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(12).build();
    head.append(&outcome);

    let tips = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(10).margin_top(10).build();
    notes::LAUNCH.iter().for_each(|n| tips.append(&note_card(n)));
    let tips = gtk::Expander::builder().label("If something is in the way").child(&tips).build();
    head.append(&tips);
    let top = gtk::ScrolledWindow::builder().child(&head).hscrollbar_policy(gtk::PolicyType::Never).vexpand(true).build();
    let log = Log::new(&paths);
    let split = gtk::Paned::builder().orientation(gtk::Orientation::Vertical).start_child(&top).end_child(&log.root)
        .position(330).shrink_start_child(false).shrink_end_child(false).build();

    let again = gtk::Button::builder().label("Try again").css_classes(["suggested-action"]).visible(false).build();
    let menu = gtk::gio::Menu::new();
    menu.append(Some("Stop everything"), Some("win.stop"));
    menu.append(Some("Setup assistant"), Some("win.setup"));
    menu.append(Some("Open the 3DEXPERIENCE site"), Some("win.site"));
    let window_title = adw::WindowTitle::new("SOLIDWORKS for Makers", concat!("Version ", env!("CARGO_PKG_VERSION")));
    let header = adw::HeaderBar::new();
    header.set_title_widget(Some(&window_title));
    header.pack_start(&again);
    header.pack_end(&gtk::MenuButton::builder().icon_name("open-menu-symbolic").menu_model(&menu).build());
    let frame = adw::ToolbarView::builder().content(&split).build();
    frame.add_top_bar(&header);
    let window = adw::ApplicationWindow::builder().application(app).title("SOLIDWORKS for Makers").content(&frame)
        .default_width(620).default_height(600).build();

    let me = Rc::new(Launcher { paths, window, title, detail, rows, outcome, again, log, worker: RefCell::default(), stage: Cell::new(0), last: RefCell::default() });
    me.again.connect_clicked({ let me = me.clone(); move |_| me.start() });
    let action = |name: &str, run: fn(&Rc<Launcher>)| {
        let action = gtk::gio::SimpleAction::new(name, None);
        action.connect_activate({ let me = me.clone(); move |_, _| run(&me) });
        me.window.add_action(&action);
    };
    action("stop", |me| me.run("stop"));
    action("setup", |_| other_window(&["assistant"]));
    action("site", |_| other_window(&["assistant", "--site"]));
    me.window.present();
    if !me.paths.cad().is_file() {
        me.title.set_label("SOLIDWORKS is not installed yet");
        me.detail.set_label("The setup assistant takes you through it.");
        let button = gtk::Button::builder().label("Open the setup assistant").halign(gtk::Align::Start).css_classes(["suggested-action", "pill"]).build();
        button.connect_clicked({ let me = me.clone(); move |_| { other_window(&["assistant"]); me.window.close() } });
        me.outcome.append(&button);
    } else {
        me.start();
    }
}

fn other_window(args: &[&str]) {
    if let Ok(exe) = std::env::current_exe() {
        let _ = Command::new(exe).args(args).spawn();
    }
}

impl Launcher {
    fn start(self: &Rc<Self>) {
        self.title.set_label("Starting SOLIDWORKS");
        self.detail.set_label("This takes about a minute.");
        self.show_stage(0);
        self.run("run");
    }

    /// Run "run" (start SOLIDWORKS) or "stop" (end everything) and follow it.
    fn run(self: &Rc<Self>, command: &'static str) {
        if self.worker.borrow().is_some() {
            return;
        }
        clear(&self.outcome);
        self.again.set_visible(false);
        self.last.borrow_mut().clear();
        self.log.begin(&self.paths, if command == "run" { "launch" } else { command });
        let args: &[&str] = if command == "run" { &["run", "--no-wait"] } else { &["stop"] };
        match Worker::start(&self.paths, args) {
            Ok(w) => *self.worker.borrow_mut() = Some(w),
            Err(e) => return self.failed(&format!("{e:#}")),
        }
        let me = self.clone();
        glib::timeout_add_local(Duration::from_millis(100), move || {
            loop {
                let Some(msg) = me.worker.borrow().as_ref().and_then(|w| w.messages.try_recv().ok()) else { return glib::ControlFlow::Continue };
                match msg {
                    Msg::Line(line) => {
                        me.log.add(&line);
                        if line.starts_with("Error:") || me.last.borrow().is_empty() || !me.last.borrow().starts_with("Error:") {
                            *me.last.borrow_mut() = line;
                        }
                    }
                    Msg::Activity(a) => me.log.measured(&a),
                    Msg::Event(e) if e["ev"] == "stage" => me.staged(e["id"].as_str().unwrap_or_default(), e["text"].as_str().unwrap_or_default()),
                    Msg::Event(_) => {}
                    Msg::Exit(ok) => {
                        *me.worker.borrow_mut() = None;
                        match (command, ok) {
                            ("run", true) => me.opened(),
                            (_, true) => me.stopped(),
                            _ => me.failed(me.last.borrow().trim_start_matches("Error: ")),
                        }
                        return glib::ControlFlow::Break;
                    }
                }
            }
        });
    }

    fn show_stage(&self, now: usize) {
        self.stage.set(now);
        for (i, (icon, spinner)) in self.rows.iter().enumerate() {
            icon.set_visible(i != now);
            spinner.set_visible(i == now);
            spinner.set_spinning(i == now);
            icon.set_icon_name(Some(if i < now { "object-select-symbolic" } else { "content-loading-symbolic" }));
        }
    }

    fn staged(&self, id: &str, text: &str) {
        self.detail.set_label(text);
        match id {
            "waiting" => {
                self.log.asking.set(true);
                self.title.set_label("Please sign in");
                self.outcome.append(&card("ask", &[label("Dassault's sign-in window is open. If you do not see it, press Alt+Tab.", &[]).upcast_ref()]));
                self.window.present();
            }
            "opening" => {
                self.log.asking.set(false);
                clear(&self.outcome);
                self.title.set_label("Starting SOLIDWORKS");
            }
            _ => {}
        }
        if let Some(i) = STAGES.iter().position(|s| s.0 == id) {
            self.show_stage(i);
        }
    }

    fn opened(self: &Rc<Self>) {
        self.show_stage(STAGES.len());
        self.title.set_label("SOLIDWORKS is open");
        self.detail.set_label("This window closes by itself.");
        self.log.idle("Finished.");
        let me = self.clone();
        glib::timeout_add_seconds_local_once(8, move || {
            if me.worker.borrow().is_some() {
                return;
            }
            // An early crash is worth telling, not hiding.
            if cleanup::cad_running(&me.paths) { me.window.close() } else { me.failed("SOLIDWORKS closed again right after it opened") }
        });
    }

    fn stopped(&self) {
        self.title.set_label("Everything is stopped");
        self.detail.set_label("");
        self.show_stage(usize::MAX);
        self.rows.iter().for_each(|(icon, _)| icon.set_icon_name(Some("content-loading-symbolic")));
        self.log.idle("Nothing is running.");
        self.again.set_label("Start SOLIDWORKS");
        self.again.set_visible(true);
    }

    fn failed(&self, reason: &str) {
        let stage = self.stage.get();
        self.show_stage(usize::MAX);
        for (i, (icon, _)) in self.rows.iter().enumerate() {
            icon.set_icon_name(Some(if i < stage { "object-select-symbolic" } else if i == stage { "dialog-error-symbolic" } else { "content-loading-symbolic" }));
        }
        self.title.set_label("SOLIDWORKS did not start");
        self.detail.set_label("");
        self.log.idle("Stopped after an error.");
        clear(&self.outcome);
        let mut text = reason.to_owned();
        if let Some(first) = text.get_mut(..1) { first.make_ascii_uppercase() }
        let reason_label = label(&text, &["heading"]);
        reason_label.set_selectable(true);
        let hint = label(notes::hint(reason).unwrap_or("The log below has the details."), &[]);
        self.outcome.append(&card("failed", &[reason_label.upcast_ref(), hint.upcast_ref()]));
        self.again.set_label("Try again");
        self.again.set_visible(true);
        self.window.present();
    }
}
