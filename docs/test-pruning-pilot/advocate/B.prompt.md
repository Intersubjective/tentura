You are the ADVOCATE for existing automated tests in a Flutter client. Someone claims that each test listed below is redundant. Your job is to defend each test, if it can honestly be defended, by naming ONE concrete, plausible break (a realistic regression a developer could introduce) in PRODUCTION code that this test would catch and that NO OTHER test listed in the feature's test folder would catch.

Rules
- Do NOT modify any file, do not run flutter, dart, tests, git writes or any build. Read only. Your working directory is the repository root; the client package is `packages/client`.
- The feature is `packages/client/lib/features/beacon_lobby/`. Its tests are in `packages/client/test/features/beacon_lobby/`. If a test exercises production code outside the feature, a break in that code is allowed (say so).
- The break must be a small source edit in `packages/client/lib/**` (not generated files, not `l10n`), must compile, and must be something a real change could cause (wrong condition, lost argument, dropped call, wrong constant, missing state reset, wrong ordering, wrong widget state...). Do not write breaks keyed on the test's own literal data (e.g. `if (name == 'Nina')`) or on test-only identifiers: these are rejected.
- Read the test AND the other tests in the folder before answering: the break only counts if the other tests stay green. Your break will be injected and every test run. The run decides, not the argument.
- Mutations already tried are listed per test as "caught" (shared with other tests). Look for what those simple operators cannot express: ordering, state carried between steps, interaction of two conditions, layout at a size, locale, focus, async timing.
- If you honestly cannot find such a break, say so with "break": null and give the reason. That is a perfectly good answer. There is no target number of tests to keep or to remove.

Answer with ONE JSON array and nothing after it, one object per test:
{"id": "<test id>", "verdict": "unique" | "none", "why": "<one or two sentences>", "break": {"file": "packages/client/lib/...", "old": "<exact text occurring exactly once in that file>", "new": "<replacement text>"} or null}
"old" must be copied verbatim from the file, including whitespace and newlines, and must occur exactly once. If you need two edits, use "break": [ {...}, {...} ].

Tests

### beacon_lobby_entry_row_card:88
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_card_test.dart line 88
Name: the server Questions total is shown as a neutral count badge
Prosecution: Same badge as entry_row_card:115 and entry_row_unread:333; wire mapping is covered by entry_row_card:135 and issue_862_lobby_access_wire:11.
Caught by simple mutations: 26, none of them only by this test (beacon_lobby_entry_row.dart x17, beacon_lobby_repository.dart x2, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_entry_row_card:115
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_card_test.dart line 115
Name: author with unread questions sees the total in attention tone
Prosecution: The tone rule is checked again by entry_row_unread:325 and :333.
Caught by simple mutations: 26, none of them only by this test (beacon_lobby_entry_row.dart x19, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_entry_row_unread:325
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_unread_test.dart line 325
Name: author Questions counts follow the Questions read cursor unread Questions use an attention badge with the total
Prosecution: Identical catch set to entry_row_unread:369; same tone rule as entry_row_card:115.
Caught by simple mutations: 24, none of them only by this test (beacon_lobby_entry_row.dart x17, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_entry_row_unread:333
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_unread_test.dart line 333
Name: author Questions counts follow the Questions read cursor read Questions show the total despite pending notices
Prosecution: Subset of entry_row_card:115 (author without unread sees a neutral total).
Caught by simple mutations: 24, none of them only by this test (beacon_lobby_entry_row.dart x17, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_entry_row_unread:348
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_unread_test.dart line 348
Name: author Questions counts follow the Questions read cursor settling notices leaves unread Questions unchanged
Prosecution: The row never reads attention notices, so settling them cannot change anything; subset of :325.
Caught by simple mutations: 23, none of them only by this test (beacon_lobby_entry_row.dart x16, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_entry_row_unread:369
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_unread_test.dart line 369
Name: author Questions counts follow the Questions read cursor the Russian Questions row shows the same attention total
Prosecution: Same as :325 in another language.
Caught by simple mutations: 24, none of them only by this test (beacon_lobby_entry_row.dart x17, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_view:268
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 268
Name: the way into Questions follows the server policy shown with the message count when the viewer may read
Prosecution: Badge and title are checked by entry_row_card:88 and entry_row_unread:325.
Caught by simple mutations: 23, none of them only by this test (beacon_lobby_entry_row.dart x16, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_view:286
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 286
Name: the way into Questions follows the server policy hidden when the server says no
Prosecution: Subset of several entry row tests; the first half of view:408 also checks the hidden row.
Caught by simple mutations: 5, none of them only by this test (beacon_lobby_entry_row.dart x3, beacon_lobby_entry_cubit.dart x2).

### questions_phone_text_legibility:404
File: packages/client/test/features/beacon_lobby/questions_phone_text_legibility_test.dart line 404
Name: Questions unread count on the card stays visible in en at 375 px
Prosecution: Catches no break in the feature.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).
