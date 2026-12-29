# MCP coverage inventory (A01)

Audit baseline commit b5378bddaf8e6e3985b3ee8540e79ded1d3b6031. Plan: [mcp-community-parity.md](mcp-community-parity.md).
Machine-readable rows: [mcp-coverage.json](mcp-coverage.json).

A01 took this inventory. A02 made the same audit a continuing CI requirement (see [Parity in CI](#parity-in-ci)).

## Reproduce

From the repository root (needs the local test Postgres for the live tools/list probe):

`scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

The audit parses every client `.graphql` operation, every root_router route and the developer registry, then runs the production `/mcp` tools/list (no developer puppet registry) through the real OAuth and HTTP fixtures under the full grant and under each single scope, for both protocol revisions. It fails and names the item when an operation, route or advertised tool has no row, when a row lacks a required field, or when a recorded tool set differs from tools/list. It also fails when a routed screen or a device call site has no row, when a row has no evidence or reviewed reason, when an exclusion has no `exclusionReason` or hides an advertised tool, when a machine-only tool has no provenance and access-rules entry here, or when the legacy tools/list differs from the frozen schema snapshot. It prints `status <name>: N` and `unlisted <kind>: N` summary lines (kinds: operations, routes, tools, screens, device calls). Pass `--static-only` to skip the Postgres probe; `--manifest`, `--client-lib`, `--router`, `--schema-snapshot` and `--coverage-doc` point the audit at copies.

## Parity in CI

The `mcp-parity` job in `.github/workflows/pipeline.yml` runs on every push and pull request, whatever paths changed. It starts Postgres, runs the migrations, then runs `dart tool/check_mcp_coverage.dart` from `packages/server` with the live tools/list probe. A non-zero exit fails the job, and `PR checks` waits for it.

Additions need evidence: a row's `testPath` must name a file that exists in the checkout, or the row must carry a non-empty `reviewedReason` saying why its test lands later. Otherwise the audit fails with `row <id>: no evidence or reviewed reason`.

### Agent parity regression tests

HTTP/PostgreSQL MCP milestone evidence lives under `packages/server/test/agent/parity/`, one `<milestone>_pg_test.dart` entrypoint per delivered milestone of [mcp-community-parity.md](mcp-community-parity.md): `l01_pg_test.dart`, `l02_pg_test.dart`, `b01_pg_test.dart`, `b02_pg_test.dart`, `b03_pg_test.dart`, `b04_pg_test.dart`, `b05_pg_test.dart`, `b06_pg_test.dart`, `b07_pg_test.dart`, `b08_pg_test.dart`, `b09_pg_test.dart`, `b10_pg_test.dart`, `b11_pg_test.dart`, `b13_pg_test.dart`, `b14_pg_test.dart`, `m01_pg_test.dart` (structured conversations), `m02_pg_test.dart` (authorized media), `m03_pg_test.dart` (conversation actions), `n01_pg_test.dart` (personal knowledge), `n02_pg_test.dart` (invitations and personal links), `n03_pg_test.dart` (Field and tags), `n04_pg_test.dart` (network reads), `n05_pg_test.dart` (personal cooperation controls), `p01_pg_test.dart` (Post lifecycle), `r01_pg_test.dart` (participants and admission), `r02_pg_test.dart` (delegated coordination), `r03_pg_test.dart` (scoped forwarding), `r04_pg_test.dart` (manual forwarding), `r05_pg_test.dart` (Request media and lifecycle), `r06_pg_test.dart` (Request review), `c01_pg_test.dart` (Polls), `c02_pg_test.dart` (Batons and Together), `f01_pg_test.dart` (scoped Fact reads), `f02_pg_test.dart` (Fact writes and quotes), `f03_pg_test.dart` (copying and saving Facts), `h01_pg_test.dart` (child Requests), `h02_pg_test.dart` (Request reuse and Requests grown from Posts), `t01_pg_test.dart` (Activity and obligations), `t02_pg_test.dart` (reconciling Activity) and `z01_pg_test.dart` (residual inventory, guides and client compatibility). Each carries the `pg` tag, so the CI pg shards run it. `mcp_parity_ci_test.dart` fails when a file there is not such an entrypoint, has no `pg` tag or is missing from this list, or when this report cites a parity file that does not exist; add the new entrypoint to this list in the same change. Not every milestone has an entrypoint: milestone **B12** has none, and `owner: "B12"` on inventory rows names a delivery owner, not a parity filename. When choosing `scripts/run_tests.sh server-files`, use each row's concrete `testPath`, the bead's `alloy_test_cmd`, or `scripts/affected_tests.py`; never infer the next `bNN_pg_test.dart` from a plan milestone.

No blind exclusions: an `excluded` row carries an allowed `exclusion` category and a specific `exclusionReason` that says why this action stays out of MCP. An excluded row must not list a tool that tools/list advertises under any grant; the audit names that tool.

Legacy schemas are frozen in [mcp-legacy-schemas.json](mcp-legacy-schemas.json): the tools/list `inputSchema` and `outputSchema` of every production tool at protocol revision 2025-11-25, with one or more recorded legacy-shaped `legacyCalls` per tool. A live schema that differs fails the audit, naming the tool and the revision. After a reviewed schema change, refresh the snapshot with `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart --write-schema-snapshot'`. It rewrites the schemas from the live tools/list and keeps each tool's `legacyCalls`. A new tool starts with no recorded call and fails the audit until you add one by hand. `mcp_parity_ci_pg_test.dart` replays every recorded call through production `/mcp` at 2025-11-25 with a real OAuth token. The calls name the seeded Request `B0a1b2c3d4e5f`, person `U0a1b2c3d4e5f`, phantom `PH0a1b2c3d4e5f` and attachment `A0a1b2c3d4e5f`, a file on the caller's own message whose bytes the replay keeps in an in-memory object store.

To check whether a refresh would change the working-copy snapshot, run from the repo root:

```bash
scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart --check-schema-snapshot'
```

This runs the live audit and compares the refresh output with the file on disk
without writing it. Uncommitted snapshot edits are fine if they match the refresh;
no Git diff is needed.

Removed tools are caught: a tool in the frozen snapshot that tools/list no longer advertises fails the audit, even when its manifest row was removed too. To remove a tool on purpose, record a reviewed removal in the manifest's `removals` list as `{"tool": "<name>", "reviewedReason": "<why>"}`, then refresh the snapshot. The refresh drops only tools with a reviewed removal.

Machine-only tools (MCP-only rows that are not excluded) count only when their row records `authorization` and a `visibleUnder` that matches tools/list, and when this report gives their provenance and access rules:

- `tentura_contacts_check` (row `mcp.tentura_contacts_check`). Provenance: Tentura's own account records. The optional `contacts` form echoes the caller's opaque `client_key` for each email; `emails` still returns unkeyed results. For each submitted email it answers `on_tentura` when the email belongs to an account the caller may discover by email, `not_found` when it does not, or `unknown` for a malformed email or once the caller's daily check limit is spent. It fetches nothing from outside Tentura and returns no account id or name. Access rules: needs the `tentura.read` scope (visible under `full` and `tentura.read`), at most 100 emails per call, the per-user daily contact-check limit, and only accounts that allow email discovery and have not blocked the caller can match.
- `tentura_onboarding_resume` (row `mcp.tentura_onboarding_resume`). Provenance: the owner's own people, personal links, tags, notes, Field anchors and Post drafts, reconciled against what the same owner-scoped run recorded (only digests of the run and item keys, link codes, note and Post text). External draft keys and outcomes the assistant reports are read for that call only and never stored or returned. Access rules: needs `people.write`, `field.write` and `requests.write` together (visible under `full`), follows the grant's confirmation mode, charges each new personal link to the grant's daily outward budget, and keeps the active private-person cap and the daily contact-check limit. Another owner's, a deleted or an unknown person reads the same as an unknown ID.

- `tentura_network_statistics` (row `mcp.tentura_network_statistics`). Provenance: the account rows of `tentura_people_list`, current explicit marks and direct invitation registrations. Access rules: `tentura.read`; only the viewer’s own totals at `asOf`, excluding blocked accounts.

- `tentura_network_changes` (row `mcp.tentura_network_changes`). Provenance: recorded `invite_genealogy.created_at` values, newest first. Access rules: `tentura.read`; only visible registrations through the viewer’s own invitations from `since` inclusive to `until` exclusive (default now); trust changes, past totals and removals are not recorded.

Negative fixture: `packages/server/tool/mcp_coverage/negative_manifest.json` (`negative_manifest.json`) is a manifest copy that omits the advertised tool `tentura_contacts_check`, adds `gql.NegativeFixtureUnevidenced` without evidence, and blanks the `exclusionReason` of `gql.AgentGrantRevoke`. CI runs `! dart tool/check_mcp_coverage.dart --manifest=tool/mcp_coverage/negative_manifest.json`, so the job fails if the audit ever accepts it.

## Status totals

| Status | Rows |
|---|---|
| full | 330 |
| partial | 60 |
| missing | 0 |
| excluded | 145 |

Total rows: 535.

By surface:

- GraphQL: full 297, partial 40, missing 0, excluded 32
- REST/media: full 10, partial 0, missing 0, excluded 52
- non-GQL: full 18, partial 20, missing 0, excluded 51
- MCP-only: full 5, partial 0, missing 0, excluded 10

## Row contract

Each row records `action`, `surface` (GraphQL, non-GQL, REST/media, MCP-only), `uiEntry`, `transport`, `liveHandler` (`path#Symbol` declarations; Hasura-backed fields name the Drift table or the migration that defines the relation), `authorization`, `inputSchema`, `outputSchema`, `tools`, `visibleUnder` (grants whose tools/list advertises the row's tools), `status`, `testPath`, and `owner` (missing/partial) or `exclusion` with its `exclusionReason` (excluded). A row may add `reviewedReason` when its test lands later. GraphQL rows carry `operation`, REST/media rows `route` (`METHOD /path`), screen rows `screen`, device rows `deviceCall`. Rows whose tools depend on a switch carry `flags` with the value in the checked environment.

Grants checked: `full` (every scope the authorization server issues) and each single scope: `tentura.read`, `profile.write`, `discussions.read`, `discussions.write`, `people.write`, `field.write`, `requests.write`, `admission.write`, `trust.write`.

Non-GQL rows list each routed screen once and each device call site (clipboard, share, link launch, file and image pickers, local and secure storage) one by one, never grouped.

## Action descriptors and reason codes

`actions` maps every production tool to one bounded descriptor: `kind` (`read`, `private`, `destructive` or `outward`, from the tools/list annotations), `scopes` (its tools/list security scopes), `restrictions` (from the closed `restrictions` set: grant scope, confirmation, outward budget, outward-text privacy check, admission policy, operation replay) and `reasonCodes` (the refusal codes it may return, from the closed `reasonCodes` set). The audit rejects a production tool without a descriptor and any entry outside the closed sets, and the live probe checks each kind and scope list against tools/list. Each reason code has one explanation line in the en and ru `assistant-rules.md` guides. Legacy numeric domain error codes (people import, person edit validation and photos) and the people-tag codes stay outside the set for compatibility.

## Switches, generated names and aliases

- `AGENT_API_ENABLED` registers `/mcp`, the OAuth routes and all production tools. Checked value: `true`.
- `DEV_MCP_ENABLED` together with `ENVIRONMENT` = `dev` and a `DEV_MCP_TOKEN` of at least 32 characters registers `POST /_qa/mcp` and the developer tools. Checked values: `DEV_MCP_ENABLED` `false`, `ENVIRONMENT` `dev`. Developer tools are excluded as internal/dev and never count as parity.
- QA routes (`/_qa/*`) depend on the QA switches and are excluded as internal/dev.
- Generated names: `tentura_field_pin` and `tentura_field_unpin` are built from `FieldAction` (`tentura_field_${action.name}`); principal-bound tools are listed under their advertised names.
- Legacy aliases: none. Protocol revisions 2025-11-25 and 2026-07-28 advertise the same tool names under every grant, so the `aliases` map is empty. The audit fails if a legacy-only name appears without an alias.

## Exclusions

- account deletion: 1 rows
- complaints: 2 rows
- credentials: 28 rows
- device-only: 45 rows
- dormant feature: 10 rows
- grant management: 13 rows
- internal/dev: 34 rows
- sessions: 12 rows

## N01 Manage personal knowledge

Evidence: `scripts/run_tests.sh server-files test/agent/parity/n01_pg_test.dart` exercises OAuth MCP, the viewer's GraphQL and Hasura reads, owner-authenticated avatar downloads and operation replay. `tentura_person_get` reports private photo availability; the app downloads the bytes via its authenticated GET, never a public link. For batched profile data request `include_profile`; for tag explanations request `include_explanation`.

- `gql.CapabilityPrivateLabelSet` full: Capability Private Label Set (mutation, capability) — `tentura_person_private_labels_set`
- `gql.CapabilitySetViewerVisible` full: Capability Set Viewer Visible (mutation, capability) — `tentura_capability_set_viewer_visible`
- `gql.CapabilityTagEvidence` full: Capability Tag Evidence (query, capability) — `tentura_person_tag_evidence`
- `gql.ContactDelete` full: Contact Delete (mutation, contacts) — `tentura_contact_delete`
- `gql.ContactSet` full: Contact Set (mutation, contacts) — `tentura_person_update`
- `gql.ContextAdd` full: Context Add (mutation, context) — `tentura_context_add`
- `gql.ContextDelete` full: Context Delete (mutation, context) — `tentura_context_delete`
- `gql.ContextFetch` full: Context Fetch (query, context) — `tentura_contexts_list`
- `gql.FriendsFetch` full: Friends Fetch (query, friends) — `tentura_people_list`
- `gql.MyContacts` full: My Contacts (query, contacts) — `tentura_contacts_list`
- `gql.MyPrivateLabelsForUser` full: My Private Labels For User (query, capability) — `tentura_person_private_labels`
- `gql.PeopleListMetaFetch` full: People List Meta Fetch (query, friends) — `tentura_people_list`
- `gql.PersonCapabilityCues` full: Person Capability Cues (query, capability) — `tentura_person_get`
- `gql.PersonNote` full: Person Note (query, phantoms) — `tentura_person_get`
- `gql.PersonNoteDelete` full: Person Note Delete (mutation, phantoms) — `tentura_person_note_delete`
- `gql.PersonNoteSearch` full: Person Note Search (query, phantoms) — `tentura_person_note_search`
- `gql.PersonNoteUpsert` full: Person Note Upsert (mutation, phantoms) — `tentura_person_update`
- `gql.PersonPrivateAvatarDelete` full: Person Private Avatar Delete (mutation, phantoms) — `tentura_person_photo_delete`
- `gql.PersonPrivateAvatarUpload` full: Person Private Avatar Upload (mutation, phantoms) — `tentura_person_update`
- `gql.PhantomCapabilityLabels` full: Phantom Capability Labels (query, capability) — `tentura_person_private_labels`
- `gql.PhantomCapabilityLabelsSet` full: Phantom Capability Labels Set (mutation, capability) — `tentura_person_update`
- `gql.SeedRoutingAttestation` full: Seed Routing Attestation (mutation, capability) — `tentura_seed_routing_attestation`
- `gql.SubjectiveTags` full: Subjective Tags (query, capability) — `tentura_person_get`
- `gql.TagExplanation` full: Tag Explanation (query, capability) — `tentura_person_tag_evidence`
- `gql.UsersFetchByIds` full: Users Fetch By Ids (query, profile) — `tentura_people_context`
- `route.get.api-v2-private-avatars` full: Download a private avatar of a person in my Field — `tentura_person_get`
- `screen.FriendsScreen` full: Open Friends Screen (navigation) — `tentura_people_list`

## N02 Manage invitations and phantom lifecycle

Evidence: `scripts/run_tests.sh server-files test/agent/parity/n02_pg_test.dart` compares OAuth MCP with the same account’s GraphQL and invite preview, including expiry, replay, ownership, minimized shared entries and unchanged trust edges. Reads require `tentura.read`; writes require `people.write`. Preparing a link never sends it. Acknowledging proposals dismisses the selected review items without confirming a match.

- `gql.InvitationAccept` full: Invitation Accept (mutation, invitation) — `tentura_invitation_accept`
- `gql.InvitationById` full: Invitation By Id (query, invitation) — `tentura_invitation_get`
- `gql.InvitationCreate` full: Invitation Create (mutation, invitation) — `tentura_invitation_create`
- `gql.InvitationDeleteById` full: Invitation Delete By Id (mutation, invitation) — `tentura_invitation_delete`
- `gql.InvitationTtl` full: Invitation Ttl (query, invitation) — `tentura_invitations_list`
- `gql.InvitationUpdate` full: Invitation Update (mutation, invitation) — `tentura_invitation_update`
- `gql.InvitationsFetchByUserId` full: Invitations Fetch By User Id (query, invitation) — `tentura_invitations_list`
- `gql.InvitePromptStates` full: Invite Prompt States (query, capability) — `tentura_invite_prompt_states`
- `gql.InviteSeedPromptAnswer` full: Invite Seed Prompt Answer (mutation, capability) — `tentura_invite_seed_prompt_answer`
- `gql.InviteSeedPromptSkip` full: Invite Seed Prompt Skip (mutation, capability) — `tentura_invite_seed_prompt_skip`
- `gql.InviteSeedPromptState` full: Invite Seed Prompt State (query, capability) — `tentura_invite_prompt_states`
- `gql.JoinerReview` full: Joiner Review (query, phantoms) — `tentura_joiner_review`
- `gql.JoinerReviewAcknowledge` full: Joiner Review Acknowledge (mutation, phantoms) — `tentura_joiner_review_acknowledge`
- `gql.PhantomAddToMyMap` full: Phantom Add To My Map (mutation, phantoms) — `tentura_phantom_add_to_my_map`
- `gql.PhantomDelete` full: Phantom Delete (mutation, phantoms) — `tentura_person_remove`
- `gql.PhantomHiddenEntries` full: Phantom Hidden Entries (query, phantoms) — `tentura_phantom_hidden_entries`
- `gql.PhantomHide` full: Phantom Hide (mutation, phantoms) — `tentura_phantom_hide`
- `gql.PhantomHintDismiss` full: Phantom Hint Dismiss (mutation, phantoms) — `tentura_phantom_hint_dismiss`
- `gql.PhantomInviteFromShared` full: Phantom Invite From Shared (mutation, phantoms) — `tentura_phantom_invite_from_shared`
- `gql.PhantomInviteRotate` full: Phantom Invite Rotate (mutation, phantoms) — `tentura_phantom_invite_rotate`
- `gql.PhantomLink` full: Phantom Link (mutation, phantoms) — `tentura_phantom_link`
- `gql.PhantomLinkProposalAnswer` full: Phantom Link Proposal Answer (mutation, phantoms) — `tentura_phantom_link_proposal_answer`
- `gql.PhantomLinkProposalRemoveMe` full: Phantom Link Proposal Remove Me (mutation, phantoms) — `tentura_phantom_link_proposal_remove_me`
- `gql.PhantomRequestRemoval` full: Phantom Request Removal (mutation, phantoms) — `tentura_phantom_request_removal`
- `gql.PhantomTieCreate` full: Phantom Tie Create (mutation, phantoms) — `tentura_ties_set`
- `gql.PhantomTieDelete` full: Phantom Tie Delete (mutation, phantoms) — `tentura_ties_set`
- `gql.PhantomUnhide` full: Phantom Unhide (mutation, phantoms) — `tentura_phantom_unhide`
- `gql.PhantomUnmerge` full: Phantom Unmerge (mutation, phantoms) — `tentura_phantom_unmerge`
- `gql.PhantomUpdate` full: Phantom Update (mutation, phantoms) — `tentura_person_update`

## P01 Complete Post lifecycle

- `gql.BeaconKindFetch` full: Beacon Kind Fetch (query, post_view) — `tentura_post_state`
- `gql.BeaconMuteClear` full: Beacon Mute Clear (mutation, post_view) — `tentura_post_unmute`
- `gql.BeaconMuteSet` full: Beacon Mute Set (mutation, post_view) — `tentura_post_mute`
- `gql.PostClose` full: Post Close (mutation, post_view) — `tentura_post_close`
- `gql.PostFirstResponsesFetch` full: Post First Responses Fetch (query, forward) — `tentura_post_first_responses`
- `gql.PostLeave` full: Post Leave (mutation, post_view) — `tentura_post_leave`
- `gql.PostReturn` full: Post Return (mutation, post_view) — `tentura_post_return`
- `gql.PostShorten` full: Post Shorten (mutation, post_view) — `tentura_post_shorten`
- `screen.PostViewHostScreen` full: Open Post View Host Screen (navigation) — `tentura_post_state`

Evidence: `packages/server/test/agent/parity/p01_pg_test.dart` compares HTTP MCP with the app's Post and Chat reads, mutations and persisted effects. Run `scripts/run_tests.sh server-files test/agent/parity/p01_pg_test.dart` with Docker for the isolated Hasura comparison. The first-responder list is author-only and paged by user ID. A former addressee can see only their own participation. Post membership and lifetime writes use `PostCase` with the grant's confirmation and outward limits; mute changes are private through `NotificationPreferenceCase`.

## L01 Read Plans and obligations

- `gql.BeaconPlanGet` full: Beacon Plan Get (query, beacon_plan) — `tentura_request_plan` (tentura.read)
- `gql.BeaconPlanRevision` full: Beacon Plan Revision (query, beacon_plan) — `tentura_request_plan_revision` (tentura.read)
- `gql.BeaconPlanRevisions` full: Beacon Plan Revisions (query, beacon_plan) — `tentura_request_plan_revisions` (tentura.read)

Evidence: `packages/server/test/agent/parity/l01_pg_test.dart`. Run `scripts/run_tests.sh server-files test/agent/parity/l01_pg_test.dart` to compare authorized HTTP MCP reads with GraphQL snapshots and attention history, including removal and paging. The Plan tools require membership and recheck blocks. Links reuse visible child Requests; active Batons also require `discussions.read`. Request state shows only the viewer's live Plan obligations. Reads do not confirm changes or mark receipts seen.

## L02 Edit and execute Plans

Evidence: `packages/server/test/agent/parity/l02_pg_test.dart` (`scripts/run_tests.sh server-files test/agent/parity/l02_pg_test.dart`). OAuth MCP writes and app GraphQL reads share the same Plan revisions. The reverse path covers competing app edits and conflict recovery. PostgreSQL checks include admission loss, cross-Request step IDs, confirmation, replay, outward units, receipts, pushes and refresh events.

- `gql.BeaconPlanAck` full: Beacon Plan Ack (mutation, beacon_plan) — `tentura_request_plan_ack` (`requests.write`)
- `gql.BeaconPlanRestore` full: Beacon Plan Restore (mutation, beacon_plan) — `tentura_request_plan_restore` (`requests.write`)
- `gql.BeaconPlanSave` full: Beacon Plan Save (mutation, beacon_plan) — `tentura_request_plan_save` (`requests.write`)
- `gql.BeaconPlanStepCantMake` full: Beacon Plan Step Cant Make (mutation, beacon_plan) — `tentura_request_plan_step_cant_make` (`requests.write`)
- `gql.BeaconPlanStepSetDone` full: Beacon Plan Step Set Done (mutation, beacon_plan) — `tentura_request_plan_step_done` (`requests.write`)
- `route.get.api-v2-push-action` excluded: The device push button is POST-only. GET is rejected with HTTP 405 and performs no action.
- `route.post.api-v2-push-action` full: Run a Plan push button action (done, acknowledge changes) — `tentura_request_plan_step_done`, `tentura_request_plan_ack` (`requests.write`)

## R01 Complete participants and admission

- `gql.BeaconAdmittedHelpersRoster` full: Beacon Admitted Helpers Roster (query, beacon) — `tentura_request_roster` (tentura.read; admitted-helper visibility and visible users)
- `gql.BeaconHelpOfferKeepStandby` full: Beacon Help Offer Keep Standby (mutation, beacon_view) — `tentura_offer_accept` (admission.write; author only; standby=true for pending backups)
- `gql.BeaconHelpOfferRoleLabelSet` full: Beacon Help Offer Role Label Set (mutation, beacon_view) — `tentura_offer_role_label_set` (admission.write; author only)
- `gql.BeaconParticipantList` full: Beacon Participant List (query, beacon_threads) — `tentura_request_participants` (tentura.read; room members only)
- `gql.BeaconParticipantOfferHelp` full: Beacon Participant Offer Help (mutation, beacon_threads) — `tentura_offer_help` (requests.write; eligible caller)
- `gql.BeaconReleaseCommitment` full: Beacon Release Commitment (mutation, beacon_view) — `tentura_commitment_release` (admission.write; author only; active commitment)
- `gql.DeclineRemainingHelpOffers` full: Decline Remaining Help Offers (mutation, beacon_view) — `tentura_offer_decline_remaining` (admission.write; author only after Enough help)
- `gql.HelpOffersFetch` full: Help Offers Fetch (query, forward) — `tentura_help_offers` (tentura.read; involvement access and visible users)
- `gql.HelpOffersWithCoordination` full: Help Offers With Coordination (query, beacon_view) — `tentura_request_offers` (tentura.read; visible coordination state)
- `gql.MyHelpOffer` full: My Help Offer (query, beacon_view) — `tentura_my_help_offer` (tentura.read; own offer only)
- `gql.ParticipantRoomAccess` full: Participant Room Access (query, beacon_threads) — `tentura_participant_room_access` (tentura.read; own row or room access)
- `gql.SetCoordinationResponse` full: Set Coordination Response (mutation, beacon_view) — `tentura_coordination_response_set` (admission.write; author only)

Evidence: `packages/server/test/agent/parity/r01_pg_test.dart` compares HTTP MCP decisions and reads against GraphQL and Hasura under the same identities. Run `scripts/run_tests.sh server-files test/agent/parity/r01_pg_test.dart` with Docker. The schemas are the tools/list `inputSchema` and `outputSchema` for each named tool in `mcp-legacy-schemas.json`. Admission decisions use the current grant and author check, including on confirmation. A backup on standby is not admitted.

## R02 Complete delegated coordination

- `gql.AuthorInviteAccept` full: Author Invite Accept (mutation, beacon) — `tentura_author_invite_accept` (requests.write; invitee only; open Request)
- `gql.AuthorInviteCreate` full: Author Invite Create (mutation, beacon) — `tentura_author_invite_create` (admission.write; author only; earlier Post member; admission policy)
- `gql.AuthorInviteDecline` full: Author Invite Decline (mutation, beacon) — `tentura_author_invite_decline` (requests.write; invitee only)
- `gql.AuthorInviteRevertDecline` full: Author Invite Revert Decline (mutation, beacon) — `tentura_author_invite_revert_decline` (requests.write; invitee only; open Request)
- `gql.AuthorInviteWithdraw` full: Author Invite Withdraw (mutation, beacon) — `tentura_author_invite_withdraw` (requests.write; inviter only)
- `gql.BeaconAuthorInvites` full: Beacon Author Invites (query, beacon) — `tentura_request_author_invites` (tentura.read; author only; empty for other readers)
- `gql.BeaconLobbyAccess` full: Beacon Lobby Access (query, beacon_lobby) — `tentura_questions_access` (tentura.read; own standing from questions_access_levels)
- `gql.BeaconLobbyBan` full: Beacon Lobby Ban (mutation, beacon_lobby) — `tentura_questions_ban` (requests.write; author only; cannot target self)
- `gql.BeaconLobbyUnban` full: Beacon Lobby Unban (mutation, beacon_lobby) — `tentura_questions_unban` (requests.write; author only)
- `gql.BeaconStewardPromote` full: Beacon Steward Promote (mutation, beacon_threads) — `tentura_steward_promote` (admission.write; author only; admitted helper; admission policy)
- `gql.BeaconTeamAcquaintances` full: Beacon Team Acquaintances (query, beacon) — `tentura_team_acquaintances` (tentura.read; visible admitted helpers with positive trust or shared work)
- `gql.MyPendingAuthorInvites` full: My Pending Author Invites (query, beacon) — `tentura_my_author_invites` (tentura.read; own pending invitations)

Evidence: `packages/server/test/agent/parity/r02_pg_test.dart` compares HTTP MCP with GraphQL, Hasura and PostgreSQL policy and events. Run `scripts/run_tests.sh server-files test/agent/parity/r02_pg_test.dart` with Docker and Hasura. See each named tool’s `inputSchema` and `outputSchema` in `mcp-legacy-schemas.json`. Each write costs one outward unit. Preapproval grants neither stewardship nor a Questions exception.

## N03 Complete Field and tags

Evidence: `scripts/run_tests.sh server-files test/agent/parity/n03_pg_test.dart` compares OAuth MCP actions with the viewer's GraphQL reads and edits. Reads require `tentura.read`; Field edits require `field.write`, private tag edits `people.write`. Tests exercise manual placement conflicts, stale restores, overlapping memberships, suggestion cooldowns, cursor boundaries, authorization and operation replay.

- `gql.ConstellationAcknowledgeNew` full: Constellation Acknowledge New (mutation, constellation) — `tentura_field_acknowledge_new`
- `gql.ConstellationAnchorsApply` full: Constellation Anchors Apply (mutation, constellation) — `tentura_field_arrange`, `tentura_field_pin`, `tentura_field_anchors_apply`
- `gql.ConstellationAnchorsFetch` full: Constellation Anchors Fetch (query, constellation) — `tentura_field_anchors`
- `gql.ConstellationAnchorsReset` full: Constellation Anchors Reset (mutation, constellation) — `tentura_field_unpin`, `tentura_field_anchors_reset`
- `gql.ConstellationFieldFetch` full: Constellation Field Fetch (query, constellation) — `tentura_field_get`
- `gql.ConstellationFieldRequestsFetch` full: Constellation Field Requests Fetch (query, constellation) — `tentura_field_requests`
- `gql.ConstellationLayoutFavouriteRestore` full: Constellation Layout Favourite Restore (mutation, constellation) — `tentura_field_favourite_restore`
- `gql.ConstellationLayoutSnapshotRestore` full: Constellation Layout Snapshot Restore (mutation, constellation) — `tentura_field_restore`
- `gql.ConstellationLayoutSnapshotSave` full: Constellation Layout Snapshot Save (mutation, constellation) — `tentura_field_snapshot_save`
- `gql.ConstellationLayoutSnapshots` full: Constellation Layout Snapshots (query, constellation) — `tentura_field_snapshots`
- `gql.ConstellationTagMagnetRemove` full: Constellation Tag Magnet Remove (mutation, constellation) — `tentura_field_tag_magnet_remove`
- `gql.ConstellationTagMagnetUpsert` full: Constellation Tag Magnet Upsert (mutation, constellation) — `tentura_field_tag_magnet_upsert`
- `gql.ConstellationTagMagnets` full: Constellation Tag Magnets (query, constellation) — `tentura_field_tag_magnets`
- `gql.FieldHiddenItems` full: Field Hidden Items (query, constellation) — `tentura_field_hidden_items`
- `gql.FieldHide` full: Field Hide (mutation, constellation) — `tentura_field_hide`
- `gql.FieldSearch` full: Field Search (query, constellation) — `tentura_field_search`
- `gql.FieldUnhide` full: Field Unhide (mutation, constellation) — `tentura_field_unhide`
- `gql.PersonAutoTagMembers` full: Person Auto Tag Members (query, people_tags) — `tentura_person_auto_tag_members`
- `gql.PersonAutoTagPrefSet` full: Person Auto Tag Pref Set (mutation, people_tags) — `tentura_person_auto_tag_pref_set`
- `gql.PersonAutoTags` full: Person Auto Tags (query, people_tags) — `tentura_person_auto_tags`
- `gql.PersonFieldItems` full: Person Field Items (query, constellation) — `tentura_person_field_items`
- `gql.PersonTagCreate` full: Person Tag Create (mutation, people_tags) — `tentura_tags_apply`, `tentura_person_tag_create`
- `gql.PersonTagDelete` full: Person Tag Delete (mutation, people_tags) — `tentura_person_tag_delete`
- `gql.PersonTagMembersApply` full: Person Tag Members Apply (mutation, people_tags) — `tentura_tags_apply`, `tentura_person_tag_members_apply`
- `gql.PersonTagMemberships` full: Person Tag Memberships (query, people_tags) — `tentura_person_tag_memberships`
- `gql.PersonTagRestore` full: Person Tag Restore (mutation, people_tags) — `tentura_person_tag_restore`
- `gql.PersonTagSuggestionRecord` full: Person Tag Suggestion Record (mutation, people_tags) — `tentura_person_tag_suggestion_record`
- `gql.PersonTagSuggestionState` full: Person Tag Suggestion State (query, people_tags) — `tentura_person_tag_suggestion_state`
- `gql.PersonTagUpdate` full: Person Tag Update (mutation, people_tags) — `tentura_tags_apply`, `tentura_person_tag_update`
- `gql.PersonTags` full: Person Tags (query, people_tags) — `tentura_tags_list`
- `gql.PersonTagsOf` full: Person Tags Of (query, people_tags) — `tentura_person_tags_of`
- `screen.ConstellationScreen` full: Open Constellation Screen (navigation) — `tentura_field_get`
- `screen.FieldDashboardScreen` full: Open Field dashboard section (navigation) — `tentura_field_get` lists Field nodes; participant summaries stay in the app.
- `screen.PeopleAutoTagScreen` full: Open People Auto Tag Screen (navigation) — `tentura_person_auto_tags`
- `screen.PeopleTagScreen` full: Open People Tag Screen (navigation) — `tentura_tags_list`, `tentura_person_tag_memberships`
- `screen.PeopleTagsScreen` full: Open People Tags Screen (navigation) — `tentura_tags_list`

## N04 Summarize authorized network changes

Evidence: `scripts/run_tests.sh server-files test/agent/parity/n04_pg_test.dart` compares HTTP MCP with the same viewer’s GraphQL queries and trust withdrawal. All seven reads require `tentura.read`. Lists take `limit` (1–100) and a grant- and selection-bound `cursor`. The two relationship lists advance together. Request involvement governs forwarded rows. Genealogy omits hidden children before counting and masks unavailable ancestors without dates. No raw graph weights or rankings are returned.

- `gql.BeaconMemberWebs` full: Beacon Member Webs (query, constellation) — `tentura_request_member_webs`
- `gql.ConstellationActivityFetch` excluded: Timing feed for a decorative Field animation. Polled by an agent it becomes a per-person activity log; the underlying facts stay available through the per-Request tools.
- `gql.ConstellationMutualTrustFetch` full: Constellation Mutual Trust Fetch (query, constellation) — `tentura_person_mutual_trust`
- `gql.ConstellationTrustChainFetch` full: Constellation Trust Chain Fetch (query, constellation) — `tentura_person_relationships`
- `gql.ConstellationViewerRelations` full: Constellation Viewer Relations (query, constellation) — `tentura_person_relationships`
- `gql.GraphEdgesBetween` excluded: Pairwise raw edge scores and neighbour totals disclose internal ranking signals.
- `gql.GraphFetch` excluded: Ranked graph edges expose internal scores and unfiltered neighbour counts.
- `gql.GraphFetchWithExclude` excluded: Comparing ranked graphs with different exclusions exposes internal scores and hidden neighbours.
- `gql.InviteGenealogy` full: Invite Genealogy (query, invite_genealogy) — `tentura_invite_genealogy`
- `gql.InviteGenealogyBetween` full: Invite Genealogy Between (query, invite_genealogy) — `tentura_invite_genealogy`
- `gql.InviteGenealogyChildCounts` full: Invite Genealogy Child Counts (query, invite_genealogy) — `tentura_invite_genealogy_children`
- `gql.InviteGenealogyChildren` full: Invite Genealogy Children (query, invite_genealogy) — `tentura_invite_genealogy_children`
- `gql.MutualFriendsFetch` full: Mutual Friends Fetch (query, profile_view) — `tentura_person_relationships`
- `gql.RatingFetch` excluded: Source and destination ranking scores are internal signals, not explicit trust.
- `screen.GraphScreen` full: Open Graph Screen (navigation) — `tentura_person_relationships`, `tentura_person_mutual_trust`
- `screen.InviteGenealogyScreen` full: Open Invite Genealogy Screen (navigation) — `tentura_invite_genealogy`, `tentura_invite_genealogy_children`
- `screen.RatingScreen` full: Open Rating Screen (navigation) — `tentura_person_relationships`, `tentura_person_mutual_trust`
- `mcp.tentura_network_statistics` full: Count visible accounts and explicit trust — `tentura_network_statistics`
- `mcp.tentura_network_changes` full: List direct registrations in a UTC interval — `tentura_network_changes`

## C01 Complete Polls

- `gql.RoomPollCreate` full: `tentura_discussion_act` → `poll_create` uses `BeaconRoomCase.createPoll` and returns `message_id` and `polling_id`.
- `gql.PollingAct` full: `tentura_discussion_act` → `poll_vote` uses `PollingCase.vote` for voting and revision.

Both require `discussions.write` and an accessible, writable discussion. `tentura_discussion_read` (`discussions.read`) returns the same viewer's poll results as the app. Realtime poll hints omit the actor; voter identities are available only in non-anonymous results to the poll author and voters.

Evidence: `scripts/run_tests.sh server-files test/agent/parity/c01_pg_test.dart` (HTTP MCP, PostgreSQL, app read-back and voting, realtime notifications, tools/list, inventory and guides).

## C02 Complete Batons and Together

- `gql.RoomBatonCreate` full: `tentura_discussion_act` → `baton_create` posts the ask and returns `baton_id` and `message_id`.
- `gql.RoomBatonUpdate` full: `tentura_discussion_act` → `baton_update` replaces the text and candidates, retaining answers for people still asked.
- `gql.RoomBatonCancel` full: `tentura_discussion_act` → `baton_cancel` closes a collecting Baton without a taker.
- `gql.RoomBatonRespond` full: `tentura_discussion_act` → `baton_respond` answers alone or proposes a partner.
- `gql.RoomBatonPartnerRespond` full: `tentura_discussion_act` → `baton_partner_respond` accepts, declines or withdraws.
- `gql.RoomBatonSelect` full: `tentura_discussion_act` → `baton_select` selects a person or confirmed pair by either member, or picks automatically by tier.

All six use `discussions.write` and `RoomBatonCase`. Only the author can edit, cancel or select. A named partner can still decline after leaving. `tentura_discussion_read` exposes only the app's projection for that viewer; selection does not edit the Plan.

Evidence: `scripts/run_tests.sh server-files test/agent/parity/c02_pg_test.dart` (HTTP MCP, PostgreSQL, app reads and competing selections, access loss, replay, receipts, realtime cancellation, reply, Fact and Plan links, schemas and guides).

## H01 Create and navigate child Requests

- `gql.BeaconChildCreate` full: `tentura_request_create_child` (requests.write) saves a private child draft through `BeaconChildCreateCase`, with independent copies of selected parent Facts; `tentura_request_publish` publishes it. H02 adds children started from a Discussion message.
- `gql.BeaconChildPreview` full: `tentura_request_child_preview` (tentura.read) returns the app's preview of a published child.
- `gql.BeaconChildren` full: `tentura_request_descendants` (tentura.read) pages direct children by group, newest first.
- `gql.BeaconHierarchyCapabilities` full: `tentura_request_hierarchy_capabilities` (tentura.read) returns the app's list and create hints.
- `gql.BeaconParentReference` full: `tentura_request_parent` (tentura.read) returns the guarded parent link.

An unknown, hidden or foreign draft Request gets the same `request_unavailable` from every tool; a parent the caller belongs to but that is not open gives `parent_not_coordinatable`. H02 covers Requests grown from a Post.

Evidence: `scripts/run_tests.sh server-files test/agent/parity/h01_pg_test.dart` (HTTP MCP, PostgreSQL, app GraphQL comparison, Fact copies, replay, refusals, publication, Plan links, completion under an open parent, schemas, inventory and guides).

## T01 Navigate Activity and obligations

- `gql.ActivityAttention` full: `tentura_request_activity` (`tentura.read`) with `view: receipts`.
- `gql.ActivityOffersV2` full: `tentura_activity_offers` (`tentura.read`).
- `gql.ActivityQuietForwards` excluded: No screen lets the person read their Quiet list yet; only the client repository method exists. activityQuietForwards is private to the person, so an assistant must not reach it before the app itself shows it.
- `gql.AttentionFeed` full: `tentura_attention` (`tentura.read`) with typed `target` and `obligation`.
- `gql.AttentionLiveObligations` full: `tentura_my_work` (`tentura.read`).
- `gql.AttentionRequestHistory` full: `tentura_request_activity` (`tentura.read`) with `view: receipts`.
- `gql.BeaconActivityEventList` full: `tentura_request_activity` (`tentura.read`).
- `gql.MyWorkArchived` full: `tentura_my_work` (`tentura.read`) with `archived: true`.
- `gql.MyWorkAttention` full: `tentura_my_work` (`tentura.read`).
- `gql.MyWorkInit` full: `tentura_my_work` (`tentura.read`).
- `gql.MyWorkLastActivityEvent` full: `tentura_my_work` (`tentura.read`).
- `screen.MyWorkScreen` full: `tentura_my_work` (`tentura.read`).
- `screen.UpdatesScreen` full: `tentura_attention` (`tentura.read`).

Each attention, My Work and activity row carries a typed `target` `{kind, id, requestId}` when the viewer can open that object, otherwise `target: null`. `obligation` is true only while a receipt still requires action and is unsettled. Informational updates stay out of `outstanding`. Reads do not mark receipts seen or settled.

Evidence: `scripts/run_tests.sh server-files test/agent/parity/t01_pg_test.dart` (HTTP MCP, PostgreSQL, app GraphQL comparison, targets, obligations, paging, access-loss redaction, invalidation, schemas, inventory and guides).

## T02 Reconcile Activity

- `gql.AttentionClear` full: `tentura_attention_clear` (`tentura.read`).
- `gql.AttentionClearSnapshot` full: `tentura_attention_clear_snapshot` (`tentura.read`).
- `gql.AttentionDismissAll` full: `tentura_attention_dismiss_all` (`tentura.read`). `sweep_id` continues a sweep bounded by `max_batches`.
- `gql.AttentionMarkAllSeen` full: `tentura_attention_mark_all_seen` (`tentura.read`).
- `gql.AttentionMarkSeen` full: `tentura_attention_mark_seen` (`tentura.read`). `tentura_attention_ack` also marks the receipts of a finished window.
- `gql.AttentionMarkSeenForBeacon` full: `tentura_attention_mark_request_seen` (`tentura.read`).
- `gql.AttentionMarkUnread` full: `tentura_attention_mark_unread` (`tentura.read`).
- `gql.AttentionMarkUnseen` full: `tentura_attention_mark_unseen` (`tentura.read`).
- `gql.AttentionReconcile` full: `tentura_attention_reconcile` (`tentura.read`).
- `gql.AttentionSettle` full: `tentura_attention_settle` (`tentura.read`).
- `gql.AttentionUndo` full: `tentura_attention_undo` (`tentura.read`).
- `gql.BeaconUpdateSeenBy` full: `tentura_request_update_seen_by` (`tentura.read`).
- `gql.DismissOfferAccepted` full: `tentura_offer_accepted_dismiss` (`tentura.read`).
- `gql.ForwardNotForMe` full: `tentura_inbox_not_for_me` (`requests.write`). By `request_id`, or by the `decision_id` of a removal.
- `gql.ForwardRemovalReturn` full: `tentura_inbox_set_status` (`requests.write`). `status: needsMe`.
- `gql.ForwardRemovalUndo` full: `tentura_inbox_removal_undo` (`requests.write`). By the removal's `decision_id`.
- `gql.ForwardRemove` full: `tentura_inbox_set_status` (`requests.write`). `status: rejected` with an optional `private_note`; answers the removal's `decisionId`.
- `gql.InboxItemStatusForBeacon` full: `tentura_inbox` (`tentura.read`). With `request_id`.
- `gql.InboxSetStatus` full: `tentura_inbox_set_status` (`requests.write`).
- `gql.InboxTombstoneDismiss` full: `tentura_inbox_tombstone_dismiss` (`tentura.read`).
- `gql.MarkBeaconPeopleSeen` full: `tentura_request_people_seen` (`tentura.read`).
- `gql.MarkBeaconUpdateSeen` full: `tentura_request_update_seen` (`discussions.write`).
- `gql.OfferAcceptedDismissals` full: `tentura_offer_accepted_dismissals` (`tentura.read`).
- `screen.InboxRejectedScreen` full: `tentura_inbox` (`tentura.read`). `status: rejected`, with the private note.
- `screen.InboxWatchingScreen` full: `tentura_inbox` (`tentura.read`). `status: watching`.

Reads never mark anything seen. Every write takes an `operation_id`, commits through the app's own case and answers in the app's words: `complete`, `partial`, `stale`, `denied`, `pending` or `expired`, with a reason for each skipped member. An undo is open for 30 seconds. `tentura_inbox_set_status` rejects quietly: the note stays with its author, nobody is notified, and the Request leaves Activity without a card. A removal is undone by its own identity and has no time limit; a newer decision ends it. `tentura_cant_help` is still the way to tell the author.

Evidence: `scripts/run_tests.sh server-files test/agent/parity/t02_pg_test.dart` (HTTP MCP, PostgreSQL, app GraphQL and Hasura comparison, stale snapshots, bounded sweeps, undo, tombstones, two-session convergence, replay, access loss, schemas, inventory and guides). The inbox cases need an isolated Hasura and fail locally without it.

## N05 Complete personal cooperation controls

- `gql.BeaconFetchPinned` excluded: The pinned Requests list (FavoritesCubit) is registered but no screen shows it. A Post’s own pin is read with tentura_post_get.
- `gql.BeaconPinById` full: `tentura_post_pin` (`requests.write`). Posts only: the app’s Post menu is the only live pin control.
- `gql.BeaconUnpinById` full: `tentura_post_unpin` (`requests.write`).
- `gql.BlockInherited` full: `tentura_block_inherited` (`tentura.read`).
- `gql.BlockPreview` full: `tentura_block_preview` (`tentura.read`). `cascade: true` is the app’s cascade mode 1.
- `gql.EmailDiscoverability` full: `tentura_personal_settings` (`tentura.read`).
- `gql.EmailDiscoverabilitySet` full: `tentura_profile_update` (`profile.write`).
- `gql.LikeBeaconById` excluded: No screen offers a like on a Request; only the repository method for it remains.
- `gql.MyBlocks` full: `tentura_blocks_list` (`tentura.read`).
- `gql.NoisyWallEnabled` full: `tentura_personal_settings` (`tentura.read`).
- `gql.NotificationPreferencesFetch` full: `tentura_personal_settings` (`tentura.read`).
- `gql.NotificationPreferencesUpdate` full: `tentura_notification_preferences_set` (`profile.write`). Unknown names are refused; the app’s mutation drops them.
- `gql.SetNoisyWallEnabled` full: `tentura_noisy_wall_set` (`trust.write`).
- `gql.UserAvailabilityPause` full: `tentura_availability_set` (`profile.write`). `action: pause` with `resume_on` from tomorrow to 90 days ahead in UTC.
- `gql.UserAvailabilityResume` full: `tentura_availability_set` (`profile.write`). `action: resume`. Clears only the date.
- `gql.UserAvailabilitySetLimited` full: `tentura_availability_set` (`profile.write`). `action: set_limited` with `is_limited`.
- `gql.UserBlockPromote` full: `tentura_block_promote` (`trust.write`). Only for a person blocked through someone else.
- `gql.SilencedForwards` excluded: No screen lets the person read whose forwards the person gets quietly and which offers are open yet; only the client repository method exists. silencedForwards is private to the person, so an assistant must not reach it before the app itself shows it.
- `gql.SilencedForwardsAcceptOffer` excluded: No screen lets the person answer yes to an offer to quiet a sender yet; only the client repository method exists. silencedForwardsAcceptOffer is private to the person, so an assistant must not reach it before the app itself shows it.
- `gql.SilencedForwardsDeclineOffer` excluded: No screen lets the person answer no to an offer to quiet a sender yet; only the client repository method exists. silencedForwardsDeclineOffer is private to the person, so an assistant must not reach it before the app itself shows it.
- `gql.SilencedForwardsSilenceSender` excluded: No screen lets the person quiet a sender by hand yet; only the client repository method exists. silencedForwardsSilenceSender is private to the person, so an assistant must not reach it before the app itself shows it.
- `gql.SilencedForwardsShowAsUsual` excluded: No screen lets the person end every quiet of a sender yet; only the client repository method exists. silencedForwardsShowAsUsual is private to the person, so an assistant must not reach it before the app itself shows it.
- `gql.SilencedForwardsUndoSilenceSender` excluded: No screen lets the person take back quieting a sender by hand yet; only the client repository method exists. silencedForwardsUndoSilenceSender is private to the person, so an assistant must not reach it before the app itself shows it.
- `gql.UserSubscribe` excluded: No repository, cubit or screen calls it; only the generated operation and its routing entry remain.
- `gql.UserVote` full: `tentura_connect`, `tentura_disconnect` (`trust.write`). Adds or removes one mark, as the app does. A negative amount is not offered.
- `route.get.api-v2-accounts-me-profile` full: `tentura_overview` (`tentura.read`).
- `route.get.email-unsubscribe` excluded: The page opens with the signed token from an email link. That token is a credential of the email’s recipient; tentura_notification_preferences_set changes the same email preferences under a grant.
- `route.patch.api-v2-accounts-me-profile` full: `tentura_profile_update` (`profile.write`).
- `route.post.email-unsubscribe` excluded: The unsubscribe is authorized by the signed token from an email link, a credential of the email’s recipient. tentura_notification_preferences_set changes the same email preferences under a grant.
- `screen.BlockedUsersScreen` full: `tentura_blocks_list`, `tentura_block_inherited` (`tentura.read`). `tentura_unblock` and `tentura_block_promote` (`trust.write`) act on a listed person.

`tentura_block` also takes an optional `cascade`, and `tentura_post_get` also returns the caller’s own `pinnedAt`. Only `tentura_availability_set` is outward: other people see it, so it follows the grant’s confirmation mode and costs one daily unit. Notification preferences, the noisy wall, pins and promoting an existing block are private to the caller. No call here creates or changes a trust mark, and `tentura_personal_settings` returns no email address, credential, session, push token or grant.

Post mute (P01) and routing mutes (R04) were already delivered and are unchanged.

Evidence: `scripts/run_tests.sh server-files test/agent/parity/n05_pg_test.dart` (HTTP MCP, app GraphQL and PostgreSQL: defaults, two-way agreement, bounds, refusals, cascade confirmation, inherited blocks, pins, scopes, revocation, budget, replay, privacy, schemas, inventory and guides).

## Statements and feedback

- `gql.StatementOwnList` full: `tentura_statements_own` (`tentura.read`).
- `gql.StatementSharedRequests` full: `tentura_statement_shared_requests` (`tentura.read`).
- `gql.StatementReviewList` full: `tentura_statement_reviews` (`tentura.read`).
- `gql.StatementReviewDetail` full: `tentura_statement_reviews` (`tentura.read`). With `revision_id`.
- `gql.StatementResponseDetail` full: `tentura_statement_response` (`tentura.read`).
- `gql.StatementProfileList` full: `tentura_person_statements` (`tentura.read`).
- `gql.StatementProfileDetail` full: `tentura_person_statements` (`tentura.read`). The list carries every field of the detail.
- `gql.ForwardSuggestions` full: `tentura_request_forward_candidates` (`tentura.read`). With `suggest: true` and an optional `query`.
- `gql.StatementSubmit` full: `tentura_statement_submit` (`people.write`).
- `gql.StatementEdit` full: `tentura_statement_edit` (`people.write`). Statements about other people only.
- `gql.StatementWithdraw` full: `tentura_statement_withdraw` (`people.write`).
- `gql.StatementRemove` full: `tentura_statement_remove` (`people.write`).
- `gql.StatementReport` full: `tentura_statement_report` (`people.write`). `kind: statement`.
- `gql.StatementResponseReport` full: `tentura_statement_report` (`people.write`). `kind: response`.
- `gql.FeedbackPromptDetail` full: `tentura_feedback_prompt` (`tentura.read`).
- `gql.FeedbackPromptLater` full: `tentura_feedback_prompt_later` (`tentura.read`).
- `gql.FeedbackPromptDismiss` full: `tentura_feedback_prompt_dismiss` (`tentura.read`).
- `gql.FeedbackPromptUndo` full: `tentura_feedback_prompt_undo` (`tentura.read`).
- `gql.StatementDecide` excluded (`statementDecide`): Statement Decide (statementDecide) is the consent of the person a statement is about to showing that exact revision on their profile. Only they can give or refuse it, in the app's own signed-in session; an assistant's confirm: true is not consent. tentura_statement_reviews returns the pending wording with a link to Activity.
- `gql.StatementPublish` excluded (`statementPublish`): Statement Publish (statementPublish) creates or edits a self-description, and publishing it counts as the person approving their own words. They do that themselves in the app's own signed-in session; an assistant could otherwise put words in their mouth on their profile.

`statementDecide` and `statementPublish` are excluded under every grant, and no other tool takes a decision. `tentura_statement_submit` about the caller and `tentura_statement_edit` of a self-description are refused as well. Removing an approval stays available because it only narrows what is shown. Reporting a statement or a return note is available with confirmation, although a general complaint (`gql.CreateComplaint`) stays excluded.

The tools call the same domain cases as the GraphQL fields. A hidden, foreign or unknown ID is `not_found`. Submissions from the app and from assistants share the author's limits, on top of the grant's outward budget. The operation log keeps IDs, the receipt and its times, never the text or the note.

Evidence: `scripts/run_tests.sh server-files test/statement_search/m01_consent_tools_pg_test.dart` (HTTP MCP, app GraphQL comparison and PostgreSQL: grants, consent, identity, replay, limits, visibility, notes, reports and the feedback card).

`tentura_field_search` and `tentura_request_forward_candidates` with `suggest: true` call the same `FieldSearchCase` and `ForwardSuggestionsCase` as `fieldSearch` and `forwardSuggestions`, with the same order, reasons, quotes and `availability`. A quote also names its linked Request, if the caller may read it. Search pages hold 1–20 rows per group; a cursor belongs to one grant, query and context, and is refused with `stale_cursor` once the caller's results change. Suggestions use the Request's visibility context and come beside the unchanged `items`. Neither read stores or sends anything: `tentura_request_share` (`requests.write`) checks the approved recipients again.

Evidence: `scripts/run_tests.sh server-files test/statement_search/m02_search_tools_pg_test.dart` (HTTP MCP, app GraphQL comparison and PostgreSQL: ranking, attribution, Request links, status, paging, hidden people, suggestions, sharing, grants and privacy).

## H02 Fork work and grow Requests from Posts

- `gql.BeaconFork` full: `tentura_request_reuse` (requests.write) saves a private draft through `BeaconCase.fork`, with an optional Plan, step times and selected Facts. Only the author's own photos are copied.
- `gql.PostBudFromPost` full: `tentura_post_create_request` (requests.write; also admission.write when somebody is invited) publishes a Request grown from a Post through `PostBudCase` and invites the selected members. It is an outward write: confirmation, admission mode, and one budget unit per selected person, or one when nobody is invited.
- `gql.PostBudInviteCandidates` full: `tentura_post_request_candidates` (tentura.read) returns the app's candidates and outcomes to a current Post member.
- `gql.BeaconBudObservers` full: `tentura_request_invite_candidates` (tentura.read) returns the Post members the author of a grown Request can still consider.
- `gql.BeaconPromotionSource` full: `tentura_request_promotion_source` (tentura.read) returns the message text and author to an admitted participant.
- `gql.BeaconChildCreate` full: `tentura_request_create_child` (requests.write) accepts `source_message_id`. Publishing a second child of the same message gives `source_already_promoted`.

An unknown, hidden or foreign draft source and a Post ID all get the same `request_unavailable`; a deleted, unknown or foreign Post gets `post_unavailable`. A closed Post still accepts a new Request, as in the app.

Evidence: `scripts/run_tests.sh server-files test/agent/parity/h02_pg_test.dart` (HTTP MCP, PostgreSQL, app GraphQL comparison, media bytes, Fact copies edited on both sides, replay, refusals, budget, both lock orders of closing a Post, schemas, inventory and guides).

## R05 Complete Request media and lifecycle

- `gql.BeaconAddImage` full: `tentura_request_media_set`, `tentura_request_media_stage` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_media_set_pg_test.dart`.
- `gql.BeaconArchive` full: `tentura_request_archive` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_archive_pg_test.dart`.
- `gql.BeaconCancel` full: `tentura_request_cancel` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_cancel_pg_test.dart`.
- `gql.BeaconClose` full: `tentura_request_close` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_close_pg_test.dart`.
- `gql.BeaconCloseNow` full: `tentura_request_close_now` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_close_now_pg_test.dart`.
- `gql.BeaconDeleteById` full: `tentura_request_delete` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_delete_pg_test.dart`.
- `gql.BeaconExtendClosure` full: `tentura_request_extend` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_extend_pg_test.dart`.
- `gql.BeaconRemoveImage` full: `tentura_request_media_set` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_media_set_pg_test.dart`.
- `gql.BeaconReopen` full: `tentura_request_reopen` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_reopen_pg_test.dart`.
- `gql.BeaconSetMedia` partial: `tentura_request_media_set` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_media_set_pg_test.dart`. MCP supports ordered images and photo or symbol covers; uploading a separate cropped thumbnail stays in the app.
- `gql.BeaconStageImage` full: `tentura_request_media_stage` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_media_stage_pg_test.dart`.
- `gql.BeaconUnarchive` full: `tentura_request_unarchive` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_archive_pg_test.dart`.
- `gql.BeaconUpdate` full: `tentura_request_update`, `tentura_request_edit` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_edit_pg_test.dart`.
- `gql.SetBeaconStatus` partial: `tentura_request_status_set` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_status_pg_test.dart`. MCP is author-only; use reopen before selecting a help status in Final check.

Run `scripts/run_tests.sh server-files test/agent/parity/r05_pg_test.dart` for HTTP MCP, PostgreSQL, app reads, closure races, invalidations, authorization, replay and the legacy audit. Staging is private; only attached images appear in Request state. Archive changes only the caller’s My Work. Shared actions use the outward budget. Confirm media replacement, cancellation, immediate closure and deletion. The author reads the current Final check epoch in `timing` before extending or closing now. A cancellation never substitutes for closing, and a draft still uses `tentura_request_discard`.

## R06 Recognize contribution and review

- `gql.ClosureDone` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_vote_pg_test.dart`.
- `gql.ClosureResultForViewer` full: `tentura_request_review` (tentura.read). Evidence: `packages/server/test/agent/requests/mcp_request_review_credit_pg_test.dart`.
- `gql.ClosureSaveAcknowledgements` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_credit_pg_test.dart`.
- `gql.ClosureSaveAuthorSplit` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_author_pg_test.dart`.
- `gql.ClosureSaveOutcome` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_author_pg_test.dart`.
- `gql.ClosureSaveStory` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_author_pg_test.dart`.
- `gql.ClosureSetMark` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_marks_pg_test.dart`.
- `gql.ClosureSkip` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_vote_pg_test.dart`.
- `gql.ClosureState` full: `tentura_request_review` (tentura.read). Evidence: `packages/server/test/agent/requests/mcp_request_review_read_pg_test.dart`.
- `gql.ClosureToggleSupport` full: `tentura_request_review_act` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_vote_pg_test.dart`.
- `gql.RevokeAcknowledgement` full: `tentura_request_review_revoke` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_review_revoke_pg_test.dart`.

Run `scripts/run_tests.sh server-files test/agent/parity/r06_pg_test.dart` for HTTP MCP, PostgreSQL and app GraphQL parity. The entrypoint also runs `mcp_request_review_denial_pg_test.dart` (role, grant and epoch boundaries), `mcp_request_review_replay_pg_test.dart` (audit, privacy and budget), `mcp_request_review_joiner_pg_test.dart` (existing proposal review) and `mcp_request_review_inventory_test.dart` (schemas and both guides). For the app result card run `scripts/run_client_integration_web_local.sh integration_test/closure_episode_e2e_test.dart` separately.

Only the caller’s own draft support and marks are visible. Never infer decisions. Review writes use the outward budget and a stable operation ID on retry. Only marks may change on a finalized check; withdrawing one’s own finalized acknowledgement is a separate destructive action.

## F01 Read scoped Fact Cards

- `gql.BeaconFactCardList` full: Beacon Fact Card List (query, beacon_threads) — `tentura_facts_list`, `tentura_fact_get`, `tentura_attachment_read` (tentura.read)
- `gql.BeaconFactCardOrigin` full: Beacon Fact Card Origin (query, beacon_threads) — `tentura_fact_origin` (tentura.read)
- `gql.BeaconFactCardRevisions` full: Beacon Fact Card Revisions (query, beacon_threads) — `tentura_fact_revisions` (tentura.read)
- `gql.BeaconFactCardSearch` full: Beacon Fact Card Search (query, beacon_threads) — `tentura_fact_search` (tentura.read). The per-user search quota returns `rate_limited` independently of the outward action budget.
- `gql.BeaconFactCopyDestinations` full: Beacon Fact Copy Destinations (query, beacon_threads) — `tentura_fact_copy_destinations` (tentura.read)

Evidence: `packages/server/test/agent/parity/f01_pg_test.dart`. Run `scripts/run_tests.sh server-files test/agent/parity/f01_pg_test.dart` for HTTP MCP and PostgreSQL comparisons with the same user's GraphQL reads on Requests, Posts and own drafts. Reads recheck visibility, room membership for history and the direct source for origin navigation. The tests cover substituted IDs, scoped cursors, later access loss, attachment bytes, search limits and read-only destinations.

## F02 Author and maintain Facts

- `gql.BeaconFactCardAttachmentUpload` full: Beacon Fact Card Attachment Upload (mutation, beacon_threads) — `tentura_fact_attachment_add` (discussions.write)
- `gql.BeaconFactCardCorrect` full: Beacon Fact Card Correct (mutation, beacon_threads) — `tentura_fact_correct` (discussions.write)
- `gql.BeaconFactCardPin` full: Beacon Fact Card Pin (mutation, beacon_threads) — `tentura_fact_pin` (discussions.write)
- `gql.BeaconFactCardRemove` full: Beacon Fact Card Remove (mutation, beacon_threads) — `tentura_fact_remove` (discussions.write)
- `gql.BeaconFactCardRestore` full: Beacon Fact Card Restore (mutation, beacon_threads) — `tentura_fact_restore` (discussions.write)
- `gql.BeaconFactCardSetVisibility` full: Beacon Fact Card Set Visibility (mutation, beacon_threads) — `tentura_fact_set_visibility` (discussions.write)

Evidence: `packages/server/test/agent/parity/f02_pg_test.dart`. Run `scripts/run_tests.sh server-files test/agent/parity/f02_pg_test.dart` for HTTP MCP, GraphQL and PostgreSQL parity, including immutable revision quotes in `tentura_discussion_post`, Questions isolation, confirmation and replay.

## F03 Copy and save Facts

- `gql.BeaconFactCardCopy` full: Beacon Fact Card Copy (mutation, beacon_threads) — `tentura_fact_copy` (discussions.write)
- `gql.BeaconFactCardSave` full: Beacon Fact Card Save (mutation, beacon_threads) — `tentura_fact_save` (discussions.write)
- `gql.BeaconFactCardSavedList` full: Beacon Fact Card Saved List (query, beacon_threads) — `tentura_facts_saved` (tentura.read)
- `screen.MyFactsScreen` full: Open My Facts Screen (navigation) — `tentura_facts_saved` (`tentura.read`). `tentura_fact_unsave` (`discussions.write`) removes a listed fact.
- `gql.BeaconFactCardUnsave` full: Beacon Fact Card Unsave (mutation, beacon_threads) — `tentura_fact_unsave` (discussions.write)

Evidence: `packages/server/test/agent/parity/f03_pg_test.dart`. Run `scripts/run_tests.sh server-files test/agent/parity/f03_pg_test.dart` for HTTP MCP, PostgreSQL and app GraphQL comparisons. Personal saves spend no outward units; `saved_fact_limit_reached` means the list has 200 pointers. Unavailable entries retain only their ID and availability. Copying is outward, including into own drafts. The tests cover confirmation, replay, per-user limits, access loss, duplicate races, independent histories and attachment ownership.

## Missing work

Every missing or partial row, grouped by its owning delivery ID. Z01 left no row missing. Each partial row says what MCP does not do. When that is a cooperation read or action, the row names the follow-up in the [delivery order](mcp-community-parity.md#delivery-order) that adds it, and Z04 waits for it:

| Follow-up | Adds |
|---|---|
| G01 | another person's Requests, profile text and our shared history |
| G02 | the Request and Post details still omitted from reads |
| G03 | Post forward changes, per-recipient notes and recipient suggestions |
| G04 | the remaining draft fields and Post mentions |

The other partial rows leave only app layout, device UI or an action that its own row excludes.

### B01 Read actionable Request state

- `gql.BeaconDisplayStatuses` partial: `tentura_request_state`, `tentura_request_pending_forwards` (`tentura.read`). tentura_request_state returns one Request's status, Final check timing and allowed actions, and tentura_request_pending_forwards its pending deliveries; the phase label, suggested-action slot and batch lookup for list cards stay in the app.
- `gql.BeaconFetchById` partial: `tentura_request_get` (`tentura.read`). MCP returns the text, needs, timing and photo IDs of a Request, but not its location, context, tags or discoverability. Follow-up: G02.
- `screen.BeaconViewHostScreen` partial: `tentura_request_get`, `tentura_request_state` (`tentura.read`). MCP does not return the location, context, tags, discoverability or current Next step this screen shows. Follow-up: G02.
- `screen.BeaconViewOperationalScreen` partial: `tentura_request_get` (`tentura.read`). MCP does not return the location, context, tags, discoverability or current Next step this screen shows. Follow-up: G02.

### B02 Find existing work before drafting

- `gql.BeaconsFetchByUserId` partial: `tentura_requests_list`, `tentura_request_search` (`tentura.read`). MCP cannot list one other person's Requests: neither Request read filters by author. Follow-up: G01.
- `gql.BeaconsForwardableByViewer` partial: `tentura_requests_list`, `tentura_request_search` (`tentura.read`). MCP cannot list other people's Requests by the viewer's right to forward them: neither Request read filters by it.
- `screen.BeaconScreen` partial: `tentura_requests_list`, `tentura_request_search` (`tentura.read`). MCP lists my own Requests but not the Requests on another person's profile. Follow-up: G01.
- `screen.InvolvedBeaconScreen` partial: `tentura_requests_list`, `tentura_request_search` (`tentura.read`). MCP cannot narrow the Requests forwarded to me to one author. Follow-up: G01.

`tentura_request_search` (scope tentura.read) finds the caller's readable Requests and own drafts by folded title and description words (at most 100 characters, the first 6 words), status and relation (author, helper, forwarded, steward, offered, context), paged like `tentura_requests_list`. Hidden matches never show in items, cursors or errors. Evidence: `packages/server/test/agent/parity/b02_pg_test.dart`. Still partial: these screens also list one other person's Requests (a profile's Requests, and one author's Requests forwarded to me). Neither MCP read filters by author yet (G01).

### B03 Explain reachability and batch people context

`gql.PersonSharedContexts` full: `tentura_people_context` returns the same shared active Requests with their titles.

- `gql.BeaconsInvolvedWithAuthor` partial: `tentura_people_context` (`tentura.read`). MCP cannot list one author's Requests that were forwarded to me; tentura_people_context returns only shared active ones. Follow-up: G01.
- `gql.PersonFriendContextBatch` partial: `tentura_person_explain_reachability` (`tentura.read`). MCP does not count the active Requests I forwarded to each person or those we are both involved in. Follow-up: G01.
- `gql.PersonTopCapabilitiesBatch` partial: `tentura_people_context` (`tentura.read`). tentura_people_context returns all personal help tags with their source; the shortened, reordered chip list on each row stays in the app.
- `gql.ProfileCoCommitted` partial: `tentura_people_context` (`tentura.read`). MCP returns up to 20 shared active Requests, not finished ones or the offers we both made on them. Follow-up: G01.
- `gql.UserFetchById` partial: `tentura_person_get`, `tentura_people_context`, `tentura_person_explain_reachability` (`tentura.read`). MCP does not return another person's bio, availability or join date. Follow-up: G01.
- `screen.ProfileViewScreen` partial: `tentura_person_get`, `tentura_people_context`, `tentura_person_explain_reachability` (`tentura.read`). MCP does not return another person's bio and availability, their Requests or our finished shared work. Follow-up: G01.

`tentura_person_explain_reachability` applies the forwarding predicate and reports mutual visibility, shared active Requests and up to 20 visible reciprocal connections. The connection count covers only the IDs shown. `tentura_people_context` returns the viewer's vote, subjective help tags and up to 20 shared active Requests per readable person for 1–100 supplied IDs. Both require `tentura.read`. Evidence: `packages/server/test/agent/parity/b03_pg_test.dart` compares the domain decision, blocked and hidden peers, dossier fields and SQL statement counts for 1 and 50 people. Still partial: the summaries do not reproduce the full profile, historical co-commitments, author filtering, friend activity statistics or capability ranking.

### B04 Choose eligible Request recipients

- `gql.BeaconLineageForwardSuggestions` partial: `tentura_request_forward_candidates` (`tentura.read`). MCP lists eligible recipients, but not the people and note suggested from related Requests. Follow-up: G03.
- `gql.ForwardCandidateContextFetch` partial: `tentura_candidate_assess`, `tentura_request_forward_candidates` (`tentura.read`). MCP returns the path status and each visible node's kind, ID and name; node pictures and the candidate's join date stay in the app.
- `gql.ForwardCandidatesFetch` partial: `tentura_request_forward_candidates` (`tentura.read`). MCP lists candidates for one Request with their name, reach reason and restrictions; profile pictures and presence on each row stay in the app.
- `gql.ForwardContext` partial: `tentura_request_forward_candidates`, `tentura_people_context` (`tentura.read`). MCP returns help tags per person, but not which candidates match the needs of this Request. Raw ranking stays internal. Follow-up: G03.
- `screen.ForwardBeaconScreen` partial: `tentura_request_share`, `tentura_request_forward_candidates` (`requests.write`, `tentura.read`). MCP cannot set per-recipient notes and reasons in one share, or read the suggestions this screen shows. Follow-up: G03.
- `screen.PersonForwardScreen` partial: `tentura_requests_list`, `tentura_request_forward_candidates`, `tentura_request_share` (`requests.write`, `tentura.read`). MCP reaches the same share from the Request side: list my Requests, check the person with tentura_request_forward_candidates, then share. The person-first list layout stays in the app.

`tentura_request_forward_candidates` (`tentura.read`) takes `request_id` and optional `limit`/`cursor`. For a forwardable Request it returns `items` in `ForwardCandidatesCase` order with ID, display name, reach reason and restrictions, plus `nextCursor`. Supply `candidate_id` instead of paging for the authorized `ForwardCandidateContextCase` status, node kinds, IDs and visible names in `context`. Both reads use the Request’s visibility context. The screen also uses `tentura_request_share` (`requests.write`) to recheck only the approved recipients. Evidence: `packages/server/test/agent/parity/b04_pg_test.dart` (HTTP and PostgreSQL, including share replay). Still partial: this Request-specific projection omits profile details, voucher previews and ranking signals; it does not reproduce the other suggestion and person-first flows above.

### B05 Prepare real Request drafts

`gql.BeaconPublish` full: `tentura_request_publish` publishes the same stored draft.

- `gql.BeaconCreate` partial: `tentura_request_draft` (`requests.write`). MCP cannot set the location, context, tags or discoverability of a draft; tentura_request_edit sets them only after publication. Follow-up: G04.
- `gql.BeaconUpdateDraft` partial: `tentura_request_draft` (`requests.write`). MCP cannot change the location, context, tags or discoverability of a draft; tentura_request_edit does so only after publication. Follow-up: G04.
- `screen.BeaconCreateScreen` partial: `tentura_request_draft`, `tentura_request_publish`, `tentura_request_discard` (`requests.write`). MCP cannot set the location, context, tags or discoverability before publication. Follow-up: G04.

`tentura_request_draft` (scope requests.write) saves a private Request draft through `BeaconCase.create` or, with `request_id`, edits the author's own draft in place through `BeaconCase.updateDraft`: title, description, needs with their primary need, and timing (`start_at`, `end_at` as RFC 3339 date-times, `deadline_date` as `YYYY-MM-DD`, which needs `end_at` and no `start_at`). Omitted fields keep their stored values; needs and timing are each replaced as a group. Invalid input, a published Request or another author's draft is refused without a request ID or row. `tentura_request_search` with `status: draft`, `tentura_request_get` (text, schema unchanged) and `tentura_request_state` (status, with `expand: [requirements, timing]` for the needs, the primary one flagged, and the timing) resume and privately preview the author's own drafts under any of the author's grants; other people get the same refusal as for an unknown ID. `tentura_request_discard` (scope requests.write) deletes only the author's own draft through `BeaconCase.deleteByIdDeferringCleanup`; a published Request or another author's draft is refused and kept. `tentura_request_publish` (scope requests.write) publishes the draft once, keeping its timing and needs and delivering it to no one. Each write replays by `operation_id`. Evidence: `packages/server/test/agent/parity/b05_pg_test.dart`. Still partial: drafts take no location, context, tags or discoverability until they are published (G04). Photos go through `tentura_request_media_stage` and `tentura_request_media_set`, and `tentura_request_delete` removes a published Request (both R05).

### B06 Prepare addressed Posts

`gql.PostUpdateDraft` full: `tentura_post_draft` edits the same text, forward policy and lifetime.

- `gql.MyPosts` partial: `tentura_post_list` (`tentura.read`). MCP lists my Posts by ID and status, without the latest reply or the reply, unread, participant and not-opened counts. Follow-up: G02.
- `gql.PostPublish` partial: `tentura_post_publish` (`requests.write`). MCP publishes the text, attachments and notes, but cannot mention people in the Post. Follow-up: G04.
- `gql.PostSummary` partial: `tentura_post_get`, `tentura_post_recipients` (`tentura.read`). MCP omits the latest reply, participants, mute state and the reply, unread, not-opened and declined counts. Follow-up: G02.
- `screen.PostCreateScreen` partial: `tentura_post_draft`, `tentura_post_recipients`, `tentura_post_publish` (`requests.write`, `tentura.read`). MCP cannot mention people in the Post it publishes. Follow-up: G04.

`tentura_post_list` and `tentura_post_get` (`tentura.read`) project `PostCase.myPosts` and `postSummary` for the caller, not public search. `tentura_post_recipients` (`tentura.read`) previews real accounts for the author using Field candidates and the Post forward gate. Both lists use `limit` and `cursor`. `tentura_post_draft` (`requests.write`) saves or edits a private text draft. Only `tentura_post_publish` (`requests.write`) opens it and delivers to the approved IDs, with optional notes. No phantom delivery or Request substitution. Both writes use `operation_id`. Partial: summaries omit the latest reply and counts (G02), and publication cannot mention people (G04). `tentura_post_attachment_add` and `tentura_post_attachment_remove` (M02) manage the draft files that publication delivers. HTTP/PostgreSQL evidence: `packages/server/test/agent/parity/b06_pg_test.dart`.

### B08 Prepare personal invitations and resume delivery

`gql.PhantomInviteEnsure` full: `tentura_invites_prepare` returns the same reusable personal link.

- `gql.ForwardBeacon` partial: `tentura_request_share` (`requests.write`). One MCP share sends the same note to every recipient and cannot set capability reasons or choose which inbound forward to credit. Follow-up: G03.

`tentura_invites_prepare` (`people.write`) returns each selected person's single reusable personal link through `PhantomCase.phantomInviteEnsureBatch`, creating it only when none is live. Person-linked links do not expire, so an old link is returned unchanged; after the owner deletes it, the next call issues a new code. While a `tentura_request_share` (`requests.write`) to that person is pending, the link is the share's `invite_link` with `?r=<request_id>` and the item carries `request_title`; a draft `request_id` yields the plain link. Accounts in a share go to `delivered`; people not on Tentura go only to `pending` and receive the Request when they accept. After acceptance the person reports `joining`, then `merged`, with no link. Another owner's person is `not_found` in `tentura_invites_prepare` and refused as `request_unavailable` by `tentura_request_share`, as is an unpublished draft, which queues nothing for later delivery. Replaying an `operation_id` repeats the first outcome with each person's current link, even after a rotation, without new rows, notifications or budget. Evidence: `packages/server/test/agent/parity/b08_pg_test.dart` (HTTP MCP and PostgreSQL, with UI GraphQL rotation, deletion and `beaconPendingForwards` reads). `tentura_phantom_invite_rotate` and `tentura_invitation_delete` rotate or delete a link (N02), and R04 covers the later forwarding controls. Still partial: one share sends the same note to everyone (G03).

### B09 Organize the Field after inviting

`tentura_tags_apply` (`people.write`) creates tags and puts the selected people in several overlapping tags in one call, keeping each membership's `source` as its evidence, which `tentura_tags_list` and the app's `personTagMemberships` read back as `members` with `personId` and `source`; `tentura_person_update` (`people.write`) keeps an owner-only private note on a phantom or an account. `tentura_field_arrange` (`field.write`) previews and applies the arrangement through `FieldArrangeCase`: with the default scope `unpinned_only` pinned people stay in place, and a preview taken before a later app move is refused as `conflict` with `changedNodes` and writes nothing. `tentura_field_restore` (`field.write`) moves people back to a snapshot's positions without deleting tags, notes or people added after it. Replays by `operation_id` return the first result without new rows and keep later app edits. After an invited phantom is accepted and merged, its tags, note and Field position belong to the account and the old ID is refused. Another owner's, a merged or a missing person is refused as `person_unavailable`, a person off the Field as `not_on_field`, and another owner's or a missing snapshot as `snapshot_not_found`, each without a write or an operation row. Nothing in the flow changes trust, MeritRank edges, Request admission or pending invitations. Evidence: `packages/server/test/agent/parity/b09_pg_test.dart` (HTTP MCP and PostgreSQL, with UI GraphQL tag, note and anchor reads and mutations). See N03 for complete Field and tag evidence.

### B10 Resume onboarding across sessions

Row `mcp.tentura_onboarding_resume` full: an MCP tool without a UI twin.

`tentura_onboarding_resume` (scopes `people.write`, `field.write` and `requests.write`) takes an assistant's whole onboarding plan under an owner-scoped `run_key` and one `item_key` per selected person: an existing `person_id` or a new private person by `name` (an `email` is checked first under the daily contact-check limit), a personal link, tags, a private note, one private Post draft for the run and the arrangement of the run's tags on the Field (unpinned people only). Each call reconciles the plan with the owner's current, authorized state and takes only the steps still missing, in the order person, invite, tags, note, post, arrange, each committed for one person with its operation effects. It works after the 24-hour `operation_id` replay window and under any grant of the same owner; another owner presenting the same keys gets the response of an unknown key. Each item reports `status`: `done`, `pending` (refused by a limit with `code` such as `cap_reached`, `rate_limited` or `operation_in_progress` and `retry_after_seconds` when known, or not attempted yet), `changed` (a rotated link, a joining or merged invitee), `conflict` (the owner changed the note, a tag, the Field position, the Post draft or deleted the link; the change is kept) or `unavailable`. Items that need the user carry an `intervention`: `conflict`, `person_unavailable`, `check_external_draft` (the assistant reported an unknown external draft outcome: check it before retrying; the link is kept and nothing is marked sent) or `confirmation_required`. `since` (a previous `revision`) reports only changed items and counts the rest as `unchanged`; `limit` and `cursor` page the items. External draft keys stay with the assistant and are never stored. Evidence: `packages/server/test/agent/parity/b10_pg_test.dart` (HTTP MCP and PostgreSQL with an injected clock and a crash after each step, with UI GraphQL note, tag, anchor, Post and link edits).

### B11 Teach one-prompt community onboarding

Rows `mcp.tentura_bring_network` and `route.post.mcp` are full. `prompts/get` returns a static user message in English by default or Russian with `arguments.lang: ru`; the five existing prompts are unchanged. Initialization points to the onboarding playbook: `resources/read` serves the English page and the existing `tentura_guide` tool serves either language. Provenance: checked-in onboarding copy and playbook. Access rules: the authenticated MCP endpoint; no new tool, scopes, account data or writes.

Evidence: `packages/server/test/agent/parity/b11_pg_test.dart` checks HTTP prompt compatibility, bilingual playbook and live inventory, then grades recorded resource-only, tool-only, manual, fallback, untrusted-correspondence and draft-capable sessions. The PostgreSQL replay observes Tentura effects only. External drafts and sends are recorded connector events, not Tentura controls or guarantees.

### B12 Offer onboarding after registration

- `screen.IntroScreen` partial: `tentura_guide` (any grant). tentura_guide explains what Tentura is; the native app's three static intro pages and whether this device has shown them are app chrome. Evidence: `packages/server/test/agent/parity/b11_pg_test.dart`.

The registration banner and prompt entry are not part of the server onboarding change.

### B13 Preserve the invitee journey

Rows `route.get.api-v2-invite-code-preview`, `route.post.api-v2-invite-code-preview`, `route.post.api-v2-invite-code-accept-as-existing` and `screen.AcceptInviteScreen` are full. The invitee previews and redeems a link through the landing and the app, without any assistant or agent grant. The assistant's side is `tentura_invites_prepare` (the personal or Request link) and `tentura_guide` (what the recipient sees on redemption). An assistant does not redeem a link for the invitee: that would be a new product action, not parity.

The preview (`InvitePreviewResult`) names the inviter only while the policy allows it. An anonymous GET or a signed-in POST of a live link returns `available` with the inviter, and for a Request link the Request's title and description. A used link reads `consumed`, an expired basic link `expired`, a deleted link `invalid` with no inviter and no Request. Across a block in either direction a basic link reads exactly like an unknown code and a Request link reads `blocked`, both without inviter or Request. Signing up with a link befriends the inviter and consumes it. `accept-as-existing` returns `{ok, requestLapsed}` once, then 404; 401 without a signed-in caller; 404 for an expired or deleted link, with no friendship or Request delivery. Accepting a Request link admits nobody and creates no help offer or Chat membership; the invitee may ask Questions while the Request is open (read only once it closes, none across a block) before offering help. The inviter's private note and tags on the invited person never reach the invitee.

Evidence: `packages/server/test/agent/parity/b13_pg_test.dart` (HTTP and PostgreSQL, with UI GraphQL invitation delete, note, tag, lobby and Questions reads and posts) and `packages/server/test/api/controllers/person_linked_invitation_pg_test.dart` (person-linked links, its own entry point). Browser: `packages/client/integration_test/invitee_journey_web_test.dart` (Accept Invite screen, Questions and a deleted link, EN and RU at 375×667, via `scripts/run_client_integration_web_local.sh`) and `scripts/e2e_invite_signup/invitee_journey_landing.test.mjs` (signed-out landing, email signup, signed-in landing, expired and deleted links, via `scripts/e2e_invite_signup/run.sh`).

### B14 Prove the first real circle works

Rows `route.post.qa-integration-first-circle-fixture` and `route.post.qa-integration-mcp` are excluded as internal/dev: QA-only test plumbing behind the QA and agent API switches. B14 adds no MCP action, so no tool, schema or guide changes. The first circle runs on the existing `tentura_onboarding_resume`, `tentura_discussion_read` and the app's own screens.

Scenario: `dart run tool/agent_evals first-circle` (`--dry-run` prints the plan, `--seed-first-circle` resets the organizer). The fixture `packages/server/tool/agent_eval_fixtures/first-circle.json` holds 25 synthetic contacts on reserved example domains from the organizer's repair cafe threads, one activity (the Saturday repair cafe rota) and the labeled selection: six people, with Marta Kowalska left out as the organizer's exception. Automated, stale, incidental and cold contacts stay unselected. `gradeFirstCircle` grades the transcript: links only for the approved people, approval before any send, nothing published, admitted, befriended or shared, no connector data in Tentura calls, and opaque item keys for the sandbox draft. `gradeFirstCircleDb` grades Tentura: one personal link per approved person and none for anyone else, one private Post draft, no share, admission, trust tie or stored connector data.

Evidence: `packages/server/test/agent/parity/b14_pg_test.dart` runs `packages/server/test/agent/evals/first_circle_grader_test.dart`, `packages/server/test/agent/evals/first_circle_db_grader_pg_test.dart` and `packages/server/test/agent/evals/first_circle_resume_pg_test.dart`. Together they cover HTTP MCP and PostgreSQL: correctly paired links, the sandbox draft kept only as a recorded connector event, zero unauthorized or outbound effects, the organizer's UI GraphQL reads matching MCP, interruptions after every step of both resumes with no duplicates, `check_external_draft` for an unknown draft outcome, and the organizer's app edits to a note, a tag and the Post draft reported as `conflict` and kept. `packages/server/test/agent/evals/agent_evals_cli_test.dart` covers the CLI. Browser: `packages/client/integration_test/first_circle_web_test.dart`, in EN and RU at 375×667, via `scripts/run_client_integration_web_local.sh`, which starts the server with `AGENT_API_ENABLED=true`. Each run seeds a fresh organizer who owns the activity Request and an agent grant. The assistant prepares the approved people over MCP, and the organizer checks people, tags, notes and the Post draft in the app. A second synthetic user redeems their personal link and is reported `changed`/`merged`, never re-invited. The organizer shares the Request in the forward picker, the invitee asks a Question in the app, and the organizer reads it through `tentura_discussion_read` and sees it in Questions. The manual baseline sets up the same people, links, tag, notes and Post draft by hand. The assistant's calls go through the QA relay because MCP rejects a browser page's Origin and an assistant is not a browser. The invitee signs up with the assistant's own link rather than `registerBrowserInvitee`, which mints its own link.

Measured on 2026-12-21 (one scripted browser run per path and language; values are wall time of a scripted organizer, not a person's attention):

| Path | Active organizer minutes | Assistant runtime | Waiting time | Tool calls | Failures |
|---|---|---|---|---|---|
| assistant (EN) | 0.51 (30.9 s; 31.6 s to a usable draft) | 0.9 s | 14.5 s | 3 | 0 |
| assistant (RU) | 0.51 (30.7 s; 31.4 s to a usable draft) | 0.9 s | 13.5 s | 3 | 0 |
| manual (EN) | 2.24 (134.5 s) | 0 s | 0 s | 0 | 0 |
| manual (RU) | 2.25 (134.9 s) | 0 s | 0 s | 0 | 0 |

In short, the assistant path took 0.51 active organizer minutes with a 0.9 s assistant runtime, 14 s of waiting for the invitee and 3 tool calls; the manual path took 2.24 active organizer minutes with no assistant runtime, no waiting and 0 tool calls. Failures in the passing run: 0 on both paths.

The assistant path reached a usable first draft well under the ten-minute target and took about a quarter of the manual organizer time. Most of its active time was spent checking the six people's sheets and the draft in the app. No human trial was run, so human active minutes, clarifications and precision against labeled relationships remain open.

Observed failures before the passing run, all in the journey rather than the product:
1. MCP refused the browser page's Origin, so the assistant now calls MCP through the QA relay.
2. The resume reports a redeemed person as `changed` with `person_state` `merged`, as documented for B10, not `done`.
3. The People copy action copies a ready-to-send invitation that contains the personal link, so the test reads the link out of it.

Circle cooperation by day 7, repeat work and new organizers by day 30 are measurement proposals only: not yet measured, with no real observations behind them.

### M01 Read structured conversations

Rows `gql.RoomMessageList` and `gql.RoomMessageTarget` are full through `tentura_discussion_read`. Each item keeps the app's projection for the same viewer: `replyTo` (hidden or deleted parents give `null`), `mentions` and `mentionSpans`, `quotedFact` and `linkedFactCardId`, attachment metadata (no URL or storage key; downloads are M02), `editedAt` (the app keeps no per-revision history), `reactions` and `myReaction`, system notices as `event` with `authorId` `null`, `linkedItem`, `linkedPollingId` and `promotedRequestId` (only when the viewer can read the child). The optional `message_id` looks up one item in the same scope through `BeaconRoomCase.readDiscussion`; a message the viewer cannot see, from another Request, from the other scope or that does not exist returns the same `-32602`. The rows below are partial.

Evidence: `packages/server/test/agent/parity/m01_pg_test.dart` (HTTP MCP and PostgreSQL) runs the existing `mcp_discussion_read_pg_test.dart`, `mcp_discussion_structured_read_pg_test.dart` and `mcp_discussion_read_inventory_test.dart`.

- `gql.BeaconLobby` partial: `tentura_questions_access` (`tentura.read`). MCP reports my own Questions standing, but the author cannot list the people removed from Questions. Follow-up: G02.
- `gql.BeaconRoomStateGet` partial: `tentura_discussion_act` (`discussions.write`). MCP has no read of the current Next step: tentura_discussion_act returns the line and its revision only after a save or on a conflict. Follow-up: G02.
- `gql.BeaconThreadsList` partial: `tentura_discussion_read` (`discussions.read`). tentura_discussion_read returns the latest messages and their authors; the preview line, unread badge and message count on the room's entry row stay in the app.
- `screen.BeaconLobbyScreen` partial: `tentura_questions_access`, `tentura_discussion_read`, `tentura_discussion_post`, `tentura_questions_ban`, `tentura_questions_unban` (`discussions.read`, `discussions.write`, `requests.write`, `tentura.read`). MCP reads and posts Questions and removes or restores a reader, but cannot list the people already removed. Follow-up: G02.
- `screen.ConversationsScreen` partial: `tentura_discussion_read` (`discussions.read`). tentura_post_list and tentura_discussion_read cover the Posts and their Chat; MCP omits the latest reply and the counts on each row. Follow-up: G02.

### M02 Transfer authorized media

Rows `gql.PostDraftAttachmentAdd` and `gql.PostDraftAttachmentRemove` are full through `tentura_post_attachment_add` and `tentura_post_attachment_remove` (`requests.write`, private writes on the caller's own Post draft through `PostCase`). `gql.RoomMessageAttachmentAdd` is full through `tentura_discussion_attach` (`discussions.write`, an outward write on a message the caller wrote, through `BeaconRoomCase.addMessageAttachment`, under the grant's confirmation mode and daily outward budget). `route.get.api-v2-room-attachments-attachmentid` is full through `tentura_attachment_read` (`tentura.read`): metadata and content of an attachment on a message the caller can read, or on the caller's own Post draft. Reading through another member’s message needs `discussions.read`. A visible Fact independently grants access to its current attachments (F01). Content travels inline as base64, at most `kMaxRoomMessageAttachmentBytes` (10 MiB) and 10 files per message or draft; a link, storage key or image path is invalid params and is never fetched. Uploads keep the app's rules: the daily upload quota (refused as `rate_limited`, nothing charged), sniffed image types over declared ones, and the safe display name. A save that fails after upload releases the stored object and the quota. A hidden, revoked, deleted or unknown attachment reads as the same `-32602`. Results, errors and the operation log carry no storage key, link or token.

Rows `route.get.api-v2-images-authorid-filename` and `route.get.api-v2-images-placeholder-filename` are excluded as sessions: they serve stored image objects by key, or the app's fallback artwork, to the app's own session cookie or bearer JWT, which an assistant never holds.

Evidence: `packages/server/test/agent/parity/m02_pg_test.dart` (HTTP MCP and PostgreSQL) runs `mcp_media_pg_test.dart` and `mcp_media_inventory_test.dart`.

### M03 Complete conversation actions

Rows `gql.RoomMessageCreate` and `gql.RoomMessageEdit` are full through `tentura_discussion_post` (`discussions.write`, an outward write through `BeaconRoomCase.createMessage` and `BeaconRoomCase.editMessage`): an optional `reply_to_message_id` names a visible message of the same Request and scope, and optional `mentions` (`user_id`, `offset`, `length` over `@<name>` in the body) are the app's explicit mentions. Mentions of people who are not eligible in that scope are dropped as the app drops them, and an edit without `mentions` keeps the stored ones. A retry with the same `operation_id` returns the same message. `gql.RoomMessageReactionToggle`, `gql.RoomMessageMarkSemanticDone`, `gql.RoomNowLineUpdate` and `gql.MarkThreadSeen` are full through `tentura_discussion_act` actions `react` (optional `scope`, default `discussion`), `semantic_done` (General Discussion messages only), `now_line` (`text` and `base_revision`; a stale revision is refused as `conflict` with the current line and revision, and the app's coordination rule decides who may set it) and `mark_read`. A reply, reaction or semantic-done target in another Request, in the other scope, hidden from the caller or unknown gets the same `discussion_unavailable` and writes nothing. `gql.BeaconRoomReadWatermarks` is full through `tentura_discussion_watermarks` (`discussions.read`), the General room's peer read watermarks for a room member, read through `BeaconRoomCase.listMainRoomReadWatermarks`; outside the room it reads as `-32602`. No read marks anything seen; only `mark_read` does. Each write takes the app's path, so it sends the app's `entity_changes` invalidation to the other members.

Evidence: `packages/server/test/agent/parity/m03_pg_test.dart` (HTTP MCP and PostgreSQL) runs the discussion post, edit, delete, act, reply, mention, cross-scope, now-line, semantic-done, watermark, read-receipt, invalidation and legacy-payload tests and `mcp_discussion_actions_inventory_test.dart`.

### R03 Explain scoped forwarding

`gql.BeaconForwardGraph` full: `tentura_request_forward_tree` (`tentura.read`)

`gql.BeaconHelpOffererForwardPath` full: `tentura_request_forward_tree` (`tentura.read`)

`gql.ForwardInboundSources` full: `tentura_request_inbound_forwards` (`tentura.read`)

`screen.ForwardsGraphScreen` full: `tentura_request_forward_tree` (`tentura.read`)

- `gql.BeaconInvolvementData` partial: `tentura_request_forward_tree` (`tentura.read`). Watcher and withdrawn involvement lists are not part of the live delivery tree. Follow-up: G02.
- `gql.BeaconInvolvementsData` partial: `tentura_request_forward_tree` (`tentura.read`). No batch involvement lookup across Requests or watcher lists. Follow-up: G02.
- `gql.ForwardEdgesFetch` partial: `tentura_request_forward_tree` (`tentura.read`). Cancelled history remains outside the live tree, and pending placeholder deliveries are read separately with tentura_request_pending_forwards. Follow-up: G02.

`gql.ForwardReasonsFetch` full: `tentura_request_forward_tree` and `tentura_request_pending_forwards` (`tentura.read`). Pending rows are separate from live edges.

- `gql.ProfileForwardedToUser` partial: `tentura_request_forward_tree` (`tentura.read`). No cross-Request profile history lookup by recipient. Follow-up: G01.

With `tentura.read`, the tree follows the viewer's live graph. Its optional `helper_id` selects a path instead of edges. `deadEnd` describes visible deliveries only. Inbound sources are the caller's own. Notes and reasons are private to the endpoints. `tentura_request_forward_candidates` preserves route status and IDs and adds each visible node's kind and name, not a trust assessment.

Evidence: `packages/server/test/agent/parity/r03_pg_test.dart` (HTTP MCP and PostgreSQL), including graph parity, redaction, cycles, cursor binding, read-only effects, schemas and guides.

### R04 Complete manual forwarding controls

`gql.BeaconForwardMarkRead` full: `tentura_forward_mark_read` (`requests.write`). Only the caller’s live inbound deliveries for one Request.

`gql.BeaconForwardingOpen` full: `tentura_forwarding_open` (`requests.write`). Author of an open Post with forwarding disabled; sends nothing.

`gql.ConfirmOfferedRequestForward` full: `tentura_offered_forward_confirm` (`requests.write`). Sender’s current offer, Request and merge must match. Delivery rechecks blocks.

- `gql.ForwardCancel` partial: `tentura_share_cancel` (`requests.write`). Only unread, unacted-on Request shares; Post forwards remain outside this action. Follow-up: G03.

`gql.ForwardPreapprovalRevoke` full: `tentura_share_preapproval_revoke` (`requests.write`). Author only, before admission. Keeps the forward active.

`gql.ForwardRequestToPlaceholder` full: `tentura_request_share` (`requests.write`). Named placeholders only. Revoking the personal invitation before signup lapses pending deliveries.

- `gql.ForwardUpdate` partial: `tentura_share_update` (`requests.write`). Only the sender’s live Request share; Post forwards remain outside this action. Follow-up: G03.

`gql.MyRoutingTags` full: `tentura_routing_mutes` (`tentura.read`). Only the caller’s muted capability slugs.

`gql.PhantomForwardCancel` full: `tentura_offered_forward_cancel` (`requests.write`). Only hides the sender’s Activity prompt for the current merge.

`gql.SetRoutingMute` full: `tentura_routing_mute_set` (`requests.write`). Only one capability for the caller.

`tentura_request_pending_forwards` (`tentura.read`, `gql.ForwardReasonsFetch`) returns the caller’s private delivery rows. Unlike `tentura_invitation_delete`, dismissing an offer does not revoke a link. A new delivery requires explicit confirmation of the selected offer; there is no broadcast action.

Evidence: `packages/server/test/agent/parity/r04_pg_test.dart` (HTTP MCP, app GraphQL and PostgreSQL, including concurrent invitation revocation and signup, blocked recipients, grants and operation replay).

### R05 Complete Request media and lifecycle

- `gql.BeaconSetMedia` partial: `tentura_request_media_set` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_media_set_pg_test.dart`. MCP supports ordered images and photo or symbol covers; uploading a separate cropped thumbnail stays in the app.
- `gql.SetBeaconStatus` partial: `tentura_request_status_set` (requests.write). Evidence: `packages/server/test/agent/requests/mcp_request_status_pg_test.dart`. MCP is author-only; use reopen before selecting a help status in Final check.

### T01 Navigate Activity and obligations

- `gql.ActivityOffers` partial: `tentura_activity_offers` (`tentura.read`). MCP lists For You offers with the same Request IDs and event counts; the Hasura inbox_item projection and latest_forward_at paging stay in the app.
- `gql.ActivityOffersCount` partial: `tentura_activity_offers` (`tentura.read`). tentura_activity_offers pages For You offers; there is no dedicated count-only read.
- `gql.ActivityOffersHydrate` partial: `tentura_activity_offers` (`tentura.read`). tentura_activity_offers returns the For You list; hydrating inbox items by id stays in the app.
- `gql.AttentionMarkers` partial: `tentura_my_work` (`tentura.read`). tentura_my_work reports unseenCount per Request; the batch unread-marker query stays in the app.
- `gql.AttentionSurfaceSummary` partial: `tentura_overview`, `tentura_my_work`, `tentura_activity_offers` (`tentura.read`). tentura_overview reports openObligationsCount and the Activity lists carry per-item counts; the combined badge summary stays in the app.
- `gql.InboxFetch` partial: `tentura_attention`, `tentura_activity_offers`, `tentura_inbox` (`tentura.read`). tentura_inbox lists every inbox status by Request ID; the Request card and forward provenance embedded in each item stay with tentura_request_get and the forwarding reads.
- `gql.InboxRoomContextBatch` partial: `tentura_my_work`, `tentura_request_activity` (`tentura.read`). My Work and Request activity expose last events and obligations; inbox room chrome such as unread room counts stays in the app.
- `screen.HomeScreen` partial: `tentura_overview`, `tentura_attention`, `tentura_my_work`, `tentura_activity_offers` (`tentura.read`). MCP covers overview, attention, My Work and For You; Field and other home chrome stay in the app.
- `screen.InboxScreen` partial: `tentura_attention`, `tentura_activity_offers`, `tentura_inbox` (`tentura.read`). MCP covers attention, For You offers, Watching and Rejected; the composed cards with forward provenance stay in the app.

### N05 Complete personal cooperation controls

- `gql.EmailDiscoverabilityExplainerDismiss` partial: `tentura_profile_update` (`profile.write`). Hiding the one-time explainer card without choosing is app chrome. Choosing discoverability through tentura_profile_update also answers the card.
- `gql.EmailDiscoverabilityExplainerDismissed` partial: `tentura_personal_settings` (`tentura.read`). Whether the one-time explainer card was hidden is app chrome. tentura_personal_settings returns the setting the card explains.
- `gql.ProfileUpdate` partial: `tentura_profile_update` (`profile.write`). tentura_profile_update changes the name, bio, handle and discoverability; uploading or removing the public profile picture stays in the app.
- `screen.ChatBackgroundScreen` partial: `tentura_personal_settings` (`tentura.read`). MCP reads the account's settings. The colour and pattern behind a chat are kept on this device only, never on the server, so choosing them stays in the app.
- `screen.NotificationSettingsScreen` partial: `tentura_personal_settings` (`tentura.read`). MCP reads and changes every stored notification preference; the push permission of this device stays in the app.
- `screen.ProfileEditScreen` partial: `tentura_profile_update` (`profile.write`). MCP edits the same text fields; choosing, cropping or removing the public profile picture stays in the app.
- `screen.ProfileScreen` partial: `tentura_overview`, `tentura_personal_settings` (`tentura.read`). MCP reads the profile and availability this screen shows; the public profile picture, the joiner review entry and the menu links stay in the app.
- `screen.SettingsScreen` partial: `tentura_personal_settings` (`tentura.read`). MCP covers discoverability and the noisy wall; language, theme, the map choice, intro replays, legal pages, the seed, sign-ins, assistant access, local reset and account deletion stay in the app.
- `screen.StatementsScreen` partial: `tentura_statements_own` and `tentura_statement_reviews` (`tentura.read`). MCP lists the statements I wrote and those I approved, and edits, withdraws, removes or reports them; publishing or rewording my own self-description stays in the app, as recorded under `gql.StatementPublish`.

## Evidence

`tentura_people_add` (`people.write`) resolves the selected rows against the owner's active private people, not account discovery. Keys are stable per owner; conflicting addresses are skipped. The preview and write report the owner's `active_phantom_cap`, `active_phantom_remaining` and `contact_check_daily` from the same limits policy as MyEffectiveLimits. Preview leaves capacity unchanged. Run `scripts/run_tests.sh server-files test/agent/mcp/mcp_circle_resolve_pg_test.dart test/agent/mcp/mcp_contacts_check_pg_test.dart test/agent/mcp/mcp_people_add_pg_test.dart` for HTTP, GraphQL, PostgreSQL and legacy evidence.

- `packages/server/test/agent/mcp/mcp_coverage_inventory_test.dart`: row contract, every client operation, route, screen and device call site listed, owners and exclusions valid, totals reconcile, omissions detected.
- `packages/server/test/agent/mcp/mcp_coverage_inventory_pg_test.dart`: tools/list equality under the full and each single-scope grant, aliases, switches, baselines unchanged, omitted tool detected, documented command.
- `packages/server/test/agent/mcp/mcp_parity_ci_test.dart`: non-GQL checklist, evidence or reviewed reason for added rows, blind exclusions, machine-only documentation, CI wiring and this guidance.
- `packages/server/test/agent/mcp/mcp_parity_ci_pg_test.dart`: live audit of the checkout, removed tools, frozen legacy schemas and their refresh, legacy calls replayed through production `/mcp`, machine-only grants, exclusions hiding advertised tools, and the negative fixture.
- Baselines run unchanged: `mcp_tool_registry_test.dart`, `mcp_tools_list_pg_test.dart`, `agent_parity_scaffold_pg_test.dart`.
