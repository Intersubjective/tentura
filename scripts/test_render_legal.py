"""Exercise the no-build legal pages and their Markdown renderer CLI."""

from datetime import date
from hashlib import sha256
from html.parser import HTMLParser
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[1]
RENDERER = Path('scripts/render_legal.py')
PAGES = (
    ('privacy.md', 'privacy.html', 'Tentura Privacy Policy'),
    ('terms-ai-assistants.md', 'terms-ai.html', 'Tentura AI Assistant Connection Addendum'),
)
EFFECTIVE_DATE = re.compile(r'\beffective(?:\s+date)?\s*:?\s*(\d{4}-\d{2}-\d{2})\b', re.I)
VERSION = re.compile(r'\bversion\s*:?\s*(\d[\w.-]*)', re.I)

# Digests of the expected legal text after
# removing publication-only metadata. This pins the full legal text without
# needing a second copy of each document in CI.
EXPECTED_CONTENT = {
    'privacy.md': '47d98edc777277ecf3bddc8a13ef7100e3ea5b63c52cb882ba1c103ea5d030b0',  # Statement disclosure; owner and legal review pending
    'terms-ai-assistants.md': '95e39ebbb936ae2c55472e4ef25b513454d7e1bf8427ea5ece3f113735710efa',  # Statement disclosure; owner and legal review pending
}
ENGLISH_PREVAILS = re.compile(
    r'(?=[^.!?]*\btranslat)(?=[^.!?]*\benglish)[^.!?]*\bprevails\b', re.I,
)
PUBLICATION_ANNOTATIONS = re.compile(
    r'^(?:UNPUBLISHED CONDITIONAL RELEASE DRAFT — \d{4}-\d{2}-\d{2}$'
    r'|Publication status: This draft describes the intended release\b'
    r'|Status: unpublished; effective only on publication following the conditions below\.$'
    r'|Production note: this table reflects the intended production arrangement\b)', re.I,
)


def expected_content_digest(markdown):
    # Compare every substantive paragraph (including tables, anchor targets,
    # punctuation and ordering). Only standalone release metadata can change.
    def is_metadata_line(line):
        metadata = ' '.join(line.replace('**', '').split())
        return (PUBLICATION_ANNOTATIONS.match(metadata)
                or EFFECTIVE_DATE.fullmatch(metadata.rstrip('.')))

    without_metadata = '\n'.join(
        line for line in markdown.splitlines() if not is_metadata_line(line)
    )
    content = []
    for paragraph in re.split(r'\n[ \t]*\n+', without_metadata.strip()):
        metadata = ' '.join(paragraph.replace('**', '').split())
        if ENGLISH_PREVAILS.search(metadata) and re.fullmatch(r'[^.!?]+[.!?]?', metadata):
            continue
        # A Markdown hard break on a retained metadata line (Version) is
        # immaterial when its neighboring Status line was removed.
        content.append(paragraph.rstrip())
    return sha256('\n\n'.join(content).encode('utf-8')).hexdigest()


class LegalHtml(HTMLParser):
    def __init__(self, source):
        super().__init__()
        self.declarations = []
        self.tags = []
        self.titles = []
        self.body_text = []
        self.in_body = False
        self.in_h1 = False
        self.nonvisible = False
        self.feed(source)
        self.close()

    def handle_decl(self, decl):
        self.declarations.append(decl.lower())

    def handle_starttag(self, tag, attrs):
        self.tags.append((tag, dict(attrs)))
        if tag == 'body':
            self.in_body = True
        if tag == 'h1':
            self.titles.append('')
            self.in_h1 = True
        if tag in ('script', 'style'):
            self.nonvisible = True

    def handle_endtag(self, tag):
        if tag == 'body':
            self.in_body = False
        if tag == 'h1':
            self.in_h1 = False
        if tag in ('script', 'style'):
            self.nonvisible = False

    def handle_data(self, data):
        if self.in_h1:
            self.titles[-1] += data
        if self.in_body and not self.nonvisible:
            self.body_text.append(data)

    def attributes(self, tag, key):
        return [attrs[key] for name, attrs in self.tags if name == tag and key in attrs]

    @property
    def text(self):
        return ' '.join(' '.join(self.body_text).split())


class LegalRenderTest(unittest.TestCase):
    def source(self, name):
        path = ROOT / 'docs/legal' / name
        self.assertTrue(path.is_file(), f'Publish the Markdown source at {path.relative_to(ROOT)}')
        return path

    def published(self, name):
        path = ROOT / 'packages/landing' / name
        self.assertTrue(path.is_file(), f'Check in the rendered public page {path.relative_to(ROOT)}')
        return path

    def render(self, checkout):
        result = subprocess.run(
            [sys.executable, str(RENDERER)], cwd=checkout, capture_output=True,
            text=True, timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        outputs = []
        for _, name, _ in PAGES:
            path = checkout / 'packages/landing' / name
            self.assertTrue(path.is_file(), f'The renderer did not write {name}')
            outputs.append(path.read_bytes())
        return outputs

    def test_published_markdown_preserves_the_expected_legal_text(self):
        for name, _, title in PAGES:
            with self.subTest(source=name):
                source = self.source(name).read_text(encoding='utf-8')
                self.assertEqual(source.splitlines()[0], f'# {title}')
                self.assertEqual(
                    expected_content_digest(source), EXPECTED_CONTENT[name],
                    'Substantive Markdown differs from the recorded text; '
                    'only release annotations, the effective date and the translation notice may change',
                )

    def test_published_sentry_privacy_disclosure_matches_the_documented_defaults(self):
        markdown = self.source('privacy.md').read_text(encoding='utf-8')
        html = LegalHtml(self.published('privacy.html').read_text(encoding='utf-8')).text
        disclosures = (
            'Default personal-information collection is disabled in the app and server',
            'remove user email and IP fields from error reports and performance traces',
            '10% of new performance traces',
            'Standalone Sentry log collection is disabled',
        )
        for document, text in (('privacy.md', markdown), ('privacy.html', html)):
            with self.subTest(document=document):
                for disclosure in disclosures:
                    self.assertIn(disclosure, text)
                self.assertNotIn('explicitly attached IP addresses', text)

        deploy = (ROOT / 'docs/production-deploy.md').read_text(encoding='utf-8')
        ci = (ROOT / 'examples/CI_CD_SETUP.md').read_text(encoding='utf-8')
        self.assertRegex(deploy, r'(?m)^SENTRY_TRACES_SAMPLE_RATE=0\.1(?:\s|$)')
        self.assertRegex(ci, r'(?m)^.*`SENTRY_TRACES_SAMPLE_RATE`[^\n]*default `0\.1`')

        # Also pin the source content, not just agreement between the
        # checked-in Markdown and the published page.
        self.assertEqual(
            expected_content_digest(markdown), EXPECTED_CONTENT['privacy.md'],
            'The revised diagnostics disclosure must be part of the recorded policy',
        )

    def test_rendered_disclosure_requires_sign_in_for_uploaded_images(self):
        markdown = self.source('privacy.md').read_text(encoding='utf-8')
        render = runpy.run_path(str(ROOT / RENDERER))['render']
        text = LegalHtml(render(markdown)).text
        public_url_disclosure = 'available without signing in to anyone who has their direct URL'
        self.assertFalse(
            public_url_disclosure in text,
            'Freshly rendered privacy policy still advertises public image URLs',
        )
        disclosure = re.search(
            r'[^.!?]*profile photos and images in Requests, Posts,? and Chats'
            r'[^.!?]*[.!?](?:[^.!?]+[.!?])?',
            text, re.I,
        )
        self.assertIsNotNone(disclosure, 'Name profile, Request, Post and Chat images')
        paragraph = disclosure.group()
        self.assertRegex(
            paragraph,
            r'(?i)\b(?:only\b[^.!?]*\bsigned[- ]in|(?:must|requires?(?: users? to)?)'
            r'\s+sign(?:ing)?[- ]in)\b',
            'Freshly rendered privacy policy must require sign-in for uploaded images',
        )
        self.assertRegex(
            paragraph,
            r'(?i)\b(?:access[- ]checked|authenticated)\b[^.!?]*\b(?:route|endpoint|proxy)\b',
            'Freshly rendered privacy policy must explain that an access-checked route serves the images',
        )

    def test_fresh_renders_are_byte_identical_and_match_checked_in_pages(self):
        self.assertTrue((ROOT / RENDERER).is_file(), 'Provide the legal renderer CLI')
        with tempfile.TemporaryDirectory() as work:
            checkout = Path(work)
            (checkout / 'scripts').mkdir()
            (checkout / 'docs/legal').mkdir(parents=True)
            (checkout / 'packages/landing').mkdir(parents=True)
            shutil.copyfile(ROOT / RENDERER, checkout / RENDERER)
            for name, _, _ in PAGES:
                shutil.copyfile(self.source(name), checkout / 'docs/legal' / name)
            first = self.render(checkout)
            for _, name, _ in PAGES:
                (checkout / 'packages/landing' / name).unlink()
            second = self.render(checkout)
            for (_, name, _), before, after in zip(PAGES, first, second):
                with self.subTest(page=name):
                    self.assertTrue(before == after, 'Fresh renders differ')
                    self.assertTrue(before == self.published(name).read_bytes(), 'Checked-in HTML has drifted')

            # A renderer that replays fixed HTML must not pass the freshness check.
            for index, (name, _, _) in enumerate(PAGES):
                with (checkout / 'docs/legal' / name).open('a', encoding='utf-8') as source:
                    source.write(f'\n\nLegal renderer source change {index}.\n')
            for index, output in enumerate(self.render(checkout)):
                self.assertIn(f'Legal renderer source change {index}.', LegalHtml(output.decode()).text)

    def test_rendered_legal_translation_is_marked_as_russian(self):
        render = runpy.run_path(str(ROOT / RENDERER))['render']
        html = render(
            '# Legal notice\n\nEnglish notice.\n\n<div lang="ru">\n\n'
            'Текст уведомления.\n\n</div>\n\nEnglish continues.\n',
        )
        document = LegalHtml(html)
        self.assertEqual(document.attributes('html', 'lang'), ['en'])
        self.assertEqual(document.attributes('div', 'lang'), ['ru'])
        self.assertRegex(
            html, r'<div lang="ru">\s*<p>Текст уведомления\.</p>\s*</div>\s*'
            r'<p>English continues\.</p>',
        )

    def test_pages_are_static_english_html_with_working_contents_and_contact_links(self):
        for source_name, name, title in PAGES:
            with self.subTest(page=name):
                document = LegalHtml(self.published(name).read_text(encoding='utf-8'))
                self.assertEqual(document.declarations, ['doctype html'])
                self.assertEqual(document.attributes('html', 'lang'), ['en'])
                self.assertEqual([heading.strip() for heading in document.titles], [title])
                for tag in ('html', 'head', 'body', 'h2', 'strong'):
                    # The addendum uses a numbered list, not Markdown section headings.
                    if tag != 'h2' or source_name == 'privacy.md':
                        self.assertIn(tag, [tag_name for tag_name, _ in document.tags])
                hrefs = document.attributes('a', 'href')
                self.assertIn('mailto:privacy@tentura.io', hrefs)
                markdown = self.source(source_name).read_text(encoding='utf-8')
                anchors = set(re.findall(r'\]\(#([^\s)]+)\)', markdown))
                if source_name == 'privacy.md':
                    self.assertIn('connected-ai-assistants', anchors)
                for anchor in anchors:
                    self.assertIn(f'#{anchor}', hrefs)
                    self.assertEqual(document.attributes('h2', 'id').count(anchor), 1, anchor)
                for src in document.attributes('script', 'src'):
                    location = urlsplit(src)
                    self.assertFalse(location.scheme or location.netloc, f'External script: {src}')

    def test_numbered_items_keep_their_source_numbers(self):
        # A loose Markdown list (items split by blank lines) is one list: the
        # page must not restart every clause at "1.".
        for source_name, name, _ in PAGES:
            with self.subTest(page=name):
                markdown = self.source(source_name).read_text(encoding='utf-8')
                expected = [int(number) for number in re.findall(r'(?m)^(\d+)\. ', markdown)]
                shown = []
                number = None
                for tag, attrs in LegalHtml(self.published(name).read_text(encoding='utf-8')).tags:
                    if tag == 'ol':
                        number = int(attrs.get('start', 1))
                    elif tag == 'li' and number is not None:
                        shown.append(number)
                        number += 1
                    elif tag == 'ul':
                        number = None
                self.assertEqual(shown, expected)

    def test_publication_date_and_addendum_version_are_visible_without_draft_notices(self):
        expected_dates = dict.fromkeys(('privacy.md', 'terms-ai-assistants.md'), '2026-12-29')
        for source_name, name, _ in PAGES:
            with self.subTest(page=name):
                html = self.published(name).read_text(encoding='utf-8')
                self.assertNotRegex(html, re.compile(r'\b(?:unpublished|draft|publication status)\b', re.I))
                text = LegalHtml(html).text
                visible_date = EFFECTIVE_DATE.search(text)
                self.assertIsNotNone(visible_date, 'Show an effective date in YYYY-MM-DD form')
                source = self.source(source_name).read_text(encoding='utf-8').replace('**', '')
                source_date = EFFECTIVE_DATE.search(source)
                self.assertIsNotNone(source_date, 'Record the effective date in the Markdown source')
                self.assertEqual(visible_date[1], source_date[1])
                self.assertEqual(source_date[1], expected_dates[source_name])
                date.fromisoformat(visible_date[1])
                if source_name == 'terms-ai-assistants.md':
                    version = VERSION.search(source)
                    self.assertIsNotNone(version, 'Record the addendum version in the Markdown source')
                    self.assertIn(version[1], VERSION.findall(text))
                    self.assertEqual(version[1], '2026-12-29-r7')

    def test_statement_release_metadata_matches_a_fresh_publication(self):
        # Exercise the real renderer in a disposable tree, not the existing
        # published page alone: stale metadata in either artifact must fail.
        with tempfile.TemporaryDirectory() as work:
            checkout = Path(work)
            (checkout / 'scripts').mkdir()
            (checkout / 'docs/legal').mkdir(parents=True)
            (checkout / 'packages/landing').mkdir(parents=True)
            shutil.copyfile(ROOT / RENDERER, checkout / RENDERER)
            for name, _, _ in PAGES:
                shutil.copyfile(self.source(name), checkout / 'docs/legal' / name)
            rendered = self.render(checkout)

        for (name, filename, _), output in zip(PAGES, rendered):
            with self.subTest(page=filename):
                self.assertTrue(output == self.published(filename).read_bytes(),
                                'Publish a fresh render of the statement guidance')
                source = self.source(name).read_text(encoding='utf-8').replace('**', '')
                text = LegalHtml(output.decode('utf-8')).text
                effective = EFFECTIVE_DATE.search(source)
                self.assertIsNotNone(effective, 'Record the effective date in the source')
                self.assertIn(effective[1], EFFECTIVE_DATE.findall(text))
                if filename == 'terms-ai.html':
                    version = VERSION.search(source)
                    self.assertIsNotNone(version, 'Version the changed assistant terms')
                    self.assertIn(version[1], VERSION.findall(text))
                    self.assertNotEqual(version[1], '2026-12-16-r6',
                                        'The new statement terms cannot reuse the help-tag version')

    def test_both_pages_tell_readers_that_english_prevails_over_translations(self):
        for _, name, _ in PAGES:
            with self.subTest(page=name):
                text = LegalHtml(self.published(name).read_text(encoding='utf-8')).text
                self.assertRegex(text, ENGLISH_PREVAILS)


if __name__ == '__main__':
    unittest.main()
