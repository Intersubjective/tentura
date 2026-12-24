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

### questions_phone_text_legibility:438
File: packages/client/test/features/beacon_lobby/questions_phone_text_legibility_test.dart line 438
Name: Questions unread divider keeps its label and count visible inside chat in en at 375 px
Prosecution: Subset of the removal tests; the divider is checked by questions_unread_divider:115.
Caught by simple mutations: 14, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2, beacon_lobby_chat.dart x3).

### questions_screen_shared_chat:267
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 267
Name: Questions screen renders the shared chat Questions hardware keyboard composition Enter sends a single character question
Prosecution: Identical catch set to the other shared chat tests; Enter handling belongs to the shared composer, which has its own tests.
Caught by simple mutations: 22, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x6, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:285
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 285
Name: Questions screen renders the shared chat Questions hardware keyboard composition Shift+Enter inserts a newline and Enter sends one multiline question
Prosecution: As :267.
Caught by simple mutations: 22, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x6, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:322
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 322
Name: Questions screen renders the shared chat Questions hardware keyboard composition Enter accepts the selected emoji without sending and the next Enter sends the question
Prosecution: As :267; emoji suggestions belong to the shared composer.
Caught by simple mutations: 22, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x6, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:354
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 354
Name: Questions screen renders the shared chat empty Questions survive inactive and leaving during completion
Prosecution: Subset of :267; asserts an empty state and no exception.
Caught by simple mutations: 20, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x4, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:382
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 382
Name: Questions screen renders the shared chat leaving Questions before its empty response completes is safe
Prosecution: Subset of :354; asserts only that no exception is thrown.
Caught by simple mutations: 19, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x3, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:404
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 404
Name: Questions screen renders the shared chat messages are shared room message tiles, not the old Questions list
Prosecution: Looks for a widget class that was deleted; the rest is a subset of :439 and :475.
Caught by simple mutations: 21, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x5, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:439
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 439
Name: Questions screen renders the shared chat the Request author's messages carry the Author mark; another sender's do not
Prosecution: Identical catch set to :404 and :475.
Caught by simple mutations: 21, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x5, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:475
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 475
Name: Questions screen renders the shared chat a reply to a question shows the quote of that question
Prosecution: Reply quoting belongs to the shared chat, which has its own tests.
Caught by simple mutations: 22, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x6, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).

### questions_screen_shared_chat:522
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 522
Name: Questions screen renders the shared chat sending posts into the Questions thread
Prosecution: Subset of :475 (send with the button into the Questions thread).
Caught by simple mutations: 22, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x6, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).
