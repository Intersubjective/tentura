"""Landing gate outcomes and operator-visible diagnostics for failed test files."""

import shutil
import tempfile
import unittest
from pathlib import Path

if __package__:
    from .test_support.gate_retry import run_gate
else:
    from test_support.gate_retry import run_gate


ROOT = Path(__file__).resolve().parents[1]
A, B, C = (f"test/{name}_test.dart" for name in "abc")
MARKER = "[run-tests] flaky (passed on retry): "


class ServerUnitRetryTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-unit-retry-")
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        scripts = self.repo / "scripts"
        scripts.mkdir()
        for name in ("run_tests.sh", "test_tags.py", "ci_select_tests.py"):
            shutil.copy2(ROOT / "scripts" / name, scripts / name)
        self.server = self.repo / "packages/server"
        (self.server / "test").mkdir(parents=True)
        for path in (A, B):
            (self.server / path).write_text("void main() {}\n")

    def test_successful_retry_passes_without_repeating_passing_files(self):
        result, calls = run_gate(self.repo, "server-unit", {B: "once"})
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(calls, [[A, B], [B]], result.stdout)

    def test_only_the_failed_file_runs_again_across_chunks(self):
        result, calls = run_gate(self.repo, "server-unit", {B: "once"}, chunk=1)
        self.assertEqual(calls, [[A], [B], [B]], result.stdout)
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_retry_collects_load_and_test_failures_from_separate_chunks(self):
        (self.server / C).write_text("void main() {}\n")
        result, calls = run_gate(
            self.repo, "server-unit", {A: "load_once", C: "once"}, chunk=1
        )
        self.assertEqual(calls[:3], [[A], [B], [C]], result.stdout)
        self.assertEqual(len(calls), 4, result.stdout)
        self.assertCountEqual(calls[3], [A, C], result.stdout)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn(
            f"00:01 +0 ~1 -1: {A}: loading {A} [E]", result.stdout.splitlines()
        )
        self.assertCountEqual(
            [line for line in result.stdout.splitlines() if line.startswith(MARKER)],
            [MARKER + A, MARKER + C],
        )

    def test_only_recovered_runs_add_a_flake_marker_to_the_original_failure(self):
        clean, calls = run_gate(self.repo, "server-unit", {})
        self.assertEqual(clean.returncode, 0, clean.stdout)
        self.assertEqual(calls, [[A, B]], clean.stdout)
        self.assertNotIn("flaky (passed on retry)", clean.stdout)

        recovered, calls = run_gate(self.repo, "server-unit", {B: "once"})
        lines = recovered.stdout.splitlines()
        self.assertIn(f"00:01 +0 -1: {B}: flips [E]", lines)
        self.assertEqual(
            [line for line in lines if "flaky (passed on retry)" in line],
            [MARKER + B],
            recovered.stdout,
        )
        self.assertEqual(calls, [[A, B], [B]], recovered.stdout)
        self.assertEqual(recovered.returncode, 0, recovered.stdout)

    def test_persistent_failures_get_one_retry_only_when_a_file_is_named(self):
        unnamed, calls = run_gate(self.repo, "server-unit", {B: "unnamed"})
        self.assertIn("Some tests failed.", unnamed.stdout)
        self.assertNotEqual(unnamed.returncode, 0, unnamed.stdout)
        self.assertEqual(calls, [[A, B]], unnamed.stdout)
        self.assertNotIn("flaky (passed on retry)", unnamed.stdout)

        timed_out, calls = run_gate(self.repo, "server-unit", {}, wrapper_timeout=True)
        status = self.repo / "scripts/wrapper-status"
        self.assertTrue(status.is_file(), timed_out.stdout)
        self.assertEqual(status.read_text().splitlines(), ["124"], timed_out.stdout)
        self.assertNotIn("[E]", timed_out.stdout)
        self.assertNotEqual(timed_out.returncode, 0, timed_out.stdout)
        self.assertEqual(calls, [[A, B]], timed_out.stdout)
        self.assertNotIn("flaky (passed on retry)", timed_out.stdout)

        named, calls = run_gate(self.repo, "server-unit", {B: "always"})
        self.assertNotEqual(named.returncode, 0, named.stdout)
        self.assertEqual(calls, [[A, B], [B]], named.stdout)
        self.assertIn(f"00:02 +0 -1: {B}: still fails [E]", named.stdout.splitlines())
        self.assertNotIn("flaky (passed on retry)", named.stdout)

    def test_mixed_retry_fails_the_gate_and_reports_only_the_recovered_file(self):
        (self.server / C).write_text("void main() {}\n")
        result, calls = run_gate(self.repo, "server-unit", {B: "always", C: "once"})
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(len(calls), 2, result.stdout)
        self.assertCountEqual(calls[0], [A, B, C])
        self.assertCountEqual(calls[1], [B, C])
        lines = result.stdout.splitlines()
        self.assertIn(f"00:02 +0 -1: {B}: still fails [E]", lines)
        self.assertEqual(
            [line for line in lines if "flaky (passed on retry)" in line],
            [MARKER + C],
            result.stdout,
        )


class GateRetryDocumentationTest(unittest.TestCase):
    def test_operator_guide_explains_retry_scope_gate_result_and_flake_marker(self):
        guide = " ".join(
            (ROOT / "docs/testing-resource-profile.md").read_text().split()
        )
        self.assertTrue(
            MARKER + "<file>" in guide, f"Document the marker: {MARKER}<file>"
        )
        # Check the retry guidance near the marker, not the general profile table.
        offset = guide.index(MARKER)
        policy = guide[max(0, offset - 800) : offset + 800].replace("`", "").lower()
        for profile in ("server-affected", "server-unit", "client-affected"):
            self.assertIn(profile, policy)
        self.assertRegex(policy, r"\bonly\b.{0,60}\bfail(?:ing|ed) (?:test )?files\b")
        self.assertRegex(policy, r"\bonce\b|\bone (?:re-?run|retry)\b")
        self.assertRegex(
            policy, r"\bgate (?:passes|succeeds|goes green)\b|\bpasses the gate\b"
        )


if __name__ == "__main__":
    unittest.main()
