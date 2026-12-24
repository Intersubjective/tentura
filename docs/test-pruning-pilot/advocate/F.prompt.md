You are the ADVOCATE for existing automated tests in a Flutter client. Someone claims that each test listed below is redundant. Your job is to defend each test, if it can honestly be defended, by naming ONE concrete, plausible break (a realistic regression a developer could introduce) in PRODUCTION code that this test would catch and that NO OTHER test in the whole client package (`packages/client/test/**`) would catch.

Rules
- Do NOT modify any file, do not run flutter, dart, tests, git writes or any build. Read only. Your working directory is the repository root; the client package is `packages/client`.
- The feature is `packages/client/lib/features/beacon_lobby/`. Its tests are in `packages/client/test/features/beacon_lobby/`. If a test exercises production code outside the feature, a break in that code is allowed (say so).
- The break must be a small source edit in `packages/client/lib/**` (not generated files, not `l10n`), must compile, and must be something a real change could cause (wrong condition, lost argument, dropped call, wrong constant, missing state reset, wrong ordering, wrong widget state...). Do not write breaks keyed on the test's own literal data (e.g. `if (name == 'Nina')`) or on test-only identifiers: these are rejected.
- Read the test AND the other tests in the folder before answering: the break only counts if the other tests stay green. Your break will be injected and every test run. The run decides, not the argument.
- Mutations already tried are listed per test as "caught" (shared with other tests). Look for what those simple operators cannot express: ordering, state carried between steps, interaction of two conditions, layout at a size, locale, focus, async timing.
- This is the SECOND attempt. For each test the first break is given together with tests that also caught it. Search `packages/client/test` for tests of the same production code before you answer. Give up to TWO different breaks per test (field "breaks": [ [edits of break 1], [edits of break 2] ]).
- If you honestly cannot find such a break, say so with "breaks": [] and give the reason. That is a perfectly good answer. There is no target number of tests to keep or to remove.

Answer with ONE JSON array and nothing after it, one object per test:
{"id": "<test id>", "verdict": "unique" | "none", "why": "<one or two sentences>", "breaks": [ [ {"file": "packages/client/lib/...", "old": "<exact text occurring exactly once in that file>", "new": "<replacement text>"} ], ... ] or []}
"old" must be copied verbatim from the file, including whitespace and newlines, and must occur exactly once.

Tests

### beacon_lobby_entry_row_unread:325
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_unread_test.dart line 325
Name: author Questions counts follow the Questions read cursor unread Questions use an attention badge with the total
Prosecution: Identical catch set to entry_row_unread:369; same tone rule as entry_row_card:115.
Caught by simple mutations: 24, none of them only by this test (beacon_lobby_entry_row.dart x17, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).
First attempt: An author-specific title introduced with untranslated Russian copy would break the English author row while preserving the Russian title and all recipient titles. The other English author badge tests do not assert the title. (packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart)
Also caught by: W:request_cards_structural_sweep_test.dart::Request cards fit at 1440×900 in dark en; W:request_cards_structural_sweep_test.dart::Request cards fit at 390×844 in light en; W:request_cards_structural_sweep_test.dart::Request cards fit at 390×844 in dark en; W:request_cards_structural_sweep_test.dart::Request cards fit at 1440×900 in light en

### beacon_lobby_entry_row_unread:348
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_unread_test.dart line 348
Name: author Questions counts follow the Questions read cursor settling notices leaves unread Questions unchanged
Prosecution: The row never reads attention notices, so settling them cannot change anything; subset of :325.
Caught by simple mutations: 23, none of them only by this test (beacon_lobby_entry_row.dart x16, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).
First attempt: Outside the feature, assuming every receipt being settled is already cached would crash settlement from a surface without an attached attention feed. This is the only test in the folder that awaits settleReceipt directly with an uncached receipt. (packages/client/lib/domain/attention/attention_case.dart)
Also caught by: W:history_read_all_leftover_paging_wire_test.dart::the History screen cubit shows nothing unread after Read all; W:history_read_all_keeps_activity_rows_wire_test.dart::after History Read all a freshly opened Activity still lists; W:history_read_all_forward_request_wire_test.dart::after Read all a freshly opened History still shows the forw; W:history_read_all_forward_request_wire_test.dart::tapping Read all leaves the forwarded-Request row without an

### beacon_lobby_entry_row_unread:369
File: packages/client/test/features/beacon_lobby/beacon_lobby_entry_row_unread_test.dart line 369
Name: author Questions counts follow the Questions read cursor the Russian Questions row shows the same attention total
Prosecution: Same as :325 in another language.
Caught by simple mutations: 24, none of them only by this test (beacon_lobby_entry_row.dart x17, beacon_lobby_entry_cubit.dart x6, beacon_lobby_case.dart x1).
First attempt: Resolving the compact row title using the default English locale instead of the active locale would leave Russian users with an English heading. The other Russian compact-row test checks the audience explanation and navigation, not the heading, while the prominent cards use a separate title. (packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart)
Also caught by: W:request_cards_structural_sweep_test.dart::Request cards fit at 375×667 in light ru

### beacon_lobby_view:170
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 170
Name: Questions message removal actions long press lets the author confirm removal of another person once
Prosecution: Subset of view:296, which walks the same dialog and goes on to let the person back in.
Caught by simple mutations: 32, none of them only by this test (beacon_lobby_chat.dart x13, beacon_lobby_cubit.dart x13, beacon_lobby_case.dart x3, beacon_lobby_state.dart x3).
First attempt: The shared message tile could mistakenly suppress long-press actions on the viewer's own messages. This test positively checks that Copy text appears on the author's own message; view:296 only checks that removal is absent there, and secondary tap uses a separate handler. (packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart)
Also caught by: W:room_baton_create_sheet_test.dart::priority needs two people (#480) baton create uses a BottomS; W:room_baton_create_sheet_test.dart::baton message actions «Edit» opens the sheet filled in and s; W:room_live_hints_real_path_test.dart::An open Request chat over the real realtime stack a member's; W:beacon_room_message_actions_sheet_test.dart::message actions Read by row own sent message with no readers

### beacon_lobby_view:209
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 209
Name: Questions message removal actions long press hides removal on a closed Request
Prosecution: Identical catch set to view:334.
Caught by simple mutations: 17, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2, beacon_lobby_chat.dart x5, beacon_lobby_state.dart x1).
First attempt: The shared message tile could incorrectly require reply permission to open its long-press menu, disabling even Copy text in read-only rooms. View:334 would still observe no removal action, while secondary tap bypasses the long-press callback. (packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart)
Also caught by: W:beacon_room_discussion_read_only_test.dart::closed request message sheet hides write actions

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
First attempt: A responsive copy refactor could mistakenly reuse the Request card's audience explanation instead of the unavailable-screen explanation on noncompact layouts. This test checks the exact generic denial message at 700 px, whereas view:858 exercises compact layout and view:393 takes the separate removed-person branch. (packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart)
Also caught by: W:domain_error_ui_telemetry_test.dart::domain failures preserve translated UI without creating Sent

### beacon_lobby_view:858
File: packages/client/test/features/beacon_lobby/beacon_lobby_view_test.dart line 858
Name: Questions copy names its audience: people the Request was sent to or who found it outside the audience in Russian on a phone: Questions say they are for people it was sent to or who found it
Prosecution: Identical catch set to view:374.
Caught by simple mutations: 15, none of them only by this test (beacon_lobby_case.dart x1, beacon_lobby_cubit.dart x10, beacon_lobby_chat.dart x4).
First attempt: The shared design-system empty state could introduce a single-line ellipsis that truncates its explanation on phones. View:374 would still find the complete underlying Text string, but this test additionally checks the rendered paragraph's didExceedMaxLines flag. (packages/client/lib/design_system/components/tentura_empty_state.dart)
Also caught by: W:for_you_empty_state_test.dart::the cleared copy survives narrow width at 2x text scale, in ; W:for_you_empty_state_test.dart::empty surfaces at 375.0 x 667.0, dark=false; W:for_you_empty_state_test.dart::empty surfaces at 390.0 x 844.0, dark=true; W:for_you_empty_state_test.dart::empty surfaces at 375.0 x 667.0, dark=true

### issue_862_composer_read_only_phone_ru:67
File: packages/client/test/features/beacon_lobby/issue_862_composer_read_only_phone_ru_test.dart line 67
Name: RU phone: read-only unfocuses composer without overflow
Prosecution: Tests BasicChatBody, not this feature; test/ui/widget/issue_862_composer_read_only_unfocus_test.dart makes the same check.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).
First attempt: The shared composer outside this feature could substitute a shorter generic read-only hint on compact screens, losing the specific localized reason. This test checks the displayed Russian hint after locking, whereas the other read-only hint assertions use wider screens. (packages/client/lib/ui/widget/basic_chat_body.dart)
Also caught by: nobody, not even this test
