//! What the reference and scorecard probes share: one way to produce the
//! observed document and one way to read this process's memory.
use crate::support::{batch, document};
use serde_json::{Value, json};
use statement_encoder::{Encoder, Mode, passage_mean};
use std::{env, fs};

/// Encodes the reference batches and writes them, in the format of
/// `reference.json`, to `TENTURA_OBSERVED_JSON`.
pub fn observe(encoder: &mut Encoder, mut reference: Value) {
    let background = document("background.json");
    let queries = batch(encoder, Mode::Query, &reference["queries"]);
    let passages = batch(encoder, Mode::Passage, &reference["passages"]);
    let requests = batch(encoder, Mode::Query, &background["entries"]);
    assert_eq!((queries.len(), passages.len(), requests.len()), (3, 3, 6));
    for (i, vector) in queries.iter().enumerate() {
        reference["queries"][i]["vector"] = json!(vector);
    }
    for (i, vector) in passages.iter().enumerate() {
        reference["passages"][i]["vector"] = json!(vector);
        reference["passages"][i]["mean"] = json!(passage_mean(vector, &requests));
    }
    let observed = env::var_os("TENTURA_OBSERVED_JSON").unwrap();
    fs::write(observed, serde_json::to_vec(&reference).unwrap()).unwrap();
}

/// A resident memory field of `/proc/self/status`: `VmRSS` now, `VmHWM` peak.
pub fn resident_bytes(field: &str) -> u64 {
    let status = fs::read_to_string("/proc/self/status").unwrap();
    let line = status.lines().find(|line| line.starts_with(field)).unwrap();
    println!("{line}");
    let kilobytes = line.split_whitespace().nth(1).unwrap();
    kilobytes.parse::<u64>().unwrap() * 1024
}
