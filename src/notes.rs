//! What to know at each step. Every note here is a place where someone really got stuck.

pub struct Note {
    pub title: &'static str,
    pub body: &'static str,
}

const fn n(title: &'static str, body: &'static str) -> Note {
    Note { title, body }
}

pub const START: &[Note] = &[
    n("What you need", "An Intel or AMD computer, a SOLIDWORKS for Makers subscription, about 120 GB of free disk space, and an hour or two. \
        Most of that time is downloading (27 GB) and waiting."),
    n("You can stop at any time", "Every step checks whether it is already done. Close this window, restart the computer, \
        come back: it continues where it was."),
    n("Low memory", "SOLIDWORKS asks for 16 GB. With 8 GB it runs, but close your browser and other large programs first."),
];

pub fn for_step(id: &str) -> &'static [Note] {
    match id {
        "runtime" => const { &[n("One large download", "About 490 MB. If your connection drops, start again: it resumes.")] },
        "prefix" => const { &[n("The first run is slower", "It also downloads the container that Windows programs run in. A minute \
            or two without new log lines is normal.")] },
        "dotnet" => const { &[
            n("This takes about 10 minutes and says little", "Look at the activity line above the log. As long as it reports \
                work, it is not stuck."),
            n("\"Bad system call\" in the log", "Often harmless. If .NET did not finish, this step tries again by itself, up to 3 times."),
        ] },
        "webview2" => const { &[n("No window appears", "Microsoft's installer runs silently. It usually takes a few minutes.")] },
        "browser" => const { &[
            n("The right download", "On the site: Compass (top left) > All Apps > Members Control Center > gear \"Configure Apps \
                Installation\" > 3DEXPERIENCE SOLIDWORKS Desktop > Full > Download."),
            n("Files that look right but are not", "3DEXPERIENCELauncher.msi is not needed. HF_NativeApps_3DEXP_Cloud, \
                X-CAD, \"Desktop Apps\" and anything marked Delta are other products. The file you need starts with \
                SOLIDWORKS_3DEXP_Desktop.Full and is about 27 GB."),
            n("Use Download, not Install or Open", "Install starts a different installer that does not work here."),
            n("Your platform address", "It is in your Makers welcome email, and looks like \
                https://oi000123456-usw1-makers-ifwe.3dexperience.3ds.com"),
        ] },
        "media" => const { &[
            n("Nothing to do if the ZIP is in Downloads", "It is found by its name. Otherwise choose the file or the folder it is in."),
            n("Unpacking takes a while", "About 28 GB, and every file is checked. You can delete the ZIP afterwards."),
        ] },
        "platform" => const { &[
            n("Choose XWB", "When the installer lists editions, pick XWB, 3DEXPERIENCE SOLIDWORKS Professional. That is what a \
                Makers licence covers. Another edition installs fine, and then fails with \"License error 20\"."),
            n("Keep the default folder", "The fixes in this program look for it there."),
            n("It looks frozen, but it is not", "SOLIDWORKS takes about 10 minutes. The \"Toolbox Updates\" window alone stands \
                still for about 5. Check the activity line above the log before you worry."),
            n("Keep this window open", "While the vendor's installer runs, this program repairs the packages it is about to \
                install. Closing it makes them fail with error 1603."),
            n("\"Compilation of OM dictionaries\" failed", "Click Restart installation in the vendor's window. The file has been patched by then."),
            n("Asked about updates?", "Choose on demand, not automatic. R2027x does not ask."),
        ] },
        "cad" => const { &[n("R2026x only", "From R2027x the previous step installs SOLIDWORKS, and this one has nothing to do.")] },
        "desktop" => const { &[n("Afterwards", "Start SOLIDWORKS from its icon. You do not need the website's Open button.")] },
        _ => &[],
    }
}

pub const LAUNCH: &[Note] = &[
    n("Sign in when asked", "If your session has expired, Dassault's own sign-in window opens. It can hide behind others: \
        try Alt+Tab, or Super+W on COSMIC."),
    n("Click once, then wait", "Starting takes about a minute. Clicking again does not make it faster."),
    n("A popup is hidden", "SOLIDWORKS often waits for a small dialog behind its main window. Alt+Tab brings it forward. \
        On COSMIC, Super+G makes a tiled window float."),
    n("The 3D view is black", "Options > System Options > Performance: switch off \"Enhanced graphics performance\", then restart SOLIDWORKS."),
    n("License error 20", "The wrong edition is installed. Run the vendor installer again and choose XWB."),
    n("Slow", "SOLIDWORKS wants 16 GB of memory. Close browsers and other large programs."),
];

/// Advice for a log line or an error message.
pub fn hint(text: &str) -> Option<&'static str> {
    let t = text.to_lowercase();
    let has = |w: &str| t.contains(w);
    Some(if has("bad system call") {
        "\"Bad system call\" is often harmless. The step checks the result and tries again if needed."
    } else if has("1603") {
        "Error 1603 comes from a vendor package that was not repaired in time. Keep this window open and run the platform step again."
    } else if has("license error 20") || has("license not granted") {
        "The wrong edition is installed. Run the vendor installer again and choose XWB, SOLIDWORKS Professional."
    } else if has("uid map") || has("creating new namespace failed") {
        "Your system blocks the container that Wine runs in. On Ubuntu, install swlauncher from the .deb package, which allows it."
    } else if has("no space left") {
        "The disk is full. You need about 120 GB free. The downloaded ZIP can be deleted once it is unpacked."
    } else if has("could not resolve host") || has("network is unreachable") || has("connection timed out") || has("curl: (") {
        "This looks like a network problem. Check your connection and try again. Downloads resume."
    } else if has("solidworks is running") || has("already running") {
        "Save your work, close SOLIDWORKS, then try again."
    } else if has("did not start within") {
        "Sometimes a Windows program dies while starting. Try again. If it repeats, press \"Stop everything\" and start again."
    } else if has("sign-in window was closed") {
        "SOLIDWORKS needs you signed in. Start it again and sign in when Dassault's window opens."
    } else {
        return None;
    })
}

#[cfg(test)]
mod tests {
    #[test]
    fn known_failures_have_a_hint() {
        for text in ["SOLIDWORKS Install failed code:1603", "line 5: 123 Bad system call (core dumped)", "License error 20",
            "write error: No space left on device", "curl: (6) Could not resolve host"] {
            assert!(super::hint(text).is_some(), "{text}");
        }
        assert!(super::hint("Extracting Proton...").is_none());
    }
}
