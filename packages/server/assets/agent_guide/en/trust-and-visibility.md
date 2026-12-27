# Trust and visibility

Connections express who you know. Visibility between people is mutual where Tentura makes them visible to each other. Reach depends on the network and can change as connections change. Use the people the app shows as eligible for a particular action.

Forwarding lets someone see the Request and decide whether to offer help. Admission to the discussion is a separate decision. Connect only to a person the user has chosen and can already see. An email match alone never authorizes a connection.

With `trust.write`, `tentura_connect` records that the user trusts one person they chose and can already see. Example: `{"person_id": "U0a1b2c3d4e5f", "operation_id": "connect-1"}`. `tentura_disconnect` takes that trust back and may change whom each of them can see or reach. Explain this and ask first. Example: `{"person_id": "U0a1b2c3d4e5f", "operation_id": "disconnect-1"}`. If the server returns `confirmation_required`, ask the user, then repeat the same arguments with `confirm: true`.

## Check reach and shared work

Use `tentura_person_explain_reachability` with `person_id` to check whether a person is reachable for forwarding. `reasons` can show mutual visibility, shared active Requests and up to 20 visible mutual connections. `n` counts only the IDs shown. This is not permission to forward a particular Request or evidence of trust.

Use `tentura_people_context` with `person_ids` (1–100 IDs) for the viewer’s vote (`myVote`), personal `help_tags`, and up to 20 shared active Requests (`sharedRequests` with titles, `sharedContexts` with IDs). Results follow the first occurrence of each ID. A `status` of `unavailable` or a `person_unavailable` refusal does not establish whether the person exists or why they cannot be seen.

## Help tags

In `tentura_person_get`, `help_tags` gives your personal view of how someone can help, not a public rating. Each tag’s `tier` and `explanation` tell you where it came from. Results come before forwarding choices:

- `ownOutcome` (`own_experience`): You confirmed this person’s help on a Request.
- `networkOutcome` (`network_results`): Someone in your network confirmed this person’s help on a Request.
- `ownRouting` (`you_forwarded`): You forwarded a Request to this person for this kind of help.
- `networkSeed` (`network_picked`): Someone in your network picked this person for this kind of help.

Use `tentura_person_tag_evidence` with `person_id` and `tag` to see who confirmed the help, forwarded a Request or picked the person, when, and on which Request. Your access determines what you see: a hidden person appears as “someone in your network” and a hidden Request as “a Request you cannot see”. Pass `nextCursor` as `cursor` for the next page, until `nextCursor` is null.

## Summarize my network

These reads need `tentura.read`. Use `tentura_network_statistics` for current account and explicit trust counts as of `asOf`. Private contacts without an account do not count. `joinedByMyInvitation` counts visible direct registrations, not invitations sent.

- `tentura_invite_genealogy` follows your inviters. Pass `person_id` to compare two chains and find the nearest common inviter. The end reason (`reason` for your chain, `targetReason` for theirs) is `no_recorded_inviter` for a visible root or `person_unavailable` for an unnamed root. An unnamed step hides both adjacent dates, not the visible inviters above it. `tentura_invite_genealogy_children` lists visible direct invitees of `person_id` (default: you), oldest account first.
- `tentura_person_relationships` takes `person_id` and shows both explicit directions, mutual friends and a visible path. A path is not a trust mark. `tentura_person_mutual_trust` lists only visible accounts with explicit marks both ways with that person.
- `tentura_request_member_webs` takes `request_id`. Content readers see admitted helpers; only readers of involvement also see forward recipients.
- `tentura_network_changes` lists visible direct joins, newest first. Give UTC timestamps: `since` inclusive and `until` exclusive (default: now). Past trust changes are not recorded. Neither previous totals nor removals are available. Never infer a removal or its cause from changing visibility.

For lists, pass `limit` (1–100, default 50) and reuse `nextCursor` as `cursor` with the same selection and grant until it is null.

## My settings

Read the user's own name, bio, handle, discoverability, availability, automatic quiet for forwards and notification preferences with `tentura_personal_settings` (`tentura.read`). For each change below use a new `operation_id` and reuse it only for an identical retry. None of these settings adds or removes a trust mark.

Other people notice discoverability and availability, so ask the user before changing either:

- `tentura_profile_update` (`profile.write`) with `discoverability` decides whether people who already have the user's email can find them on Tentura.
- `tentura_availability_set` (`profile.write`) takes an `action`. `set_limited` with `is_limited` asks people to send only important Requests. `pause` with `resume_on` (YYYY-MM-DD, from tomorrow to 90 days ahead in UTC) stops new Requests until that date. `resume` ends the pause and keeps the limited mark.

The next two are private to the user:

- `tentura_notification_preferences_set` (`profile.write`) changes only the fields you pass. An empty list turns off every category of that channel. Quiet hours are minutes after midnight (0–1439) at `tz_offset_minutes` from UTC. Use `clear_quiet_hours: true` or `clear_snooze: true` to remove them. Set `statement_review_digest: true` to opt in to a generic summary of new outstanding statement reviews at most once a week in a daily or weekly email digest. It defaults to false. `email_digest: "off"` also stops it. In the app, the user changes this in Notification settings under Email digest. Read `notifications.statementReviewDigest` in `tentura_personal_settings`.
- `tentura_noisy_wall_set` (`trust.write`) with `enabled` on lets Tentura automatically make forwards quiet from people whose forwards the user keeps leaving unanswered, only in the user's own view. It is off until the user turns it on. Nobody is notified.

## Blocked people

Before blocking, preview the result with `tentura_block_preview` (`tentura.read`) and `person_id`. `openCommitmentCount` counts open commitments that blocking does not cancel, and `willWithdrawEdge` says whether the user's vouch stops counting. With `cascade: true`, `cascadeCandidateCount` counts people invited through that person who would be hidden too; `cascadeCapped` means there are at least that many. Tell the user, ask for their decision, then call `tentura_block` (`trust.write`) with the same `person_id` and `cascade`.

`tentura_blocks_list` shows the people the user blocked directly. `tentura_block_inherited` with `origin_id` shows who is blocked because of one of them (both `tentura.read`, with `limit` and `cursor`). `tentura_unblock` on that person also unblocks everyone in their inherited list. To keep one of those people blocked, ask the user and call `tentura_block_promote` (`trust.write`) with their `person_id` first.

## Statements about people

A statement is a short text that one person writes about another. It appears on the other person's profile only after they approve that exact wording. Approval of a statement happens in Tentura: the person opens the link and answers there themselves. You have no tool for it, and `confirm: true` never stands for their consent. A self-description is also written and changed only in the app.

Reading needs `tentura.read`:

- `tentura_statements_own` lists the user's own statements with their IDs and submission times. It does not say whether the other person has seen or answered them.
- `tentura_statement_reviews` lists statements about the user, or one with `revision_id`. Without a `decision` it still waits for an answer. Show the wording and give the user its `link`, which opens Activity.
- `tentura_person_statements` with `person_id` shows the statements on a profile that the user can see.
- `tentura_statement_response` with `revision_id` reads the private note that came back with an answer to the user's own statement. Only the user sees it, so do not repeat it to anyone.
- `tentura_statement_shared_requests` with `subject_id` lists the Requests that a statement about this person may link to.

Every change needs `people.write`, a new `operation_id` and the user's agreement to the exact text. After `confirmation_required`, ask the user and repeat the same arguments with `confirm: true`.

- `tentura_statement_submit` takes `subject_id`, `text` and an optional `request_id`. The receipt looks the same whether or not the person can be reached. Do not guess from it.
- `tentura_statement_edit` takes `statement_id`, the current `base_revision_id`, the whole new `text` and the `request_id` to keep; without it the link is removed. The old wording leaves the profile until the person approves the new one.
- `tentura_statement_withdraw` with `statement_id` takes the user's own statement back everywhere.
- `tentura_statement_remove` with `revision_id` takes an approved statement about the user off their profile.
- `tentura_statement_report` sends a statement (`kind: "statement"`) or a return note (`kind: "response"`) to the moderators.

A person can send up to 10 statements a day, counting the app, and up to 3 in 30 days about the same person, at least 7 days apart. `rate_limited` without a number of seconds means one of these limits.

After a Request is finished, Activity may show a “Give feedback” card. Take its `id` from `tentura_attention` as `card_id`. `tentura_feedback_prompt` lists the people the user may write about and whom they have already written about. `tentura_feedback_prompt_later` hides the card for three days, and `tentura_feedback_prompt_dismiss` puts it away for good. Each returns an `action_id`; pass it to `tentura_feedback_prompt_undo` within 10 seconds to bring the card back. `undone: false` means it was too late. These three need `tentura.read` and an `operation_id`, and nobody is notified.
