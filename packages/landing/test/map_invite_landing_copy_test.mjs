import assert from 'node:assert/strict';
import test from 'node:test';
import { renderLanding } from './landing_browser_fake.mjs';

const code = 'Iabc123';
const owner = 'Vadim';

for (const [language, map, friendship] of [
  [
    'en-US',
    /\byou(?:['’]re| are)(?: now)? on Vadim['’]s map\b|\byou(?:['’]ll| will) be on Vadim['’]s map\b/iu,
    /wants to connect|become friends/iu,
  ],
  [
    'ru-RU',
    /вы (?:теперь |будете )?на карте (?:пользователя )?Vadim/iu,
    /хочет добавить вас в свою сеть|стать друзьями/iu,
  ],
]) {
  test(`a map invite explains whose map it is before an existing user accepts (${language})`, async () => {
    const card = await renderLanding(
      {
        pathname: `/invite/${code}`,
        languages: [language],
        preview: {
          inviter: { displayName: owner },
          codeStatus: 'available',
          callerStatus: 'existing-user',
          suggestedAction: 'accept-as-existing',
          phantomInvite: true,
        },
      },
      `existing-map-invite-${language}`,
    );

    const copy = [card.querySelector('h1'), ...card.querySelectorAll('p')]
      .filter((node) => node?.isShownIn(card))
      .map((node) => node.textContent)
      .join(' ');
    assert.ok(copy.includes(owner), 'the inviter is named');
    assert.match(
      copy,
      map,
      'the invite explains that accepting puts you on the named owner’s map',
    );
    assert.doesNotMatch(copy, friendship);
  });
}
