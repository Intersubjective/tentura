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

### questions_phone_text_legibility:404
File: packages/client/test/features/beacon_lobby/questions_phone_text_legibility_test.dart line 404
Name: Questions unread count on the card stays visible in en at 375 px
Prosecution: Catches no break in the feature.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).
First attempt: Outside the feature, applying an ASCII-only capitalization helper to the My Work unread label would change the localized English wording from '1 new' to '1 New' while leaving Cyrillic text untouched. No other test in this folder asserts the English unread label rendered by MyWorkLatestMessageLine. (packages/client/lib/features/my_work/ui/widget/my_work_latest_message_line.dart)
Also caught by: W:issue498_non_text_latest_message_test.dart::latest line labels a message without text fact reads "📌 Fact; W:my_work_card_actions_test.dart::Footer layout keeps states and callbacks unread messages kee; W:u087_latest_message_line_test.dart::shows who wrote last, what, when and the unread count; W:issue498_non_text_latest_message_test.dart::latest line labels a message without text poll reads "📊 Poll

### questions_phone_text_legibility:438
File: packages/client/test/features/beacon_lobby/questions_phone_text_legibility_test.dart line 438
Name: Questions unread divider keeps its label and count visible inside chat in en at 375 px
Prosecution: Subset of the removal tests; the divider is checked by questions_unread_divider:115.
Caught by simple mutations: 14, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_case.dart x2, beacon_lobby_chat.dart x3).
First attempt: The shared divider outside the feature could accidentally invert a compact-layout abbreviation threshold, replacing short labels with bare counts. The English label falls below the threshold, the Russian label does not, and the other divider tests use a wider window. (packages/client/lib/features/beacon_threads/ui/widget/room_unread_divider.dart)
Also caught by: W:basic_chat_body_test.dart::kept unread band shows after the live unread state is read (

### questions_receipt_copy:95
File: packages/client/test/features/beacon_lobby/questions_receipt_copy_test.dart line 95
Name: a Questions receipt deep-links to the Questions screen
Prosecution: test/domain/attention/destination_map_test.dart checks the same destination.
Caught by simple mutations: 0, none of them only by this test (nothing in the feature).
First attempt: The attention destination mapper outside this feature could construct the Questions path with the message ID instead of the Request ID. Other tests in this folder open the route directly or clear receipts without asserting the mapped destination. (packages/client/lib/domain/attention/destination_map.dart)
Also caught by: W:destination_map_test.dart::a Request Questions message opens the Questions screen

### questions_screen_shared_chat:322
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 322
Name: Questions screen renders the shared chat Questions hardware keyboard composition Enter accepts the selected emoji without sending and the next Enter sends the question
Prosecution: As :267; emoji suggestions belong to the shared composer.
Caught by simple mutations: 22, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x6, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).
First attempt: The shared composer outside the feature could incorrectly gate emoji autocomplete on participant mentions, which Questions explicitly disables. Only this test requires emoji suggestions to remain available in that configuration. (packages/client/lib/ui/widget/basic_chat_body.dart)
Also caught by: W:basic_chat_body_test.dart::typing :shortcode suggests emoji even with mentions off; Ent; W:basic_chat_body_test.dart::Escape closes emoji suggestions without changing text

### questions_screen_shared_chat:354
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 354
Name: Questions screen renders the shared chat empty Questions survive inactive and leaving during completion
Prosecution: Subset of :267; asserts an empty state and no exception.
Caught by simple mutations: 20, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x4, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).
First attempt: The shared room body outside the feature could mistakenly treat every thread as a Post reply thread when selecting its empty placeholder. Only this test checks that an empty Questions screen actually renders the room empty state before and after becoming inactive. (packages/client/lib/features/beacon_threads/ui/widget/beacon_room_body.dart)
Also caught by: W:issue_443_room_empty_state_test.dart::Empty room copy follows the conversation type empty Question

### questions_screen_shared_chat:382
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 382
Name: Questions screen renders the shared chat leaving Questions before its empty response completes is safe
Prosecution: Subset of :354; asserts only that no exception is thrown.
Caught by simple mutations: 19, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x3, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).
First attempt: A loading-state cleanup added to the shared RoomCubit outside the feature without a disposal guard would emit after close when the initial response arrives late. Only this test deliberately holds the initial message fetch open until after the screen is removed. (packages/client/lib/features/beacon_threads/ui/bloc/room_cubit.dart)
Also caught by: W:room_cubit_close_completes_test.dart::under a widget-test fake clock RoomCubit.close can be called; W:room_cubit_close_completes_test.dart::under a widget-test fake clock RoomCubit.close completes whe

### questions_screen_shared_chat:404
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 404
Name: Questions screen renders the shared chat messages are shared room message tiles, not the old Questions list
Prosecution: Looks for a widget class that was deleted; the rest is a subset of :439 and :475.
Caught by simple mutations: 21, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x5, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).
First attempt: A last-outgoing-message visibility rule intended for delivery receipts could accidentally be applied to entire tiles in the shared chat outside the feature. This is the only test displaying the viewer's own message followed by someone else's message; the removal tests view the same exchange as the other participant. (packages/client/lib/ui/widget/basic_chat_body.dart)
Also caught by: W:room_message_child_request_actions_wire_test.dart::Post Chat displays the edited text of a linked off-page repl; W:room_cubit_terminal_transition_line_test.dart::the author sees one live Enough help → Closed event without ; W:room_cubit_terminal_transition_line_test.dart::the author sees one live Final check → Closed event without ; W:room_cubit_terminal_transition_line_test.dart::the admitted helper sees one live Final check → Closed event

### questions_screen_shared_chat:522
File: packages/client/test/features/beacon_lobby/questions_screen_shared_chat_test.dart line 522
Name: Questions screen renders the shared chat sending posts into the Questions thread
Prosecution: Subset of :475 (send with the button into the Questions thread).
Caught by simple mutations: 22, none of them only by this test (beacon_lobby_cubit.dart x9, beacon_lobby_chat.dart x6, beacon_lobby_case.dart x2, beacon_lobby_screen.dart x5).
First attempt: The shared composer's button callback outside the feature could mistakenly require an active reply target. This is the only test tapping Send for a standalone question; the other button test has a reply target, and hardware Enter invokes _submit directly. (packages/client/lib/ui/widget/basic_chat_body.dart)
Also caught by: W:basic_chat_body_fact_quote_test.dart::send fires onSend with empty text when a fact quote is pendi; W:basic_chat_body_send_during_validation_test.dart::Photos validation cannot put a photo in a later message; W:basic_chat_body_send_during_validation_test.dart::Send includes the validated photo but drops the unfinished o; W:basic_chat_body_test.dart::shared composer controls Send is a filled 48px circle and re
