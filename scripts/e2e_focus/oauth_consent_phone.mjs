// Run via oauth_consent_scope_disclosure_pg_test.dart. The input is the
// signed-in route's actual HTML and headers; only delivery is intercepted.
import assert from 'node:assert/strict';
import { mkdir, mkdtemp, readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { chromium } from 'playwright';

const { url, pages, scopes } = JSON.parse(await readFile(process.argv[2], 'utf8'));
const screenshots = process.env.CONSENT_PHONE_SCREENSHOTS ??
  await mkdtemp(join(tmpdir(), 'tentura-consent-phone-'));
await mkdir(screenshots, { recursive: true });
const executable = process.env.CHROME_EXECUTABLE_PATH;
const browser = await chromium.launch({
  ...(executable
    ? { executablePath: executable, args: ['--no-sandbox', '--disable-dev-shm-usage'] }
    : { channel: 'chrome' }),
  timeout: 15_000,
});
const problems = [];
try {
  for (const [language, response] of Object.entries(pages)) {
    const page = await browser.newPage({
      viewport: { width: 375, height: 667 },
      isMobile: true,
      deviceScaleFactor: 1,
    });
    page.setDefaultTimeout(5000);
    await page.route(url, route => route.fulfill(response));
    await page.goto(url, { timeout: 5000 });
    await page.screenshot({ path: join(screenshots, `consent-${language}.png`), fullPage: true });

    const result = await page.evaluate(scopes => {
      const issues = [];
      if (document.documentElement.clientWidth !== 375 || innerHeight !== 667) {
        issues.push(`expected a 375×667 viewport, got ${document.documentElement.clientWidth}×${innerHeight}`);
      }
      function checkWidth(state) {
        const width = document.documentElement.scrollWidth;
        if (width > 375) issues.push(`${state}: document scroll width is ${width}px`);
      }
      function checkLabel(label, scope) {
        const copy = label.textContent.trim();
        if (!copy || copy === scope) issues.push(`${scope}: no explanation to measure`);
        const bounds = label.getBoundingClientRect();
        if (bounds.width <= 0 || bounds.left < 0 || bounds.right > 375) {
          issues.push(`${scope}: label spans [${bounds.left}, ${bounds.right}]`);
        }
        const text = document.createTreeWalker(label, NodeFilter.SHOW_TEXT);
        const range = document.createRange();
        for (let node = text.nextNode(); node; node = text.nextNode()) {
          if (!node.data.trim()) continue;
          const parent = node.parentElement;
          // display:contents is boxless but does not hide its text.
          let box = parent;
          while (getComputedStyle(box).display === 'contents') box = box.parentElement;
          range.selectNodeContents(node);
          const lines = [...range.getClientRects()].filter(rect => rect.width && rect.height);
          if (getComputedStyle(parent).visibility !== 'visible' ||
              !box.checkVisibility({ opacityProperty: true }) || !lines.length) {
            issues.push(`${scope}: text is hidden: ${node.data.trim()}`);
            continue;
          }
          if (lines.some(line => line.left < 0 || line.right > 375)) {
            issues.push(`${scope}: text runs outside the viewport: ${node.data.trim()}`);
          }
          // Range rectangles include text even when an ancestor clips it.
          // Compare each line with each clipping ancestor's actual scrollport.
          // The document itself can scroll vertically; individual labels and
          // their containers must not require scrolling to read the copy.
          for (let el = parent; el && el !== document.scrollingElement; el = el.parentElement) {
            const style = getComputedStyle(el);
            const paintClip = /\b(paint|strict|content)\b/.test(style.contain);
            const clipX = paintClip || style.overflowX !== 'visible';
            const clipY = paintClip || style.overflowY !== 'visible';
            if (style.display === 'contents' || (!clipX && !clipY)) continue;
            const rect = el.getBoundingClientRect();
            const left = rect.left + el.clientLeft;
            const top = rect.top + el.clientTop;
            // Client box metrics are integers but text positions can be fractional.
            if (lines.some(line =>
              (clipX && (line.left < left - 1 || line.right > left + el.clientWidth + 1)) ||
              (clipY && (line.top < top - 1 || line.bottom > top + el.clientHeight + 1)))) {
              issues.push(`${scope}: text is clipped by ${el.localName}: ${node.data.trim()}`);
              break;
            }
          }
        }
      }
      checkWidth('on arrival');
      const boxes = [...document.querySelectorAll('input[type="checkbox"][name="scope"]')];
      for (const scope of ['tentura.read', 'discussions.read']) {
        const label = boxes.find(box => box.value === scope)?.labels?.[0];
        if (!label?.checkVisibility({ visibilityProperty: true }) ||
            label.closest('details:not([open])') || !label.getBoundingClientRect().height) {
          issues.push(`${scope}: label is not visible on arrival`);
        } else {
          checkLabel(label, scope);
        }
      }

      // Other scopes may be expandable. Measure their rendered text as well,
      // rather than accepting the zero-width rectangles of hidden labels.
      for (const details of document.querySelectorAll('details')) details.open = true;
      checkWidth('with permissions expanded');
      if (boxes.length !== scopes.length) issues.push(`expected ${scopes.length} scope checkboxes, got ${boxes.length}`);
      for (const scope of scopes) {
        const label = boxes.find(box => box.value === scope)?.labels?.[0];
        if (!label) {
          issues.push(`${scope}: missing label`);
          continue;
        }
        checkLabel(label, scope);
      }
      return issues;
    }, scopes);
    problems.push(...result.map(issue => `${language}: ${issue}`));
    await page.close();
  }
} finally {
  await browser.close();
}
console.log(`Consent screenshots: ${screenshots}`);
assert.deepEqual(problems, [], 'Both localized consent pages must fit at phone width');
