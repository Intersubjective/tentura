# Speculative push mode: shelved plan (2026-12-11)

**Status: not started. The owner cancelled the pilot on 2026-12-11.** Reason: the expected gain is 10-15% at best, and concurrency here is low (two lanes with little overlap), so the added machinery and risk are not worth it now. Revisit when concurrency grows (more lanes, many cloud-agent PRs) or when the daily push cost stays above a few hours after the gate fixes.

This document keeps everything learned so the idea can be restarted without redoing the research.

## The idea
Push batches to origin without the long local full suite and the synchronous multi-model review, treat GitHub CI as the gate, put a red CI first in the queue of both lanes (stop-the-line), deploy dev only from green commits, and merge the client lane into main every few hours instead of daily.

## Numbers that framed the decision
- Estimated gain (manager, unverified): +5-8% from dropping the duplicate pre-push suite, +10-15% from frequent client-lane merges; the two overlap. Astra: +5-8% plausible, the +10-15% not defensible numerically (one painful 98-commit integration is evidence of a problem, not of the normal cost).
- Baseline (2026-12-04..11): landing gate = 44% of run wall time; real gate send-back rate 18% overall (25% on main after 12-04, 33% on client), the displayed 68% counted excused failures; 23 real regressions were wrongly excused as flaky; 37 auto-filed flaky beads cost 23.6 h. See manager-ctl/evidence/gate-failure-analysis.md.
- Origin CI was red in only 2 of 24 main runs since 12-03; the long red period (12-07..12-09) was local only. More frequent pushes would have caught excused regressions about 10x sooner (Opus).
- The 2026-12-11 batch push (82 lane commits + 16 main) cost over 5 h of lane downtime and exposed 7 semantic merge defects, partly from manager mistakes (a gate script that always reported rc=0, stale generated code in the worktree).

## What both reviewers (Opus 5.5 with web research, Astra) agreed on
Approve only a bounded one-week pilot with these changes (full rules below):
1. Candidate branch `staging`; fast-forward `main` only when required CI is green (bors pattern; GitHub merge queue as a later step, needs the merge_group trigger and PRs).
2. A shared landing freeze on both lanes and cloud-PR merges when CI goes red; cap unverified speculation at one batch / three beads.
3. One integration controller, one incident owner, one repair lease; revert-first with an expected-head check; wall-clock deadlines (owner 5 min, decision 15, focused fix 30, else revert; full green 120).
4. The P0 bead alone cannot meet a 30-minute clock (median gate 25 min, lane is serial).
5. Coverage contract: GitHub CI is NOT the same as the local full suites (it excludes most `mr` tests and client `pg` tests; found by Astra in .github/workflows/pipeline.yml). Add them to candidate validation or run a scheduled daily broad audit recording the SHA.
6. Deploy contract: dev deploys only the exact validated SHA, build once, no mutable latest; the current deploy script stops running containers before the new ones start (fix to build-first with rollback).
7. Reverts pushed with GITHUB_TOKEN do not trigger workflows; use a GitHub App or dispatch validation for the recovery SHA.
8. Security: secret scanning and push protection (enabled 2026-12-11; a pushed secret needs rotation, not revert); synchronous review for migrations, auth, privacy, MCP security, workflows, gate and deploy scripts. main already has rulesets (PR checks required with owner bypass, no history rewrite, release).
9. Retries diagnostic only (one rerun of the failed shard; the first failure is preserved), quarantine only by explicit decision with an expiry of 72 h; unknown results block.
10. Order of adoption: trustworthy verdicts and recovery first (done), integration frequency second, removing the duplicate local suite and routine synchronous consilium last. The per-bead gate relaxation is a separate measured experiment.
11. Judge by net retained output per agent-hour, not final-green percentage; the host move, the parser fixes and the restored baseline are confounders for any one-week comparison.

## Pilot metrics and abort conditions (if ever run)
Targets: 0 red hours on origin/main (staging model); staging red exposure avg <=30 min/day and <=3.5 h/week; failure-to-freeze <=2 min; 0 ordinary landings on a known-red base; push-to-green p95 <=30 min; incident recovery median <=45 min, max 120; client integration age p95 <=4 h; revert rate <=10%; dev freshness p95 <=1 h; net throughput +5% without more owner effort.
Abort on: landing after a freeze, a secret/auth/privacy escape, a destructive migration, an unvalidated artifact deployed, an incident over 2 h, more than 6 red hours in a week, dev not recovered in 5 min, async review over 6 h late, more than 20% of batches reverted (after 10), repair work over 20% of agent-hours over 48 h.

## Prerequisite beads (what to do with them now)
- tentura-6lu80 deploy: build first, keep the old containers, roll back: valuable on its own, kept.
- tentura-z48s4 CI audit of the suites the pipeline excludes: closes a real coverage gap, kept.
- tentura-9lx88 staging -> main fast-forward workflow: only needed by this mode, parked (manual, P4).
- Alloy work (shared landing freeze flag, incident bead injection that preempts a speculative buffer) was not started.

## Full pilot rules (manager synthesis)
Sources: speculative-push-opus.md, speculative-push-astra.out. Both approve a bounded one-week pilot with changes.

## What changes vs the owner's original idea
1. **Candidate branch, not direct main.** Lanes push to `staging`; a workflow fast-forwards `main` only when the required CI is green (bors pattern). origin/main stays green; Cursor PRs and QA bots always see green.
2. **Shared landing freeze.** On a red `staging` run: both lanes AND cloud-PR merges stop landing (independent branch work continues). Freeze within 2 min of the first failing check.
3. **Speculation cap:** at most 1 unverified batch (<=3 beads) outstanding at a time.
4. **One integration controller (the manager), one incident owner, one repair lease.** One incident bead per failing batch (not per shard), repair-or-revert decided by wall-clock: owner in 5 min, decision in 15, focused fix in 30, else revert; full green within 120 min. Revert commits with an expected-head check, never force-push, whole small batch if attribution is uncertain. The incident bead is "reland X with fix".
5. **Red = same commit fails again after one rerun of the failed jobs**; unknown/lost/skipped/timed-out results block (pending is not green). Build or start failure is top severity. A test red in CI is never excused locally.
6. **Coverage contract.** CI today excludes most `mr` tests and client `pg` tests, so it is NOT the same as the local full suites. Before dropping the local full suite: either add those to the candidate validation or run them in a scheduled daily broad audit that records the tested SHA. Security/visibility-relevant mr checks and affected client-pg checks stay required before promotion.
7. **Deploy contract.** Dev deploys only the exact validated SHA (build once, record image digest, no mutable latest); the deploy script currently stops running containers before the replacement starts: fix to build-first and keep the old one until the new one is healthy (rollback). Browser smoke after deploy.
8. **Consilium** stays synchronous for: migrations, auth, privacy, MCP security, `.github/workflows`, gate scripts, deploy scripts. Routine pushes are reviewed async within 4 h; a critical finding opens the same incident.
9. **Secrets.** Secret scanning + push protection enabled (done 2026-12-11); a pushed secret needs rotation, not revert.
10. **Revert pushes by GITHUB_TOKEN do not trigger workflows**: use a GitHub App token or dispatch validation for the recovery SHA explicitly; test before automating reverts.
11. **Cadence:** push a ready batch within 1 h when the slot is free; client lane integrates every 4 h (6 max) or when 3 eligible beads accumulate. Keep per-bead gates as they are (a separate measured experiment).

## Pilot metrics (one week; extend if too few incidents)
- origin/main red hours: 0 (staging model). Staging red exposure avg <=30 min/day, <=3.5 h/week; failure-to-freeze <=2 min.
- Ordinary landings on a known-red base: 0. Beads landed on a red base <=10/week.
- Push-to-validation-green p95 <=30 min. Incident recovery median <=45 min, max 120 min.
- Client integration age p95 <=4 h (max 6). Revert rate <=10% of batches.
- Dev freshness p95 <=1 h (max 4). Net throughput: retained beads (48 h) per scheduled agent-hour, +5% or better without more owner effort.

## Abort speculative admission when
Landing after the freeze, secret/auth/privacy escape, destructive migration, unvalidated artifact deployed, incident open >2 h, confirmed red >2 h in a day or >6 h in the week, dev not recovered in 5 min, async review >6 h overdue, >20% of batches reverted (after >=10), repair work >20% of agent-hours over 48 h. Abort = return to validated candidates only; independent implementation continues.

## Order
(1) trustworthy verdicts and recovery (done: Alloy strict excuse, restart of both schedulers with it), (2) staging->main workflow, coverage audit, deploy safety, freeze mechanism, (3) integration frequency, (4) drop the duplicate local suite and routine synchronous consilium. Pipeline (double buffer) only on the client lane after this, as the control experiment.
