import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { runInThisContext } from 'node:vm';

import { FakeNode, installBrowserFake } from '../landing_browser_fake.mjs';

export const landingRoot = new URL('../../', import.meta.url);
export const repoRoot = new URL('../../', landingRoot);
export const assistantPage = 'connect-ai-assistant.html';
export const pagePath = '/connect-ai-assistant';
export const origin = 'https://x.test';

export function readLandingFile(file) {
  const url = new URL(file, landingRoot);
  assert.ok(existsSync(url), `${file} must exist in the landing files`);
  return readFileSync(url, 'utf8');
}

export function landingFile(ref, base = pagePath) {
  assert.doesNotMatch(ref.trim(), /^(?:[a-z][\w+.-]*:|[\\/]{2})/i, `Not a relative landing file: ${ref}`);
  const url = new URL(ref, new URL(base, origin));
  assert.equal(url.origin, origin, `Not a same-origin landing file: ${ref}`);
  return decodeURIComponent(url.pathname.slice(1));
}

const rawTextTags = 'script|style|title';
const voidTags = new Set('AREA BASE BR COL EMBED HR IMG INPUT LINK META PARAM SOURCE TRACK WBR'.split(' '));
const entities = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', copy: '©', rarr: '→', mdash: '—', ndash: '–' };
const decode = (text) => text.replace(/&(#x[\da-f]+|#\d+|\w+);/gi, (entity, value) => {
  if (value.startsWith('#')) {
    const hex = value[1].toLowerCase() === 'x';
    return String.fromCodePoint(parseInt(value.slice(hex ? 2 : 1), hex ? 16 : 10));
  }
  return entities[value] ?? entity;
});

class PageNode extends FakeNode {
  // The live value set by a script overrides the default from the markup.
  _value = undefined;
  set value(value) { this._value = String(value); }
  get value() {
    if (this._value !== undefined) return this._value;
    if (this.tagName === 'TEXTAREA' || this.tagName === 'OUTPUT') return this.textContent;
    return this.getAttribute('value') ?? '';
  }

  set innerHTML(html) { parseInto(this, html); }
  set id(value) { this.setAttribute('id', value); }
  get id() { return this.getAttribute('id') ?? ''; }
  set href(value) { this.setAttribute('href', value); }
  get href() { return this.getAttribute('href'); }
  set lang(value) { this.setAttribute('lang', value); }
  get lang() { return this.getAttribute('lang') ?? ''; }
  removeAttribute(key) {
    super.removeAttribute(key);
    if (key === 'hidden') this.hidden = false;
  }
}

// Just the nested markup needed by the landing fake, not a browser HTML/layout
// engine. Treat script and style bodies as raw text instead of parsing JS/CSS.
function parseInto(root, html) {
  root.replaceChildren();
  const stack = [root];
  const tag = new RegExp(
    `<!--[\\s\\S]*?-->|<!doctype[^>]*>|<(?:(${rawTextTags})\\b([^>]*?)>([\\s\\S]*?)<\\/\\1\\s*>|(/?)([a-z][\\w-]*)((?:"[^"]*"|'[^']*'|[^'">])*?)>)|[^<]+|<`, 'gi',
  );
  for (const [token, rawName, rawAttrs, rawBody, closing, name, attrs] of html.matchAll(tag)) {
    const parent = stack.at(-1);
    const tagName = (rawName ?? name)?.toUpperCase();
    if (closing) {
      const index = stack.findLastIndex((node) => node.tagName === tagName);
      if (index > 0) stack.length = index;
    } else if (tagName) {
      const node = new PageNode(1, tagName);
      for (const [, key, quoted, single, bare] of (rawAttrs ?? attrs).matchAll(
        /([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g,
      )) {
        const value = decode(quoted ?? single ?? bare ?? '');
        node.setAttribute(key.toLowerCase(), value);
        if (key === 'class') node.className = value;
        if (key === 'disabled') node.disabled = true;
      }
      parent.append(node);
      if (rawName) node.textContent = rawBody;
      else if (!voidTags.has(tagName)) stack.push(node);
    } else if (!token.startsWith('<!')) {
      const node = new FakeNode(3);
      node.data = decode(token);
      parent.append(node);
    }
  }
  return root;
}

export function parsePage(html) {
  return parseInto(new PageNode(1, '#DOCUMENT'), html);
}

export function pageAssets(page) {
  return [
    ...page.querySelectorAll('script').map((node) => node.getAttribute('src')),
    ...page.querySelectorAll('link').map((node) => node.getAttribute('href')),
  ].filter((ref) => ref !== null);
}

export function tarFiles(workflow) {
  const source = readFileSync(new URL(`.github/workflows/${workflow}`, repoRoot), 'utf8');
  const list = source.replace(/\\\r?\n[ \t]*/g, ' ')
    .match(/\btar\s+[^\r\n]*?\s-C\s+packages\/landing\s+([^\r\n]+)/);
  assert.ok(list, `${workflow} must package the landing`);
  return new Set(list[1].trim().split(/\s+/));
}

export function isPackaged(files, file) {
  return files.has(file) || [...files].some((entry) => file.startsWith(`${entry}/`));
}

// Walk local static module imports (including side-effect imports and reexports)
// and literal dynamic imports, not arbitrary strings in instructional text.
const moduleRefs = /(?:\bfrom\s*|\bimport\s*(?:\(\s*)?)(['"])([^'"\s]+)\1/g;

export function scriptFiles(page) {
  const seen = new Map();
  function collect(file, source) {
    if (seen.has(file)) return;
    seen.set(file, source);
    for (const [, , ref] of source.matchAll(moduleRefs)) {
      assert.match(ref, /^(?:\.\.?\/|\/)/, `Not a local module in ${file}: ${ref}`);
      const dependency = landingFile(ref, `/${file}`);
      collect(dependency, readLandingFile(dependency));
    }
  }
  for (const [index, node] of page.querySelectorAll('script').entries()) {
    const src = node.getAttribute('src');
    if (src === null) collect(`<inline script ${index + 1}>`, node.textContent);
    else {
      const file = landingFile(src);
      collect(file, readLandingFile(file));
    }
  }
  return seen;
}

export async function renderStaticPage(html, { search, languages, config, configFile, omitConfigKeys = [], clipboard, fetchResponse }) {
  installBrowserFake({ pathname: pagePath, search, languages, fetchResponse });
  const page = parsePage(html);
  const body = page.querySelector('body');
  const ready = [];
  assert.ok(body, 'The public page has a body');
  Object.assign(location, { origin, href: `${origin}${pagePath}${search}` });
  navigator.clipboard = clipboard;
  Object.assign(document, {
    body,
    documentElement: page.querySelector('html'),
    getElementById: (id) => page.querySelector(`#${id}`),
    querySelector: (selector) => page.querySelector(selector),
    querySelectorAll: (selector) => page.querySelectorAll(selector),
    createElement: (tag) => new PageNode(1, tag.toUpperCase()),
    readyState: 'loading',
    addEventListener(type, fn) { if (type === 'DOMContentLoaded') ready.push(fn); },
  });
  // The fake config is injected where the deployment would supply it, not in
  // the DOM. Copy tests must read the URL the page actually rendered.
  function applyConfig(file) {
    if (configFile && configFile !== file) return;
    Object.assign(window.TENTURA, config);
    for (const key of omitConfigKeys) delete window.TENTURA[key];
  }
  const modules = [];
  for (const script of page.querySelectorAll('script')) {
    const src = script.getAttribute('src');
    const file = src === null ? null : landingFile(src);
    const source = file === null ? script.textContent : readLandingFile(file);
    const type = script.getAttribute('type');
    const runtimeConfig = file === 'config.js' || file === 'config.local.js';
    if (runtimeConfig && type !== 'module') {
      // Isolate the two deployment overlays. Each scenario supplies one override.
      runInThisContext(source, { filename: file });
      applyConfig(file);
    } else if (type === 'module') {
      modules.push({ file, source });
    } else if (!type || /^(?:text|application)\/javascript$/.test(type)) {
      runInThisContext(source, { filename: file ?? assistantPage });
    }
  }
  document.readyState = 'interactive';
  for (const { file, source } of modules) {
    const spec = file === null
      ? `data:text/javascript,${encodeURIComponent(source.replace(moduleRefs, (match, quote, ref) =>
        match.replace(`${quote}${ref}${quote}`, `${quote}${new URL(landingFile(ref), landingRoot)}${quote}`),
      ))}`
      : new URL(file, landingRoot).href;
    await import(`${spec}#visit-${nextVisit++}`);
    if (file === 'config.js' || file === 'config.local.js') applyConfig(file);
  }
  for (const fn of ready) await fn();
  document.readyState = 'complete';
  return body;
}

let nextVisit = 0;

const hidden = (node) => node.hidden || /^(?:SCRIPT|STYLE|TEMPLATE|NOSCRIPT)$/.test(node.tagName) ||
  (node.tagName === 'INPUT' && /^hidden$/i.test(node.getAttribute('type') ?? '')) ||
  /(?:display\s*:\s*none|visibility\s*:\s*hidden)/i.test(node.getAttribute('style') ?? '');

export function isVisible(root, target) {
  if (hidden(root)) return false;
  return root === target || root.children.some((node) => isVisible(node, target));
}

export function visibleText(node, replace = () => undefined) {
  if (node.nodeType === 3) return node.data;
  if (hidden(node)) return '';
  const replacement = replace(node);
  if (replacement !== undefined) return replacement;
  if (/^(?:INPUT|TEXTAREA|OUTPUT)$/.test(node.tagName)) return node.value;
  return node.children.map((child) => visibleText(child, replace)).join(' ');
}

export const copyOf = (node, replace) => visibleText(node, replace).replace(/\s+/g, ' ').trim();
