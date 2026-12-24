import json
P='$PILOT/'
D=[json.loads(l) for l in open(P+'decisions.jsonl')]
adv2={b['id']:b for b in json.load(open(P+'out/adv/adv2.breaks.json'))}; aft=json.load(open(P+'out/adv/after.result.json'))
lost=[k[2:] for k,v in aft.items() if not v['fails']]
short=lambda i:i.replace('beacon_lobby_','').replace('questions_','')
T='| Test (file:line) | Verdict | Breaks caught | Only by it | Reason |\n|---|---|---|---|---|\n'
for d in D:
    e=d['evidence']; T+=f"| `{d['id']}` | {d['verdict']} | {len(e['mutants'])+len(e['injected'])} | {len(e['unique'])} | {d['reason']} |\n"
LT=''.join(f"- `{k[5:-2]}`: {adv2[k]['why'].split('. ')[0]}. Not counted: {adv2[k]['rule']}.\n" for k in lost)
open(P+'REPORT.md','w').write(f"""# Test pruning pilot: report (`beacon_lobby`, "Questions")

Run 2026-12-22/23 on `047548e5f`, plan in `PLAN.md`. Nothing was committed, pushed or deleted from `main`.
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

""" + ''.join(f"{n}. `{d['id']}`: {d['reason']}.\n" for n,d in enumerate([d for d in D if d['verdict']=='delete'],1)) + f"""
Access checks among them: `beacon_lobby_view:209`, `:345`, `:374`. Each has a remaining test that catches the same breaks (`:334`, `:234`, `:858`).

## Breaks lost by the deletions

These 12 come from the advocate's second attempt and are caught by none of the tests I reran after the change.

{LT}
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

- The tool ([pinned commit] `bcd0234b1a1f21318011e2da87cc589fcf64035f`) could not list all failing tests per break. A patched fork adds that and more kinds of break (`tool/fork`, branch `pilot`). It restored the code after a normal stop; after a hard kill its `restore` command did.
- Its operators cannot drop one half of a condition. That hid the check "a recipient is never offered Remove".
- Breaks outside the feature must be run against that code's own tests. Of 21 such breaks that looked unique, 13 were also caught there.
- The plan says 20 witness files; its list has 21.
- Not done: the gate-log failure signal (context only in the plan).
- My mistake: I used `git stash` in the pilot worktree, which is shared with the main checkout. My entry was on the shared stack for about 5 minutes. I removed it by its hash; the other 36 entries are unchanged.

## Recommendation: change the criteria, then try one more feature

1. Do not roll out as is. The tool is good at finding candidates and poor at giving verdicts.
2. Look first for whole files whose tests catch nothing unique. Six such files gave 1,243 of the removed lines.
3. Replace the open-ended advocate with two fixed rounds: one advocate attempt and one reviewer pass over every assertion in a delete candidate. Put the plausibility rule in the plan.
4. Run breaks outside the feature against that code's tests from the start.
5. The uncaught breaks may be worth more than the deletions: the repository, the card tap and Retry have no test at all.

## All 64 tests

"Breaks caught" counts tool breaks and hand-injected breaks of the first two rounds.

{T}""")
print(len(lost)); 
