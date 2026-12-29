//! swcompat.dll: a KERNEL32 stand-in for the platform's CATSysTS.dll.
//!
//! CATSysTS asks ntdll for RtlIsNameInExpression, which Wine lacks, and the installer's dictionary
//! compiler then fails. Every export here forwards to the real KERNEL32 (build.rs adds the
//! forwarders) except GetProcAddress, which supplies that one function when ntdll has none.
#![no_std]
#![allow(non_snake_case)]

use core::ffi::{c_char, c_void};

mod rt {
    include!("rt.rs");
}
mod matcher {
    include!("matcher.rs");
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { ExitProcess(0xC000_0409) }
}

#[repr(C)]
pub struct UnicodeString {
    length: u16,
    maximum: u16,
    buffer: *const u16,
}

#[link(name = "kernel32", kind = "raw-dylib")]
extern "system" {
    fn ExitProcess(code: u32) -> !;
    fn GetProcessHeap() -> *mut c_void;
    fn HeapAlloc(heap: *mut c_void, flags: u32, size: usize) -> *mut c_void;
    fn HeapFree(heap: *mut c_void, flags: u32, block: *mut c_void) -> i32;
    fn GetProcAddress(module: *mut c_void, name: *const c_char) -> *mut c_void;
    fn GetModuleHandleW(name: *const u16) -> *mut c_void;
}
#[link(name = "ntdll", kind = "raw-dylib")]
extern "system" {
    fn RtlUpcaseUnicodeChar(c: u16) -> u16;
    fn RtlRaiseStatus(status: i32);
}

unsafe fn text<'a>(s: *const UnicodeString) -> Option<&'a [u16]> {
    let s = s.as_ref()?;
    if s.length & 1 != 0 || s.length > s.maximum {
        return None;
    }
    if s.length == 0 {
        return Some(&[]);
    }
    if s.buffer.is_null() {
        return None;
    }
    Some(core::slice::from_raw_parts(s.buffer, s.length as usize / 2))
}

unsafe extern "system" fn is_name_in_expression(
    expr: *const UnicodeString,
    name: *const UnicodeString,
    ignore_case: u8,
    table: *const u16,
) -> u8 {
    let (Some(expr), Some(name)) = (text(expr), text(name)) else { return 0 };
    let size = 2 * (expr.len() + 1);
    let heap = GetProcessHeap();
    let rows = HeapAlloc(heap, 8, size) as *mut u8; // HEAP_ZERO_MEMORY
    if rows.is_null() {
        RtlRaiseStatus(0xC000_0017u32 as i32); // STATUS_NO_MEMORY
        return 0;
    }
    let upcase = |c: u16| {
        if ignore_case == 0 {
            c
        } else if table.is_null() {
            RtlUpcaseUnicodeChar(c)
        } else {
            *table.add(c as usize)
        }
    };
    let hit = matcher::matches(expr, name, upcase, core::slice::from_raw_parts_mut(rows, size));
    HeapFree(heap, 0, rows as *mut c_void);
    hit as u8
}

unsafe fn is(name: *const c_char, want: &[u8]) -> bool {
    let name = name as *const u8;
    want.iter().enumerate().all(|(i, &b)| *name.add(i) == b)
}

const NTDLL: [u16; 10] = {
    let (src, mut out, mut i) = (b"ntdll.dll\0", [0u16; 10], 0);
    while i < 10 {
        out[i] = src[i] as u16;
        i += 1;
    }
    out
};

#[no_mangle]
pub unsafe extern "system" fn CompatGetProcAddress(module: *mut c_void, name: *const c_char) -> *mut c_void {
    let real = GetProcAddress(module, name);
    // Values up to 0xffff are ordinals, not pointers.
    if real.is_null()
        && name as usize > 0xffff
        && is(name, b"RtlIsNameInExpression\0")
        && module == GetModuleHandleW(NTDLL.as_ptr())
    {
        return is_name_in_expression as *mut c_void;
    }
    real
}
