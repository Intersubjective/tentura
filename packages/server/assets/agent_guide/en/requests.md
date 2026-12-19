# Requests

Start with a private draft. Describe the outcome, the help needed, and any timing or location constraints. Show the draft to the author for approval before publishing, then confirm who should receive it before sharing.

Forwarding gives someone a chance to see the Request and offer help. People who receive it can use Questions to clarify what is needed. When the author accepts an offer, the helper can coordinate in the discussion. A share may be pre-approved by the author when available. It takes effect only when the recipient offers help and the admission rules allow it.

Use closure to record the outcome of work that took place. Use cancellation when the Request will stop without that outcome. Explain the effect to the author and confirm before acting.

Use `tentura_request_state` for a compact read of a Request: its status and your relation to it. Add only the sections you need to `expand`: `requirements`, `media`, `timing`, `obligations`, `permissions` and `links`. `permissions` lists the actions you may take now, such as `edit`, `close` and `forward`. `links` lists the child Requests you can see. Paged sections return `items` and `nextCursor`. Pass `nextCursor` back in that section's cursor, for example `links_cursor`. A cursor works only for the same Request, section and grant. `null` means there are no more pages. An empty section may be filled in a later version.
