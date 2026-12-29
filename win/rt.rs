// The few C runtime symbols that libcore expects, so the helpers need no CRT.
// String instructions keep the compiler from turning these bodies into calls to themselves.
use core::arch::asm;

#[no_mangle]
pub static _fltused: i32 = 0;

/// Referenced by libcore's unwind tables. Never called: the helpers are built with panic=abort.
#[no_mangle]
pub extern "C" fn __CxxFrameHandler3() -> i32 {
    1 // ExceptionContinueSearch
}

#[no_mangle]
pub unsafe extern "C" fn memcpy(to: *mut u8, from: *const u8, n: usize) -> *mut u8 {
    asm!("rep movsb", inout("rcx") n => _, inout("rdi") to => _, inout("rsi") from => _,
         options(nostack, preserves_flags));
    to
}

#[no_mangle]
pub unsafe extern "C" fn memmove(to: *mut u8, from: *const u8, n: usize) -> *mut u8 {
    if (to as usize).wrapping_sub(from as usize) >= n {
        return memcpy(to, from, n);
    }
    asm!("std", "rep movsb", "cld", inout("rcx") n => _,
         inout("rdi") to.wrapping_add(n).wrapping_sub(1) => _,
         inout("rsi") from.wrapping_add(n).wrapping_sub(1) => _, options(nostack));
    to
}

#[no_mangle]
pub unsafe extern "C" fn memset(to: *mut u8, value: i32, n: usize) -> *mut u8 {
    asm!("rep stosb", inout("rcx") n => _, inout("rdi") to => _, in("al") value as u8,
         options(nostack, preserves_flags));
    to
}

#[no_mangle]
pub unsafe extern "C" fn memcmp(a: *const u8, b: *const u8, n: usize) -> i32 {
    let mut i = 0;
    while i < n {
        let (x, y) = (a.add(i).read_volatile(), b.add(i).read_volatile());
        if x != y {
            return x as i32 - y as i32;
        }
        i += 1;
    }
    0
}
