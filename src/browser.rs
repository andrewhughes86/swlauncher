//! A separate Firefox profile that identifies as Windows. The 3DEXPERIENCE site hides the desktop
//! app from Linux browsers, and it checks the JavaScript fields as well as the User-Agent.
use crate::{launch, paths::Paths};
use anyhow::{bail, Context, Result};
use std::{
    fs, io::{BufRead, BufReader, Read, Write}, net::{TcpListener, TcpStream},
    process::{Command, Stdio}, time::{Duration, Instant},
};

const MARKER: &str = "// Managed by swlauncher\n";

/// Accept only a real HTTPS 3ds.com address.
fn platform_url(url: &str) -> Result<()> {
    let host = url.strip_prefix("https://").context("the platform URL must start with https://")?
        .split(['/', '?', '#']).next().unwrap();
    if !host.ends_with(".3ds.com") || !host.chars().all(|c| c.is_ascii_alphanumeric() || ".-".contains(c)) {
        bail!("expected your own platform address, such as https://r1132101234567-eu1-ifwe.3dexperience.3ds.com/");
    }
    if url.chars().any(|c| c.is_whitespace() || c.is_control()) {
        bail!("the platform URL contains spaces or control characters");
    }
    Ok(())
}

pub fn save_url(paths: &Paths, url: &str) -> Result<()> {
    platform_url(url.trim())?;
    fs::create_dir_all(&paths.home)?;
    Ok(fs::write(paths.platform_url(), url.trim())?)
}

fn firefox_version() -> Result<String> {
    let out = Command::new("firefox").arg("--version").output().context("Firefox is required")?;
    let text = String::from_utf8_lossy(&out.stdout).into_owned();
    text.split_whitespace().last().map(|v| v.split(|c: char| !c.is_ascii_digit() && c != '.').next().unwrap().to_owned())
        .filter(|v| !v.is_empty()).context("could not read the Firefox version")
}

fn agent(version: &str) -> String {
    // Real Firefox reports only major.0 here.
    let major = version.split('.').next().unwrap();
    format!("Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:{major}.0) Gecko/20100101 Firefox/{major}.0")
}

fn configure(paths: &Paths, agent: &str) -> Result<()> {
    use std::os::unix::fs::PermissionsExt;
    let profile = paths.browser_profile();
    let file = profile.join("user.js");
    if fs::read_to_string(&file).is_ok_and(|t| !t.starts_with(MARKER)) {
        bail!("{} was not written by swlauncher; leaving it alone", file.display());
    }
    fs::create_dir_all(&profile)?;
    fs::set_permissions(&profile, fs::Permissions::from_mode(0o700))?; // sign-in cookies
    let mut js = MARKER.to_owned();
    for (key, value) in [
        ("general.useragent.override", agent), ("general.platform.override", "Win32"),
        ("general.oscpu.override", "Windows NT 10.0; Win64; x64"), ("general.appversion.override", "5.0 (Windows)"),
    ] {
        js += &format!("user_pref({}, {});\n", serde_json::json!(key), serde_json::json!(value));
    }
    Ok(fs::write(file, js)?)
}

/// Create the profile without opening it. Links that SOLIDWORKS opens go there.
pub fn prepare(paths: &Paths) -> Result<()> {
    configure(paths, &agent(&firefox_version()?))
}

fn respond(mut s: &TcpStream, status: &str, body: &str) -> Result<()> {
    Ok(write!(s, "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len())?)
}

/// Serve one request of the identity page. Some(ok) once the browser has reported its identity.
fn handle(stream: TcpStream, agent: &str, url: &str) -> Result<Option<bool>> {
    stream.set_nonblocking(false)?;
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    let mut reader = BufReader::new((&stream).take(64 * 1024));
    let mut request = String::new();
    reader.read_line(&mut request)?;
    let (mut length, mut header_agent) = (0, String::new());
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line)? == 0 || line.trim().is_empty() {
            break;
        }
        if let Some((name, value)) = line.split_once(':') {
            match name.to_lowercase().as_str() {
                "content-length" => length = value.trim().parse().unwrap_or(0),
                "user-agent" => header_agent = value.trim().into(),
                _ => {}
            }
        }
    }
    if request.starts_with("GET / ") {
        let target = serde_json::json!(url).to_string().replace('<', "\\u003c");
        respond(&stream, "200 OK", &format!("<!doctype html><title>SOLIDWORKS browser check</title><p>Checking the Windows identity...</p><script>\
            fetch('/identity',{{method:'POST',body:JSON.stringify({{ua:navigator.userAgent,platform:navigator.platform,oscpu:navigator.oscpu||''}})}})\
            .then(r=>{{if(r.ok)location.replace({target});else document.body.textContent='Windows identity check failed.'}})</script>"))?;
        return Ok(None);
    }
    if !request.starts_with("POST /identity ") || length == 0 || length > 4096 {
        respond(&stream, "404 Not Found", "")?;
        return Ok(None);
    }
    let mut body = vec![0; length];
    reader.read_exact(&mut body)?;
    let id: serde_json::Value = serde_json::from_slice(&body)?;
    let ok = id["ua"] == agent && header_agent == agent && id["platform"] == "Win32"
        && id["oscpu"].as_str().is_some_and(|o| o.contains("Windows"));
    respond(&stream, if ok { "200 OK" } else { "400 Bad Request" }, "")?;
    if !ok {
        eprintln!("Identity mismatch: {id}");
    }
    Ok(Some(ok))
}

/// Open the platform in the Windows profile, after a local page has checked what sites will see.
pub fn open(paths: &Paths, headless_check: bool) -> Result<()> {
    let url = if headless_check { "about:blank".into() } else {
        fs::read_to_string(paths.platform_url())
            .context("no platform URL saved yet; run `swlauncher browser https://YOUR-PLATFORM.3dexperience.3ds.com/`")?
    };
    let agent = agent(&firefox_version()?);
    configure(paths, &agent)?;
    let listener = TcpListener::bind("127.0.0.1:0")?;
    listener.set_nonblocking(true)?;
    let mut cmd = Command::new("firefox");
    if headless_check {
        cmd.arg("--headless");
    }
    let mut child = cmd.args(["--new-instance", "--profile"]).arg(paths.browser_profile())
        .arg(format!("http://{}/", listener.local_addr()?))
        .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn()?;

    let start = Instant::now();
    let verified = loop {
        match listener.accept() {
            // Browsers open spare connections; a bad request is not a verdict.
            Ok((stream, _)) => if let Ok(Some(ok)) = handle(stream, &agent, &url) { break ok },
            Err(_) => std::thread::sleep(Duration::from_millis(50)),
        }
        if let Some(status) = child.try_wait()? {
            bail!("Firefox closed before the check finished ({status}). Is that profile already open?");
        }
        if start.elapsed() > Duration::from_secs(60) {
            let _ = child.kill();
            bail!("Firefox did not load the check page within 60 seconds");
        }
    };
    if headless_check || !verified {
        let _ = child.kill();
        let _ = child.wait();
    }
    if !verified {
        bail!("Firefox does not identify as Windows; the site would hide the desktop app");
    }
    println!("Firefox identifies as Windows.");
    if !headless_check {
        println!("Opened your platform. Sign in there. This command ends when you close that window.");
        child.wait()?;
    }
    Ok(())
}

/// Links that programs in the prefix open: hand them to the signed-in profile.
pub fn open_url(paths: &Paths, url: &str) -> Result<()> {
    if !(url.starts_with("https://") || url.starts_with("http://")) {
        bail!("only web links are opened");
    }
    launch::adopt_session_display();
    if !paths.browser_profile().join("user.js").exists() {
        Command::new("xdg-open").arg(url).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn()?;
        return Ok(());
    }
    Command::new("firefox").arg("--profile").arg(paths.browser_profile()).args(["--new-tab", url])
        .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_vendor_urls() {
        for ok in ["https://r1-eu1-ifwe.3dexperience.3ds.com/", "https://a.3ds.com/x#dashboard:1"] {
            assert!(platform_url(ok).is_ok(), "{ok}");
        }
        for bad in ["http://a.3ds.com/", "https://3ds.com.evil.com/", "https://evil.com/.3ds.com", "https://u:p@a.3ds.com/", "https://evil.com#.3ds.com", "https://evil3ds.com/"] {
            assert!(platform_url(bad).is_err(), "{bad}");
        }
    }
}
