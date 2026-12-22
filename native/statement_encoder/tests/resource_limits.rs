//! Run this target separately from the other model tests. Each limit gets
//! a fresh process, so an already created global thread pool cannot hide.
mod support;

use statement_encoder::{Encoder, Mode};
use std::{env, fs, process::Command, sync::Barrier, thread, time::Duration};
use support::{batch, bundle, document};

fn threads() -> usize {
    fs::read_dir("/proc/self/task").unwrap().count()
}

#[test]
#[ignore = "requires the mounted model"]
fn default_and_explicit_limits_bound_tokenizer_and_runtime_workers() {
    const LIMIT: &str = "TEST_ENCODER_THREAD_LIMIT";
    let Ok(requested) = env::var(LIMIT) else {
        for limit in ["default", "1", "2"] {
            let status = Command::new(env::current_exe().unwrap())
                .args(["--ignored", "--test-threads=1"])
                .env(LIMIT, limit)
                .status()
                .unwrap();
            assert!(status.success(), "limit {limit}: {status}");
        }
        support::completed("workers");
        return;
    };
    let limit = if requested == "default" {
        1
    } else {
        requested.parse::<usize>().unwrap()
    };
    let reference = document("reference.json");
    let start = Barrier::new(2);
    thread::scope(|scope| {
        // Both the observer and caller already exist at the baseline.
        let worker = scope.spawn(|| {
            start.wait();
            let mut encoder = if requested == "default" {
                Encoder::load(&bundle())
            } else {
                Encoder::with_threads(&bundle(), limit)
            }
            .unwrap();
            let loaded = threads();
            batch(&mut encoder, Mode::Query, &reference["queries"]);
            batch(&mut encoder, Mode::Passage, &reference["passages"]);
            (loaded, threads())
        });
        let before = threads();
        start.wait();
        let mut peak = before;
        while !worker.is_finished() {
            peak = peak.max(threads());
            thread::sleep(Duration::from_micros(250));
        }
        let (loaded, after) = worker.join().unwrap();
        let maximum = peak.max(loaded).max(after);
        assert!(
            maximum <= before + limit - 1,
            "limit={requested} before={before} loaded={loaded} peak={peak} after={after}"
        );
    });
}
