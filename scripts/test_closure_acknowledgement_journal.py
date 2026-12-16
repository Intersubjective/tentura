"""The help-tag journal explains the provenance of historical close acknowledgements."""

from pathlib import Path
import re
import unittest


JOURNAL = (Path(__file__).resolve().parents[1] / 'docs/plans' /
           'subjective-help-tag-evidence-implementation-journal.md')


class ClosureAcknowledgementJournalTest(unittest.TestCase):
    def test_records_how_historical_close_acknowledgements_were_generated(self):
        # Only the named entry counts, not earlier discussions of the ADR.
        entries = re.split(r'(?m)^##[ \t]+', JOURNAL.read_text(encoding='utf-8'))
        entry = next((part for part in entries if re.search(r'\btentura-dfftp\b', part)), None)
        self.assertIsNotNone(entry, 'Missing tentura-dfftp entry in the help-tag journal')
        text = ' '.join(entry.lower().replace('`', '').replace('*', '').split())

        self.assertRegex(text, r'\bsource(?:_type)?[ =:-]*3\b')
        self.assertRegex(text, r'\bdone\b')
        self.assertRegex(text, r'\bauthor\b')
        self.assertRegex(text, r'\boffer\b|\bhelp[_ -]type\b')
        self.assertRegex(text, r'\b(?:auto|implicit|deriv|infer)\w*')
        self.assertRegex(
            text, r'\b(?:no|without|never|not|lacked)\b[^.]{0,80}(?:choos|chos|select|pick|choice)',
            'Explain that the author did not explicitly choose the tags',
        )
        # Check the result and the enforcement finding in context, not just
        # that JSON, slug and D12 appear somewhere in the same entry.
        sentences = re.split(r'(?<=[.!?])\s+', text)
        self.assertTrue(
            any('json' in line and 'slug' in line and re.search(
                r'\b(raw|literal|whole|entire|single|one|verbatim|wrong|malformed|'
                r'undecoded|as.is|itself|as (?:the |a )?(?:tag_)?slug)\b', line,
            ) for line in sentences),
            'Explain that the JSON array itself became one incorrect slug',
        )
        self.assertTrue(
            any('d12' in line and re.search(
                r'\b(not enforced|never enforced|not checked|unenforced|absent|missing|'
                r'bypassed|unchecked|not applied|did not enforce|no (?:explicit )?d12|'
                r'no (?:cap|check|enforcement)|without enforcing)\b', line,
            ) for line in sentences),
            'Record the lack of D12 cap enforcement on this path',
        )


if __name__ == '__main__':
    unittest.main()
