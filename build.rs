//! Cross-compiles the Windows helpers in win/ so the main binary can embed them.
use std::{env, fs, path::PathBuf, process::Command};

fn main() {
    println!("cargo:rerun-if-changed=win");
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());

    let mut dll = vec!["/NOENTRY".to_string(), "/EXPORT:GetProcAddress=CompatGetProcAddress".into()];
    let exports = fs::read_to_string("win/swcompat.exports").unwrap();
    for name in exports.lines().filter(|n| *n != "GetProcAddress") {
        dll.push(format!("/EXPORT:{name}=KERNEL32.{name}"));
    }
    let exe = ["/ENTRY:entry".to_string(), "/SUBSYSTEM:CONSOLE".into()];
    let gui = ["/ENTRY:entry".to_string(), "/SUBSYSTEM:WINDOWS".into()];
    std::thread::scope(|s| {
        s.spawn(|| helper("win/swcompat.rs", "cdylib", &out.join("swcompat.dll"), &dll));
        s.spawn(|| helper("win/cad_msi.rs", "bin", &out.join("cad-msi.exe"), &exe));
        s.spawn(|| helper("win/tray.rs", "bin", &out.join("launcher-tray.exe"), &gui));
    });
}

fn helper(source: &str, kind: &str, out: &PathBuf, link_args: &[String]) {
    let mut cmd = Command::new(env::var("RUSTC").unwrap());
    cmd.args(["--edition=2021", "--target=x86_64-pc-windows-msvc", "--crate-type", kind])
        .args(["-Copt-level=2", "-Cpanic=abort", "-Clinker=rust-lld", "-Clinker-flavor=lld-link"])
        .args(["-Clink-arg=/NODEFAULTLIB", "-Cdefault-linker-libraries=no"])
        .arg(source).arg("-o").arg(out);
    for arg in link_args {
        cmd.arg(format!("-Clink-arg={arg}"));
    }
    // Flags meant for the host build must not leak into the Windows one.
    cmd.env_remove("CARGO_ENCODED_RUSTFLAGS").env_remove("RUSTFLAGS");
    let status = cmd.status().expect("could not run rustc");
    assert!(status.success(), "building {source} failed; is the Windows target installed? \
        (rustup target add x86_64-pc-windows-msvc)");
}
