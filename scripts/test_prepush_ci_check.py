"""Exercise the pre-push command in disposable Git repositories.

Git, affected selection, balanced sharding and bundle generation are real.
Only the checks that would run other suites, the cleanup launcher and the
browser journey runner are replaced, so the fixture tests need neither Flutter,
Chrome nor a shared test queue. Every command runs in a private network
namespace (bwrap, or unshare), so whatever probe it uses on port 2080 sees only
the fixture's stand-in server, or nothing: a real server on the host changes
nothing. Linux with unprivileged namespaces is required.

Set TENTURA_MANAGER_PUSH_RUNBOOK to override the local Alloy manager skill path.
"""

import functools
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import unittest


ROOT = Path(__file__).resolve().parents[1]
CLIENT = 'packages/client'
ENTRY = Path('scripts/prepush_ci_check.sh')
SMOKE = Path('scripts/prepush_browser_smoke.sh')
RUNNER = Path('scripts/run_client_integration_web_local.sh')
PASSED = re.compile(r'(?i)\b(?:pass(?:ed)?|ok|green)\b')
FAILED = re.compile(r'(?i)\b(?:fail(?:ed)?|red|timeout|timed[ -]out)\b')
TIMED_OUT = re.compile(r'(?i)\btime(?:d)?[ -]?out\b')
DURATION = re.compile(
    r'(?<![\w.:])(?:(?P<clock_m>\d+):(?P<clock_s>\d\d)'
    r'|(?P<min>\d+(?:\.\d+)?)\s*(?:m|min|minutes?)(?:\s*(?P<rest>\d+)\s*(?:s|sec|seconds?))?'
    r'|(?P<sec>\d+(?:\.\d+)?)\s*(?:s|sec|secs|seconds?))(?![\w])'
)


def duration_seconds(line):
    match = DURATION.search(line)
    if not match:
        return None
    if match['clock_m']:
        return 60 * int(match['clock_m']) + int(match['clock_s'])
    if match['min']:
        return 60 * float(match['min']) + int(match['rest'] or 0)
    return float(match['sec'])


def whole_minutes(line):
    match = DURATION.search(line)
    return bool(match['min']) and '.' not in match['min'] and not match['rest']


WORKFLOW = Path('.github/workflows/pipeline.yml')
RUNBOOK = Path(os.environ.get(
    'TENTURA_MANAGER_PUSH_RUNBOOK',
    str(Path.home() / '.claude/skills/alloy-manager/SKILL.md'),
))
SUMMARY_HEADING = re.compile(
    r'(?im)^[ \t]*(?:[-=#]+[ \t]*)?(?:[\w-]+[ \t]+){0,5}'
    r'(?:summary|results)[ \t]*:?[ \t]*(?:[-=#]+)?[ \t]*$'
)


def summary_lines(output):
    headings = list(SUMMARY_HEADING.finditer(output))
    return output[headings[-1].end():].splitlines() if headings else []

# One recorder for the shell boundaries. The Python shim delegates to the
# real selector and bundler; recording the bundler's stdout lets us compare
# it with the entry points that actually reach Flutter.
RECORD = r'''
import json
import os
from pathlib import Path
import subprocess
import sys
import time

name, *args = sys.argv[1:]
fails = os.environ.get('FIXTURE_FAIL')
cwd = Path.cwd()
call = {'name': name, 'args': args, 'cwd': cwd.relative_to(os.environ['FIXTURE_ROOT']).as_posix()}
if name == 'server' and args == ['timing-sweep']:
    name = call['name'] = 'timing'
if name == 'runner':
    name = 'runner:' + (args[-1] if args else '')
    lock = Path(os.environ['FIXTURE_LOG'] + '.running')
    try:
        os.close(os.open(lock, os.O_CREAT | os.O_EXCL))
    except FileExistsError:
        call['overlapped'] = True
    time.sleep(4 if os.environ.get('FIXTURE_SLOW') == (args[-1] if args else '') else 0.05)
    lock.unlink(missing_ok=True)
elif name == 'python3':
    if args[:2] == ['-m', 'unittest']:
        name = call['name'] = 'legal'
    elif args and Path(args[0]).name in ('ci_select_tests.py', 'gen_test_bundles.py'):
        real = subprocess.run([sys.executable, *args], stdout=subprocess.PIPE, text=True)
        call['name'] = Path(args[0]).name
        call['args'] = args[1:]
        call['output'] = real.stdout.split()
        print(real.stdout, end='')
    else:
        os.execv(sys.executable, [sys.executable, *args])
elif name == 'flutter':
    call['wrapped'] = os.environ.get('FIXTURE_WRAPPED') == '1'
    call['entries'] = [arg for arg in args if arg.endswith('_test.dart') and Path(arg).is_file()]
    if fails == 'flutter-shard-2' and any(
        "group('test/heavy_2_test.dart'" in Path(path).read_text(encoding='utf-8')
        for path in call['entries']
    ):
        name = fails

with open(os.environ['FIXTURE_LOG'], 'a', encoding='utf-8') as log:
    log.write(json.dumps(call) + '\n')

if name == 'python3':
    sys.exit(real.returncode)
if name == 'cleanup':
    os.environ['FIXTURE_WRAPPED'] = '1'
    command = args[args.index('--') + 1:]
    os.execvp(command[0], command)
sys.exit(int(os.environ.get('FIXTURE_EXIT', '0')) if name == fails else 0)
'''


# Tools that could stop something outside the fixture only record the attempt.
STOP_TOOL = r'''
import os
import shutil
import sys

name, *args = sys.argv[1:]
if name == 'fuser' and not any(a == '--kill' or (a.startswith('-') and 'k' in a) for a in args):
    path = os.pathsep.join(os.environ['PATH'].split(os.pathsep)[1:])
    real = shutil.which('fuser', path=path)
    if real:
        os.execv(real, [real, *args])
    sys.exit(127)
with open(os.environ['FIXTURE_LOG'], 'a', encoding='utf-8') as log:
    log.write('{"name": "stopper", "args": [], "cwd": "."}\\n')
'''
STOP_TOOLS = ('fuser', 'pkill', 'killall', 'docker', 'systemctl')

# A server that answers HTTP on the namespace's own :2080.
STAND_IN = r'''
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import socket


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Length', '0')
        self.end_headers()

    do_HEAD = do_POST = do_GET

    def log_message(self, *args):
        pass


class Server(ThreadingHTTPServer):
    address_family = socket.AF_INET6

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


server = Server(('::', 2080), Handler)
print('ready', flush=True)
server.serve_forever()
'''

# Runs inside the namespace: starts the stand-in if asked, runs the command and
# records whether the stand-in was still running when the command returned.
IN_NAMESPACE = r'''
import json
import os
from pathlib import Path
import subprocess
import sys
import time

port, stand_in, report, *command = sys.argv[1:]
server = None
if port == 'busy':
    server = subprocess.Popen(
        [sys.executable, '-c', stand_in], stdout=subprocess.PIPE, text=True,
    )
    assert server.stdout.readline().strip() == 'ready', 'stand-in server did not start'
code = subprocess.call(command)
if server:
    time.sleep(0.2)
    Path(report).write_text(json.dumps(server.poll() is None))
    server.kill()
    server.wait()
sys.exit(code)
'''

NAMESPACES = (
    ('bwrap', '--die-with-parent', '--unshare-net', '--unshare-pid',
     '--dev-bind', '/', '/', '--proc', '/proc'),
    ('unshare', '-rn', 'sh', '-c', 'ip link set lo up && exec "$@"', 'sh'),
)


@functools.cache
def private_network():
    for prefix in NAMESPACES:
        if shutil.which(prefix[0]) and subprocess.run(
            [*prefix, 'true'], capture_output=True, timeout=10,
        ).returncode == 0:
            return prefix
    raise AssertionError('These tests need bwrap or unshare to isolate port 2080')


class PrePushChecksTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='tentura-prepush-')
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name)
        self.repo = self.temp / 'repo'
        self.log = self.temp / 'calls.jsonl'
        self.env = {
            **os.environ,
            'PATH': f'{self.temp / "bin"}{os.pathsep}{os.environ["PATH"]}',
            'FIXTURE_ROOT': str(self.repo),
            'FIXTURE_LOG': str(self.log),
            'GIT_CONFIG_NOSYSTEM': '1',
            'GIT_CONFIG_GLOBAL': os.devnull,
            'GIT_AUTHOR_NAME': 'Fixture',
            'GIT_AUTHOR_EMAIL': 'fixture@example.invalid',
            'GIT_COMMITTER_NAME': 'Fixture',
            'GIT_COMMITTER_EMAIL': 'fixture@example.invalid',
            'PYTHONDONTWRITEBYTECODE': '1',
        }
        self.env.pop('FIXTURE_WRAPPED', None)
        recorder = self.temp / 'record.py'
        recorder.write_text(RECORD, encoding='utf-8')
        for path, name in (
            (self.temp / 'bin/python3', 'python3'),
            (self.temp / 'bin/flutter', 'flutter'),
            (self.repo / 'scripts/bump_client_version.sh', 'bump'),
            (self.repo / 'scripts/run_tests.sh', 'server'),
            (self.repo / 'scripts/run_with_test_cleanup.sh', 'cleanup'),
            (self.repo / RUNNER, 'runner'),
        ):
            python = shlex.join([sys.executable, str(recorder), name])
            self.write(path, f'#!/usr/bin/env bash\nexec {python} "$@"\n')
            path.chmod(0o755)
        stop_tool = self.temp / 'stop_tool.py'
        stop_tool.write_text(STOP_TOOL, encoding='utf-8')
        for name in STOP_TOOLS:
            path = self.temp / 'bin' / name
            python = shlex.join([sys.executable, str(stop_tool), name])
            self.write(path, f'#!/usr/bin/env bash\nexec {python} "$@"\n')
            path.chmod(0o755)
        for journey in (ROOT / CLIENT / 'integration_test').glob('*.dart'):
            self.write(f'{CLIENT}/integration_test/{journey.name}', 'void main() {}\n')
        for name in ('affected_tests.py', 'ci_select_tests.py', 'gen_test_bundles.py'):
            shutil.copy2(ROOT / 'scripts' / name, self.repo / 'scripts' / name)
        self.write('.gitignore', 'packages/*/test/_bundle/\n')
        self.write(f'{CLIENT}/pubspec.yaml', 'name: tentura\ndev_dependencies:\n  flutter_test:\n    sdk: flutter\n')
        self.write(f'{CLIENT}/env/test.env', 'FIXTURE=true\n')
        self.write(f'{CLIENT}/lib/value.dart', 'const value = 1;\n')
        self.write(f'{CLIENT}/lib/forward.dart', "export 'value.dart';\n")
        self.write('packages/server/lib/value.dart', 'const value = 1;\n')
        self.git('init', '-q', '-b', 'main')

    def write(self, path, text):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding='utf-8')

    def git(self, *args):
        return subprocess.run(
            ['git', *args], cwd=self.repo, env=self.env,
            text=True, capture_output=True, check=True, timeout=10,
        ).stdout.strip()

    def commit_fixture(self):
        # Never commit in the real checkout.
        self.git('add', '.')
        self.git('commit', '-qm', 'Fixture tree')
        return self.git('rev-parse', 'HEAD')

    def seed_shards(self, count=3):
        self.count = count
        pipeline = (ROOT / WORKFLOW).read_text(encoding='utf-8')
        self.write(WORKFLOW, re.sub(r'(CLIENT_SHARDS:\s*)\d+', rf'\g<1>{count}', pipeline))
        # Distinct weights give two tests per shard. The heavier file in
        # shard 2 imports the library indirectly, through a barrel export.
        durations = {}
        for index in range(1, count + 1):
            heavy, light = self.shard_files(index)
            durations[heavy] = 2 * count + 1 - index
            durations[light] = index
            imports = "import 'package:tentura/forward.dart';\n" if index == 2 else ''
            self.write(f'{CLIENT}/{heavy}', imports + 'void main() {}\n')
            self.write(f'{CLIENT}/{light}', 'void main() {}\n')
        self.write('scripts/ci_test_durations.json', json.dumps({'client': durations}))
        self.base = self.commit_fixture()
        self.git('update-ref', 'refs/remotes/origin/main', self.base)

    @staticmethod
    def shard_files(index):
        return [f'test/heavy_{index}_test.dart', f'test/light_{index}_test.dart']

    def touch_test(self, index):
        _, light = self.shard_files(index)
        self.write(f'{CLIENT}/{light}', 'void main() { /* changed test */ }\n')

    def invoke(self, *args, cwd='.', fail='', code=0, port='', slow=''):
        self.assertTrue(
            (ROOT / ENTRY).is_file(),
            'Missing pre-push gate: scripts/prepush_ci_check.sh must run and report the CI checks.',
        )
        self.install(ENTRY)
        if (ROOT / SMOKE).is_file():
            self.install(SMOKE)
        return self.run_command(ENTRY, args, cwd=cwd, fail=fail, code=code, port=port, slow=slow)

    def invoke_smoke(self, *, fail='', code=0, port='', slow=''):
        self.assertTrue((ROOT / SMOKE).is_file(), f'Missing browser smoke script: {SMOKE}')
        self.install(SMOKE)
        return self.run_command(SMOKE, (), fail=fail, code=code, port=port, slow=slow)

    def install(self, script):
        shutil.copy2(ROOT / script, self.repo / script)
        self.assertTrue(os.access(self.repo / script, os.X_OK), f'{script} must be executable')

    def run_command(self, script, args, *, cwd='.', fail='', code=0, port='', slow=''):
        self.log.unlink(missing_ok=True)
        env = {
            **self.env, 'FIXTURE_FAIL': fail, 'FIXTURE_EXIT': str(code),
            'FIXTURE_SLOW': slow,
        }
        report = self.temp / 'stand-in-alive.json'
        report.unlink(missing_ok=True)
        result = subprocess.run(
            [*private_network(), sys.executable, '-c', IN_NAMESPACE, port, STAND_IN,
             str(report), str(self.repo / script), *args],
            cwd=self.repo / cwd, env=env,
            text=True, capture_output=True, timeout=40,
        )
        self.calls = [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []
        self.stand_in_alive = json.loads(report.read_text()) if report.exists() else None
        return result

    def journeys(self):
        return [call['args'][-1] for call in self.calls_to('runner')]

    def assert_journey_calls(self):
        calls = self.calls_to('runner')
        self.assertTrue(4 <= len(calls) <= 8, f'Expected 4-8 journeys, got {self.calls}')
        for call in calls:
            self.assertEqual(len(call['args']), 1, 'Pass only the file, so the runner keeps its viewport')
            self.assertRegex(call['args'][0], r'^integration_test/\w+\.dart$')
            self.assertNotIn('overlapped', call, 'Journeys must run one after another')
        self.assertEqual(len(set(self.journeys())), len(calls), 'A journey is listed twice')

    def result_line(self, result, journey):
        stem = Path(journey).stem
        output = result.stdout + '\n' + result.stderr
        lines = [
            line for line in output.splitlines()
            if re.search(rf'\b{re.escape(stem)}\b', line)
            and duration_seconds(line) is not None
            and (PASSED.search(line) or FAILED.search(line))
        ]
        self.assertEqual(len(lines), 1, f'Want one result line with a duration for {stem}:\n{output}')
        return lines[0]

    def calls_to(self, name):
        return [call for call in self.calls if call['name'] == name]

    def assert_root_checks(self, base):
        for name, args in (
            ('bump', ['--check', base]),
            ('legal', ['-m', 'unittest', 'scripts.test_render_legal']),
            ('server', ['-j', '1', 'server-files', 'test/architecture']),
            ('timing', ['timing-sweep']),
        ):
            self.assertEqual(self.calls_to(name), [{'name': name, 'args': args, 'cwd': '.'}])

    def shard_label(self, index):
        return f'client-shard-{index}/{self.count}'

    def assert_shards_run(self, *indices):
        selections = self.calls_to('ci_select_tests.py')
        bundles = self.calls_to('gen_test_bundles.py')
        flutters = self.calls_to('flutter')
        self.assertEqual(len(bundles), len(indices), self.calls)
        self.assertEqual(len(flutters), len(indices), self.calls)
        shard_for_bundle = {}
        for index in indices:
            files = self.shard_files(index)
            select_args = ['test', '--shard', f'{index}/{self.count}', '--balance', 'client']
            self.assertIn(
                {'name': 'ci_select_tests.py', 'args': select_args, 'cwd': CLIENT, 'output': files},
                selections,
            )
            bundle_args = ['.', '--chunks', '2', '--balance', 'client', *files]
            shard_for_bundle[tuple(bundle_args)] = index
            matching = [call for call in bundles if call['args'] == bundle_args]
            self.assertEqual(len(matching), 1, bundles)
            bundle = matching[0]
            self.assertEqual(bundle['cwd'], CLIENT)
            self.assertEqual(len(bundle['output']), 2, bundle)

        # The generator reuses filenames on subsequent invocations, so see
        # that each run consumes its own output before the next build.
        runs = [call for call in self.calls if call['name'] in ('gen_test_bundles.py', 'flutter')]
        self.assertEqual([call['name'] for call in runs], ['gen_test_bundles.py', 'flutter'] * len(indices))
        for bundle, flutter in zip(runs[::2], runs[1::2]):
            self.assertTrue(flutter['wrapped'], flutter)
            self.assertEqual(flutter['cwd'], CLIENT)
            args = flutter['args']
            self.assertEqual(args[0], 'test')
            self.assertIn('--dart-define=ENV=test', args)
            self.assertIn('--dart-define-from-file=env/test.env', args)
            self.assertIn('--exclude-tags', args)
            self.assertEqual(args[args.index('--exclude-tags') + 1], 'pg')
            # CI writes a separate machine-readable report for each shard.
            reports = [arg.split('=', 1)[1] for arg in args if arg.startswith('--file-reporter=')]
            reports += [value for flag, value in zip(args, args[1:]) if flag == '--file-reporter']
            self.assertEqual(len(reports), 1, flutter)
            reporter, _, path = reports[0].partition(':')
            self.assertEqual(reporter, 'json', flutter)
            index = shard_for_bundle[tuple(bundle['args'])]
            self.assertEqual(Path(path).name, f'client--client-{index}.json', flutter)
            self.assertEqual([arg for arg in args if arg.endswith('_test.dart')], bundle['output'])
            self.assertEqual(flutter['entries'], bundle['output'])

    def assert_summary(self, result, *, touched=(), failed=None, code_optional=False):
        output = result.stdout + '\n' + result.stderr
        rows = summary_lines(result.stdout) or summary_lines(result.stderr)
        self.assertTrue(rows, f'Missing final check summary:\n{output}')
        shard_labels = re.findall(r'\bclient-shard-\d+/\d+\b', '\n'.join(rows))
        self.assertCountEqual(shard_labels, [self.shard_label(i) for i in range(1, self.count + 1)])
        expected = dict.fromkeys(
            ('client-version', 'legal-pages', 'server-architecture', 'timing-sweep',
             'browser-smoke'), 'PASS'
        )
        expected.update({
            self.shard_label(i): 'PASS' if i in touched else 'skipped'
            for i in range(1, self.count + 1)
        })
        if failed:
            expected[failed] = 'FAIL(?:ED)?'
        for label, status in expected.items():
            label_pattern = rf'\b{re.escape(label)}\b'
            check_rows = [line for line in rows if re.search(label_pattern, line)]
            self.assertEqual(len(check_rows), 1, (label, output))
            self.assertRegex(check_rows[0], rf'(?i)\b{status}\b')
        last = [line for line in rows if line.strip()][-1]
        fail_row = r'FAIL(?: \(\d+\))?' if code_optional else r'FAIL \(\d+\)'
        self.assertRegex(last, rf'^browser-smoke \| (?:PASS|{fail_row})$')

    def test_subdirectory_invocation_defaults_to_origin_main(self):
        self.seed_shards()
        self.touch_test(2)
        self.commit_fixture()
        result = self.invoke(cwd=f'{CLIENT}/test')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_root_checks('origin/main')
        self.assert_shards_run(2)
        self.assert_summary(result, touched=(2,))

    def test_explicit_base_selects_transitive_importer_and_runs_its_whole_shard(self):
        self.seed_shards()
        self.write(f'{CLIENT}/lib/value.dart', 'const value = 2;\n')
        head = self.commit_fixture()
        self.git('update-ref', 'refs/remotes/origin/main', head)
        result = self.invoke(self.base)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_root_checks(self.base)
        self.assert_shards_run(2)
        self.assert_summary(result, touched=(2,))

    def test_server_only_change_skips_every_client_shard(self):
        self.seed_shards()
        self.write('packages/server/lib/value.dart', 'const value = 2;\n')
        self.commit_fixture()
        result = self.invoke(self.base)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_root_checks(self.base)
        self.assert_shards_run()
        self.assert_summary(result)

    def assert_workflow_shards_run(self, count):
        self.seed_shards(count=count)
        for index in range(1, self.count + 1):
            self.touch_test(index)
        self.commit_fixture()
        result = self.invoke(self.base)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_root_checks(self.base)
        touched = tuple(range(1, self.count + 1))
        self.assert_shards_run(*touched)
        self.assertCountEqual(
            [call['args'] for call in self.calls_to('ci_select_tests.py') if '--shard' in call['args']],
            [['test', '--shard', f'{index}/{count}', '--balance', 'client'] for index in touched],
        )
        self.assert_summary(result, touched=touched)

    def test_all_touched_shards_run_ci_bundles_when_workflow_uses_four_shards(self):
        self.assert_workflow_shards_run(4)

    def test_all_touched_shards_run_ci_bundles_when_workflow_uses_two_shards(self):
        self.assert_workflow_shards_run(2)

    def test_each_failed_check_is_reported_without_suppressing_later_checks(self):
        self.seed_shards()
        touched = (1, 2, 3)
        for index in touched:
            self.touch_test(index)
        self.commit_fixture()
        for boundary, label, code in (
            ('bump', 'client-version', 1),
            ('legal', 'legal-pages', 23),
            ('flutter-shard-2', self.shard_label(2), 37),
            ('server', 'server-architecture', 41),
            ('timing', 'timing-sweep', 43),
        ):
            with self.subTest(check=label):
                result = self.invoke(self.base, fail=boundary, code=code)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assert_root_checks(self.base)
                self.assert_shards_run(*touched)
                self.assert_summary(result, touched=touched, failed=label)
                self.assert_journey_calls()
                name = rf'\b{re.escape(label)}\b'
                # One injected failure per run keeps its diagnostic unambiguous.
                # A position such as 1/3 in a shard name is not an exit code.
                self.assertRegex(result.stderr, name)
                self.assertRegex(result.stderr, rf'(?<![\w/]){code}(?![\w/])')

    def commit_one_change(self):
        self.seed_shards()
        self.touch_test(2)
        self.commit_fixture()

    def test_pre_push_passes_when_every_browser_journey_passes(self):
        self.commit_one_change()
        result = self.invoke(self.base)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_journey_calls()
        self.assert_summary(result, touched=(2,))
        names = [call['name'] for call in self.calls]
        self.assertGreater(names.index('runner'), names.index('timing'), names)

    def test_one_red_browser_journey_blocks_the_push(self):
        self.commit_one_change()
        self.invoke(self.base)
        self.assert_journey_calls()
        journeys = self.journeys()
        red = journeys[len(journeys) // 2]
        result = self.invoke(self.base, fail=f'runner:{red}', code=1)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.journeys(), journeys)
        self.assert_summary(result, touched=(2,), failed='browser-smoke')

    def test_server_on_port_2080_blocks_the_push_without_running_or_stopping_anything(self):
        self.commit_one_change()
        result = self.invoke(self.base, port='busy')
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_port_refusal(result)
        # A refused port is reported with or without an exit code.
        self.assert_summary(result, touched=(2,), failed='browser-smoke', code_optional=True)

    def assert_port_refusal(self, result):
        output = result.stdout + '\n' + result.stderr
        self.assertEqual(self.calls_to('runner'), [], output)
        self.assertEqual(self.calls_to('stopper'), [], 'The server on :2080 must not be stopped')
        self.assertIs(self.stand_in_alive, True, 'The server on :2080 was stopped')
        message = ' '.join(output.split())
        self.assertRegex(message, r'\b2080\b')
        self.assertRegex(message, r"(?i)\b(?:another|other|a different) checkout(?:'s)?\b")
        self.assertRegex(
            message,
            r'(?i)\bnot (?:been )?stopp(?:ed|ing)\b|\bdid not stop\b|\bnever stop|\bleft (?:it )?running\b',
        )
        self.assertRegex(message, r'(?i)\b(?:other|another) x86 (?:host|machine)\b')

    def test_browser_smoke_refuses_to_start_while_port_2080_answers(self):
        self.commit_one_change()
        result = self.invoke_smoke(port='busy')
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_port_refusal(result)

    def test_gate_runs_browser_smoke_once_and_last_and_reports_its_exit_code(self):
        self.commit_one_change()
        recorder = self.temp / 'record.py'
        python = shlex.join([sys.executable, str(recorder), 'smoke'])
        self.write(SMOKE, f'#!/usr/bin/env bash\nexec {python} "$@"\n')
        (self.repo / SMOKE).chmod(0o755)
        self.install(ENTRY)
        for fail, code, row in (
            ('', 0, 'browser-smoke | PASS'),
            ('smoke', 47, 'browser-smoke | FAIL (47)'),
        ):
            with self.subTest(row=row):
                result = self.run_command(ENTRY, (self.base,), fail=fail, code=code)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode == 0, code == 0, output)
                names = [call['name'] for call in self.calls]
                self.assertEqual(names.count('smoke'), 1, names)
                self.assertGreater(names.index('smoke'), names.index('timing'), names)
                rows = [line for line in summary_lines(result.stdout) if line.strip()]
                self.assertEqual(rows[-1], row, output)

    def test_green_browser_smoke_reports_each_journey_with_its_measured_duration(self):
        self.commit_one_change()
        self.invoke_smoke()
        self.assert_journey_calls()
        slow = self.journeys()[1]
        result = self.invoke_smoke(slow=slow)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_journey_calls()
        seconds, lines = {}, {}
        for journey in self.journeys():
            line = self.result_line(result, journey)
            self.assertRegex(line, PASSED)
            self.assertNotRegex(line, FAILED)
            seconds[journey], lines[journey] = duration_seconds(line), line
        # Whole minutes cannot tell a few seconds apart; finer units must.
        coarse = whole_minutes(lines[slow])
        for journey, value in seconds.items():
            if journey != slow:
                compare = self.assertLessEqual if coarse else self.assertLess
                compare(value, seconds[slow], lines)

    def assert_smoke_continues_after(self, code, *, timed_out):
        self.commit_one_change()
        self.invoke_smoke()
        self.assert_journey_calls()
        journeys = self.journeys()
        for position in (len(journeys) // 2, len(journeys) - 1):
            red = journeys[position]
            with self.subTest(red=red):
                result = self.invoke_smoke(fail=f'runner:{red}', code=code)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(self.journeys(), journeys)
                for journey in journeys:
                    line = self.result_line(result, journey)
                    if journey == red:
                        self.assertRegex(line, FAILED)
                        self.assertNotRegex(line, PASSED)
                    else:
                        self.assertRegex(line, PASSED)
                        self.assertNotRegex(line, FAILED)
                    self.assertEqual(
                        bool(TIMED_OUT.search(line)), timed_out and journey == red, line,
                    )

    def test_browser_smoke_runs_the_remaining_journeys_after_a_failed_one(self):
        self.assert_smoke_continues_after(1, timed_out=False)

    def test_browser_smoke_names_a_journey_that_hit_the_runner_time_limit(self):
        self.assert_smoke_continues_after(124, timed_out=True)

    def test_browser_smoke_lists_existing_journeys_without_skipped_cases(self):
        self.commit_one_change()
        result = self.invoke_smoke()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_journey_calls()
        for journey in self.journeys():
            with self.subTest(journey=journey):
                path = ROOT / CLIENT / journey
                self.assertTrue(path.is_file(), f'{journey} does not exist')
                self.assertNotRegex(path.read_text(encoding='utf-8'), r'\bskip\s*:|\bmarkTestSkipped\b')


class PrePushVerificationDocsTest(unittest.TestCase):
    def test_verify_tells_operators_to_run_the_gate_before_pushing_and_lists_its_checks(self):
        agents = (ROOT / 'AGENTS.md').read_text(encoding='utf-8')
        verify = re.search(r'(?ms)^## Verify\s*\n(.*?)(?=^## |\Z)', agents)
        self.assertIsNotNone(verify, 'AGENTS.md is missing its Verify section')
        # Allow either a paragraph or a list of checks next to the command.
        section = verify[1]
        offset = section.find(str(ENTRY))
        self.assertNotEqual(offset, -1, 'AGENTS.md Verify does not name the pre-push gate')
        note = section[max(0, offset - 250):offset + 650]
        self.assertRegex(note, r'(?i)before\s+(?:each\s+)?push|pre-push')
        self.assertRegex(note, r'(?i)push\s+branch|branch[^.]*\bpush\b')
        self.assertRegex(note, r'(?i)client[- ]version|bump_client_version')
        self.assertRegex(note, r'(?i)legal[- ]pages|test_render_legal')
        self.assertRegex(note, r'(?i)client[^.]*\bbundles?\b|gen_test_bundles')
        self.assertRegex(note, r'(?i)server[- ]architecture|server-files[^.]*test/architecture')
        self.assertRegex(note, r'(?i)timing-sweep')

    def assert_browser_smoke_guidance(self, text, source):
        self.assertIn(str(SMOKE), text, f'{source} does not name the browser smoke script')
        note = ' '.join(text.split())
        self.assertRegex(note, r'(?i)\b\d+(?:\.\d+)?[\s-]*(?:m|min|minutes?)\b', f'{source}: give its duration')
        self.assertRegex(note, r'(?i)\bred\b', f'{source}: say what a red run means')
        self.assertRegex(
            note,
            r"(?i)\bred\b.{0,250}\b(?:fix|rerun|re-run|do not push|don't push|never push|investigate|stop)\b",
            f'{source}: say what to do when it is red',
        )

    def test_agents_pre_push_paragraph_explains_the_browser_smoke(self):
        agents = (ROOT / 'AGENTS.md').read_text(encoding='utf-8')
        paragraphs = [
            part for part in re.split(r'\n[ \t]*\n', agents)
            if str(ENTRY) in part and re.search(r'(?i)before\s+pushing|pre-push', part)
        ]
        self.assertTrue(paragraphs, 'AGENTS.md has no pre-push paragraph')
        explaining = [part for part in paragraphs if str(SMOKE) in part]
        self.assert_browser_smoke_guidance('\n'.join(explaining or paragraphs), 'AGENTS.md')

    def test_browser_test_guide_explains_the_pre_push_smoke(self):
        guide = (ROOT / 'docs/local-integration-tests.md').read_text(encoding='utf-8')
        sections = [part for part in re.split(r'(?m)^(?=## )', guide) if str(SMOKE) in part]
        self.assert_browser_smoke_guidance('\n'.join(sections), 'docs/local-integration-tests.md')

    def test_manager_requires_the_gate_to_pass_before_pushing_to_origin_main(self):
        if not RUNBOOK.is_file():
            self.skipTest(f'External Alloy manager runbook unavailable: {RUNBOOK}')
        guide = RUNBOOK.read_text(encoding='utf-8')
        section = re.search(r'(?ms)^## Commits and pushes[ \t]*\n(.*?)(?=^## |\Z)', guide)
        self.assertIsNotNone(section, 'Manager runbook is missing its push procedure')
        procedure = section[1]
        self.assertIn(str(ENTRY), procedure, 'Manager push procedure does not name the pre-push gate')
        self.assertRegex(procedure, r'(?i)\borigin[ /]+main\b')
        # Read the instruction containing the command and its adjacent lines,
        # not an unrelated gate or the advice for recovering a failed git push.
        offset = procedure.index(str(ENTRY))
        instruction = procedure[max(0, offset - 250):offset + 550]
        self.assertRegex(instruction, r'(?i)\bbefore\s+(?:(?:any|every|each|a)\s+)?push(?:ing)?\b')
        self.assertRegex(instruction, r'(?i)\b(?:run|execute|invoke)\b')
        # Tie the fix and stop instructions to gate failure. Advice such as
        # "if the git push fails, resolve it and retry" does not qualify.
        advice = ' '.join(instruction.split())
        failure = re.search(
            r'(?i)\b(?:non[- ]zero|(?:gate|script|check|command|it)\s+fail\w*|'
            r'fail(?:ed|ing)\s+(?:gate|checks?))\b',
            advice,
        )
        self.assertIsNotNone(failure, 'Explain what to do if the pre-push check fails')
        remedy = advice[max(0, failure.start() - 55):failure.end() + 180]
        self.assertRegex(remedy, r'(?i)\b(?:fix|resolve|correct|address|repair)\b')
        self.assertRegex(
            remedy,
            r"(?i)(?:\b(?:do not|don't|never)\s+push\b|\bbefore\s+(?:re)?push(?:ing)?\b|"
            r'\buntil\b.{0,60}\b(?:pass\w*|green|zero)\b|\bonly\s+push\b)',
        )


if __name__ == '__main__':
    unittest.main()
