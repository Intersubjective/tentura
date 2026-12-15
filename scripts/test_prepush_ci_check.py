"""Exercise the pre-push command in disposable Git repositories.

Git, affected selection, balanced sharding and bundle generation are real.
Only the checks that would run other suites and the cleanup launcher are
replaced, so the fixture tests need neither Flutter nor a shared test queue.

Set TENTURA_MANAGER_PUSH_RUNBOOK to override the local Alloy manager skill path.
"""

import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
CLIENT = 'packages/client'
ENTRY = Path('scripts/prepush_ci_check.sh')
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

name, *args = sys.argv[1:]
fails = os.environ.get('FIXTURE_FAIL')
cwd = Path.cwd()
call = {'name': name, 'args': args, 'cwd': cwd.relative_to(os.environ['FIXTURE_ROOT']).as_posix()}
if name == 'server' and args == ['timing-sweep']:
    name = call['name'] = 'timing'
if name == 'python3':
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
        ):
            python = shlex.join([sys.executable, str(recorder), name])
            self.write(path, f'#!/usr/bin/env bash\nexec {python} "$@"\n')
            path.chmod(0o755)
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

    def invoke(self, *args, cwd='.', fail='', code=0):
        self.assertTrue(
            (ROOT / ENTRY).is_file(),
            'Missing pre-push gate: scripts/prepush_ci_check.sh must run and report the CI checks.',
        )
        shutil.copy2(ROOT / ENTRY, self.repo / ENTRY)
        self.assertTrue(os.access(self.repo / ENTRY, os.X_OK), f'{ENTRY} must be executable')
        self.log.unlink(missing_ok=True)
        result = subprocess.run(
            [str(self.repo / ENTRY), *args], cwd=self.repo / cwd,
            env={**self.env, 'FIXTURE_FAIL': fail, 'FIXTURE_EXIT': str(code)},
            text=True, capture_output=True, timeout=20,
        )
        self.calls = [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []
        return result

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

    def assert_summary(self, result, *, touched=(), failed=None):
        output = result.stdout + '\n' + result.stderr
        rows = summary_lines(result.stdout) or summary_lines(result.stderr)
        self.assertTrue(rows, f'Missing final check summary:\n{output}')
        shard_labels = re.findall(r'\bclient-shard-\d+/\d+\b', '\n'.join(rows))
        self.assertCountEqual(shard_labels, [self.shard_label(i) for i in range(1, self.count + 1)])
        expected = dict.fromkeys(
            ('client-version', 'legal-pages', 'server-architecture', 'timing-sweep'), 'PASS'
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
                name = rf'\b{re.escape(label)}\b'
                # One injected failure per run keeps its diagnostic unambiguous.
                # A position such as 1/3 in a shard name is not an exit code.
                self.assertRegex(result.stderr, name)
                self.assertRegex(result.stderr, rf'(?<![\w/]){code}(?![\w/])')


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
