# People not on Tentura yet

Review a deduplicated contact selection with the user before adding anyone. Add only the people they confirm. Each entry starts as a private person on the user's Field, subject to the user's limits. Keep contact details, notes, and labels private. Share an entry or a tie only when the user has chosen to make it visible.

Prepare personal invite links for the people the user selects. The user sends the invitations through their own channels. An invite can link the Field entry to a new or existing Tentura account when the recipient accepts. The recipient can then appear as a person on Tentura. Use the invite status to distinguish preparation from acceptance.

## Check selected people

Use `tentura_contacts_check` with `contacts` containing an email and an opaque `client_key` for each selected person. Match the returned key to the original row, not to a name. The older `emails` array still works without keys. `on_tentura` means a discoverable match, not proof of identity. `not_found` can mean a hidden account. `unknown` can mean the daily quota ran out; retry later. Neither proves absence.

## Preview private additions

Use `tentura_people_add` with a stable `client_key` per person for this owner. Reuse it across operations, even after an edit. Set `dry_run: true` to preview without saving or consuming the operation ID. Review `created` (new, no ID yet) and `existing` (already saved). To save the approved rows, omit `dry_run` and use the same `operation_id`. Retry a write with its original ID and unchanged rows.

Skip `changed_email` (the saved addresses differ) and `shared_address` (different keys claim an address). Ask the user to verify the addresses; never merge people or infer trust.

Check `limits`: `active_phantom_cap` is the maximum active private people, `active_phantom_remaining` is the number of slots left now (preview takes none), and `contact_check_daily` is the daily contact check allowance. For `cap_reached`, defer refused rows until slots free up; do not retry already saved rows as new people.

## Prepare personal links

Use `tentura_invites_prepare` with the selected `person_ids`. Each person has one reusable personal link; the call creates it only when none exists (`created: true`). Links for people do not expire. If the user deletes a link, the next call returns a new one. Nothing is sent: hand each link only to the person it belongs to.

When `tentura_request_share` puts a person in `pending`, its `invite_link` adds `?r=<request_id>` to that person's link. While the share is pending, `tentura_invites_prepare` returns the same link with the Request title, so send one link, not two. People with an account go to `delivered` instead. A draft cannot be shared and queues nothing; publish it first.

After the person accepts the link, `tentura_invites_prepare` reports `joining` while the account is being linked and then `merged`, with no link. A pending Request reaches the new account. `not_found` covers an unknown ID and another user's person. Retry with the same operation_id to repeat the first outcome without new effects; it returns the current link, even if the user rotated it since.

What the recipient sees: the link opens a page that names the user as the inviter and, for a Request link, shows the Request. They sign up or accept in the browser and the app without any assistant or AI. Accepting never admits them to a Request or offers help for them; on an open Request they may ask Questions before deciding whether to help. The user's private note and tags on the person are never shown to them. A deleted link only says that the invite is unavailable.

## Resume an onboarding run

Use `tentura_onboarding_resume` to carry out an approved onboarding plan and to resume it in another session, also after 24 hours. Pass the same `run_key` and one stable `item_key` per selected person, with an existing `person_id` or a `name` (and optional `email`) for a new private person, plus `invite`, `tags`, a private `note`, one private `post` draft and `arrange`. Each call compares the plan with the user's current state and does only what is still missing. It never repeats a step or overwrites the user's edits. Pass a previous `revision` as `since` to get only the people whose state changed; the rest are counted in `unchanged`. Page long runs with `limit` and `cursor`.

Each item has a `status`. `done` means every planned step is in place. `pending` means a limit refused it (`code` such as `cap_reached`, `rate_limited` or `operation_in_progress`; retry after `retry_after_seconds` when given) or it was not attempted yet. `changed` means the link was rotated or the person is `joining` or `merged`. `conflict` means the user changed the note, a tag, the Field position or the Post draft, or deleted the link; their change is kept. `unavailable` covers an unknown, deleted or other user's person. When an item carries an `intervention`, ask the user before going on: `conflict`, `person_unavailable`, `check_external_draft` or `confirmation_required`.

Keep your own connector's draft IDs and channel addresses with you. If you cannot tell whether an external draft for a person was created, pass `external_draft` with `outcome: unknown`: the item returns the `check_external_draft` intervention. Check first whether the draft exists before retrying, or ask the user. Tentura keeps the link, does not mark the invitation sent and stores nothing of the external draft. Ask the user before sending invitations.

## Manage invitations and map entries

Read with `tentura.read`; write with `people.write` and a stable `operation_id`. Ask the user before connecting, sharing or deleting anything. Never infer identity, trust or skills from correspondence.

- `tentura_invitation_create`: prepare an ordinary invitation with `addressee_name`. It sends nothing.
- `tentura_invitation_get`: check your pending invitation by `id` and its `expires_at`.
- `tentura_invitations_list`: page through live invitations and check `ttl_hours` for ordinary invitations.
- `tentura_invitation_update`: rename the addressee of your pending ordinary invitation.
- `tentura_invitation_delete`: revoke the selected invitation. Its link stops working.
- `tentura_invitation_accept`: accept as the recipient only with approval. This connects the accounts.
- `tentura_invites_prepare`: reuse the current personal link for each selected person.
- `tentura_phantom_invite_rotate`: replace a personal link. The old code becomes unusable immediately.
- `tentura_invite_prompt_states`: check prompts for the specified `subject_ids`.
- `tentura_invite_seed_prompt_answer`: record only the routing tags explicitly selected by the user. Omit `slugs` to mark the prompt answered without changing an existing attestation. Send `[]` to withdraw it.
- `tentura_invite_seed_prompt_skip`: close the prompt without attesting to anything.
- `tentura_person_update`: edit your own entry, not another owner's shared record.
- `tentura_person_remove`: delete your own selected entry.
- `tentura_ties_set`: add or remove a private tie; it is not a trust vote.
- `tentura_phantom_link`: propose a match with an account in your Field. The recipient decides.
- `tentura_joiner_review`: review map owners and proposals addressed to you.
- `tentura_joiner_review_acknowledge`: dismiss the reviewed proposals without confirming a match.
- `tentura_phantom_link_proposal_answer`: use `confirm` for “That's me” or `decline` for “Not me”.
- `tentura_phantom_unmerge`: restore your placeholder or withdraw a pending proposal.
- `tentura_phantom_link_proposal_remove_me`: destructive; remove yourself from other people's maps only at your request.
- `tentura_phantom_hint_dismiss`: dismiss a suggested match without linking.
- `tentura_phantom_add_to_my_map`: copy only the shared display name to a new private entry.
- `tentura_phantom_invite_from_shared`: copy the name and prepare a personal link for that copy.
- `tentura_phantom_hide`: hide a shared entry only on your own map.
- `tentura_phantom_hidden_entries`: list shared entries you have hidden.
- `tentura_phantom_unhide`: restore a hidden entry to view.
- `tentura_phantom_request_removal`: ask the owner to remove an entry; do not repeat the request.

### If the action is refused

- `phantom_unavailable`: refresh the map; the entry is no longer available for this action.
- `phantom_joining`: wait for the person to finish joining before proposing a match.
- `tie_unavailable`: reload your ties. Never guess a replacement ID.
- `not_found`: stop. The item may be private, absent or already settled.
- `expired`: ask the issuer for a fresh invitation.
- `conflict`: review the current state and ask the user to resolve the conflict.
- `confirmation_required`: show the exact effect and wait for explicit approval before confirming the unchanged operation.
