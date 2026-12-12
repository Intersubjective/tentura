"""Post-deployment check: TENTURA_CHECK_DEV_DEPLOYMENT=1 python3 -m unittest scripts.test_dev_legal_pages."""

from http.client import parse_headers
from io import BytesIO
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from scripts.test_render_legal import LegalHtml


@unittest.skipUnless(
    os.environ.get('TENTURA_CHECK_DEV_DEPLOYMENT') == '1',
    'Live dev check: run explicitly after deployment',
)
class DevLegalPagesTest(unittest.TestCase):
    def test_public_legal_urls_serve_the_expected_html_without_coep(self):
        for path, title in (
            ('/privacy', 'Tentura Privacy Policy'),
            ('/terms/ai-assistants', 'Tentura AI Assistant Connection Addendum'),
        ):
            for method in ('HEAD', 'GET'):
                url = 'https://dev.tentura.io' + path
                with self.subTest(method=method, url=url):
                    status, headers, body = self.fetch(url, method)
                    self.assertEqual(status, '200', f'{method} {url}')
                    self.assertEqual(headers.get_content_type(), 'text/html')
                    with self.subTest(check='COEP'):
                        self.assertNotIn('Cross-Origin-Embedder-Policy', headers)
                    if method == 'GET':
                        with self.subTest(check='page title'):
                            self.assertEqual(
                                [heading.strip() for heading in LegalHtml(body).titles],
                                [title],
                            )

    def fetch(self, url, method):
        with tempfile.TemporaryDirectory() as work:
            headers = Path(work) / 'headers'
            body = Path(work) / 'body'
            result = subprocess.run(
                ['curl', '--disable', '--silent', '--show-error', '--max-time', '15',
                 '--dump-header', str(headers), '--output', str(body),
                 '--write-out', '%{http_code}',
                 *(['--head'] if method == 'HEAD' else []), url],
                capture_output=True, text=True, timeout=18,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            # Use only the final response, not a proxy tunnel or interim 1xx.
            blocks = headers.read_bytes().strip().split(b'\r\n\r\n')
            final_headers = blocks[-1].split(b'\r\n', 1)[-1]
            return (
                result.stdout.strip(),
                parse_headers(BytesIO(final_headers)),
                body.read_text(encoding='utf-8') if method == 'GET' else '',
            )
