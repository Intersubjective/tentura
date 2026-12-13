"""The image-access decision records alternatives and rollout constraints."""

from pathlib import Path
import re
import unittest


ADR = Path(__file__).resolve().parents[1] / 'docs/adr/0015-private-image-urls.md'


class PrivateImageAdrTest(unittest.TestCase):
    def test_records_the_access_decision_and_rollout(self):
        self.assertTrue(ADR.is_file(), f'Missing image access design record: {ADR.name}')
        text = ADR.read_text(encoding='utf-8').lower()
        self.assertRegex(text, r'\bsigned[- ]urls?\b')
        decision = re.search(
            r'^##[ \t]+[^\n]*\bdecision\b[^\n]*\n(.*?)(?=^##[ \t]|\Z)',
            text, re.M | re.S,
        )
        self.assertIsNotNone(decision, 'Record the chosen option in a Decision section')
        self.assertRegex(decision.group(1), r'\bauthenticated\b[^.\n]*\bproxy\b')
        self.assertRegex(text, r'(?m)^#{2,6}\s+.*\bcdn\b.*\bcach')
        self.assertRegex(text, r'(?m)^#{2,6}\s+.*\bmigrat')


if __name__ == '__main__':
    unittest.main()
