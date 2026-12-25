//! A shared library with the crate's C ABI plus switches for the model-free
//! runtime, loaded by the Dart tests. Never shipped.
#[path = "ffi.rs"]
mod ffi;

use ffi::{Config, Probe, TestRuntime};
use std::sync::{Arc, LazyLock};

static PROBE: LazyLock<Arc<Probe>> = LazyLock::new(Arc::default);

/// # Safety
/// As for `statement_encoder_open`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fixture_open(
    abi_version: u32,
    config: *const Config,
    handle: *mut u64,
) -> i32 {
    let start = || Ok(TestRuntime::start(PROBE.clone()));
    // SAFETY: forwarded from the caller.
    unsafe { statement_encoder::ffi::open_with(abi_version, config.cast(), handle, start) }
}

#[unsafe(no_mangle)]
pub extern "C" fn fixture_hold() {
    PROBE.hold();
}

#[unsafe(no_mangle)]
pub extern "C" fn fixture_release() {
    PROBE.release();
}

#[unsafe(no_mangle)]
pub extern "C" fn fixture_sessions() -> usize {
    PROBE.sessions()
}

/// Number of texts the runtime has started on.
#[unsafe(no_mangle)]
pub extern "C" fn fixture_received() -> usize {
    PROBE.received().len()
}

/// Write the vector the runtime returns for one text.
///
/// # Safety
/// `text` must hold `length` UTF-8 bytes and `values` room for 8 floats.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fixture_vector(
    kind: u32,
    text: *const u8,
    length: usize,
    values: *mut f32,
) {
    // SAFETY: guaranteed by the caller.
    unsafe {
        let text = std::str::from_utf8(std::slice::from_raw_parts(text, length)).unwrap();
        let vector = ffi::vector(kind, text);
        std::ptr::copy_nonoverlapping(vector.as_ptr(), values, ffi::DIMENSION);
    }
}
