# Test pruning by mutation testing: pilot and decision (2026-12-23)

**Status: parked.** A full pruning pass is not planned. No test was deleted. Everything
needed to resume is in this folder.

## Why it is parked

The pilot ran on one small feature (`beacon_lobby`, "Questions", 64 tests). The method
finds candidates well but its verdicts need a reader, and it is too expensive to scale.

| | Pilot (measured) | Whole client, if the ratio held (extrapolated) |
|---|---|---|
| Test lines | -1,256 (-34% of the feature's 3,742) | about -240k of 721k |
| Test time | -28% (about 4 s of 14.5 s wall) | at most about 5 of ~17 min per full run; 2-4 min is more realistic |
| Machine time for the analysis | ~3.5 h | ~800 h |
| Advocate tokens (GPT-6.3-Astra) | 5.7 M input (5.1 M cached), 42 k output | ~1.2 billion input |

The extrapolation rests on one feature with 0.5% of the client's tests and may be wrong
by a large factor. Start-up and compile time do not shrink, so wall time gains less than
the sum of test times. The server suite (583k test lines, database-backed) was not
studied at all.

## Most useful side result: behaviour no test protects

107 of 326 tool breaks were caught by no test. The ones worth a test are listed in
`REPORT.md` ("Breaks nobody catches"): `BeaconLobbyRepository.open/ban/unban` never run;
the entry row does not reload after returning from Questions; tapping the large card and
the Retry button can do nothing without any test failing.

## Method

The idea is mutation testing used in reverse: build a matrix "break in the code -> every
test that fails", then ask which tests catch nothing that another test does not catch.

1. **Isolate.** A separate worktree; the tool rewrites `lib/` in place. Branch from a
   recorded SHA. No changes to the main checkout.
2. **Scope.** Judged tests = the feature's test folder (64 declarations). Witness tests =
   every other test importing the feature (`data/witness.txt`); they run against the
   breaks but get no verdict. Generated bundles and web e2e are excluded.
3. **Baseline twice**, list flaky and failing tests (`scripts/baseline.sh`).
4. **Tool check gate.** Re-apply 5 mutants by hand and compare the failing test list
   (`scripts/cmp_hand.py`); verify `lib/` is restored after a normal and a killed run.
5. **Matrix.** `dmkasperski/mutant` (BSD-3) pinned to
   `bcd0234b1a1f21318011e2da87cc589fcf64035f`, patched (`mutant-tool.patch`) to record
   every killing test instead of the first, restrict tests to an allow-list, and add
   "extreme" operators (empty body, default return, empty widget) and a few more
   (`scripts/batch.sh`, `scripts/drive.sh`, `scripts/matrix.py`). Timeouts and compile
   errors are not evidence for any test.
6. **Candidates** by greedy set cover, one removal at a time (`scripts/greedy.py`,
   `scripts/analyse.py`). Permission, privacy, money, migration and real-bug regression
   tests are protected.
7. **Prosecutor / advocate.** The prosecutor cites the matrix; an advocate from another
   model family must name a concrete break only this test would catch
   (`scripts/briefs.py`, `scripts/advocates.sh`, prompts and answers in `advocate/`).
   The break is then injected and run (`scripts/inject.py`, `breaks/`): the run settles
   the dispute, not the argument. No side is told a reduction target.
8. **Verdicts**: keep, table, merge, delete, move to QA checklist, defer
   (`data/decisions.jsonl`, with hashes of the test body and covered files; a changed
   hash reopens the decision).
9. **Verify.** Apply the changes, rerun the matrix and all injected breaks; the remaining
   tests must be green twice and catch everything that was caught before
   (`scripts/after.sh`).

## Lessons (read before resuming)

- Simple operators overstate redundancy: 49 of 64 tests looked unnecessary, 13 were.
- One advocate attempt is not enough (it would have deleted 4 useful tests); unlimited
  attempts defend almost anything. Fix a plausibility rule before the run: one condition
  in one place counts; length limits and unrelated-condition combinations do not.
- The tool cannot drop one half of a condition, which hid a permission check.
- Breaks outside the feature must be run against that code's own tests (13 of 21
  "unique" ones were also caught there).
- Test count is not the main cost: whole files with nothing unique gave most of the
  saved lines (953 from three files). Look for those first.
- Never use `git stash` in a helper worktree: the stack is shared with the main checkout.

## If we come back

1. Do not prune everything. Pick the ~20 test files that cost the most (runtime from
   `scripts/test-durations.json`, plus how often they are edited or fail gates).
2. Rank whole files first; drop to single tests only inside large files.
3. Use two fixed rounds (one advocate, one reviewer over every assertion of a delete
   candidate) with the plausibility rule written into the plan.
4. Before landing any deletion, run the same breaks against the affected client set.
5. A cheaper follow-up with value of its own: add tests for the uncaught behaviour above.

## Files

| Path | Content |
|---|---|
| `PLAN.md` | the plan as approved |
| `REPORT.md` | full results, all 64 verdicts with reasons, lost and uncaught breaks |
| `pilot.patch` | the test-only change (applies to `047548e5f`; not landed) |
| `mutant-tool.patch` | our changes to the pinned `mutant` commit |
| `scripts/` | drivers and analysis. `$PILOT` = working folder of the pilot, `$REPO` = this repository; set them before running |
| `breaks/` | hand-made and advocate breaks as `{file, old, new}` edits |
| `advocate/` | advocate prompts and answers |
| `data/` | matrices, mutants, reach, verdicts, inventories, test lists |
