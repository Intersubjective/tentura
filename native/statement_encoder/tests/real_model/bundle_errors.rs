//! Reject each broken bundle independently, then prove a usable encoder
//! can still be created in this process without restarting the runtime.
use super::{assert_vector, batch, cases, copy_bundle, Encoder, Query, GRAPH, TOKENIZER, WEIGHTS};
use serde_json::json;
use std::{fs, io::Read, path::Path};

fn rejects(path: &Path, culprit: &str) {
    let error = Encoder::load(path).err().expect("accepted damaged bundle");
    assert!(
        error.to_string().contains(culprit),
        "expected {culprit} in {error}"
    );
}

#[test]
#[ignore = "requires the mounted model"]
fn bad_bundles_return_path_errors_and_do_not_poison_later_loads() {
    let temp = tempfile::tempdir().unwrap();
    rejects(&temp.path().join("absent-model"), "absent-model");
    let dir = copy_bundle(temp.path());
    for name in [TOKENIZER, GRAPH, WEIGHTS] {
        let path = dir.join(name);
        let backup = temp.path().join("original");
        fs::rename(&path, &backup).unwrap();
        rejects(&dir, name);
        // Never edit the original, even if the supplied mount is writable.
        match name {
            TOKENIZER => fs::write(&path, b"{invalid JSON").unwrap(),
            GRAPH => fs::write(&path, b"not an ONNX graph").unwrap(),
            WEIGHTS => {
                let mut prefix = fs::File::open(&backup).unwrap().take(4096);
                std::io::copy(&mut prefix, &mut fs::File::create(&path).unwrap()).unwrap();
            }
            _ => unreachable!(),
        }
        rejects(&dir, name);
        fs::rename(backup, &path).unwrap();
    }
    let mut encoder = Encoder::load(&dir).unwrap();
    let result = batch(&mut encoder, Query, &json!([{"text": ""}]));
    assert_vector(&result[0], &cases()["emptyQuery"]["vector"], "recovered");
    super::support::completed("bundle-errors");
}
