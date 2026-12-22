//! Model-free consumers of the same operations used for real embeddings.
use statement_encoder::{centered_score, normalize, passage_mean, Encoder};

#[test]
fn normalization_preserves_zero_and_scales_to_unit_length() {
    let mut vector = [3.0_f32, 4.0];
    normalize(&mut vector);
    assert!((vector[0] - 0.6).abs() <= 1e-6);
    assert!((vector[1] - 0.8).abs() <= 1e-6);
    let mut zero = [0.0_f32; 768];
    normalize(&mut zero);
    assert_eq!(zero, [0.0; 768]);
}

#[test]
fn centering_subtracts_the_passage_background_mean() {
    let passage = [0.6_f32, 0.8];
    let mean = passage_mean(&passage, &[vec![1.0, 0.0], vec![0.0, 1.0]]);
    assert!((mean - 0.7).abs() < 1e-6);
    let score = centered_score(&[1.0, 0.0], &passage, mean);
    assert!((score + 0.1).abs() < 1e-6);
}

#[test]
fn zero_threads_returns_an_error_without_a_mounted_model() {
    // No ordering requirement on option and file validation. The companion
    // mounted test isolates the option using a known-good bundle.
    let empty = tempfile::tempdir().unwrap();
    assert!(Encoder::with_threads(empty.path(), 0).is_err());
}
