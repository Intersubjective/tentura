# Translating user-written text: deferred plan

**Status:** DEFERRED, 2026-12-25 (owner). Do not cut beads or start work until a trigger in §2 occurs.
**Issue:** [#1684](https://github.com/Intersubjective/tentura/issues/1684), in Backlog.
**Scope:** machine translation of text that people write: Requests, Posts, chat messages, forward notes, help offers, profiles. App copy (ARB files) is out of scope.
**Base:** code references were read on main `9b73f7beb`. Re-check them, and all prices, before starting.

## 1. Why it is deferred

A large part of the first users will be Russian speakers living in the Netherlands. They share a language, and the Russian UI is complete (3,201 of 3,201 ARB keys). Tentura has no public feed and people join by personal invitation, so early circles will mostly share a language.

Translation is therefore not a launch requirement. It becomes important when Tentura grows beyond that first group. The risk it addresses: someone who does not read Russian accepts an invitation, sees Russian Requests and leaves.

A Dutch UI is a separate decision and is also not needed for this launch. If Dutch speakers become a target group, the Dutch UI comes before translation.

## 2. When to reopen

Any one of these:

1. The first community whose members do not all read the same language.
2. Requests are regularly forwarded between people with different UI languages.
3. Invited people who do not read Russian leave after the first session noticeably more often than others.

Signals 2 and 3 need the user's language on the server. The UI language preference is stored on the device only. `notification_preference.locale` exists on the server; check that it is filled for everyone before relying on it.

## 3. Product decisions proposed

These are proposals, not owner decisions.

- **Button first.** The reader taps "Translate". Automatic translation comes later, per language.
- **The original is always one tap away**, and translated text is labelled: "Translated from Dutch · Show original".
- **"Languages I understand" is a setting.** The UI language is not enough: many Russian speakers read English.
- **First directions:** RU → EN and RU → NL. Support NL as a target even without a Dutch UI.
- **Never translate** names, mentions, URLs or tags.
- **Statements:** the author approved the original wording only, so a translation must be marked as unapproved.
- Translation covers reading only. It does not help people reply in another language.

**Cheap demand check.** A "Translate" menu item that opens Google Translate with the text costs 1–2 beads and needs no server work. The reader then sends someone else's text to Google, so the item must say so.

## 4. Architecture

### 4.1 Client: replace text in the entity, not in widgets

Strings stay strings. Do not convert text parameters to ids. Entities already have ids, so apply the translation to the entity just before display:

```dart
beacon.copyWith(title: tr.title, description: tr.description)
```

Widgets below, l10n phrases that embed the text, clamping and chat bubble measurement then work unchanged. There is one "Translate / Show original" control per entity.

**Main risk: a translation written back as the author's words.** Keep the original in cubit state and the translation in a separate display-only layer. Every write path must use the original: message edit, reply quote, "make a fact", plan copy, drafts. List these paths and cover each with a test.

Other client work:

- **Mentions.** Explicit mention spans are offsets into the body. Replace them with placeholders before translation and rebuild the spans afterwards. `_resolveMentions` in `room_message_tile.dart` already does a similar rebase.
- **Layout jumps.** A late translation changes text height and can move the chat scroll position. This matters mostly for automatic translation.
- **Memory cache.** Ferry defaults to `FetchPolicy.NoCache`, so the translation repository needs its own cache, keyed by `kind + id + lang + sourceHash`.
- **Text embedded by the server** (notification titles and excerpts, some system lines) is not covered and stays in the original at first.

### 4.2 GraphQL: one separate V2 operation

User text reaches the client both from Hasura tables (`beacon`, `user`, `beacon_forward_edge`, `beacon_help_offer`, `polling`) and from V2 (room messages, facts). Hasura cannot start a translation that does not exist yet. One V2 operation serves both paths and leaves existing queries alone:

```graphql
query Translations($refs: [TextRef!]!, $lang: String!) {
  translations(refs: $refs, lang: $lang) {
    kind
    id
    status        # ok | same_language | unavailable
    sourceLang
    fields { name text sourceHash }
    mentionSpans  # messages only
  }
}
```

- `TextRef` is `{ kind, id }`. The client sends ids, never text. Otherwise the endpoint is a free translator and bypasses visibility.
- `sourceHash` lets the client drop a translation of text that has since been edited.
- `unavailable` covers both "no access" and "does not exist", so ids do not leak.
- The operation goes directly to V2 (`isTenturaDirectOperation`), not through Hasura.
- If the extra round trip hurts in chat, `RoomMessageList` can later return translations that are already cached.

### 4.3 Server

- **Access.** Apply the same rule as for the original, by calling the existing SQL functions instead of writing the rules again:

| Kind | Rule for the original |
|---|---|
| Request, Post | `beacon_get_can_read_content` |
| Help offer | `beacon_get_can_read_involvement` |
| Forward note | sender or recipient only |
| Profile | not `user_hidden_for_viewer` |
| Chat message | the room access check used by `RoomMessageList` |

  Each kind needs a test: a viewer who cannot read the original cannot get its translation.
- **Cache table**, keyed by kind, id, field, target language and source hash. Delete rows with the source, including on account erasure. Do not expose the table in Hasura.
- **Provider port**, so the provider can be replaced.
- **Limits:** per-user rate limit, daily spending cap, maximum output length.
- **Prompt injection.** With an LLM, user text is untrusted input. The call gets no tools. A manipulated translation would still appear under the author's name, so include such cases in the quality check.
- **Language detection.** The alphabet separates RU from EN and NL. EN and NL need a real detector, or the provider's answer.

## 5. Privacy

Private text would go to a new recipient. Before release:

- sign a data processing agreement and prefer an EU region;
- add the provider to `docs/legal/privacy.md` and correct the sentence saying that Tentura itself does not call an AI model.

**Open owner question:** may text from private chats go to an external provider? Proposal: yes, but only when a reader taps "Translate". If not, stage 1 covers Requests, Posts and profiles only.

## 6. Cost

Assumption: 5,000 translated characters per monthly active user. Prices as of 2026-12-25.

| Active users per month | Gemini Flash-Lite | Google NMT | DeepL |
|---|---|---|---|
| 100 | ~$1 | $0 | ~$33 |
| 1,000 | $5–15 | ~$90 | ~$140 |
| 10,000 | $50–150 | ~$1,000 | ~$1,400 |

- **Gemini Flash-Lite:** $1–3 per million characters is our estimate, including prompt overhead for short messages. List prices per million tokens: 3.1 Flash-Lite $0.25 in, $1.50 out; 3.5 Flash-Lite $0.30 in, $2.50 out ([pricing](https://ai.google.dev/gemini-api/docs/pricing)).
- **Google NMT:** $20 per million characters, first 500,000 a month free ([pricing](https://cloud.google.com/translate/pricing)).
- **DeepL:** about $27.50 per million characters above the plan allowance. These figures come from [third-party reviews](https://www.eesel.ai/blog/en/deepl-pricing.md), not from DeepL.
- Translating everything in advance into every language would cost about four times more. Translate on demand.

**Rejected as the main option:** Chrome's built-in Translator API [does not work on mobile](https://developer.chrome.com/docs/ai/language-detection). A self-hosted model of about 4B parameters is unlikely to fit the 2-vCPU dev host (not measured).

**Proposed provider:** Gemini Flash-Lite, paid tier. Not yet checked: EU region availability, and quality on our own short mixed-language texts.

## 7. Stages

Rough estimates. Line counts include tests.

| Stage | Contents | Size |
|---|---|---|
| 0. Trial slice | Request screen and chat messages (`beacon`, `message`), button only | 2–3 beads |
| 1. Button | Adds forward notes, help offers and profiles, plus limits and the spending cap | 10–12 beads including stage 0, 3,000–4,500 lines |
| 2. Automatic | Per-language setting, "Translate this chat", cards in lists, push | 12–15 beads, 3,000–5,000 lines |
| 3. The rest | Facts, plans, polls, Statements, closure stories | 8–10 beads |

The trial slice comes first because it meets most of the hard parts: mentions, bubble measurement, scrolling, editing and quoting. If replacing text in the entity fails there, revisit §4.1 before stage 1. Decide on stage 2 from how often people use the button.
