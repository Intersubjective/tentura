# Statements V05 — offline rehearsal, 2026-12-30

**Hold release.** This is evidence for `tentura-g1sp1.65` on the local
`v05-rehearsal` candidate (`66d722d2d` + the V05 probes), not a deployment
or sign-off. See the [operator runbook](v05-runbook.md). The December 23
amendment supersedes the old-client steps: no startup fixture replay,
packaged legacy client or upgrade-screen claim. No push, deploy, version
bump, shared metadata replacement or live cutover.

## Database and disclosure

From the repository root, `nice -n 10 scripts/run_with_test_cleanup.sh -- bash
scripts/statement_search/rehearsal.sh`. Local Docker socket, local Postgres,
Hasura v2.51.11 on loopback with telemetry and event delivery disabled.
No API, remote schemas or workers against the dev copy. Full application
paths ran separately with synthetic data. Only the aggregate results follow.

- **Restore:** `tentura_devcopy` was a template, never a migration or restore
  target. Took a custom-format dump of the new clone, verified archive database
  identity and SHA-256
  (`82c7191062a56b64f2b1cf1cd0078ec56d2b7af20163b807267a4c41a97e092e`),
  restored in a single transaction to another
  empty database. Schema 0228 and all 115 table counts matched, including
  12 Hasura catalog tables. This tests the pre-reopen restore, not restoring
  over accepted writes. Post-write forward repair remains an operator drill.
- **Migration:** template0 + pgmer2 and populated 0228 both reached 0437.
  Effective disposable minimum `7.91.1`; repository default `7.87.2` unchanged.
  X07 tables and fields absent, no statements/revisions or statement lexical
  or vector rows created. Lexical backfill processed 0 then 0 on empty, 220
  then 0 on populated. No model or copied identities sent to a shared ranker.
- **Retention:** 115 → 208 non-system tables. Five of seven retired X07
  tables existed (76 rows); the other two were absent on 0228. The only
  other reduction was the explicitly retired global `noisy_wall_enabled`
  setting in m0427. Compared every remaining `trust_config` key and value.
  No other count decreased. 328 users, 360 credentials, 191 private messages,
  613 trust edges and both blocks retained. Counts are not a byte-for-byte
  assertion about every retained row.
- **Privacy:** production SQL predicates with transaction-local empty score
  functions on both sides, across all 328 viewers. Identical sets, not just
  counts: 107,580 readable profile pairs and 1,011 readable Request/Post
  pairs; **0 newly readable**. The table metadata applied consistently.
  Compared the 27 prior role filters and selectable fields. The new
  draft-attachment filter requires the Post draft owner. On existing tables
  six columns were added to selection (five content presentation or timing
  fields and the invitation owner's `phantom_id`); no new aggregation grants.
  Exercised the five new computed fields across the copy: no unreadable lineage
  target IDs, no blocked-recipient names to non-senders, no blocked-author
  names to non-recipients and no shared-context flag across a hiding block.
  Checked owner scoping on invitations and
  Activity, profile/content predicates and user/anon GraphQL operation roots
  for direct private, retired, statement and index access. This is not a
  simulation of historical live MeritRank scores or an exhaustive audit of
  every computed field. Real ranker and multi-party checks used fixtures.

Earlier failed probes were not discarded: the snapshot already contained
text score overloads (now shadowed inside a rollback); m0427's one-key
reduction failed the generic count check (now checked exactly); registering
a Hasura `default` source then replacing it removed four catalog tables on a
disposable clone, including one event row. Registering just the named source
against fresh metadata preserved all four. No table was exempted to get green.

## Automated checks

Commands below use `nice -n 10 scripts/run_tests.sh <profile>` with the
cleanup lock; client profiles use `TENTURA_TEST_LANE=cpu`. Totals overlap.

- Red before installing the script: `server-files test/statement_search/v05_rehearsal_pg_test.dart`
  ran 4, 3 passed and 1 failed (missing floor command, exit 127). The other
  three are regression probes, not previously failing product behavior.
- `server-files` on `test/statement_search/{v05_rehearsal_pg,v01_disclosure_pg,v01_disclosure_mr_pg,statement_profile_realtime_pg,d04_authoring_pg,d05_decisions_pg,g02_activity_api_pg}_test.dart`:
  **166 passed**, 163 regular + 3 serial MR. Includes floor match/mismatch
  and malformed override, real PostgreSQL, GraphQL and MCP, author, subject,
  viewer and alternative author. A hidden winner cannot affect Field,
  profile or Forward; regain visibility, remove as subject and deny detail.
  Keyword-only, vector and combined modes use controlled scores, not native
  model quality measurements. V01 also covers author withdrawal and races.

- `client-files test/statement_search/{u00_browser_support,u03_composer,u04_management,u05_activity,u06_review,u10_map,u12_recipients,v02_adaptive}_test.dart`:
  **478 passed**. Includes reconnect invalidation. `client-affected`:
  **422 passed** (2 + 340 + 80). `client-gates`: four checks passed,
  client analyzer 1,939 / 1,939. Gate profiles report checks, not tests.

- `server-files test/statement_search/{d01_storage_pg,d06_review_delivery_pg,d09_response_delivery_pg}_test.dart`:
  **127 passed**. Includes conflicting edits over independent connections,
  reconciliation and replayed delivery. `server-gates`: two checks passed,
  server analyzer 1,575 / 1,785. No baseline changes.
- Wrapped `cd packages/server && dart tool/check_mcp_coverage.dart`: 521 rows
  (312 full, 58 partial, 151 excluded), 0 missing, unlisted or problems.
  Wrapped `scripts/check-client-l10n.sh` passed.
- `server-affected`: **7,034 executed** (profile count), exit 0 after four
  initially failing files passed the runner's retry. Two analyzer checks
  ran while temporary browser diagnostics were present; one detected a
  retired key in the shell script (now checked in the migration test);
  N04 initially couldn't locate ONNX Runtime. Removed diagnostic files,
  corrected probe placement and supplied the pinned offline runtime to
  Cargo. All 6 analyzer/architecture and 27 N04 retry tests passed. X07
  used `pg_dump` and `pg_restore` inside the local test Postgres container.
- Clean second `server-affected`: **6,933 passed**, no failures or retries.
  The affected selection changed after the temporary browser changes were
  removed. Chunk totals: 808 + 354, 720 + 2,517 + 543 + 289 PostgreSQL,
  1,223 multi-connection and 479 serial MR. Five skips outside Statements:
  release diff, two opt-in invite rendering checks, OAuth consent rendering
  (Playwright unavailable) and the triple parallel acceptance run. The
  asset-dependent file exclusions are separate and listed below.

## Browser runs

From repo root, after checking `ss -tln` for a free :2080 on each invocation:
`TENTURA_WEB_CHROME_NO_SANDBOX=1 nice -n 10 scripts/run_client_integration_web_local.sh --browser-dimension WxH integration_test/statement_search_SUFFIX_test.dart`
(no cleanup wrapper; omit `_SUFFIX` for V02). One isolated synthetic database,
private Hasura on :18080 and a fresh local API per invocation. Temporary
runner/proxy settings selected cached Chromium tooling, disabled dependency
fetches and confined the browser to loopback. No changes to journey assertions.
The first U00/U03 starts failed name resolution before running any test;
the retries below used corrected localhost proxy bypass.

**34/38 passed, 4 failed** across 11 required file/viewport runs. Counted
registered journeys per launch, not setup or repeats. Sizes: P 375×667,
M 660×900, W 1280×900. V02 also resizes within the journeys.

| Packet | Suffix | Sizes | Passed | Failed |
|---|---|---|---:|---:|
| U00 | `browser_support` | P | 0 | 2 |
| U03 | `composer` | P | 2 | 0 |
| U05 | `activity` | P | 4 | 0 |
| U06 | `review` | P | 1 | 1 |
| U10 | `map` | P, M, W | 3 | 0 |
| U12 | `recipients` | P | 0 | 1 |
| V02 | none | P, M, W | 24 | 0 |

**Open P1 release failures.** Paths below are relative to `packages/client`.
These are observed failures, not conclusions about root cause. Additional
instrumented runs reported state at the original assertions; no product
changes, relaxed assertions or retries counted as passes.

- **U00** `integration_test/statement_search_browser_support_test.dart:59`:
  both first profile reads timed out on the approved statement, before
  account switch or sign-out. Reproduced with one `ProfileStatementsSliver`,
  zero rows in `ProfileStatementsCubit`, no error, not loading. Neither
  isolation nor logout round trip proved here. No evidence of a leak.
- **U06** `integration_test/statement_search_review_test.dart:114`:
  the keyboard note and approval succeeded on the server. On switching to
  the author, Activity navigation timed out twice on `/home/profile` with
  the new-member display-name prompt. Author read not reached. V02 names
  the author before login and passed its analogous path. The Russian 200%
  touch/report/Back test passed on both runs.
- **U12** `integration_test/statement_search_recipients_test.dart:28`,
  `lib/features/forward/ui/widget/forward_send_form.dart:420`: two people
  selected, review sheet open, second note button present but unreachable
  after 30 Tabs on both phone runs. A diagnostic repeat recorded the same
  primary focus at the view root throughout. Keyboard save/cancel, removal
  and send not reached. V02 uses touch for note buttons. An extra **W** run
  stopped earlier waiting for `forward.submit` (wide review uses a side
  pane); this phone journey is not a desktop verdict.

## Timing and unavailable gates

Populated lexical backfill: 220 rows in 268 ms; second pass 0 in 2 ms.
Clean lexical backfill: 0 in 4 ms and 0 in 1 ms. These are local migration
figures, not end-to-end search latency.

The ordinary affected run had no `TENTURA_ENCODER_DIR` and excluded seven
asset suites (I00, I01, I03, N02, N03, V03, V06). No downloads. For the
separate [native probes](v05-runbook.md#native-smoke-and-timing-synthetic-data-only)
used a read-only local copy of the CPU reference installation's hub assets,
version metadata from the checked-in manifest, ONNX Runtime 1.32.0 and
`gemma-mini20-int8a4-v1` / `nl-en-ru-v1`. `model_manifest.sh --verify-bundle`
passed (manifest SHA-256
`71f6dbb5589a319052035d28ba03227b82c2990d12f7bbdddf5e6ef67ecc97dc`).
The manifest still says `distributionApproved: false`.

- `reference_scorecard.sh`: **1 native test passed**; synthetic NL, EN, RU
  rankings matched, max absolute difference 4.77e-7 (limit 1e-6), negative
  control rejected. Cold 515.935 ms, warm p95 53.715 ms. RSS 274,939,904 /
  284,512,256 bytes. Projection: 2,000 passages × 55.321 ms = 110.6 s;
  14 queries fit the 800 ms budget. Not an evaluation of relevance.
- `isolate.sh`: **2 disabled + 5 enabled passed** on the compiled server,
  including keyword search without a library and fallback when inference
  is held, missing or ABI-incompatible.
- `timing-sweep` without the mount: **110 passed** (77 server in 4:07,
  29 client VM in 1:45 and 4 client Chrome in 0:25); 5 server skips: two
  documented pgmer2 timeout cases (`tentura-ev3z.13`) and three V06 checks
  requiring the model. Unmounted `release_latency.sh` exited 3 (unavailable).
- With the mount, `release_latency.sh`: **1 passed** (12 s). On the
  compiled server with a synthetic Request indexed, all **100** Field
  searches returned ready. **p50 130.877 ms, p95 147.05 ms, max 204.965 ms**.
  This is a measurement on a shared host, not an idle-host release limit.
- Mounted `timing-sweep packages/server/test/statement_search/v06_reference_scorecard_test.dart`:
  **3 passed** in 31 s, covering the three asset skips above. The two
  unrelated pgmer2 timeout cases remain unverified.

The multi-user server and browser checks are not a sustained simultaneous
three-browser session. Independent review, a live multi-session reconnect
and edit drill, consented relevance pilot, full release CI, pre-push and
production smoke/reopen remain outside this offline result. No release
approval can be inferred from the migration or focused suites.

## Table ledger

<details>
<summary>Exact counts, including empty tables (unqualified names are public)</summary>

`–` means the table did not exist. Restored counts are from the verified
identical pre-upgrade ledger. No row contents, actor IDs or query text.

| Table | Before | Restored | After |
|---|---:|---:|---:|
| `account_credential` | 360 | 360 | 360 |
| `account_limit_override` | – | – | 0 |
| `account_session` | 214 | 214 | 214 |
| `account_verified_contact` | 87 | 87 | 87 |
| `agent_attention_checkpoint` | – | – | 0 |
| `agent_attention_window` | – | – | 0 |
| `agent_auth_code` | – | – | 0 |
| `agent_budget_usage` | – | – | 0 |
| `agent_call_window` | – | – | 0 |
| `agent_client` | – | – | 1 |
| `agent_forward_window` | – | – | 0 |
| `agent_grant` | – | – | 0 |
| `agent_onboarding_item` | – | – | 0 |
| `agent_onboarding_run` | – | – | 0 |
| `agent_operation` | – | – | 0 |
| `agent_operation_effect` | – | – | 0 |
| `agent_token` | – | – | 0 |
| `agent_token_family` | – | – | 0 |
| `attention_channel_delivery` | 347 | 347 | 347 |
| `attention_channel_throttle` | 62 | 62 | 62 |
| `attention_clear_operation` | 120 | 120 | 120 |
| `attention_clear_operation_member` | 116 | 116 | 116 |
| `attention_cutover` | 1 | 1 | 1 |
| `attention_occurrence` | 261 | 261 | 261 |
| `attention_occurrence_recipient` | 433 | 433 | 433 |
| `attention_request_state` | 274 | 274 | 274 |
| `attributed_statement` | – | – | 0 |
| `author_invite_edge` | – | – | 0 |
| `beacon` | 236 | 236 | 236 |
| `beacon_activity_event` | 352 | 352 | 352 |
| `beacon_ancestor` | 5 | 5 | 5 |
| `beacon_archived` | 2 | 2 | 2 |
| `beacon_author_invite` | – | – | 0 |
| `beacon_auto_archive_exemption` | – | – | 0 |
| `beacon_child_commands` | 5 | 5 | 5 |
| `beacon_closure` | 1 | 1 | 1 |
| `beacon_closure_author_split` | 0 | 0 | 0 |
| `beacon_closure_commit` | 0 | 0 | 0 |
| `beacon_closure_mark` | 0 | 0 | 0 |
| `beacon_closure_member` | 1 | 1 | 1 |
| `beacon_closure_outcome` | 0 | 0 | 0 |
| `beacon_closure_result` | 0 | 0 | 0 |
| `beacon_closure_story` | 0 | 0 | 0 |
| `beacon_closure_support` | 0 | 0 | 0 |
| `beacon_commitment_event` | 82 | 82 | 82 |
| `beacon_fact_card` | 16 | 16 | 16 |
| `beacon_fact_card_revision` | 22 | 22 | 22 |
| `beacon_field_seen` | – | – | 0 |
| `beacon_forward_edge` | 227 | 227 | 227 |
| `beacon_help_offer` | 47 | 47 | 47 |
| `beacon_help_offer_admission_event` | 19 | 19 | 19 |
| `beacon_help_offer_coordination` | 33 | 33 | 33 |
| `beacon_hierarchy_deliveries` | 8 | 8 | 8 |
| `beacon_hierarchy_events` | 7 | 7 | 7 |
| `beacon_image` | 67 | 67 | 67 |
| `beacon_image_stage` | 0 | 0 | 0 |
| `beacon_items_seen` | 50 | 50 | 50 |
| `beacon_lobby_ban` | – | – | 0 |
| `beacon_participant` | 253 | 253 | 253 |
| `beacon_people_seen` | 6 | 6 | 6 |
| `beacon_pinned` | 98 | 98 | 98 |
| `beacon_plan` | – | – | 0 |
| `beacon_plan_member` | – | – | 0 |
| `beacon_plan_revision` | – | – | 0 |
| `beacon_plan_sweep_mark` | – | – | 0 |
| `beacon_promotions` | 2 | 2 | 2 |
| `beacon_room_baton` | 0 | 0 | 0 |
| `beacon_room_baton_candidate` | 0 | 0 | 0 |
| `beacon_room_message` | 224 | 224 | 224 |
| `beacon_room_message_attachment` | 23 | 23 | 23 |
| `beacon_room_message_reaction` | 11 | 11 | 11 |
| `beacon_room_seen` | 62 | 62 | 62 |
| `beacon_room_state` | 8 | 8 | 8 |
| `beacon_steward` | 0 | 0 | 0 |
| `beacon_update_seen` | – | – | 0 |
| `capability_evidence_edge` | 6 | 6 | – |
| `capability_evidence_generation` | 6 | 6 | – |
| `capability_routing_mute` | 1 | 1 | – |
| `complaint` | 2 | 2 | 2 |
| `constellation_anchor` | 75 | 75 | 75 |
| `constellation_anchor_cursor` | 10 | 10 | 10 |
| `constellation_anchor_op_log` | 0 | 0 | 0 |
| `constellation_anchor_target_watermark` | 0 | 0 | 0 |
| `constellation_layout_snapshot` | – | – | 0 |
| `constellation_tag_magnet` | – | – | 0 |
| `contact_cant_help_answer` | – | – | 0 |
| `contact_check_cache` | – | – | 0 |
| `contact_check_usage` | – | – | 0 |
| `coordination_item` | 22 | 22 | 22 |
| `dev_login_link` | – | – | 0 |
| `dev_puppet` | – | – | 0 |
| `dev_puppet_creation_day` | – | – | 0 |
| `ego_witness_window` | 0 | 0 | – |
| `email_auth_transaction` | 95 | 95 | 95 |
| `fcm_token` | 98 | 98 | 98 |
| `feedback_prompt` | – | – | 0 |
| `feedback_prompt_action` | – | – | 0 |
| `field_content_lexical` | – | – | 220 |
| `field_hidden` | – | – | 0 |
| `forward_decision_attribution` | 0 | 0 | 0 |
| `forward_removal` | – | – | 0 |
| `forward_removal_contact` | – | – | 0 |
| `hdb_catalog.event_invocation_logs` | 1 | 1 | 1 |
| `hdb_catalog.event_log` | 1 | 1 | 1 |
| `hdb_catalog.hdb_action_log` | 0 | 0 | 0 |
| `hdb_catalog.hdb_cron_event_invocation_logs` | 0 | 0 | 0 |
| `hdb_catalog.hdb_cron_events` | 0 | 0 | 0 |
| `hdb_catalog.hdb_event_log_cleanups` | 0 | 0 | 0 |
| `hdb_catalog.hdb_metadata` | 1 | 1 | 1 |
| `hdb_catalog.hdb_scheduled_event_invocation_logs` | 0 | 0 | 0 |
| `hdb_catalog.hdb_scheduled_events` | 0 | 0 | 0 |
| `hdb_catalog.hdb_schema_notifications` | 1 | 1 | 1 |
| `hdb_catalog.hdb_source_catalog_version` | 1 | 1 | 1 |
| `hdb_catalog.hdb_version` | 1 | 1 | 1 |
| `image` | 193 | 193 | 193 |
| `image_object_gc` | 0 | 0 | 0 |
| `inbox_item` | 274 | 274 | 274 |
| `invitation` | 188 | 188 | 188 |
| `invite_genealogy` | 116 | 116 | 116 |
| `invite_seed_prompt_state` | 20 | 20 | 20 |
| `joiner_review_acknowledgement` | – | – | 0 |
| `mr_publish_epoch` | 1 | 1 | 1 |
| `notification_beacon_mute` | 1 | 1 | 1 |
| `notification_outbox` | 735 | 735 | 735 |
| `notification_preference` | 4 | 4 | 4 |
| `oauth_authorize_tx` | – | – | 0 |
| `oauth_rate_limit` | – | – | 0 |
| `oauth_resource` | – | – | 1 |
| `offer_accepted_dismissal` | – | – | 0 |
| `p2p_message` | 191 | 191 | 191 |
| `person_auto_tag_pref` | – | – | 0 |
| `person_capability_event` | 63 | 63 | – |
| `person_field_first_seen` | – | – | 0 |
| `person_field_first_seen_init` | – | – | 0 |
| `person_mutual_visibility_cache` | 152 | 152 | 152 |
| `person_note` | – | – | 0 |
| `person_private_avatar` | – | – | 0 |
| `person_tag` | – | – | 0 |
| `person_tag_apply_undo` | – | – | 0 |
| `person_tag_member` | – | – | 0 |
| `person_tag_op_log` | – | – | 0 |
| `person_tag_revision` | – | – | 0 |
| `person_tag_suggestion_state` | – | – | 0 |
| `person_visible_set_cache` | – | – | 0 |
| `phantom` | – | – | 0 |
| `phantom_client_key` | – | – | 0 |
| `phantom_contact_point` | – | – | 0 |
| `phantom_import_chunk` | – | – | 0 |
| `phantom_link_hint_dismissal` | – | – | 0 |
| `phantom_link_proposal` | – | – | 0 |
| `phantom_merge` | – | – | 0 |
| `phantom_merge_job` | – | – | 0 |
| `phantom_merge_label_job` | – | – | 0 |
| `phantom_pending_forward` | – | – | 0 |
| `phantom_removal_request` | – | – | 0 |
| `phantom_removal_request_quota` | – | – | 0 |
| `phantom_shared_copy` | – | – | 0 |
| `phantom_tag_member` | – | – | 0 |
| `phantom_tie` | – | – | 0 |
| `phantom_viewer_hide` | – | – | 0 |
| `polling` | 11 | 11 | 11 |
| `polling_act` | 30 | 30 | 30 |
| `polling_variant` | 32 | 32 | 32 |
| `post_draft_attachment` | – | – | 0 |
| `post_first_response` | 10 | 10 | 10 |
| `private_object_gc` | – | – | 0 |
| `quiet_forward_manual` | – | – | 0 |
| `quiet_forward_offer` | – | – | 0 |
| `quiet_forward_refusal` | – | – | 0 |
| `quiet_forward_reset` | – | – | 0 |
| `quiet_forward_timed` | – | – | 0 |
| `room_file_upload` | – | – | 0 |
| `schema_version` | 227 | 227 | 435 |
| `search_index_generation` | – | – | 0 |
| `search_index_job` | – | – | 0 |
| `search_index_vector` | – | – | 0 |
| `semantic_encoder_crash` | – | – | 0 |
| `semantic_encoder_run` | – | – | 0 |
| `semantic_safe_mode` | – | – | 0 |
| `statement_change` | – | – | 0 |
| `statement_decision` | – | – | 0 |
| `statement_lexical` | – | – | 0 |
| `statement_report_copy` | – | – | 0 |
| `statement_reservation` | – | – | 0 |
| `statement_response` | – | – | 0 |
| `statement_review_digest_receipt` | – | – | 0 |
| `statement_revision` | – | – | 0 |
| `tasks` | 98 | 98 | 98 |
| `tasks_schema_version` | 1 | 1 | 1 |
| `trust_config` | 3 | 3 | 2 |
| `trust_cutover_state` | 1 | 1 | 1 |
| `trust_evidence` | 28 | 28 | 28 |
| `trust_kind_config` | 9 | 9 | 9 |
| `trust_policy` | 1 | 1 | 1 |
| `trust_publish_queue` | 0 | 0 | 0 |
| `trust_publisher_lease` | 1 | 1 | 1 |
| `upload_daily_usage` | 43 | 43 | 43 |
| `user` | 328 | 328 | 328 |
| `user_availability` | 2 | 2 | 2 |
| `user_block` | 2 | 2 | 2 |
| `user_block_intent` | 1 | 1 | 1 |
| `user_contact` | 53 | 53 | 53 |
| `user_context` | 93 | 93 | 93 |
| `user_presence` | 0 | 0 | 0 |
| `user_privacy_setting` | – | – | 0 |
| `user_saved_fact` | – | – | 0 |
| `user_trust_edge` | 613 | 613 | 613 |
| `user_trust_preference` | 1 | 1 | 1 |
| `user_updates` | 1 | 1 | 1 |
| `user_vsids` | 328 | 328 | 328 |
| `visibility_trust_generation` | – | – | 1 |
| `vote_beacon` | 536 | 536 | 536 |
| `vote_user` | 622 | 622 | 622 |

</details>
