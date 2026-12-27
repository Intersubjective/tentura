# Offline CPU reference

`manifest.json` pins the local `gemma-mini20-int8a4` candidate. The license
source identifies the derivative, **not** an approved distribution location.
Do not fetch or redistribute assets. The three payload paths are relative to
the bundle; license and background paths are relative to the Tentura root.

## Local checks

Use Python 3.10+ and run from the repository root. CI can compare another
encoder's output in `reference.json` format with no model or sibling checkout:

```sh
bash scripts/statement_search/model_manifest.sh --compare observed.json
```

For authorized local checks, copy **only** the three listed payload files
from `../searchexp/models/gemma-mini20-hub` into a fresh directory, preserving
`onnx/`. Use `packages/server/models/encoder/` (ignored by Git and both Docker
contexts) or a directory outside the repository. Include `bundle.json` with
the versions supplied with this payload:

```json
{"encoderVersion":"gemma-mini20-int8a4-v1","backgroundVersion":"nl-en-ru-v1"}
```

Select the offline Python environment with `onnxruntime==1.32.0`. Verification
checks local bytes and installed runtime metadata. The bare command additionally
needs the clean sibling `../searchexp` at `84263d2` and its dependencies
(generated with `numpy==2.5.5` and `tokenizers==0.23.3`). Example Linux
read-only mount with network disabled:

```sh
export PATH="$PWD/../searchexp/.venv/bin:$PATH"
export TENTURA_ENCODER_DIR="$PWD/packages/server/models/encoder"
scripts/run_with_test_cleanup.sh -- bwrap --unshare-net --ro-bind / / \
  --dev /dev --proc /proc --tmpfs /tmp --ro-bind "$TENTURA_ENCODER_DIR" "$TENTURA_ENCODER_DIR" \
  -- bash scripts/statement_search/model_manifest.sh
```

Append `--verify` to stop after verification, or `--verify-bundle` to do so
without the Python runtime. `--bundle DIR` overrides the
environment and `--manifest FILE` selects a different manifest. Exit codes:
0 passed, 1 mismatch or bad data, 3 unavailable prerequisite (not a pass).

## Fixture provenance

All texts are synthetic. `capsearch.embed.Embedder.encode_uncached` ran on
one CPU thread in three batches: queries, passages, then the six disjoint
background requests in query mode. `mean` is the mean dot product of a unit
passage vector with those six unit query vectors, as in
`searchexp/scripts/coverage_experiment.py`. Repeat encoding on the generating
CPU had zero component and mean drift. The maximum absolute unit-norm error
was 6.13e-8 or less; `cpuTolerance` is 1e-6 to allow float32 rounding.
The comparison reports the largest absolute difference across all vector
components and means. It never rewrites the reference.
