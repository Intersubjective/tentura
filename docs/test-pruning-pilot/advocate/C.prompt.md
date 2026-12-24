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

### beacon_lobby_rail:120
File: packages/client/test/features/beacon_lobby/beacon_lobby_rail_test.dart line 120
Name: wide window: the rail with the account footer
Prosecution: Presence of a rail; subset of rail:128 and the shared chat tests.
Caught by simple mutations: 6, none of them only by this test (beacon_lobby_chat.dart x1, beacon_lobby_cubit.dart x2, beacon_lobby_screen.dart x3).

### beacon_lobby_view:170
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 170
Name: Questions message removal actions long press lets the author confirm removal of another person once
Prosecution: Subset of view:296, which walks the same dialog and goes on to let the person back in.
Caught by simple mutations: 32, none of them only by this test (beacon_lobby_chat.dart x13, beacon_lobby_cubit.dart x13, beacon_lobby_case.dart x3, beacon_lobby_state.dart x3).

### beacon_lobby_view:209
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 209
Name: Questions message removal actions long press hides removal on a closed Request
Prosecution: Identical catch set to view:334.
Caught by simple mutations: 17, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2, beacon_lobby_chat.dart x5, beacon_lobby_state.dart x1).

### beacon_lobby_view:234
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 234
Name: Questions message removal actions long press hides removal for a recipient
Prosecution: Identical catch set to view:345.
Caught by simple mutations: 16, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2, beacon_lobby_chat.dart x4, beacon_lobby_state.dart x1).

### beacon_lobby_view:334
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 334
Name: Questions screen the author of a closed Request: no one to remove
Prosecution: Identical catch set to view:209, which also checks takesOffers=false and no call.
Caught by simple mutations: 17, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2, beacon_lobby_chat.dart x5, beacon_lobby_state.dart x1).

### beacon_lobby_view:345
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 345
Name: Questions screen a recipient: no remove action
Prosecution: Identical catch set to view:234, which also checks that the menu opened.
Caught by simple mutations: 16, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2, beacon_lobby_chat.dart x4, beacon_lobby_state.dart x1).

### beacon_lobby_view:374
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 374
Name: Questions screen outside the audience: Questions say who they are for
Prosecution: Identical catch set to view:858 (same message in Russian on a phone).
Caught by simple mutations: 15, none of them only by this test (beacon_lobby_case.dart x1, beacon_lobby_cubit.dart x10, beacon_lobby_chat.dart x4).

### beacon_lobby_view:386
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 386
Name: Questions screen offline: a retry, not the access message
Prosecution: Only checks that two widgets are absent: a blank screen passes. cubit:48 checks the error state.
Caught by simple mutations: 2, none of them only by this test (beacon_lobby_cubit.dart x2).

### beacon_lobby_view:393
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 393
Name: Questions screen removed by the author: says so
Prosecution: cubit:60 checks the reason; text switch is one condition.
Caught by simple mutations: 20, none of them only by this test (beacon_lobby_cubit.dart x14, beacon_lobby_chat.dart x4, beacon_lobby_case.dart x2).

### beacon_lobby_view:858
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 858
Name: Questions copy names its audience: people the Request was sent to or who found it outside the audience in Russian on a phone: Questions say they are for people it was sent to or who found it
Prosecution: Identical catch set to view:374.
Caught by simple mutations: 15, none of them only by this test (beacon_lobby_case.dart x1, beacon_lobby_cubit.dart x10, beacon_lobby_chat.dart x4).
