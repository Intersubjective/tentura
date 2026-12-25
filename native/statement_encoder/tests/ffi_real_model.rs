//! Opt in with an offline bundle. A single test, because the creation counts
//! are process-wide.
#[path = "support/ffi.rs"]
mod ffi;
#[allow(dead_code)]
mod support;

use ffi::*;
use statement_encoder::Encoder;
use std::{os::unix::ffi::OsStrExt, path::Path};
use support::{bundle, document};

fn open(directory: &Path) -> (i32, u64) {
    let path = directory.as_os_str().as_bytes();
    let config = Config {
        queue_capacity: 4,
        interactive_reserve: 1,
        max_text_bytes: 4096,
        max_batch: 8,
    };
    let mut handle = 0;
    // SAFETY: all pointers outlive the call.
    let status = unsafe {
        statement_encoder_open(
            abi_version(),
            path.as_ptr(),
            path.len(),
            &config,
            &mut handle,
        )
    };
    (status, handle)
}

#[test]
#[ignore = "requires the mounted model"]
fn reference_vectors_cross_the_c_abi_with_one_session_and_tokenizer() {
    // A refused bundle must not prevent the good one from loading.
    let empty = tempfile::tempdir().unwrap();
    assert_eq!(open(empty.path()), (LOAD_ERROR, 0));
    let before = Encoder::creation_counts();
    let (status, handle) = open(&bundle());
    assert_eq!(status, OK);
    assert_ne!(handle, 0);

    let reference = document("reference.json");
    let tolerance = reference["cpuTolerance"].as_f64().unwrap();
    // The recorded vectors depend on their batch: send the same batches.
    for (key, kind) in [("queries", QUERY), ("passages", PASSAGE)] {
        let expected = reference[key].as_array().unwrap();
        let texts: Vec<_> = expected
            .iter()
            .map(|row| row["text"].as_str().unwrap().as_bytes())
            .collect();
        assert!(!texts.is_empty());
        let (status, request) = enqueue_texts(handle, kind, &texts);
        assert_eq!(status, OK, "{key}");
        let vectors = finish_rows(handle, request).unwrap();
        assert_eq!(vectors.len(), expected.len(), "{key}");
        for (vector, row) in vectors.iter().zip(expected) {
            let target = row["vector"].as_array().unwrap();
            assert_eq!(vector.len(), target.len(), "{}", row["id"]);
            for (i, (&x, y)) in vector.iter().zip(target).enumerate() {
                let delta = (f64::from(x) - y.as_f64().unwrap()).abs();
                assert!(delta <= tolerance, "{} component {i}: {delta}", row["id"]);
            }
        }
    }
    let after = Encoder::creation_counts();
    assert_eq!((after.0 - before.0, after.1 - before.1), (1, 1));
    assert_eq!(shutdown(handle), OK);
    assert_eq!(live_results(), 0);
    support::completed("ffi-reference");
}
