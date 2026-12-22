//! Stage the preinstalled CPU runtime alongside the native artifacts. No
//! downloads, model access or Python interpreter are needed at build time.
use std::{env, fs, path::PathBuf};

fn runtime(version: &str) -> PathBuf {
    println!("cargo:rerun-if-env-changed=ORT_DYLIB_PATH");
    if let Some(path) = env::var_os("ORT_DYLIB_PATH") {
        return path.into();
    }
    // Local development: reuse the wheel provisioned for the CPU reference.
    println!("cargo:rerun-if-env-changed=VIRTUAL_ENV");
    let roots = env::var_os("VIRTUAL_ENV")
        .map(PathBuf::from)
        .into_iter()
        .chain([PathBuf::from("../../../searchexp/.venv")]);
    for root in roots {
        let Ok(dirs) = fs::read_dir(root.join("lib")) else {
            continue;
        };
        for dir in dirs.flatten() {
            let path = dir.path().join(format!(
                "site-packages/onnxruntime/capi/libonnxruntime.so.{version}"
            ));
            if path.is_file() {
                return path;
            }
        }
    }
    panic!("Set ORT_DYLIB_PATH to the installed libonnxruntime.so.{version}");
}

fn main() {
    // The CPU wheel starts a telemetry worker while creating the environment,
    // before DisableTelemetryEvents is callable. Set the process opt-out for
    // Cargo launches; non-Cargo hosts must set it before loading ORT as well.
    println!("cargo:rustc-env=ORT_DISABLE_TELEMETRY=1");
    let manifest = "../../docs/plans/statement-search/model/manifest.json";
    println!("cargo:rerun-if-changed={manifest}");
    let model: serde_json::Value = serde_json::from_slice(&fs::read(manifest).unwrap()).unwrap();
    let version = model["runtimeVersion"].as_str().unwrap();
    let source = runtime(version);
    println!("cargo:rerun-if-changed={}", source.display());
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let profile = out.ancestors().nth(3).unwrap();
    let soname = "libonnxruntime.so.1";
    let temp = out.join(soname);
    fs::copy(source, &temp).unwrap();
    fs::rename(temp, profile.join(soname)).unwrap();
    println!("cargo:rustc-link-search=native={}", profile.display());
    println!("cargo:rustc-link-lib=dylib:+verbatim={soname}");
    println!("cargo:rustc-link-arg-cdylib=-Wl,-rpath,$ORIGIN");
    println!("cargo:rustc-link-arg-tests=-Wl,-rpath,$ORIGIN/..");

    let mut constants = String::new();
    for (name, field, ty) in [
        ("RUNTIME", "runtimeVersion", "&str"),
        ("QUERY", "queryPrompt", "&str"),
        ("PASSAGE", "passagePrompt", "&str"),
        ("DIM", "dimension", "usize"),
        ("LIMIT", "truncation", "usize"),
        ("POOLING", "pooling", "&str"),
    ] {
        constants.push_str(&format!("const {name}: {ty} = {};\n", model[field]));
    }
    for file in model["files"].as_array().unwrap() {
        let name = match file["path"].as_str().unwrap() {
            "tokenizer.json" => "TOKENIZER",
            "onnx/model_quantized_acc4.onnx" => "GRAPH",
            "onnx/model_quantized.onnx_data" => "WEIGHTS",
            other => panic!("unexpected model file: {other}"),
        };
        constants.push_str(&format!(
            "const {name}: (&str, u64) = ({}, {});\n",
            file["path"], file["size"]
        ));
    }
    fs::write(out.join("model.rs"), constants).unwrap();
}
