import assert from 'node:assert/strict';
import test from 'node:test';

import { renderLanding } from './landing_browser_fake.mjs';

for (const [language, search] of [['en', ''], ['ru', '?lang=ru']]) {
  test(`landing footer in ${language} shows privacy and assistant terms links`, async () => {
    const card = await renderLanding(
      { pathname: '/', search, languages: ['en-US'] },
      `legal-footer-${language}`,
    );
    assert.equal(document.documentElement.lang, language);
    const roots = [card, document.getElementById('app')];
    const hrefs = roots.flatMap((root) => root.querySelectorAll('footer')
      .flatMap((footer) => footer.querySelectorAll('a'))
      .filter((link) => link.isShownIn(root) && link.textContent.trim())
      .map((link) => link.getAttribute('href') ?? link.href));
    assert.deepEqual(
      ['/privacy', '/terms/ai-assistants'].filter((path) => !hrefs.includes(path)),
      [],
      'Both legal pages must be linked by visible footer text',
    );
  });
}

for (const [language, search] of [['en', ''], ['ru', '?lang=ru']]) {
  test(`landing footer in ${language} shows assistant connection alongside the legal links`, async () => {
    const card = await renderLanding(
      { pathname: '/', search, languages: ['en-US'] },
      `assistant-connection-footer-${language}`,
    );
    assert.equal(document.documentElement.lang, language);
    const roots = [card, document.getElementById('app')];
    const footerLinks = roots.flatMap((root) => root.querySelectorAll('footer')
      .map((footer) => footer.querySelectorAll('a')
        .filter((link) => link.isShownIn(root) && link.textContent.trim())
        .map((link) => link.getAttribute('href') ?? link.href)));
    assert.ok(footerLinks.some((hrefs) =>
      ['/privacy', '/terms/ai-assistants', '/connect-ai-assistant'].every((path) => hrefs.includes(path))),
    `Expected a visible assistant connection link next to the legal links, saw ${JSON.stringify(footerLinks)}`);
  });
}
