# Test pruning pilot: report (`beacon_lobby`, "Questions")

Run 2026-12-22/23 on `047548e5f`, plan in `PLAN.md`. Nothing was deleted from `main`. See `README.md` for the decision, the method and how to resume.
The result is `pilot.patch` (tests only, applies to that commit). Evidence per test is in `decisions.jsonl`.

## Result

| Verdict | Tests |
|---|---|
| keep | 33 |
| table (fold into a table-driven test) | 9 |
| merge (move to another file) | 9 |
| delete | 13 |
| QA / defer | 0 / 0 |

| Criterion | Holds? | Evidence |
|---|---|---|
| Hand checks agree with the tool | yes | 5 of 5 breaks made by hand gave exactly the tool's list of failing tests. Your own check of the delete verdicts is still open. |
| Every break caught before is still caught | yes, with one exclusion | 217 of 217 tool breaks and 67 of 67 hand-injected breaks. 12 further breaks are no longer caught; they were excluded by a rule fixed before they were run (listed below). |
| The saving is noticeable | in lines yes, in time no | see below |

| | Before | After | Change |
|---|---|---|---|
| Lines in the feature's test folder | 3,742 | 2,328 | -1,414 (-38%) |
| Lines in all tests, net of what moved elsewhere | | | -1,256 |
| Test files in the folder | 14 | 8 | -6 |
| Test declarations (feature's own, moved ones included) | 64 | 44 | -20 |
| Test time, sum of tests (folder + 4 files that received tests) | 25.7 s | 18.4 s | -7.3 s |
| Same, wall time of the runner | about 14.5 s | about 10.3 s | about -4 s |
| Tool breaks caught (of 326) | 217 caught + 2 by timeout | the same | 0 |

The remaining tests passed twice in a row (302 tests, tests from other folders included).
Most of the saved lines are set-up: six files disappear, two of them 379 and 465 lines long for 4 and 2 tests.

## The plan's four questions

**1. How many tests catch nothing, or nothing unique?**
With the tool's simple breaks, 49 of 64 catch nothing unique, and 8 of those catch no break in the feature at all.
That number is misleading by itself. After the advocate and my own extra breaks, 13 were left to delete (20%).

**2. Are the verdicts trustworthy?** Only partly by machine; they need a reader.
- The advocate (Codex Astra) defended 28 of the 49 in its first attempt. The injected run confirmed each one.
- I then added 12 breaks of my own. They saved 4 of the remaining 21 tests, among them the only test that Questions keeps its navigation rail. So one advocate attempt, as planned, would have deleted 4 useful tests.
- A second advocate attempt found a break only that test sees for 15 of the last 17. Many are contrived ("labels of at most 6 characters on a compact screen"). With enough attempts almost any test can be defended.
- I therefore fixed a rule before that run: one condition in one place counts; length limits and combinations of unrelated conditions do not. It saved 4 more tests. This rule is my judgement and not in the plan.

**3. Which breaks does no test catch?** 107 of 326: 30 are in code no test runs, 77 run unnoticed. The ones that matter are listed below.

**4. What did it cost, and can the whole client afford it?** See "Cost". Not in this form.

## Delete verdicts to check (all 13)

1. `beacon_lobby_entry_row_unread:325`: badge tone and total are covered by entry_row_card:115/88 and the unread divider test; its advocate break is also caught by the card sweeps. Goes with 379 lines of set-up.
2. `beacon_lobby_entry_row_unread:348`: checks that settling a notice does not change the badge, which the row never reads; both advocate breaks are also caught by 25 tests outside the folder.
3. `beacon_lobby_entry_row_unread:369`: same path as :325 in Russian; the Russian title is also checked by the card sweep.
4. `beacon_lobby_view:170`: subset of view:296, which walks the same dialog and also lets the person back in; long press and right click are covered by the shared chat tests (dozens of them catch those breaks).
5. `beacon_lobby_view:209`: same rule as view:334 (no Remove on a closed Request); its advocate break is also caught by the read-only chat test.
6. `beacon_lobby_view:345`: exact copy of view:234 with fewer checks; the advocate found nothing in two attempts.
7. `beacon_lobby_view:374`: the denial text is also checked by view:858 (Russian phone), view:393 and the error telemetry test.
8. `issue_862_composer_read_only_phone_ru:67`: catches no break at all, not even the original #862 bug when it is put back; issue_862_composer_read_only_unfocus_test catches that one.
9. `questions_phone_text_legibility:404`: catches nothing in the feature; the unread count on the card is checked by several My Work tests, issue_904_request_card_unread_test among them.
10. `questions_phone_text_legibility:438`: same divider as questions_unread_divider:115 and basic_chat_body_test.
11. `questions_screen_shared_chat:382`: late answer after leaving: also caught by room_cubit_close_completes_test.
12. `questions_screen_shared_chat:404`: checks that a class deleted in #726 is absent, and that messages are tiles; nine other tests catch the same.
13. `questions_screen_shared_chat:522`: sending into the thread is also checked by :267, :285, :322 and :475; the send button by many chat tests.

Access checks among them: `beacon_lobby_view:209`, `:345`, `:374`. Each has a remaining test that catches the same breaks (`:334`, `:234`, `:858`).

## Breaks lost by the deletions

These 12 come from the advocate's second attempt and are caught by none of the tests I reran after the change. The full client suite was not run against them.

- `beacon_lobby_entry_row_unread_325`: A separate title for an author's unread Questions could accidentally retain untranslated Russian copy. Not counted: conjunction isAuthor && unread>0 plus an untranslated literal.
- `beacon_lobby_entry_row_unread_369`: A populated entry tile could use a hardcoded English heading while the empty tile continues to use localization. Not counted: hard-coded English literal only when count>0; lint and the sweeps cover literals.
- `beacon_lobby_view_170`: Outside the feature, a gesture refactor could mistakenly suppress the entire long-press menu on the Request author's own marked messages instead of suppressing only removal. Not counted: conjunction isMine && authorMark, four edits.
- `beacon_lobby_view_209`: Outside the feature, the shared bubble could incorrectly require reply permission for long-press actions specifically in Questions, losing Copy text in read-only Questions. Not counted: conjunction isQuestions && no reply, four edits.
- `beacon_lobby_view_374`: A wide-column layout refactor could substitute the entry-card audience explanation for the generic denial text when the responsive theme supplies a content width. Not counted: swaps in an unrelated text keyed on content width.
- `issue_862_composer_read_only_phone_ru_67`: Outside the feature, a composer change to shorten long read-only hints could silently discard the recovery instruction in the Russian reason. Not counted: length threshold chosen from the test strings.
- `questions_phone_text_legibility_404`: Outside the feature, a compact badge optimization could allocate an icon-sized slot to short unread labels, truncating the English label while leaving the longer Russian label unconstrained. Not counted: length threshold <=6 && compact.
- `questions_phone_text_legibility_438`: Outside the feature, a compact divider optimization could constrain short labels to a fixed-width, single-line chip. Not counted: length threshold <=12 && compact.
- `questions_screen_shared_chat_382`: Outside the feature, a Questions-specific loading cleanup could emit after disposal when the initial snapshot finishes late. Not counted: conjunction questions loader && loading; the plain form is caught elsewhere.
- `questions_screen_shared_chat_404`: Outside the feature, an attempted Questions answer-grouping optimization could hide the viewer's question whenever the Request author's message follows it, incorrectly assuming the answer already quotes the question. Not counted: three-way conjunction.
- `questions_screen_shared_chat_522`: Outside the feature, the queued Send button could mistakenly treat a room without attachment tools as reply-only. Not counted: three-way condition.
- `questions_screen_shared_chat_522`: Outside the feature, the queued Send button could mistakenly treat a room without attachment tools as reply-only. Not counted: two-way condition on a tooltip.

## Breaks nobody catches (not fixed)

Behaviour:
- `BeaconLobbyRepository.open`, `ban`, `unban`: never run by any test, including the mapping of author, helper, may-post and read-only reason. All tests use a fake in their place.
- The entry row does not reload after the user comes back from Questions (`beacon_lobby_entry_row.dart:71-72`).
- The entry row ignores live message and access changes (`beacon_lobby_entry_cubit.dart:31-32`); likewise the forward, request, inbox, block and reconnect signals (`beacon_lobby_case.dart:46-57`).
- Tapping the large Questions card does nothing (`beacon_lobby_entry_row.dart:228`).
- The Retry button on the load error does nothing (`beacon_lobby_chat.dart:36`).
- The message/unread count on the large card is missing or swapped (`beacon_lobby_entry_row.dart:139-141, 250`).
- Asking to remove a person who is already removed (`isBanned`, `beacon_lobby_state.dart:48`).
- Retry counters and limits after failed reads (`beacon_lobby_entry_cubit.dart:58-72`), and overlapping refreshes (`beacon_lobby_cubit.dart:122-138`).
- Subscriptions and timers are not cancelled on close (both cubits).
- The screen title is empty (`beacon_lobby_screen.dart:106`); the browser history mark is missing (`:47`).

Look only: icons, text styles, colours, gaps and chevrons of the row and the card, about 35 breaks. These belong to the QA checklist, not to tests.

Full list: `out/matrix.json` (entries without `kills`, `witness` and `timeouts`) and `out/mut/mutants.json` (the 30 not in the matrix).

## Weak tests that stay

- `beacon_lobby_view:386` checks only that two things are absent, so a blank screen passes.
- `questions_receipt_copy:151` had a counter that could never change; it was dropped in the move.
- `attention_case_factory_contract_test` holds a fixed list of test files, so deleting a file there means editing that list.

## Cost

- Machine: about 3.5 hours of test runs for 64 tests, plus at least 20 minutes waiting behind Alloy. Tool runs and baselines took about 1.5 hours, 188 injection runs about 2 hours.
- Advocate: 7 Astra calls, 5.7 M input tokens (5.1 M cached), 42 k output tokens, on the subscription.
- My own tokens were not measured; writing the tool changes, breaks and test edits was the larger part of the work.
- The client has about 14,300 test declarations. Scaled linearly that is roughly 800 machine hours, so the whole client is out of reach this way. This is a rough figure from one small feature.

## Tool and process problems

- The tool (pinned commit `bcd0234b1a1f21318011e2da87cc589fcf64035f`) could not list all failing tests per break. A patched fork adds that and more kinds of break (`tool/fork`, branch `pilot`). It restored the code after a normal stop; after a hard kill its `restore` command did.
- Its operators cannot drop one half of a condition. That hid the check "a recipient is never offered Remove".
- Breaks outside the feature must be run against that code's own tests. Of 21 such breaks that looked unique, 13 were also caught there.
- The plan says 20 witness files; its list has 21.
- Not done: the gate-log failure signal (context only in the plan).
- My mistake: I used `git stash` in the pilot worktree, which is shared with the main checkout. My entry was on the shared stack for about 6 minutes. I removed it by its hash; the other 36 entries are unchanged.

## Recommendation: change the criteria, then try one more feature

1. Do not roll out as is. The tool is good at finding candidates and poor at giving verdicts.
2. Look first for whole files with nothing unique in them. Three such files (one assertion moved elsewhere) gave 953 of the removed lines.
3. Replace the open-ended advocate with two fixed rounds: one advocate attempt and one reviewer pass over every assertion in a delete candidate. Put the plausibility rule in the plan.
4. Run breaks outside the feature against that code's tests from the start.
5. The uncaught breaks may be worth more than the deletions: the repository, the card tap and Retry have no test at all.

## All 64 tests

"Breaks caught" counts tool breaks and hand-injected breaks of the first two rounds.

| Test (file:line) | Verdict | Breaks caught | Only by it | Reason |
|---|---|---|---|---|
| `beacon_lobby_cubit:29` | keep | 13 | 1 | only check that a successful load leaves the loading state (advocate break) |
| `beacon_lobby_cubit:40` | keep | 12 | 1 | only check that the denial is there as soon as load() returns (advocate break); access check |
| `beacon_lobby_cubit:48` | keep | 11 | 3 | only test that a second load clears the error |
| `beacon_lobby_cubit:60` | keep | 29 | 1 | only test of "removed while open" from the live hint |
| `beacon_lobby_cubit:78` | keep | 21 | 1 | only test of turning read-only while open |
| `beacon_lobby_cubit:100` | keep | 3 | 1 | only test that a chat message does not re-open the lobby (advocate break) |
| `beacon_lobby_cubit:116` | keep | 27 | 3 | only test of let-back-in and of the error on a failed removal |
| `beacon_lobby_cubit:132` | keep | 5 | 1 | only test of the author guard inside ban() (advocate break); permission check |
| `beacon_lobby_entry_row_card:88` | keep | 28 | 1 | only test that the badge shows the total from the server, not the unread count (advocate break) |
| `beacon_lobby_entry_row_card:115` | keep | 27 | 1 | only test that the audience text is absent when there are messages (advocate break); takes over the "no N new text" check of entry_row_unread:333 |
| `beacon_lobby_entry_row_card:135` | keep | 27 | 2 | only test of tapping the row and of the empty-room audience text |
| `beacon_lobby_entry_row_unread:325` | delete | 26 | 0 | badge tone and total are covered by entry_row_card:115/88 and the unread divider test; its advocate break is also caught by the card sweeps. Goes with 379 lines of set-up |
| `beacon_lobby_entry_row_unread:333` | table | 25 | 1 | only unique part is "no N new text"; moved as one assertion into the table entry_row_card:115 |
| `beacon_lobby_entry_row_unread:348` | delete | 24 | 0 | checks that settling a notice does not change the badge, which the row never reads; both advocate breaks are also caught by 25 tests outside the folder |
| `beacon_lobby_entry_row_unread:369` | delete | 26 | 0 | same path as :325 in Russian; the Russian title is also checked by the card sweep |
| `beacon_lobby_error_mapping:11` | merge | 4 | 1 | only test that other error codes are not taken for a denial (second round). Moved next to the other classifier tests |
| `beacon_lobby_error_mapping:20` | merge | 1 | 1 | only test that the denial survives the link wrapper (127 other tests around it stay green). Moved next to them |
| `beacon_lobby_rail:120` | keep | 8 | 1 | only test that Questions has the navigation rail on a wide window (second round; the advocate missed it) |
| `beacon_lobby_rail:128` | keep | 13 | 2 | only test that the compact window has no rail and Back works |
| `beacon_lobby_swallowed_failures_logged:47` | merge | 18 | 1 | only test that a failed background refresh keeps the screen (advocate break). Moved into the cubit test file |
| `beacon_lobby_swallowed_failures_logged:73` | merge | 15 | 1 | only test that a failed reason probe shows no error (advocate break). Moved into the cubit test file |
| `beacon_lobby_view:170` | delete | 35 | 0 | subset of view:296, which walks the same dialog and also lets the person back in; long press and right click are covered by the shared chat tests (dozens of them catch those breaks) |
| `beacon_lobby_view:209` | delete | 21 | 0 | same rule as view:334 (no Remove on a closed Request); its advocate break is also caught by the read-only chat test |
| `beacon_lobby_view:234` | keep | 20 | 0 | kept as the one test that a recipient is not offered Remove (equal to view:345); access check |
| `beacon_lobby_view:268` | keep | 25 | 1 | only test of a badge for exactly one message (advocate break) |
| `beacon_lobby_view:286` | keep | 6 | 1 | only test of a refused reader without a standing (advocate break); access check |
| `beacon_lobby_view:296` | keep | 59 | 16 | only test of the whole remove and let-back-in walk |
| `beacon_lobby_view:334` | keep | 19 | 1 | only test of hiding Remove by the closed reason (advocate break) |
| `beacon_lobby_view:345` | delete | 17 | 0 | exact copy of view:234 with fewer checks; the advocate found nothing in two attempts |
| `beacon_lobby_view:358` | table | 26 | 1 | four reasons; now also holds 638 and 652 as rows |
| `beacon_lobby_view:374` | delete | 18 | 0 | the denial text is also checked by view:858 (Russian phone), view:393 and the error telemetry test |
| `beacon_lobby_view:386` | keep | 3 | 1 | only widget test that a load error is not shown as a denial (advocate break). Weak: checks two absences only, a blank screen would pass |
| `beacon_lobby_view:393` | keep | 21 | 1 | only test of the "removed by the author" text (advocate break) |
| `beacon_lobby_view:408` | keep | 19 | 4 | only test that the row reloads on a new standing |
| `beacon_lobby_view:442` | keep | 24 | 3 | only test of the retry after a failed read |
| `beacon_lobby_view:555` | table | 42 | 1 | nine header cases; joined with the Russian phone cases into one table |
| `beacon_lobby_view:576` | table | 43 | 1 | nine card cases; joined with the Russian phone cases into the same table |
| `beacon_lobby_view:613` | table | 36 | 1 | same case as a row of view:576; its only unique catch (isAuthor default) is kept by building the recipient row without that argument |
| `beacon_lobby_view:638` | table | 25 | 1 | row in the read-only table (closed beats Can't help) |
| `beacon_lobby_view:652` | table | 24 | 1 | row in the read-only table (Can't help with no messages) |
| `beacon_lobby_view:807` | table | 42 | 1 | five Russian phone cases; same table as view:576, with the fit and wording checks |
| `beacon_lobby_view:842` | table | 40 | 1 | five Russian phone cases; same table as view:555, with the fit and wording checks |
| `beacon_lobby_view:858` | keep | 18 | 0 | kept on the second attempt: only test that the denial text is not cut off on a phone; access text |
| `issue_862_composer_read_only_phone_ru:67` | delete | 0 | 0 | catches no break at all, not even the original #862 bug when it is put back; issue_862_composer_read_only_unfocus_test catches that one |
| `issue_862_lobby_access_wire:11` | keep | 5 | 3 | only test of the access answer over the wire; #862 regression |
| `questions_open_clears_updates:188` | keep | 19 | 8 | only test that opening Questions clears its Updates |
| `questions_phone_text_legibility:404` | delete | 3 | 0 | catches nothing in the feature; the unread count on the card is checked by several My Work tests, issue_904_request_card_unread_test among them |
| `questions_phone_text_legibility:438` | delete | 15 | 0 | same divider as questions_unread_divider:115 and basic_chat_body_test |
| `questions_receipt_copy:53` | merge | 1 | 1 | only test that the English push text does not leak into the row (advocate break). Moved to the Updates copy tests |
| `questions_receipt_copy:82` | merge | 1 | 1 | only test that a normal message is not taken for Questions (advocate break). Moved to the Updates copy tests |
| `questions_receipt_copy:95` | merge | 1 | 0 | almost a copy of destination_map_test:133, but the second attempt found two breaks only it catches (hash URL, My Work surface). Moved there |
| `questions_receipt_copy:143` | merge | 1 | 1 | only test that My Work hides Questions messages in the block (advocate break). Moved to the My Work block tests |
| `questions_receipt_copy:151` | merge | 1 | 1 | only test that the General row has no tap (advocate break). Moved; the "opened" counter, which could never change, is gone |
| `questions_screen_shared_chat:267` | keep | 23 | 1 | only test of sending a single character (advocate break) |
| `questions_screen_shared_chat:285` | keep | 23 | 1 | only test of Shift+Enter in the chat composer (advocate break) |
| `questions_screen_shared_chat:322` | keep | 23 | 0 | kept on the second attempt: only test of emoji suggestions with attachments off |
| `questions_screen_shared_chat:354` | keep | 21 | 0 | kept on the second attempt: only test of the empty state together with the Questions header |
| `questions_screen_shared_chat:382` | delete | 20 | 0 | late answer after leaving: also caught by room_cubit_close_completes_test |
| `questions_screen_shared_chat:404` | delete | 22 | 0 | checks that a class deleted in #726 is absent, and that messages are tiles; nine other tests catch the same |
| `questions_screen_shared_chat:439` | keep | 22 | 1 | only test of who carries the Author mark (advocate break) |
| `questions_screen_shared_chat:475` | keep | 24 | 1 | only test that a reply sent in Questions keeps its link to the question (second round; the advocate missed it) |
| `questions_screen_shared_chat:522` | delete | 23 | 0 | sending into the thread is also checked by :267, :285, :322 and :475; the send button by many chat tests |
| `questions_screen_shared_chat:552` | keep | 32 | 1 | only test of the disabled composer hint per reason on the full screen |
| `questions_unread_divider:115` | keep | 39 | 2 | only test of the divider following the read position |
