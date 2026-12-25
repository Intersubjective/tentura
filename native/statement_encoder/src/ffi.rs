//! Versioned C ABI over a bounded request queue.
//!
//! Each handle has one worker thread, which creates, uses and drops the only
//! runtime. Callers never wait for inference: they enqueue, then poll with the
//! request ID. The library never calls back, so a caller may disappear at any
//! time. Handles and request IDs are never 0 and never reused.
//!
//! No error or panic report contains request text.
use crate::{Encoder, Mode, Result};
use std::{
    collections::{HashMap, VecDeque},
    ffi::OsStr,
    io::Write,
    os::unix::ffi::OsStrExt,
    panic::{self, AssertUnwindSafe},
    path::PathBuf,
    slice, str,
    sync::{
        Arc, Condvar, LazyLock, Mutex, MutexGuard, Once,
        atomic::{AtomicU64, AtomicUsize, Ordering},
        mpsc,
    },
    thread::{self, JoinHandle},
};

/// Raise this when a signature, layout or status code below changes.
const ABI_VERSION: u32 = 1;
const WORKER: &str = "statement-encoder";

/// Failures as the caller sees them; 0 is success.
#[repr(i32)]
#[derive(Clone, Copy)]
enum Status {
    NotReady = 1,
    AbiMismatch = 2,
    QueueFull = 3,
    Cancelled = 4,
    UnknownRequest = 5,
    InvalidArgument = 6,
    LoadError = 7,
    InternalError = 8,
    Closed = 9,
}

type Outcome<T = ()> = std::result::Result<T, Status>;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Config {
    /// Requests that may wait; the running one is not counted.
    queue_capacity: u32,
    /// Waiting places that indexing requests may not take.
    interactive_reserve: u32,
    max_text_bytes: u32,
    /// Texts in one request.
    max_batch: u32,
}

/// UTF-8 bytes owned by the caller and only read during enqueue.
#[repr(C)]
pub struct Text {
    data: *const u8,
    length: usize,
}

/// `rows * dimension` floats, one row per text. Callers read the first three
/// fields and hand the pointer back to `statement_encoder_release`.
#[repr(C)]
pub struct Vectors {
    values: *const f32,
    rows: usize,
    dimension: usize,
    _owner: Vec<f32>,
}

// SAFETY: `values` points into the heap buffer of `_owner`, which moves with it.
unsafe impl Send for Vectors {}

static LIVE_RESULTS: AtomicUsize = AtomicUsize::new(0);

impl Vectors {
    /// `None` unless there is one row per text and all have the same length.
    fn new(vectors: &[Vec<f32>], texts: usize) -> Option<Self> {
        let dimension = vectors.first()?.len();
        if vectors.len() != texts || vectors.iter().any(|row| row.len() != dimension) {
            return None;
        }
        let owner = vectors.concat();
        LIVE_RESULTS.fetch_add(1, Ordering::Relaxed);
        Some(Self {
            values: owner.as_ptr(),
            rows: texts,
            dimension,
            _owner: owner,
        })
    }
}

impl Drop for Vectors {
    fn drop(&mut self) {
        LIVE_RESULTS.fetch_sub(1, Ordering::Relaxed);
    }
}

/// What the worker thread runs. It never leaves that thread.
pub trait Runtime {
    fn encode(&mut self, mode: Mode, texts: &[&str]) -> Result<Vec<Vec<f32>>>;
}

impl Runtime for Encoder {
    fn encode(&mut self, mode: Mode, texts: &[&str]) -> Result<Vec<Vec<f32>>> {
        Encoder::encode(self, mode, texts)
    }
}

struct Job {
    request: u64,
    mode: Mode,
    texts: Vec<String>,
}

enum Progress {
    Queued,
    Running,
    Cancelled,
    Failed,
    Done(Box<Vectors>),
}

#[derive(Default)]
struct State {
    interactive: VecDeque<Job>,
    indexing: VecDeque<Job>,
    /// Every accepted request until it is collected.
    requests: HashMap<u64, Progress>,
    closed: bool,
}

struct Queue {
    config: Config,
    state: Mutex<State>,
    changed: Condvar,
}

impl Queue {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap()
    }

    /// The state for a caller, who may hold the queue while it is shut down.
    fn open_state(&self) -> Outcome<MutexGuard<'_, State>> {
        let state = self.state();
        if state.closed {
            return Err(Status::Closed);
        }
        Ok(state)
    }

    fn enqueue(&self, mode: Mode, texts: Vec<String>) -> Outcome<u64> {
        let mut state = self.open_state()?;
        let capacity = self.config.queue_capacity as usize;
        let shared = capacity - self.config.interactive_reserve as usize;
        let full = state.interactive.len() + state.indexing.len() >= capacity;
        let (jobs, full) = match mode {
            Mode::Query => (&mut state.interactive, full),
            Mode::Passage => {
                let full = full || state.indexing.len() >= shared;
                (&mut state.indexing, full)
            }
        };
        if full {
            return Err(Status::QueueFull);
        }
        let request = next_id();
        jobs.push_back(Job {
            request,
            mode,
            texts,
        });
        state.requests.insert(request, Progress::Queued);
        self.changed.notify_one();
        Ok(request)
    }

    fn collect(&self, request: u64) -> Outcome<Box<Vectors>> {
        let mut state = self.open_state()?;
        match state.requests.remove(&request) {
            None => Err(Status::UnknownRequest),
            Some(Progress::Done(vectors)) => Ok(vectors),
            Some(Progress::Cancelled) => Err(Status::Cancelled),
            Some(Progress::Failed) => Err(Status::InternalError),
            Some(unfinished @ (Progress::Queued | Progress::Running)) => {
                state.requests.insert(request, unfinished);
                Err(Status::NotReady)
            }
        }
    }

    fn cancel(&self, request: u64) -> Outcome {
        let mut state = self.open_state()?;
        let progress = state
            .requests
            .get_mut(&request)
            .ok_or(Status::UnknownRequest)?;
        *progress = Progress::Cancelled;
        state.interactive.retain(|job| job.request != request);
        state.indexing.retain(|job| job.request != request);
        Ok(())
    }

    /// Wait for work, interactive first; `None` once the queue is closed.
    fn next(&self) -> Option<Job> {
        let mut state = self
            .changed
            .wait_while(self.state(), |state| {
                !state.closed && state.interactive.is_empty() && state.indexing.is_empty()
            })
            .unwrap();
        if state.closed {
            return None;
        }
        let job = state
            .interactive
            .pop_front()
            .or_else(|| state.indexing.pop_front())?;
        state.requests.insert(job.request, Progress::Running);
        Some(job)
    }

    fn run(&self, runtime: &mut impl Runtime) {
        while let Some(job) = self.next() {
            let texts: Vec<_> = job.texts.iter().map(String::as_str).collect();
            let encoded =
                panic::catch_unwind(AssertUnwindSafe(|| runtime.encode(job.mode, &texts)));
            let finished = match encoded {
                Ok(Ok(vectors)) => Vectors::new(&vectors, texts.len()),
                Ok(Err(_)) | Err(_) => None,
            };
            // A request cancelled meanwhile is no longer `Running`.
            if let Some(progress @ Progress::Running) = self.state().requests.get_mut(&job.request)
            {
                *progress =
                    finished.map_or(Progress::Failed, |vectors| Progress::Done(vectors.into()));
            }
        }
    }

    fn close(&self) {
        let mut state = self.state();
        *state = State {
            closed: true,
            ..State::default()
        };
        self.changed.notify_one();
    }
}

struct Worker {
    queue: Arc<Queue>,
    thread: JoinHandle<()>,
}

/// Open handles. One that is not here has been shut down.
static WORKERS: LazyLock<Mutex<HashMap<u64, Worker>>> = LazyLock::new(Mutex::default);

fn next_id() -> u64 {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    NEXT.fetch_add(1, Ordering::Relaxed)
}

fn queue(handle: u64) -> Outcome<Arc<Queue>> {
    let workers = WORKERS.lock().unwrap();
    let worker = workers.get(&handle).ok_or(Status::Closed)?;
    Ok(worker.queue.clone())
}

/// Panic messages can quote the text being processed, so report only where a
/// worker panicked. Other threads keep the hook that was installed before.
fn redact_worker_panics() {
    static INSTALLED: Once = Once::new();
    INSTALLED.call_once(|| {
        let previous = panic::take_hook();
        panic::set_hook(Box::new(move |info| {
            if thread::current().name() != Some(WORKER) {
                previous(info);
            } else if let Some(location) = info.location() {
                // Nothing is left to do if stderr is closed.
                let _ = writeln!(std::io::stderr(), "{WORKER} panicked at {location}");
            }
        }));
    });
}

fn start_worker<R: Runtime>(
    config: Config,
    start: impl FnOnce() -> Result<R> + Send + 'static,
) -> Outcome<u64> {
    if config.queue_capacity == 0
        || config.interactive_reserve > config.queue_capacity
        || config.max_batch == 0
    {
        return Err(Status::InvalidArgument);
    }
    redact_worker_panics();
    let queue = Arc::new(Queue {
        config,
        state: Mutex::default(),
        changed: Condvar::new(),
    });
    let (report, started) = mpsc::channel();
    let thread = thread::Builder::new()
        .name(WORKER.into())
        .spawn({
            let queue = queue.clone();
            move || match start() {
                Ok(mut runtime) => {
                    // The opener is waiting for this report.
                    let _ = report.send(Ok(()));
                    queue.run(&mut runtime);
                }
                Err(_) => {
                    let _ = report.send(Err(Status::LoadError));
                }
            }
        })
        .map_err(|_| Status::InternalError)?;
    // A panic in `start` drops the sender without a report.
    let outcome = started.recv().unwrap_or(Err(Status::InternalError));
    if let Err(status) = outcome {
        // The thread is ending, and its failure is already known.
        let _ = thread.join();
        return Err(status);
    }
    let handle = next_id();
    let worker = Worker { queue, thread };
    WORKERS.lock().unwrap().insert(handle, worker);
    Ok(handle)
}

/// Unwinding must not cross the C boundary.
fn contained(call: impl FnOnce() -> Outcome) -> i32 {
    match panic::catch_unwind(AssertUnwindSafe(call)) {
        Ok(Ok(())) => 0,
        Ok(Err(status)) => status as i32,
        Err(_) => Status::InternalError as i32,
    }
}

/// Read a caller's array, where null is allowed only for an empty one.
///
/// # Safety
/// A non-null `data` must be valid for reading `length` items during `'a`.
unsafe fn items<'a, T>(data: *const T, length: usize) -> Outcome<&'a [T]> {
    match (data.is_null(), length) {
        (_, 0) => Ok(&[]),
        (true, _) => Err(Status::InvalidArgument),
        // SAFETY: guaranteed by the caller.
        (false, _) => Ok(unsafe { slice::from_raw_parts(data, length) }),
    }
}

/// `prepare` reads the remaining arguments once the version is known to match.
///
/// # Safety
/// As for `statement_encoder_open`.
unsafe fn open<R: Runtime, S: FnOnce() -> Result<R> + Send + 'static>(
    abi_version: u32,
    config: *const Config,
    handle: *mut u64,
    prepare: impl FnOnce() -> Outcome<S>,
) -> i32 {
    contained(|| {
        if abi_version != ABI_VERSION {
            return Err(Status::AbiMismatch);
        }
        if config.is_null() || handle.is_null() {
            return Err(Status::InvalidArgument);
        }
        // SAFETY: both are non-null and valid by contract.
        unsafe { *handle = start_worker(*config, prepare()?)? };
        Ok(())
    })
}

/// Open a handle whose worker thread creates its runtime with `start`.
///
/// # Safety
/// As for `statement_encoder_open`.
pub unsafe fn open_with<R: Runtime>(
    abi_version: u32,
    config: *const Config,
    handle: *mut u64,
    start: impl FnOnce() -> Result<R> + Send + 'static,
) -> i32 {
    // SAFETY: forwarded from the caller.
    unsafe { open(abi_version, config, handle, || Ok(start)) }
}

#[unsafe(no_mangle)]
pub extern "C" fn statement_encoder_abi_version() -> u32 {
    ABI_VERSION
}

/// Load the model bundle in `directory` and wait until it is ready.
///
/// # Safety
/// Non-null pointers must be valid for the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn statement_encoder_open(
    abi_version: u32,
    directory: *const u8,
    directory_length: usize,
    config: *const Config,
    handle: *mut u64,
) -> i32 {
    let prepare = || {
        // SAFETY: guaranteed by the caller.
        let directory = unsafe { items(directory, directory_length)? };
        let directory = PathBuf::from(OsStr::from_bytes(directory));
        Ok(move || Encoder::load(&directory))
    };
    // SAFETY: guaranteed by the caller.
    unsafe { open(abi_version, config, handle, prepare) }
}

/// Queue a copy of `texts` as one request of `kind` 1 (interactive query) or
/// 2 (indexing passage).
///
/// # Safety
/// Non-null pointers must be valid for the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn statement_encoder_enqueue(
    handle: u64,
    kind: u32,
    texts: *const Text,
    count: usize,
    request: *mut u64,
) -> i32 {
    contained(|| {
        let queue = queue(handle)?;
        let mode = match kind {
            1 => Mode::Query,
            2 => Mode::Passage,
            _ => return Err(Status::InvalidArgument),
        };
        if request.is_null() || count == 0 || count > queue.config.max_batch as usize {
            return Err(Status::InvalidArgument);
        }
        // SAFETY: guaranteed by the caller.
        let texts = unsafe { items(texts, count)? }
            .iter()
            .map(|text| {
                if text.length > queue.config.max_text_bytes as usize {
                    return Err(Status::InvalidArgument);
                }
                // SAFETY: guaranteed by the caller.
                let bytes = unsafe { items(text.data, text.length)? };
                let text = str::from_utf8(bytes).map_err(|_| Status::InvalidArgument)?;
                Ok(text.to_owned())
            })
            .collect::<Outcome<_>>()?;
        // SAFETY: non-null and valid by contract.
        unsafe { *request = queue.enqueue(mode, texts)? };
        Ok(())
    })
}

/// Take the outcome of a finished request, once. The caller owns the result
/// until it passes it to `statement_encoder_release`.
///
/// # Safety
/// A non-null `result` must be valid for the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn statement_encoder_collect(
    handle: u64,
    request: u64,
    result: *mut *mut Vectors,
) -> i32 {
    contained(|| {
        if result.is_null() {
            return Err(Status::InvalidArgument);
        }
        let vectors = queue(handle)?.collect(request)?;
        // SAFETY: non-null and valid by contract.
        unsafe { *result = Box::into_raw(vectors) };
        Ok(())
    })
}

/// Drop a request's work or result. Its ID still has to be collected.
#[unsafe(no_mangle)]
pub extern "C" fn statement_encoder_cancel(handle: u64, request: u64) -> i32 {
    contained(|| queue(handle)?.cancel(request))
}

/// # Safety
/// `result` must be null or an unreleased result of `statement_encoder_collect`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn statement_encoder_release(result: *mut Vectors) {
    if !result.is_null() {
        // SAFETY: `collect` made it with `Box::into_raw`.
        drop(unsafe { Box::from_raw(result) });
    }
}

/// Result buffers in this process that still hold memory, collected or not.
#[unsafe(no_mangle)]
pub extern "C" fn statement_encoder_live_results() -> usize {
    LIVE_RESULTS.load(Ordering::Relaxed)
}

/// Finish the running request, drop all others and join the worker thread.
#[unsafe(no_mangle)]
pub extern "C" fn statement_encoder_shutdown(handle: u64) -> i32 {
    contained(|| {
        let worker = WORKERS.lock().unwrap().remove(&handle);
        let worker = worker.ok_or(Status::Closed)?;
        worker.queue.close();
        worker.thread.join().map_err(|_| Status::InternalError)
    })
}
