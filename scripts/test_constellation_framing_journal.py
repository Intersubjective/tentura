"""Check the Field journal against the two historical five-person frames.

The acceptance command is python3 scripts/test_constellation_framing_journal.py
--replay: rebuild the two exports and compare the fixture output to the journal.
Without --replay (e.g. discovery in shallow CI) only consistency with previously
recorded numbers is checked; that mode does not take new measurements.
"""

from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
JOURNAL = ROOT / 'docs/plans/constellation-implementation-journal.md'
FIXTURE = Path('test/features/constellation/constellation_field_first_run_safe_bounds_test.dart')
# Full window, system padding zero: (bodies outside, maximum vertical overlap in px).
BEFORE = 'acc567c8e341a33b042cdd6bb5e525b9f4febe04'  # 2b7e851fa^
# Starting HEAD, not the moving lane-client ref.
START = '1a0d53e31102175087a3778a2b62de7b16b469f8'
RECORDED = {
    BEFORE: {'375x667': (0, 0.0), '320x568': (2, 10.48)},
    START: {'375x667': (0, 0.0), '320x568': (0, 0.0)},
}


def replay(commit):
    """Use each tree's own schema, generated client, layout and test harness."""
    with tempfile.TemporaryDirectory(prefix='field-framing-') as tmp:
        tree = Path(tmp)
        client = tree / 'packages/client'
        archive = tree / 'source.tar'
        subprocess.run(['git', 'archive', '-o', archive, commit], cwd=ROOT, check=True)
        subprocess.run(['tar', '-xf', archive], cwd=tree, check=True)
        shutil.copyfile(ROOT / 'packages/client' / FIXTURE, client / FIXTURE)
        # Both exports share this workspace's lockfile. Local package URIs in
        # the resolved config are relative to the exported workspace root.
        (tree / '.dart_tool').mkdir()
        for name in ('package_config.json', 'package_graph.json'):
            shutil.copyfile(ROOT / '.dart_tool' / name, tree / '.dart_tool' / name)
        subprocess.run(['flutter', 'gen-l10n'], cwd=client, check=True)
        subprocess.run(['dart', 'run', 'build_runner', 'build'], cwd=client, check=True)
        result = subprocess.run(
            ['scripts/run_tests.sh', 'client-files', FIXTURE,
             '--plain-name=First entry frames 5 people'],
            cwd=tree, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
        print(commit, result.stdout, flush=True)
        # The old 320x568 assertion is expected to fail. Never accept a build
        # failure or a missing measurement as evidence of an obstruction.
        if result.returncode != (1 if commit == BEFORE else 0):
            raise AssertionError(f'Unexpected fixture exit {result.returncode} on {commit}')
        samples = re.findall(
            r'(\d+x\d+) firstEntry: outside=(\d+)/5, max vertical hint overlap=([\d.]+) px',
            result.stdout,
        )
        return {size: (int(count), float(px)) for size, count, px in samples}


class FieldFramingJournalTest(unittest.TestCase):
    measurements = RECORDED

    def entry(self):
        entries = re.split(r'(?m)^##\s+', JOURNAL.read_text(encoding='utf-8'))
        entry = next((e for e in entries if re.search(r'#1613\b', e)), None)
        self.assertIsNotNone(entry, 'Missing #1613 Field framing journal entry')
        return entry.lower().replace('×', 'x').replace('`', '').replace('*', '')

    def test_five_person_comparison_reports_each_frame_and_r3_conclusion(self):
        entry = self.entry()
        # Match the count and overlap on the same row as the hash and size,
        # not just four numbers somewhere in the journal. Allow the unit in
        # the column heading or in the measurement itself.
        self.assertIn('hint', entry)
        self.assertIn('outside', entry)
        self.assertIn('px', entry)
        for commit, frames in self.measurements.items():
            for size, (outside, overlap) in frames.items():
                with self.subTest(commit=commit, window=size):
                    rows = [line for line in entry.splitlines()
                            if commit[:9] in line and size in line]
                    self.assertTrue(rows, 'Missing hash and window in measurement row')
                    count = rf'\b{outside}(?:\s*/\s*5|\s+of\s+5|\s+outside|\s*\|)'
                    values = [float(px) for row in rows if re.search(count, row)
                              for px in re.findall(r'\b(\d+(?:\.\d+)?)\s*px\b', row)]
                    if not values:
                        # Markdown table ending with the overlap in pixels.
                        values = [float(match[1]) for row in rows if re.search(count, row)
                                  if (match := re.search(r'\|\s*(\d+(?:\.\d+)?)\s*\|?\s*$', row))]
                    self.assertIn(overlap, values,
                                  f'Expected {outside}/5 outside, {overlap:.2f} px: {rows}')

        # A negative verdict about the obstruction itself, not just a denial
        # of some other claim elsewhere in the paragraph.
        text = ' '.join(entry.split())
        self.assertRegex(
            text,
            r"\br3 (?:did not|didn't) (?:contribute to|cause|introduce|worsen) "
            r'(?:the )?(?:(?:five|5)[ -]person )?(?:portrait )?(?:hold[- ]hint )?'
            r'(?:obstruction|overlap|occlusion)(?:[.!]|$)',
            'State the verdict explicitly: R3 did not contribute to the five-person obstruction.',
        )

    def test_single_ring_overlap_is_distinct_from_fixed_portrait_framing(self):
        text = ' '.join(self.entry().split())
        sentences = re.split(r'(?<=[.!?])\s+', text)
        self.assertTrue(any(
            re.search(r'\b60[ -](?:people|person|nodes|bodies)\b', sentence)
            and re.search(r'\b(?:one|single)[ -]ring\b', sentence)
            and re.search(r'\bportrait (?:phone|handset|screen)s?\b', sentence)
            and re.search(r'\b(?:bodies|nodes) (?:may|can|sometimes) (?:still )?overlap\b', sentence)
            for sentence in sentences
        ), 'Describe possible body overlap at 60 people in one ring on a portrait phone')
        self.assertTrue(any(
            re.search(r'\b(?:overlap|limitation|ring|layout)\b', sentence)
            and re.search(r'(?:predat\w*|before|prior to|pre[- ])\s*r3\b', sentence)
            for sentence in sentences
        ), 'Explain that dense-ring overlap predates R3')
        self.assertRegex(text, r'(?:ring|layout) redesign (?:is |remains )?deferred\b|'
                               r'\bdefer(?:red)? (?:the )?(?:ring |layout )+redesign\b')
        self.assertTrue(any(
            re.search(r'\bfirst[ -](?:run|entry) framing\b', sentence)
            and re.search(r'\bsafe (?:bounds|area|viewport)\b', sentence)
            and re.search(r'\b(?:5|five)(?: people)? (?:and|&) (?:60|sixty) people\b', sentence)
            and re.search(r'\b(?:is|was|has been) (?:now )?(?:fixed|corrected|resolved)\b', sentence)
            and not re.search(r"\b(?:not|never|only|except)\b|n't\b", sentence)
            for sentence in sentences
        ), 'State that first-run framing inside safe bounds is fixed for both 5 and 60 people')


if __name__ == '__main__':
    if '--replay' in sys.argv:
        sys.argv.remove('--replay')
        parent = subprocess.check_output(
            ['git', 'rev-parse', '2b7e851fa^'], cwd=ROOT, text=True,
        ).strip()
        if parent != BEFORE:
            raise AssertionError(f'Unexpected pre-R3 parent {parent}')
        measured = {commit: replay(commit) for commit in (parent, START)}
        if measured != RECORDED:
            raise AssertionError(f'Measured {measured}, expected {RECORDED}')
        FieldFramingJournalTest.measurements = measured
    unittest.main()
