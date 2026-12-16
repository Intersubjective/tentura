"""The help-tag decision records what viewers see on profiles."""

from pathlib import Path
import re
import unittest


ADR = Path(__file__).resolve().parents[1] / 'docs/adr/0012-subjective-help-tag-evidence.md'


class HelpTagProfileAdrTest(unittest.TestCase):
    def test_profile_addendum_records_tier_order_cap_and_explanation_keys(self):
        text = ADR.read_text(encoding='utf-8')
        addenda = re.findall(
            r'^#{2,6} [^\n]*addendum[^\n]*\n.*?(?=^## |\Z)', text, re.I | re.M | re.S,
        )
        decision = next((s for s in addenda if '2026-12-16' in s), None)
        self.assertIsNotNone(decision, 'Record the 2026-12-16 profile addendum')
        self.assertRegex(decision, r'(?i)profile')
        self.assertRegex(decision, r'(?s)ownOutcome.*networkOutcome.*ownRouting.*networkSeed')
        self.assertIn('kCapMaxTagsPerProfileSubject', decision)
        self.assertRegex(decision, r'\b6\b')
        self.assertRegex(
            decision,
            r'(?is)(?:cap|limit|take|truncate).*?(?:after|following|once).*?(?:tier|sort|rank|order)'
            r'|(?:tier|sort|rank|order).*?(?:then|before).*?(?:cap|limit|take|truncate)',
            'State that tier ordering precedes the profile cap',
        )
        for key in ('own_experience', 'network_results', 'you_forwarded', 'network_picked'):
            self.assertIn(key, decision)

    def test_profile_decision_is_dated_in_the_change_log(self):
        text = ADR.read_text(encoding='utf-8')
        log = re.search(r'^## Change log\s+(.*?)(?=^## |\Z)', text, re.M | re.S)
        self.assertIsNotNone(log, 'Keep the ADR change log')
        self.assertIn('2026-12-16', log.group(1))


if __name__ == '__main__':
    unittest.main()
