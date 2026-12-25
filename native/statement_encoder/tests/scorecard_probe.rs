//! Single-test process that measures the encoder for the reference scorecard.
//! It asserts no budget: `reference_scorecard.sh` reports the raw figures.
#[path = "support/reference.rs"]
mod reference;
mod support;

use reference::{observe, resident_bytes};
use serde_json::{Value, json};
use statement_encoder::{Encoder, Mode};
use std::{env, fs, time::Instant};
use support::{bundle, document};

const WARM_ROUNDS: usize = 40;

/// Milliseconds to encode each text on its own, `WARM_ROUNDS` times over.
fn warm_ms(encoder: &mut Encoder, mode: Mode, rows: &Value) -> Vec<f64> {
    let texts: Vec<_> = rows
        .as_array()
        .unwrap()
        .iter()
        .map(|row| row["text"].as_str().unwrap())
        .collect();
    let mut samples = Vec::with_capacity(WARM_ROUNDS * texts.len());
    for _ in 0..WARM_ROUNDS {
        for text in &texts {
            let start = Instant::now();
            encoder.encode(mode, &[text]).unwrap();
            samples.push(start.elapsed().as_secs_f64() * 1000.0);
        }
    }
    samples
}

#[test]
#[ignore = "requires the mounted model and observed and measured JSON destinations"]
fn fresh_process_measures_cold_and_warm_encoding() {
    let reference = document("reference.json");
    let first = reference["queries"][0]["text"].as_str().unwrap();

    let start = Instant::now();
    let mut encoder = Encoder::load(&bundle()).unwrap();
    encoder.encode(Mode::Query, &[first]).unwrap();
    let cold_ms = start.elapsed().as_secs_f64() * 1000.0;
    let cold_bytes = resident_bytes("VmRSS:");

    let query_ms = warm_ms(&mut encoder, Mode::Query, &reference["queries"]);
    let passage_ms = warm_ms(&mut encoder, Mode::Passage, &reference["passages"]);
    let warm_bytes = resident_bytes("VmRSS:");

    observe(&mut encoder, reference);
    let measured = json!({
        "coldMs": cold_ms,
        "coldBytes": cold_bytes,
        "queryMs": query_ms,
        "passageMs": passage_ms,
        "warmBytes": warm_bytes,
    });
    let path = env::var_os("TENTURA_MEASURED_JSON").unwrap();
    fs::write(path, serde_json::to_vec(&measured).unwrap()).unwrap();
    support::completed("scorecard");
}
