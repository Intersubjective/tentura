import json
import os
import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = pathlib.Path(__file__).resolve().parents[1] / 'bump_client_version.sh'


class BumpClientVersionTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = pathlib.Path(self.temp.name)
        (root / 'scripts').mkdir()
        self.script = root / 'scripts' / SCRIPT.name
        shutil.copyfile(SCRIPT, self.script)
        self.pubspec = root / 'packages/client/pubspec.yaml'
        self.index = root / 'packages/client/web/index.html'
        self.index.parent.mkdir(parents=True)
        self.pubspec.write_text('name: tentura\nversion: 7.57.11+42\n')
        self.index.write_text('<script src="flutter_bootstrap.js?v=0.0.0-dev" async></script>\n')

    def run_script(self, *args):
        return subprocess.run(['bash', str(self.script), *args], cwd='/',
                              capture_output=True, text=True)

    def assert_version(self, version):
        self.assertEqual(self.pubspec.read_text(), f'name: tentura\nversion: {version}\n')
        self.assertEqual(self.index.read_text(), '<script src="flutter_bootstrap.js?v=0.0.0-dev" async></script>\n')

    def test_patch_and_repeat(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), '7.57.11 -> 7.57.12')
        self.assert_version('7.57.12')
        self.assertEqual(self.run_script().returncode, 0)
        self.assert_version('7.57.13')

    def test_set(self):
        result = self.run_script('--set', '7.60.0')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_version('7.60.0')

    def test_repeated_set_preserves_source_bytes(self):
        original = (
            b'<!doctype html>\r\n'
            b'<script src="flutter_bootstrap.js?v=0.0.0-dev" async></script>\r\n'
        )
        self.index.write_bytes(original)
        for _ in range(2):
            result = self.run_script('--set', '7.60.0')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.pubspec.read_text(), 'name: tentura\nversion: 7.60.0\n')
            self.assertEqual(self.index.read_bytes(), original)

    def test_minor(self):
        result = self.run_script('--minor')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_version('7.58.0')

    def test_mismatch_does_not_write_even_with_set(self):
        self.index.write_text('<script src="flutter_bootstrap.js?v=7.50.0"></script>\n')
        before = (self.pubspec.read_bytes(), self.index.read_bytes())
        result = self.run_script('--set', '7.60.0')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('mismatch', result.stderr.lower())
        self.assertEqual(before, (self.pubspec.read_bytes(), self.index.read_bytes()))

    def test_invalid_arguments_do_not_write(self):
        for args in [('--set',), ('--set', '7.60'), ('--set', '7.60.0+1'),
                     ('--minor', '--set', '7.60.0'), ('--unknown',)]:
            with self.subTest(args=args):
                before = (self.pubspec.read_bytes(), self.index.read_bytes())
                self.assertNotEqual(self.run_script(*args).returncode, 0)
                self.assertEqual(before, (self.pubspec.read_bytes(), self.index.read_bytes()))


class PushClientVersionTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='tentura-client-push-')
        self.addCleanup(temp.cleanup)
        self.root = pathlib.Path(temp.name)
        self.env = {
            **os.environ,
            'GIT_CONFIG_NOSYSTEM': '1',
            'GIT_CONFIG_GLOBAL': os.devnull,
            'GIT_AUTHOR_NAME': 'Fixture',
            'GIT_AUTHOR_EMAIL': 'fixture@example.invalid',
            'GIT_COMMITTER_NAME': 'Fixture',
            'GIT_COMMITTER_EMAIL': 'fixture@example.invalid',
        }
        self.pubspec = 'packages/client/pubspec.yaml'
        self.index = 'packages/client/web/index.html'
        self.manifest = 'packages/client/web/manifest.json'
        self.write(f'scripts/{SCRIPT.name}', SCRIPT.read_text())
        self.git('init', '-q')
        self.commit('Tree before the client package existed')
        self.base_without_client = self.git('rev-parse', 'HEAD').strip()
        self.write(self.pubspec, 'name: tentura\nversion: 7.57.11+42\n')
        self.write(self.index, '<script src="flutter_bootstrap.js?v=0.0.0-dev"></script>\r\n')
        self.write(self.manifest, '{"name": "Tentura"}\r\n')
        self.write('.env.example', '# MIN_CLIENT_VERSION=7.57.0\n')
        self.write('packages/server/lib/env.dart', "const kDefaultMinClientVersion = '7.57.0';\n")
        self.commit('Released client')
        self.base = self.git('rev-parse', 'HEAD').strip()

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(text.encode())

    def git(self, *args):
        return subprocess.run(['git', *args], cwd=self.root, env=self.env,
                              capture_output=True, text=True, timeout=10, check=True).stdout

    def commit(self, message):
        self.git('add', '.')
        self.git('commit', '-qm', message)

    def client_change(self, number):
        self.write('packages/client/lib/value.dart', f'const value = {number};\n')
        self.commit(f'Client change {number}')

    def run_script(self, mode, base):
        return subprocess.run(['bash', f'scripts/{SCRIPT.name}', mode, base],
                              cwd=self.root, env=self.env, capture_output=True,
                              text=True, timeout=10)

    def snapshot(self):
        return {
            str(path.relative_to(self.root)): path.read_bytes()
            for path in self.root.rglob('*')
            if path.is_file() and '.git' not in path.relative_to(self.root).parts
        }

    def assert_patch_bump(self, result):
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), '7.57.11 -> 7.57.12')
        self.assertEqual((self.root / self.pubspec).read_bytes(),
                         b'name: tentura\nversion: 7.57.12\n')

    def test_push_bumps_the_base_patch_and_drops_build_metadata(self):
        self.assert_patch_bump(self.run_script('--push', self.base))

    def test_push_bumps_a_batch_once_and_rerunning_preserves_its_bytes(self):
        for number in range(1, 4):
            self.client_change(number)
        self.assert_patch_bump(self.run_script('--push', self.base))
        before = self.snapshot()
        for committed in (False, True):
            with self.subTest(committed=committed):
                if committed:
                    self.commit('Record the batch version')
                result = self.run_script('--push', self.base)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), '7.57.12')
                self.assertEqual(self.snapshot(), before)

    def test_push_preserves_the_web_sources_and_server_floor(self):
        self.client_change(1)
        expected = self.snapshot()
        expected[self.pubspec] = b'name: tentura\nversion: 7.57.12\n'
        self.assert_patch_bump(self.run_script('--push', self.base))
        after = self.snapshot()
        self.assertEqual(after, expected)
        self.assertIn(b'flutter_bootstrap.js?v=0.0.0-dev', after[self.index])
        self.assertNotIn('version', json.loads(after[self.manifest]))

    def test_push_rejects_a_stamped_source_bootstrap_without_writing(self):
        self.write(self.index, '<script src="flutter_bootstrap.js?v=7.50.0"></script>\n')
        before = self.snapshot()
        result = self.run_script('--push', self.base)
        self.assertEqual(self.snapshot(), before)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('mismatch', result.stderr.lower())

    def test_push_rejects_an_unusable_base_without_writing(self):
        for base in ('no-such-ref', self.base_without_client):
            with self.subTest(base=base):
                before = self.snapshot()
                result = self.run_script('--push', base)
                self.assertEqual(self.snapshot(), before)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('bump_client_version:', result.stderr)
                # Reject the base, not the invocation syntax.
                self.assertNotIn('usage:', result.stderr.lower())

    def test_check_rejects_an_unbumped_client_change_then_accepts_the_bump(self):
        self.client_change(1)
        before = self.snapshot()
        result = self.run_script('--check', self.base)
        self.assertEqual(self.snapshot(), before)
        self.assertNotEqual(result.returncode, 0)
        self.assertGreaterEqual(len(re.findall(r'(?<![\d.])7\.57\.11(?![\d.])', result.stderr)),
                                2, result.stderr)
        self.assert_patch_bump(self.run_script('--push', self.base))
        bumped = self.snapshot()
        result = self.run_script('--check', self.base)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.snapshot(), bumped)

    def test_check_rejects_a_client_version_below_the_base(self):
        self.write(self.pubspec, 'name: tentura\nversion: 7.57.10\n')
        self.commit('Client with an older version')
        result = self.run_script('--check', self.base)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('7.57.10', result.stderr)
        self.assertIn('7.57.11', result.stderr)

    def test_check_accepts_a_batch_without_client_changes(self):
        self.write('packages/server/lib/value.dart', 'const value = 2;\n')
        self.commit('Server change only')
        before = self.snapshot()
        result = self.run_script('--check', self.base)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.snapshot(), before)


if __name__ == '__main__':
    unittest.main()
