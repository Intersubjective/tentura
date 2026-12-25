//! The C ABI as a foreign caller sees it, and a runtime without a model.
//!
//! The declarations are written out rather than imported: they are the
//! contract. The Dart probe (`ffi_queue_probe.dart`) repeats the same layout.
//! `statement_encoder::ffi::open_with` is the only Rust-level entry point: it
//! does what `statement_encoder_open` does, except that the worker thread
//! calls `start` to create its runtime instead of loading a bundle.
#![allow(dead_code)]

use statement_encoder::{Mode, ffi::Runtime};
use std::{
    cell::RefCell,
    collections::HashSet,
    error::Error,
    ptr,
    sync::{Arc, Condvar, Mutex, MutexGuard},
    thread::{self, ThreadId},
    time::{Duration, Instant},
};

pub const OK: i32 = 0;
pub const NOT_READY: i32 = 1;
pub const ABI_MISMATCH: i32 = 2;
pub const QUEUE_FULL: i32 = 3;
pub const CANCELLED: i32 = 4;
pub const UNKNOWN_REQUEST: i32 = 5;
pub const INVALID_ARGUMENT: i32 = 6;
pub const LOAD_ERROR: i32 = 7;
pub const INTERNAL_ERROR: i32 = 8;
pub const CLOSED: i32 = 9;

/// Interactive request: a search query.
pub const QUERY: u32 = 1;
/// Indexing request: a passage.
pub const PASSAGE: u32 = 2;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Config {
    /// Requests that may wait; the running one is not counted.
    pub queue_capacity: u32,
    /// Waiting slots that indexing requests may not take.
    pub interactive_reserve: u32,
    pub max_text_bytes: u32,
    /// Texts in one request.
    pub max_batch: u32,
}

/// UTF-8 bytes owned by the caller and only read during enqueue.
#[repr(C)]
pub struct Text {
    pub data: *const u8,
    pub length: usize,
}

/// `rows * dimension` floats, one row per text, owned by the library until
/// the caller passes the pointer to `statement_encoder_release`.
#[repr(C)]
pub struct Vectors {
    pub values: *const f32,
    pub rows: usize,
    pub dimension: usize,
}

// Handles and request IDs are never 0, so a failed call leaves 0 behind.
unsafe extern "C" {
    pub fn statement_encoder_abi_version() -> u32;
    pub fn statement_encoder_open(
        abi_version: u32,
        directory: *const u8,
        directory_length: usize,
        config: *const Config,
        handle: *mut u64,
    ) -> i32;
    pub fn statement_encoder_enqueue(
        handle: u64,
        kind: u32,
        texts: *const Text,
        count: usize,
        request: *mut u64,
    ) -> i32;
    pub fn statement_encoder_collect(handle: u64, request: u64, result: *mut *mut Vectors) -> i32;
    pub fn statement_encoder_cancel(handle: u64, request: u64) -> i32;
    pub fn statement_encoder_release(result: *mut Vectors);
    /// Result buffers the library still holds memory for, in this process.
    pub fn statement_encoder_live_results() -> usize;
    pub fn statement_encoder_shutdown(handle: u64) -> i32;
}

pub const PANIC_TEXT: &str = "panic now";

/// What the test runtime was asked to do, and the switch that blocks it.
#[derive(Default)]
pub struct Probe {
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Default)]
struct State {
    held: bool,
    exit_delay: Duration,
    received: Vec<String>,
    finished: Vec<String>,
    sessions: usize,
    workers: HashSet<ThreadId>,
    exited: usize,
}

impl Probe {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap()
    }

    /// Block every encode call, from its start, until `release`.
    pub fn hold(&self) {
        self.state().held = true;
    }

    pub fn release(&self) {
        self.state().held = false;
        self.changed.notify_all();
    }

    /// Make the worker thread slow to exit, to expose a missing join.
    pub fn delay_exit(&self, delay: Duration) {
        self.state().exit_delay = delay;
    }

    pub fn await_received(&self, text: &str) {
        let (_state, wait) = self
            .changed
            .wait_timeout_while(self.state(), Duration::from_secs(10), |state| {
                !state.received.iter().any(|seen| seen == text)
            })
            .unwrap();
        assert!(!wait.timed_out(), "the runtime never received a request");
    }

    /// Texts in the order the runtime started on them.
    pub fn received(&self) -> Vec<String> {
        self.state().received.clone()
    }

    pub fn finished(&self) -> Vec<String> {
        self.state().finished.clone()
    }

    pub fn sessions(&self) -> usize {
        self.state().sessions
    }

    pub fn workers(&self) -> HashSet<ThreadId> {
        self.state().workers.clone()
    }

    /// Worker threads that ran to their very end.
    pub fn exited(&self) -> usize {
        self.state().exited
    }
}

// Dropped by the thread itself as it ends, so after everything else on it.
struct ExitGuard(Arc<Probe>);

impl Drop for ExitGuard {
    fn drop(&mut self) {
        let delay = self.0.state().exit_delay;
        thread::sleep(delay);
        self.0.state().exited += 1;
    }
}

thread_local! {
    static EXIT: RefCell<Option<ExitGuard>> = const { RefCell::new(None) };
}

pub struct TestRuntime(Arc<Probe>);

impl TestRuntime {
    pub fn start(probe: Arc<Probe>) -> Self {
        EXIT.set(Some(ExitGuard(probe.clone())));
        {
            let mut state = probe.state();
            state.sessions += 1;
            state.workers.insert(thread::current().id());
        }
        Self(probe)
    }
}

impl Runtime for TestRuntime {
    fn encode(
        &mut self,
        mode: Mode,
        texts: &[&str],
    ) -> Result<Vec<Vec<f32>>, Box<dyn Error + Send + Sync>> {
        let mut state = self.0.state();
        state.workers.insert(thread::current().id());
        state.received.extend(texts.iter().map(|t| t.to_string()));
        self.0.changed.notify_all();
        let state = self.0.changed.wait_while(state, |s| s.held).unwrap();
        drop(state);
        // Like a failed string slice, the message quotes the text.
        assert!(!texts.contains(&PANIC_TEXT), "cannot encode {texts:?}");
        let kind = match mode {
            Mode::Query => QUERY,
            Mode::Passage => PASSAGE,
        };
        let vectors = texts.iter().map(|text| vector(kind, text)).collect();
        let mut state = self.0.state();
        state.finished.extend(texts.iter().map(|t| t.to_string()));
        Ok(vectors)
    }
}

pub const DIMENSION: usize = 8;

/// The test runtime's embedding: distinct for each kind and text.
pub fn vector(kind: u32, text: &str) -> Vec<f32> {
    let mut hash = 0xcbf2_9ce4_8422_2325_u64 ^ u64::from(kind);
    for byte in text.bytes() {
        hash = (hash ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3);
    }
    let bytes = hash.to_le_bytes();
    bytes.iter().map(|&byte| f32::from(byte)).collect()
}

pub fn enqueue_texts(handle: u64, kind: u32, texts: &[&[u8]]) -> (i32, u64) {
    let texts: Vec<_> = texts
        .iter()
        .map(|text| Text {
            data: text.as_ptr(),
            length: text.len(),
        })
        .collect();
    let mut request = 0;
    // SAFETY: the texts and the output slot outlive the call.
    let status = unsafe {
        statement_encoder_enqueue(handle, kind, texts.as_ptr(), texts.len(), &mut request)
    };
    assert_eq!(status == OK, request != 0, "status {status}, ID {request}");
    (status, request)
}

pub fn enqueue(handle: u64, kind: u32, text: &str) -> (i32, u64) {
    enqueue_texts(handle, kind, &[text.as_bytes()])
}

/// Enqueue a request that must be accepted.
pub fn accept(handle: u64, kind: u32, text: &str) -> u64 {
    let (status, request) = enqueue(handle, kind, text);
    assert_eq!(status, OK);
    request
}

/// A collected result, still owned by the library.
pub struct Collected(*mut Vectors);

impl Collected {
    pub fn rows(&self) -> Vec<Vec<f32>> {
        // SAFETY: the library keeps the buffer until `release`.
        unsafe {
            let result = &*self.0;
            std::slice::from_raw_parts(result.values, result.rows * result.dimension)
                .chunks_exact(result.dimension)
                .map(<[f32]>::to_vec)
                .collect()
        }
    }

    pub fn release(self) {
        // SAFETY: consuming `self` makes this the only release.
        unsafe { statement_encoder_release(self.0) };
    }
}

pub fn collect(handle: u64, request: u64) -> Result<Collected, i32> {
    let mut result = ptr::null_mut();
    // SAFETY: the output slot outlives the call.
    let status = unsafe { statement_encoder_collect(handle, request, &mut result) };
    assert_eq!(status == OK, !result.is_null(), "status {status}");
    if status == OK {
        Ok(Collected(result))
    } else {
        Err(status)
    }
}

pub fn collect_status(handle: u64, request: u64) -> i32 {
    match collect(handle, request) {
        Ok(result) => {
            result.release();
            OK
        }
        Err(status) => status,
    }
}

/// Poll until the request is finished, one way or the other. Encoding with
/// the real model in a debug build can take a while.
pub fn finish(handle: u64, request: u64) -> Result<Collected, i32> {
    let deadline = Instant::now() + Duration::from_secs(30);
    loop {
        match collect(handle, request) {
            Err(NOT_READY) => {
                assert!(Instant::now() < deadline, "request never finished");
                thread::sleep(Duration::from_micros(200));
            }
            finished => return finished,
        }
    }
}

/// Finish a request and release its result.
pub fn finish_rows(handle: u64, request: u64) -> Result<Vec<Vec<f32>>, i32> {
    finish(handle, request).map(|result| {
        let rows = result.rows();
        result.release();
        rows
    })
}

pub fn cancel(handle: u64, request: u64) -> i32 {
    // SAFETY: plain integers.
    unsafe { statement_encoder_cancel(handle, request) }
}

pub fn shutdown(handle: u64) -> i32 {
    // SAFETY: plain integer.
    unsafe { statement_encoder_shutdown(handle) }
}

pub fn live_results() -> usize {
    // SAFETY: no arguments.
    unsafe { statement_encoder_live_results() }
}

pub fn abi_version() -> u32 {
    // SAFETY: no arguments.
    unsafe { statement_encoder_abi_version() }
}
