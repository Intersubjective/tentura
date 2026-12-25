//! The native queue through its C ABI, with a model-free runtime.
//!
//! Thread counts, live buffers and stderr belong to the whole process, so
//! every test runs its body in a process of its own, with a time limit: a
//! call that wrongly blocks fails the test instead of hanging it.
#[path = "support/ffi.rs"]
mod ffi;

use ffi::*;
use std::{
    collections::HashSet,
    env,
    fs::{self, File},
    os::unix::ffi::OsStrExt,
    path::Path,
    process::Command,
    ptr,
    sync::{Arc, mpsc},
    thread,
    time::{Duration, Instant},
};

/// Set for a process that runs one test body directly.
const CHILD: &str = "STATEMENT_ENCODER_TEST_CHILD";
const LIMIT: Duration = Duration::from_secs(90);

/// Run `body` in a fresh process and return what that process printed.
fn isolated(name: &str, body: impl FnOnce()) -> String {
    if env::var_os(CHILD).is_some() {
        body();
        return String::new();
    }
    let temp = tempfile::tempdir().unwrap();
    let path = temp.path().join("output");
    let output = File::create(&path).unwrap();
    let mut child = Command::new(env::current_exe().unwrap())
        .args(["--exact", name, "--test-threads=1", "--nocapture"])
        .env(CHILD, "1")
        .stdout(output.try_clone().unwrap())
        .stderr(output)
        .spawn()
        .unwrap();
    let deadline = Instant::now() + LIMIT;
    let status = loop {
        if let Some(status) = child.try_wait().unwrap() {
            break Some(status);
        }
        if Instant::now() >= deadline {
            child.kill().unwrap();
            child.wait().unwrap();
            break None;
        }
        thread::sleep(Duration::from_millis(5));
    };
    let output = String::from_utf8_lossy(&fs::read(path).unwrap()).into_owned();
    let status = status.unwrap_or_else(|| panic!("{name} exceeded {LIMIT:?}\n{output}"));
    assert!(status.success(), "{name}: {status}\n{output}");
    assert!(output.contains("1 passed"), "{name} did not run\n{output}");
    output
}

const CONFIG: Config = Config {
    queue_capacity: 4,
    interactive_reserve: 0,
    max_text_bytes: 64,
    max_batch: 2,
};

fn try_open(version: u32, config: Config, probe: &Arc<Probe>) -> (i32, u64) {
    let probe = probe.clone();
    let mut handle = 0;
    // SAFETY: both pointers outlive the call.
    let status = unsafe {
        statement_encoder::ffi::open_with(
            version,
            (&raw const config).cast(),
            &mut handle,
            move || Ok(TestRuntime::start(probe)),
        )
    };
    (status, handle)
}

fn open(config: Config, probe: &Arc<Probe>) -> u64 {
    let (status, handle) = try_open(abi_version(), config, probe);
    assert_eq!(status, OK);
    assert_ne!(handle, 0);
    handle
}

fn open_bundle(version: u32, directory: &Path) -> (i32, u64) {
    let path = directory.as_os_str().as_bytes();
    let mut handle = 0;
    // SAFETY: all pointers outlive the call.
    let status =
        unsafe { statement_encoder_open(version, path.as_ptr(), path.len(), &CONFIG, &mut handle) };
    (status, handle)
}

/// Occupy the runtime, so that everything enqueued afterwards has to wait.
fn block(handle: u64, probe: &Probe, text: &str) -> u64 {
    probe.hold();
    let request = accept(handle, QUERY, text);
    probe.await_received(text);
    request
}

fn assert_vector(handle: u64, request: u64, kind: u32, text: &str) {
    assert_eq!(finish_rows(handle, request), Ok(vec![vector(kind, text)]));
}

fn threads() -> usize {
    fs::read_dir("/proc/self/task").unwrap().count()
}

/// The kernel may list a joined thread for a moment longer.
fn assert_threads_return_to(baseline: usize) {
    let deadline = Instant::now() + Duration::from_secs(5);
    while threads() != baseline && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(1));
    }
    assert_eq!(threads(), baseline, "threads in this process");
}

#[test]
fn open_accepts_only_the_exported_abi_version_and_starts_nothing_on_a_mismatch() {
    isolated(
        "open_accepts_only_the_exported_abi_version_and_starts_nothing_on_a_mismatch",
        || {
            let version = abi_version();
            assert!(version > 0);
            let probe = Arc::default();
            let baseline = threads();
            let absent = tempfile::tempdir().unwrap().path().join("absent");
            for other in [version - 1, version + 1] {
                assert_eq!(try_open(other, CONFIG, &probe), (ABI_MISMATCH, 0));
                // The version decides before the bundle is looked at.
                assert_eq!(open_bundle(other, &absent), (ABI_MISMATCH, 0));
                assert_eq!(threads(), baseline);
            }
            assert_eq!(probe.sessions(), 0);

            let handle = open(CONFIG, &probe);
            let request = accept(handle, QUERY, "usable");
            assert_vector(handle, request, QUERY, "usable");
            assert_eq!(probe.sessions(), 1);
            assert_eq!(shutdown(handle), OK);
        },
    );
}

#[test]
fn a_full_queue_refuses_requests_until_the_runtime_drains_it() {
    isolated(
        "a_full_queue_refuses_requests_until_the_runtime_drains_it",
        || {
            let probe = Arc::default();
            let handle = open(CONFIG, &probe);
            // The running request takes none of the four places.
            let running = block(handle, &probe, "running");
            let texts = ["one", "two", "three", "four"];
            let queued = texts.map(|text| accept(handle, QUERY, text));
            assert_eq!(enqueue(handle, QUERY, "five"), (QUEUE_FULL, 0));
            assert_eq!(probe.received(), ["running"]);

            probe.release();
            assert_vector(handle, running, QUERY, "running");
            for (request, text) in queued.into_iter().zip(texts) {
                assert_vector(handle, request, QUERY, text);
            }
            let later = accept(handle, QUERY, "later");
            assert_vector(handle, later, QUERY, "later");
            assert!(!probe.received().contains(&"five".to_owned()));
            assert_eq!(shutdown(handle), OK);
        },
    );
}

#[test]
fn indexing_leaves_the_interactive_reserve_free_and_runs_after_interactive_work() {
    isolated(
        "indexing_leaves_the_interactive_reserve_free_and_runs_after_interactive_work",
        || {
            let probe = Arc::default();
            let config = Config {
                interactive_reserve: 1,
                ..CONFIG
            };
            let handle = open(config, &probe);
            let running = block(handle, &probe, "running");
            let texts = ["passage 1", "passage 2", "passage 3"];
            let indexing = texts.map(|text| accept(handle, PASSAGE, text));
            assert_eq!(enqueue(handle, PASSAGE, "passage 4"), (QUEUE_FULL, 0));
            let interactive = accept(handle, QUERY, "question");

            probe.release();
            assert_vector(handle, running, QUERY, "running");
            assert_vector(handle, interactive, QUERY, "question");
            for (request, text) in indexing.into_iter().zip(texts) {
                assert_vector(handle, request, PASSAGE, text);
            }
            let order = probe.finished();
            assert_eq!(order[..2], ["running", "question"]);
            assert_eq!(order.len(), 5);
            assert_eq!(shutdown(handle), OK);
        },
    );
}

#[test]
fn enqueue_and_collect_return_while_the_runtime_is_busy() {
    isolated(
        "enqueue_and_collect_return_while_the_runtime_is_busy",
        || {
            let probe = Arc::default();
            let handle = open(CONFIG, &probe);
            let running = block(handle, &probe, "running");
            let queued = accept(handle, QUERY, "queued");
            assert_ne!(running, queued);
            // Nothing releases the runtime yet: a waiting call never returns.
            assert_eq!(collect_status(handle, running), NOT_READY);
            assert_eq!(collect_status(handle, queued), NOT_READY);
            probe.release();
            assert_vector(handle, queued, QUERY, "queued");
            assert_vector(handle, running, QUERY, "running");
            assert_eq!(shutdown(handle), OK);
        },
    );
}

#[test]
fn concurrent_clients_collect_exactly_their_own_vectors_from_one_worker() {
    isolated(
        "concurrent_clients_collect_exactly_their_own_vectors_from_one_worker",
        || {
            const CLIENTS: usize = 8;
            const TEXTS: usize = 50;
            let probe: Arc<Probe> = Arc::default();
            // Fewer places than the 16 requests in flight: clients do retry.
            let config = Config {
                queue_capacity: 12,
                ..CONFIG
            };
            let handle = open(config, &probe);
            let client = |client: usize| {
                let send = |text: &str, kind| loop {
                    match enqueue(handle, kind, text) {
                        (OK, request) => break request,
                        (status, _) => assert_eq!(status, QUEUE_FULL),
                    }
                    thread::sleep(Duration::from_micros(50));
                };
                let mut requests = Vec::new();
                for i in (0..TEXTS).step_by(2) {
                    let query = format!("client {client} text {i}");
                    let passage = format!("client {client} text {}", i + 1);
                    let first = send(&query, QUERY);
                    let second = send(&passage, PASSAGE);
                    // Collect out of order: position must not matter.
                    assert_vector(handle, second, PASSAGE, &passage);
                    assert_vector(handle, first, QUERY, &query);
                    for request in [first, second] {
                        assert_eq!(collect_status(handle, request), UNKNOWN_REQUEST);
                    }
                    requests.extend([first, second]);
                }
                requests
            };
            let requests: Vec<u64> = thread::scope(|scope| {
                let client = &client;
                let clients: Vec<_> = (0..CLIENTS)
                    .map(|id| scope.spawn(move || client(id)))
                    .collect();
                clients
                    .into_iter()
                    .flat_map(|client| client.join().unwrap())
                    .collect()
            });

            let total = CLIENTS * TEXTS;
            assert_eq!(requests.len(), total);
            assert_eq!(requests.iter().collect::<HashSet<_>>().len(), total);
            let received = probe.received();
            assert_eq!(received.len(), total);
            assert_eq!(received.iter().collect::<HashSet<_>>().len(), total);
            assert_eq!(probe.sessions(), 1);
            assert_eq!(probe.workers().len(), 1);
            assert_eq!(live_results(), 0);
            assert_eq!(shutdown(handle), OK);
        },
    );
}

#[test]
fn cancelled_requests_never_yield_a_vector_and_free_their_place() {
    isolated(
        "cancelled_requests_never_yield_a_vector_and_free_their_place",
        || {
            let probe = Arc::default();
            let config = Config {
                queue_capacity: 2,
                ..CONFIG
            };
            let handle = open(config, &probe);
            let running = block(handle, &probe, "running");
            let dropped = accept(handle, QUERY, "dropped");
            let kept = accept(handle, QUERY, "kept");
            assert_eq!(enqueue(handle, QUERY, "refused"), (QUEUE_FULL, 0));

            // Cancelling alone frees the place, before the ID is collected.
            assert_eq!(cancel(handle, dropped), OK);
            let replacement = accept(handle, QUERY, "replacement");
            assert_eq!(enqueue(handle, QUERY, "refused"), (QUEUE_FULL, 0));
            assert_eq!(finish_rows(handle, dropped), Err(CANCELLED));
            // Collecting it must not free the same place a second time.
            assert_eq!(enqueue(handle, QUERY, "refused"), (QUEUE_FULL, 0));

            assert_eq!(cancel(handle, running), OK);
            assert_eq!(cancel(handle, u64::MAX), UNKNOWN_REQUEST);
            probe.release();
            assert_eq!(finish_rows(handle, running), Err(CANCELLED));
            assert_vector(handle, kept, QUERY, "kept");
            assert_vector(handle, replacement, QUERY, "replacement");
            let received = probe.received();
            assert_eq!(received, ["running", "kept", "replacement"]);

            // A collected ID is unknown and must not hit a newer request.
            let next = block(handle, &probe, "next");
            let last = accept(handle, QUERY, "last");
            assert_eq!(cancel(handle, kept), UNKNOWN_REQUEST);
            probe.release();
            assert_vector(handle, next, QUERY, "next");
            assert_vector(handle, last, QUERY, "last");
            assert_eq!(live_results(), 0, "a cancelled result was kept");
            assert_eq!(shutdown(handle), OK);
        },
    );
}

#[test]
fn inputs_are_copied_and_results_stay_intact_until_released() {
    isolated(
        "inputs_are_copied_and_results_stay_intact_until_released",
        || {
            let probe = Arc::default();
            let handle = open(CONFIG, &probe);
            let running = block(handle, &probe, "running");
            let mut input = b"original text".to_vec();
            let (status, request) = enqueue_texts(handle, QUERY, &[&input]);
            assert_eq!(status, OK);
            // The runtime is still busy, so the library has only its copy.
            input.fill(b'#');
            drop(input);
            probe.release();
            assert_vector(handle, running, QUERY, "running");
            let held = finish(handle, request).ok().unwrap();
            let expected = vec![vector(QUERY, "original text")];
            assert_eq!(held.rows(), expected);

            for i in 0..50 {
                let text = format!("later {i}");
                let later = accept(handle, PASSAGE, &text);
                assert_vector(handle, later, PASSAGE, &text);
            }
            assert_eq!(held.rows(), expected);
            assert_eq!(live_results(), 1);
            // SAFETY: releasing null is defined to do nothing.
            unsafe { statement_encoder_release(ptr::null_mut()) };
            assert_eq!(live_results(), 1);
            held.release();
            assert_eq!(live_results(), 0);

            // One result collected and one abandoned when the handle closes.
            let collected = accept(handle, QUERY, "collected");
            let collected = finish(handle, collected).ok().unwrap();
            accept(handle, QUERY, "abandoned");
            let marker = accept(handle, QUERY, "marker");
            assert_vector(handle, marker, QUERY, "marker");
            assert_eq!(shutdown(handle), OK);
            assert_eq!(live_results(), 1, "only the caller's result is left");
            assert_eq!(collected.rows(), [vector(QUERY, "collected")]);
            collected.release();
            assert_eq!(live_results(), 0);
        },
    );
}

/// Part of every refused text. The Dart suite looks for it in the output too.
const SECRET: &str = "do-not-print-7f3a";

#[test]
fn invalid_requests_are_refused_without_queueing_or_printing_their_text() {
    let output = isolated(
        "invalid_requests_are_refused_without_queueing_or_printing_their_text",
        || {
            let probe = Arc::default();
            let handle = open(CONFIG, &probe);
            let secret = SECRET.as_bytes();
            let long = format!("{SECRET:x<65}");
            let malformed = [secret, &[0xff]].concat();
            let mut expected = Vec::new();
            let mut recovers = || {
                let text = format!("valid {}", expected.len());
                let request = accept(handle, QUERY, &text);
                assert_vector(handle, request, QUERY, &text);
                expected.push(text);
            };

            let null = Text {
                data: ptr::null(),
                length: 5,
            };
            let mut request = 0;
            // SAFETY: the library must check the pointer before reading it.
            let status =
                unsafe { statement_encoder_enqueue(handle, QUERY, &null, 1, &mut request) };
            assert_eq!((status, request), (INVALID_ARGUMENT, 0), "null text");
            recovers();
            for (case, kind, texts) in [
                ("invalid UTF-8", QUERY, vec![&malformed[..]]),
                ("second text invalid", QUERY, vec![secret, &malformed[..]]),
                ("unknown kind", 99, vec![secret]),
                ("text above the limit", PASSAGE, vec![long.as_bytes()]),
                ("batch above the limit", PASSAGE, vec![secret; 3]),
            ] {
                let refused = enqueue_texts(handle, kind, &texts);
                assert_eq!(refused, (INVALID_ARGUMENT, 0), "{case}");
                recovers();
            }

            // The limits themselves and empty text are allowed.
            let full = "y".repeat(64);
            let (status, request) =
                enqueue_texts(handle, PASSAGE, &[full.as_bytes(), "".as_bytes()]);
            assert_eq!(status, OK);
            assert_eq!(
                finish_rows(handle, request),
                Ok(vec![vector(PASSAGE, &full), vector(PASSAGE, "")])
            );
            expected.extend([full, String::new()]);
            assert_eq!(shutdown(handle), OK);
            assert_eq!(probe.received(), expected);
        },
    );
    assert!(!output.contains(SECRET), "a refused text was printed");
}

#[test]
fn missing_and_damaged_bundles_fail_to_open_and_leave_no_worker() {
    isolated(
        "missing_and_damaged_bundles_fail_to_open_and_leave_no_worker",
        || {
            let temp = tempfile::tempdir().unwrap();
            let manifest: serde_json::Value = serde_json::from_slice(
                &fs::read(concat!(
                    env!("CARGO_MANIFEST_DIR"),
                    "/../../docs/plans/statement-search/model/manifest.json"
                ))
                .unwrap(),
            )
            .unwrap();
            // Truncated files, then files of the right size full of zeros.
            // The latter are sparse: they take no space on disk.
            let truncated = temp.path().join("truncated");
            let zeroed = temp.path().join("zeroed");
            for file in manifest["files"].as_array().unwrap() {
                let size = file["size"].as_u64().unwrap();
                for (directory, length) in [(&truncated, 16), (&zeroed, size)] {
                    let path = directory.join(file["path"].as_str().unwrap());
                    fs::create_dir_all(path.parent().unwrap()).unwrap();
                    File::create(path).unwrap().set_len(length).unwrap();
                }
            }
            let baseline = threads();
            for directory in [temp.path().join("absent"), truncated, zeroed] {
                let opened = open_bundle(abi_version(), &directory);
                assert_eq!(opened, (LOAD_ERROR, 0), "{}", directory.display());
                assert_threads_return_to(baseline);

                let probe = Arc::default();
                let handle = open(CONFIG, &probe);
                let request = accept(handle, QUERY, "recovered");
                assert_vector(handle, request, QUERY, "recovered");
                assert_eq!(shutdown(handle), OK);
                assert_threads_return_to(baseline);
            }
        },
    );
}

#[test]
fn a_panic_during_a_request_fails_only_that_request() {
    let output = isolated("a_panic_during_a_request_fails_only_that_request", || {
        let probe = Arc::default();
        let handle = open(CONFIG, &probe);
        let failing = accept(handle, QUERY, PANIC_TEXT);
        assert_eq!(finish_rows(handle, failing), Err(INTERNAL_ERROR));
        let next = accept(handle, QUERY, "next");
        assert_vector(handle, next, QUERY, "next");
        assert_eq!(shutdown(handle), OK);
    });
    assert!(!output.contains(PANIC_TEXT), "the panic quoted its text");
}

#[test]
fn a_panic_during_startup_returns_an_error_and_no_handle() {
    isolated(
        "a_panic_during_startup_returns_an_error_and_no_handle",
        || {
            let baseline = threads();
            let mut handle = 0;
            let start = || -> Result<TestRuntime, Box<dyn std::error::Error + Send + Sync>> {
                panic!("test runtime failed to start")
            };
            // SAFETY: both pointers outlive the call.
            let status = unsafe {
                statement_encoder::ffi::open_with(
                    abi_version(),
                    std::ptr::from_ref(&CONFIG).cast(),
                    &mut handle,
                    start,
                )
            };
            assert_eq!(status, INTERNAL_ERROR);
            assert_eq!(handle, 0);
            assert_threads_return_to(baseline);

            let probe = Arc::default();
            let handle = open(CONFIG, &probe);
            let request = accept(handle, QUERY, "recovered");
            assert_vector(handle, request, QUERY, "recovered");
            assert_eq!(shutdown(handle), OK);
        },
    );
}

#[test]
fn shutdown_finishes_the_running_request_drops_the_queue_and_joins_the_worker() {
    isolated(
        "shutdown_finishes_the_running_request_drops_the_queue_and_joins_the_worker",
        || {
            let probe: Arc<Probe> = Arc::default();
            // A shutdown that does not join returns during this delay.
            probe.delay_exit(Duration::from_millis(300));
            let baseline = threads();
            let handle = open(CONFIG, &probe);
            let running = block(handle, &probe, "running");
            accept(handle, QUERY, "queued 1");
            accept(handle, PASSAGE, "queued 2");

            let (calling, called) = mpsc::channel();
            let closing = thread::spawn({
                let probe = probe.clone();
                move || {
                    calling.send(()).unwrap();
                    (shutdown(handle), probe.exited())
                }
            });
            called.recv().unwrap();
            thread::sleep(Duration::from_millis(300));
            assert!(!closing.is_finished(), "did not wait for the running call");
            probe.release();
            assert_eq!(closing.join().unwrap(), (OK, 1), "status, ended workers");
            assert_eq!(probe.received(), ["running"]);
            assert_eq!(probe.finished(), ["running"]);
            assert_threads_return_to(baseline);

            assert_eq!(enqueue(handle, QUERY, "too late"), (CLOSED, 0));
            assert_eq!(collect_status(handle, running), CLOSED);
            assert_eq!(shutdown(handle), CLOSED);
            assert_eq!(live_results(), 0);
        },
    );
}

#[test]
fn repeated_startup_and_shutdown_leaves_no_worker_or_result_behind() {
    isolated(
        "repeated_startup_and_shutdown_leaves_no_worker_or_result_behind",
        || {
            let probe: Arc<Probe> = Arc::default();
            let baseline = threads();
            for cycle in 1..=200 {
                let handle = open(CONFIG, &probe);
                accept(handle, QUERY, "abandoned");
                assert_eq!(shutdown(handle), OK, "cycle {cycle}");
                assert_eq!((probe.sessions(), probe.exited()), (cycle, cycle));
            }
            assert_threads_return_to(baseline);
            assert_eq!(live_results(), 0);
        },
    );
}
