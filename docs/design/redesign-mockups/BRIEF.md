# Redesign mockups — shared brief (Requests list + Request screen)

Canvas root: `/home/vader/MY_SRC/tentura-redesign-mockups/docs/design/redesign-mockups/` → files go in `project/`.
Index `project/canvas.json` is already written — do NOT edit it. Each direction owns exactly its 6 files:

| file (A uses `Main` for the first) | frame |
|---|---|
| `{p}-requests-mobile-light.dc.html` (A: `Main.dc.html`) | 390×844 |
| `{p}-requests-mobile-dark.dc.html` | 390×844 |
| `{p}-request-mobile-light.dc.html` | 390×844 |
| `{p}-request-mobile-dark.dc.html` | 390×844 |
| `{p}-requests-desktop-light.dc.html` | 1440×900 |
| `{p}-request-desktop-light.dc.html` | 1440×900 |

Root element fixed at the frame size (`overflow: hidden`, content may run off the bottom like a real phone screen). No fake OS status bar. Format: `.dc.html` (Design Component) rules from the Design type (support.js head line exact, `<x-dc>`, `<helmet>`, `data-dc-script` block with `class Component extends DCLogic`, inline styles, inline stroke SVG icons — Material Symbols Rounded-like outlines drawn as inline SVG, never emoji, never icon fonts). Real `<button>`s, `aria-label` on icon buttons. Text contrast ≥ 4.5:1. Keep each file ~12–16k chars. Light and dark of the same screen = same layout, dark uses the M3 dark tonal scheme (not inverted grey). Do not render/screenshot/verify, do not publish — just write the files and report.

## Product constraints (binding)
- Users see **Request**, **Chat/Discussion**, **Post**. Nav destinations (bottom bar on mobile, rail on desktop, this order): **Requests** (badge 1), **Posts**, **Activity** (dot), **Field**, **People**. Field = the network map.
- Request screen on desktop is **two-pane only**: Discussion | Request detail. Never a list of other Requests beside an open Request.
- Requests list on desktop: single list screen (no detail pane beside it). Use the width well (not a 520-px strip in 1440): e.g. centred max-width column ~840–960 with a side summary, or a wider table-like list — direction's call.
- One primary action per card / per screen state. No duplicate actions (current app shows both «Respond» and «Review offers» on one card — fix that).
- Counters must agree with content.
- The notification-permission prompt and the «Find me by email» setting must NOT occupy the top of every list. Show how your direction handles them: e.g. one compact dismissible setup item / inline row lower in the list / an icon badge in the top bar. Show it once, small.
- Filters on Requests: Active (default), Helping, Drafts, Archived. Sort: Newest first / Oldest first / A–Z.
- Mobile Request screen tabs: Overview · Discussion · People (show Overview). Desktop Request: left = Discussion, right = Overview/People tabs (show Overview).

## Demo content (use these words; realistic, no QA-FX names)
You = **Mara Jansen** (avatar initials MJ). Others: **Anna Visser** (AV), **Joris Bakker** (JB), **Lena Smit** (LS), **Tom de Wit** (TW).

### Requests list — filter Active
- Section **Needs you · 1**
  - **Help moving a sofa this Saturday** — yours. Status: Looking for helpers · **1 offer to review**. Last: "You: Thanks in advance! The van arrives at 10:00." · 2h. Offer preview: Anna Visser — "I have a free morning, can come at 10." Primary action: **Review offer**. Meta: Sat 7 Dec, 10:00 · Oude Delft 112.
- Section **In progress · 2**
  - **Looking for a Dutch tutor for B1 level** — yours. Looking for helpers · no offers yet. Forwarded to 2 people. by 23 Dec. Tag: Translation. Action: **Forward**.
  - **Need a ride to Schiphol on Friday 6 am** — Joris Bakker's, you offered help ("Helping"). Status: Waiting for Joris to accept your offer. Action: open chat (secondary).
- Section **Finished · 1** (subtitle "Stay here until you archive them")
  - **Borrow a ladder for the weekend** — yours. Closed · Completed · Lena Smit helped. Action: **Archive** (text button).
- Drafts exist: 1 (show as a quiet "Drafts (1)" entry point, not a full card).

### Request screen — "Help moving a sofa this Saturday" (yours, state: 1 offer to review)
- Header: title, status chip **Looking for helpers**, "1 offer to review".
- Details: Sat 7 Dec, 10:00 · Oude Delft 112, Delft · tag Moving · "Need two people for about an hour to carry a sofa from the 3rd floor to a van. Pizza afterwards!"
- Offer to review: **Anna Visser** · 16 min ago · "I have a free morning, can come at 10." · forwarded by you · actions **Accept** (primary) / Decline.
- Next step: none yet ("Set a next step" affordance).
- Helpers: none yet (0) — don't show "Active helpers (0)" next to a list containing yourself.
- Reach: Forwarded to 3 people · live in the Field. Action: Forward (secondary, since Accept is primary now).
- Questions: "People you sent this to can ask before offering." — 1 question: Tom de Wit: "Is there a lift?" — You: "No lift, sorry — 3rd floor stairs." 
- Child requests: none · "Create child request".
- Overflow menu: Edit, Close request, Share link.
- Discussion (chat): day chip Today; system line "You created this request"; your bubble "Thanks in advance! The van arrives at 10:00." 17:35 ✓✓; composer "Write a message…" with attach.

## Direction briefs
- **A · Calm tonal** — faithful modern M3 baseline. Tonal surface containers (surface / surfaceContainerLow / High) instead of borders; no hairline card outlines. Seed = Tentura brand sky blue `#0369A1` → M3 tonal palette (primary ~#00658F-ish light, ~#8BCEFF dark; neutral surfaces slightly blue-tinted). Font **Inter** (Google Fonts) on the M3 type scale (Display/Headline/Title/Body/Label). Shapes: cards 16 px, chips 8 px, buttons full pill. Filled primary only for the one main action; tonal/outlined/text for the rest. Filters as a horizontal FilterChip row. Mobile: small top app bar with title + avatar; nav bar with pill active indicator. Desktop: navigation rail (with FAB "New request" on top), content centred. Calm, airy, lots of whitespace.
- **B · Expressive** — Material 3 Expressive (2025). Font **Roboto Flex** with emphasized weights (headline 600–700, slightly wide via `font-variation-settings`) and a large expressive headline. Bigger, varied shapes: 28 px containers, pill and squircle buttons, avatars in M3 shape-library forms (cookie/clover/flower clip-paths via SVG or border-radius combos). Primary sky blue + a warm tertiary (coral/amber, e.g. #9C4146 / #FFB4AB family or amber) used for "Needs you" emphasis containers. Button groups (connected segmented actions), extended FAB "New request" on mobile, floating toolbar on desktop Request detail. Motion-ready, bold but still M3 tokens (colour roles, type scale), not a random style.
- **C · Dense workspace** — productive Material like modern Google Workspace (Gmail/Tasks/Calendar 2025). Font **IBM Plex Sans**. Mostly neutral surfaces (white / #F8FAFD-like and M3 dark #111318-ish), brand blue used sparingly for selection and the primary action. Compact density, list rows with subtle dividers instead of cards, small status pills, leading avatars/stacks, right-aligned meta (time, counts). Desktop Requests = wide table-like list with columns (Request · Status · People · Updated) and a filter bar; Request desktop = Discussion | dense detail panel with collapsible sections. Information-dense but tidy, strong alignment grid.
