"""Verify local statement encoder assets and reproduce the CPU reference offline."""

import argparse
import hashlib
import json
import math
import os
import subprocess
import sys
import tempfile
from importlib.metadata import PackageNotFoundError, version
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODEL = ROOT / "docs/plans/statement-search/model"
SOURCE = ROOT.parent / "searchexp"
LANGUAGES = ("NL", "EN", "RU")
ASSETS = {"onnx/model_quantized_acc4.onnx", "onnx/model_quantized.onnx_data", "tokenizer.json"}


class Unavailable(Exception):
    """The operator has not supplied a prerequisite for this check."""


def require(condition, message):
    if not condition:
        raise ValueError(message)


def match(field, expected, actual):
    require(expected == actual, f"{field}: expected {expected}, actual {actual}")


def text(record, key, prefix=""):
    require(isinstance(record, dict), f"expected object with {prefix}{key}")
    value = record.get(key)
    require(isinstance(value, str) and value.strip(), f"missing or empty {prefix}{key}")
    return value


def read_json(path):
    return json.loads(path.read_bytes())


def check_file(base, entry, *, asset=False):
    name = text(entry, "path")
    path = Path(name)
    require(
        not path.is_absolute() and ".." not in path.parts and "\\" not in name and ":" not in name,
        f"unsafe path: {name}",
    )
    path = (base / path).resolve()
    require(path.is_relative_to(base) and path.is_file(), f"missing or external file: {name}")
    if asset:
        require(type(entry.get("size")) is int and entry["size"] > 0, f"{name}: invalid size")
        match(f"{name} size", entry["size"], path.stat().st_size)
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    match(f"{name} sha256", entry.get("sha256"), digest.hexdigest())
    return path


def multilingual(rows, label):
    require(isinstance(rows, list) and rows, f"missing {label}")
    languages = set()
    for row in rows:
        text(row, "text")
        languages.add(text(row, "language"))
    require(languages == set(LANGUAGES), f"{label} must cover NL, EN and RU")
    return rows


def check_manifest(manifest):
    require(isinstance(manifest, dict), "invalid manifest")
    match("version", 1, manifest.get("version"))
    for key in (
        "sourceCommit",
        "encoderVersion",
        "backgroundVersion",
        "runtimeName",
        "runtimeVersion",
        "pooling",
        "normalization",
        "queryPrompt",
        "passagePrompt",
    ):
        text(manifest, key)
    for key in ("dimension", "truncation"):
        require(type(manifest.get(key)) is int and manifest[key] > 0, f"invalid {key}")
    names = [text(entry, "path") for entry in manifest["files"]]
    require(len(names) == len(set(names)), "duplicate file path")
    for name in ASSETS:
        require(name in names, f"missing manifest entry: {name}")
    license_info = manifest["license"]
    for key in ("id", "source"):
        text(license_info, key, "license.")
    require(license_info.get("files"), "missing license.files")
    for notice in license_info["files"]:
        check_file(ROOT, notice)
    background = read_json(check_file(ROOT, manifest["background"]))
    return multilingual(background["entries"], "background")


def verify(manifest, bundle):
    for entry in manifest["files"]:
        check_file(bundle, entry, asset=True)
    versions = read_json(bundle / "bundle.json")
    require(isinstance(versions, dict), "invalid bundle.json")
    for key in ("encoderVersion", "backgroundVersion"):
        match(key, manifest[key], versions.get(key))


def verify_python_runtime(manifest):
    match("runtimeName", "onnxruntime", manifest["runtimeName"])
    match("runtimeVersion", manifest["runtimeVersion"], version("onnxruntime"))


def encode(manifest, bundle, background, examples):
    if not (SOURCE / "capsearch/embed.py").is_file():
        raise Unavailable("missing sibling searchexp checkout")
    git = ["git", "-C", SOURCE]
    revision = subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()
    pin = manifest["sourceCommit"]
    match("searchexp revision", pin, revision[:7])
    diff = subprocess.run([*git, "diff", "--quiet", "HEAD", "--", "capsearch"], check=False)
    require(diff.returncode == 0, f"searchexp capsearch differs from {pin}")

    # capsearch discovers named models on import. Expose just this verified
    # bundle under its reference name, with a private disposable SQLite cache.
    with tempfile.TemporaryDirectory() as work:
        (Path(work) / "gemma-mini20").symlink_to(bundle, target_is_directory=True)
        os.environ.update(HOME=work, CAPSEARCH_MODELS=work, CAPSEARCH_THREADS="1", CAPSEARCH_ORT="")
        import onnxruntime

        onnxruntime.disable_telemetry_events()
        sys.path.insert(0, str(SOURCE))
        from capsearch.embed import Embedder

        encoder = Embedder("gemma-mini20-int8a4", device="cpu", cache_dir=work)
        match("truncation", manifest["truncation"], encoder.spec.max_seq_length)
        match("pooling", manifest["pooling"], "sentence_embedding")
        match("normalization", manifest["normalization"], "l2")

        def vectors(rows, mode):
            match(mode + "Prompt", manifest[mode + "Prompt"], encoder.spec.prefixes[mode])
            return encoder.encode_uncached([row["text"] for row in rows], mode)

        queries = vectors(examples["queries"], "query")
        passages = vectors(examples["passages"], "passage")
        means = (vectors(background, "query") @ passages.T).mean(axis=0)
        return {
            "queries": [
                dict(row, vector=v.tolist())
                for row, v in zip(examples["queries"], queries, strict=True)
            ],
            "passages": [
                dict(row, vector=v.tolist(), mean=float(mean))
                for row, v, mean in zip(examples["passages"], passages, means, strict=True)
            ],
        }


def compare(reference, observed, dimension):
    tolerance = reference["cpuTolerance"]
    require(0 < tolerance < 1, "invalid cpuTolerance")
    maxima = dict.fromkeys(LANGUAGES, 0)
    drift = []
    for kind in ("queries", "passages"):
        rows = reference[kind]
        actual = {text(row, "id"): row for row in observed[kind]}
        require(len(actual) == len(observed[kind]) == len(rows), f"invalid {kind} count")
        for row in rows:
            name = text(row, "id")
            other = actual.pop(name)
            for field in ("language", "text"):
                require(row[field] == other[field], f"{name}: changed {field}")
            for item in (row, other):
                values = item["vector"]
                require(len(values) == dimension, f"{name}: wrong dimension")
                require(abs(math.hypot(*values) - 1) <= tolerance, f"{name}: not a unit vector")
                if kind == "passages":
                    require(-1 <= item["mean"] <= 1, f"{name}: invalid mean")
            delta = max(abs(a - b) for a, b in zip(row["vector"], other["vector"], strict=True))
            if kind == "passages":
                delta = max(delta, abs(row["mean"] - other["mean"]))
            language = row["language"]
            maxima[language] = max(maxima[language], delta)
            if delta > tolerance:
                drift.append(f"{name}: {delta}")
    print(f"maxAbsDiff={max(maxima.values())} cpuTolerance={tolerance}")
    for language in LANGUAGES:
        queries, passages = (
            sum(r["language"] == language for r in reference[kind])
            for kind in ("queries", "passages")
        )
        print(f"{language}: queries={queries} passages={passages} means={passages} "
              f"maxAbsDiff={maxima[language]}")
    require(not drift, "outside CPU tolerance: " + ", ".join(drift))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", action="store_true", help="verify local files and versions only")
    mode.add_argument(
        "--verify-bundle", action="store_true",
        help="as --verify, but without the Python runtime that reproduces the reference",
    )
    mode.add_argument(
        "--compare", type=Path, help="compare observed reference JSON without a model"
    )
    parser.add_argument("--manifest", type=Path, default=MODEL / "manifest.json")
    parser.add_argument("--bundle", default=os.environ.get("TENTURA_ENCODER_DIR"))
    args = parser.parse_args()
    if not args.compare:
        if not args.bundle:
            raise Unavailable("set TENTURA_ENCODER_DIR or supply --bundle")
        bundle = Path(args.bundle).resolve()
        if not bundle.is_dir():
            raise Unavailable(f"bundle directory not found: {bundle}")
    raw = args.manifest.read_bytes()
    manifest = json.loads(raw)
    background = check_manifest(manifest)
    if not args.compare:
        verify(manifest, bundle)
        if not args.verify_bundle:
            verify_python_runtime(manifest)
        print(f"manifest sha256={hashlib.sha256(raw).hexdigest()}")
        if args.verify or args.verify_bundle:
            return
    reference = read_json(MODEL / "reference.json")

    def folded(row):
        return " ".join(row["text"].casefold().split())

    requests = {folded(row) for row in background}
    for key in ("queries", "passages"):
        for row in multilingual(reference[key], key):
            require(folded(row) not in requests, f"{row['id']}: overlaps background")
    observed = (
        read_json(args.compare) if args.compare else encode(manifest, bundle, background, reference)
    )
    compare(reference, observed, manifest["dimension"])


if __name__ == "__main__":
    try:
        main()
    except (Unavailable, PackageNotFoundError, ModuleNotFoundError) as error:
        print(f"unavailable: {error}", file=sys.stderr)
        sys.exit(3)
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"failed: {error}")
