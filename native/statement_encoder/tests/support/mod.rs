use serde_json::Value;
use statement_encoder::{Encoder, Mode};
use std::{env, fs, path::PathBuf};

pub fn bundle() -> PathBuf {
    env::var_os("TENTURA_ENCODER_DIR")
        .expect("unavailable: set TENTURA_ENCODER_DIR")
        .into()
}

pub fn document(name: &str) -> Value {
    let model = env::var_os("TEST_ENCODER_INPUT_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                .join("../../docs/plans/statement-search/model")
        });
    serde_json::from_slice(&fs::read(model.join(name)).unwrap()).unwrap()
}

pub fn batch(encoder: &mut Encoder, mode: Mode, rows: &Value) -> Vec<Vec<f32>> {
    let texts: Vec<_> = rows
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["text"].as_str().unwrap())
        .collect();
    assert!(!texts.is_empty());
    let vectors = encoder.encode(mode, &texts).unwrap();
    assert_eq!(vectors.len(), texts.len());
    for vector in &vectors {
        assert_eq!(vector.len(), 768);
        let norm = vector
            .iter()
            .map(|&x| f64::from(x).powi(2))
            .sum::<f64>()
            .sqrt();
        assert!((norm - 1.0).abs() <= 1e-6, "invalid unit norm {norm}");
    }
    vectors
}

// A fresh directory is supplied only by the Dart CLI test. Record completion
// *after* the assertions: replaying a libtest transcript cannot satisfy it.
pub fn completed(case: &str) {
    if let Some(dir) = env::var_os("TEST_ENCODER_EVIDENCE_DIR") {
        let flags: Vec<_> = env::args().skip(1).collect();
        fs::write(PathBuf::from(dir).join(case), flags.join("\n")).unwrap();
    }
}
