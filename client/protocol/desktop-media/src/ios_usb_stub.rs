//! iPadOS: apps cannot open USB devices, and the vendored libusb has no backend for iOS. These are
//! the three symbols its core expects from a backend. An all-zero `usbi_backend` has no
//! `get_device_list`, which libusb takes as a hotplug-only backend with nothing attached, so every
//! USB feature finds no devices.

/// Larger than libusb's `struct usbi_os_backend` (a name, capabilities and about 45 function
/// pointers), all zero; pointer-aligned.
#[unsafe(no_mangle)]
#[allow(non_upper_case_globals, reason = "libusb's C symbol name")]
pub static usbi_backend: [usize; 96] = [0; 96];

#[unsafe(no_mangle)]
pub extern "C" fn usbi_get_monotonic_time(tp: *mut libc::timespec) {
    // SAFETY: libusb passes a valid timespec.
    unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, tp) };
}

#[unsafe(no_mangle)]
pub extern "C" fn usbi_get_real_time(tp: *mut libc::timespec) {
    // SAFETY: libusb passes a valid timespec.
    unsafe { libc::clock_gettime(libc::CLOCK_REALTIME, tp) };
}
