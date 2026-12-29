import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const ruBlock = /<div\b[^>]*\blang="ru"[^>]*>([\s\S]*?)<\/div>/gi;
const prose = (text) => text.replace(/<[^>]+>/g, ' ').replace(/[*`]/g, '')
  .replace(/&(?:rsquo|apos|#39);/g, '’').replace(/\s+/g, ' ').trim();
const translations = (text) => ({
  en: prose(text.replace(ruBlock, ' ')),
  ru: prose([...text.matchAll(ruBlock)].map((match) => match[1]).join(' ')),
});

const privacy = {
  en: {
    'the author is named': /(?=[^.!?]*(?:author|person who wrote))(?=[^.!?]*\bname\b)[^.!?]+/i,
    'the author’s wording is shown': /(?=[^.!?]*(?:author|person who wrote))(?=[^.!?]*(?:words|text|wording))[^.!?]+/i,
    'only after the described person approves this exact text': /(?=[^.!?]*(?:only (?:after|if|once)|not[^.!?]*until))(?=[^.!?]*(?:person (?:described|it is about)|subject))(?=[^.!?]*approv)(?=[^.!?]*(?:exact|specific|same) (?:text|words|wording|version))[^.!?]+/i,
    'viewers must be able to see both people': /(?:must|only)[^.!?]*(?:see|view|access)[^.!?]*(?:both|the author and the person)/i,
    'the return note is only for the author': /(?=[^.!?]*(?:return|response|reply) note)(?=[^.!?]*\bonly\b)(?=[^.!?]*author)[^.!?]+/i,
    'linked Request restricted to readers': /(?=[^.!?]*linked Request)(?=[^.!?]*\bonly\b)(?=[^.!?]*(?:read|access|view) (?:it|the Request))[^.!?]+/i,
  },
  ru: {
    'the author is named': /(?=[^.!?]*автор)(?=[^.!?]*им[яени])[^.!?]+/iu,
    'the author’s wording is shown': /(?=[^.!?]*автор)(?=[^.!?]*(?:слов|текст|формулировк))[^.!?]+/iu,
    'only after the described person approves this exact text': /(?=[^.!?]*только (?:после|когда|если))(?=[^.!?]*(?:о ком|о котором|которого опис|описанн))(?=[^.!?]*одобр)(?=[^.!?]*(?:точн|именно|этот|конкретн)[^.!?]*(?:текст|формулировк))[^.!?]+/iu,
    'viewers must be able to see both people': /(?=[^.!?]*(?:только|должен|должны|необходим))(?=[^.!?]*(?:обоих|оба профиля|автор[^.!?]*и (?:того|человек)))(?=[^.!?]*(?:доступ|видеть|просмотр))[^.!?]+/iu,
    'the return note is only for the author': /(?=[^.!?]*(?:ответн[а-я]* записк|записк[а-я]* с ответ))(?=[^.!?]*только)(?=[^.!?]*автор)[^.!?]+/iu,
    'linked Request restricted to readers': /(?=[^.!?]*связанн[^.!?]*запрос)(?=[^.!?]*только)(?=[^.!?]*(?:прочитать|доступ))[^.!?]+/iu,
  },
};

const assistantAccess = {
  en: {
    'the assistant reads the same visible statements': /(?=[^.!?]*assistants?)(?=[^.!?]*statements?)(?=[^.!?]*(?:same|the statements (?:you|their users?)|only statements))(?=[^.!?]*(?:can (?:see|read|view)|visible))[^.!?]+/i,
    'granted permissions bound statement access': /(?=[^.!?]*assistants?)(?=[^.!?]*(?:with(?:in)?|subject to|under)[^.!?]*(?:permission|scope|grant))(?=[^.!?]*statements?)[^.!?]+/i,
    'the assistant cannot approve on the user’s behalf': /(?=[^.!?]*assistants?)(?=[^.!?]*(?:cannot|can’t|must not|may not|never)[^.!?]*approv)[^.!?]+/i,
  },
  ru: {
    'the assistant reads the same visible statements': /(?=[^.!?]*помощник)(?=[^.!?]*запис)(?=[^.!?]*(?:те же|которые|доступные))(?=[^.!?]*(?:доступ|вид|чита))[^.!?]+/iu,
    'granted permissions bound statement access': /(?=[^.!?]*помощник)(?=[^.!?]*запис)(?=[^.!?]*(?:в пределах|при наличии|с уч[её]том)[^.!?]*(?:разрешен|прав|доступ))[^.!?]+/iu,
    'the assistant cannot approve on the user’s behalf': /(?=[^.!?]*помощник)(?=[^.!?]*(?:не может|не вправе|нельзя|не разрешено)[^.!?]*одобр)[^.!?]+/iu,
  },
};

const actions = {
  en: { submit: 'submit|send', edit: 'edit|revise', withdraw: 'withdraw', remove: 'remove', report: 'report' },
  ru: { submit: 'отправля|отправи|пода', edit: 'редактир|измен', withdraw: 'отзыва|отозва', remove: 'удаля|удали|снима|снять', report: 'жалова|жалоб|сообщ' },
};

const retiredDisclosure = /help[- ]tag|тег[а-я]* помощи/iu;
const heldDigest = /(?=[^.!?]*(?:statements?|запис[еиь]))(?=[^.!?]*(?:review|approv|одобр|проверк))(?=[^.!?]*(?:email|digest|письм|рассылк|дайджест))[^.!?]+/iu;
const unqualifiedWriteDenial = /(?:^|[.!?]\s+)(?:general|released)\s+(?:write|publishing)[^.!?]*(?:not currently|not offered|not released)[^.!?]*(?:[.!?]|$)/i;
const statementHeading = /\bstatements\b/i;
const onlyApproveInApp = {
  en: /(?:an? |your |connected )assistant (?:can|may|is (?:able|allowed) to) approve (?:a |the |your )?statement/i,
  ru: /помощник (?:может|вправе) одобрить (?:эту )?запись/iu,
};

for (const artifact of ['source', 'published']) {
  test(`${artifact} privacy policy explains statement visibility, confidentiality and permitted assistant actions in English and Russian`, () => {
    const text = artifact === 'source'
      ? read('../../../docs/legal/privacy.md') : read('../privacy.html');
    const heading = artifact === 'source' ? /^#{2,6}\s+(.+)$/gm : /<h[2-6]\b[^>]*>([\s\S]*?)<\/h[2-6]>/g;
    const headings = [...text.matchAll(heading)];
    const index = headings.findIndex((match) => statementHeading.test(prose(match[1])));
    const section = index < 0 ? '' : text.slice(headings[index].index, headings[index + 1]?.index);
    const local = translations(section);
    const whole = translations(text);
    const missing = [];
    if (!section) missing.push('replace the help-tag section with a section on statements about people');
    for (const locale of ['en', 'ru']) {
      for (const [label, pattern] of Object.entries(privacy[locale])) {
        if (!pattern.test(local[locale])) missing.push(`${locale}: ${label}`);
      }
      for (const [label, pattern] of Object.entries(assistantAccess[locale])) {
        if (!pattern.test(whole[locale])) missing.push(`${locale}: ${label}`);
      }
      const assistant = locale === 'en' ? 'assistant|they' : 'помощник|он|ему';
      const statement = locale === 'en' ? 'statement|them' : 'запис|их';
      const permitted = locale === 'en' ? 'permi|scope|authoris|authoriz|grant' : 'разрешен|соглас|полномоч|прав';
      for (const [action, verb] of Object.entries(actions[locale])) {
        const sentence = new RegExp(`(?=[^.!?]*(?:${assistant}))(?=[^.!?]*(?:${statement}))(?=[^.!?]*(?:${permitted}))(?=[^.!?]*(?:${verb}))[^.!?]+`, 'iu');
        if (!sentence.test(whole[locale])) missing.push(`${locale}: assistant ${action} with permission`);
      }
      if (retiredDisclosure.test(local[locale])) missing.push(`${locale}: retired help-tag disclosure`);
      if (heldDigest.test(whole[locale])) missing.push(`${locale}: do not disclose the held statement review email digest`);
      if (onlyApproveInApp[locale].test(whole[locale])) missing.push(`${locale}: contradicts assistant approval boundary`);
    }
    if (retiredDisclosure.test(prose(headings.map((match) => match[1]).join(' ')))) missing.push('remove the help-tag heading');
    for (const match of whole.en.matchAll(new RegExp(unqualifiedWriteDenial.source, 'gi'))) {
      if (!/except|apart from|other than|statement/i.test(match[0])) missing.push('unqualified denial of released statement writes');
    }
    assert.deepEqual(missing, []);
  });

  test(`${artifact} AI addendum limits assistants to visible statements and leaves approval to the person in both languages`, () => {
    const text = artifact === 'source'
      ? read('../../../docs/legal/terms-ai-assistants.md') : read('../terms-ai.html');
    const copy = translations(text);
    const missing = [];
    for (const locale of ['en', 'ru']) {
      for (const [label, pattern] of Object.entries(assistantAccess[locale])) {
        if (!pattern.test(copy[locale])) missing.push(`${locale}: ${label}`);
      }
      if (retiredDisclosure.test(copy[locale])) missing.push(`${locale}: old help-tag disclosure`);
      if (onlyApproveInApp[locale].test(copy[locale])) missing.push(`${locale}: contradicts assistant approval boundary`);
    }
    for (const match of copy.en.matchAll(new RegExp(unqualifiedWriteDenial.source, 'gi'))) {
      if (!/except|apart from|other than|statement/i.test(match[0])) missing.push('unqualified denial of released statement writes');
    }
    assert.deepEqual(missing, []);
  });
}
