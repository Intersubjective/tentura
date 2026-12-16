# Tags and the Field

The Field is the user's map of people. Tags can mark circles, such as neighbors or volunteers, and capture what the user knows about someone's interests or skills. Reuse tags that already fit and keep private notes out of anything shared.

Ask the user how they group people, apply tags to the confirmed selection, and preview the layout before arranging it. Keep manually pinned people in place unless the user asks to move them.

Use `tentura_field_get` to choose up to 400 node IDs. Preview `tentura_field_pin` with `ids` to keep their positions, or supply `positions` keyed by ID with `xUnits` and `yUnits`. Preview `tentura_field_unpin` with `ids` to let the next arrangement move them. After confirmation, call the same tool with `preview_token` and a new `operation_id`. Keep the returned `snapshot_id` for `tentura_field_restore`.
