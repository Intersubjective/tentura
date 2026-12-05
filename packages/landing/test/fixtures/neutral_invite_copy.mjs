import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const expected = JSON.parse(readFileSync(new URL('./neutral_invite_copy.json', import.meta.url), 'utf8'));

const patterns = {
  en: {
    invite: /\binvit(?:e|ation)\b/i,
    availability: /unavailable|not available|isn['’]t available/i,
    cannotOpen: /(?:can['’]t|cannot|could not) (?:be )?open/i,
    forbidden: /(?:couldn|can)['’]t find|cannot find|not found|blocked/i,
  },
  ru: {
    invite: /приглашени/iu,
    availability: /недоступ|не доступ/iu,
    cannotOpen: /не (?:удалось|можно) открыть|нельзя открыть/iu,
    forbidden: /не нашли|не найден|не удалось найти|заблокир/iu,
  },
};

export function assertNeutralInviteCopy(language, { heading, body }) {
  const { invite, availability, cannotOpen, forbidden } = patterns[language];
  assert.match(heading, invite);
  assert.ok(availability.test(heading) || cannotOpen.test(heading), heading);
  assert.doesNotMatch(heading, forbidden);
  assert.doesNotMatch(body, forbidden);
  assert.match(body, invite);
  assert.match(body, availability);
  // Flutter asserts the same fixture against the rendered SnackBar.
  assert.equal(body, expected[language]);
}
