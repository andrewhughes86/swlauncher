//! The 3DEXPERIENCE site inside the window. The site offers the desktop download only to browsers on
//! Windows, so this view says it is one, as `browser.rs` does for Firefox.
use super::{duration, label, size};
use crate::{paths::{self, Paths}, setup::MEDIA_NAME};
use adw::prelude::*;
use std::{cell::{Cell, RefCell}, path::PathBuf, rc::Rc, time::{Duration, Instant}};
use webkit::{prelude::*, NavigationPolicyDecision, PolicyDecisionType, ResponsePolicyDecision, UserContentInjectedFrames, UserScript, UserScriptInjectionTime};

const AGENT: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36";
/// The site checks these fields as well as the header.
const IDENTITY: &str = "for (const [k, v] of [['platform', 'Win32'], ['vendor', 'Google Inc.'], \
    ['appVersion', navigator.userAgent.slice(8)]]) Object.defineProperty(Navigator.prototype, k, {get: () => v, configurable: true});";

pub struct Site {
    pub root: gtk::Box,
    view: webkit::WebView,
    download: RefCell<Option<webkit::Download>>,
    /// Called with the ZIP once it is complete.
    finished: RefCell<Option<Box<dyn Fn()>>>,
}

fn host(uri: &str) -> &str {
    uri.split_once("://").map_or("", |(_, rest)| rest.split(['/', '?', '#']).next().unwrap())
}

/// Why this file should not be downloaded, if so.
fn wrong_file(name: &str) -> Option<String> {
    if name.starts_with(MEDIA_NAME) && name.ends_with(".zip") {
        return None;
    }
    let what = if name.starts_with("3DEXPERIENCELauncher") { "The launcher comes with the full installer, so you do not need this one." }
        else if name.contains("Delta") { "Delta packages only update an existing installation." }
        else if name.contains("NativeApps") { "That is the 3DEXPERIENCE apps package. It does not contain SOLIDWORKS." }
        else { "It is not the SOLIDWORKS installer." };
    Some(format!("Stopped the download of {name}. {what} Choose 3DEXPERIENCE SOLIDWORKS Desktop > Full > Download. \
        That file starts with {MEDIA_NAME}."))
}

fn free_space(dir: &std::path::Path) -> u64 {
    let Ok(c) = std::ffi::CString::new(dir.as_os_str().as_encoded_bytes()) else { return u64::MAX };
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    if unsafe { libc::statvfs(c.as_ptr(), &mut st) } == 0 { st.f_bavail * st.f_frsize } else { u64::MAX }
}

impl Site {
    pub fn new(paths: &Paths) -> Rc<Self> {
        use std::os::unix::fs::PermissionsExt;
        let data = paths.webview_data();
        let _ = std::fs::create_dir_all(&data);
        let _ = std::fs::set_permissions(&data, std::fs::Permissions::from_mode(0o700)); // sign-in cookies
        let session = webkit::NetworkSession::new(data.to_str(), data.join("cache").to_str());
        if let Some(cookies) = session.cookie_manager() {
            cookies.set_persistent_storage(&data.join("cookies.sqlite").to_string_lossy(), webkit::CookiePersistentStorage::Sqlite);
        }
        let content = webkit::UserContentManager::new();
        content.add_script(&UserScript::new(IDENTITY, UserContentInjectedFrames::AllFrames, UserScriptInjectionTime::Start, &[], &[]));
        let settings = webkit::Settings::builder().user_agent(AGENT).build();
        let view = webkit::WebView::builder().network_session(&session).user_content_manager(&content).settings(&settings).vexpand(true).build();

        let icon = |name, tip: &str| gtk::Button::builder().icon_name(name).tooltip_text(tip).css_classes(["flat"]).build();
        let (back, reload) = (icon("go-previous-symbolic", "Back"), icon("view-refresh-symbolic", "Reload"));
        // You type a password here, so always show whose page this is.
        let address = gtk::Label::builder().hexpand(true).xalign(0.0).ellipsize(gtk::pango::EllipsizeMode::Middle).css_classes(["address"]).build();
        let bar = gtk::Box::builder().spacing(4).margin_start(6).margin_end(6).margin_top(4).margin_bottom(4).build();
        bar.append(&back);
        bar.append(&reload);
        bar.append(&address);

        let message = label("", &["card-body"]);
        let progress = gtk::ProgressBar::builder().show_text(true).hexpand(true).valign(gtk::Align::Center).build();
        let cancel = gtk::Button::builder().label("Cancel download").build();
        let status = gtk::Box::builder().spacing(12).margin_start(12).margin_end(12).margin_top(8).margin_bottom(8).visible(false).build();
        status.append(&progress);
        status.append(&cancel);
        message.set_visible(false);

        let root = gtk::Box::new(gtk::Orientation::Vertical, 0);
        root.append(&bar);
        root.append(&message);
        root.append(&view);
        root.append(&status);
        let site = Rc::new(Self { root, view: view.clone(), download: RefCell::default(), finished: RefCell::default() });

        back.connect_clicked({ let v = view.clone(); move |_| v.go_back() });
        reload.connect_clicked({ let v = view.clone(); move |_| v.reload() });
        view.connect_uri_notify(move |v| {
            let uri = v.uri().unwrap_or_default();
            address.set_label(&format!("{} {}", if uri.starts_with("https://") { "🔒" } else { "" }, host(&uri)));
        });
        // The site opens some pages in new windows. Show them here, where they cannot get lost.
        view.connect_create(|v, action| {
            if let Some(request) = action.request() {
                v.load_request(&request);
            }
            None
        });
        view.connect_decide_policy(|_, decision, kind| {
            match kind {
                PolicyDecisionType::NavigationAction => {
                    let uri = decision.downcast_ref::<NavigationPolicyDecision>().and_then(|d| d.navigation_action())
                        .and_then(|a| a.request()).and_then(|r| r.uri()).unwrap_or_default();
                    // Plain http and links meant for other programs have no place here.
                    if !["https://", "about:", "blob:https://", "data:"].iter().any(|s| uri.starts_with(s)) {
                        decision.ignore();
                        return true;
                    }
                }
                PolicyDecisionType::Response if decision.downcast_ref::<ResponsePolicyDecision>().is_some_and(|r| !r.is_mime_type_supported()) => {
                    decision.download();
                    return true;
                }
                _ => {}
            }
            false
        });
        cancel.connect_clicked({ let site = Rc::downgrade(&site); move |_| {
            if let Some(d) = site.upgrade().and_then(|s| s.download.borrow().clone()) { d.cancel() }
        }});
        session.connect_download_started({ let site = Rc::downgrade(&site); move |_, download| {
            let Some(site) = site.upgrade() else { return };
            let tell = { let message = message.clone(); move |text: &str| { message.set_label(text); message.set_visible(!text.is_empty()) } };
            tell("");
            download.set_allow_overwrite(false);
            let refused = Rc::new(Cell::new(false));
            download.connect_decide_destination({
                let (site, status, tell, refused) = (Rc::downgrade(&site), status.clone(), tell.clone(), refused.clone());
                move |d, name| {
                    let Ok(folder) = paths::downloads() else { return false };
                    let _ = std::fs::create_dir_all(&folder);
                    let need = d.response().map_or(0, |r| r.content_length());
                    let name = name.rsplit('/').next().unwrap();
                    let problem = wrong_file(name).or_else(|| {
                        let free = free_space(&folder);
                        // The ZIP, and its unpacked copy of about the same size.
                        (free < need * 2).then(|| format!("Not enough disk space: {} free, and this download and its unpacked copy need {}.", size(free), size(need * 2)))
                    }).or_else(|| site.upgrade()?.download.borrow().is_some().then(|| "That download is already running, see below.".into()));
                    if let Some(problem) = problem {
                        refused.set(true);
                        tell(&problem);
                        d.cancel();
                        return true;
                    }
                    d.set_destination(&folder.join(name).to_string_lossy());
                    if let Some(site) = site.upgrade() { *site.download.borrow_mut() = Some(d.clone()) }
                    status.set_visible(true);
                    true
                }
            });
            let started = Instant::now();
            download.connect_received_data({ let progress = progress.clone(); let last = Cell::new(Instant::now() - Duration::from_secs(1)); move |d, _| {
                if last.get().elapsed() < Duration::from_millis(500) { return }
                last.set(Instant::now());
                let (done, total) = (d.received_data_length(), d.response().map_or(0, |r| r.content_length()));
                let speed = done as f64 / started.elapsed().as_secs_f64().max(1.0);
                if total > 0 {
                    progress.set_fraction(done as f64 / total as f64);
                    progress.set_text(Some(&format!("{} of {}, {} left", size(done), size(total), duration((total.saturating_sub(done) as f64 / speed.max(1.0)) as u64))));
                } else {
                    progress.pulse();
                    progress.set_text(Some(&size(done)));
                }
            }});
            let failed = Rc::new(Cell::new(false));
            download.connect_failed({ let (tell, refused, failed) = (tell.clone(), refused.clone(), failed.clone()); move |_, error| {
                failed.set(true);
                if !refused.get() {
                    tell(&format!("The download stopped: {}. Start it again from the site.", error.message()));
                }
            }});
            download.connect_finished({ let (site, status) = (Rc::downgrade(&site), status.clone()); move |d| {
                let Some(site) = site.upgrade() else { return };
                if refused.get() || site.download.borrow().as_ref() != Some(d) { return }
                *site.download.borrow_mut() = None;
                status.set_visible(false);
                if !failed.get() {
                    tell("The installer is downloaded.");
                    if let Some(f) = &*site.finished.borrow() { f() }
                }
            }});
        }});
        site
    }

    pub fn load(&self, url: &str) {
        if self.view.uri().is_none() {
            self.view.load_uri(url);
        }
    }

    pub fn downloading(&self) -> bool {
        self.download.borrow().is_some()
    }

    pub fn on_finished(&self, f: impl Fn() + 'static) {
        *self.finished.borrow_mut() = Some(Box::new(f));
    }
}

/// The complete installer ZIP in Downloads, if it is there.
pub fn have_media() -> Option<PathBuf> {
    crate::setup::newest_media(&paths::downloads().ok()?).ok()?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_full_installer_is_accepted() {
        assert_eq!(wrong_file("SOLIDWORKS_3DEXP_Desktop.Full-CP0500V6R2027x.HF0.8.Windows64.zip"), None);
        for bad in ["HF_NativeApps_3DEXP_Cloud.Full-CP0359V6R2027x.HF0.24.Windows64.zip", "3DEXPERIENCELauncher.msi",
            "SOLIDWORKS_3DEXP_Desktop.Delta-CP0500V6R2027x.HF0.8.Windows64.zip"] {
            assert!(wrong_file(bad).unwrap().contains("Full > Download"), "{bad}");
        }
    }

    #[test]
    fn hosts() {
        assert_eq!(host("https://a-ifwe.3dexperience.3ds.com/x?y"), "a-ifwe.3dexperience.3ds.com");
        assert_eq!(host("about:blank"), "");
    }
}
