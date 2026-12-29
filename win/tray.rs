//! launcher-tray.exe TRAY.exe: start the vendor's tray program and keep the launcher's empty
//! "3DEXPERIENCELauncher Backbone" window hidden. On Windows nobody sees that window. Here the
//! launcher service has to run on the visible desktop so that CAD can, and the window comes with it.
#![no_std]
#![no_main]
#![windows_subsystem = "windows"]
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
    fn Sleep(ms: u32);
    fn CreateProcessW(app: *const u16, line: *mut u16, pa: *const c_void, ta: *const c_void, inherit: i32, flags: u32,
        env: *const c_void, dir: *const u16, startup: *const [u64; 13], info: *mut [u64; 3]) -> i32;
}
#[link(name = "USER32.dll", kind = "raw-dylib", modifiers = "+verbatim")]
extern "system" {
    fn FindWindowW(class: *const u16, title: *const u16) -> *mut c_void;
    fn IsWindowVisible(window: *mut c_void) -> i32;
    fn ShowWindowAsync(window: *mut c_void, show: i32) -> i32;
}

const TITLE: &[u8] = b"3DEXPERIENCELauncher Backbone\0";

#[no_mangle]
pub unsafe extern "system" fn entry() -> ! {
    // What follows argv[0] is the tray's own command line, already quoted.
    let mut p = GetCommandLineW();
    let mut quoted = false;
    while *p != 0 && (quoted || *p != b' ' as u16) {
        quoted ^= *p == b'"' as u16;
        p = p.add(1);
    }
    while *p == b' ' as u16 {
        p = p.add(1);
    }
    let mut startup = [0u64; 13]; // STARTUPINFOW: 104 bytes, starting with its size
    startup[0] = 104;
    let mut info = [0u64; 3];
    if *p != 0 && CreateProcessW(null(), p, null(), null(), 0, 0, null(), null(), &startup, &mut info) == 0 {
        ExitProcess(1);
    }
    let mut title = [0u16; TITLE.len()];
    for (to, from) in title.iter_mut().zip(TITLE) {
        *to = *from as u16;
    }
    loop {
        let window = FindWindowW(null(), title.as_ptr());
        if window != null_mut() && IsWindowVisible(window) != 0 {
            ShowWindowAsync(window, 0); // SW_HIDE
        }
        Sleep(200);
    }
}
