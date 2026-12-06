# Add person in two steps; adding a person becomes the way to invite

## Status

Implemented in epic `tentura-x7mr` (beads .1–.7). The owner approved rev 2 on 2026-12-05 after the Astra review.

The widget subclass audit covered the production and test Dart diffs for units .1–.6 (`191f012fe`, `804ea3bf2`, `a93c4b254`, `99da16fa3`, `865d451ba`, `cfe81da19`) and the .7 cleanup. The list of added `Widget` subclasses is empty.

| Existing type | Base and epic change |
|---|---|
| `_PhantomCreateSheet` | Extends `StatefulWidget`. The original form now saves and then offers to invite in the same adaptive sheet. |
| `_PhantomCreateSheetState` | Extends `State<_PhantomCreateSheet>`. It owns the transition and optional invitation. |
| `FriendsAppBarActions` | Extends `StatelessWidget`. Its existing add icon now opens the shared sheet. |

`PhantomCreationCase` remains the save implementation. The shared opener uses `showTenturaAdaptiveSheet`. The sheet continues to use `TenturaSheetDismissGuard`, `TenturaStatusText` and `context.tt` tokens. The existing `placeholder_ui_boundaries_test.dart` checks the shared opener and rejects duplicate creation forms and cases.

## Problem

The add-person sheet (`packages/client/lib/features/phantoms/ui/widget/phantom_create_sheet.dart`) mixes two decisions in one form: should the person go on my map, and should I invite them now.

- The only filled button is «Сохранить без приглашения» / "Save without inviting". The primary action tells the user what *not* to do, while the invite text field says the screen is about inviting.
- «Скопировать ссылку-приглашение» and «Поделиться…» save the person without saying so and leave the sheet open. «Сохранить без приглашения» then stays enabled although an invite already exists. Tapping it just closes the sheet.
- After the first save the form is half-locked (`hasStarted`). Name, emoji and tags are disabled and the note is read-only, while the invite text can still be edited. The photo stays editable only if the person was created and the upload has not finished yet (`phantom_create_sheet.dart:204`). Nothing explains this.
- «Импорт из контактов» (a bulk mode) is the first control in a one-person form.

The People screen has a second, older way to invite: an unnamed invitation code (`_onCreateInvitation` in `friends_screen.dart`). Placeholder invites already work for people who have an account: the server preview returns `existingUser` for `phantomInvite` (`invitation_case.dart`, `_previewResult`). The one thing the unnamed code still offers is that it ignores the placeholder cap; see D8.

## Decisions

- **D1. Two steps in one sheet.** Step 1 creates the person. Step 2 offers to invite them. Inviting is never part of the step 1 decision.
- **D2. No "save without inviting".** On step 2, «Не сейчас» or closing the sheet means "don't invite". The person's panel keeps «Скопировать ссылку-приглашение» for later.
- **D3. Save lifecycle.** `PhantomCreationCase` keeps its retry contract: one create request per sheet, the acknowledged id is reused, and finished writes are skipped.
  - *Create refused* (`PhantomWriteRefusedException`, cap): stay on step 1, fields editable, inline error. The case already clears the request, so a retry is a new create.
  - *Create outcome unknown* (lost response): stay on step 1 with the fields locked and the existing «Не удалось подтвердить сохранение…» message. Never reset the case (that risks a duplicate). The only actions are retry, which reuses the same request, and close.
  - *Create confirmed*: go to step 2 even if tags, note or photo failed afterwards. Step 2 then shows a warning line naming what wasn't saved and a «Повторить» button. The retry re-runs only the unfinished writes, with the values from step 1. Step 1 never reopens after a confirmed create, so a correction can never be silently ignored.
- **D4. Adding a person is the only general invite path.** The People screen stops creating unnamed invitation codes. Every general "invite someone" entry opens the add-person sheet. The exception is the Field banner for users who already have placeholders (D9).
- **D5. Contact import is a text button under the step 1 primary** (owner, 2026-12-05).
- **D6. Tags stay visible on step 1.** Only the note is collapsed (owner, 2026-12-05).
- **D7. The invite is created lazily.** Step 2 calls `ensureInvite` on the first «Отправить приглашение…» or «Скопировать ссылку», then caches the code for «Отправить ещё раз…». «Не сейчас» creates nothing, so People never shows "приглашение отправлено" for someone the user chose not to invite.
- **D8. The placeholder cap applies to inviting** (owner, 2026-12-05). Active placeholders are capped at `kMaxActivePhantomsPerOwner = 200` (`lib/domain/contact_import_limits.dart`). Unnamed codes ignored the cap. After this change, a user at the cap can't invite anyone new until they remove someone not yet here, or until someone joins. At the cap, step 1 shows the existing cap message («Сначала удалите с карты кого-нибудь, кого ещё нет в Тентуре.»). An "invite without adding to the map" link for the at-cap state was rejected: it brings the two-path confusion back.
- **D9. The Field banner depends on state.** `constellation_no_contacts.dart` shows the banner whenever no account peers exist.
  - *No placeholders* («В «Поле» пока никого нет»): one action, «Добавить человека».
  - *Has placeholders, none joined* («В «Поле» пока нет контактов с аккаунтами»): the primary action is «Пригласить тех, кто ещё не здесь». It opens People with the "Ещё не в Тентуре" section in view, where each row already has an invite action. The secondary action is «Добавить человека».
- **D10. Account-neutral wording.** The step 1 copy must not claim that the person has no account; the link works either way.
- **Not in scope:**
  - The Request/Post invite flow (`beacon_invite_flow.dart`, «Пригласить нового человека» in the forward picker). It keeps `InvitationCubit.createInvitation`.
  - QR scan (`ConnectBottomSheet`).
  - The server invitation endpoints.
  - Finding a person who already has an account from this sheet.

## Mockups

Step 1 — who is it:

```
┌──────────────────────────────────────────┐
│ Новый человек                        ✕   │
│ Он появится на вашей карте. Пригласить   │
│ можно будет следующим шагом.             │
│                                          │
│  ╭────╮                                  │
│  │ ☺  │  Имя ________________________    │  avatar = one button: emoji / photo / remove
│  ╰────╯                                  │
│                                          │
│ Метки:  (Семья) (Работа) (+)             │
│                                          │
│ ▸ Заметка                                │  collapsed
├──────────────────────────────────────────┤
│ [████████ Добавить на карту ████████]    │
│        Импорт из контактов…              │  text button
└──────────────────────────────────────────┘
```

Step 2 — invite? (same sheet, after a confirmed create):

```
┌──────────────────────────────────────────┐
│ ✓ Аня теперь на вашей карте          ✕   │
│ ⚠ Метки не сохранились. [Повторить]      │  only if a follow-up write failed (D3)
│                                          │
│ Пригласить её в Тентуру?                 │
│ Тогда вы сможете просить друг друга      │
│ о помощи. Если у неё уже есть аккаунт,   │
│ ссылка тоже сработает.                   │
│                                          │
│ Текст приглашения                        │
│ ┌──────────────────────────────────────┐ │
│ │Привет, Аня! Ты теперь на моей карте  │ │
│ │в Тентуре. Присоединяйся…             │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ [███ Отправить приглашение… ███]         │  system share; copy where share is unavailable
│ [      Скопировать ссылку      ]         │
│                     Не сейчас            │
└──────────────────────────────────────────┘
```

After a confirmed share or copy (see unit 2 for what counts as confirmed):

```
│ ✓ Ссылка скопирована                     │
│ [  Отправить ещё раз…  ]                 │
│ [████████████ Готово ████████████]       │
```

Step 2 failures:

- *Invite link failed*: inline danger line «Аня уже на карте. Пригласить можно позже из её карточки.», plus «Повторить». «Не сейчас» stays.
- *Share cancelled*: no state change.
- *Clipboard denied*: inline danger line. Show the link as selectable text so it can be copied by hand.

## Sheet behaviour

- **Dismissal.** The ✕ button, the scrim, back and Escape all go through `TenturaSheetDismissGuard`. They are blocked while any write or refresh is in flight (`canDismiss: !_busy`).
  - Step 1 with a typed name (or any other input) is dirty and asks before discarding.
  - Step 2 is never dirty: the person is already saved. An edited invite text is not worth a prompt.
- **Step transition.**
  - Hide the keyboard and scroll back to the top.
  - Move focus to the step 2 heading.
  - Announce the heading. The D3 warning and step 2 errors go into live regions, as the existing save error already does (`phantom_create_sheet.dart:379`).
- **Layout.** Keep `showTenturaAdaptiveSheet`: a sheet on phones, a constrained dialog on desktop. Both steps must fit RU copy at 1.3× text scale with the keyboard up (step 1) and on a 360 dp phone.

## Entry points after the change

| Where | Today | After |
|---|---|---|
| Field «+» menu / canvas | «+ Человек» → sheet | same sheet, two steps; import is a text button under the primary |
| People top bar, `person_add` icon (`friends_app_bar_actions.dart`) | unnamed invite code + share dialog | add-person sheet (`position: null`) |
| People list footer «Пригласить того, кому доверяете» | unnamed code | add-person sheet, label «Добавить человека» |
| People empty state | unnamed code | add-person sheet |
| Invites › Pending empty state (`pending_invites_empty_state.dart`) | unnamed code | add-person sheet; new body copy (invites you send appear here) |
| Field no-contacts banner (`constellation_no_contacts.dart`) | invite → Invitations tab, «+ Человек» | D9 |
| Field no-contacts empty state | invite → Invitations tab | add-person sheet |

The Invites tab stays. It already lists pending placeholder invites (`peopleWithoutAccounts`) and any old unnamed codes.

## Placement

- Canvas long-press: the tapped point (unchanged).
- Field «+» menu: `ConstellationCubit.newPersonPositionNear` (unchanged; it stays in the Field adapter).
- People screen: no Field cubit, so the person is created with `position: null`.
  - `PhantomRepositoryPort.create` already accepts null, but `PhantomCreationCase.save` requires a position (`phantom_creation_case.dart:42`). Unit 1 makes that parameter nullable.
  - With no stored anchor, the Field places the person automatically (`constellation_scene_controller.dart:911`). Canvas tests don't cover this path; unit 4 adds tests for it.
  - Refresh afterwards through `PhantomFieldAccess.enabled?.refresh()`.

## Units

Each unit moves the existing tests it breaks along with it. A final QA ticket is not a substitute for the browser evidence each unit owes (AGENTS.md § Verify).

1. **Creation lifecycle + two steps.**
   - Make `position` nullable in `PhantomCreationCase.save`.
   - Add an explicit step state that implements D3 and D7.
   - Implement the dismissal and transition rules from "Sheet behaviour".
   - Remove `_CreateAction.save/copy/share` and the half-locked UI flags.
   - In this unit the step 1 form keeps today's controls (separate emoji/photo buttons, an expanded note), so the lifecycle change can be reviewed on its own.
   - Widget tests:
     - refused create → editable, retry is a new create
     - unknown outcome → locked, retry reuses the request
     - confirmed create with a failed tag write → step 2 warning, retry writes only the tags
     - «Не сейчас» calls no `ensureInvite`
     - the first share/copy calls `ensureInvite` exactly once; «Отправить ещё раз…» reuses the code
     - close is blocked while busy; a dirty step 1 asks before discarding
     - focus and announcement on the step change
   - Migrate the tests and integration tests that expect the old buttons, or saving to close the sheet. Known ones: `integration_test/constellation_add_person_gestures_test.dart:82`, `integration_test/constellation_create_person_at_edge_test.dart:128`.
2. **Share/copy outcomes.** `shareLink` and `copyShareLink` (`ui/util/share_link.dart`) return `Future<void>`. They swallow clipboard failure, and a cancelled share returns normally. Add outcome-returning variants (shared / copied / cancelled / failed, plus share unavailable → clipboard fallback) and keep the old signatures as thin wrappers for other callers. Step 2 flips to «Готово» only on shared or copied. Unit tests cover each outcome.
3. **Step 1 polish.**
   - One avatar button with a menu (emoji / photo / remove).
   - Collapsed note, tags visible (D6).
   - Account-neutral subtitle (D10).
   - Import as a text button under the primary (D5).
4. **Shared opener + People entry.**
   - **Layering.** Add a presentation-layer `showAddPerson(context, {required ConstellationAnchorPosition? position, required Future<void> Function(BuildContext) onImportContacts, Future<void> Function()? onSaved})` in `features/phantoms/ui`. The case is still built in `app/di` (`newPhantomCreation()`). Field positioning stays in `constellation_create_entry.dart`, which computes the position and calls the opener. Extend `test/architecture/placeholder_ui_boundaries_test.dart` to cover the opener.
   - **People entry.** Point the top-bar icon, footer and empty state at the opener with `position: null`. People builds the import callback's `namesOnMap` / `activePersonIds` from `PhantomFieldAccess` and the friends list.
   - **Cleanup.** Delete `_onCreateInvitation`, its scroll/emphasis code and the `ShareCodeDialog` call. Keep the QA selector value `friends.create_invitation` on the icon. The Dart constant is `TestIds.friendsAddPerson` and the tooltip is **Add person**.
   - **Tests.** Add a widget or integration test for People → save → the person appears in "Ещё не в Тентуре" and on the Field (auto placement) after refresh and after reload.
5. **Empty states + Field banner.** New copy for the Pending invites empty state. Implement the D9 two-state banner and the Field empty state. «Пригласить тех, кто ещё не здесь» needs a People route that scrolls to the "Ещё не в Тентуре" section; add it to `AppNavigator` beside `openInvitations`.
6. **Emoji in the person panel.** The panel's rename keeps `person.emoji`, and its avatar actions only edit the photo (`phantom_context_panel.dart:151`, `:253`). Since step 1 never reopens, add emoji change/remove to the panel's avatar actions. It saves through `PhantomActions().rename` with the new emoji.
7. **l10n (ru + en), alongside each unit.**
   - Add strings for steps 1 and 2:
     - title, subtitle, «Добавить на карту»
     - saved header, D3 warning lines, invite question
     - «Отправить приглашение…», «Скопировать ссылку», «Не сейчас», «Готово», «Отправить ещё раз…»
     - step 2 failure lines and the clipboard-denied line
     - D9 banner actions
   - Remove `personCreateSave`, `personCreateShare`, `friendsCreateInvitation`, `friendsInviteMore` only when nothing else references them. Known references: `test/l10n/issue_1050_invite_empty_cta_l10n_test.dart:18`, `test/features/forward/forward_recipient_picker_test.dart:790`. Repoint or rename those tests in the same unit.
   - Repoint `emptyInviteSomeoneAction` only where it opened Invitations; the forward picker keeps it.
   - Keep `invitationDualPurposeBody` (`invitation_addressee_dialog.dart` uses it).
8. **Docs + QA.** Update the people/placeholder user docs. Open a QA ticket covering:
   - phone and desktop, ru and en
   - every entry point in the table and both D9 banner states
   - the D3 failure paths: cap, follow-up write failure
   - share cancel and clipboard denial
   - the case where an existing account opens the placeholder link

Order: 1 → 2 → 3 (one sheet, sequential). 4 needs 1 and 3, because the opener's signature includes the import callback. 5 needs 4. 6 is independent. 7 goes with each unit. 8 is last.

## Open questions

None.
