"""Client profiles execute every selected test with its required input runner."""

import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

if __package__:
    from .test_support.gate_retry import run_gate
else:
    from test_support.gate_retry import run_gate


ROOT = Path(__file__).resolve().parents[1]
NATIVE = "test/features/constellation/constellation_overlapping_dot_browser_touch_test.dart"
RUNNER = "test/support/browser/run_overlapping_dot_touch.mjs"
VM = "test/features/constellation/constellation_low_zoom_hit_target_test.dart"
AUDIT = "test/l10n/badge_localization_cleanup_test.dart"
DI_CODEGEN = "test/app/di/posts_dependency_codegen_test.dart"
# flutter test -j N --no-pub --dart-define=... --dart-define-from-file=...
# -x timing: what follows is the caller's options and test paths.
ARGS = 9


class ClientRunnerRoutingTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-client-routing-")
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        (self.repo / "scripts").mkdir()
        (self.repo / "packages/client").mkdir(parents=True)
        shutil.copy2(ROOT / "scripts/run_tests.sh", self.repo / "scripts/run_tests.sh")
        shutil.copy2(ROOT / "scripts/test_tags.py", self.repo / "scripts/test_tags.py")
        shutil.copy2(ROOT / "scripts/affected_tests.py", self.repo / "scripts/affected_tests.py")
        self.write("scripts/run_with_test_cleanup.sh", """#!/bin/bash
while [[ "$1" != -- ]]; do shift; done
shift
exec "$@"
""")
        for executable, variable in (
            ("flutter", "VM_EXIT"), ("node", "BROWSER_EXIT"), ("dart", "CODEGEN_EXIT"),
        ):
            self.write(f"bin/{executable}", f"""#!/usr/bin/env python3
import json, os, sys
with open(os.environ['CALLS'], 'a') as stream:
    stream.write(json.dumps([{executable!r}, *sys.argv[1:]]) + '\\n')
status = os.environ.get({variable!r}, '0')
if {AUDIT!r} in sys.argv[1:]:
    status = os.environ.get('AUDIT_EXIT', status)
raise SystemExit(int(status))
""")
        # Simulate only the changed browser test; no disposable Git commits.
        self.write("bin/git", f"""#!/bin/sh
if [ "$1" = diff ]; then
  printf '%s\\n' 'packages/client/{NATIVE}'
fi
""")
        self.write(f"packages/client/{NATIVE}", "@TestOn('browser')\nlibrary;\n")
        self.write(f"packages/client/{VM}", "library;\n")
        self.calls_path = self.repo / "calls.jsonl"
        self.calls_path.touch()

    def write(self, path, contents):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(contents)
        target.chmod(0o755)

    def invoke(self, profile, *files, **environment):
        result = subprocess.run(
            ["bash", str(self.repo / "scripts/run_tests.sh"), profile, *files],
            cwd=self.repo,
            env={
                **{k: v for k, v in os.environ.items() if k != "ALLOY_REFUSE_BROWSER"},
                "PATH": f"{self.repo / 'bin'}:{os.environ['PATH']}",
                "CALLS": str(self.calls_path),
                **environment,
            },
            text=True, capture_output=True, timeout=15,
        )
        calls = [json.loads(line) for line in self.calls_path.read_text().splitlines()]
        return result, calls

    def test_client_affected_retries_only_the_failed_flutter_file(self):
        a, b = "test/a_test.dart", "test/b_test.dart"
        self.write("bin/git", '#!/bin/sh\nif [ "$1" = diff ]; then echo packages/client/lib/shared.dart; fi\n')
        self.write("packages/client/lib/shared.dart", "library;\n")
        for path in (a, b):
            self.write(f"packages/client/{path}", "import 'package:tentura/shared.dart';\n")
        result, calls = run_gate(self.repo, "client-affected", {b: "once"}, full_commands=True)
        self.assertTrue(calls, result.stdout)
        self.assertEqual(calls[0][:2], ["flutter", "test"], calls)
        self.assertEqual([arg for arg in calls[0] if arg.endswith("_test.dart")], [a, b], calls)
        self.assertIn(f"00:01 +0 -1: {b}: flips [E]", result.stdout.splitlines())
        self.assertEqual(len(calls), 2, result.stdout)
        self.assertEqual(calls[1][:2], ["flutter", "test"], calls)
        self.assertEqual([arg for arg in calls[1] if arg.endswith("_test.dart")], [b], calls)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(result.stdout.splitlines().count(
            f"[run-tests] flaky (passed on retry): {b}"), 1, result.stdout)

    def test_affected_browser_test_executes_native_runner(self):
        result, calls = self.invoke("client-affected")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, [["node", RUNNER]])

    def test_mixed_selection_executes_vm_and_native_tests(self):
        result, calls = self.invoke("client-files", VM, NATIVE)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 2, calls)
        self.assertEqual(calls[0][0], "flutter")
        self.assertIn(VM, calls[0])
        self.assertNotIn(NATIVE, calls[0])
        self.assertEqual(calls[1], ["node", RUNNER])

    def test_repo_relative_selection_reaches_the_same_runners(self):
        result, calls = self.invoke(
            "client-files", f"packages/client/{VM}", f"packages/client/{NATIVE}"
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 2, calls)
        self.assertEqual(calls[0][0], "flutter")
        self.assertEqual(calls[0][7:ARGS], ["-x", "timing"])
        self.assertEqual(calls[0][ARGS:], [VM])
        self.assertEqual(calls[1], ["node", RUNNER])

    def test_vm_failure_does_not_omit_native_test_and_fails_profile(self):
        result, calls = self.invoke("client-files", VM, NATIVE, VM_EXIT="17")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([call[0] for call in calls], ["flutter", "node"])

    def test_plain_name_filter_reaches_flutter(self):
        result, calls = self.invoke("client-files", "--plain-name", "some test", VM)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 1, calls)
        self.assertEqual(calls[0][0], "flutter")
        self.assertEqual(calls[0][-3:], ["--plain-name", "some test", VM])

    def test_affected_runs_localization_audit_outside_parallel_vm_batch(self):
        self.write(f"packages/client/{AUDIT}", "library;\n")
        self.write("bin/git", f"""#!/bin/sh
if [ "$1" = diff ]; then
  printf '%s\\n' 'packages/client/{AUDIT}' 'packages/client/{VM}'
fi
""")
        result, calls = self.invoke("client-affected")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([call[ARGS:] for call in calls], [[AUDIT], [VM]])

    def test_audit_failure_does_not_omit_other_vm_tests(self):
        self.write(f"packages/client/{AUDIT}", "library;\n")
        result, calls = self.invoke("client-files", AUDIT, VM, AUDIT_EXIT="17")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([call[ARGS:] for call in calls], [[AUDIT], [VM]])

    def test_audit_selection_is_not_split_with_a_name_filter(self):
        self.write(f"packages/client/{AUDIT}", "library;\n")
        result, calls = self.invoke("client-files", AUDIT, VM, "--plain-name", "some test")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 1, calls)
        self.assertEqual(calls[0][ARGS:], ["--plain-name", "some test", AUDIT, VM])

    def test_native_failure_fails_profile(self):
        result, calls = self.invoke("client-files", NATIVE, BROWSER_EXIT="23")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, [["node", RUNNER]])

    def test_regenerates_client_outputs_before_loading_the_di_codegen_test(self):
        self.write(f"packages/client/{DI_CODEGEN}", "library;\n")
        for profile, files in (("client-files", [DI_CODEGEN, VM]), ("client-all", [])):
            with self.subTest(profile=profile):
                self.calls_path.write_text("")
                result, calls = self.invoke(profile, *files)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(calls[0], ["dart", "run", "build_runner", "build", "-d"])
                self.assertEqual(calls[1][:2], ["flutter", "test"])
                self.assertIn(DI_CODEGEN, calls[1])
                self.assertIn(VM, calls[1])

    def test_codegen_failure_stops_the_client_test_run(self):
        self.write(f"packages/client/{DI_CODEGEN}", "library;\n")
        result, calls = self.invoke("client-files", DI_CODEGEN, VM, CODEGEN_EXIT="17")
        self.assertEqual(result.returncode, 17, result.stderr)
        self.assertEqual(calls, [["dart", "run", "build_runner", "build", "-d"]])

    def test_complete_client_profile_includes_native_test(self):
        result, calls = self.invoke("client-all")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([call[0] for call in calls], ["flutter", "node"])

    def test_directory_selection_includes_native_test(self):
        result, calls = self.invoke("client-files", "test/features/constellation")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([call[0] for call in calls], ["flutter", "node"])

    def test_directory_selection_requires_an_existing_path_and_expands_sorted_test_files(self):
        directory = "test/selected"
        missing, calls = self.invoke("client-files", directory)
        self.assertEqual(missing.returncode, 2, missing.stderr)
        self.assertIn(f"malformed command: test path not found: {directory}\n", missing.stderr)
        self.assertEqual(calls, [])

        first = f"{directory}/a_test.dart"
        nested = f"{directory}/nested/deeper/b_test.dart"
        last = f"{directory}/z_test.dart"
        for path in (last, nested, f"{directory}/nested/helper.dart", first):
            self.write(f"packages/client/{path}", "library;\n")

        result, calls = self.invoke("client-files", directory)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 1, calls)
        flutter = calls[0]
        self.assertEqual(flutter[:2], ["flutter", "test"])
        self.assertEqual(flutter[4], "--no-pub")
        self.assertEqual(flutter[ARGS:], [first, nested, last])

    def test_directory_selection_routes_vm_and_native_browser_files_separately(self):
        result, calls = self.invoke("client-files", "test/features/constellation")
        self.assertEqual(result.returncode, 0, result.stderr)
        node_calls = [call for call in calls if call[0] == "node"]
        self.assertEqual(node_calls, [["node", RUNNER]])
        self.assertEqual(len(calls), 2, calls)
        flutter = calls[0]
        self.assertEqual(flutter[:2], ["flutter", "test"])
        self.assertEqual(flutter[4], "--no-pub")
        self.assertEqual(flutter[ARGS:], [VM])

    # --- ALLOY_REFUSE_BROWSER: browser/native runs are refused for bead gates ---

    REFUSED = f"BROWSER-REFUSED: {NATIVE}"

    def refused_lines(self, result):
        return [l for l in result.stderr.splitlines() if l.startswith("BROWSER-REFUSED")]

    def test_refusing_run_drops_native_test_from_client_files_without_arguments(self):
        result, calls = self.invoke("client-files", ALLOY_REFUSE_BROWSER="1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([c[0] for c in calls], ["flutter"], calls)
        self.assertNotIn(NATIVE, calls[0])
        self.assertEqual(self.refused_lines(result), [self.REFUSED], result.stderr)

    def test_refusing_run_drops_native_test_after_directory_expansion(self):
        for directory in (
            "test/features/constellation/.",
            "packages/client/test/features/constellation/.",
        ):
            with self.subTest(directory=directory):
                self.calls_path.write_text("")
                result, calls = self.invoke(
                    "client-files", directory, ALLOY_REFUSE_BROWSER="1")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual([c[0] for c in calls], ["flutter"], calls)
                self.assertEqual(calls[0][ARGS:], [VM])
                self.assertEqual(self.refused_lines(result), [self.REFUSED], result.stderr)

    def test_refusing_run_keeps_evidence_line_when_other_files_remain(self):
        result, _ = self.invoke(
            "client-files", "test/features/constellation/.", ALLOY_REFUSE_BROWSER="1")
        evidence = [
            l for l in result.stderr.splitlines()
            if re.fullmatch(r"ALLOY_EVIDENCE component=client-files executed=[0-9]+", l)
        ]
        self.assertEqual(len(evidence), 1, result.stderr)
        self.assertEqual(self.refused_lines(result), [self.REFUSED], result.stderr)

    def test_refusing_run_drops_native_test_from_explicit_mixed_selection(self):
        for vm, native in ((VM, NATIVE), (f"packages/client/{VM}", f"packages/client/{NATIVE}")):
            with self.subTest(vm=vm):
                self.calls_path.write_text("")
                result, calls = self.invoke(
                    "client-files", vm, native, ALLOY_REFUSE_BROWSER="1")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual([c[0] for c in calls], ["flutter"], calls)
                self.assertEqual(calls[0][ARGS:], [VM])
                self.assertEqual(self.refused_lines(result), [self.REFUSED], result.stderr)

    def test_refusing_run_fails_when_only_the_native_test_is_selected(self):
        result, calls = self.invoke("client-files", NATIVE, ALLOY_REFUSE_BROWSER="1")
        self.assertEqual(calls, [])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(self.REFUSED, result.stderr.splitlines())
        self.assertIn("no test", result.stderr.lower())

    def test_refusing_affected_run_fails_when_only_the_native_test_is_selected(self):
        result, calls = self.invoke("client-affected", ALLOY_REFUSE_BROWSER="1")
        self.assertEqual(calls, [])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(self.REFUSED, result.stderr.splitlines())

    def test_refusing_affected_run_keeps_the_vm_test_of_a_mixed_selection(self):
        self.write("bin/git", f"""#!/bin/sh
if [ "$1" = diff ]; then
  printf '%s\\n' 'packages/client/{NATIVE}' 'packages/client/{VM}'
fi
""")
        result, calls = self.invoke("client-affected", ALLOY_REFUSE_BROWSER="1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([c[0] for c in calls], ["flutter"], calls)
        self.assertEqual(calls[0][ARGS:], [VM])
        self.assertEqual(self.refused_lines(result), [self.REFUSED], result.stderr)

    def test_refusing_complete_client_profile_skips_native_test(self):
        result, calls = self.invoke("client-all", ALLOY_REFUSE_BROWSER="1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([c[0] for c in calls], ["flutter"], calls)
        self.assertEqual(self.refused_lines(result), [self.REFUSED], result.stderr)

    def test_refusing_run_rejects_a_caller_supplied_chrome_platform(self):
        for option in (["--platform", "chrome"], ["-p", "chrome"]):
            with self.subTest(option=option):
                self.calls_path.write_text("")
                result, calls = self.invoke(
                    "client-files", *option, VM, ALLOY_REFUSE_BROWSER="1")
                self.assertEqual(calls, [])
                self.assertNotEqual(result.returncode, 0)
                refusal = [l for l in result.stderr.splitlines()
                           if "refus" in l.lower() and option[0] in l]
                self.assertTrue(refusal, result.stderr)

    def test_refusing_timing_sweep_skips_the_chrome_batch_and_runs_vm_suites(self):
        self.write("packages/client/test/t/a_test.dart", "@Tags(['timing'])\nlibrary;\n")
        self.write("packages/client/test/t/b_test.dart",
                   "@TestOn('browser')\n@Tags(['timing'])\nlibrary;\n")
        result, calls = self.invoke(
            "timing-sweep", "packages/client/test/t", ALLOY_REFUSE_BROWSER="1")
        flutter = [c for c in calls if c[0] == "flutter"]
        self.assertTrue(flutter, result.stderr)
        for call in calls:
            self.assertNotIn("--platform", call)
        self.assertTrue(any("test/t/a_test.dart" in c for c in flutter), calls)
        self.assertFalse(any("test/t/b_test.dart" in c for c in calls), calls)
        self.assertIn("BROWSER-REFUSED: test/t/b_test.dart", result.stderr.splitlines())

    def test_unset_or_empty_refusal_variable_still_runs_native_test(self):
        for environment in ({}, {"ALLOY_REFUSE_BROWSER": ""}):
            with self.subTest(environment=environment):
                self.calls_path.write_text("")
                result, calls = self.invoke("client-files", **environment)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual([c[0] for c in calls], ["flutter", "node"], calls)
                self.assertNotIn("BROWSER-REFUSED", result.stderr)

    def test_unset_refusal_variable_keeps_native_runner_for_affected_and_all(self):
        for profile in ("client-affected", "client-all"):
            with self.subTest(profile=profile):
                self.calls_path.write_text("")
                result, calls = self.invoke(profile)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(["node", RUNNER], calls)
                self.assertNotIn("BROWSER-REFUSED", result.stderr)

    def test_unset_refusal_variable_keeps_native_runner_for_directory_selection(self):
        result, calls = self.invoke("client-files", "test/features/constellation/.")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["node", RUNNER], calls)
        self.assertNotIn("BROWSER-REFUSED", result.stderr)


if __name__ == "__main__":
    unittest.main()
