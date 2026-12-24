#!/usr/bin/env bash
# Bump only the client pubspec, or verify a push against its remote base.
# Usage: see --push, --check, --minor, and --set below.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec python3 - "$ROOT" "$@" <<'PY'
import os
import pathlib
import re
import stat
import subprocess
import sys
import tempfile


def fail(message):
    sys.exit(f'bump_client_version: {message}')


root = pathlib.Path(sys.argv[1])
args = sys.argv[2:]
semver = r'(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)'
pubspec_path = 'packages/client/pubspec.yaml'
version_line = re.compile(
    rf'^version:[ \t]*(?P<value>(?P<version>{semver})(?:\+[0-9A-Za-z.-]+)?)(?=[ \t]*(?:#.*)?\r?$)',
    re.MULTILINE,
)


def read_version(text, source):
    matches = list(version_line.finditer(text))
    if len(matches) != 1:
        fail(f'expected exactly one valid version in {source}')
    return matches[0]


def version_parts(version):
    return tuple(map(int, version.split('.')))


def git(*args, allowed=(0,)):
    result = subprocess.run(['git', *args], cwd=root, capture_output=True)
    if result.returncode not in allowed:
        fail(result.stderr.decode(errors='replace').strip() or f'git {args[0]} failed')
    return result


def replace_pubspec(path, text):
    # A failed or interrupted write never truncates the tracked pubspec.
    fd, temporary = tempfile.mkstemp(prefix=f'.{path.name}.', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as output:
            os.fchmod(output.fileno(), stat.S_IMODE(path.stat().st_mode))
            output.write(text.encode('utf-8'))
        os.replace(temporary, path)
    finally:
        pathlib.Path(temporary).unlink(missing_ok=True)


mode = args[0] if args else None
if not (args in ([], ['--minor']) or len(args) == 2 and (
        mode in ('--push', '--check') or mode == '--set' and re.fullmatch(semver, args[1]))):
    fail('usage: bump_client_version.sh [--minor | --set X.Y.Z | --push <base-ref> | --check <base-ref>]')

pubspec = root / pubspec_path
try:
    if mode in ('--push', '--check'):
        ref = args[1]
        resolved = subprocess.run(
            ['git', 'rev-parse', '--verify', '--end-of-options', f'{ref}^{{commit}}'],
            cwd=root, capture_output=True,
        )
        if resolved.returncode:
            fail(f'cannot resolve base ref {ref!r}')
        base = resolved.stdout.decode().strip()
        if mode == '--check' and git(
                'diff', '--quiet', base, '--', 'packages/client', allowed=(0, 1)).returncode == 0:
            sys.exit(0)
        base_pubspec = f'{base}:{pubspec_path}'
        base_version = read_version(git('show', base_pubspec).stdout.decode('utf-8'), base_pubspec)['version']

    pubspec_text = pubspec.read_bytes().decode('utf-8')
    version_match = read_version(pubspec_text, pubspec_path)
    old = version_match['version']
    if mode == '--check':
        if version_parts(old) <= version_parts(base_version):
            fail(f'client version {old} must be greater than base version {base_version}')
        sys.exit(0)

    index = (root / 'packages/client/web/index.html').read_bytes().decode('utf-8')
    bootstraps = re.findall(r'flutter_bootstrap\.js\?v=([^\s\x22\x27<>]+)', index)
    if len(bootstraps) != 1:
        fail('expected exactly one bootstrap version in index.html')
    source_version = '0.0.0-dev'
    if bootstraps[0] != source_version:
        fail(f'version mismatch: expected source placeholder={source_version}, index.html={bootstraps[0]}')

    if mode == '--push' and version_parts(old) > version_parts(base_version):
        print(old)
        sys.exit(0)

    major, minor, patch = version_parts(base_version if mode == '--push' else old)
    if mode == '--set':
        new = args[1]
    elif mode == '--minor':
        new = f'{major}.{minor + 1}.0'
    else:
        new = f'{major}.{minor}.{patch + 1}'

    # Replace the version value, dropping any build suffix and preserving comments.
    start, end = version_match.span('value')
    updated = pubspec_text[:start] + new + pubspec_text[end:]
    if updated != pubspec_text:
        replace_pubspec(pubspec, updated)
        # The release test pins the client version too; keep it in step.
        release_test = root / 'packages/server/test/client_release_configuration_test.dart'
        if release_test.is_file():
            pinned = release_test.read_text(encoding='utf-8')
            repinned = re.sub(
                r"^(      'client': ')[0-9]+\.[0-9]+\.[0-9]+(',)$",
                lambda m: m.group(1) + new + m.group(2),
                pinned,
                flags=re.M,
            )
            if repinned != pinned:
                replace_pubspec(release_test, repinned)
except (OSError, UnicodeError) as error:
    fail(str(error))
print(f'{old} -> {new}')
PY
