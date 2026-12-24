"""Check the retired font references and the published type size floors."""

import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GUIDE = ROOT / "docs" / "tentura-design-system.md"


class TypographyPolicyTest(unittest.TestCase):
    def test_client_code_and_fixtures_do_not_name_the_retired_family(self):
        matches = subprocess.run(
            [
                "rg",
                "--line-number",
                "--fixed-strings",
                "-e",
                "'Inter'",
                "-e",
                '"Inter"',
                "packages/client/lib",
                "packages/client/test",
            ],
            cwd=ROOT,
            check=False,
            capture_output=True,
            text=True,
            timeout=10,
        )
        self.assertIn(matches.returncode, {0, 1}, matches.stderr)
        self.assertEqual(matches.returncode, 1, matches.stdout)

    def test_hard_floors_document_text_minimums_and_the_two_small_roles(self):
        section = re.search(
            r"^##[ \t]+Hard floors[ \t]*$\n(.*?)(?=^#{1,2}[ \t]|\Z)",
            GUIDE.read_text(encoding="utf-8"),
            re.MULTILINE | re.DOTALL,
        )
        self.assertIsNotNone(
            section, "The design guide must publish a Hard floors section"
        )
        floors = section[1].replace("**", "").replace("`", "")
        for role, size in (("metadata", 14), ("body", 16), ("action labels?", 14)):
            with self.subTest(role=role):
                floor = re.search(
                    rf"\b{role}\b[^\d\n]*?(\d+(?:\.\d+)?)", floors, re.IGNORECASE
                )
                self.assertIsNotNone(floor, f"No minimum found for {role}")
                self.assertEqual(floor[1], str(size), floor[0])

        with self.subTest(rule="only labelMedium and labelSmall can use 12 px"):
            self.assertTrue(
                any(
                    re.search(r"\b12\b(?!\.\d)", paragraph)
                    and re.search(
                        r"\b(?:only|sole|exclusively|reserved)\b",
                        paragraph,
                        re.IGNORECASE,
                    )
                    and set(
                        re.findall(
                            r"\b(?:display|headline|title|body|label)(?:Large|Medium|Small)\b",
                            paragraph,
                        )
                    )
                    == {"labelMedium", "labelSmall"}
                    for paragraph in re.split(
                        r"\n[ \t]*\n|\n(?=[ \t]*[-*][ \t]+)", floors
                    )
                ),
                "Document 12 px as exclusive to labelMedium and labelSmall",
            )

        with self.subTest(rule="no 12.5 px exception"):
            self.assertNotRegex(floors, r"(?<![\d.])12\.5(?![\d.])")


if __name__ == "__main__":
    unittest.main()
