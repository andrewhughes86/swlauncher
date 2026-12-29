//! cad-msi.exe [--patch-only] PACKAGE.msi: switch off the CAD MSI's broken ZIP step, then install it
//! (or, with --patch-only, also select every feature and leave installing to the vendor's installer).
//!
//! The MSI's InstallSpatialIOP action unzips spatialiop.zip through the Windows ZIP shell folder,
//! which Wine doesn't implement well enough. swlauncher extracts that ZIP itself first, then runs this on a
//! COPY of the MSI. The result code goes to C:\swlauncher-msi-result.txt, because a UMU process
//! does not exit reliably while the prefix's server is persistent.
#![no_std]
#![no_main]
#![allow(non_snake_case)]

use core::ffi::c_void;
use core::ptr::{null, null_mut};

mod rt {
    include!("rt.rs");
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { ExitProcess(0xC000_0409) }
}

#[link(name = "KERNEL32.dll", kind = "raw-dylib", modifiers = "+verbatim")]
extern "system" {
    fn ExitProcess(code: u32) -> !;
    fn GetCommandLineW() -> *mut u16;
    fn CreateFileW(name: *const u16, access: u32, share: u32, sec: *const c_void, how: u32, flags: u32, tpl: *mut c_void) -> *mut c_void;
    fn WriteFile(file: *mut c_void, data: *const u8, len: u32, written: *mut u32, ov: *mut c_void) -> i32;
    fn CloseHandle(h: *mut c_void) -> i32;
}
#[link(name = "msi", kind = "raw-dylib")]
extern "system" {
    fn MsiSetInternalUI(level: u32, window: *mut c_void) -> u32;
    fn MsiEnableLogW(mode: u32, file: *const u16, attrs: u32) -> u32;
    fn MsiInstallProductW(package: *const u16, command: *const u16) -> u32;
    fn MsiOpenDatabaseW(path: *const u16, persist: *const u16, db: *mut u32) -> u32;
    fn MsiDatabaseOpenViewW(db: u32, query: *const u16, view: *mut u32) -> u32;
    fn MsiViewExecute(view: u32, record: u32) -> u32;
    fn MsiViewFetch(view: u32, record: *mut u32) -> u32;
    fn MsiRecordGetStringW(record: u32, field: u32, buf: *mut u16, len: *mut u32) -> u32;
    fn MsiDatabaseCommit(db: u32) -> u32;
    fn MsiCloseHandle(h: u32) -> u32;
}

macro_rules! w {
    ($s:expr) => {{
        const S: &[u8] = $s.as_bytes();
        const W: [u16; S.len() + 1] = {
            let mut out = [0u16; S.len() + 1];
            let mut i = 0;
            while i < S.len() {
                out[i] = S[i] as u16;
                i += 1;
            }
            out
        };
        static T: [u16; S.len() + 1] = W;
        T.as_ptr()
    }};
}

unsafe fn finish(code: u32) -> ! {
    let mut digits = [0u8; 10];
    let (mut at, mut left) = (digits.len(), code);
    loop {
        at -= 1;
        digits[at] = b'0' + (left % 10) as u8;
        left /= 10;
        if left == 0 {
            break;
        }
    }
    let file = CreateFileW(w!("C:\\swlauncher-msi-result.txt"), 0x4000_0000, 0, null(), 2, 0x80, null_mut());
    if file as isize != -1 {
        let mut written = 0;
        WriteFile(file, digits.as_ptr().add(at), (digits.len() - at) as u32, &mut written, null_mut());
        CloseHandle(file);
    }
    ExitProcess(code)
}

unsafe fn check(code: u32) {
    if code != 0 {
        finish(code);
    }
}

unsafe fn run(db: u32, query: *const u16) {
    let mut view = 0;
    check(MsiDatabaseOpenViewW(db, query, &mut view));
    check(MsiViewExecute(view, 0));
    MsiCloseHandle(view);
}

/// The command line after argv[0] and an optional --patch-only, with one pair of surrounding quotes
/// removed in place.
unsafe fn package_argument() -> (bool, *const u16) {
    const QUOTE: u16 = b'"' as u16;
    const SPACE: u16 = b' ' as u16;
    let mut p = GetCommandLineW();
    let mut quoted = false;
    while *p != 0 && (quoted || *p != SPACE) {
        if *p == QUOTE {
            quoted = !quoted;
        }
        p = p.add(1);
    }
    while *p == SPACE {
        p = p.add(1);
    }
    let flag = w!("--patch-only ");
    let mut n = 0;
    while *flag.add(n) != 0 && *p.add(n) == *flag.add(n) {
        n += 1;
    }
    let patch_only = *flag.add(n) == 0;
    if patch_only {
        p = p.add(n);
        while *p == SPACE {
            p = p.add(1);
        }
    }
    if *p == QUOTE {
        p = p.add(1);
        let mut end = p;
        while *end != 0 && *end != QUOTE {
            end = end.add(1);
        }
        *end = 0;
    }
    (patch_only, p)
}

#[no_mangle]
pub unsafe extern "system" fn entry() -> ! {
    let (patch_only, package) = package_argument();
    if *package == 0 {
        finish(87); // ERROR_INVALID_PARAMETER
    }
    let (mut db, mut view, mut record) = (0, 0, 0);
    check(MsiOpenDatabaseW(package, 1 as *const u16, &mut db)); // MSIDBOPEN_TRANSACT
    // Only continue if the action is the one this workaround replaces.
    check(MsiDatabaseOpenViewW(db, w!("SELECT `Target` FROM `CustomAction` WHERE `Action` = 'InstallSpatialIOP'"), &mut view));
    check(MsiViewExecute(view, 0));
    check(MsiViewFetch(view, &mut record));
    let (mut target, mut len) = ([0u16; 128], 128);
    check(MsiRecordGetStringW(record, 1, target.as_mut_ptr(), &mut len));
    let want = w!("WIDll_InstallSpatialIOP");
    let mut i = 0;
    loop {
        if target[i] != *want.add(i) {
            finish(87);
        }
        if target[i] == 0 {
            break;
        }
        i += 1;
    }
    MsiCloseHandle(record);
    MsiCloseHandle(view);
    run(db, w!("UPDATE `InstallExecuteSequence` SET `Condition` = '0' WHERE `Action` = 'InstallSpatialIOP'"));
    if patch_only {
        // The vendor's installer passes ADDLOCAL with only the optional features. Windows then adds
        // their required parents; Wine does not, and "succeeds" without sldworks.exe. Type 51 sets a
        // property; 860 is after costing starts and before CostFinalize picks the features.
        run(db, w!("DELETE FROM `CustomAction` WHERE `Action` = 'SwlauncherAddLocal'"));
        run(db, w!("DELETE FROM `InstallExecuteSequence` WHERE `Action` = 'SwlauncherAddLocal'"));
        run(db, w!("INSERT INTO `CustomAction` (`Action`, `Type`, `Source`, `Target`) VALUES ('SwlauncherAddLocal', 51, 'ADDLOCAL', 'ALL')"));
        run(db, w!("INSERT INTO `InstallExecuteSequence` (`Action`, `Condition`, `Sequence`) VALUES ('SwlauncherAddLocal', 'NOT Installed', 860)"));
    }
    check(MsiDatabaseCommit(db));
    MsiCloseHandle(db);
    if patch_only {
        finish(0);
    }

    MsiSetInternalUI(2, null_mut()); // INSTALLUILEVEL_NONE
    check(MsiEnableLogW(0x3fff, w!("C:\\swlauncher-cad-msi.log"), 0));
    // ADDLOCAL=ALL matters: the vendor manager's feature list "succeeds" without installing sldworks.exe.
    finish(MsiInstallProductW(package, w!("SWXIM=1 SLDIM=1 ARPSYSTEMCOMPONENT=1 REBOOT=ReallySuppress INSTALLDIR=\"C:\\Program Files\\Dassault Systemes\\SOLIDWORKS Apps 2026\\SOLIDWORKS\" ADDLOCAL=ALL TOOLBOXFOLDER=\"C:\\users\\Public\\Documents\\SOLIDWORKS\\SOLIDWORKS Data\" OFFICEOPTION=3")))
}
