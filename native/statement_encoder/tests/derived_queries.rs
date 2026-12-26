//! Measures search texts that the Dart server derived from long Requests.
//! `packages/server/test/statement_search/n02_native_encoder_test.dart` writes
//! them to a file and runs this target, which `native_encoder.sh` therefore
//! leaves out. It needs the tokenizer of the bundle, not the model.
#![allow(dead_code)]
mod support;

use std::{env, fs};
use support::{bundle, document};
use tokenizers::Tokenizer;

#[test]
#[ignore = "requires the mounted model and derived queries"]
fn derived_queries_fit_the_token_limit_with_the_prompt_and_special_tokens() {
    let manifest = document("manifest.json");
    let limit = usize::try_from(manifest["truncation"].as_u64().unwrap()).unwrap();
    let prompt = manifest["queryPrompt"].as_str().unwrap();
    let path = env::var_os("TEST_DERIVED_QUERIES").expect("set TEST_DERIVED_QUERIES");
    let queries: Vec<String> = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
    assert!(!queries.is_empty());

    // Without the truncation of the encoder, which would hide an excess.
    let mut tokenizer = Tokenizer::from_file(bundle().join("tokenizer.json")).unwrap();
    tokenizer.with_truncation(None).unwrap();
    tokenizer.with_padding(None);
    for query in queries {
        let encoded = tokenizer.encode(format!("{prompt}{query}"), true).unwrap();
        let count = encoded.get_ids().len();
        println!("{count} tokens, {} characters", query.chars().count());
        assert!(count <= limit, "{count} tokens exceed {limit}: {query}");
    }
}
