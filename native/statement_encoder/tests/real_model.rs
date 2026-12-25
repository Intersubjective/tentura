//! Opt in with an offline bundle. Run serially: the creation counts are
//! process-wide and the two-session test holds two complete models at once.
#[path = "real_model/bundle_errors.rs"]
mod bundle_errors;
mod support;

use serde_json::{Value, json};
use statement_encoder::{
    Encoder,
    Mode::{Passage, Query},
    centered_score, passage_mean,
};
use std::{
    fs,
    path::{Path, PathBuf},
};
use support::{batch, bundle, document};

// Recorded with searchexp 84263d2, gemma-mini20-int8a4, one CPU thread
// (see the model README). IDs: Embedder._tok.encode(prefix + text).ids,
// including BOS/EOS. Extra vectors: encode_uncached([text], mode), one
// call per case. The NL/EN/RU vectors retain their original batch sizes.
fn cases() -> Value {
    serde_json::from_str(include_str!("tokenizer_and_vectors.json")).unwrap()
}

fn assert_vector(actual: &[f32], expected: &Value, id: &str) {
    let expected = expected.as_array().unwrap();
    assert_eq!(actual.len(), 768);
    assert_eq!(actual.len(), expected.len());
    for (i, (&x, y)) in actual.iter().zip(expected).enumerate() {
        let delta = (f64::from(x) - y.as_f64().unwrap()).abs();
        assert!(delta <= 1e-6, "{id} component {i} differs by {delta}");
    }
}

#[test]
#[ignore = "requires the mounted model"]
fn prompted_token_ids_and_mixed_script_vector_match_the_tokenizer() {
    let mut encoder = Encoder::load(&bundle()).unwrap();
    let reference = document("reference.json");
    let fixture = cases();
    for (kind, mode) in [("queries", Query), ("passages", Passage)] {
        let rows = reference[kind].as_array().unwrap();
        assert_eq!(rows.len(), 3);
        for row in rows {
            let id = row["id"].as_str().unwrap();
            let ids = encoder
                .token_ids(mode, row["text"].as_str().unwrap())
                .unwrap();
            assert_eq!(json!(ids), fixture["ids"][id], "{id}");
        }
    }
    let mixed = "Go, C# и Python: fiets repareren 🚲";
    assert_eq!(
        json!(encoder.token_ids(Query, mixed).unwrap()),
        fixture["mixed"]["ids"]
    );
    let vectors = batch(&mut encoder, Query, &json!([{"text": mixed}]));
    assert_vector(&vectors[0], &fixture["mixed"]["vector"], "mixed");
    support::completed("tokenization");
}

#[test]
#[ignore = "requires the mounted model"]
fn truncation_counts_the_prompt_and_special_tokens_and_discards_the_suffix() {
    let mut encoder = Encoder::load(&bundle()).unwrap();
    let text = "fiets ".repeat(1000);
    let suffix = format!("{text}новый конец");
    let expected = &cases()["long"];
    let ids = encoder.token_ids(Passage, &text).unwrap();
    assert_eq!(ids.len(), 256);
    assert_eq!(json!(ids), expected["ids"]);
    assert_eq!(ids, encoder.token_ids(Passage, &suffix).unwrap());
    let original = batch(&mut encoder, Passage, &json!([{"text": text}]));
    assert_vector(&original[0], &expected["vector"], "long");
    let changed = batch(&mut encoder, Passage, &json!([{"text": suffix}]));
    assert!(
        original == changed,
        "suffix after the token limit changed the vector"
    );
    support::completed("truncation");
}

#[test]
#[ignore = "requires the mounted model"]
fn empty_text_encodes_the_prompt_and_empty_batches_stay_empty() {
    let mut encoder = Encoder::load(&bundle()).unwrap();
    let fixture = cases();
    for (key, mode) in [("emptyQuery", Query), ("emptyPassage", Passage)] {
        assert_eq!(
            json!(encoder.token_ids(mode, "").unwrap()),
            fixture[key]["ids"]
        );
        let result = batch(&mut encoder, mode, &json!([{"text": ""}]));
        assert_vector(&result[0], &fixture[key]["vector"], key);
        assert!(encoder.encode(mode, &[]).unwrap().is_empty());
    }
    support::completed("empty");
}

#[test]
#[ignore = "requires the mounted model"]
fn ordered_batches_reproduce_vectors_means_and_all_centered_scores() {
    let mut encoder = Encoder::load(&bundle()).unwrap();
    let reference = document("reference.json");
    let queries = batch(&mut encoder, Query, &reference["queries"]);
    let passages = batch(&mut encoder, Passage, &reference["passages"]);
    let background = batch(&mut encoder, Query, &document("background.json")["entries"]);
    assert_eq!((queries.len(), passages.len(), background.len()), (3, 3, 6));
    for (kind, vectors) in [("queries", &queries), ("passages", &passages)] {
        for (i, vector) in vectors.iter().enumerate() {
            let row = &reference[kind][i];
            assert_vector(vector, &row["vector"], row["id"].as_str().unwrap());
        }
    }
    for (p, passage) in passages.iter().enumerate() {
        let mean = passage_mean(passage, &background);
        let row = &reference["passages"][p];
        let target = row["mean"].as_f64().unwrap();
        assert!((f64::from(mean) - target).abs() <= 1e-6, "mean {p}");
        for (q, query) in queries.iter().enumerate() {
            let dot: f64 = (0..768)
                .map(|i: usize| {
                    reference["queries"][q]["vector"][i].as_f64().unwrap()
                        * row["vector"][i].as_f64().unwrap()
                })
                .sum();
            let score = centered_score(query, passage, mean);
            assert!(
                (f64::from(score) - (dot - target)).abs() <= 6e-5,
                "score {q}/{p}"
            );
        }
    }
    support::completed("scores");
}

const GRAPH: &str = "onnx/model_quantized_acc4.onnx";
const WEIGHTS: &str = "onnx/model_quantized.onnx_data";
const TOKENIZER: &str = "tokenizer.json";

fn copy_bundle(parent: &Path) -> PathBuf {
    let copy = parent.join("model copy");
    fs::create_dir_all(copy.join("onnx")).unwrap();
    for name in [GRAPH, WEIGHTS, TOKENIZER, "bundle.json"] {
        fs::copy(bundle().join(name), copy.join(name)).unwrap();
    }
    copy
}

#[test]
#[ignore = "requires the mounted model"]
fn independent_instances_reuse_one_session_and_tokenizer_after_a_move() {
    let temp = tempfile::tempdir().unwrap();
    let dir = copy_bundle(temp.path());
    let reference = document("reference.json");
    let background = document("background.json");
    let run = |encoder: &mut Encoder| {
        (
            batch(encoder, Query, &reference["queries"]),
            batch(encoder, Passage, &reference["passages"]),
            batch(encoder, Query, &background["entries"]),
        )
    };
    // Count actual constructions, not the number of handles still alive.
    let (sessions, tokenizers) = Encoder::creation_counts();
    let mut first = Encoder::load(&dir).unwrap();
    let one = (sessions + 1, tokenizers + 1);
    assert_eq!(Encoder::creation_counts(), one);
    let baseline = run(&mut first);
    assert_eq!(Encoder::creation_counts(), one);
    // Use the very same path: sharing a session keyed by bundle would also
    // break per-instance ownership and independent thread limits.
    let mut second = Encoder::load(&dir).unwrap();
    let two = (sessions + 2, tokenizers + 2);
    assert_eq!(Encoder::creation_counts(), two);
    let moved = temp.path().join("moved");
    fs::rename(dir, &moved).unwrap();
    assert!(
        baseline == run(&mut first),
        "first instance changed after move"
    );
    assert!(
        baseline == run(&mut second),
        "second instance changed after move"
    );
    drop(first);
    fs::remove_dir_all(moved).unwrap();
    assert!(
        baseline == run(&mut second),
        "dropping first invalidated second"
    );
    // A previously unseen text must work too, not just cached batches.
    let result = batch(&mut second, Passage, &json!([{"text": ""}]));
    assert_vector(&result[0], &cases()["emptyPassage"]["vector"], "after drop");
    assert_eq!(Encoder::creation_counts(), two);
    support::completed("sessions");
}

#[test]
#[ignore = "requires the mounted model"]
fn zero_threads_is_a_configuration_error() {
    // The path is not a competing reason for failure. Do not prescribe
    // whether the loader validates options or model files first.
    let path = bundle();
    drop(Encoder::with_threads(&path, 1).unwrap());
    assert!(Encoder::with_threads(&path, 0).is_err());
    support::completed("zero-threads");
}
