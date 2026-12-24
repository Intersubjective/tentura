import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const page = (name) => readFileSync(new URL(`../${name}.html`, import.meta.url), 'utf8');
const visibleText = (html) => html.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim();
const translationBlock = /<div lang="ru">([\s\S]+?)<\/div>/;

function helpTagSection() {
  const section = page('privacy').match(/<h3 id="help-tag-evidence">[^<]+<\/h3>([\s\S]*?)(?=<h[23]\b|<\/main>)/);
  assert.ok(section, 'Missing the help-tag evidence section');
  return section[1];
}

const english = [
  /profile,\s*View details/,
  /capability confirmations after a Request closes/,
  /forwarded a Request to or picked the person/,
  /who acted, when it happened and the circumstances/,
  /role in the Request/,
  /how the Request was forwarded or routed/,
  /name only if you can view that person under Tentura’s profile visibility and blocking rules\. Otherwise you see “someone in your network”/,
  /Request only if you can read its content\. Otherwise you see “a Request you cannot see”/,
  /access to both can see the name together with the Request/,
  /Events older than the applicable time limits are not shown/,
  /do not share the private labels you added[^.]*removed evidence[^.]*private routing mutes/,
  /Pairwise review notes, exact impact assessments and legacy review reasons are visible only to the person evaluated, not in help-tag details/,
  /when you forward a Request or confirm a capability that the action can be shown by name/,
];
const russian = [
  /Подробнее/,
  /подтверждения навыков после закрытия запроса/,
  /переслал запрос этому человеку или выбрал его/,
  /кто совершил действие, когда это произошло и при каких обстоятельствах/,
  /роль в запросе/,
  /как ему передали запрос/,
  /только если вам доступен профиль этого человека с учётом правил видимости и блокировок Tentura\. Иначе вы увидите «кто-то из вашей сети»/,
  /только если вы можете прочитать его содержание\. Иначе вы увидите «запрос, который вам недоступен»/,
  /вам доступны и профиль, и запрос, вы увидите имя вместе с запросом/,
  /События старше установленного срока не показываются/,
  /не показываются личные метки, которые вы добавили[^.]*записи об удалённых сведениях[^.]*личные настройки, ограничивающие подбор человека/,
  /Заметки из личных отзывов, точная оценка вклада и причины оценки, использованные в прежних версиях, видны только тому, кого оценили, и не отображаются в подробностях о теге помощи/,
  /При пересылке запроса или подтверждении навыка мы предупреждаем, что действие может быть показано с вашим именем/,
];

test('English privacy policy explains when help-tag details identify people and Requests', () => {
  const text = visibleText(helpTagSection().split('<div lang="ru">', 1)[0]);
  for (const disclosure of english) assert.match(text, disclosure);
});

test('Russian privacy policy explains when help-tag details identify people and Requests', () => {
  const translation = helpTagSection().match(translationBlock);
  assert.ok(translation, 'Missing the Russian disclosure marked with lang="ru"');
  const text = visibleText(translation[1]);
  for (const disclosure of russian) assert.match(text, disclosure);
});

test('published AI addendum describes the same help-tag visibility for assistants in both languages', () => {
  const addendum = page('terms-ai');
  const englishText = visibleText(addendum.split('<div lang="ru">', 1)[0]);
  assert.match(englishText, /within its granted permissions and Tentura’s disclosure restrictions, your assistant can see the same help-tag details you can see, with the same limits on showing names and Requests/i);
  const translation = addendum.match(translationBlock);
  assert.ok(translation, 'Missing the Russian assistant disclosure');
  const russianText = visibleText(translation[1]);
  assert.match(russianText, /в пределах выданных разрешений и ограничений Tentura на раскрытие данных ваш помощник может видеть те же сведения о тегах помощи, что и вы\. Для помощника действуют те же ограничения на показ имён и запросов/i);
});
