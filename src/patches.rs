//! Guarded binary patches. Vendor files are changed only inside this prefix or in a separate copy,
//! and only after the exact build (or, for the import swap, the exact structure) is recognised.
use crate::{hash, paths::write_atomic, pe};
use anyhow::{bail, Context, Result};
use std::{fs, path::{Path, PathBuf}};

pub const SWCOMPAT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/swcompat.dll"));
pub const CAD_MSI: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/cad-msi.exe"));
pub const TRAY: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/launcher-tray.exe"));
const EXPORTS: &str = include_str!("../win/swcompat.exports");

// ---- setup.exe: skip a false "IE10 required" answer ------------------------------------------

/// The same bootstrap ships in the HF4.13 full media and in the HF5.9 update.
pub const SETUP_SHA: &str = "c3aeeecdb030e124c74eb9a4897ff08c60122e2ed7bc2058b313c8c4cddb222a";
pub const PATCHED_SETUP: &str = "setup_swlauncher.exe";
const SETUP_BRANCH: usize = 0xc307;

/// The installer calls IE too old when WinINet lacks HttpWebSocketReceive. JNE becomes JMP to the
/// same place it goes when the export exists.
pub fn patched_setup(original: &[u8]) -> Result<Vec<u8>> {
    let at = if hash::bytes(original) == SETUP_SHA { SETUP_BRANCH } else { ie_check(original)? };
    if original.get(at) != Some(&0x75) {
        bail!("setup.exe does not have the expected branch");
    }
    let mut out = original.to_vec();
    out[at] = 0xeb;
    Ok(out)
}

/// Finds the check in other releases (R2027x moved it) by its code: GetProcAddress of exactly
/// that name, then a test of the result, then the JNE. Anything but one match is refused.
fn ie_check(d: &[u8]) -> Result<usize> {
    let exe = pe::parse(d)?;
    let hits: Vec<usize> = d.windows(20).enumerate().filter(|(i, w)| {
        // lea rdx,[name]; mov rcx,rax; call [GetProcAddress]; test rax,rax; jne
        w.starts_with(&[0x48, 0x8d, 0x15]) && w[7..12] == [0x48, 0x8b, 0xc8, 0xff, 0x15] && w[16..] == [0x48, 0x85, 0xc0, 0x75]
            && exe.rip_target(i + 7, i32::from_le_bytes(w[3..7].try_into().unwrap()))
                .and_then(|t| d.get(t..)).is_some_and(|t| t.starts_with(b"HttpWebSocketReceive\0"))
    }).map(|(i, _)| i + 19).collect();
    match hits[..] {
        [at] => Ok(at),
        _ => bail!("this setup.exe is from a release this tool does not know, and its browser check was not found"),
    }
}

// ---- CATSysTS.dll: import swcompat.dll in place of KERNEL32.dll ------------------------------

const CATSYS_KNOWN: [&str; 2] = [
    "acfb5354bf75164f1e81def14e856aa50004bfb365dea165dcb93c1f6c7b8f35", // HF4.13
    "1786dbca6b75a66d5cb7156b797135b44a0ccfeaff12780d89a92989175bc559", // HF5.9
];

pub fn catsys_known(data: &[u8]) -> bool {
    CATSYS_KNOWN.contains(&hash::bytes(data).as_str())
}

pub fn catsys_patched(data: &[u8]) -> bool {
    pe::parse(data).is_ok_and(|p| p.imports.contains_key("swcompat.dll"))
}

/// This patch only renames an import, so the structure says whether it is safe: every KERNEL32
/// function the DLL uses must be one the proxy forwards. That also covers later hotfixes.
pub fn patched_catsys(data: &[u8]) -> Result<Vec<u8>> {
    let before = pe::parse(data)?;
    if before.machine != 0x8664 {
        bail!("CATSysTS.dll is not an x64 DLL");
    }
    let wanted = before.imports.get("KERNEL32.dll").context("CATSysTS.dll does not import KERNEL32.dll")?;
    if let Some(name) = wanted.iter().find(|n| !EXPORTS.lines().any(|e| e == *n)) {
        bail!("this CATSysTS.dll build needs KERNEL32.{name}, which swcompat.dll does not forward");
    }
    let (old, new) = (b"KERNEL32.dll\0", b"swcompat.dll\0");
    let mut hits = data.windows(old.len()).enumerate().filter(|(_, w)| w == old).map(|(i, _)| i);
    let (Some(at), None) = (hits.next(), hits.next()) else {
        bail!("expected exactly one KERNEL32.dll name in CATSysTS.dll");
    };
    let mut out = data.to_vec();
    out[at..at + new.len()].copy_from_slice(new);
    if pe::parse(&out)?.imports.get("swcompat.dll") != Some(wanted) {
        bail!("the import rewrite did not preserve the function list");
    }
    Ok(out)
}

pub fn apply_catsys(dll: &Path) -> Result<()> {
    let data = fs::read(dll)?;
    let out = patched_catsys(&data)?;
    back_up(dll, "pre-swcompat", &data)?;
    write_atomic(&dll.with_file_name("swcompat.dll"), SWCOMPAT)?;
    write_atomic(dll, &out)
}

// ---- comctl32.dll: survive a null HDM_LAYOUT pointer -----------------------------------------

pub const COMCTL_SHA: &str = "d0616fbdb1649047ac7f0fea3a55f8ab70b33b4c0703c056a6706c43c0cf1676";

/// CAD sends HDM_LAYOUT with a null layout at startup and Wine writes through it. A jump to unused
/// space at the end of .text adds the missing null check, returning FALSE.
pub fn patched_comctl(original: &[u8]) -> Result<Vec<u8>> {
    const ENTRY: usize = 0x2ac1e;
    const CAVE: usize = 0xb1af0;
    const EPILOGUE: usize = 0x29c9e;
    const REPLACED: [u8; 12] = [0x49, 0x8b, 0x45, 0x08, 0x48, 0xc7, 0x40, 0x08, 0, 0, 0, 0];
    if hash::bytes(original) != COMCTL_SHA {
        bail!("comctl32.dll is not the UMU-Proton-10.0-4 build; refusing to change it");
    }
    let jump = |op: &[u8], at: usize, target: usize| {
        let rel = target as i64 - (at + op.len() + 4) as i64;
        [op, &(rel as i32).to_le_bytes()].concat()
    };
    let mut code = vec![0x4d, 0x85, 0xed]; // test r13, r13
    code.extend(jump(&[0x0f, 0x84], CAVE + 3, CAVE + 26)); // jz fail
    code.extend(REPLACED);
    code.extend(jump(&[0xe9], CAVE + 21, ENTRY + 12)); // back
    code.extend([0x45, 0x31, 0xff]); // fail: xor r15d, r15d
    code.extend(jump(&[0xe9], CAVE + 29, EPILOGUE));

    let mut b = original.to_vec();
    let pe = u32::from_le_bytes(b[60..64].try_into()?) as usize;
    let section = pe + 24 + u16::from_le_bytes(b[pe + 20..pe + 22].try_into()?) as usize;
    let layout: Vec<u8> = [0xb0af0u32, 0x1000, 0xb1000, 0x1000].iter().flat_map(|v| v.to_le_bytes()).collect();
    let marker = b"Wine builtin DLL\0";
    if &b[section..section + 8] != b".text\0\0\0" || b[section + 8..section + 24] != layout[..]
        || b[ENTRY..ENTRY + 12] != REPLACED || b[CAVE..CAVE + 64] != [0; 64] || &b[64..81] != marker {
        bail!("comctl32.dll does not have the expected layout");
    }
    b[CAVE..CAVE + code.len()].copy_from_slice(&code);
    b[ENTRY..ENTRY + 5].copy_from_slice(&jump(&[0xe9], ENTRY, CAVE));
    b[ENTRY + 5..ENTRY + 12].fill(0x90);
    b[section + 8..section + 12].copy_from_slice(&(0xb0af0 + code.len() as u32).to_le_bytes());
    // Without the builtin marker Wine loads this file and does not redirect to Proton's own copy.
    b[64..81].copy_from_slice(b"Wine patched DLL\0");
    Ok(b)
}

pub fn comctl_applied(dll: &Path) -> bool {
    let original = fs::read(backup_path(dll, "pre-header-guard")).and_then(|o| Ok((o, fs::read(dll)?)));
    original.is_ok_and(|(o, now)| patched_comctl(&o).is_ok_and(|want| want == now))
}

pub fn apply_comctl(dll: &Path) -> Result<()> {
    let data = fs::read(dll)?;
    let out = patched_comctl(&data)?;
    back_up(dll, "pre-header-guard", &data)?;
    // The prefix may hold a link into Proton. Renaming over it leaves the shared file alone.
    write_atomic(dll, &out)
}

// ----------------------------------------------------------------------------------------------

pub fn backup_path(file: &Path, tag: &str) -> PathBuf {
    file.with_file_name(format!("{}.{tag}", file.file_name().unwrap().to_string_lossy()))
}

/// Keep the original beside the patched file. An older, different backup is renamed, never lost.
fn back_up(file: &Path, tag: &str, data: &[u8]) -> Result<()> {
    let backup = backup_path(file, tag);
    if let Ok(old) = fs::read(&backup) {
        if old == data {
            return Ok(());
        }
        fs::rename(&backup, backup_path(file, &format!("{tag}-{}", &hash::bytes(&old)[..8])))?;
    }
    write_atomic(&backup, data)
}

#[cfg(test)]
mod tests {
    use super::*;

    mod matcher {
        include!("../win/matcher.rs");
    }

    fn matches(expr: &str, name: &str, ignore_case: bool) -> bool {
        let (e, n): (Vec<u16>, Vec<u16>) = (expr.encode_utf16().collect(), name.encode_utf16().collect());
        let up = |c: u16| if ignore_case { char::from_u32(c as u32).map_or(c, |c| c.to_uppercase().next().unwrap() as u16) } else { c };
        matcher::matches(&e, &n, up, &mut vec![0; 2 * (e.len() + 1)])
    }

    #[test]
    fn wildcard_rules() {
        for (expr, name, want) in [
            ("", "", true), ("", "A", false), ("A", "", false), ("*", "A.B", true),
            ("*.DLL", "FOO.DLL", true), ("*.DLL", "FOO.DLLX", false), ("A?C", "ABC", true), ("A?C", "AC", false),
            ("*A*B*", "XXAYYB", true), ("*A*B*", "XXBYYA", false), ("??", "A", false),
            ("<.TXT", "A.B.TXT", true), ("<", "A.B", false), ("<", "AB", true), ("<B", "A.B", true),
            (">>>.TXT", "A.TXT", true), (">>", "ABC", false), ("A\"", "A", true), ("A\"B", "A.B", true), ("A\"B", "AXB", false),
        ] {
            assert_eq!(matches(expr, name, true), want, "{expr:?} vs {name:?}");
        }
        assert!(matches("ÉTÉ*", "été.txt", true));
        assert!(!matches("ABC", "abc", false));
    }

    #[test]
    fn proxy_is_x64_and_imports_no_runtime() {
        let p = pe::parse(SWCOMPAT).unwrap();
        assert_eq!(p.machine, 0x8664);
        let dlls: Vec<_> = p.imports.keys().map(|k| k.to_lowercase()).collect();
        assert!(dlls.iter().all(|d| d.starts_with("kernel32") || d.starts_with("ntdll")), "{dlls:?}");
    }

    #[test]
    fn unknown_builds_are_refused() {
        assert!(patched_setup(b"MZ").is_err());
        assert!(patched_comctl(&[0; 100]).is_err());
        assert!(patched_catsys(SWCOMPAT).is_err()); // imports nothing named exactly KERNEL32.dll that we can redirect
    }

    /// cad-msi.exe imports KERNEL32.dll by that exact name, so it can stand in for CATSysTS.dll.
    #[test]
    fn import_swap_keeps_functions_and_original() {
        let dir = tempfile::tempdir().unwrap();
        let dll = dir.path().join("CATSysTS.dll");
        fs::write(&dll, CAD_MSI).unwrap();
        assert!(!catsys_patched(CAD_MSI));
        apply_catsys(&dll).unwrap();
        let now = fs::read(&dll).unwrap();
        assert!(catsys_patched(&now));
        assert_eq!(pe::parse(&now).unwrap().imports["swcompat.dll"], pe::parse(CAD_MSI).unwrap().imports["KERNEL32.dll"]);
        assert_eq!(fs::read(backup_path(&dll, "pre-swcompat")).unwrap(), CAD_MSI);
        assert_eq!(fs::read(dir.path().join("swcompat.dll")).unwrap(), SWCOMPAT);
    }

    /// Vendor files cannot ship with the source. SWL_VENDOR names a folder holding setup.exe and CATSysTS.dll.
    #[test]
    #[ignore = "needs vendor files"]
    fn vendor_files_patch() {
        let dir = PathBuf::from(std::env::var("SWL_VENDOR").unwrap());
        let old = fs::read(dir.join("setup.exe")).unwrap();
        let new = patched_setup(&old).unwrap();
        let changed: Vec<_> = (0..old.len()).filter(|&i| old[i] != new[i]).map(|i| (i, old[i], new[i])).collect();
        println!("setup.exe {changed:x?}");
        assert_eq!(changed.len(), 1);
        assert!(patched_setup(&new).is_err());
        patched_catsys(&fs::read(dir.join("CATSysTS.dll")).unwrap()).unwrap();
    }

    #[test]
    fn differing_backups_are_kept() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("a.dll");
        back_up(&file, "orig", b"one").unwrap();
        back_up(&file, "orig", b"one").unwrap();
        back_up(&file, "orig", b"two").unwrap();
        assert_eq!(fs::read(backup_path(&file, "orig")).unwrap(), b"two");
        assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 2);
    }
}
