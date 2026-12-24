import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const oldDisclosure = /available without signing in to anyone who has their direct URL/i;
const imageTypes = /profile photos and images in Requests, Posts,? and Chats/i;
const signInRequired = /\b(?:only\b[^.!?]*\bsigned[- ]in|(?:must|requires?(?: users? to)?)\s+sign(?:ing)?[- ]in)\b/i;
const accessCheckedRoute = /\b(?:access[- ]checked|authenticated)\b[^.!?]*\b(?:route|endpoint|proxy)\b/i;

for (const [label, path] of [
  ['published policy', '../privacy.html'],
  ['policy source', '../../../docs/legal/privacy.md'],
]) {
  test(`${label} discloses sign-in and an access check for uploaded images`, () => {
    const text = readFileSync(new URL(path, import.meta.url), 'utf8')
      .replace(/<[^>]+>/g, ' ')
      .replace(/\*\*/g, '')
      .replace(/\s+/g, ' ');
    assert.ok(!oldDisclosure.test(text), `${label} still says anyone with the direct URL can see the images`);
    const disclosure = text.match(new RegExp(`[^.!?]*${imageTypes.source}[^.!?]*[.!?](?:[^.!?]+[.!?])?`, 'i'));
    assert.ok(disclosure, `${label} must name profile, Request, Post and Chat images`);
    assert.match(disclosure[0], signInRequired);
    assert.match(disclosure[0], accessCheckedRoute);
  });
}
