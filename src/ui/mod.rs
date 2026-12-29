//! The two windows: the setup assistant and the launcher. Neither does the work itself. Each runs
//! this same program as a child and shows its output, so a crash or a long wait never freezes them.
mod launcher;
mod log;
mod setup;
mod site;
mod worker;

use crate::{desktop, notes::Note, paths::Paths};
use adw::prelude::*;
use anyhow::Result;
use std::rc::Rc;

const CSS: &str = "
.log { font-family: monospace; font-size: 0.86em; }
.log-pane { border-top: 1px solid alpha(currentColor, 0.15); }
.card-body { padding: 14px 16px; }
.ask { background: alpha(@accent_bg_color, 0.14); }
.failed { background: alpha(@error_bg_color, 0.16); }
.good { background: alpha(@success_bg_color, 0.16); }
.address { font-family: monospace; padding: 0 10px; }
";

fn app(id: &str, build: impl Fn(&adw::Application) + 'static) -> Result<()> {
    // Started from a service or an old terminal, the display variables may be missing.
    if std::env::var_os("WAYLAND_DISPLAY").is_none() && std::env::var_os("DISPLAY").is_none() {
        crate::launch::adopt_session_display();
    }
    let app = adw::Application::builder().application_id(id).build();
    app.connect_startup(|_| {
        let css = gtk::CssProvider::new();
        css.load_from_string(CSS);
        gtk::style_context_add_provider_for_display(&gtk::gdk::Display::default().unwrap(), &css, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION);
    });
    // A second click on the icon brings the open window forward.
    app.connect_activate(move |app| match app.active_window() {
        Some(window) => window.present(),
        None => build(app),
    });
    app.run_with_args::<&str>(&[]);
    Ok(())
}

pub fn assistant(paths: Paths, site: bool) -> Result<()> {
    let paths = Rc::new(paths);
    app(desktop::SETUP_ID, move |app| setup::open(app, paths.clone(), site))
}

pub fn launcher(paths: Paths) -> Result<()> {
    let paths = Rc::new(paths);
    app(desktop::LAUNCH_ID, move |app| launcher::open(app, paths.clone()))
}

fn label(text: &str, classes: &[&str]) -> gtk::Label {
    gtk::Label::builder().label(text).wrap(true).wrap_mode(gtk::pango::WrapMode::WordChar).xalign(0.0)
        .css_classes(classes.iter().map(|c| c.to_string()).collect::<Vec<_>>()).build()
}

/// A rounded box holding `children`. `kind` adds a colour: ask, failed or good.
fn card(kind: &str, children: &[&gtk::Widget]) -> gtk::Box {
    let card = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(8).build();
    card.set_css_classes(&["card", "card-body", kind]);
    children.iter().for_each(|c| card.append(*c));
    card
}

fn note_card(note: &Note) -> gtk::Box {
    let (title, body) = (label(note.title, &["heading"]), label(note.body, &[]));
    card("", &[title.upcast_ref(), body.upcast_ref()])
}

fn clear(of: &gtk::Box) {
    while let Some(child) = of.first_child() {
        of.remove(&child);
    }
}

/// "3 min 05 s"
fn duration(seconds: u64) -> String {
    if seconds < 60 { format!("{seconds} s") } else { format!("{} min {:02} s", seconds / 60, seconds % 60) }
}

fn size(bytes: u64) -> String {
    if bytes >= 1_000_000_000 { format!("{:.1} GB", bytes as f64 / 1e9) } else { format!("{:.0} MB", bytes as f64 / 1e6) }
}

fn show_folder(path: &std::path::Path) {
    let _ = std::process::Command::new("xdg-open").arg(path).spawn();
}
