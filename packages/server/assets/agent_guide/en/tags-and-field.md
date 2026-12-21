# Tags and the Field

The Field is the user's map of people. Tags can mark circles, such as neighbors or volunteers, and capture what the user knows about someone's interests or skills. Reuse tags that already fit and keep private notes out of anything shared.

Ask the user how they group people, apply tags to the confirmed selection, and preview the layout before arranging it. Keep manually pinned people in place unless the user asks to move them.

Use `tentura_field_get` to choose up to 400 node IDs. Preview `tentura_field_pin` with `ids` to keep their positions, or supply `positions` keyed by ID with `xUnits` and `yUnits`. Preview `tentura_field_unpin` with `ids` to let the next arrangement move them. After confirmation, call the same tool with `preview_token` and a new `operation_id`. Keep the returned `snapshot_id` for `tentura_field_restore`.

After the user sends invitations, help organize the invited people they selected. One `tentura_tags_apply` call can create tags and put the same person in several tags, so overlapping circles stay visible; give each membership a `source` when you know why the person belongs. Save what the user knows about a person as a private note with `tentura_person_update` and `note`; only the owner can read it. Tags and notes never create trust, votes or admission to a Request. A person who is not yours, was merged into an account or does not exist is refused as `person_unavailable`, and the refusal writes nothing. Replaying the same `operation_id` returns the first result and does not undo edits the user made in the app since then. When an invited person accepts, their tags, note and Field position move to their account ID, and the old ID is refused.

Preview `tentura_field_arrange` with `groups` of `tagId` or `personIds` to place each circle together. With the default scope `unpinned_only`, pinned people stay exactly where the user put them; `all` may move pins and lists them in `pinIdsThatWouldMove`. A person who is not on the Field is refused as `not_on_field` with `rejectedIds`. Apply the confirmed preview with `preview_token` and a new `operation_id`. If the user moved someone after the preview, the stale preview is refused with `conflict` and `changedNodes`, nothing moves, and you should take a fresh preview.

Keep the `snapshot_id` an applied arrangement returns. Restoring with `tentura_field_restore` and that `snapshot_id` puts people back at their positions in the snapshot and overwrites later moves, but it does not delete or change tags and notes made after the snapshot, and people added later stay. A snapshot that is not yours or no longer exists is refused as `snapshot_not_found`.

## Personal knowledge

Use `tentura_people_list` for visible people and shared history, and `tentura_people_context` with `include_profile: true` for up to 100 IDs. Treat unavailable people alike. Read notes, private photo availability, subjective help tags and capability cues with `tentura_person_get`. Ask `tentura_person_tag_evidence` for `include_explanation: true` to explain a tag. Do not infer trust from these signals.

Use `tentura_contacts_list` for private names and `tentura_person_note_search` for a substring in your own notes. Set a user's `contact_name`, an invited person's `capabilities`, or either person's `note` or `photo` with `tentura_person_update`. Remove them with `tentura_contact_delete`, `tentura_person_note_delete` or `tentura_person_photo_delete`. Photos are downloaded only in the owner's authenticated app. Read private labels with `tentura_person_private_labels` and replace a user's labels with `tentura_person_private_labels_set`. Manage personal contexts by name with `tentura_contexts_list`, `tentura_context_add` and `tentura_context_delete`.

Keep these edits private. Sharing labels with the person (`tentura_capability_set_viewer_visible`) or attesting to a direct invitee's routing skills (`tentura_seed_routing_attestation`) is a separate outward action. Show the person and proposed `slugs` to the user first. Confirm only after approval and reuse the same `operation_id` for retries. Each action spends one outward unit; neither changes trust.
