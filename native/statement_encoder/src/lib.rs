//! Offline statement embeddings for the pinned CPU model.
pub mod ffi;

use ort::{
    environment::Environment,
    ep,
    session::{OutputSelector, RunOptions, Session},
    value::Tensor,
};
use std::{
    ffi::CStr,
    path::{Path, PathBuf},
    sync::{
        LazyLock,
        atomic::{AtomicUsize, Ordering},
    },
};
use tokenizers::{PaddingParams, Tokenizer, TruncationParams};

include!(concat!(env!("OUT_DIR"), "/model.rs"));

type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

// ORT permits one process environment. Sessions, thread pools and tokenizers
// belong to individual encoders; no mutable inference state is shared.
static ENVIRONMENT: LazyLock<ort::Result<Environment>> = LazyLock::new(|| {
    // Do not start a second, process-wide Rayon worker pool for tokenization.
    tokenizers::utils::parallelism::set_parallelism(false);
    ort::init().with_telemetry(false).build()
});
static SESSIONS: AtomicUsize = AtomicUsize::new(0);
static TOKENIZERS: AtomicUsize = AtomicUsize::new(0);

pub fn runtime_version() -> &'static str {
    // SAFETY: ORT's API base and its NUL-terminated version string have
    // static lifetime; neither is owned by the caller.
    unsafe { CStr::from_ptr(((*ort_sys::OrtGetApiBase()).GetVersionString)()) }
        .to_str()
        .unwrap_or("invalid version")
}

#[derive(Clone, Copy)]
pub enum Mode {
    Query,
    Passage,
}

impl Mode {
    fn prompted(self, text: &str) -> String {
        let prefix = match self {
            Self::Query => QUERY,
            Self::Passage => PASSAGE,
        };
        format!("{prefix}{text}")
    }
}

// Check external weight length before ORT can map a truncated file.
fn payload(dir: &Path, (name, size): (&str, u64)) -> Result<PathBuf> {
    let path = dir.join(name);
    let metadata = path
        .metadata()
        .map_err(|e| format!("{}: {e}", path.display()))?;
    if !metadata.is_file() || metadata.len() != size {
        return Err(format!("{}: expected a {size}-byte file", path.display()).into());
    }
    Ok(path)
}

fn cpu_session(env: &Environment, threads: usize, graph: &Path) -> ort::Result<Session> {
    Session::builder(env)?
        .with_intra_threads(threads)?
        .with_inter_threads(1)?
        .with_execution_providers([ep::CPU::default().with_arena_allocator(false).build()])?
        .commit_from_file(graph)
}

pub struct Encoder {
    session: Session,
    tokenizer: Tokenizer,
}

impl Encoder {
    pub fn load(dir: &Path) -> Result<Self> {
        Self::with_threads(dir, 1)
    }

    pub fn with_threads(dir: &Path, threads: usize) -> Result<Self> {
        if threads == 0 || i32::try_from(threads).is_err() {
            return Err("invalid CPU thread limit".into());
        }
        let graph = payload(dir, GRAPH)?;
        payload(dir, WEIGHTS)?;
        let path = payload(dir, TOKENIZER)?;
        let version = runtime_version();
        if version != RUNTIME {
            return Err(format!("libonnxruntime: expected {RUNTIME}, loaded {version}").into());
        }
        let env = ENVIRONMENT.as_ref().map_err(|e| e.to_string())?;
        let mut tokenizer = Tokenizer::from_file(&path)
            .map_err(|_| format!("{}: invalid tokenizer", path.display()))?;
        TOKENIZERS.fetch_add(1, Ordering::Relaxed);
        let pad_id = tokenizer
            .token_to_id("<pad>")
            .ok_or("tokenizer.json: missing <pad>")?;
        tokenizer.with_truncation(Some(TruncationParams {
            max_length: LIMIT,
            ..Default::default()
        }))?;
        tokenizer.with_padding(Some(PaddingParams {
            pad_id,
            pad_token: "<pad>".into(),
            ..Default::default()
        }));

        let session =
            cpu_session(env, threads, &graph).map_err(|e| format!("{}: {e}", graph.display()))?;
        SESSIONS.fetch_add(1, Ordering::Relaxed);
        Ok(Self { session, tokenizer })
    }

    /// Process-wide counts of successful session and tokenizer constructions.
    pub fn creation_counts() -> (usize, usize) {
        (
            SESSIONS.load(Ordering::Relaxed),
            TOKENIZERS.load(Ordering::Relaxed),
        )
    }

    pub fn token_ids(&self, mode: Mode, text: &str) -> Result<Vec<u32>> {
        Ok(self
            .tokenizer
            .encode_fast(mode.prompted(text), true)?
            .get_ids()
            .to_vec())
    }

    pub fn encode(&mut self, mode: Mode, texts: &[&str]) -> Result<Vec<Vec<f32>>> {
        let mut vectors = Vec::with_capacity(texts.len());
        // Match embed.py's ONNX batch cap and pad only to each batch's longest row.
        for batch in texts.chunks(32) {
            let prompted = batch.iter().map(|text| mode.prompted(text)).collect();
            let rows = self.tokenizer.encode_batch_fast(prompted, true)?;
            let shape = [rows.len(), rows[0].len()];
            let mut ids = Vec::with_capacity(shape[0] * shape[1]);
            let mut mask = Vec::with_capacity(ids.capacity());
            for row in rows {
                ids.extend(row.get_ids().iter().copied().map(i64::from));
                mask.extend(row.get_attention_mask().iter().copied().map(i64::from));
            }
            // The multimodal graph requires these three inputs even for text only.
            let empty = Tensor::<f32>::from_array(([0, 512], Vec::new()))?;
            let inputs = ort::inputs! {
                "input_ids" => Tensor::from_array((shape, ids))?,
                "attention_mask" => Tensor::from_array((shape, mask))?,
                "image_features" => &empty,
                "video_features" => &empty,
                "audio_features" => &empty,
            };
            let options =
                RunOptions::new()?.with_outputs(OutputSelector::no_default().with(POOLING));
            let outputs = self.session.run_with_options(inputs, &options)?;
            let (shape, values) = outputs
                .get(POOLING)
                .ok_or("missing sentence embedding")?
                .try_extract_tensor::<f32>()?;
            if **shape != [i64::try_from(batch.len())?, i64::try_from(DIM)?]
                || !values.iter().all(|v| v.is_finite())
            {
                return Err("invalid sentence embedding".into());
            }
            for row in values.chunks_exact(DIM) {
                let mut vector = row.to_vec();
                normalize(&mut vector);
                vectors.push(vector);
            }
        }
        Ok(vectors)
    }
}

fn dot(a: &[f32], b: &[f32]) -> f32 {
    assert_eq!(a.len(), b.len());
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

pub fn normalize(vector: &mut [f32]) {
    let norm = dot(vector, vector).sqrt();
    if norm > 1e-12 {
        for x in vector {
            *x /= norm;
        }
    } else {
        vector.fill(0.0);
    }
}

pub fn passage_mean(passage: &[f32], background: &[Vec<f32>]) -> f32 {
    assert!(!background.is_empty());
    background
        .iter()
        .map(|query| dot(query, passage))
        .sum::<f32>()
        / background.len() as f32
}

pub fn centered_score(query: &[f32], passage: &[f32], mean: f32) -> f32 {
    dot(query, passage) - mean
}
