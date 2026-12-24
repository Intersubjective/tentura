# Capability UI review

Reviewed all 39 rendered [PDF comparisons](capability-ui.pdf) against the [HTML gallery](capability-ui.html). The main remaining risk is sending a Request to someone the sender can no longer see in the filtered list. The checks below are proposed acceptance tests for Flutter.

## P0 · Resolve before implementation

| Screens | Problem and proposed change | Acceptance check |
|---|---|---|
| [29–31](capability-ui.html#29), [38](capability-ui.html#38) · Forward | “Forward to 1” hides who remains selected after a query change. The checkbox gives no obvious route to the explanation or personal note. In 38, Forward looks enabled with no selected Request. Restore the selected list, separate selection from details and Add note, and show radio selection in 38. Explain ordinary forward history where applicable. | Select Alex, search for Dina, inspect and remove Alex without clearing the query. Saving a note sends nothing. Confirm the exact recipients and Request. If evidence disappears, remove it. If eligibility lapses, prevent sending. Verify the recipient gets only the intended note and Request, with no search evidence. |
| [05](capability-ui.html#05), 10, 13–16, 21, 30, 35–37 · Visibility changes | 05 shows a replacement quote. Also specify what happens when an open review, result or preview loses its only eligible source. Clear stale content and move focus to a safe destination. | Require subject approval of the exact revision for discovery. Independently break each Tentura visibility condition — subject sees author, viewer sees author, viewer sees subject. Check rankings, quotes, counts, accessible labels and restored tabs. Hide pending reviews and queued alerts when the subject loses sight of the author. Restore one unresolved card on return. No private capabilities. |
| [16](capability-ui.html#16), [37](capability-ui.html#37) · Return note | The author’s receiving state is missing. Show a separate Activity response tied to the reviewed wording. Keep it out of the published quote. | Exercise Approve and Decline with and without a note. Only the author can read the reply. Closing sends nothing. A stale revision rejects decision and note together. Recheck access on opening the reply. |

## P1 · Clarify the next action

- **[17–18](capability-ui.html#17), 39** — The face stack and Give feedback are clear. In the picker, Later is now the only filled action. Make the people rows visibly actionable and Later secondary. After one submission show “Submitted” and offer another person or Done. Check three-day snooze across devices, dismissal for this closure, and hidden collaborators disappearing from names, faces and counts. Saving outcomes alone creates no statement.
- **[19](capability-ui.html#19), 09, 14** — Add jumps straight to a linked Request. Show the picker and its empty state. Offer only Requests where Tentura registered both people as participants. Exclude spectators, Posts and pasted links. Verify sending without a link, access loss during editing and fresh approval after a link change. Omit inaccessible links entirely.
- **[01](capability-ui.html#01), 05–08, 10, 36** — “About me” on Alex’s result can sound like the viewer speaking. Use “Alex Kim · self-description” and “View Maria’s profile” for the author action. Separate no results across all groups from text-only search. Check a Post-only hit, a name-only hit and a hidden author with no replacement.
- **[21](capability-ui.html#21)** — A live-looking email beneath “Statement reviews · Off” suggests delivery is enabled. Put the sample outside Settings. Verify either Off setting suppresses delivery and the optional weekly summary reveals no names or text.

## Rechecked constraints

- **03–04** keep the chip removals narrowly scoped. Only 03 adds the curved Back to results action for search arrivals. Verify query, scroll and focus restoration and unchanged People ordering.
- **15, 17, 20** now expose the invitation question. Test the path through setup to Write about Dina without a shared Request. Skip preserves invitation acceptance and private naming.
- **16, 37** now name profile, search and forwarding in both languages. **18** now reserves Done for after submission.
- **22–24** retain icon and color only for Request and Post hero placeholders. Add a photo, remove it, and verify the saved placeholder returns. Confirm map markers, search and recipients stay unchanged.

## Adaptive and accessible interaction

- **Phone** — Test 03, 16–19 and 37 at 375 × 667 in English and Russian with long names, doubled text and the keyboard open. In 16 the link arrow already wraps alone. Stack the label over the linked title. Keep all wording, decisions and Report reachable by scrolling. Use localized names and plurals for one or many collaborators.
- **Tablet and desktop** — 36 omits the intermediate layout. Resize across 599/600 and 839/840 logical pixels. Switch navigation with the shell, use a single pane when the rail leaves insufficient width and retain query, selection and focus. Verify map and text results by touch and keyboard. Enter opens the focused result. Escape closes preview before search.
- **Assistive technology** — Announce result groups, author, quote, selected recipients and named icon/color choices. Read the face stack once. Check visible focus, modal containment, return to the invoking row and a safe fallback when it disappears.

## Viewer limitations

The HTML uses static spans for product controls, auto-height phones on narrow displays and a horizontally scrolling wide example. The PDF freezes one text size. Neither proves keyboard, screen-reader, zoom or live visibility behavior. Verify those in the running client.
