"""Opt-in regression for server-affected with a staged local encoder and Postgres.

Run with TENTURA_ENCODER_DIR set; default discovery without a mount skips it.
"""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
MOUNT = "TENTURA_ENCODER_DIR"
MODEL = "test/statement_search/n02_native_encoder_test.dart"
CASES = {
    "test/statement_search/l04_field_api_pg_test.dart":
        "finds a person by a statement with no native encoder in the process",
    "test/statement_search/l05_forward_api_pg_test.dart":
        "people alone, exactly as Field search does for the text of the Request, "
        "each once with the attributed words",
    MODEL: "prompted token ids and mixed script vector match the tokenizer",
}


class AffectedEncoderCoexistenceTest(unittest.TestCase):
    def test_mounted_encoder_and_keyword_only_journeys_run_together(self):
        configured = os.environ.get(MOUNT)
        if not configured:
            self.skipTest(f"set {MOUNT} to a staged local encoder bundle")
        mount = Path(configured).resolve()
        self.assertTrue(mount.is_dir(), mount)
        with tempfile.TemporaryDirectory(prefix="tentura-affected-encoder-") as temporary:
            fixture = Path(temporary)
            scripts = fixture / "scripts"
            scripts.mkdir()
            (fixture / "packages").symlink_to(ROOT / "packages", target_is_directory=True)
            for name in ("run_tests.sh", "test_tags.py", "gate_test_durations.py",
                         "gate_test_durations.json"):
                shutil.copy2(ROOT / "scripts" / name, scripts / name)
            # Substitute only the change graph's result, not the profile's model
            # gating, scheduling, or exit status. Never select unrelated suites.
            # An empty snapshot disables green caching in this disposable fixture.
            (scripts / "affected_tests.py").write_text(
                "import sys\n"
                "if '--snapshot' not in sys.argv:\n"
                f"    for path in {tuple(CASES)!r}:\n"
                "        print(path)\n",
                encoding="utf-8",
            )
            adapter = scripts / "run_with_test_cleanup.sh"
            adapter.write_text(
                """#!/usr/bin/env bash
set -euo pipefail
report=$(mktemp "$REPORTS/run.XXXXXX")
# Preserve the runner's file selection, including any retries or lane splits.
for arg in "$@"; do
  if [[ "$arg" == "$MODEL_SUITE" ]]; then
    [[ "${TENTURA_ENCODER_DIR:-}" == "$EXPECTED_MOUNT" ]] || {
      echo 'The selected model suite lost the configured encoder directory' >&2
      exit 1
    }
  fi
  args+=("$arg")
  if [[ "$arg" == test ]]; then
    args+=("--name=$FOCUSED_CASES" "--file-reporter=json:$report")
  fi
done
exec "$REAL_CLEANUP" "${args[@]}"
""",
                encoding="utf-8",
            )
            adapter.chmod(0o755)
            reports = fixture / "reports"
            reports.mkdir()
            env = {
                **os.environ,
                MOUNT: str(mount),
                "SEMANTIC_SEARCH_ENABLED": "false",
                "EXPECTED_MOUNT": str(mount),
                "MODEL_SUITE": MODEL,
                "FOCUSED_CASES": "(?:" + "|".join(map(re.escape, CASES.values())) + ")$",
                "REPORTS": str(reports),
                "REAL_CLEANUP": str(ROOT / "scripts/run_with_test_cleanup.sh"),
            }
            for name in ("ALLOY_GATE_BASE", "LANE_ACCEPTANCE_EVENTS"):
                env.pop(name, None)
            try:
                result = subprocess.run(
                    ["timeout", "--kill-after=5s", "8m", "bash", str(scripts / "run_tests.sh"),
                     "-j", "1", "server-affected"],
                    cwd=fixture, env=env, capture_output=True, text=True, timeout=490,
                )
            except subprocess.TimeoutExpired as error:
                self.fail(f"Python's 490-second subprocess deadline expired: {error}")
            output = result.stdout + result.stderr
            self.assertNotIn(
                result.returncode, (124, 137),
                f"The 8-minute shell deadline expired or the process was killed:\n{output}",
            )
            passed = set()
            parsed_report = False
            for report in reports.iterdir():
                names = {}
                for line in report.read_text(encoding="utf-8").splitlines():
                    event = json.loads(line)
                    if event["type"] == "done":
                        parsed_report = True
                    if event["type"] == "testStart":
                        names[event["test"]["id"]] = event["test"]["name"]
                    if (event["type"] == "testDone" and event["result"] == "success"
                            and not event["skipped"] and not event["hidden"]):
                        passed.add(names[event["testID"]])
            self.assertTrue(parsed_report, f"No complete Dart JSON report was parsed:\n{output}")
            for case in CASES.values():
                with self.subTest(case=case):
                    self.assertTrue(
                        any(name.endswith(case) for name in passed),
                        f"Passing Dart cases: {sorted(passed)}\n{output}",
                    )
            self.assertEqual(result.returncode, 0, output)


if __name__ == "__main__":
    unittest.main()
