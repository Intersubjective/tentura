// Behavioural checks for the pre-Flutter loading shell in web/index.html (#1487).
//
//   node --test packages/client/test/web/web_bootstrap_splash_test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const root = join(dirname(fileURLToPath(import.meta.url)), '../../web/index.html');
const index = readFileSync(root, 'utf8');

function extractScript(id) {
  const m = index.match(
    new RegExp(`<script id="${id}">([\\s\\S]*?)</script>`),
  );
  assert.ok(m, `${id} not found in web/index.html`);
  return m[1];
}

function makeDom() {
  const nodes = new Map();
  const rootEl = {
    id: 'web-bootstrap-status',
    classList: { tokens: new Set(), add(n) { this.tokens.add(n); } },
    setAttribute() {},
    remove() {
      nodes.delete('web-bootstrap-status');
    },
  };
  nodes.set('web-bootstrap-status', rootEl);
  nodes.set('web-bootstrap-status-text', {
    id: 'web-bootstrap-status-text',
    textContent: '',
  });
  nodes.set('web-bootstrap-hint', { id: 'web-bootstrap-hint', textContent: '' });
  const body = { style: { background: '' } };
  return {
    nodes,
    document: {
      getElementById: (id) => nodes.get(id) ?? null,
      body,
    },
    body,
  };
}

test('init picks RU copy and schedules the slow-connection hint', () => {
  const dom = makeDom();
  let timerCb;
  const ctx = {
    document: dom.document,
    navigator: { language: 'ru-RU' },
    webBootstrapHintTimer: null,
    window: {
      setTimeout: (fn, ms) => {
        assert.equal(ms, 5000);
        timerCb = fn;
        return 42;
      },
    },
  };
  vm.runInNewContext(extractScript('splash-screen-script'), ctx);
  vm.runInNewContext(extractScript('web-bootstrap-status-script'), ctx);
  assert.equal(
    dom.nodes.get('web-bootstrap-status-text').textContent,
    'Загрузка…',
  );
  assert.equal(ctx.webBootstrapHintTimer, 42);
  timerCb();
  assert.ok(
    dom.nodes.get('web-bootstrap-status').classList.tokens.has(
        'web-bootstrap-hint-visible',
      ),
  );
});

test('removeSplashFromWeb clears the timer and removes bootstrap status', () => {
  const dom = makeDom();
  dom.nodes.set('splash', { remove() { dom.nodes.delete('splash'); } });
  let cleared = false;
  const ctx = {
    document: dom.document,
    webBootstrapHintTimer: 99,
    clearTimeout: (id) => {
      assert.equal(id, 99);
      cleared = true;
    },
  };
  vm.runInNewContext(extractScript('splash-screen-script'), ctx);
  vm.runInNewContext('removeSplashFromWeb();', ctx);
  assert.ok(cleared);
  assert.equal(dom.nodes.get('web-bootstrap-status'), undefined);
});