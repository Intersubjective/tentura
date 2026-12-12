# Speculative push ("push as is, fix red CI first"): review (Opus 5.5, 2026-12-11)

Read-only. Inputs: the brief, `gate-failure-analysis.md`, `next-steps-opus.md`, `next-steps-astra.md`, `.github/workflows/pipeline.yml`, and read-only `gh` queries against `Intersubjective/tentura`. Web sources were read on 2026-12-11 and are treated as data. No repo, scheduler or test was touched.

## 0. Verdict
Adopt the idea that CI is the gate and that pushes happen often without stopping the lanes. Change three parts of it:
1. **Do not let red reach origin/main.** Push to a `staging` branch and fast-forward `main` only when CI is green (the Bors pattern). It costs the lanes nothing, because they never wait for CI.
2. **Revert first, with the manager as sheriff.** An Alloy P0 bead cannot meet a 30-minute clock: the median gate alone takes 25 minutes, and the lane is serial. The P0 bead should do the reland, not the first response.
3. **Do not start the pilot while the gate still excuses real regressions.** Until the a\* fix is live and "pre-existing" excuses are content-matched, the pilot would measure Alloy's bug, not the push policy.

### Facts I checked that change the picture
- **Origin CI has almost never been red.** Since 12-03 there were 24 push runs on main: 22 green, 2 red (12-03 and 12-04), and one green only on its second attempt (12-06, `b71f85490`). That last one is the only flake I observed.
- **The 12-07..12-09 red main was local only.** `7hjc.4` landed locally at 12-07 06:29. It reached origin only in the 71-commit push of 12-10 (`74efffb92`), after the fixes `np9w`/`7nej` had already landed. So the old process kept origin green, but local main stayed red for about 3 days. Red-base multiplication is a local problem. Push policy neither causes it nor cures it; only earlier detection helps.
- **Frequent pushes therefore help.** Every push runs the full suite on what the per-bead gate excused. Pushing every 2 h instead of daily cuts the time to detect by about 10x.
- **The workflow already does part of what the proposal asks:**
  - `deploy-dev` needs `test-shards == success`, so dev deploys only from green already.
  - Main runs one at a time, and a newer push replaces a waiting run. So one red run can cover several pushes.
  - `changes` diffs against the last green push run, so red stays red until it is fixed. That is correct, but it means CI never tells you the culprit.
  - PR CI runs affected tests only, without pg unless a PR has the `ci:full` label.
- **Two security settings are off.** The repo is public and org-owned. `main` has no branch protection, and secret scanning and push protection are disabled (`gh api …/security_and_analysis`).
- **"Today's batch push" was not on origin when I checked.** origin/main was still `74efffb92` (12-10 12:54).
- **CI wall time is longer than the brief says.** The last two main runs took 16 and 21 min including deploy, not 14.

## 1. Critique: where the plan is wrong, risky or missing a safeguard
1. **Red-base multiplication.** Lanes land on local main before CI rules. When CI goes red, every bead landed since the culprit sits on a red base. The local known-red logic then excuses the red test as "pre-existing", which is the masking seen in 33/99 cases. Each excuse can hide new offenders.
   - Safeguard: once CI confirms a red test, Alloy may not excuse it. Beads whose gate selection includes that test hold their landing; all other beads continue. If red lasts more than 2 h, hold every landing except the revert or fix.
2. **The P0 bead as first response.** A bead goes through refine, tests, implement and a 25-min gate, so even a 2-line edit costs about 1 h of serial lane time (7qdby). The 30-min/2-h clock is only reachable by a person or script doing `git revert`.
   - Make **revert the default**, as ChromiumOS's "revert-first project" policy and Skia's "revert first, ask questions later" do. File the P0 bead as "reland culprit with fix", with the CI log attached.
3. **Flaky vs regression is undefined.** Without a definition, every red becomes either a stop-the-line or an excuse.
   - Red = the same SHA fails again after one rerun of the failed jobs.
   - Passes on rerun = a flake event. Log it, but do not stop the line.
   - Runner, network or docker-pull failures = infrastructure. Rerun them and do not count them.
4. **Attribution and bisecting.** With daily batches of 70-98 commits and merged CI ranges, there is no culprit without a bisect.
   - Keep each push range small: at most 15 commits or 2 h.
   - Bisect locally with only the failing test files. Most red tests are seconds-long source scans, so `git bisect run` over 15 commits takes about 4 steps.
   - First rerun the failing test 3 times on head to make sure it fails consistently. This is flake-aware culprit finding in the Google TAP style.
5. **Reverts under two lanes.** The culprit is also in the client lane's branch and has dependents on local main.
   - Revert on local main. The same commit goes into the client lane at its next merge.
   - If the revert conflicts with dependents, revert the dependents too, or fix forward within the 2-h budget. Never revert on origin alone.
   - Check after every revert that both lanes' bases contain it.
6. **Cloud PRs on a red main.** Cursor PRs branch from origin/main.
   - If main is red, agents "fix" the unrelated red test inside their PR, which duplicates work and conflicts with the revert. PR CI without pg also hides pg regressions.
   - The staging variant removes this problem, because main is always green. In the direct-to-main variant, pause cloud-PR dispatch while main is red.
7. **Secrets and security.** The repo is public, so a pushed secret is leaked at once, and a revert does not help: the secret has to be rotated.
   - Before the pilot, enable secret scanning and push protection. They are free for public repos and currently disabled.
   - Make consilium-required paths a **deterministic glob list**, not agent judgement: migrations, auth/OAuth, privacy, MCP, Hasura metadata and permissions, `.github/workflows/**`, and the gate's own scripts (`run_tests.sh`, `affected_tests.py`, `ci_changes.py`, `run_with_test_cleanup.sh`), plus Dockerfiles, compose files and env templates.
   - A change to the workflow or gate scripts could switch the gate off, so these files must be on the list.
8. **Asynchronous review rots** unless it has a deadline and a defined output.
   - Review within 24 h. Findings become beads.
   - A high-severity finding on a pushed change means revert, not a backlog item.
9. **Deploy gating conflicts with the brief.** Dev deploys only from fully green CI. The brief says dev may run with red non-critical tests, but any red shard freezes dev today, and QA bots then test a stale build.
   - Keep the strict rule during the pilot: it is the incentive, and fast reverts keep freezes short.
   - Measure dev lag, and do not loosen deploy gating now.
   - Treat a failure to build or start as Sev-0: revert at once, no fix-forward window.
10. **Client-lane merges every 4-6 h only help in both directions.** Main must also flow into the client lane. Otherwise the lane keeps working against a stale main, and the 7 merge defects come back.
    - Each merge runs the fast pre-push set on the merged tree before it goes to staging.
11. **The estimates are not additive, and they aim at the wrong lever.**
    - The large cost in the brief was more than 5 h of lane downtime during the batch, not the suite minutes. Pushing a snapshot SHA without stopping the lanes removes most of that.
    - The bigger levers are still the gate fixes: the a\* bug, content-matched excuses, and server-unit duplication (32.8 h per 2 weeks, 23.6 h of flaky-bead churn).
    - I cannot verify +5-8% or +10-15%.

## 2. Practices and how well they fit (2 lanes, 1 repo, 1 owner)
| Practice (source, date) | What it says | Fit | Cheapest first step |
|---|---|---|---|
| Not Rocket Science rule / bors ([graydon/bors](https://github.com/graydon/bors), ~2013-14; [Jane Street](https://blog.janestreet.com/making-never-break-the-build-scale/)) | Main only ever moves to a tree that passed tests | **High** | A `staging` branch whose green pipeline run fast-forwards `main` (one job). Note: a push made with `GITHUB_TOKEN` does not start a new workflow run ([GitHub docs](https://docs.github.com/en/actions/concepts/security/github_token)), so deploy dev from the staging run itself. |
| GitHub merge queue ([docs](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue); GA [2023-07-12](https://github.blog/changelog/2023-07-12-pull-request-merge-queue-is-now-generally-available/)) | Speculative merge groups, build concurrency 1-100, merge limits, a failing PR leaves the group and the rest rebuild | **Medium.** Free for public org repos (ours is one), but it needs a PR per lane batch | Step 2 if the staging branch works: add the `merge_group` trigger and open one PR per lane batch, so the two lanes are tested on top of each other |
| Zuul dependent pipeline ([docs](https://zuul-ci.org/docs/zuul/9.4.0/gating.html)) | Tests each change speculatively on top of the ones queued ahead of it, then drops failures and retests the rest | Low (infrastructure); the idea carries over | Test the client batch on top of the main batch, which the merge queue does |
| Mergify / Aviator batching and bisection ([Mergify batches](https://docs.mergify.com/merge-queue/batches), [Aviator affected targets](https://docs.aviator.co/mergequeue/concepts/affected-targets)) | Batch, bisect on failure, independent queues per affected target | Low; vendor tools | None. Alloy's `gate_batch` plus the bisect script covers it |
| Uber SubmitQueue ([EuroSys 2019](https://www.uber.com/blog/research/keeping-master-green-at-scale); [summary](https://blog.acolyer.org/2019/04/18/keeping-master-green-at-scale/)) | Before it, the iOS mainline was green only 52% of the time; afterwards it stayed green | The concept fits; the conflict-prediction model does not at 2 lanes | The staging branch |
| Google TAP presubmit/postsubmit, culprit finding, SafeRevert ([ICST 2024](https://hackthology.com/saferevert-when-can-breaking-changes-be-automatically-reverted.html), page dated 2024-05-27) | Culprit finding is 99.5% accurate per test but 77% per change. Auto-revert needed a model to reach about 0.5% bad reverts at 56% recall | **Medium.** The lesson: automatic revert needs flake-aware evidence | A script that reruns 3x, bisects, and proposes a revert; the manager approves it. Automate only after a week with no bad reverts |
| Flaky-test policy ([Google Testing Blog, 2016-05-27](https://testing.googleblog.com/2016/05/flaky-tests-at-google-and-how-we.html); [ChromiumOS](https://chromium.org/chromium-os/developer-library/guides/testing/breakages-and-flakes)) | Treat flakes as high priority. "Informational" tests may not be used to land a breakage | **High** | Rerun once; 2 flakes in 7 days means fix or delete within 72 h. A quarantine list may hold a test only with an owner and an expiry, and CI fails when an entry has expired |
| Revert-first sheriff ([ChromiumOS](https://chromium.org/chromium-os/developer-library/guides/testing/breakages-and-flakes); [Skia](https://skia.googlesource.com/skia/+/chrome/m45/site/dev/sheriffing/index.md)) | "A revert is always preferred over a forward fix" | **High** | The manager session is the sheriff; write the rule down |
| Trunk-based development ([trunkbaseddevelopment.com](https://trunkbaseddevelopment.com/committing-straight-to-the-trunk/)) | Committing straight to trunk assumes a full local build before every push, and "slow is ten [minutes] or above"; otherwise use short-lived branches plus CI | **High.** Without the local full suite, you are in the "branch plus CI" style, which argues for the staging branch | Staging plus a 2-h cadence |
| Test impact analysis ([Meta predictive test selection, arXiv 1810.05286](https://arxiv.org/abs/1810.05286), 2018/19) | A subset catches over 99.9% of faulty changes; flakes are handled by aggressive retries | Low (needs data volume) | `affected_tests.py` already exists; keep a full run per push |
| Agent-first merging ([OpenAI "Harness engineering", 2026-02-11](https://openai.com/index/harness-engineering/)) | "Minimal blocking merge gates", flakes handled "with follow-up runs", "corrections are cheap, and waiting is expensive", but "irresponsible in a low-throughput environment" | **High in spirit**: it supports the owner's direction | Adopt the principle. Their reported use of a merge queue comes from [secondary reporting](https://latent.space/reading/podcast-193478192-part-1/) only |
| Error budget for main | A cap on red hours that triggers stricter gating when spent | **High** | ≤2 CI-confirmed red hours per day; spending it turns the pre-push full suite back on for 24 h. I found no published CI standard for this; it is my adaptation of the SRE idea |

## 3. Recommended pilot (7 days)

### Preconditions (all must hold on day 0)
1. Both schedulers are restarted with the a\* fix (`6d89ba4e`).
2. The known-red check no longer excuses a test that was green at the last-green SHA.
3. Local main passes the full suite once; tag that commit `last-green`.
4. Secret scanning and push protection are enabled.
5. The `staging` branch and the fast-forward-on-green job exist (about 1-2 h of workflow work).

### Rules
- **Push.** Every 2 h, or after 15 commits, whichever comes first. A manager script pushes a snapshot SHA of local main to `staging` without stopping the lanes. Before the push, the fast set runs: analyzer, client-gates, source-scan and architecture contracts, about 10 min.
  - The consilium runs pre-push only when a commit touches the security glob list.
  - Every other push gets an asynchronous review within 24 h.
- **Red.** A pipeline run on `staging` is red when a job required by `deploy-dev` fails on the same SHA after one `gh run rerun --failed`. Build or start failure is Sev-0.
- **Response.** The manager acts as sheriff.
  - Within 10 min: rerun the failing test 3x on head, then bisect locally over the range.
  - Within 30 min: `git revert` the culprit on local main and push.
  - A fix-forward is allowed only if the fix is a single-file edit that is already green on the failing test within those 30 min.
  - The **P0 bead is "reland X with fix"**, at the head of the culprit's lane. Inject it with bd priority 0 plus a dispatch-next label. Do not route the first response through Alloy.
- **Holds.** A CI-red test is never excused locally.
  - Beads whose selection contains the red test hold their landing.
  - If red lasts more than 2 h, all landings hold except the revert or fix.
  - If red lasts more than 4 h, the owner decides.
- **Lanes.** Client to main, and main to client, every 4-6 h. Each merge goes through staging like any push.
- **Deploy.** Only from green staging runs, as `deploy-dev` already requires. Dev may lag.

### Metrics and targets
| Metric | Target |
|---|---|
| Red hours on origin/main | 0 |
| CI-confirmed red hours on staging/local per day | ≤2; no episode >2 h |
| Culprit landing to CI red | p50 ≤3 h |
| Push to CI verdict | p50 ≤25 min |
| Red to green | p50 ≤45 min, p90 ≤2 h |
| Beads landed on a red base | ≤3 per episode, ≤10 per week |
| Reverts | 2-6 per week, with ≤1 bad revert (relanded unchanged) |
| Flakes cured by rerun | ≤5% of runs |
| Lane downtime for pushes | ≤15 min per day (was >5 h) |
| Dev deploy lag | p50 ≤1 h |
| Defects per cross-lane merge | ≤1 |
| Beads per lane per day | above the 12-04..12-10 baseline |
| High-severity findings from asynchronous review | 0 |

### Abort the pilot and return to the old process if any of these happens
- A secret or a security-glob change reaches origin without consilium.
- Dev does not build or start for more than 1 h.
- CI-confirmed red exceeds 6 h in any 24 h, or one episode exceeds 4 h.
- There are 2 or more bad reverts.
- More than 15 beads land on a red base in the week.
- Throughput stays below baseline for 3 days in a row.

## 4. What I could not verify
- The throughput estimates (+5-8%, +10-15%) and the "7 merge defects / >5 h downtime" figures. I could not find today's batch on origin.
- The CI time of about 14 min: I saw 16-21 min wall time in two runs.
- Whether `changes`, the `merge_group` event, and a staging fast-forward work with the existing `pipeline.yml` without edits. I read the workflow but did not test it.
- Whether Alloy can hold landings per selected test, or put a bead at the head of the queue, without code changes. I did not read Alloy's scheduler.
- Google's "about 16% of tests flaky" and "1.5% of runs" figures: only search snippets; the page body did not load.
- OpenAI's use of a merge queue: secondary source only.
- Vendor pricing for Mergify or Aviator on open-source repos.
- The masking count (33): it is the analyst's heuristic.
