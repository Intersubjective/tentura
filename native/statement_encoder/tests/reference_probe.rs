//! Single-test process for measuring the high water mark and for bwrap.
//! The runner gives us an output file. In the networkless run even the
//! expected vectors are absent: only synthetic input rows are mounted.
#[path = "support/reference.rs"]
mod reference;
mod support;

use reference::{observe, resident_bytes};
use serde_json::json;
use statement_encoder::{Encoder, Mode, runtime_version};
use std::{env, fs};
use support::{batch, bundle, document};

#[test]
#[ignore = "requires the mounted model and an observed JSON destination"]
fn fresh_process_encodes_the_reference_within_the_resident_memory_budget() {
    let policy = document("../policy.json");
    let budget = policy["encoderRss"]["value"].as_u64().unwrap() * 1_000_000;
    let mut encoder = Encoder::load(&bundle()).unwrap();
    let version = runtime_version();
    println!("runtimeVersion={version}");
    assert_eq!(document("manifest.json")["runtimeVersion"], version);
    observe(&mut encoder, document("reference.json"));
    let long = "fiets ".repeat(1000);
    assert_eq!(encoder.token_ids(Mode::Passage, &long).unwrap().len(), 256);
    batch(&mut encoder, Mode::Passage, &json!([{"text": long}]));
    let bytes = resident_bytes("VmHWM:");
    assert!(
        bytes > 0 && bytes <= budget,
        "peak {bytes} bytes, budget {budget}"
    );
    if let Some(dir) = env::var_os("TEST_ENCODER_EVIDENCE_DIR") {
        let dir = std::path::PathBuf::from(dir);
        let observed = env::var_os("TENTURA_OBSERVED_JSON").unwrap();
        fs::copy(observed, dir.join("observed.json")).unwrap();
        fs::write(dir.join("peak-bytes"), bytes.to_string()).unwrap();
    }
    support::completed("reference");
}
