//! Encodes the texts that `relevance.sh` evaluates. It prints none of them.
#![allow(dead_code)]
mod support;

use serde_json::{Value, json};
use statement_encoder::{Encoder, Mode, passage_mean};
use std::{env, fs};
use support::{batch, bundle, document};

/// The vector of each row. A vector depends on the texts encoded with it, by
/// more than the CPU tolerance, so every text goes alone, as in production.
fn alone(encoder: &mut Encoder, mode: Mode, rows: &Value) -> Vec<Vec<f32>> {
    rows.as_array()
        .unwrap()
        .iter()
        .map(|row| batch(encoder, mode, &json!([row])).remove(0))
        .collect()
}

#[test]
#[ignore = "requires the mounted model and evaluation and observed JSON paths"]
fn every_evaluated_text_is_encoded_alone() {
    let path = env::var_os("TENTURA_EVALUATION_JSON").unwrap();
    let mut evaluation: Value = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
    let mut encoder = Encoder::load(&bundle()).unwrap();

    let background = document("background.json");
    let background = alone(&mut encoder, Mode::Query, &background["entries"]);
    let queries = alone(&mut encoder, Mode::Query, &evaluation["queries"]);
    let passages = alone(&mut encoder, Mode::Passage, &evaluation["passages"]);
    for (i, vector) in queries.iter().enumerate() {
        evaluation["queries"][i]["vector"] = json!(vector);
    }
    for (i, vector) in passages.iter().enumerate() {
        evaluation["passages"][i]["vector"] = json!(vector);
        evaluation["passages"][i]["mean"] = json!(passage_mean(vector, &background));
    }
    let observed = env::var_os("TENTURA_OBSERVED_JSON").unwrap();
    fs::write(observed, serde_json::to_vec(&evaluation).unwrap()).unwrap();
}
