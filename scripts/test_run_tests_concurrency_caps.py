#!/usr/bin/env python3
"""The concurrency caps in scripts/run_tests.sh match the 2026-12-13 measurement
(docs/testing-resource-profile.md, bead tentura-af85) and the 2026-12-15
multi-connection measurement."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "run_tests.sh"
DOC = ROOT / "docs" / "testing-resource-profile.md"

# profile -> (budget MiB, cap)
EXPECTED = {
    "server-unit": (1000, 8),
    "server-files": (1500, 8),
    "server-pg": (1500, 6),
    "server-mr": (0, 1),
    "multi-connection": (1500, 3),
    "client": (1500, 8),
}


def budget_table() -> dict[str, tuple[int, int]]:
    block = re.search(r"declare -A BUDGET=\((.*?)\n\)", SCRIPT.read_text(encoding="utf-8"), re.S)
    assert block, "BUDGET block not found in run_tests.sh"
    rows = re.findall(r'\[([\w-]+)\]="(\d+) (\d+)"', block.group(1))
    return {name: (int(budget), int(cap)) for name, budget, cap in rows}


class ConcurrencyCapsTest(unittest.TestCase):
    def test_caps_match_the_measured_table(self):
        self.assertEqual(budget_table(), EXPECTED)

    def test_measurement_doc_records_every_capped_profile(self):
        doc = DOC.read_text(encoding="utf-8")
        self.assertIn("Concurrency cap measurement (2026-12-13", doc)
        for profile in ("server-unit", "client-all", "server-pg", "server-files"):
            self.assertRegex(doc, rf"\| {profile}[^|]* \|")

    def test_server_files_profile_row_names_the_current_cap(self):
        doc = DOC.read_text(encoding="utf-8")
        row = next(line for line in doc.splitlines() if line.startswith("| `server-files <files>`"))
        self.assertTrue(row.rstrip().endswith("≤ 8 |"), row)


if __name__ == "__main__":
    unittest.main()
