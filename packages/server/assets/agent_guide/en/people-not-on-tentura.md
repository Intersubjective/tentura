# People not on Tentura yet

Review a deduplicated contact selection with the user before adding anyone. Add only the people they confirm. Each entry starts as a private person on the user's Field, subject to the user's limits. Keep contact details, notes, and labels private. Share an entry or a tie only when the user has chosen to make it visible.

Prepare personal invite links for the people the user selects. The user sends the invitations through their own channels. An invite can link the Field entry to a new or existing Tentura account when the recipient accepts. The recipient can then appear as a person on Tentura. Use the invite status to distinguish preparation from acceptance.

## Check selected people

Use `tentura_contacts_check` with `contacts` containing an email and an opaque `client_key` for each selected person. Match the returned key to the original row, not to a name. The older `emails` array still works without keys. `on_tentura` means a discoverable match, not proof of identity. `not_found` can mean a hidden account. `unknown` can mean the daily quota ran out; retry later. Neither proves absence.

## Preview private additions

Use `tentura_people_add` with a stable `client_key` per person for this owner. Reuse it across operations, even after an edit. Set `dry_run: true` to preview without saving or consuming the operation ID. Review `created` (new, no ID yet) and `existing` (already saved). To save the approved rows, omit `dry_run` and use the same `operation_id`. Retry a write with its original ID and unchanged rows.

Skip `changed_email` (the saved addresses differ) and `shared_address` (different keys claim an address). Ask the user to verify the addresses; never merge people or infer trust.

Check `limits`: `active_phantom_cap` is the maximum active private people, `active_phantom_remaining` is the number of slots left now (preview takes none), and `contact_check_daily` is the daily contact check allowance. For `cap_reached`, defer refused rows until slots free up; do not retry already saved rows as new people.
