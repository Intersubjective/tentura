//! Single-test process for measuring the high water mark and for bwrap.
//! The runner gives us an output file. In the networkless run even the
//! expected vectors are absent: only synthetic input rows are mounted.
mod support;

use serde_json::json;
use statement_encoder::{passage_mean, runtime_version, Encoder, Mode};
use std::{env, fs};
use support::{batch, bundle, document};

#[test]
#[ignore = "requires the mounted model and an observed JSON destination"]
fn fresh_process_encodes_the_reference_within_the_resident_memory_budget() {
    let mut reference = document("reference.json");
    let background = document("background.json");
    let policy = document("../policy.json");
    let budget = policy["encoderRss"]["value"].as_u64().unwrap() * 1_000_000;
    let mut encoder = Encoder::load(&bundle()).unwrap();
    let version = runtime_version();
    println!("runtimeVersion={version}");
    assert_eq!(document("manifest.json")["runtimeVersion"], version);
    let queries = batch(&mut encoder, Mode::Query, &reference["queries"]);
    let passages = batch(&mut encoder, Mode::Passage, &reference["passages"]);
    let requests = batch(&mut encoder, Mode::Query, &background["entries"]);
    assert_eq!((queries.len(), passages.len(), requests.len()), (3, 3, 6));
    let long = "fiets ".repeat(1000);
    assert_eq!(encoder.token_ids(Mode::Passage, &long).unwrap().len(), 256);
    batch(&mut encoder, Mode::Passage, &json!([{"text": long}]));
    for (i, vector) in queries.iter().enumerate() {
        reference["queries"][i]["vector"] = json!(vector);
    }
    for (i, vector) in passages.iter().enumerate() {
        reference["passages"][i]["vector"] = json!(vector);
        reference["passages"][i]["mean"] = json!(passage_mean(vector, &requests));
    }
    let observed = env::var_os("TENTURA_OBSERVED_JSON").unwrap();
    fs::write(&observed, serde_json::to_vec(&reference).unwrap()).unwrap();
    let status = fs::read_to_string("/proc/self/status").unwrap();
    let peak = status
        .lines()
        .find(|line| line.starts_with("VmHWM:"))
        .unwrap();
    println!("{peak}");
    let bytes = peak
        .split_whitespace()
        .nth(1)
        .unwrap()
        .parse::<u64>()
        .unwrap()
        * 1024;
    assert!(
        bytes > 0 && bytes <= budget,
        "peak {bytes} bytes, budget {budget}"
    );
    if let Some(dir) = env::var_os("TEST_ENCODER_EVIDENCE_DIR") {
        let dir = std::path::PathBuf::from(dir);
        fs::copy(&observed, dir.join("observed.json")).unwrap();
        fs::write(dir.join("peak-bytes"), bytes.to_string()).unwrap();
    }
    support::completed("reference");
}
