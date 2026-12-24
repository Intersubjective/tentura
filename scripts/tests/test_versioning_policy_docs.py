"""Guard the release instructions read by bead authors and the CI entry point."""

import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
NO_BEAD_BUMP = (
    r"\bbeads?\b[^.!?]{0,100}\b(?:(?:(?:must|do|should) not|don't|never)"
    r"\s+(?:bump|change|edit|touch)|(?:leave|keep)\b[^!?]{0,100}\b(?:untouched|unchanged))"
    r"|\bno\b[^.!?]{0,80}\b(?:version changes?|version bumps?)\b[^.!?]{0,80}\bper[- ]bead\b"
)
PUSH_TIME = r'\bpush[- ]time\b|\b(?:at|on|during|before) (?:the |each )?push\b'
ONE_BUMP = r'\b(?:once|(?:one|a single) (?:patch )?bump)\b'
CI_SCRIPT = re.compile(
    r'^\s*(?:(?:- )?run:\s*)?python(?:3(?:\.\d+)?)?\s+[^#\n]*'
    r'\bscripts/tests/test_bump_client_version\.py\b',
    re.MULTILINE,
)

SERVER_FLOOR_SUITES = {
    'test/client_release_alignment_test.dart',
    'test/client_release_configuration_test.dart',
    'test/client_release_cutover_test.dart',
    'test/client_release_version_agreement_test.dart',
    'test/client_version_trackers_agreement_test.dart',
    'test/compatible_client_release_checks_test.dart',
    'test/constellation_protocol_release_version_test.dart',
    'test/coordinated_client_release_test.dart',
    'test/min_client_version_gate_test.dart',
}
WEBSOCKET_FLOOR_SUITE = 'test/api/controllers/websocket/websocket_client_version_floor_pg_test.dart'

# Scan worker-facing prose or commands, not mere references to the push script.
BEAD_BUMP_INSTRUCTION = re.compile(
    r"\b(?:must include|require(?:s)?) (?:a )?(?:semver |version )?bump\b"
    r"|\bstill bump themselves\b"
    r"|\b(?:bump|increment|raise|update) (?:the )?(?:client (?:patch )?version|(?:packages/client/)?pubspec\.yaml)\b"
    r"|\b(?:run|execute|bash) (?:\./)?(?:scripts/)?bump_client_version\.sh\b"
    r"|(?:^|[-{,]\s*)cmd:\s*[\"']?(?:\./)?scripts/bump_client_version\.sh\b",
    re.IGNORECASE,
)
NO_BUMP_DIRECTIVE = re.compile(
    r"\b(?:do not|must not|should not|don't|never|instead of)\s*$",
    re.IGNORECASE,
)


def briefing_sources():
    # AGENTS.md is loaded into each Freehand worker session and is referenced
    # by the product designer. These two inputs always live in Tentura.
    yield ROOT / 'AGENTS.md'
    yield ROOT / '.cursor/rules/versioning.mdc'
    for directory in (ROOT / '.alloy/recipes', ROOT / '.alloy/templates'):
        yield from sorted(path for path in directory.rglob('*')
                          if path.suffix in {'.yaml', '.yml', '.md', '.txt', '.j2'})

    # Manager-side sources are not published with Tentura. Use the actual
    # installed sources wherever present, without requiring them in GitHub CI.
    manager = Path(os.environ.get('TENTURA_MANAGER_CTL', ROOT.parent / 'manager-ctl'))
    alloy = Path(os.environ.get('TENTURA_ALLOY_SOURCE', ROOT.parent / 'alloy'))
    for path in (
        manager / 'recipes-gen/gen_recipes.py',
        Path.home() / '.claude/skills/alloy-product-designer/SKILL.md',
        alloy / 'docs/agent-skills/alloy-product-designer/SKILL.md',
        alloy / 'src/alloy/recipes/role_prompts.py',
        alloy / 'src/alloy/prompts.py',
    ):
        if path.is_file():
            yield path
    yield from sorted((alloy / 'src/alloy/recipes').glob('*.yaml'))


def selected_entries(script, *args):
    result = subprocess.run(
        [sys.executable, str(ROOT / 'scripts' / script), *args],
        cwd=ROOT / 'packages/server', text=True, capture_output=True,
        check=True, timeout=20,
    )
    return set(result.stdout.splitlines())


class VersioningPolicyDocsTest(unittest.TestCase):
    def test_versioning_rule_includes_alloy_beads_in_the_push_time_policy(self):
        rules = (ROOT / '.cursor/rules/versioning.mdc').read_text()
        self.assertNotIn('still bump themselves', rules)
        self.assertNotIn('Do not merge client feature/fix work without bumping', rules)
        prose = ' '.join(rules.replace('**', '').lower().split())
        self.assertNotIn('must include a semver bump', prose)
        self.assertRegex(prose, NO_BEAD_BUMP)
        self.assertIn('alloy beads', rules.lower())
        self.assertIn('packages/client/pubspec.yaml', rules)
        self.assertIn('scripts/bump_client_version.sh', rules)
        self.assertRegex(rules.lower(), PUSH_TIME)
        self.assertRegex(rules.lower(), ONE_BUMP)

    def test_agent_invariant_leaves_the_client_version_for_push_time(self):
        agents = (ROOT / 'AGENTS.md').read_text()
        invariant = next(line for line in agents.splitlines()
                         if 'Client versioning + gate' in line)
        self.assertNotIn('user-visible client changes require a semver bump', invariant.lower())
        self.assertRegex(invariant.lower(), NO_BEAD_BUMP)
        self.assertIn('scripts/bump_client_version.sh', invariant)
        self.assertRegex(invariant.lower(), PUSH_TIME)
        self.assertRegex(invariant.lower(), ONE_BUMP)

    def test_bead_briefs_and_recipes_do_not_request_client_version_bumps(self):
        violations = []
        for path in dict.fromkeys(source.resolve() for source in briefing_sources()):
            for number, line in enumerate(path.read_text().splitlines(), 1):
                # Preserve the policy's negative instructions, such as "do not
                # bump the client version", and its reference to the push script.
                prose = re.sub(r'[`*]', '', line).strip()
                for match in BEAD_BUMP_INSTRUCTION.finditer(prose):
                    if NO_BUMP_DIRECTIVE.search(prose[:match.start()]):
                        continue
                    violations.append(f'{path}:{number}: {match[0]}')
        self.assertEqual(violations, [], 'Per-bead bump instructions:\n' + '\n'.join(violations))

    def ci_case(self, workflow, target):
        branch = re.search(rf'^ *{target}\) *\n(.*?)^ *;;', workflow, re.M | re.S)
        self.assertIsNotNone(branch, f'Missing CI test case: {target}')
        return branch[1]

    def test_ci_keeps_the_client_version_floor_checks_and_runs_the_script_tests(self):
        workflow = (ROOT / '.github/workflows/pipeline.yml').read_text()
        # The floor files were selected implicitly at the bead base, not named
        # in the YAML. Guard the active commands in both server modes, then
        # check what those selectors actually include.
        server = self.ci_case(workflow, 'server')
        modes = re.split(r'^ *else *$', server, maxsplit=1, flags=re.MULTILINE)
        self.assertEqual(len(modes), 2, 'The server case must cover both CI selections.')
        if_full, filtered = modes
        self.assertIn('if [ "$SERVER_MODE" = full ]; then', if_full)
        self.assertRegex(if_full, r'(?m)^\s*entrypoints=\$\(python3 ../../scripts/gen_test_bundles\.py \. --chunks \d+\)\s*$')
        self.assertRegex(if_full, r'(?m)^\s*dart test --exclude-tags pg,toolchain,web-build \$entrypoints\s*$')
        self.assertRegex(filtered, r'(?m)^\s*repo_files=\$\(python3 ../../scripts/ci_select_tests\.py test --tag repo-files\)\s*$')
        self.assertRegex(filtered, r'(?m)^\s*allow_empty dart test --tags repo-files --exclude-tags pg,toolchain,web-build \$repo_files\s*$')
        self.assertLessEqual(
            SERVER_FLOOR_SUITES,
            selected_entries('ci_select_tests.py', 'test', '--tag', 'repo-files'),
        )
        with tempfile.TemporaryDirectory() as output:
            entries = selected_entries('gen_test_bundles.py', '.', '--output-dir', output)
            for bundle in Path(output).glob('bundle_*_test.dart'):
                if str(bundle) in entries:
                    entries.update(re.findall(r"(?m)^  group\('(test/[^']+)'", bundle.read_text()))
            self.assertLessEqual(
                SERVER_FLOOR_SUITES | {'test/release_assertion_discovery_test.dart'}, entries,
            )

        pg = self.ci_case(workflow, 'pg')
        self.assertRegex(pg, r'(?m)^\s*pg_files=\$\(python3 ../../scripts/ci_select_tests\.py test --tag pg ')
        self.assertRegex(pg, r'(?m)^\s*TENTURA_TEST_PG_POOL_SIZE=1 allow_empty dart test --tags pg .*--exclude-tags mr,multi-connection')
        self.assertRegex(pg, r'(?m)^\s*--file-reporter "json:\$reports/pg--\$SHARD_NAME\.json" \$pg_files\s*$')
        self.assertIn(WEBSOCKET_FLOOR_SUITE, selected_entries('ci_select_tests.py', 'test', '--tag', 'pg'))

        self.assertRegex(
            workflow, CI_SCRIPT,
            'The CI workflow must execute scripts/tests/test_bump_client_version.py.',
        )


if __name__ == '__main__':
    unittest.main()
