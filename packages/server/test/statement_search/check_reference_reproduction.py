"""Check real CPU reproduction, or just check a captured comparison report.

Only the opt-in run uses the explicit TENTURA_ENCODER_DIR payload directory.
The focused Dart suite uses --assert-report without local models or searchexp.
"""

import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[4]
SOURCE = ROOT.parent / 'searchexp'
CLI = 'scripts/statement_search/model_manifest.sh'


def unavailable(reason):
    print(f'unavailable: {reason}')
    raise SystemExit(3)


def assert_report(reference, output, expected_difference=None):
    """Check the reported facts, not a particular JSON schema or line order."""
    # Accept e.g. 'NL: 2 queries, 1 passage', 'NL queries=2 passages=1',
    # or the same metrics as labelled fields in a JSON report.
    text = re.sub(r'["\'{}_,:;=|]+', ' ', output.lower())
    parts = re.split(r'\b(nl|ru|en)\b', text)
    sections = dict(zip(parts[1::2], parts[2::2]))
    for language in ('NL', 'EN', 'RU'):
        section = sections.get(language.lower(), '')
        for kind, label in [('queries', r'quer(?:y|ies)|q'), ('passages', r'passages?|p')]:
            count = sum(row['language'] == language for row in reference[kind])
            assert count > 0, f'no {language} {kind} in reference'
            # Detect number-first output once per language to avoid mistaking
            # the preceding query count for the following passage count.
            if re.match(r'^\s*\d+', section):
                pattern = rf'\b(\d+)\s+(?:{label})\b'
            else:
                pattern = rf'\b(?:{label})\s+(\d+)\b'
            match = re.search(pattern, section)
            assert match and int(match[1]) == count, f'expected {language} {kind}={count}: {output}'
    largest = re.search(
        r'\b(?:max(?:imum)?|largest)\s*(?:abs(?:olute)?)?\s*(?:diff(?:erence)?|delta|error)'
        r'\s+([-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?)', text,
    )
    assert largest, f'missing largest absolute difference: {output}'
    actual = float(largest[1])
    assert 0 <= actual <= reference['cpuTolerance'], output
    if expected_difference is not None:
        assert math.isclose(actual, expected_difference, rel_tol=0.01), output


def changed_means(requests, reference, env, work, payload, manifest):
    """Use the pinned encoder as an independent oracle for this mutation."""
    # Trace the original *complete* local payload, not the pruned bundle:
    # even optional sidecars opened by the encoder must be in the manifest.
    raw = work / 'complete'
    raw.mkdir()
    (raw / 'gemma-mini20').symlink_to(payload, target_is_directory=True)
    files = work / 'reference.opens'
    probe = subprocess.run(
        ['strace', '-f', '-qq', '-yy', '-e', 'trace=open,openat,openat2', '-o', files,
         'python3', '-c', '''
import json, sys
from capsearch.embed import Embedder
requests = json.load(sys.stdin)
encoder = Embedder('gemma-mini20-int8a4', device='cpu')
print(json.dumps(encoder.encode_uncached(requests, 'query').mean(axis=0).tolist()))
'''], cwd=SOURCE, env=dict(env, CAPSEARCH_MODELS=str(raw)),
        input=json.dumps([r['text'] for r in requests]),
        text=True, capture_output=True, timeout=120,
    )
    assert probe.returncode == 0, probe.stderr
    opened = {Path(path) for path in re.findall(r'= \d+<([^>]+)>', files.read_text())}
    loaded = {path.relative_to(payload).as_posix() for path in opened
              if path.is_relative_to(payload) and path.is_file()}
    assert {'onnx/model_quantized_acc4.onnx', 'onnx/model_quantized.onnx_data',
            'tokenizer.json'} <= loaded, f'incomplete reference file trace: {loaded}'
    unlisted = loaded - {entry['path'] for entry in manifest['files']}
    assert not unlisted, f'reference encoder loads unpinned files: {unlisted}'
    centroid = json.loads(probe.stdout)
    changed = set()
    for passage in reference['passages']:
        mean = math.fsum(x * y for x, y in zip(centroid, passage['vector'], strict=True))
        if abs(mean - passage['mean']) > reference['cpuTolerance']:
            changed.add(passage['id'])
    assert changed, 'background mutation did not change a mean beyond tolerance'
    return changed


def check(work):
    source_dir = os.environ.get('TENTURA_ENCODER_DIR')
    if not source_dir or not Path(source_dir).is_dir():
        unavailable('supply the authorized local payload via TENTURA_ENCODER_DIR')
    if not (SOURCE / 'capsearch/embed.py').is_file():
        unavailable('need the reference searchexp checkout')
    revision = subprocess.check_output(['git', '-C', SOURCE, 'rev-parse', 'HEAD'], text=True).strip()
    assert revision.startswith('84263d2'), f'expected searchexp 84263d2, got {revision}'
    assert (ROOT / CLI).is_file(), f'no offline reproduction command: {CLI}'
    criteria = json.loads(Path(__file__).with_name('model_fixture_criteria.json').read_text())
    manifest_path = Path(criteria['manifest'])
    reference_path = Path(criteria['reference'])
    manifest = json.loads((ROOT / manifest_path).read_text())
    reference = json.loads((ROOT / reference_path).read_text())

    # No changes to the real checkout, sibling or operator's payload. Bare
    # reproduction uses the real repo; mutations use a disposable source tree.
    root = work / 'tentura'
    for folder in {Path(CLI).parent, manifest_path.parent, reference_path.parent}:
        shutil.copytree(ROOT / folder, root / folder, dirs_exist_ok=True)
    sibling = work / 'searchexp'
    sibling.symlink_to(SOURCE, target_is_directory=True)
    bundle = work / 'models/gemma-mini20'
    bundle.mkdir(parents=True)
    for entry in manifest['files']:
        path = entry['path']
        assert not Path(path).is_absolute() and '..' not in Path(path).parts
        asset = Path(source_dir).resolve() / path
        assert asset.is_file(), f'missing staged asset: {path}'
        target = bundle / path
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(asset, target)
        target.chmod(0o444)
    versions = {key: manifest[key] for key in ('encoderVersion', 'backgroundVersion')}
    (bundle / 'bundle.json').write_text(json.dumps(versions))
    env = dict(os.environ, PATH=f"{SOURCE}/.venv/bin:{os.environ['PATH']}",
               TENTURA_ENCODER_DIR=str(bundle), CAPSEARCH_MODELS=str(bundle.parent),
               CAPSEARCH_CACHE=str(work / 'cache'), PYTHONDONTWRITEBYTECODE='1',
               HF_HUB_OFFLINE='1', HOME=str(work), TMPDIR=str(work))

    def run(*args, expected=0, cwd=root, prefix=()):
        result = subprocess.run(
            [*prefix, 'bash', CLI, *args], cwd=cwd, env=env,
            capture_output=True, text=True, timeout=120,
        )
        output = result.stdout + '\n' + result.stderr
        if result.returncode == 3:
            unavailable(output)
        assert result.returncode == expected, f'exit {result.returncode}, expected {expected}: {output}'
        return output

    run('--verify', cwd=ROOT)
    output = run(cwd=ROOT)
    assert_report(reference, output)
    print(output)
    # Run the ordinary public command above even if network isolation isn't
    # available. The separate offline gate must never silently pass.
    sandbox = ['bwrap', '--unshare-net', '--die-with-parent', '--ro-bind', '/', '/',
               '--dev', '/dev', '--proc', '/proc', '--bind', work, work,
               '--ro-bind', bundle, bundle, '--']
    if not shutil.which('bwrap') or subprocess.run([*sandbox, 'true'], timeout=10).returncode:
        sandbox = ['unshare', '--net', '--']
        if not shutil.which('unshare') or subprocess.run([*sandbox, 'true'], timeout=10).returncode:
            unavailable('no usable disconnected namespace for the offline gate')
    if not shutil.which('strace'):
        unavailable('need strace to observe network attempts and reference file opens')

    def disconnected(*args, expected=0):
        trace = work / 'network.trace'
        prefix = [*sandbox, 'strace', '-f', '-qq', '-e', 'trace=%network', '-o', trace, '--']
        result = run(*args, expected=expected, prefix=prefix)
        internet = [line for line in trace.read_text().splitlines() if 'AF_INET' in line]
        assert not internet, f'network attempted by offline command: {internet}'
        return result

    disconnected('--verify')
    assert_report(reference, disconnected())
    weights = bundle / 'onnx/model_quantized.onnx_data'
    parked = work / 'excluded-weights'
    weights.rename(parked)
    output = disconnected('--verify', expected=1)
    assert 'onnx/model_quantized.onnx_data' in output and not weights.exists(), output
    parked.rename(weights)

    # Prove the copied checkout works before mutating anything in it.
    assert_report(reference, run())
    for kind, field in [('queries', 'text'), ('passages', 'text'), ('passages', 'mean')]:
        changed = json.loads((ROOT / reference_path).read_text())
        entry = changed[kind][-1]
        if field == 'text':
            entry['text'] = 'Synthetic test of a different topic: lunar cartography.'
        else:
            entry['mean'] += 3 * reference['cpuTolerance']
        (root / reference_path).write_text(json.dumps(changed))
        output = run(expected=1)
        assert entry['id'] in output, f'undetected {kind} {field} drift: {output}'
    shutil.copyfile(ROOT / reference_path, root / reference_path)

    # First verify stale bytes are rejected. Then re-pin the changed request
    # and require diagnostics for every independently affected passage mean.
    background = root / manifest['background']['path']
    requests = json.loads(background.read_text())
    requests['entries'][0]['text'] = 'Which telescope can resolve lunar craters?'
    background.write_text(json.dumps(requests))
    run('--verify', expected=1)
    manifest['background']['sha256'] = hashlib.sha256(background.read_bytes()).hexdigest()
    (root / manifest_path).write_text(json.dumps(manifest))
    run('--verify')
    affected = changed_means(requests['entries'], reference, env, work, Path(source_dir).resolve(), manifest)
    output = run(expected=1)
    for entry_id in affected:
        assert re.search(rf'(?<![\w-]){re.escape(entry_id)}(?![\w-])', output), (entry_id, output)
    shutil.copyfile(ROOT / manifest_path, root / manifest_path)
    shutil.copyfile(ROOT / manifest['background']['path'], background)

    # A disposable gitfile pointing at a different revision also works when
    # the real searchexp checkout is a linked worktree. Never edit its HEAD.
    sibling.unlink()
    sibling.mkdir()
    (sibling / 'capsearch').symlink_to(SOURCE / 'capsearch', target_is_directory=True)
    other = subprocess.check_output(['git', '-C', ROOT, 'rev-parse', '--absolute-git-dir'], text=True)
    (sibling / '.git').write_text(f'gitdir: {other.strip()}\n')
    output = run(expected=1)
    assert '84263d2' in output, f'wrong reference revision was not diagnosed: {output}'


if __name__ == '__main__':
    if sys.argv[1:2] == ['--assert-report']:
        assert_report(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]).read_text(),
                      float(sys.argv[4]))
    else:
        with tempfile.TemporaryDirectory() as temp:
            check(Path(temp))
