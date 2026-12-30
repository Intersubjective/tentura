import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { renderLanding } from './landing_browser_fake.mjs';

const config = { googleEnabled: true, qaTestLogin: true };
const preview = {
  codeStatus: 'available', callerStatus: 'anonymous', suggestedAction: 'accept-as-new',
  inviter: { id: 'U1', displayName: 'Нина' },
};

for (const pathname of ['/', '/invite/Iabc123']) {
  test(`Google precedes both email forms in reading and tab order on ${pathname}`, async () => {
    const card = await renderLanding({ pathname, preview, config }, `order-${pathname}`);
    const controls = [];
    card.walk(node => {
      if (['INPUT', 'A'].includes(node.tagName) && node.isShownIn(card)) controls.push(node);
    });
    const google = controls.findIndex(node => node.getAttribute('href')?.includes('/google/start'));
    assert.notEqual(google, -1);
    for (const id of ['email-signin', 'email-qa-test-login']) {
      assert.ok(controls.findIndex(node => node.getAttribute('id') === id) > google, id);
    }
  });
}

// The landing itself has no npm dependencies. Reuse the optional browser suite's
// installation (or NODE_PATH) for geometry, not a DOM fake's idea of a viewport.
const require = createRequire(new URL('../../../scripts/e2e_mention/package.json', import.meta.url));
let chromium;
try {
  ({ chromium } = require('playwright-core'));
} catch (error) {
  if (error.code !== 'MODULE_NOT_FOUND') throw error;
}

const executablePath = process.env.CHROME_EXECUTABLE_PATH || chromium?.executablePath();
test('Google fits on entry; long previews need only vertical scrolling', {
  skip: (!chromium || !existsSync(executablePath)) && 'Requires Playwright and Chrome',
}, async t => {
  const browser = await chromium.launch({ executablePath });
  t.after(() => browser.close());
  const page = await browser.newPage({ serviceWorkers: 'block' });
  await page.route('**/*', route => {
    const { host, pathname } = new URL(route.request().url());
    if (host !== 'landing.test') return route.abort();
    if (pathname.endsWith('/preview')) {
      return route.fulfill({ json: { ...preview, beacon: {
        id: 'B1', kind: 'request', title: 'Link', snippet: 'https://example.org/' + 'a'.repeat(120),
      } } });
    }
    const file = pathname.replace(/^\/(invite\/)?/, '');
    if (file === 'config.local.js') {
      return route.fulfill({ contentType: 'application/javascript', body: `window.TENTURA=${JSON.stringify(config)}` });
    }
    if (!file || file === 'Iabc123') return route.fulfill({ path: fileURLToPath(new URL('../index.html', import.meta.url)) });
    if (!/^(\w+\.js|styles\.css|fonts\/[\w-]+\.ttf)$/.test(file)) return route.abort();
    return route.fulfill({ path: fileURLToPath(new URL('../' + file, import.meta.url)) });
  });
  for (const lang of ['ru', 'en']) {
    for (const path of ['/', '/invite/Iabc123']) {
      await page.goto(`https://landing.test${path}?lang=${lang}`);
      await page.locator('a[href*="/google/start"]').waitFor();
      await page.evaluate(() => document.fonts.ready);
      for (const [width, height] of [
        [320, 568], [375, 667], [390, 844], [768, 1024], [1440, 900], [1440, 700],
      ]) {
        await page.setViewportSize({ width, height });
        const failures = await page.evaluate(() => {
          window.scrollTo(0, 0);
          const errors = [];
          if (document.documentElement.scrollWidth > innerWidth) errors.push('horizontal overflow');
          for (const el of document.querySelectorAll('.btn, .input, .hint-link')) {
            if (!el.getClientRects().length) continue;
            const y = el.getBoundingClientRect().top + scrollY;
            if (location.pathname === '/' && el.href?.includes('/google/start') && y + el.offsetHeight > innerHeight) {
              errors.push('Google below fold');
            }
            window.scrollTo(0, y - innerHeight / 2);
            const b = el.getBoundingClientRect();
            if (b.left < 0 || b.right > innerWidth || b.top < 0 || b.bottom > innerHeight) {
              errors.push(el.id || el.textContent);
            }
          }
          return errors;
        });
        assert.deepEqual(failures, [], `${lang} ${path} ${width}×${height}: ${failures}`);
      }
      if (path !== '/') {
        await page.setViewportSize({ width: 375, height: 667 });
        await page.click('[aria-controls="signin-options"]');
        assert.ok(await page.locator('#signin-options a[href*="/google/start"]:focus').count());
      }
    }
  }
});
