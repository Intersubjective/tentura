import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { renderLanding } from './landing_browser_fake.mjs';

const internalTerm = /\bphantoms?\b/i;

async function privacyLinks(language, search, sample) {
  const card = await renderLanding(
    { pathname: '/', search, languages: ['en-US'] },
    sample,
  );
  assert.equal(document.documentElement.lang, language);
  const app = document.getElementById('app');
  return [card, app].flatMap((root) =>
    root.querySelectorAll('a').flatMap((link) => {
      const href = link.getAttribute('href') ?? link.href ?? '';
      const mailbox = /^mailto:([^?\s@]+@[^?\s@]+\.[^?\s@]+)(?:\?.*)?$/i.exec(href);
      if (!mailbox || !link.isShownIn(root)) return [];
      if (link.textContent.trim() !== mailbox[1]) return [];
      let contactCopy = link.textContent;
      root.walk((node) => {
        if (node.children.includes(link) && node !== root) {
          contactCopy = node.textContent;
        }
      });
      return [{ address: mailbox[1], copy: contactCopy }];
    }),
  );
}

for (const [language, search] of [['en', ''], ['ru', '?lang=ru']]) {
  test(`landing in ${language} shows a privacy email link labeled with its address`, async () => {
    const links = await privacyLinks(language, search, `privacy-contact-${language}`);
    assert.ok(links.length, 'Expected a visible mailto link labeled with its address');
    for (const { copy } of links) assert.doesNotMatch(copy, internalTerm);
  });
}

test('deletion runbook documents both lookups and uses public wording with requesters', async () => {
  const docs = fileURLToPath(new URL('../../../docs/', import.meta.url));
  const command = /\bdart\s+(?:run\s+)?(?:packages\/server\/)?bin\/utils\/delete_phantom\.dart\b/;
  const runbooks = readdirSync(docs, { recursive: true, withFileTypes: true })
    .filter((entry) =>
      entry.isFile() &&
      entry.name.endsWith('.md') &&
      entry.name !== 'issue-781-phantoms-architecture.md')
    .map((entry) => readFileSync(join(entry.parentPath, entry.name), 'utf8'))
    .filter((markdown) => command.test(markdown));

  assert.ok(runbooks.length, 'Expected a runbook under docs/ invoking delete_phantom.dart');

  const english = await privacyLinks('en', '', 'runbook-contact-en');
  const russian = await privacyLinks('ru', '?lang=ru', 'runbook-contact-ru');
  const addresses = english.map(({ address }) => address)
    .filter((address) => russian.some((link) => link.address === address));

  const runbook = runbooks.find((markdown) => {
    const invocations = markdown.replace(/\\\r?\n\s*/g, ' ').split(/\r?\n/)
      .filter((line) => command.test(line));
    const email = invocations.some((line) => /\s--email(?:=|\s+)\S/.test(line));
    const nameAndOwner = invocations.some((line) =>
      /\s--name(?:=|\s+)\S/.test(line) && /\s--owner(?:=|\s+)\S/.test(line));
    return email && nameAndOwner && addresses.some((address) => markdown.includes(address));
  });
  assert.ok(runbook, 'Expected both command invocations and the address shown in both locales in one runbook');

  // The runbook has no prescribed requester section, so check the prose and
  // any reply templates. Shell and console examples can quote internal output.
  const prose = runbook.replace(
    /^ {0,3}(`{3,}|~{3,})(?:bash|sh|shell|console)\b[^\n]*\n[\s\S]*?^ {0,3}\1[ \t]*\r?$/gm,
    '',
  );
  assert.doesNotMatch(prose, internalTerm, 'Expected requester-safe wording in the runbook');
});
