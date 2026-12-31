import assert from 'node:assert/strict';
import { readFileSync, statSync } from 'node:fs';
import { describe, test } from 'node:test';
import { runInNewContext } from 'node:vm';

import {
  assistantPage, copyOf, isPackaged, isVisible, landingFile, landingRoot, origin,
  pageAssets, pagePath, parsePage, readLandingFile, renderStaticPage, repoRoot,
  scriptFiles, tarFiles,
} from './fixtures/static_landing_page.mjs';

const devUrl = 'https://dev.example.test/mcp';
const prodUrl = 'https://prod.example.test/mcp';
const locales = {
  en: {
    search: '',
    heading: /connect.*(?:AI|assistant)|(?:AI|assistant).*connect/i,
    assistantActs: /\bassistants?\b(?:\s+[\p{L}’'-]+){0,4}\s+(?:act\w*|work\w*|operate\w*|use\w*|access\w*|do(?:es)?|has|is\s+limited)\b/iu,
    assistantContinues: /^(?:it|they|its|their|(?:each|every|all)\s+(?:of\s+its\s+|of\s+their\s+)?actions?)\b/i,
    statusClaim: /\b(?:support(?:ed|s)?|verif(?:ied|ies)|test(?:ed|s)?|compatible|works?\s+with)\b/i,
    caveat: /\b(?:unverified|untested|unsupported|incompatible|(?:not|never|\w+n['’]t)\s+(?:(?:yet|been|currently|officially)\s+)*(?:supported|verified|tested|compatible)|not\s+(?:known|confirmed)\s+to\s+work)\b/i,
    rights: /(?:only|limit\w*|within)[^.]*\b(?:your|you have)\b[^.]*\b(?:rights|permissions|access)\b|\byour\b[^.]*\b(?:rights|permissions|access)\b[^.]*\bonly\b/i,
    approval: /(?:confirm\w*|approv\w*|consent)[^.]*\byou\b|\byou\b[^.]*(?:confirm\w*|approv\w*|consent)/i,
    revoke: /(?:revok\w*|disconnect\w*|remov\w*)[^.]*at any time|at any time[^.]*(?:revok\w*|disconnect\w*|remov\w*)/i,
    path: /\bSettings\b.*\bSign-ins and access\b.*\bConnected assistants\b/,
    copy: /\bcopy\b/i,
    codeSetup: /claude\s+mcp\s+add|\b(?:add|register|configure|paste|enter)\b[^.]*\b(?:MCP|server|connector|URL)\b/i,
    customConnector: /custom connector/i,
    webSetup: /(?:add|create|set up|choose|select|open|paste|enter)\b[^.]*\b(?:custom connector|connectors|URL)\b/i,
    unverified: /other clients?[^.]*\b(?:may|might|could)\b[\s\S]*?(?:not|n['’]t)\s+(?:been\s+)?(?:verified|tested)/i,
    read: /\b(?:read|reading)\b/i,
    lookup: /look\s*up|search|find/i,
    noWrite: /(?:no|not|doesn['’]t|cannot)[^.]*\b(?:writ\w*|publish\w*|edit\w*)\b|\b(?:writ\w*|publish\w*|edit\w*)\b[^.]*(?:not (?:available|offered|supported)|unavailable)/i,
    scopes: /scope|permissions/i,
  },
  ru: {
    search: '?lang=ru',
    heading: /подключ[^.]*(?:ассистент|помощник)/i,
    assistantActs: /(?:ассистент|помощник)[а-яё]*(?:\s+[а-яё-]+){0,4}\s+(?:действу|работа|использу|получа|выполня|может|огранич)[а-яё]*/iu,
    assistantContinues: /^(?:он|они|его|их|(?:любое|каждое|все)\s+действ[а-яё]*)(?:\s|[,—:])/i,
    statusClaim: /поддерж|провер|тест|совместим|работает с/i,
    caveat: /(?:не\s+(?:(?:был[оиа]?|официально|пока|ещё)\s+)*(?:поддерж|провер|тест|совместим)|не(?:провер|совместим))/i,
    rights: /(?:только|в пределах|огранич)[^.]*(?:ваш[^.]*(?:прав|разрешен|доступ)|(?:прав|разрешен|доступ)[^.]*(?:ваш|у вас))/i,
    approval: /(?:подтверж|одобр|согласи)[^.]*(?:вы|ваш)|(?:вы|ваш)[^.]*(?:подтверж|одобр|согласи)/i,
    revoke: /(?:отозва|отзыв|отключ|удали)[^.]*в любое время|в любое время[^.]*(?:отозва|отзыв|отключ|удали)/i,
    path: /Настройки.*Входы и доступы.*Подключённые ассистенты/,
    copy: /копир/i,
    codeSetup: /claude\s+mcp\s+add|(?:добав|настрой|настро|встав|укаж|введ)[^.]*(?:MCP|сервер|коннектор|URL|адрес)/i,
    customConnector: /custom connector|(?:пользовательск|собственн|настраиваем)[^.]*(?:коннектор|подключен)/i,
    webSetup: /(?:добав|созда|откро|открой|выбер|встав|укаж|введ)[^.]*(?:custom connector|коннектор|подключен|адрес|URL)/i,
    unverified: /другие клиент[^.]*могут[\s\S]*?не\s+(?:был[ио]\s+)?(?:провер|тест)/i,
    read: /чита|чтен/i,
    lookup: /поиск|искать|наход/i,
    noWrite: /(?:нет|не\s+(?:предлага|поддерж|доступ)|нельзя)[^.]*(?:запис|записыв|измен|публиков|редактир)|(?:запис|измен|публика|редактир)[^.]*(?:нет|не\s+(?:предлага|поддерж|доступ)|недоступ)/i,
    scopes: /разрешен|прав|доступ|возможност|област/i,
  },
};

const caddy = (file) => readFileSync(new URL(file, repoRoot), 'utf8');
function block(source, directive) {
  const lines = source.split(/\r?\n/);
  const index = lines.findIndex((line) => line.trim() === `${directive} {`);
  assert.notEqual(index, -1, `Expected ${directive} block`);
  const indent = lines[index].match(/^\s*/)[0];
  const end = lines.indexOf(`${indent}}`, index + 1);
  assert.notEqual(end, -1, `Expected closing brace for ${directive}`);
  return lines.slice(index + 1, end).filter((line) => !line.trimStart().startsWith('#')).join('\n');
}

function connectorConfigKey() {
  const source = readLandingFile('config.js');
  const window = {};
  runInNewContext(source, { window }, { filename: 'config.js', timeout: 500 });
  assert.ok(window.TENTURA, 'config.js must declare the landing runtime config');
  const comments = [...source.matchAll(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g)].map(([comment]) => comment);
  const describesConnector = (comment) => /mcp|connector/i.test(comment) && /url|address|endpoint/i.test(comment);
  const documented = Object.keys(window.TENTURA).filter((key) => {
    const name = key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const mentioned = new RegExp(`(?<![\\w$])${name}(?![\\w$])`);
    if (comments.some((comment) => mentioned.test(comment) && describesConnector(comment))) return true;
    // An adjacent property comment can describe the setting without repeating its name.
    const beforeProperty = new RegExp(`(//[^\\n]*|/\\*[\\s\\S]*?\\*/)\\s*['"]?${name}['"]?\\s*:`);
    return describesConnector(source.match(beforeProperty)?.[1] ?? '');
  });
  assert.equal(documented.length, 1, 'config.js must declare and document a connector URL override');
  return documented[0];
}

function sentences(text, locale) {
  return Array.from(new Intl.Segmenter(locale, { granularity: 'sentence' }).segment(text),
    ({ segment }) => segment.trim());
}

async function visit(locale, {
  search = locales[locale].search, languages = ['en-US'], url, configFile, omitUrl = false,
} = {}) {
  const copies = [];
  const html = readLandingFile(assistantPage);
  const urlKey = url !== undefined || omitUrl ? connectorConfigKey() : undefined;
  const requests = [];
  const body = await renderStaticPage(html, {
    search,
    languages,
    config: !omitUrl && urlKey ? { [urlKey]: url } : {},
    configFile,
    omitConfigKeys: omitUrl ? [urlKey] : [],
    clipboard: { async writeText(value) { copies.push(value); } },
    fetchResponse: async (target) => {
      requests.push(String(target.url ?? target));
      return new Response(null, { status: 204 });
    },
  });
  return { body, copies, urlKey, requests };
}

function displayedUrl(body) {
  const urls = new Set(copyOf(body).match(/https?:\/\/[^\s<>"'`]+/g) ?? []);
  const connectorUrls = [...urls].filter((url) => new URL(url).pathname === '/mcp');
  assert.equal(connectorUrls.length, 1, 'Display exactly one distinct MCP connector URL');
  return connectorUrls[0];
}

function checkLocale(body, locale) {
  assert.equal(document.documentElement.lang, locale);
  const heading = body.querySelectorAll('h1')
    .find((node) => isVisible(body, node) && locales[locale].heading.test(copyOf(node)));
  assert.ok(heading, `Expected a visible ${locale} heading describing assistant connection`);
}

function surroundingCopy(body, label) {
  const headings = [];
  body.walk((node) => {
    if (/^H[1-6]$/.test(node.tagName) && isVisible(body, node)) {
      headings.push({ title: copyOf(node), level: Number(node.tagName[1]) });
    }
  });
  const text = copyOf(body);
  const heading = headings.find(({ title }) => label.test(title));
  if (!heading) return '';
  const start = text.indexOf(heading.title);
  const rest = text.slice(start + heading.title.length);
  const next = headings.slice(headings.indexOf(heading) + 1)
    .filter(({ level }) => level <= heading.level)
    .map(({ title }) => rest.indexOf(title))
    .filter((index) => index >= 0);
  return heading.title + rest.slice(0, next.length ? Math.min(...next) : undefined);
}

// Read the page-owned code as well as running it: event paths the fake cannot
// dispatch must not add network I/O either. URL strings in setup instructions
// are fine; it is using them as request destinations that is not.
function assertNoTracking(source, location, { pageOwned = true } = {}) {
  assert.doesNotMatch(source,
    /\b(?:gtag|ga|fbq|plausible|clarity|sendBeacon)\s*\(|\bdataLayer\s*\.\s*push\s*\(|\b(?:google-analytics|googletagmanager|segment\.com|mixpanel|hotjar|sentry-cdn)\b/i,
    `Do not add tracking in ${location}`);
  if (pageOwned) {
    assert.doesNotMatch(source,
      /\b(?:fetch|sendBeacon|XMLHttpRequest|WebSocket|EventSource|WebTransport|Image)\b\s*(?:\?\.)?\s*\(|\[['"](?:fetch|sendBeacon|XMLHttpRequest|WebSocket|EventSource)['"]\]\s*\(|\.\s*(?:src|srcset|poster)\s*=|\.\s*setAttribute\s*\(\s*['"](?:src|srcset|poster|ping)['"]|\bdocument\.cookie\s*=/i,
      `The static page must not add requests or tracking in ${location}`);
  }
}

function checkAssetsAndTracking(page, packaged) {
  for (const ref of pageAssets(page)) {
    assert.ok(ref.trim(), 'Script sources and link hrefs must not be empty');
    const file = landingFile(ref);
    readLandingFile(file);
    assert.ok(isPackaged(packaged, file), `${file} must ship with the landing`);
  }
  page.walk((node) => {
    if (node.nodeType !== 1) return;
    for (const [attr, value] of Object.entries(node.attrs)) {
      // Values are HTML-decoded by the fixture. The URL parser also ignores
      // ASCII tabs and line breaks in schemes.
      const url = value.replace(/[\t\r\n]/g, '').trim();
      if (/^on[a-z]/i.test(attr) || /^javascript:/i.test(url)) {
        assertNoTracking(value, `${node.tagName.toLowerCase()}[${attr}]`);
      }
      if (attr === 'ping') assert.equal(value.trim(), '', 'The page must not send link-tracking pings');
      if (attr === 'srcdoc') checkAssetsAndTracking(parsePage(value), packaged);
    }
    for (const attr of ['src', 'poster', 'data', 'background']) {
      const ref = node.getAttribute(attr);
      if (ref) landingFile(ref);
    }
  });
  for (const [file, source] of scriptFiles(page)) {
    if (!file.startsWith('<inline script ')) assert.ok(isPackaged(packaged, file), `${file} must ship with the landing`);
    // The locale module also exports unrelated legacy profile API helpers.
    // Its analytics signatures are checked here; actual calls on load and
    // copy are checked by the request recorder rather than banning exports.
    if (file !== 'analytics.js') assertNoTracking(source, file, { pageOwned: file !== 'onboarding.js' });
  }
}

describe('public assistant connection', () => {
  for (const [file, root] of [['Caddyfile', 'LANDING_ROOT'], ['Caddyfile.local', 'LOCAL_LANDING_ROOT']]) {
    test(`${file} serves the public HTML without app isolation headers`, () => {
      const handle = block(caddy(file), `handle ${pagePath}`);
      assert.match(handle, new RegExp(`^\\s*root\\s+\\*\\s+\\{\\$${root}(?::[^}]+)?\\}\\s*$`, 'm'));
      assert.match(handle, /^\s*rewrite\s+\*\s+\/connect-ai-assistant\.html\s*$/m);
      assert.match(handle, /^\s*file_server\b/m);
      assert.doesNotMatch(handle, /Cross-Origin-(?:Opener|Embedder)-Policy/i);
    });
  }

  test('local Caddy serves all assistant scripts even when Flutter owns the root', () => {
    const source = caddy('Caddyfile.local');
    const paths = [...source.matchAll(/^\s*@(?:landing_config|assistant_locale_modules) path (.+)$/gm)]
      .flatMap(([, list]) => list.trim().split(/\s+/));
    const scripts = scriptFiles(parsePage(readLandingFile(assistantPage)));
    for (const file of scripts.keys()) {
      if (!file.startsWith('<inline script ')) assert.ok(paths.includes(`/${file}`), `Missing route for ${file}`);
    }
  });

  test('the local Flutter catch-all leaves the public page and legal documents alone', () => {
    const matcher = block(caddy('Caddyfile.local'), '@use_flutter');
    const excluded = matcher.match(/^\s*not\s+path\s+(.+)$/m)?.[1].trim().split(/\s+/) ?? [];
    for (const path of ['/privacy', '/terms/ai-assistants', pagePath]) {
      assert.ok(excluded.includes(path), `The local Flutter matcher must exclude ${path}`);
    }
  });

  test('English browsers see the English heading by default', async () => {
    checkLocale((await visit('en')).body, 'en');
  });

  test('the explicit Russian URL overrides an English browser', async () => {
    checkLocale((await visit('ru')).body, 'ru');
  });

  test('Russian browsers see the Russian heading without a language query', async () => {
    checkLocale((await visit('ru', { search: '', languages: ['ru-RU'] })).body, 'ru');
  });

  test('the page uses the shared landing locale selection', () => {
    const scripts = scriptFiles(parsePage(readLandingFile(assistantPage)));
    assert.ok(scripts.has('onboarding.js'), 'Reuse the landing locale module');
    assert.ok([...scripts].some(([file, source]) => file !== 'onboarding.js' &&
      /\b(?:initLocale|pickLocale)\s*\(/.test(source)), 'Call the shared locale selector');
  });

  test('the deploy-time config declares and documents the connector URL override', () => {
    connectorConfigKey();
  });

  test('the page and its code do not hardcode a Tentura MCP origin', () => {
    const html = readLandingFile(assistantPage);
    assert.doesNotMatch(html, /tentura\.io\/mcp/i);
    for (const [file, source] of scriptFiles(parsePage(html))) {
      // Deployment-specific URLs belong in config, not the page code.
      if (file !== 'config.js' && file !== 'config.local.js') {
        assert.doesNotMatch(source, /tentura\.io\/mcp/i, file);
      }
    }
  });

  for (const [locale, words] of Object.entries(locales)) {
    test(`${locale} explains permission limits, approval and the ordered revocation path`, async () => {
      const text = copyOf((await visit(locale)).body);
      const copy = sentences(text, locale);
      assert.ok(copy.some((line) => words.assistantActs.test(line) && words.rights.test(line)),
        'Explain that the assistant itself acts within the user’s own permissions');
      assert.ok(copy.some((line, index) => words.approval.test(line) &&
        (words.assistantActs.test(line) ||
          (words.assistantActs.test(copy[index - 1] ?? '') && words.assistantContinues.test(line)))),
        'Tie user-approved confirmations to the assistant’s actions');
      assert.match(text, words.revoke, 'Explain that access can be revoked at any time');
      assert.match(text, words.path, 'Use the actual settings labels in navigation order');
    });

    for (const [url, configFile] of [[devUrl, 'config.local.js'], [prodUrl, 'config.js']]) {
      test(`${locale} displays the connector URL from ${configFile} verbatim`, async () => {
        const { body } = await visit(locale, { url, configFile });
        assert.equal(displayedUrl(body), url);
      });
    }

    for (const [state, omitUrl] of [['empty', false], ['omitted', true]]) {
      test(`${locale} uses the current origin when the connector URL is ${state}`, async () => {
        const { body, urlKey } = await visit(locale, { url: '', omitUrl });
        assert.equal(Object.hasOwn(window.TENTURA, urlKey), !omitUrl, `Expected ${state} config key`);
        assert.equal(displayedUrl(body), `${origin}/mcp`);
      });
    }

    test(`${locale} copies the visible connector URL exactly once`, async () => {
      const { body, copies, requests } = await visit(locale, { url: prodUrl });
      const url = displayedUrl(body);
      assert.equal(url, prodUrl);
      const button = body.querySelectorAll('button').find((node) =>
        isVisible(body, node) && words.copy.test(copyOf(node)));
      assert.ok(button && !button.disabled, 'Expected a visible, enabled, labelled copy button');
      const [before, after] = copyOf(body, (node) => node === button ? '\u0000' : undefined).split('\u0000');
      assert.ok(before.replace(/[\s\p{P}]+$/u, '').endsWith(url) ||
        after?.replace(/^[\s\p{P}]+/u, '').startsWith(url),
        'The connector URL and copy control should be together in the visible reading order');
      assert.deepEqual(copies, [], 'Do not write to the clipboard before the user clicks');
      button.click();
      assert.deepEqual(copies, [url]);
      assert.deepEqual(requests, [], 'Opening the page and copying must not send extra requests');
    });

    test(`${locale} gives setup steps for the verified Claude clients only`, async () => {
      const { body } = await visit(locale);
      const text = copyOf(body);
      const code = surroundingCopy(body, /\bClaude Code\b/i);
      const web = surroundingCopy(body, /\bclaude\.ai\b/i);
      assert.match(code, words.codeSetup, 'Give a Claude Code server setup step');
      assert.match(web, words.customConnector, 'Name the claude.ai custom connector option');
      assert.match(web, words.webSetup, 'Show how to set up a claude.ai custom connector');
      assert.match(text, words.unverified, 'Explain other clients may work but have not been verified');
      const otherClient = /Claude\s+(?:Desktop|mobile|для\s+(?:телефон|мобильн))|\bgrok(?:bot)?\b|мобильн[а-яё]*\s+(?:верси[а-яё]*\s+)?Claude/i;
      for (const sentence of sentences(text, locale)) {
        for (const clause of sentence.split(/;|\s+(?:but|however)\s+|,\s*(?:но|а|однако)\s+/i)) {
          if (!otherClient.test(clause)) continue;
          assert.ok(!words.statusClaim.test(clause) || words.caveat.test(clause),
            `Do not present an unverified client as supported: ${clause}`);
        }
      }
    });

    test(`${locale} describes current read and lookup tools and points to the scope guide`, async () => {
      const { body } = await visit(locale);
      const text = copyOf(body);
      assert.match(text, words.read);
      assert.match(text, words.lookup);
      assert.match(text, words.noWrite, 'Do not present general write tools as available');
      assert.match(text, /\btentura_guide\b/);
      assert.match(text, words.scopes);
      assert.doesNotMatch(text, /\btentura_(?!guide\b)\w+/);
    });

    test(`${locale} exposes legal links and has no broken relative links`, async () => {
      const { body } = await visit(locale);
      const anchors = body.querySelectorAll('a');
      const hrefs = anchors.filter((link) => isVisible(body, link) && copyOf(link))
        .map((link) => link.getAttribute('href'));
      for (const path of ['/privacy', '/terms/ai-assistants']) {
        assert.ok(hrefs.includes(path), `Expected a visible link to ${path}`);
      }
      const source = caddy('Caddyfile');
      const routes = new Set([...source.matchAll(/^\s*handle\s+(\/[^\s]*)\s*\{/gm)].map((m) => m[1]));
      if (/^\s*path\s+\/\s*$/m.test(block(source, '@publicRoot'))) {
        block(source, 'handle @publicRoot');
        routes.add('/');
      }
      for (const link of anchors) {
        const href = link.getAttribute('href');
        if (href === null || /^(?:[a-z][\w+.-]*:|\/\/)/i.test(href)) continue;
        const { pathname, hash } = new URL(href, `${origin}${pagePath}`);
        if (pathname === pagePath && hash) {
          assert.ok(document.getElementById(decodeURIComponent(hash.slice(1))), `Broken fragment: ${href}`);
        }
        assert.ok(routes.has(pathname) || statSync(new URL(landingFile(href), landingRoot), {
          throwIfNoEntry: false,
        })?.isFile(), `No landing route or file resolves ${href}`);
      }
    });
  }

  test('only same-origin packaged assets and existing landing analytics can load', () => {
    checkAssetsAndTracking(parsePage(readLandingFile(assistantPage)), tarFiles('pipeline.yml'));
  });
});
