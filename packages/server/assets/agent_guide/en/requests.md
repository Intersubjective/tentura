# Requests

Start with a private draft. Describe the outcome, the help needed, and any timing or location constraints. Show the draft to the author for approval before publishing, then confirm who should receive it before sharing.

Before you start a new draft, search for existing work with `tentura_request_search`. Pass a few words in `query`, and narrow the results with `status` (for example `open`, `closed` or `draft`) or `relation` (`author`, `helper` or `forwarded`). The search covers Requests you can read and your own drafts. If a matching Request already exists, offer to join, continue or update it instead of drafting a duplicate. Results come in pages: pass `nextCursor` back as `cursor`. `null` means there are no more pages. An empty result does not prove that no such work exists elsewhere.

Use `tentura_request_forward_candidates` with `request_id` to preview recipients without sending anything. Pass `nextCursor` back as `cursor` for more. Each `reason` describes reach: `direct` means you trust the person directly, `via_connection` means a connection trusts them, `shared_request` means you share active work and `wider` means another route. None implies mutual trust. Add `candidate_id` to see one authorized path (`path`); `long_path` means no route was resolved in the bounded graph, and `unavailable` discloses no details.

Check `restrictions`: `already_shared` means you already shared this Request with them; `dismissed` means they declined it. Do not resend to either group. Pass only the exact recipients the user approved to `tentura_request_share`. Eligibility is checked again at send time.

Forwarding gives someone a chance to see the Request and offer help. People who receive it can use Questions to clarify what is needed. When the author accepts an offer, the helper can coordinate in the discussion. A share may be pre-approved by the author when available. It takes effect only when the recipient offers help and the admission rules allow it.

Use closure to record the outcome of work that took place. Use cancellation when the Request will stop without that outcome. Explain the effect to the author and confirm before acting.

Use `tentura_request_state` for a compact read of a Request: its status and your relation to it. Add only the sections you need to `expand`: `requirements`, `media`, `timing`, `obligations`, `permissions` and `links`. `permissions` lists the actions you may take now, such as `edit`, `close` and `forward`. `links` lists the child Requests you can see. Paged sections return `items` and `nextCursor`. Pass `nextCursor` back in that section's cursor, for example `links_cursor`. A cursor works only for the same Request, section and grant. `null` means there are no more pages. An empty section may be filled in a later version.
