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

### beacon_lobby_cubit:29
File: packages/client/test/features/beacon_lobby/beacon_lobby_cubit_test.dart line 29
Name: an offerer opens Questions and may post
Prosecution: Every other cubit test starts with the same load and depends on the same state; asserts plain field mapping.
Caught by simple mutations: 12, none of them only by this test (beacon_lobby_cubit.dart x8, beacon_lobby_case.dart x1, beacon_lobby_state.dart x3).

### beacon_lobby_cubit:40
File: packages/client/test/features/beacon_lobby/beacon_lobby_cubit_test.dart line 40
Name: someone the server keeps out sees "unavailable"
Prosecution: view:374, view:393 and view:858 drive the same denial through the real screen.
Caught by simple mutations: 11, none of them only by this test (beacon_lobby_case.dart x1, beacon_lobby_cubit.dart x10).

### beacon_lobby_cubit:100
File: packages/client/test/features/beacon_lobby/beacon_lobby_cubit_test.dart line 100
Name: a message hint does not re-check the standing; a hint about another Request is ignored
Prosecution: A negative test: it passes whenever nothing happens; it catches only breaks of load itself.
Caught by simple mutations: 2, none of them only by this test (beacon_lobby_cubit.dart x2).

### beacon_lobby_cubit:132
File: packages/client/test/features/beacon_lobby/beacon_lobby_cubit_test.dart line 132
Name: a non-author cannot remove anyone (no call is made)
Prosecution: cubit:116 and the removal tests cover the author guard; the call-guard is caught there too.
Caught by simple mutations: 4, none of them only by this test (beacon_lobby_cubit.dart x3, beacon_lobby_state.dart x1).

### beacon_lobby_error_mapping:11
File: packages/client/test/features/beacon_lobby/beacon_lobby_error_mapping_test.dart line 11
Name: code 1347 becomes BeaconLobbyUnavailableException
Prosecution: The mapper is exercised end to end by tests of the remote failure mapping outside the folder.
Caught by simple mutations: 2, none of them only by this test (beacon_lobby_error_mapper.dart x2).

### beacon_lobby_error_mapping:20
File: packages/client/test/features/beacon_lobby/beacon_lobby_error_mapping_test.dart line 20
Name: the denial survives the link wrapper
Prosecution: Catches no break in the feature at all; tests a generic link wrapper.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).

### beacon_lobby_swallowed_failures_logged:47
File: packages/client/test/features/beacon_lobby/beacon_lobby_swallowed_failures_logged_test.dart line 47
Name: a failed background re-open is logged as a warning; the screen keeps what it showed and no error is surfaced
Prosecution: cubit:60 and cubit:78 drive the same background re-open; the extra here is only a log line.
Caught by simple mutations: 17, none of them only by this test (beacon_lobby_cubit.dart x13, beacon_lobby_case.dart x4).

### beacon_lobby_swallowed_failures_logged:73
File: packages/client/test/features/beacon_lobby/beacon_lobby_swallowed_failures_logged_test.dart line 73
Name: a failed unavailable-reason probe is logged at fine; the generic unavailable message stays
Prosecution: view:374 shows the generic message; the extra here is only a log line.
Caught by simple mutations: 14, none of them only by this test (beacon_lobby_case.dart x2, beacon_lobby_cubit.dart x12).
