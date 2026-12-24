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

### beacon_lobby_view:555
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 555
Name: #657 the Questions line follows role and Request state screen header: author, open
Prosecution: Superset of view:842; the same nine cases are repeated for the card in view:576 through the same function.
Caught by simple mutations: 41, none of them only by this test (beacon_lobby_chat.dart x11, beacon_lobby_state.dart x10, beacon_lobby_subtitle.dart x9, beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2).

### beacon_lobby_view:576
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 576
Name: #657 the Questions line follows role and Request state prominent Questions card: author, open
Prosecution: The same nine cases as view:555 through the same function.
Caught by simple mutations: 42, none of them only by this test (beacon_lobby_entry_row.dart x21, beacon_lobby_subtitle.dart x14, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_view:638
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 638
Name: #657 the Questions line follows role and Request state closed beats Can't help in the read-only note: nobody can offer again
Prosecution: One case of the read-only text; view:555 covers closedToOffers and view:358 the text.
Caught by simple mutations: 24, none of them only by this test (beacon_lobby_state.dart x5, beacon_lobby_chat.dart x8, beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2).

### beacon_lobby_view:652
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 652
Name: #657 the Questions line follows role and Request state open Request: Can't help still names the reader's own act
Prosecution: Subset of view:358 (case cantHelp).
Caught by simple mutations: 23, none of them only by this test (beacon_lobby_state.dart x4, beacon_lobby_chat.dart x8, beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2).

### beacon_lobby_view:807
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 807
Name: Questions copy names its audience: people the Request was sent to or who found it prominent Questions card in Russian on a phone: recipient before offering
Prosecution: Subset of view:576 with copy wording checks.
Caught by simple mutations: 41, none of them only by this test (beacon_lobby_entry_row.dart x21, beacon_lobby_subtitle.dart x13, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).

### beacon_lobby_view:842
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 842
Name: Questions copy names its audience: people the Request was sent to or who found it Questions screen header in Russian on a phone: recipient before offering
Prosecution: Subset of view:555 with copy wording checks.
Caught by simple mutations: 39, none of them only by this test (beacon_lobby_chat.dart x11, beacon_lobby_state.dart x8, beacon_lobby_subtitle.dart x9, beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2).

### issue_862_composer_read_only_phone_ru:67
File: packages/client/test/features/beacon_lobby/issue_862_composer_read_only_phone_ru_test.dart line 67
Name: RU phone: read-only unfocuses composer without overflow
Prosecution: Tests BasicChatBody, not this feature; test/ui/widget/issue_862_composer_read_only_unfocus_test.dart makes the same check.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).

### questions_receipt_copy:53
File: packages/client/test/features/beacon_lobby/questions_receipt_copy_test.dart line 53
Name: a Questions message reads as Questions, in both languages
Prosecution: Tests updates copy, not this feature; test/features/updates/issue_736_event_headline_coverage_test.dart checks the Questions headline.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).

### questions_receipt_copy:82
File: packages/client/test/features/beacon_lobby/questions_receipt_copy_test.dart line 82
Name: a General message keeps its own copy
Prosecution: Tests updates copy, not this feature.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).

### questions_receipt_copy:95
File: packages/client/test/features/beacon_lobby/questions_receipt_copy_test.dart line 95
Name: a Questions receipt deep-links to the Questions screen
Prosecution: test/domain/attention/destination_map_test.dart checks the same destination.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).

### questions_receipt_copy:143
File: packages/client/test/features/beacon_lobby/questions_receipt_copy_test.dart line 143
Name: My Work: Questions messages are not per-message update rows
Prosecution: Tests My Work, not this feature: absence of a row.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).

### questions_receipt_copy:151
File: packages/client/test/features/beacon_lobby/questions_receipt_copy_test.dart line 151
Name: My Work: a General message row stays as it was (no tap)
Prosecution: Tests My Work, not this feature; its "opened" counter can never change.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).
