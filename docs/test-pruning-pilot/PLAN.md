# Test pruning pilot: `beacon_lobby` ("Questions")

Written 2026-12-22 against `main` at `12e708bb3`. Status: plan only, nothing run yet.

## 1. Goal

Find out whether we have tests that cost maintenance and protect nothing, and
whether mutation testing can prove it per test. The pilot validates the method on
one small feature. It does not predict the share of redundant tests in the whole
repository.

The pilot deletes nothing from `main`.

### Questions the report must answer
1. How many of the feature's 64 tests catch nothing, or nothing unique?
2. Are those verdicts trustworthy (owner spot check)?
3. Which breaks in the feature does no test catch?
4. What did it cost (machine time, tokens), and is it affordable for the whole client?

## 2. Why this approach

- Client: ~14,650 test declarations, 761k test lines vs 262k lib lines. Server:
  ~11,490, 572k vs 181k. (grep counts; the October audit counted differently.)
- Line-coverage overlap is a weak redundancy signal (`docs/test-audit.md`).
- Test count is not the main CI cost (per-file load and a few heavy files are).
  The expected gain is maintenance: fewer edits, tokens and false failures.
- So mutation testing is used in reverse: not to write more tests, but to build a
  matrix "break → every test that catches it".

## 3. Scope

Code (13 files, 1,204 lines): `packages/client/lib/features/beacon_lobby/`

Judged tests (14 files, 64 declarations, 3,905 lines, plus helper
`fake_lobby_port.dart`): `packages/client/test/features/beacon_lobby/`

Witness tests (20 files outside the folder that import the feature). They run
against the breaks so we know who else catches them; they get no verdict:
- `test/app/di/beacon_lobby_port_di_test.dart`
- `test/app/domain_error_ui_telemetry_test.dart`
- `test/app/router/questions_back_nav_test.dart`
- `test/data/service/questions_response_completion_test.dart`
- `test/features/beacon_threads/`: `room_cubit_hint_burst`, `room_cubit_questions_mode`,
  `room_read_echo_refresh`
- `test/features/beacon_view/`: `beacon_showcase_incoming_actions`,
  `beacon_showcase_questions_entry_discoverable_viewer`,
  `beacon_showcase_questions_entry`, `beacon_showcase_snack_bar_clears_actions`,
  `issue_1113_showcase_team_empty_offer`, `issue_415_overview_actions_focus`,
  `issue_527_offer_pending_showcase`, `issue_527_waiting_next_steps`,
  `issue_733_showcase_final_check_notice`, `request_cards_structural_sweep`
- `test/features/post_view/post_info_sheet_add_fact_test.dart`
- `test/features/realtime/open_request_change_refresh_test.dart`
- `test/support/attention_case_factory_contract_test.dart`
- `test/ui/widget/room_composer_grapheme_counter_test.dart`

Excluded: generated `test/_bundle/*` (they re-import other tests and would be
counted twice) and the two web e2e files under `integration_test/`.

Because witnesses are limited to this list, "nothing else catches it" means
"nothing else among these 34 files". That is conservative in the safe direction
only for tests we keep; before a real deletion see §8.

## 4. Tooling

`dmkasperski/mutant` (BSD-3), pinned to `bcd0234b1a1f21318011e2da87cc589fcf64035f`
(2026-12-15). Needs Dart >= 3.13 (we have 3.13.0). It uses analyzer ^14.7.0 while
our lock file has 13.3.0, so it must be installed as a separate tool, not added as
a dev dependency. Source reviewed only partly; nothing has been run.

Useful as is: `run --files`, `--ui all` (UI breaks without golden tests),
`--dry-run`, `--only <id>`, `restore`, JSON report.

Gaps to patch (in a fork outside the repo):
1. **All killers.** `_apply()` in `lib/src/engine.dart` receives every failure but
   stores one `killedBy` and stops once the mutant is no longer pending.
2. **Test allowlist.** It selects every `*_test.dart` that reaches the file through
   imports, including `test/_bundle/*` and possibly hundreds of router-level tests.
   Restrict selection to the 34 files.
3. **Extreme operator** (not present): empty function body / default return
   value / `SizedBox.shrink()` from `build`.

Fallback if it cannot handle our project: `ikesyo/dart_mutator --kill-matrix`
(MIT). Kill matrix is per test file only, and Flutter only works on its slow path.

## 5. Phases

### Phase 0: isolation
- Worktree `$PILOT/worktree`, branch
  `pilot/test-pruning`, from current `main`. Record the SHA.
- `flutter pub get` and code generation.
- Never run the tool in the main checkout: it rewrites `lib/` in place, and Alloy
  landing sweeps that tree. No commits to `main`, no beads, no Alloy stop/start.
- `/home` is 95% full (49 GB free): check before and remove the worktree at the end.

### Phase 1: baseline
- Run the 34 files twice:
  `./scripts/run_tests.sh client-files <paths>`
- List flaky and failing tests and exclude them. Record per-file duration.
- Note `timing`-tagged tests; they are excluded.

### Phase 2: tool check (gate)
- Install the pinned commit outside the repo. Read the code that writes, restores
  and spawns processes before the first run.
- `--dry-run` on all 13 files to get the mutant count.
- Run on `domain/use_case/beacon_lobby_case.dart` (logic) and
  `ui/widget/beacon_lobby_entry_row.dart` (widget, `--ui all`), wrapped in
  `scripts/run_with_test_cleanup.sh`.
- Re-apply 5 mutants by hand (mix of killed and survived), run the tests, compare.
- Check `git status` / `git diff` is clean after a normal run and after an
  interrupted one followed by `restore`.

**Stop** if a hand check disagrees for an unexplained reason or `lib/` is not
restored. Then try the fallback. After this phase, give a time estimate based on
the measured cost per mutant.

### Phase 3: patch
- Implement the three gaps from §4.
- Check the patched matrix on one mutant that several tests should catch: every
  one of them must appear, at test-name level.

### Phase 4: extreme pass
- One break per function / widget in all 13 files.
- Output: functions no test notices; tests that notice no break at all.

### Phase 5: detailed pass
- Ordinary mutants over the 13 files, in short batches (the machine-wide test
  queue is shared with Alloy; never two wrapped runs in parallel; low priority).
- Output: `matrix.json` (mutant → failing tests) and per test: caught total,
  caught uniquely, duration.
- Do not count kills from timeouts or compile errors as evidence for any test.

### Phase 6: candidates
A test is a candidate if it catches nothing, or nothing that another test does
not catch. Add cheap signals as context only: no assertions, presence-only
assertions, no interaction, more mock setup than assertions, edits to the test
without related lib changes (git history), gate-log failures.

Protected, never proposed for deletion: access/permission and privacy checks,
money, migrations, and regressions for real bugs (issue number in name or
history, e.g. `issue_862_*`) unless another test is shown to catch the same break.

**Unit of "unique":** if two tests catch exactly the same set, only one of them may
be removed. Resolve candidates one at a time and recompute after each removal
(greedy set cover), never all at once.

### Phase 7: adversarial review
For each candidate:
1. Prosecutor: states why the test is redundant, citing the matrix.
2. Advocate (another model family, Codex): names one concrete break in the code
   that only this test would catch.
3. Inject that break and run. It settles the dispute, not the argument.
4. Neither reviewer is told any reduction target.

A survivor in the matrix does not prove a test useless (the operators may simply
miss what it guards), which is why step 2 exists.

### Phase 8: verdicts
| Verdict | Meaning |
|---|---|
| keep | catches something unique, or protected |
| table | fold into a table-driven test with its siblings |
| merge | move into another file (saves load time) |
| QA | only judged by eye or in a real browser (look, spacing, focus, scroll); add to the screen's QA checklist first |
| delete | catches nothing unique, advocate failed, or behaviour is obsolete |
| defer | unsure; keep and list |

Store in `decisions.jsonl`: test id, file, verdict, reason, evidence (mutant ids),
hash of the test body and of the covered lib files. A changed hash reopens the
decision.

### Phase 9: verification
- In the worktree only, apply all `delete`, `table` and `merge` changes.
- Rerun phases 4 and 5 including the advocates' breaks.
- **Acceptance:** remaining tests are green twice, and every break caught before is
  still caught. Exception: purely visual checks handed to QA, listed one by one.

### Phase 10: report
`$PILOT/REPORT.md`:
- verdict and reason for all 64 tests; counts per verdict;
- lines and seconds saved; test volume before/after; share of caught mutants
  before/after;
- breaks nobody catches (listed, not fixed);
- machine time, tokens, problems with the tool;
- recommendation: roll out, change criteria, or stop.

## 6. Owner decision points
1. Start (approve this plan).
2. After phase 2 only if the gate fails.
3. After the report: check 15–20 random `delete` verdicts (or all, if fewer).
   Disagreement with a noticeable share means changing criteria and rerunning.
4. Whether to land the deletions, and whether to continue.

## 7. Risks
| Risk | Mitigation |
|---|---|
| Young tool, wrong results | pinned commit, hand check, gate in phase 2 |
| Operators miss what a test guards | advocate step, protected list |
| Flaky test looks like a killer | two baseline runs; rerun unique kills |
| Mutated code left behind | separate worktree, `restore`, `git status` check |
| Load on the shared machine | short batches, one queue, low priority |
| Small feature is not representative | treat result as method check only |

## 8. After the pilot (not part of it)
- Rollout one feature per bead/PR, tests only, deletion in its own commit,
  starting where tests are edited most. Before landing, run the same breaks against
  the full client suite or at least the affected set.
- Next target: `post_view` (352 tests, ~7.5 test lines per code line).
- Entry filter, to be proposed separately with the report: mark new tests as
  permanent or temporary before landing; reviewer asks "which break does only
  this test catch?"; replace "a phone+RU test per UI change"
  (`.cursor/rules/fix-completeness.mdc`) with one matrix per screen.
