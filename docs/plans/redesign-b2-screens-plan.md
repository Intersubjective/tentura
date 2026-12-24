# Redesign B2 — per-screen plan

Status: **draft rev 1** (2026-12-05) · Epic issue: #1387 · Builds on [`redesign-b2-theme-tokens-plan.md`](redesign-b2-theme-tokens-plan.md) (rev 2; units U0–U12, U1a, U1b).

Each screen section was written in the same loop: a UI/UX critique of the current screen (ticket screenshots: `qa-assets` branch, `shots/redesign/<screen>/`) against the approved B2 reference (canvas https://claude.ai/artifact/JCmPGFRdRNUggDSmneJNqq, pages B2 + B2x), then an independent Astra review (codex `gpt-6-astra`, read-only, with the screenshots and mockups attached), then the merged plan. Items marked **[A]** came from Astra; each section lists the Astra items it rejected and why.

Screens: Requests list (#1380) · Request (#1384) · Activity (#1382) · Posts list (#1381) · Post (#1385) · People (#1383) · Profile (#1386) · Field (style-only, new issue).

## Execution order (one contiguous block per epic, no interleaving)

1. **Theme epic** (theme plan U0–U12 incl. U1a tertiary audit and U1b = Field colour roles F1) — gated on `tentura-1brc.8` (badge epic ship bead; it edits the same avatar/badge widgets).
2. **Design-system consolidation** DSC-1–DSC-47, 52 beads ([`redesign-b2-ds-consolidation-plan.md`](redesign-b2-ds-consolidation-plan.md)): duplicate widgets merged into DS components, reuse lints and the new-widget report; gated on the theme epic, and Requests waits on DSC-47.
3. **Requests** RQ1–RQ8 — RQ3 (`BeaconCardShell`) is the first shared card change; other screens' card beads depend on it.
4. **Request** R1–R11 + **shared chat** SC1–SC2 (bubbles/message actions and composer, spec in the Post section changes 11–12; the Request Discussion is their first consumer).
5. **Activity** ACT-1–ACT-7.
6. **Posts list** PST-1–PST-6 (PST-5 is a server bead: multi-photo summary).
7. **Post** POST-1–POST-6 (POST-3 = Replies header + shared-chat adoption checks; POST-4 dropped, folded into SC2).
8. **People** PEO-1–PEO-9 (after x7mr and 1brc — both already earlier in the queue).
9. **Profile** PF1–PF8.
10. **Field style-only** F2–F6 (F1 moved into the theme epic as U1b).

## Merge decisions (cross-screen; they override the sections where they differ)

- **X1 Setup chip** lives only on the Requests root (RQ2). The notification banner frame that wraps every home tab is removed; Activity, Posts and People get no chip.
- **X2 Root title**: theme rev 2 replaced `TenturaTopBar.root` with `TenturaPageTitle` (+ `.sliver`) under the fixed `TenturaTopBar` action row; the title scrolls with content, no collapse animation. Sections were normalised to that name.
- **X3 Lifetimes**: < 24 h uses `warn`, never attention, on Posts, Post and Field plates.
- **X4 Badges**: neutral by default; attention only for decisions (Needs you, offers to review, People tab on own Request with pending offers, Requests nav badge).
- **X5 Filter chips**: RQ1 builds the chip row directly as the shared `TenturaFilterChipRow` (`design_system/components/tentura_filter_chip_row.dart`); Posts PST-1 reuses it (no private `_MyWorkFilterChips`, no later promotion).
- **X6 Shared chat**: bubbles, day separator, message actions, jump highlight (brand/selection, never coral) and composer are owned by the Request epic as SC1 (Post change 11) and SC2 (Post change 12, incl. paste-image moved into the attach menu). Post keeps only Post-specific assertions.
- **X7 `BeaconCardShell`** restyle + whole-card state layer happens once in RQ3; Activity, Profile and child-request cards depend on it.
- **X8 `PersonTagChip`** restyle is owned by People (PEO); the Field F6 changes only the tag palette tones, not the chip widget.
- **X9 Tertiary remap**: no screen bead may rely on `colorScheme.tertiary` meaning "good"; U1a/U1b migrate every consumer first.
- **X11 Consolidated components**: the consolidation epic runs before every screen epic. Where a screen section names a private widget that the consolidation plan merged or retired, the consolidated DS component applies (`TenturaListRow`, `TenturaNotice`, `TenturaSheetHeader` / `TenturaSheetBody`, `TenturaSearchField`, `TenturaTextPromptDialog`, `TenturaDismissButton`, `TenturaUnreadDot`, `TenturaToneChip`, `TenturaAvatarRing`, `RoomSystemLine`); the per-bead edits are listed in its §5.
- **X10 Owner questions**: every section ends with open questions and a recommendation. Beads follow the recommendations; the owner can override any of them before the screen's block dispatches (all blocks run after x7mr, 1brc and the theme epic). The full list is in the last section.

## Requests list (#1380)

Route `#/home/work` (`MyWorkScreen`, code name "My Work / My Desk"). Builds on the theme plan `docs/plans/redesign-b2-theme-tokens-plan.md` (U0–U12, D1–D6); token values are not repeated here. Mockups: `b2-requests-mobile-light`, `b2-requests-mobile-dark`, `b2-requests-desktop-light`, `b2x-requests-mobile-light` (canvas pages B2/B2x).

### Purpose and states covered

The user's work desk: their own Requests and the Requests they offered help on, grouped by what they need from the user. States from the ticket shots:

1. **Active**: "Find me by email" card, Needs you (own Request with 1 offer: Respond + Review offers), In progress, the "Turn on notifications?" banner. Shots `requests-active-*`.
2. **Active, scrolled** (desktop): own open Request without offers, a second open Request, Finished (closed Request + Archive). Shots `requests-active-scrolled-*`.
3. **Drafts** filter: one draft (Edit draft, Send). Shots `requests-drafts-*`.
4. **Help offered ("Helping")** filter: the viewer's offer on someone else's Request ("Waiting for author to review your offer", Forward, Archive). Shots `requests-help-offered-*-v2/v3`.

Also covered by this plan, though not in the shots: Archived, All, Authored, empty desk, first run with setup unfinished, loading and error.

### Findings

Merged from `critique.md` and Astra's review (`astra.md`). [A] marks an Astra-originated item or correction.

**Above the fold**
- F1. Two setup prompts own the top of every filter. The global "Turn on notifications?" banner (`NotificationPermissionPromptFrame`, above every home tab and above the page title) and the "Find me by email" `TenturaTechCard` (`EmailDiscoverabilityControl.explainer`, the first sliver of the list) take about 520 of 844 CSS px on mobile. The first Request starts near y≈518 [A: corrected from my 2× pixel reading]. Neither prompt is about Requests, and both repeat on Drafts and Helping.
- F2. The banner sits above the page title, so "Requests" is not the first thing read. On desktop its actions sit ~1100 px from the start of its text.

**Title, filters, sort**
- F3. The title is small and shares one row with the filter dropdown, the sort arrow, "+" and the avatar. There is no summary of the desk. At 390 px in RU the controls already collapse to icons.
- F4. The six filters hide in a dropdown, so the user cannot see that a draft exists. The labels disagree: the menu says "Help offered", the chip says "Helping".
- F5. Sort is a bare ↓ on mobile that silently cycles through three states on tap. [A] It must open a labelled menu with the current choice checked.

**Cards**
- F6. The Needs-you card has two CTAs: a tonal "Respond" on the offer row and an outlined "Review offers" in the footer. [A] They go to different places (Respond opens the per-offer sheet `showHelpOfferTileSheetFromDesk`; Review offers opens the People tab), but a list card needs one decision CTA: "Review offer" for one offer, "Review offers (N)" for more.
- F7. The Needs-you card looks exactly like an in-progress card. The only signal is a 13 px grey eyebrow. B2 makes it a full `attentionContainer` card (owner-protected).
- F8. Section headers are 13 px uppercase grey: the weakest text on the page labels the most important grouping. Needs you has a count and In progress has none.
- F9. A card is a stack of 5–6 loose lines. On own Requests the viewer's lone avatar sits on its own 40 px line, then "Published · you · 2h ago" repeats "you". On others' Requests the author appears twice ("By X [avatar]" and "Published · [avatar] X…").
- F10. Wrong metadata. Schedule and place are missing, while "Published…" and "active today" are shown. [A] Schedule and place are conditional rows, shown only when the Request has them; never parse prose. Tags come after logistics. "Active today" is ambiguous; drop it from list cards.
- F11. The status line has two competing coloured texts (brand blue, which reads as a link, plus green). [A] This is competing emphasis rather than colour-only meaning. B2 uses a neutral uppercase eyebrow ("LOOKING FOR HELPERS · 1 OFFER").
- F12. The offer preview floats without a container, and the time wraps onto its own line. B2 puts it in an attention inset box. [A] "Avatar + name + verb + time" may wrap on mobile; the quote is limited to 2 lines.
- F13. Footer actions stack vertically on Helping cards ("→ Forward" row, "Archive" row). [A] Archive on an active offer must not look like withdrawing help. It moves to the overflow, next to a distinct "Withdraw offer".
- F14. Drafts and Finished both use the muted grey surface (`BeaconCardShell(muted: true)`), which reads as disabled. Finished shows "Closed · 01:11" with no outcome. [A] Show the real outcome (completed / cancelled / closed) only as far as the data supports it; never invent "Completed".
- F15. Cards have 1 px borders on a near-white bg (light) and barely separate in dark. Radius is 8–10 and padding 12. B2: borderless `card` on `bg`, radius 24, padding 16.
- F16. **Bug:** hover tints only the card body, not the footer, so the card splits in two (`requests-active-scrolled-*`, card "R3"). Cause: `BeaconCardShell` wraps only the body in its `InkWell`. [A] The fix must not turn the card into a button that contains buttons.
- F17. The identity tile is a grey 40 px square, mostly the generic megaphone. B2: a 64 px photo thumbnail when the Request has a photo, else a 44 px scalloped category tile. [A] One or the other, never both; keep a neutral fallback glyph.

**Desktop**
- F18. A ~700 px column sits centred in ~1150 px with empty gutters, next to a 250 px labelled sidebar. The Needs-you "Respond" floats mid-card. B2: an ~1000 px column, a two-zone Needs-you card, an In-progress grid, one-line Finished rows. [A] The column count depends on the measured content width and text scale, not on "desktop".
- F19. "+" sits in the title bar and is redundant once the rail FAB lands (U5).

**States, counters, feedback** (all [A])
- F20. Counters. A section count is the number of Requests in the section. The Needs-you count is Requests awaiting a decision, not offers or receipts: one Request with 3 offers gives section 1 and "3 offers" on the card. Today the Needs-you header uses `myWorkNeedsYouObligationReceiptCount` (receipts). The title summary and section counts describe the selected view; the nav badge stays global. Zero counts disappear. No temporary "0" while loading.
- F21. Sections are exclusive: a Request appears once, with precedence Needs you > In progress > Finished. Sort applies within sections, never across them. This matches `deriveMyWorkSections` today; keep it.
- F22. Refresh failure keeps existing content and offers Retry. Archive gets an Undo snackbar. Actions show a pending state and block double submits. A card does not jump while the user is interacting with it.
- F23. a11y and RU. Semantic headings for section titles, a selected state on filter chips, keyboard focus, focus restored after sheets. Test 200 % text and 320 px reflow. RU plurals for 1/2/5/21. Two-line button labels are allowed; never shrink text. [A] 48 px is the touch-target goal (WCAG 2.2 AA minimum is 24 px). Visual heights stay at 32/40 with padded hit areas.

**Rejected Astra items**
- "Approximate location instead of a street address": the place is whatever the author entered; changing what is shown is a privacy/product decision outside a visual redesign. Listed as Q4.
- "Publish drafts from the editor only" (remove Send from the draft card): behaviour removal with no user complaint. Kept as a restyle (Edit draft text action + Send tonal).
- "Skeletons during initial load": `TenturaFirstLoadGate` / `MyWorkFirstLoadProgress` already handle first load. A skeleton is a separate polish item, not in this epic.

Owner-protected choices kept: the full-coral Needs-you card, the expressive page title, scalloped category tiles, Requests desktop as a single list screen (no detail pane beside it).

### Target design per state

**Shared chrome (all filters)**
- Mobile 390: `TenturaPageTitle`.
  - Action row: "+" (New request), "Filter and sort" (tune icon), account avatar.
  - Title "Requests" in `TenturaText.pageTitle`.
  - Summary line in `bodyMedium` muted, built from the selected view's section counts: "1 needs you · 2 in progress" (zero parts omitted). `TenturaSetupChip` ("Finish setup 2") is trailing on the same line and wraps under it when it does not fit.
  - Then a horizontally scrolling filter chip row: Active · Helping · Drafts `N` · Archived (neutral count on Drafts only; the selected chip scrolls into view).
  - Gutter 16, card gap 12, section gap 24, header→content 12.
  - The large title scrolls away and the action row stays (collapse behaviour from U6).
- Desktop 1440: 88 px rail with a "+" FAB (U5); the title-bar "+" is removed.
  - Content column `contentMaxWidth` (expanded list) ≈ 1000–1040, centred.
  - Title 44/48 + summary on the left; setup chip + labelled sort button ("Newest first ▾") on the right; chips below.
- "Filter and sort" opens a sheet on mobile and an anchored menu on desktop:
  - Sort: Newest first / Oldest first / A–Z, radio with check.
  - Show: Created by me (was Authored), All requests (was All).
  - Choosing a scope shows it as an extra selected, removable chip after Archived.

**Active**
- Needs you `[attention count]`. Cards are `TenturaTechCard.attention`, full width on both sizes:
  - Line 0: identity (64 px photo thumbnail r12, or 44 px category tile) beside the eyebrow "LOOKING FOR HELPERS · 1 OFFER" (`TenturaText.eyebrow`, `onAttentionContainer`).
  - Line 1: title, `cardTitle`, 2 lines max.
  - Line 2: logistics, when present: schedule (calendar icon, event time or deadline per Request schedule semantics) and place (pin icon), 18 px icons, `metaItemGap`, wrapping.
  - Line 3: `TenturaInsetBox` in the attention variant: avatar 32, "Anna Visser offered help · 16 min" (wraps), a 2-line quote, "+2 more offers" muted when N > 1.
  - Footer row: an optional last-message excerpt (1 line, muted, only when not the offer itself) at the start; the attention-filled "Review offer" / "Review offers (3)" at the end.
  - Desktop (card width ≥ 720): two zones. Left: identity, eyebrow, title, logistics, last message. Right (~40 %): the inset offer preview with the CTA under it, aligned end.
- In progress `[neutral count]`. Borderless `card`:
  - Line 1: identity + title.
  - Line 2: logistics, then the tag.
  - Line 3: the plain state, e.g. "● No offers yet" (dot + label) or "Help arranged with Anna"; for others' Requests, the author once ("Joris Bakker · Offer sent").
  - Line 4: optional forward summary with a 24 px avatar stack ("Forwarded to 2 people").
  - Single action, end-aligned: "Forward" (tonal) while seeking helpers; "Open chat" (text + icon) once help is arranged or for an offer sent. Overflow keeps the rest.
  - Desktop: 2-column grid when the column is ≥ 2×440 + 12 and text scale ≤ 1.3; otherwise 1 column.
- Finished `[neutral count]` with the inline muted hint "Stay here until you archive them". One-line rows on both sizes:
  - Neutral `finishedTile` identity, title, and the outcome line ("✓ Completed · Lena Smit helped" / "Cancelled · 5 Dec" / "Closed · 5 Dec", from data).
  - Trailing "Archive" (icon + text, quiet).
  - Mobile: Archive wraps under the text when needed; never crush the title.
- Caught up: when Needs you is empty, one muted line ("Nothing needs you right now", neutral icon, not `good` green) in place of the section.
- The end-of-list "Archived (N)" shortcut is removed (the Archived chip is always visible).

**Helping** (filter `helpOffered`)
- Same section structure, limited to others' Requests the viewer offered help on.
- Offer-sent cards go in In progress: identity + title, author once, logistics, the state "Offer sent · Waiting for Joris to respond" (clock icon), and one action. That action is "Open chat" when the viewer can open the Request's chat, otherwise "View offer" (opens the Request on its People tab).
- "Forward", "Archive" and "Withdraw offer" move to the overflow.
- A Helping card goes to Needs you only when the viewer must decide something, which is today's obligation semantics.

**Drafts**
- No section headers. 1 column on mobile, 2 columns on desktop (same rule as In progress). Normal `card` surface (not muted).
- Line 1: identity + title (or "Untitled request").
- Line 2: eyebrow "DRAFT · NOT POSTED".
- Line 3: logistics if entered.
- Line 4: "Edited 2 h ago".
- Actions: "Edit draft" (text) + "Send" (tonal); Delete in the overflow.

**Archived**
- A compact neutral list (one-line rows like Finished, any role).
- Row: the role ("Your request" / "You helped") + the outcome.
- Trailing "Restore" (existing `myWorkUnarchive`).
- One muted line on top: "Archived requests are hidden from your desk." This replaces the "Showing archived · Show active" row: the chips now make the way back obvious.

**Created by me / All requests** (secondary scopes): the Active layout with its sections. "All requests" adds the Drafts and Archived groups at the end.

**Empty states** (`MyWorkEmptyBody` keeps per-filter copy)
- Empty desk: title, chips, optional setup chip, one line "Your requests and offers to help appear here.", primary "New request", secondary text "Browse Posts". No empty section scaffolding. `HomeOrientationPanel` keeps its first-run role but is restyled (card + one filled CTA).
- Empty filter: specific copy ("No drafts", "You haven't offered help yet", "No archived requests") + one relevant action.

**First run, setup unfinished**
- "Finish setup N" counts unresolved choices: the notification prompt is still answerable (`FcmState.showsPermissionPrompt`), and the email explainer has not been answered or dismissed.
- The chip opens a bottom sheet (mobile) or a dialog (desktop) with two rows:
  - "Notifications": an explanation line plus a "Turn on" button that calls `requestPermissionFromUser()` inside the tap; "Not now" dismisses. When the browser blocked or does not support notifications, show the reason instead of the button.
  - "Find me by email": the existing `EmailDiscoverabilityControl` tile with its switch.
- A choice made (either way) removes it from the count. The chip disappears at 0.
- No automatic sheet or permission prompt.

**Loading / error**: unchanged gates (`TenturaFirstLoadGate`, `ScreenLoadErrorPanel`). A refresh failure keeps the list and shows a snackbar with Retry.

**Light / dark**: per theme tokens. The Needs-you card uses `attentionContainer` + `attentionInset` (with its dark border). Cards sit on `bg`, never on `card`. Check the dark coral inset contrast in the palette test (theme U1).

### Change list

Paths are under `packages/client/lib/`. [B] marks behaviour or copy changes (new en+ru ARB keys); [N] marks behaviour-neutral restyles.

1. [B] **Title area.** In `features/my_work/ui/screen/my_work_screen.dart`, `_MyWorkScreenState.build`:
   - Replace the `TenturaTopBar.of(...)` + `_MyWorkTitleControls` row with `TenturaPageTitle(title:, subtitle:, trailing:)` under the `TenturaTopBar` action row (U6).
   - Actions: create, "Filter and sort", account.
   - The subtitle comes from a pure helper `myWorkDeskSummary(sections, l10n)` in `features/my_work/domain/derive_my_work_sections.dart` (counts per section of the selected view).
   - Remove `createButton` from the expanded window class (rail FAB, U5).
   - Keys: `myWorkSummaryNeedsYou(count)`, `myWorkSummaryInProgress(count)`, `myWorkSummaryFinished(count)` (ICU plurals; RU one/few/many).
2. [B] **Filter chips.** New private `_MyWorkFilterChips` in `my_work_screen.dart` using the theme `FilterChip` (U4): Active / Helping / Drafts + `TenturaCountBadge.neutral(draftCount)` / Archived, plus a removable chip for an applied secondary scope.
   - `TenturaTitleFilterControls` stops being used here; it stays for other screens.
   - `features/my_work/ui/my_work_filter_display_label.dart` unifies labels: `helpOffered` → "Helping" everywhere. Key `myWorkFilterHelping` replaces both strings; `myWorkFilterCreatedByMe` and `myWorkFilterAllRequests` rename Authored/All.
3. [B] **Sort / scope sheet.** Replace `_MyWorkSortButton` (cycling) with `_showMyWorkFilterSortSheet`: a `showModalBottomSheet` on compact, the anchored `showAnchoredPopupMenu` on regular/expanded. Sort radios + scope radios (Active-family scopes: None / Created by me / All requests).
   - The desktop title area shows a labelled sort trigger.
   - `MyWorkCubit.setFilter` / `setSort` are unchanged. `MyWorkFilter` stays as is; "Created by me" and "All requests" map to `authored` / `all`.
   - Keys: `myWorkFilterSortTitle`, `myWorkSortSectionLabel`, `myWorkShowSectionLabel`, `myWorkScopeNone`.
4. [B] **Setup chip.**
   - Remove `NotificationPermissionPromptFrame` from the home shell (`features/home/ui/screen/home_screen.dart`, which wraps the tab navigators) and the `EmailDiscoverabilityControl.explainer` sliver from `_MyWorkListBody`.
   - Add `TenturaSetupChip` (U10) as the `trailing` of the Requests root top bar.
   - Count from a small `MySetupCubit`-free selector: combine `FcmCubit` (`showsPermissionPrompt`) and `EmailDiscoverabilityCubit` (`!explainerDismissed`) in a new widget `features/my_work/ui/widget/my_work_setup_chip.dart`.
   - The sheet `features/notification/ui/widget/setup_sheet.dart` reuses `NotificationPermissionBanner`'s copy and callbacks (evolve that banner into the sheet's notification row; do not keep both) and `EmailDiscoverabilityControl` (tile constructor).
   - Keys: `setupChipLabel(count)`, `setupSheetTitle`, `setupNotificationsBlocked`, `setupNotificationsUnsupported`. Reuse `notificationPromptTitle` / body and `emailDiscoverabilityExplainerTitle`.
5. [N] **Card shell.** In `ui/widget/beacon_card_primitives.dart`, `BeaconCardShell`:
   - Surface `card`, no border, radius `TenturaRadii.card`, padding `cardPadding`.
   - Draw the hover/pressed/focus state layer over the whole card: an `InkWell` overlay in a `Stack` behind the footer, with the footer kept outside the tap target and the footer's own buttons still independent. This fixes F16.
   - `muted` stops greying the surface: Finished/Archived use the neutral identity tile only; drafts use a plain card.
   - Add an `attention` flag → `attentionContainer` surface + `onAttentionContainer` content defaults (or take `TenturaTechCard.attention` as the surface).
   - Callers: my_work, inbox watchlist row, beacon_tile, child request card, profile shared beacons. All restyle with no API break; drop the `muted` grey only.
6. [N/B] **Preview identity.** In `ui/widget/beacon_request_preview_identity.dart`, `BeaconRequestPreviewIdentity`:
   - New optional `eyebrow` (uppercase `TenturaText.eyebrow`) rendered above the title; the title goes to `TenturaText.cardTitle`.
   - The status line moves into the eyebrow for desk cards (param `statusAsEyebrow: true`).
   - The face pile is hidden when it holds only the viewer.
   - The author line is shown once (others' Requests).
   - `_PreviewIdentityTile`: a photo renders through `TenturaPhoto` at `thumbnailSize` (64, r12); no photo means a category tile (U7 shape) at `categoryTileSize`; finished means `finishedTile`.
   - `beacon_child_request_card.dart` keeps its current params (`statusAsEyebrow` defaults false).
7. [B] **Logistics line.** Evolve `features/my_work/ui/widget/my_work_card_metadata_row.dart` (`MyWorkCardMetadataRow`, today a `BeaconHudMetadataTable`) into an inline `Wrap` of icon+text items:
   - Schedule (event vs deadline per beacon schedule semantics), place, first tag.
   - Drop "Published · you · Nh ago" and the "active today" slot2 from desk cards.
   - Reuse the schedule/deadline strings `beacon_view` already formats. Add a key (e.g. `myWorkByDeadline(date)`) only if no existing phrasing fits.
8. [B] **Needs-you card.** Evolve `_AuthoredActiveCard` (`features/my_work/ui/widget/my_work_cards.dart`): when the card's section is `needsYou`, it builds the attention surface.
   - Offer preview: evolve `MyWorkObligationBlock` (`my_work_obligation_block.dart`). New `presentation: obligationPreview` renders the first help-offer group in `TenturaInsetBox.attention` with "+N more offers", and suppresses the per-row trailing "Respond" CTA (`_obligationCta`) and the aggregate tonal fallback.
   - Footer: one CTA via `TenturaButtonStyles.attention`. One offer → `showHelpOfferTileSheetFromDesk` (the existing Respond path). More than one → `_openBeaconReviewHelpOffers`.
   - Non-offer obligations keep their own CTA, one per card: the first obligation's CTA becomes the footer CTA and the rest go behind "+N more".
   - Two-zone layout by `LayoutBuilder` at card width ≥ 720.
   - Keys: `myWorkReviewOffer`, `myWorkReviewOffers(count)`, `myWorkMoreOffers(count)`, `myWorkOfferedHelpLine(name, age)`.
9. [B] **Section headers and counts.** In `_myWorkRedesignSlivers`:
   - `TenturaSectionHeader` (U10 update) gets `count` + `countTone` (attention for needsYou, neutral otherwise), and a `helperText` inline for Finished.
   - Count = `group.cards.length` (replaces `myWorkNeedsYouObligationReceiptCount` for the header; keep that function for any other caller or delete it if unused).
   - `CaughtUpPanel(compact: true)` uses a neutral icon/colour.
   - Remove the end-of-list archive shortcut sliver and the "Showing archived" row (replaced by the Archived intro line, key `myWorkArchivedIntro`). Retire the keys `myWorkShowingArchived`, `myWorkShowActive` and `myWorkEmptyArchiveShortcut` only if unused elsewhere.
10. [B] **Footers per state.**
    - `_AuthoredActiveCard` non-attention: a single action. Forward is tonal while seeking; "Open chat" once help is arranged (via `myWorkEffectivePrimaryAction`, mapping `forward` / `openRoom`).
    - `_HelpOfferedActiveCard`: state row "Offer sent · Waiting for {name} to respond" + "Open chat" or "View offer". Move Forward, Archive and Withdraw into `BeaconOverflowMenu`.
    - `_FinishedAuthoredCard` / `_FinishedHelpOfferedCard`: one-line row with an outcome from the existing status data plus Archive (icon+text).
    - `_DraftAuthoredCard`: plain surface, eyebrow, "Edited …" line.
    - Archive actions show an Undo snackbar (`MyWorkCubit.unarchiveBeacon`).
    - Keys: `myWorkOfferSentWaiting(name)`, `myWorkViewOffer`, `myWorkOpenChat` (reuse an existing open-chat key if present), `myWorkEditedAgo(age)`, `myWorkArchivedUndo`.
11. [N] **Desktop layout.** In `_MyWorkBody` / `_myWorkRedesignSlivers`, `TenturaContentColumn` takes the expanded `contentMaxWidth`. In progress, Helping and Drafts groups render as `SliverGrid` with 2 columns when the measured width ≥ 2×440+12 and `MediaQuery.textScalerOf(context).scale(16) / 16 ≤ 1.3`; otherwise `SliverList`. Child Requests (depth > 0) keep list rendering inside their parent's group (the grid applies only to depth-0 groups without children; keep `group.depthOf`).
12. [N] **Empty states.** Restyle `MyWorkEmptyBody` and `HomeOrientationPanel` to B2: centred text, one filled CTA, one text action. Copy is unchanged except the per-filter lines (keys `myWorkEmptyHelping`, `myWorkEmptyDrafts`, `myWorkEmptyArchived` only where missing).

### REUSE CONTRACT (blocking in every bead)

- Evolve in place: `MyWorkScreen`, `_MyWorkListBody`, `_myWorkRedesignSlivers`, `MyWorkCardRouter` and its card classes (`_AuthoredActiveCard`, `_HelpOfferedActiveCard`, `_DraftAuthoredCard`, `_FinishedAuthoredCard`, `_FinishedHelpOfferedCard`), `MyWorkObligationBlock`, `ActivityEventSubcardBlock`, `MyWorkCardMetadataRow`, `BeaconCardShell`, `BeaconRequestPreviewIdentity` / `_PreviewIdentityTile`, `TenturaSectionHeader`, `CaughtUpPanel`, `MyWorkEmptyBody`, `HomeOrientationPanel`, `NotificationPermissionBanner` (becomes the setup sheet's notification row), `EmailDiscoverabilityControl`, `BeaconOverflowMenu`, `TenturaCountBadge`, `TenturaTopBar`.
- Forbidden: a second Requests card widget beside the existing card classes, a new card shell beside `BeaconCardShell`, a second offer-preview widget beside `MyWorkObligationBlock`, a parallel notification prompt beside `NotificationPermissionBanner`, and new filter enums (`MyWorkFilter` stays).
- Design-system only: `context.tt`, `TenturaText`, theme components. No raw colours, radii, insets or font sizes (lints). Start/end directional layout.
- The verifier rejects a diff that adds a duplicate widget. The ship audit lists every new `Widget` subclass and what it extends.

### Beads

Every bead depends on the theme units it names. Each lands visible (D5). Acceptance uses structural widget tests (finders, `tester.getSize`, `Semantics`, no goldens, no source-reading tests), run through `scripts/run_with_test_cleanup.sh`, plus `scripts/run_tests.sh` client-affected.

| # | Bead | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| RQ1 | Requests title area: `TenturaPageTitle` + desk summary + filter chips + filter/sort sheet (change items 1–3) | medium | U4, U6, (U5 for FAB removal on expanded) | (a) The title text "Requests" uses `pageTitle` style. (b) The summary reads "1 needs you · 2 in progress" for a fixture with 1+2 cards and omits zero parts. (c) 4 filter chips are present; Drafts shows a neutral count equal to `draftCount`; tapping Helping calls `setFilter(helpOffered)`. (d) The sort control opens a sheet (compact) / menu (expanded) with 3 radio items, the current one checked; no tap cycles sort. (e) Choosing "Created by me" shows a removable chip that restores Active when removed. (f) The expanded top bar has no `Icons.add` button. (g) RU 375×667: no overflow exceptions; the chip row scrolls. |
| RQ2 | Finish-setup chip replaces the notification banner and the email card (item 4) | medium | U10, RQ1 | (a) The home shell no longer renders `NotificationPermissionBanner` above tabs. (b) The Requests list has no `EmailDiscoverabilityControl.explainer`. (c) The chip shows count 2 when both prompts are unresolved and 1 when one is; it is absent at 0. (d) The sheet's "Turn on" calls `FcmCubit.requestPermissionFromUser` once from the tap. (e) "Not now" calls `dismissPermissionPrompt`. (f) The email switch toggles `EmailDiscoverabilityCubit.setEnabled`. (g) The blocked state shows the reason text and no Turn-on button. (h) No duplicate banner widget remains (verifier). |
| RQ3 | Card shell B2 + whole-card state layer (item 5) | medium | U1, U3, U7 | (a) `BeaconCardShell` paints the `card` colour with no `BorderSide` and radius = `TenturaRadii.card`. (b) Hovering the body produces one state layer whose rect covers the footer area too (test via `MouseRegion` hover + finding the overlay `Ink` size ≈ card size). (c) A footer button tap does not fire the card `onTap`. (d) `muted: true` no longer changes the surface colour. (e) All 5 caller screens' existing tests stay green. |
| RQ4 | Preview identity: eyebrow, card title, single author, photo/category tile; logistics line (items 6–7) | complex | U2, U7, U10, RQ3 | (a) With `statusAsEyebrow`, the status text renders uppercase above the title. (b) The title style is `cardTitle`. (c) On an own Request the face pile is absent when only the viewer is involved, and no "Published · you" text exists. (d) On another's Request the author name appears exactly once. (e) A Request with a cover photo renders `TenturaPhoto` 64×64; without one, the category tile at `categoryTileSize`. (f) The logistics row shows the schedule and place texts from the fixture and is absent when neither exists. (g) The child request card is unchanged (its tests green). |
| RQ5 | Needs-you attention card: single CTA, attention inset offer preview, two-zone desktop (item 8) | complex | U4, U7, RQ3, RQ4 | (a) A needs-you card surface = `attentionContainer`. (b) Exactly one `FilledButton` in the card; label "Review offer" for 1 offer, "Review offers (3)" for 3. (c) 1 offer: tap opens the help-offer tile sheet; 3 offers: navigates to the Request's People tab with the review-offers attention param. (d) No "Respond" button inside the card. (e) "+2 more offers" text for 3 offers. (f) At card width 900 the offer inset sits to the end of the request text (x-offset > half width); at 358 it sits below. (g) A non-offer obligation renders its own single CTA. |
| RQ6 | Section headers, counts, caught-up, archive entry cleanup (item 9) | simple | U4, U10, RQ1 | (a) Needs you header count = number of needs-you cards (fixture: 1 Request with 3 offers gives 1) with the attention badge; In progress/Finished counts neutral. (b) Finished shows the hint inline. (c) Caught-up line uses no `good` colour. (d) No end-of-list archive shortcut. (e) The Archived filter shows the intro line and Restore actions. |
| RQ7 | One action per card state; Helping/Finished/Draft/Archived anatomy; Undo on archive (items 10, 12) | medium | RQ3, RQ4 | (a) Own seeking card: one tonal "Forward", no other footer button. (b) Helping offer-sent card: the "Waiting for {name} to respond" text, one action ("Open chat" when room access, else "View offer"), and Archive/Forward/Withdraw only in the overflow. (c) Finished card: one row, outcome text, Archive icon+text. (d) Archive shows a snackbar with Undo that calls `unarchiveBeacon`. (e) Draft card: no muted surface, "DRAFT · NOT POSTED" eyebrow, Edit draft + Send. (f) Per-filter empty copy for Helping/Drafts/Archived. |
| RQ8 | Desktop width: wide column, 2-column grids by measured width and text scale (item 11) | medium | U3, U5, RQ5, RQ7 | (a) At 1440×900 the content column width ≥ 960. (b) In progress with 2 cards renders 2 columns (cards share a y-offset). (c) At text scale 1.5, 1 column. (d) At 1024 width, 1 column if the measured width < 892. (e) Child Requests stay indented in list form. (f) Finished/Archived rows span the full column. |

Order: RQ1 → RQ2; RQ3 → RQ4 → RQ5; RQ3 → RQ7; RQ1 + RQ4 → RQ6; RQ5 + RQ7 → RQ8. All of them after theme units U1–U10 land (the epic gate).

### Risks and open owner questions

- Q1. **Notification banner removal is global**: the banner frame wraps every home tab, so after RQ2 the prompt lives only in the Requests setup chip. Recommendation: accept, since Requests is the default tab; the Activity/Posts screens get no chip. Alternative: show the chip on every home root (more noise).
- Q2. **Authored and All leave the visible chips** for the Filter-and-sort sheet as "Created by me" / "All requests". Recommendation: accept (Astra agrees; no capability lost).
- Q3. **Needs-you count semantics change** from obligation receipts to Requests (1 Request with 3 offers gives "1"). The nav badge source (`HomeAttentionState`) may still count receipts. Recommendation: the section counts Requests; open a follow-up to align the nav badge after checking `home_attention_state.dart`.
- Q4. **Place on list cards** shows what the author entered (could be a street address) to everyone who can see the Request. This is already visible on the Request screen, so there is no new exposure. Recommendation: show it; coarsening the place is a separate privacy item (out of scope, see [[defer-data-leak-hardening]]).
- Q5. **Caught-up line always vs only after clearing**. Recommendation: keep always (behaviour-neutral) but neutral-styled; Astra's "only after an action" is a later polish.
- Q6. **Hover-layer fix touches 5 screens** via `BeaconCardShell` (Activity watchlist, Profile, child cards, beacon tile). Coordinate with the Activity screen plan; RQ3 must land before any other screen's card bead.
- Risk: RQ4 changes the shared header used by child request cards (Request screen). Defaults keep the old look there; the Request screen plan restyles it later.
- Risk: the ListView narrow+2x trap: larger card text can unbuild items below in widget tests. Use `tester.view` 390×844@1 and `ensureVisible`/scroll in tests.


## Request (#1384)

Route `#/beacon/view/<id>?tab=now|people` (users see **Request**; code stays `beacon_view`). Builds on the theme plan `docs/plans/redesign-b2-theme-tokens-plan.md` (tokens §2–§4, component themes §5, components §6, decisions D1–D6). Mockups: `b2-request-mobile-light`, `b2-request-mobile-dark`, `b2-request-desktop-light`, `b2x-request-mobile-light` (canvas pages B2 / B2x). Critique: me. Review: Astra (gpt-6-astra, low), no fallback needed.

### Purpose & states covered

The Request page is where the author makes decisions (offers, next step, reach, closing) and where an invited person decides whether to help. States from the ticket:

1. Own Request with 1 pending offer: Overview ("1 offer to review", Review offers, Forward, chat).
2. The same, People tab ("Willing to help (1)", Accept / Decline).
3. Own open Request, no offers ("Looking for helpers · no offers yet").
4. Closed Request (Closed, Outcome: Completed).
5. Incoming Request seen by an outsider (`BeaconShowcaseSurface`: Offer help, Follow, Forward; no tabs).
6. Details sheet (by Dec 23, Translation, description).

Plus states the HUD already handles that the screenshots don't show, all of which the redesign must keep: plan NOW line, blocker, enough help, final check (review open / ends at), helper's own offer pending, declined offer notice, post-origin participant, child of a parent Request.

### Findings

Merged from `critique.md` and `astra.md`. **[A]** marks Astra-originated or Astra-corrected items.

**Identity and hierarchy**

- F1. Overview has no Request identity. Title and status sit only in the app bar (18 px, ellipsised on mobile when a category tile is present), and date and place are missing. The body opens with a utility row ("Review 1 offer").
- F2. Desktop puts the Request title over the **chat** column; the detail pane starts with a lone owner avatar and ⋮. The detail pane is headless while the chat carries the Request's name.
- F3. Status is primary-blue text, so it reads as a link. The lifecycle part and the decision part ("1 offer to review") are not distinguished.
- F4. Desktop split is upside down: a ~690 px chat holding one bubble, beside a ~460 px detail pane. B2: Discussion 400 px, detail takes the rest.
- F5. **[A]** Identity must not invent metadata. Show only what the Request has (photos, date, place, tags). The exact address keeps its visibility rules (coordinates are shown only where the current Details sheet / pinned facts may show them).

**Primary action per state**

- F6. **[A corrected]** Overview hides the pending offer behind navigation: a "Review 1 offer" row and a filled "Review offers" button both just open People. The fix is an inline decision panel. The status line and the People badge may stay, because they serve different scanning contexts, but the duplicate *controls* go.
- F7. Two stacked full-width 52 px buttons (Review offers + Forward) duplicate the rows above them. Only one filled action per state.
- F8. Own + no offers: full-width Forward plus a grey sentence repeating it ("Live in the Field, sent to nobody yet. Forward it to someone.").
- F9. **[A corrected]** Incoming: Offer help spans the width and Follow + Forward share a row. That is fine structurally, but the secondaries are heavy outlined buttons, "HELPING · Nobody yet. Be the first" is a dead label, and on desktop the action bar is pinned to the viewport bottom, ~600 px from the content.
- F10. Closed: "No helpers yet" is the first line of a Completed Request. The outcome is laid out as a raw eyebrow section. **[A]** Don't infer helpers from completion: show contributors only when known.

**Counters vs content**

- F11. "No helpers yet" uses an orange/amber people icon, i.e. warning colour for a neutral fact.
- F12. People tab: "Active helpers (0)" while the list shows "You · Author". The count disagrees with the content (binding BRIEF rule).
- F13. The People tab badge is error-red for a pending decision. Use the attention badge (tertiary).
- F14. Closed: "Forwards (2)" is a muted label with no people and no action.

**Rows and density**

- F15. HUD rows mix a 12 px uppercase inline label ("NEXT STEP") with a 14 px muted instruction ("Tap the pencil to set one") and a pencil. The counters row packs two unrelated chips ("No helpers yet", "Address & details") and wraps in RU.
- F16. Questions is a 3-line explainer plus "No questions yet" on every visit. **[A]** Keep the audience explanation, but accurate ("People who can see this Request can read the questions and answers", matching server policy), and only in the empty state and the Questions composer.
- F17. Child requests: heading + outlined "+" + "No child requests yet" take ~110 px for nothing.
- F18. "ABOUT" + description + a bold "Details" link, whose sheet repeats the description. "Address & details" (pin) and "Details" are two similar entries. **[A]** Retire the Details sheet only once every field has a visible home. Pinned facts (coordination information, permission-aware) stay a separate entry.
- F19. Desktop Details: a floating 700×120 slab with no title row or close button.

**Surfaces, type, controls**

- F20. Everything is flat on one background; hairlines are the only structure. Dark is one navy plane. B2: `bg` → `card` groups → `inset` quotes.
- F21. Mobile tabs carry 16 px labels plus icons (the lightning icon means nothing). B2: text tabs at 14 px with a 3 px indicator.
- F22. Buttons are 52 px tall with 8 r corners. B2: 40 px visible, full radius. **[A]** The hit area stays ≥ 48 px.
- F23. Offer card (People): "Forwarded by you" is a cyan chip, Decline is red text, and Accept is a pale tonal pill. Accept's styling is semantically wrong (it is the decision); the colour noise comes from the chip and the red text.
- F24. "Tag from participants" is centred primary link text above all sections: a secondary tool in primary position. **[A]** Don't reduce it to an unexplained icon; keep a labelled entry.
- F25. People sections are accordions with "(N)"; some sections with content start collapsed. **[A]** No arbitrary row-count rule: sections with content start open, and long lists get "Show all".
- F26. `HelpOfferTile` (pending) shows an empty "Role / No role yet / Edit role" block before the message. **[A]** Remove the *empty* role form from pending offers, but keep existing role info and allow setting a role when it helps negotiate.
- F27. The admission explanation ("Helpers you accept join this Request's shared discussion. There are no private chats.") is permanent copy under the card. **[A]** It must stay next to the Accept decision (mobile included), shorter. A desktop chat footer alone is not enough.

**Missing behaviour [A]**

- F28. Decision integrity: Accept/Decline need a submitting state, duplicate-tap prevention, failure recovery, and handling for offers withdrawn or decided elsewhere (realtime). The person's name stays in the button's semantics label.
- F29. Order of pending offers: **oldest first** (newest-first buries older offers). Never swap the displayed offer while the user is acting. After a decision, show a confirmation and an explicit "Next offer".
- F30. After acceptance: helpers, pending count, People and Discussion update together, plus a clear "Open discussion".
- F31. Stale decisions: when the Request closes, reaches enough help, or enters final check during review, the decision buttons disable with a reason.
- F32. A11y: reading order follows the visual order; count and status changes are announced; colour never carries meaning alone; visible focus; independent pane scrolling on desktop. Below the split threshold, fall back to the mobile tab model before either pane becomes unusable.
- F33. Motion: no animated card removal that slides the next Accept under the pointer; honour reduced motion; sticky bars respect keyboard and safe-area insets; tab scroll positions are preserved.

**Astra items rejected**

- "Show the offer's full message or explicit expansion": accepted as a clamp (4 lines + "More"), not a new expansion component.
- "Restrained success treatment instead of goodContainer for closed": kept `goodContainer` (§2.5 defines it exactly for positive outcomes); restraint comes from a small card, not a full-bleed banner.

### Target design per state

Shared anatomy:

- **Mobile (390).** Top bar: back · ⋮ (Share link stays in ⋮, no new icon), `appBarHeight`, `bg` colour, collapses on scroll. The scrolling **identity header** in the body:
  - line 1: `TenturaStatusPill` (lifecycle, e.g. "Looking for helpers") + attention text when a decision waits ("1 offer to review", `attention` colour, `labelLarge`), else muted state text;
  - line 2: title in `TenturaText.detailTitle`, wrapping up to 3 lines;
  - line 3: meta row with icon+text items (date, place when visible to the viewer, capability tags as 24 px tags), `metaItemGap`, wrapping;
  - optional photo strip from the Request's pictures (`TenturaPhotoCollage`, 16:9, only when the Request has pictures);
  - then text tabs (`TenturaUnderlineTabs`: Overview · Discussion · People + `TenturaCountBadge.attention` for pending offers, neutral for unseen people). The tabs pin when the header scrolls away.
- **Desktop (1440).** Rail (frame colour, FAB) | **Discussion pane 400 px** (`card` surface, 1 px `paneBorder`, `pane` radius, own header "Discussion" + participant subtitle "Only you so far" / "3 people", composer at the bottom) | **detail pane** (rest of the width, on `bg`). The detail pane owns the identity header at desktop sizes (title 36/42), meta as outlined chips, the tabs Overview · People, and ⋮ at the top end. Both panes scroll independently. The resize handle stays; its min widths are Discussion 360 and detail 560. Below that, use the mobile tab model.

**State 1, own + pending offers (Overview)** — mocks `b2x-request-mobile-light`, `b2-request-desktop-light`.

1. Identity header (attention text "1 offer to review").
2. **Offer to review panel**: `TenturaTechCard.attention`.
   - Eyebrow "OFFER TO REVIEW · N".
   - Avatar 40 + name (`titleSmall`).
   - Meta line: "Forwarded by you · 16 min ago", or the forwarder's name.
   - Message in `TenturaInsetBox` (attention inset), clamped at 4 lines + More.
   - **Accept** (`TenturaButtonStyles.attention`, filled) + **Decline** (outlined, neutral).
   - One-line admission note under the buttons ("Accepting adds them to this Request's discussion").
   - With N > 1: shows the **oldest** pending offer, plus a trailing text button "N−1 more · Review all" → People tab.
3. **Status card** (`TenturaTechCard`, `divider` between rows). Uniform 2-line info rows: leading icon 24 (`icon` colour), `titleSmall` label, muted `bodyMedium` value, trailing compact action.
   - Next step / NOW (plan) / blocker / final check: value = step text + attribution; trailing "Set" or "Edit".
   - Helpers: value "None yet — accept an offer to add one", or an avatar stack + names; tap → People.
   - Reach: "Forwarded to N people" + `TenturaAvatarStack` + "Live in the Field"; trailing tonal compact **Forward**.
   - Pinned facts: shown only when facts exist, "Pinned · N" → pinned facts sheet; this replaces "Address & details".
4. **About card**: `sectionTitle` "About" + description (`bodyLarge`, clamp 6 + More).
5. **Questions card**: "Questions" + `TenturaCountBadge.neutral` (`messageCount`) or attention when `unreadCount > 0` for the author; one-line audience note only when empty; chevron → Questions.
6. **Child requests row**: "Child requests · none yet" + trailing text "+ Create"; groups appear as today when they exist.
7. Desktop: the attention panel spans the full width of the detail pane. Below it, two columns (`cardGap`): left = status card + child requests row; right = About + Questions.

No filled primary button except Accept. The "Review 1 offer" YOU row and the "Review offers" filled button are removed while the panel is shown.

**State 2, own (People tab)**

Sections in order, each a `TenturaSectionHeader` with a count badge:

1. **Offers to review · N** (attention badge): pending `HelpOfferTile`s as attention cards, oldest first; each has its own Accept (filled attention) / Decline (outlined) and the one-line admission note.
2. **Helpers · N** (neutral; **the author is not counted**): accepted helpers as `card` rows; role editing lives here.
3. **Forwards · N** (neutral) + trailing "Show in Field" icon button with tooltip (replaces the bare graph icon).
4. **Author**: a separate one-row card ("You · Author").

"Tag from participants" becomes a labelled text button in the People tab's header row, at the trailing end. Sections with content start open, and long lists show 5 rows + "Show all".

**State 3, own open, no offers** — no attention panel. Identity header (muted "no offers yet"). The status card's Reach row reads "Not sent to anyone yet · Live in the Field" (the Field part only when true) with a **filled Forward**, the single filled action. The `beaconLiveSentToNobodyHint` sentence is removed (merged into the row). Then About, Questions and Child requests as in state 1.

**State 4, closed / completed**

1. Identity header with pill "Closed" (neutral) + muted "Completed · 01:11".
2. **Outcome card**: `goodContainer` small card with a check icon, "Completed", completion time, contributors (avatar stack + names) only when known, and the note "No new offers or messages. The discussion stays readable."
3. About.
4. Questions (read-only copy).
5. "Forwarded to N people" row with an avatar stack, no action.
6. Empty helpers / next-step rows hidden.

No filled action. In the Discussion pane (desktop) / tab, the composer is replaced by the read-only footer ("This discussion is read-only", existing copy).

**State 5, incoming outsider (showcase, no tabs)**

1. Same identity header, built by the shared header widget. The author line goes under the title: avatar 24 + name + "via Joris" provenance (existing `_ViaLine`).
2. About.
3. Helpers info row ("Nobody yet — you'd be the first" / avatar stack).
4. Questions card (prominent variant: asking before offering is the point, #526).
5. Actions:
   - Mobile: sticky bottom action area (`card` surface, top `divider`, safe-area aware) with **Offer help** (filled, full width) + Follow and Forward as icon+label text buttons on one row.
   - Desktop: the content column is `contentMaxWidth` 720, actions sit directly under the content (not viewport-pinned), and no Discussion pane is shown.
   - After offering: the CTA area turns into the offer's status line + Edit / Withdraw (existing actions).

**State 6, Details** — retired from the Request page once the header shows schedule, place (visibility rules kept), tags and pictures, and About shows the full description. The `showBeaconViewDetailsSheet` callers in `beacon_now_surface.dart` and `beacon_operational_header_card.dart` go away. `inbox_watchlist_row.dart` keeps the sheet, restyled: title row with a close button, `pane` radius; on desktop it opens as a side sheet (`showTenturaAdaptiveSheet` expanded variant) with focus restore.

Light/dark: every card sits on `bg`, never `card` on `card`. Dark attention panel = `attentionContainer` #5A2A20 with an `attentionInset` quote + border. The orange "no helpers" icon becomes the neutral `icon` colour.

### Change list

| # | Change | Widget / file to evolve | DS used | Flag |
|---|---|---|---|---|
| C1 | Identity header moves from the app bar into the body (mobile) / the detail pane (desktop); one shared widget for insider + showcase | evolve `BeaconViewAppBarTitle` + `BeaconViewStatusBottom` (`features/beacon_view/ui/widget/beacon_view_app_bar_title.dart`) into `BeaconDetailHeader` (same file, renamed); `BeaconShowcaseSurface._AuthorAndStatus` is deleted and replaced by it; app bar keeps back + ⋮ only (`beacon_view_screen.dart` `_buildAppBarTitle`) | `TenturaStatusPill`, `TenturaText.detailTitle`, meta row (`iconTextGap`, `metaItemGap`), tags, `TenturaPhotoCollage` | layout only; no copy change |
| C2 | Photo strip from Request pictures | reuse `BeaconImageGallery` (`ui/widget/beacon_image_gallery.dart`) by rendering it through `TenturaPhotoCollage`/`TenturaPhoto` inside `BeaconDetailHeader`; `BeaconDefinitionBody`'s gallery is the same widget | `TenturaPhoto*` | neutral |
| C3 | Text-only tabs with attention badge; tabs pin under the scrolled header | `BeaconSurfaceTabs` (`beacon_surface_tabs.dart`), `BeaconPlanTabBadge` → `TenturaCountBadge.attention/neutral`; `_buildTabRow`/`_buildTabbedContent` in `beacon_view_screen.dart` move the header + tabs into a `NestedScrollView`/sliver header | `TenturaUnderlineTabs` (U9) | neutral |
| C4 | Desktop split: Discussion 400 px pane with own header; detail pane owns header + ⋮; min widths 360/560; below threshold use tabs | `_buildExpandedSplitBody`, `_splitNowPaneWidth`, `_splitNowPaneAppBar` (`beacon_view_screen.dart`); Discussion header inside `BeaconRoomSurface` (`beacon_room_surface.dart`) keeps `BeaconInvolvedPeopleFacePile` as subtitle | `discussionPaneWidth`, `paneBorder`, `pane` radius, `frame` | behaviour-neutral; new l10n `requestDiscussionPaneTitle` ("Discussion" / «Обсуждение»), `requestDiscussionOnlyYou` ("Only you so far" / «Пока только вы») |
| C5 | Offer to review attention panel on Overview (oldest pending first, "+N more · Review all", admission note, submitting/disabled/withdrawn states) | new section in `BeaconNowSurface` built from **`HelpOfferTile`** with a new `HelpOfferTilePresentation.attentionPanel` (`help_offer_tile.dart`); Accept/Decline call the existing `BeaconViewCubit` / `HelpOfferTileSheetCubit` actions; remove the `beaconHudYouAuthorReview` row + the `reviewOffers` filled button from `BeaconHudPinnedBlock` / `_HudActionRail` (`beacon_operational_header_card.dart`) while the panel shows | `TenturaTechCard.attention`, `TenturaInsetBox`, `TenturaButtonStyles.attention`, avatar 40 | behaviour-changing (Accept inline on Overview). l10n: `requestOfferToReviewEyebrow` ("Offer to review · {count}" / «Отклик на рассмотрении · {count}»; plural), `requestOffersMoreReviewAll` ("{count} more · Review all" / «Ещё {count} · Все отклики»), `requestOfferAdmissionNote` ("Accepting adds them to this Request's discussion" / «После принятия человек попадёт в обсуждение запроса»), `requestOfferNoLongerAvailable` ("This offer was withdrawn" / «Отклик отозван»), `requestOfferNext` ("Next offer" / «Следующий отклик») |
| C6 | Status card: uniform info rows; Forward moves into the Reach row; live-sent-to-nobody merged; "Address & details" becomes "Pinned · N" (only with facts); helpers icon neutral | `BeaconHudPinnedBlock` (`_LabeledLine`, `_HudCounters`, `_HudCounter`) and `beacon_hud_plan_rows.dart` (`_PlanRowFrame`) evolve to one row anatomy; `BeaconOperationalHeaderCard._HudActionRail/_HudActionStack` lose the full-width buttons (Forward → Reach row trailing; other author actions stay in ⋮ / status sheet); forwards meta line + `isLiveSentToNobody` sliver in `beacon_now_surface.dart` fold into the Reach row | `TenturaTechCard`, `divider`, `iconSize`, compact tonal button | copy: replace `beaconHudStepLabel` uppercase inline with `beaconHudEditCurrentLineTitle` ("Next step") label + new `requestStepNotSet` ("Not set yet" / «Не задан»); `requestReachForwardedTo` ("Forwarded to {count} people" / «Отправлено {count} людям»; plural), `requestReachNotSent` ("Not sent to anyone yet" / «Ещё никому не отправлен»), `requestReachLiveInField` ("Live in the Field" / «Виден в Поле»), `requestPinnedFacts` ("Pinned · {count}" / «Закреплено · {count}»), `requestHelpersNoneYet` ("None yet — accept an offer to add one" / «Пока нет — примите отклик»). Drop `beaconHudStepEmptyEditable`, `beaconLiveSentToNobodyHint` after migration |
| C7 | About card (clamp + More), Questions card (count badge, empty-only audience note), compact Child requests row | `BeaconHudEssenceSection` (`beacon_hud_sections.dart`), `BeaconLobbyEntryRow` list variant (`features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart`, uses `BeaconLobbyAccess.messageCount/unreadCount`), `BeaconChildRequestsSection` empty state (`beacon_child_requests_section.dart`) | `TenturaTechCard`, `TenturaSectionHeader`, `TenturaCountBadge` | copy: `requestQuestionsAudience` ("People who can see this Request can read the questions and answers" / «Вопросы и ответы видят все, кому виден запрос»), `requestChildRequestsNone` ("none yet" / «пока нет»), `requestChildRequestsCreate` ("Create" / «Создать»). No latest-question preview (needs a query: out of scope, see risks) |
| C8 | Retire the Details sheet on the Request page; keep it (restyled, side sheet on desktop, close button) for the inbox watchlist | remove callers in `beacon_now_surface.dart:517`, `beacon_operational_header_card.dart:193`; restyle `showBeaconViewDetailsSheet` (`beacon_view_details_sheet.dart`); `beaconViewHasDetailsContent` stays for the watchlist | `pane` radius, `showTenturaAdaptiveSheet` | behaviour-changing (entry removed after its content moved) |
| C9 | Closed state: outcome card, hide empty helpers / next-step rows, forwards row with stack, read-only composer footer | `BeaconHudOutcomeSection` (`beacon_hud_sections.dart`); `BeaconHudPinnedBlock` hides empty counters when `status` is closed; forwards line in `beacon_now_surface.dart` | `goodContainer`, `TenturaAvatarStack` | copy reuses existing outcome strings |
| C10 | Incoming showcase: shared header, body cards, helpers info row, bottom panel = 1 filled + 2 text buttons; desktop actions inline under content | `BeaconShowcaseSurface` (`_ShowcaseBottomPanel`, `_ShowcaseFacts`, `_FactRow`, `BeaconShowcaseTeamStrip`, `BeaconShowcaseDescription`) | `TenturaContentColumn` (720), `card`, text buttons | copy: `requestHelpersBeFirst` ("Nobody yet — you'd be the first" / «Пока никого — вы можете стать первым») replaces the "HELPING / Nobody yet. Be the first" pair |
| C11 | People tab: section order (offers → helpers → forwards → author), section headers + badges, author not counted, sections with content open, "Show all" after 5, "Tag from participants" as a trailing labelled button, "Show in Field" icon button | `BeaconPeopleTabBody` (`beacon_people_tab_body.dart`: `AccordionExpansionGroup/Tile` usage, `sectionHeaderStyle`, `_PendingOffersFooter`, `_ObserverActiveHelperTile`) | `TenturaSectionHeader`, `TenturaCountBadge` | behaviour-changing (count excludes author; default-open). l10n: `requestOffersToReviewSection` ("Offers to review" / «Отклики»), `requestHelpersSection` ("Helpers" / «Помощники»), `requestShowAll` ("Show all" / «Показать все»), `requestShowInField` ("Show in Field" / «Показать в Поле»); retire "Active helpers (N)" copy |
| C12 | `HelpOfferTile` pending anatomy: avatar · name · "forwarded by you · 43 m ago" (meta, no chip) → message in inset → Accept (attention filled) / Decline (outlined); empty role block hidden for pending, existing role shown, role editing on accepted helpers | `HelpOfferTile` (`help_offer_tile.dart`: `_DirectForwardChip` becomes a meta line; `_AuthorAdmissionFooter`) | `TenturaInsetBox`, `TenturaButtonStyles.attention` | behaviour-neutral (role editing kept, moved) |
| C13 | Decision integrity: submitting state, disable both buttons while in flight, error snackbar with retry, realtime withdrawn/decided-elsewhere → card shows reason, stale-state disable (closed / enough help / final check) | `HelpOfferTile` footers + `BeaconViewCubit` accept/decline paths (`beacon_view_cubit.dart`); no new cubit | — | behaviour-changing (guards); l10n `requestOfferDecisionClosed` ("This Request no longer takes offers" / «Запрос больше не принимает отклики») |

### REUSE CONTRACT (blocking, copy into every bead's acceptance)

- Evolve, never duplicate: `BeaconViewAppBarTitle` → `BeaconDetailHeader` (the old name must not survive as a second header); `HelpOfferTile` (the attention panel is a presentation of it, not a new offer card); `BeaconHudPinnedBlock` + `beacon_hud_plan_rows.dart` (one info-row anatomy, no second row widget beside `_LabeledLine`/`_PlanRowFrame`); `BeaconOperationalHeaderCard`; `BeaconHudEssenceSection`; `BeaconHudOutcomeSection`; `BeaconLobbyEntryRow`; `BeaconChildRequestsSection`; `BeaconShowcaseSurface`; `BeaconPeopleTabBody`; `BeaconSurfaceTabs`; `BeaconRoomSurface`; `BeaconImageGallery`; `showBeaconViewDetailsSheet`.
- The showcase header and the insider header are the same widget (`_AuthorAndStatus` deleted).
- No new cubit for decisions: reuse `BeaconViewCubit` / `HelpOfferTileSheetCubit` actions.
- Design-system only: `context.tt`, `TenturaText`, Tentura components from the theme plan (`TenturaTechCard(.attention)`, `TenturaInsetBox`, `TenturaStatusPill`, `TenturaCountBadge`, `TenturaSectionHeader`, `TenturaPhoto*`, `TenturaAvatarStack`, `TenturaButtonStyles.attention`). No raw colours, radii, insets or font sizes (lints).
- The verifier rejects a diff that adds a Widget subclass duplicating any class above. The last bead lists every new Widget subclass and what it extends.

### Beads

All client-only, Alloy (medium/complex UI). Theme units: U1 palette, U2 type, U3 tokens, U4 buttons/badges, U7 cards/inset, U8 avatars, U9 tabs, U10 photo/status pill/section header. Every bead: wrapped tests (`scripts/run_with_test_cleanup.sh`), structural widget tests, no goldens, no source-reading gate tests; en+ru ARB + regenerated l10n; RU at 375×667 with text scale 1.3 shows no overflow (widget test with `tester.view` size + `textScaler`).

| Bead | Scope (changes) | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| R1 Header | C1, C2 | medium | U2, U3, U7, U10, D1 | Insider Overview (mobile) shows `BeaconDetailHeader` in the body with pill, wrapped title (`detailTitle` style), meta items present only for fields the Request has (test with/without schedule, coordinates, tags, pictures); app bar has no title text; showcase uses the same widget (finder by type in both); `_AuthorAndStatus` removed; no address shown when coordinates aren't visible to the viewer (existing visibility test still green) |
| R2 Tabs | C3 | medium | R1, U9, U4 | Tabs are text-only (no icons), People tab shows `TenturaCountBadge` attention variant when `unansweredHelpOffersCount>0`; header scrolls away and tabs stay pinned (scroll test: tab row's top == app bar bottom after scrolling 600 px); per-tab scroll position preserved on switch |
| R3 Desktop split | C4 | complex | R1, U3, U5 | At 1440×900: Discussion pane width 400 ± handle, has header "Discussion"; detail pane contains `BeaconDetailHeader` and ⋮; chat pane has no Request title; at width < 360+560+handle the tab model is used; panes scroll independently; focus order chat → detail (#415 test stays green) |
| R4 Offer panel | C5, C13 | complex | R1, U4, U7, U8 | With 1 pending offer: Overview shows the attention panel with name, message, Accept, Decline and the admission note; no "Review offers" button and no `beaconHudYouAuthorReview` row present; with 3 offers shows the oldest + "2 more · Review all" (tap selects People); Accept in flight disables both buttons; failure shows retry; a withdrawn offer (cubit state update) shows `requestOfferNoLongerAvailable`; closed/final-check state disables with `requestOfferDecisionClosed` |
| R5 Status card | C6 | complex | R1, U7, U4 | Overview shows one card with rows Next step / Helpers / Reach (+Pinned only with facts); Forward appears once, inside the Reach row (filled when no offers pending, tonal otherwise); `beaconLiveSentToNobodyHint` text absent; plan NOW / blocker / final-check rows render through the same row widget (existing plan-row tests updated, still green); helpers icon uses `tt.icon` |
| R6 About / Questions / Children / Details | C7, C8 | medium | R5 | About card clamps at 6 lines with More; Questions card shows count badge from `messageCount` and the audience note only when 0; empty child requests = one row with Create; the Request page has no Details entry (finder absent) while the inbox watchlist still opens the sheet; the sheet has a close button |
| R7 Closed | C9 | medium | R5 | Closed+completed: outcome card present with completion time; contributors shown only when the outcome has them; no "No helpers yet" and no next-step row; the Discussion composer shows the read-only footer |
| R8 Incoming | C10 | medium | R1, U4 | Outsider view: one filled button (Offer help); Follow and Forward are TextButtons; helpers row text `requestHelpersBeFirst` when 0; at 1440 the actions are inside the scroll content directly under the last card (not a bottom-pinned bar); at 390 the action area is sticky and above the keyboard/safe area |
| R9 People sections | C11 | complex | R2, U10 | Section order offers → helpers → forwards → author; the helpers count excludes the author (state: author + 0 helpers → "Helpers" section absent or 0 with the author shown separately; never "(0)" beside a row); sections with content are expanded initially; >5 rows shows "Show all"; "Tag from participants" is a labelled button in the header row; the Forwards header has an icon button with tooltip "Show in Field" |
| R10 Offer tile anatomy | C12 | medium | R4, R9 | Pending tile: no "Role/No role yet" block when the role is empty; forwarder shown as meta text (no chip widget); message in `TenturaInsetBox`; Accept uses the attention style, Decline outlined; accepted-helper tile still offers Edit role |
| R11 Audit | duplicate-widget audit + 2-width screenshot sweep light/dark of states 1–6 attached to #1384 | simple | R1–R10 | Report lists every new Widget subclass with the class it extends; no class from the REUSE CONTRACT has a parallel twin; screenshots attached |

Order: R1 → R2 → R3 → R4 → R5 → R6 → R7 → R8 → R9 → R10 → R11 (one block, no interleaving with other screen epics).

### Risks / open owner questions

- Q1. **Inline Accept on Overview** (C5) is a behaviour change: today Accept lives only on People. Recommendation: **yes**, it is the screen's main decision and the B2 mockup the owner approved shows it. People keeps the full list.
- Q2. **Details sheet removal** (C8). Recommendation: remove it on the Request page only after R1/R6 land (dependency enforced); keep it for the inbox watchlist.
- Q3. **Latest question preview** in the Questions card (B2 mockup shows "Tom: Is there a lift?") needs a query for the latest lobby message. Recommendation: defer; ship count + unread first, and file a follow-up if the owner wants the preview.
- Q4. **Status pill** depends on theme decision D1 (pill allowed in detail headers). Recommendation: D1 = yes; if no, R1 falls back to status text + attention text.
- Q5. **Oldest-first offer order** (Astra). Recommendation: oldest first, with People listing all of them in the same order.
- Risk: `beacon_view_screen.dart` (1794 LOC) and `beacon_people_tab_body.dart` (1213 LOC) are large. R2/R3/R9 must keep their diffs local (extract helpers in the same feature folder; no new parallel screens).
- Risk: bigger text (body 16) plus the header in the scroll body changes many widget-test finders (`find.text` on the app bar title). Update the tests to the header's finder key; don't keep a hidden duplicate title.
- Risk: the 1brc badge epic touches `TenturaAvatar` / `TenturaCountBadge`. These beads run after 1brc and the theme epic.


## Activity (#1382)

Route `#/home/inbox`. The person's attention feed: the pinned **For you** zone first (decisions waiting on me), then a day-grouped stream of updates. Builds on the theme plan `docs/plans/redesign-b2-theme-tokens-plan.md` (tokens §2–§4, components §6, units U0–U12). Mockups: `b2x-activity-mobile-light`, `b2x-activity-mobile-dark` (canvas page B2x). Desktop has no mockup; it follows the B2 desktop pattern of `b2-requests-desktop-light` and `b2x-posts-desktop-light`. Review: own critique + Astra (gpt-6-astra, low), 2026-12-05.

Product rules that bind this screen and are **not** reopened here: `docs/features/request-attention.md`, especially §3 (three independent states), §4 (Dismiss all never answers anybody), §6 (one predicate for list and indicator; `for you.count = never` on the tab), §8a (object headlines on For you, past-tense tombstones, first-person register) and E17 (no × on an unanswered forward). Any rule change below is called out and must be written into that doc first (its §11 change control).

### States covered

From the ticket (single section §1) plus the states the code already renders:

1. For you with an unanswered forwarded Request (Forward / Follow / Offer help; Can't help in overflow).
2. For you with an author invitation (`ActivityInviteCard`: Accept / Can't make it).
3. Invite-accepted setup prompt: pinned single (`InviteAcceptedReceiptCard`) and collapsed ≥3 (`UpdatesCollapsedInvitePromptRow`, "5 people joined via your invites — set up access").
4. Day stream (Today / Yesterday / date): post replies (`PostAttentionRow`), invite accepted (`InviteAcceptedReceiptCard` in the stream), generic receipts (`UpdatesFeedTile` activityRow mode), linked-person forward (`LinkedPersonForwardCard`), grouped Request card (`RequestAttentionCard.grouped`), tombstones (`TombstoneRow`).
5. Empty: nothing ever / cleared but decisions remain / filtered (`ForYouEmptyState`, the three variants of request-attention §4).
6. Loading / load failure / load-more (`TenturaFirstLoadGate`, `UpdatesRefreshErrorRow`, `UpdatesLoadMoreIndicator`), plus the "N new" pill (`_ActivityNewItemsPill`).
7. Chrome: Dismiss all with undo and partial results, overflow (Watching (n), Rejected, Notification history), notification-permission banner (home shell).

### Findings

Own critique: `critique.md`. Astra-originated items are marked **[A]**.

1. **The notification-permission banner takes the top of the screen** (mobile: ~150 logical px, four lines and two buttons, above the top bar; desktop: a full-width sentence bar). It comes from the shell (`NotificationPermissionPromptFrame` in `home_screen.dart`), so it covers every home tab. B2 moves it into the shared **Finish setup** chip; Activity only hosts the chip. Astra ranks this #1 payoff.
2. **The forwarded Request card doesn't say who sent it or why me.** Line 2 is the author; the forwarder and the forward age are missing. The "@" glyph (`_ForYouIndicator`) means "addressed to you", but nobody will read it that way.
3. **The primary action is under-weighted.** Offer help is tonal, next to two text buttons of similar size. B2: one filled primary per card. [A] corrected me: the actions are not equal; Offer help is just not emphasised enough.
4. **The For you counter doesn't match the content.** "FOR YOU · 1" sits above two blocks (the collapsed invite prompt and the Request), because `activityForYouHeaderCount` counts offers only.
5. **The collapsed invite prompt doesn't look tappable** (`showChevron: false`, no icon, no avatars, plain strip). It also reads as a repeat of the "New member accepted your invite" rows below. [A]: they serve different purposes (an unfinished setup task vs a history receipt). Keep both, but make each one say what it is.
6. **Anonymous and wrong actors in the stream.** "New member accepted your invite" names nobody and shows a generic glyph. "Your post got responses" shows the *viewer's own* avatar (`PostAttentionRow` renders the beacon author, which is me on my own post).
7. **Row anatomy varies from row to row.** The age is on its own fourth line on the post row but top-right on the invite rows. × sits at different heights. Only the first Today row has a divider below it (`showDividerBelow`).
8. **Three surface treatments on one screen**: a bordered card, a borderless strip and bare rows on bg. Dark: the card is separated from bg only by its outline (no tonal step), and the glyph discs are muddy brown/teal.
9. **Section headers are tiny uppercase eyebrows** (`TenturaText.typeLabel`, `textFaint`): "FOR YOU · 1", "TODAY", "DEC 3". B2 uses sentence-case `sectionTitle` with a count pill.
10. **The top bar is crowded, and the bulk clear is its most prominent control.** "Dismiss all" is a primary text action beside the title, overflow and avatar. The title is `titleLarge`, not the B2 page title.
11. **Desktop alignment.** The title sits at the shell's left edge, the list column is centred ~230 px to its right, and Dismiss all / overflow pin to the far right edge. [A]: the column is roughly centred; the defect is that title, actions and column are disconnected.
12. **[A] The three states must stay separate visually**: unread (dot), decision pending (attention text, no ×) and dismissible history (×). Today a pending offer and a stale receipt look alike apart from the ×.
13. **[A] Accessibility.** Dismiss controls need accessible names that say what they dismiss ("Dismiss: Lena Smit accepted your invite"). Removal must be announced with Undo reachable. Focus must move predictably after a dismiss. Pending state must not rely on colour alone (the text "waiting for your answer" carries it). Visual buttons can stay 40 px as long as the hit area is 48. Row tap and trailing × must not overlap.
14. **[A] RU and text-size resilience.** With three action labels in one row ("Предложить помощь", "Переслать", "Следить"), 390 px will overflow. Reflow before going icon-only: tooltips aren't discoverable on touch.
15. **Unread dot on Yesterday rows is legitimate** ([A] corrected me: unread and recency are independent). Keep it.

Astra items rejected or adjusted:

- *"Line 1 = 'Joris forwarded you a request'" as the card headline*: adjusted. Request-attention §8a requires **object headlines on For you**. The Request title stays the largest text on the card. The forwarder goes on a meta-size provenance line above it, which also satisfies "forward note first" (§1 of the card spec).
- *Author invitation → single "Review invitation" primary, accept/decline in details*: rejected. Inline Accept / Can't make it is the shipped plan-D3 contract and the decision is cheap and clear. This is a restyle only.
- *Day counts = notification rows*: adjusted. Recommend **no counts on day headers** (open question Q2). A count on a history day reads as "unread", and request-attention §6 warns against counts that aren't obligations.

### Target design

**Mobile (390).**

- **Top bar**: `TenturaTopBar` action row (overflow ⋮, account avatar; no setup chip — merge decision X1: the chip lives only on Requests). Then the page title "Activity" (`pageTitle`) and the subtitle `"{n} for you · {m} updates"` (`bodyMedium`, muted). Each part is omitted at zero, and the whole subtitle is hidden when both are zero. Overflow menu: Watching (n), Rejected, Notification history, divider, **Dismiss all updates** (enabled only when a dismissible row exists; same undo / partial / nothing snackbars as today).
- **For you section**: `TenturaSectionHeader("For you", count: TenturaCountBadge.neutral(n))`, where n = visible actionable entries, counting a collapsed setup row as one. The section is omitted when n = 0 and the stream has rows (no empty For you block). Each pinned entry is its own card (`cardGap` between):
  - *Forwarded Request* (`RequestAttentionCard.pinned`, `TenturaTechCard`): row 1 = forwarder avatar 24 + "Joris Bakker · 2 h" (`bodyMedium`; name 600; "forwarded to you" as the semantics label). Row 2 (if any) = forward note as `TenturaInsetBox` quote (`bodyLarge`, max 3 lines). Row 3 = Request preview in `TenturaInsetBox`: leading 64 px `TenturaPhoto` thumbnail or 44 px category tile, title `cardTitle` (max 2 lines), meta "Author · Sun 8 Dec" with 20 px author avatar. Row 4 = actions: start-aligned `TextButton.icon` Forward and Follow (20 px icons), end-aligned **filled** Offer help. Can't help stays in the card overflow ⋮. No ×, no "@" (the provenance row carries the meaning). RU reflow: when the row doesn't fit, Offer help moves to its own full-width row under Forward / Follow (still labelled; never icon-only).
  - *Author invitation* (`ActivityInviteCard`): same shell. Row 1 = inviter avatar 24 + "Anna Visser invites you to help · 1 h". Row 2 = note quote (inset). Row 3 = Request preview (as above). Actions: text "Can't make it" + filled "Accept".
  - *Setup prompt, single* (`InviteAcceptedReceiptCard` pinned): avatar 40 + "Lena Smit joined via your invite" (`titleSmall`) + meta "Set what Lena can see · 1 d" + tonal "Set up access" (40 px). *Collapsed ≥3* (`UpdatesCollapsedInvitePromptRow`): one card row with a 24 px avatar stack (max 3, then "+N"), "Set up access for 5 people" (`titleSmall`), meta "Joined via your invites this week" and a trailing chevron. The whole row is tappable (opens `PromptBatchSheet`, unchanged).
- **Day sections**: `TenturaSectionHeader("Today")` (sentence case, no count; see Q2). One `TenturaTechCard` per day holds its rows, with `divider` hairlines between **all** rows. Row anatomy (all stream row types):
  - leading: actor avatar 32 (circle) or a 2-avatar stack (24, ring) for multi-actor rows; type glyph only when there's no person (system events);
  - line 1: actor + verb (`bodyMedium`, actor 600), e.g. "Anna Visser offered help on";
  - line 2: object title (`titleSmall` 600, max 2 lines);
  - line 3: meta (`bodyMedium` muted, tabular age first): "35 min · Anna, Joris and 1 more";
  - trailing: optional 48 px `TenturaPhoto` thumbnail, then **either** × (dismissible) **or** chevron (decision pending: offer on my Request, obligation). Never both, never × on a pending decision;
  - pending decision: line 3 starts with a 6 px attention dot + "waiting for your answer" in `attention` (text carries the state, the dot is decoration);
  - unread: 8 px primary dot on the avatar's top-end (unchanged semantics).
  - *Post replies* (`PostAttentionRow`): replier stack (latest 2 distinct actors), "3 replies on your post", post title, "35 min · Anna, Joris and 1 more", post thumbnail when the post has a photo. On someone else's post the author keeps the leading slot.
  - *Invite accepted* (stream): joiner avatar, "Lena Smit accepted your invite", meta "You're now connected · 18 h". Name fallback order: loaded profile name → the placeholder name the inviter gave (the add-person flow, x7mr) → current generic copy.
  - *Tombstone* (`TombstoneRow`): glyph leading, past-tense sentence (§8a), meta age, ×. No actions.
- **Empty states** (`ForYouEmptyState`): centred in the column, 24 px glyph in a 48 px `inset` circle, `cardTitle` line + `bodyMedium` muted line, no buttons. The three variants keep their distinct copy. "Cleared" must not say "all caught up" while decisions remain (request-attention §4).
- **Load failure** rows use the same card shell with a text Retry. The "N new" pill keeps its behaviour, restyled as a 32 px `selection`-tonal pill.

**Desktop (1440).** B2 rail and frame (theme U5). One centred column, `contentMaxWidth` 720. The page title (44/48), subtitle, section headers and cards share the column's left edge. Finish setup chip and overflow sit at the column's end, on the title's action row. No side column ([A] agreed: Activity has no natural side summary). Rows show the hover toolbar (existing `_UpdatesFeedRowHoverToolbar`: mark read/unread) inside the row's end padding, never overlapping the ×.

**Light / dark.** Cards `card` on `bg` in both themes (the tonal-step rule). The provenance quote and preview use `inset`. In dark: `card` `#1F262D` on `#0E1216`, inset `#27313A`, and avatars on the §2.6 swatches (no brown/teal discs). Attention text in dark is `#FFB4A0`.

### Change list

Behaviour-neutral = layout/style only (B-N). Behaviour or copy change (B-C) needs en + ru ARB keys (names below are proposals) and a `docs/features/request-attention.md` note where it touches a rule.

1. **Top bar → `TenturaPageTitle`** (`features/inbox/ui/screen/inbox_screen.dart`, `InboxScreen.build`). Replace the `TenturaTopBar.of(… title: Text(l10n.inbox, style: titleLarge))` call with the root variant: title + subtitle + actions [Finish setup chip host, `_InboxOverflowMenu`, account]. B-C: new subtitle copy `activitySubtitleForYou(n)`, `activitySubtitleUpdates(m)`, joined with " · " in code.
2. **Dismiss all → overflow** (`_ActivityDismissAllButton` is removed as a bar action; `_InboxOverflowMenu` gains the item, with the same `_runDismissAll` / `_undoDismissAll` flow and the same enable rule). B-C: ARB `inboxDismissAllMenuItem` ("Dismiss all updates" / «Скрыть все обновления»).
3. **Desktop column alignment**: the title row renders inside the same `TenturaContentColumn` as the list (alignment `content`, not `fullWidth`, on expanded too). B-N.
4. **Section headers** (`activity_stream_view.dart`, `_ActivityStreamScrollBody` For-you header; `_ActivityStreamCell` `UpdatesFeedCellKind.header`): use `TenturaSectionHeader` in sentence case (drop `.toUpperCase()` and `TenturaText.typeLabel`). Day headers get no count. B-N (copy stays the same, case changes).
5. **For you count = visible actionable entries** (`activity_for_you_header_count.dart`, `activityForYouHeaderCount`): add `+1` when the collapsed prompt row shows, plus pinned prompt receipts. Keep the server aggregate while `hasMore`. B-C (rule): add a line to request-attention §6 ("For you section header counts visible pinned entries; a collapsed setup row counts once"). The tab indicator stays dot-only (`for you.count = never` is unchanged).
6. **Day groups as one card each** (`_ActivityStreamCell` / `flattenUpdatesFeed` consumers): wrap each day's rows in a `TenturaTechCard` (sliver-level decoration: first row gets top radius, last row gets bottom radius; or `DecoratedSliver` per day group) and draw `TenturaHairlineDivider` between every pair of rows. Fixes the stray single divider. B-N.
7. **Forwarded Request card anatomy** (`features/inbox/ui/widget/request_attention_card.dart`, `RequestAttentionCard` with `variant == pinned`): add the provenance row (forwarder avatar + name + age from `provenance` / `eventsPreview`), forward note as `TenturaInsetBox`, Request preview inset with `TenturaPhoto` / category tile, actions row (filled Offer help end, `TextButton.icon` Forward / Follow start, reflow to two rows when it doesn't fit). Remove `_ForYouIndicator` (keep its semantics label on the provenance row). The grouped variant keeps its event mini-cards; only shell, typography and dividers change. B-N except the "@" removal (B-C, no new copy; the semantics label is reused).
8. **Author invitation card** (`features/inbox/ui/widget/activity_invite_card.dart`, `ActivityInviteCard`): same shell and preview as 7, inviter provenance row, note inset, actions "Can't make it" (text) + "Accept" (filled). B-N.
9. **Setup prompt rows** (`features/updates/ui/widget/updates_feed_pane.dart`, `UpdatesCollapsedInvitePromptRow`; `design_system/components/tentura_attention_summary_row.dart`, `TenturaAttentionSummaryRow`): add `leading` (avatar stack) and turn the chevron on. Collapsed copy becomes "Set up access for {count} people" with the meta "Joined via your invites". The single pinned `InviteAcceptedReceiptCard` gets the tonal "Set up access" button and joiner-first copy. B-C: ARB `activityPromptCollapsedTitle(count)`, `activityPromptCollapsedMeta`, `activityPromptSingleTitle(name)`, `activityPromptSingleMeta(name)`. Retire `activityPromptCollapsedBatch` once unused.
10. **Stream row anatomy** (`features/updates/ui/widget/updates_feed_tile.dart`, `UpdatesFeedTile` with `activityRow: true`): the three-line layout above. The age moves into line 3. Trailing slot order: thumbnail → × or chevron. `_ActivityDismissControl` gets a 48 px hit area and a semantics label from the row headline (`activityDismissRowLabel(headline)`). `_LeadingAvatar` uses the 32 px activity actor size. B-C for the a11y label only.
11. **Post replies row** (`features/inbox/ui/widget/post_attention_row.dart`, `PostAttentionRow`): when the viewer is the post author, the leading slot shows the latest distinct reply actors (from `receipt.latestPreviewEvent` / preview events; no server change; when only one actor is known, show one avatar plus "and N more" from the event count). Line 1 "N replies on your post"; trailing post thumbnail via `TenturaPhoto` when the post has an image. B-C: ARB `postRowRepliesOnYourPost(count)`, `activityActorsAndMore(names, more)`.
12. **Invite-accepted stream row** (`features/updates/ui/widget/invite_accepted_receipt_card.dart`): headline with the joiner's name. Name fallback: loaded profile → placeholder name from the inviter's add-person entry (when the receipt or setup case exposes it; otherwise skip this step) → current fallback copy. B-C: ARB `activityInviteAcceptedNamed(name)` ("{name} accepted your invite"), `activityInviteAcceptedMeta` ("You're now connected").
13. **Pending-decision rows** (offer on my Request, obligations in `UpdatesFeedTile` / `RequestAttentionCard.grouped` when `onDismiss == null`): attention dot + "waiting for your answer" text in `attention`, trailing chevron instead of nothing. B-C: ARB `activityWaitingForYourAnswer`.
14. **Empty / failure / new-items pill** (`features/inbox/ui/widget/for_you_empty_state.dart`, `UpdatesRefreshErrorRow`, `_ActivityNewItemsPill`): restyle to the B2 tokens. Copy unchanged. B-N.
15. **Finish setup chip host**: the shell's `NotificationPermissionPromptFrame` banner is replaced by `TenturaSetupChip` in `TenturaPageTitle` on every home root. That work is owned by the **Requests screen plan** (shared bead); Activity only passes the chip into its top bar (change 1).

### REUSE CONTRACT (blocking, copy into every Activity bead's acceptance)

Evolve in place, never add a parallel widget: `InboxScreen`, `_InboxOverflowMenu`, `ActivityStreamView` / `_ActivityStreamScrollBody` / `_ActivityStreamCell`, `RequestAttentionCard` (both variants), `ActivityInviteCard`, `InviteAcceptedReceiptCard`, `UpdatesCollapsedInvitePromptRow`, `TenturaAttentionSummaryRow`, `UpdatesFeedTile` (activityRow mode), `PostAttentionRow`, `TombstoneRow`, `LinkedPersonForwardCard`, `ForYouEmptyState`, `TenturaSectionHeader`, `TenturaCountBadge`, `TenturaTechCard`, `TenturaInsetBox`, `TenturaPhoto`, `TenturaAvatar` / `TenturaAvatarStack`, `TenturaPageTitle`, `TenturaSetupChip`. Don't fork Updates-screen rows: the Notification history screen (`UpdatesScreen` / `updates_feed_pane.dart`) shares `UpdatesFeedTile` and must keep working, with the `activityRow` flag selecting the Activity anatomy. No new card, row, header or pill class in `features/inbox/**` or `features/updates/**`. The verifier rejects a diff that adds one. Design-system tokens only (`context.tt`, `TenturaText`, `Tentura*`). Regenerate l10n after ARB edits.

### Beads

All beads depend on the theme block: U1 (palette), U2 (type), U3 (tokens), U4 (buttons/badges), U7 (cards/inset), U8 (avatars), U10 (photo/section header/setup chip), and U6 for ACT-1. They run in this order as one contiguous block.

| # | Bead | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| ACT-1 | Activity chrome: root top bar with subtitle, Dismiss all moved to overflow, desktop title in the content column | medium | U6 | Widget tests: `TenturaPageTitle` present with title "Activity"; subtitle text for (1 for you, 5 updates), (0, 5) → "5 updates", (0, 0) → no subtitle; overflow contains "Dismiss all updates", disabled with no dismissible rows; tapping it runs the existing dismiss flow (undo snackbar asserted); no `TenturaTextAction` "Dismiss all" in the bar; at 1440 the title's left x equals the first section header's left x (±1). en+ru ARB keys present. `activity_chrome_test.dart` updated, not deleted. REUSE CONTRACT. |
| ACT-2 | Section structure: sentence-case headers, For you count = visible entries, day groups as one card with dividers between all rows | medium | U3, U7, U10 | Tests: For you header count = 2 with one offer + collapsed prompt; = aggregate while `hasMore`; day header text not upper-case and has no count badge; every row in a day group except the last has a divider below; a day group renders inside one card surface (`TenturaTechCard` ancestor). request-attention.md §6 line added. `activity_for_you_header_count_test.dart` updated. REUSE CONTRACT. |
| ACT-3 | Forwarded Request card: provenance row, note inset, preview with photo/category tile, filled Offer help, reflow, "@" removed | complex | ACT-2, U4, U8, U10 | Tests: pinned card shows forwarder name + age before the title; title is the largest text style on the card (`cardTitle`); exactly one `FilledButton` (Offer help); Forward / Follow are `TextButton`s with icons; no `_ForYouIndicator` / "@" text; at 360 px width with RU locale and 1.3 text scale no overflow and Offer help moves to its own row; no × on the pinned card (E17 kept); Can't help still in overflow and opens the rejection dialog. Grouped variant tests stay green. REUSE CONTRACT. |
| ACT-4 | Author invitation + setup prompt rows: invitation card on the ACT-3 shell; single prompt with "Set up access"; collapsed row with avatar stack, chevron, new copy | medium | ACT-3 | Tests: invitation shows inviter name, note, "Accept" filled + "Can't make it" text; collapsed row (count 5) shows "Set up access for 5 people", ≤3 avatars + "+2", a chevron, opens `PromptBatchSheet` on tap; single prompt shows joiner name and a "Set up access" button. en+ru ARB keys. REUSE CONTRACT. |
| ACT-5 | Stream rows: three-line anatomy, age in meta, trailing thumbnail then × or chevron, 48 px × with named semantics, pending-decision attention text, named invite-accepted rows | complex | ACT-2, U8, U10 | Tests: `UpdatesFeedTile(activityRow: true)` renders actor line / title / meta in that order, with the age inside the meta line; a dismissible row has a × with a ≥48 px hit box and a semantics label containing its headline; a pending-decision row has no ×, shows "waiting for your answer" and a chevron; the invite-accepted row shows the joiner's name when the profile is loaded; the Updates screen (non-activity mode) keeps its "7m ago" + ⋮ layout. en+ru keys. REUSE CONTRACT. |
| ACT-6 | Post replies row: replier avatars instead of own avatar, "N replies on your post", "Anna, Joris and 1 more", post thumbnail | medium | ACT-5 | Tests: on the viewer's own post the leading avatars are reply actors and never the viewer; on another author's post the author is leading; names line formats 1, 2 and 3+ actors (en+ru plural forms); thumbnail present only when the post has an image. REUSE CONTRACT. |
| ACT-7 | Empty, failure and new-items pill restyle + light/dark visual pass | simple | ACT-2 | Tests: the three `ForYouEmptyState` variants keep distinct copy; the "cleared" variant with a pending forward doesn't render the all-clear copy; retry row tappable. Screenshot sweep (shots.js) at 390 and 1440, light + dark, attached to #1382. REUSE CONTRACT. |

Size check: each bead touches 2–5 files. ACT-3 and ACT-5 are the largest (~300–400 LOC with tests).

### Risks and open questions

- **Large existing test surface** (`activity_stream_view_test.dart` 74 K, `activity_chrome_test.dart`, `for_you_empty_state_test.dart`, `issue_416_*`, `issue_609_*`). Several pin the bar's Dismiss all, the upper-case headers and age placement. Mitigation: each bead updates the tests that pin the changed layout and names them in its acceptance; no deletions without replacement.
- **Request-attention spec drift.** Changes 5 and 13 touch §6 / §3 wording. Record them in the doc in the same bead (change control §11).
- **Placeholder name for invite-accepted rows** may not be on the receipt. If it isn't, ACT-5 ships the profile-name path only and files a follow-up (no server change inside this block).
- **Q1: Dismiss all only in the overflow?** Recommendation: **yes**. It's a bulk clear, rarely used, already has undo. The B2 mockup and Astra agree.
- **Q2: Counts on day headers** (the B2 mockup shows "Today 2")? Recommendation: **no counts on day headers**, only on For you. History counts read as unread and break request-attention §6's "count obligations, not rows".
- **Q3: For you count includes the collapsed setup row?** Recommendation: **yes, once**. Counters must match visible entries ([A] agrees). Needs the §6 note.
- **Q4: Offer help on its own row on mobile always**, instead of only on overflow? Recommendation: **only when it doesn't fit**. EN fits on one row at 390; RU and large text reflow.


## Posts list (#1381)

Route `#/home/conversations`. Code: `features/inbox/ui/screen/conversations_screen.dart` (`ConversationsScreen`), `features/inbox/ui/widget/posts_tab_view.dart` (`PostsTabView`), `features/inbox/ui/widget/post_conversation_row.dart` (`PostConversationRow`, `_ParticipantsLine`, `_ConversationImage`), `features/inbox/ui/bloc/posts_cubit.dart` / `posts_state.dart` (`PostsFilter`), `features/inbox/domain/entity/post_summary.dart`, `features/post_view/ui/post_remaining_label.dart`. Mockups: `b2x-posts-mobile-light`, `b2x-posts-mobile-dark`, `b2x-posts-desktop-light`.

Builds on the theme plan `redesign-b2-theme-tokens-plan.md` rev 2: `TenturaPageTitle`, `TenturaTechCard`, `TenturaCountBadge.neutral`, `TenturaLifetimePill`, `TenturaPhoto` / `TenturaPhotoCollage` (beneath `BeaconImage`), `TenturaAvatarStack`, and the filter chip theme. Rev 2 rule: a post lifetime under 24 h uses `warn`, otherwise neutral. Coral is never used here, because nothing on this screen is a decision.

### Purpose and states covered

Posts are content-first and stories-like (owner, #248): short-lived (≤ 72 h from publish, shorten-only), forwardable, replies below. The list is a **feed of Post cards**, not a conversation inbox.

States in the ticket: Active with own post + replies + "Drafts: 1" (§1), desktop with a post open beside the list (§2), Drafts (§3). States from code that also need a design: Mine, Archived (closed or past deadline), forwarded post ("{author} · via {sender}"), addressed post ("{author} · to you"), muted, pinned, unread replies, no image / image, under 24 h, empty state per filter, load error.

### Findings

Critique (`critique.md`) merged with Astra (`astra.md`, gpt-6-astra low). [A] = Astra-originated or Astra-corrected.

1. **The row is a messenger conversation row**: forum glyph, "Your post ⏳ 3 d left", a 1-line root excerpt, "QV 2 people", last reply + age. The root text is cut to one line, so you have to open the post to know what it says. This contradicts #248's content-first decision.
2. **No author face.** Line 1 shows "Your post" or "X · via Y". The leading slot is a generic `Icons.forum_outlined` tile whenever there's no image, so all rows look the same.
3. **Media is reduced to a 40 px square** (`_ConversationImage`). The summary carries only `rootImageUrl`, so a real collage needs a data-contract change. [A] Ship a good single-image card first. Never fake a collage from one image.
4. **Lifetime is an emoji inside status text** (`postRemainingVisibleLabel` → "⏳ 3 d left"). The glyph varies by platform font and is read aloud as "hourglass not done". It also competes with the title.
5. **The Drafts entry is a bare `ListTile` "Drafts: 1"**: no affordance, colon count, misaligned with the rows.
6. **Filters hide in a title dropdown** (`TenturaTitleFilterControls`): one of four views is visible, switching takes two taps, and the control looks like part of the title.
7. **The notification banner** costs ~150 px on mobile above every home tab. Replacing it belongs to the Requests plan (RQ2). [A] Posts gets **no** Finish-setup chip, although all three B2x mockups show one. Requests Q1 keeps it on Requests only.
8. **No tonal step**: rows sit straight on the background in both themes, with nothing separating items.
9. **The unread count is an unlabeled grey badge** at the row end. B2: "3 replies · 1 new" in the footer, neutral.
10. **The participants line is a separate ~20 px tall target** with a tiny ringed stack. [A] A separate target is acceptable only if its real hit box reaches 48 px. Verify in code, not from screenshots.
11. **The last-reply excerpt is noise in a feed.** [A] Drop it from the card. The opened Post shows the conversation, and the "new" counter signals activity.
12. **Desktop**: a 440 px list pane, a hairline, and a "Choose a post to open it here" placeholder over 60 % of the screen. With a post open, the root text appears twice (bold 2-line header + root card).
13. **The selected row is a loud full-bleed `secondaryContainer` block** at radius 10.
14. **Top bar**: a 20 px title + dropdown, a bare "+", a ringed avatar. B2: action row + `TenturaPageTitle` "Posts" + muted summary.
15. **Drafts look like live posts** (grey "Draft" + 1-line excerpt + glyph). They need their own quieter variant with **Continue**.
16. **Dark**: the glyph tile `#2A3441` on `#0B1622` nearly disappears. The cyan avatar ring is the loudest thing on screen.
17. **Empty states**: one generic copy "Posts you started or were invited into will appear here" for every filter. Archive and Mine need their own copy. [A] Archive copy must respect shorten-only: "Posts appear here when their time ends", **not** "after 3 days".
18. **a11y**: emoji in the lifetime label. Spoken lifetime must be the full form "18 hours left". The countdown must not re-announce itself. The avatar stack needs one meaningful label.
19. **RU**: "Ваш пост ⏳ осталось 3 дн." + mute icon on one line truncates at 360 px. [A] A card alone doesn't fix it: specify wrapping order (body, lifetime and Open never clip; metadata and footer wrap to extra lines; the card grows).
20. [A] **Behaviour edges** the card must survive: a post that expires while visible flips to Archived in place (it is not removed under the finger) and is reconciled on refresh. A forward never implies a restarted lifetime. Feed position is preserved after Open, after Continue on a draft, and after returning from media.

Astra items rejected or deferred:
- "Mine = your **active** posts only". **Rejected for this epic.** Mine today includes your archived posts (`PostsState.visiblePosts`); changing that is behaviour outside a redesign. Archived cards in Mine carry the Archived tag. Filed as owner question Q3.
- "Define whether 'people' includes the author". Already defined by `postConversationShowsParticipantsLine` / `postConversationParticipantsLine`; keep it.
- Unread-clear semantics, reply-across-expiry error, deleted roots / lost access. Already handled by the Post screen and the server (post TTL epic lkkq). Out of scope here; the Post screen plan (#1385) covers the read-only composer.
- Skeleton loaders. **Deferred.** The current `TenturaCircularProgress` stays; skeletons are a cross-screen pattern, not a Posts item.

Owner-protected B2 choices not reopened: expressive page title, borderless cards, neutral-only counters here.

### Target design

**Mobile 390 (light + dark), Active** — `b2x-posts-mobile-light/dark` minus the setup chip:
- Root action row (`TenturaTopBar`, no title text): `+` (New post, tooltip "New post"), account avatar. No filter icon: the chips replace it. Sort is not offered (there is no sort today).
- `TenturaPageTitle` "Posts" (36/40), with the summary line under it in `bodySmall` muted: "{n} active · each lasts up to 3 days". In Drafts: "{n} drafts". In Archived: "Read-only after their time ends". Mine: "{n} by you".
- Filter chip row, scrolling horizontally if RU overflows: **Active · Mine · Drafts `n` · Archived**. Selected = `selection` fill + check; the Drafts count is `TenturaCountBadge.neutral`, shown only when n > 0.
- Feed: cards (`TenturaTechCard`, 24 r, padding 16, gap 12) on `bg`, 16 px gutters.

**Post card anatomy (Active)**:
1. Header row: 40 px circular author avatar · column [author name `titleSmall` + ownership tag "Your post" in `primary` `labelLarge` when `isAuthor` and the filter is not Mine; second line `bodySmall` muted: publish age ("Yesterday · 18:20"), plus provenance when forwarded ("via Joris") or addressed ("to you")] · top-end `TenturaLifetimePill` ("2 d left", neutral; `warn` under 24 h; "Archived" tag in the archive). Narrow/RU: the pill stays top-end; the name column wraps to 2 lines.
2. Body: root excerpt (`postRootExcerptForPlainPreview`, ≤ 280 chars from the server) in `bodyMedium` 16/24, `maxLines: 3`, ellipsis. Kept even when there is media.
3. Media (only when present): single image → `TenturaPhoto` 16:9 crop, 12 r, hairline. Multiple images (after PST-3) → `TenturaPhotoCollage` (1 large + 2 small, "+N" tile). No placeholder tile when there is no image.
4. Footer row: `TenturaAvatarStack` 24 px (≤ 4) + "4 people · 3 replies" `bodySmall` muted + `TenturaCountBadge.neutral` "1 new" when `unreadCount > 0` + muted glyph 18 px when `isMutedAt(now)` · trailing **Open** `TextButton` with a chat-bubble icon (48 px target). For own posts with not-opened/declined counts, those stay in the footer line (existing copy) and wrap to a second line if needed.
5. The whole card is tappable (same destination as Open). Semantics: one merged label (author, ownership/provenance, lifetime full form, excerpt, people/replies/new), Open excluded from the merge to avoid a double announcement.

**Draft card** (Drafts filter): header "Draft" eyebrow (`labelSmall`) + "edited 2 h ago" muted; body 3 lines (or "Untitled draft" when empty); image when present; footer: **Continue** `FilledButton.tonal` + overflow ⋮ (Edit, Delete with the existing confirm dialog). No lifetime, people or replies.

**Archived card**: same anatomy as Active, but the lifetime pill becomes a neutral "Archived" tag and the meta line ends with "ended 4 Dec" ("closed" stays for closed posts). The action is **View** (opens the read-only Post).

**Empty states** (`TenturaEmptyState`, restyled by U7): Active "No active posts" / "Share something with your trusted people. Posts last up to 3 days." + **New post**. Mine "You have no posts yet" + **New post**. Drafts "No drafts" / "Posts you save without publishing appear here." Archived "No archived posts" / "Posts appear here when their time ends." (no CTA). Load error keeps `ScreenLoadErrorPanel`.

**Desktop 1440** (`b2x-posts-desktop-light`, Astra-endorsed; see Q1): navigation rail (theme U5) + a **centred feed column, max 720**. Title 44/48 + summary at top-start, `+ New post` as a tonal button at top-end of the title row, chips below, then the feed with larger collages (8:3 feature). **No list | detail split**: Open pushes the Post route, and Back restores filter and scroll. **No side column in this epic** [A]: "Your active post" assumes a single active post, and Drafts is already a chip. A side column is a possible follow-up once there is real cross-post management to show. Regular width (600–1128): the same single column, gutters 24.

**Dark**: cards `#1F262D` on `#0E1216`; author avatars ringless; the "Your post" tag uses `primary` dark `#8DCDFF`; photo hairline at white 8 %.

### Change list

1. **Root chrome** (`conversations_screen.dart` `_buildList`): remove `TenturaTitleFilterControls` and `_showFilterMenu` from the top bar. Add `TenturaPageTitle.sliver` + summary at the top of the feed's scroll view. Behaviour-neutral (filters stay the same 4 values). New ARB keys: `postsSummaryActive` (plural count), `postsSummaryDrafts` (plural), `postsSummaryMine` (plural), `postsSummaryArchived`.
2. **Filter chips**: the Requests plan (RQ1) adds a private `_MyWorkFilterChips`. To avoid two chip rows, PST-1 **promotes it** to `design_system/components/tentura_filter_chip_row.dart` (`TenturaFilterChipRow<T>`: items with label + optional neutral count, selected value, onSelected, horizontal scroll, scroll-selected-into-view). Both Requests and Posts use it. If RQ1 has not landed when PST-1 runs, PST-1 creates the component and RQ1 must use it (the cross-plan note goes into both beads). Reuses `postsFilterLabel`.
3. **Drafts shortcut**: delete the `ListTile` "Drafts: n" in `PostsTabView`; the Drafts chip count replaces it. `postsDraftsCount` becomes dead → remove it from both ARBs. Behaviour-neutral (the same filter switch).
4. **Post card**: evolve `PostConversationRow` **in place** into the card. Rename to `PostFeedCard` in the same file, renamed to `post_feed_card.dart`, and update all imports and tests; the old class must not survive. Wrap it in `TenturaTechCard`. New header with `TenturaAvatar` (40, author, from `authorAvatar`/`authorId`), drop `_ConversationImage`. Body `maxLines: 3`. Footer: `_ParticipantsLine` evolves into `_PostCardFooter` (stack + counts + new badge + muted glyph + Open). Drop the last-message row (`lastMessageExcerpt` stays in the entity for Activity). Use `TenturaCountBadge.neutral` instead of `backgroundColor: tt.textMuted`. Selection highlight is removed together with the split (item 8). Behaviour change: the card no longer shows the last reply. New ARB keys: `postCardReplies` (plural), `postCardNewReplies` (plural, "1 new"), `postCardOpen`, `postCardView`, `postCardForwardedVia` (reuses `postConversationForwarded` semantics, split into the meta line), `postCardEndedOn` ("ended {date}"), `postLifetimeSemantics` (plural days/hours/minutes, full form).
5. **Lifetime**: the card uses `TenturaLifetimePill` fed by `postRemainingLabel` (no emoji) and `postLifetimeSemantics`; `warn` tone when `expiresAt - now < 24 h`. `postRemainingVisibleLabel` (⏳ text) stays for text-only contexts (Field labels, map), unchanged. Wrap the pill in `PostLifetimeTicker` so it keeps counting.
6. **Draft and Archived variants**: `PostFeedCard` takes a `variant` derived from `post.isDraft` / `post.isArchivedAt(now)` / `post.isClosed`. Draft: Continue (`FilledButton.tonal`) + the existing `_DraftAction` overflow. Archived: "Archived" tag + View. New ARB keys: `postDraftEyebrow`, `postDraftEdited` ("edited {age}"), `postDraftUntitled`, `postDraftContinue`, `postArchivedTag`.
7. **Empty states per filter** in `PostsTabView`: a `switch (state.filter)` over the existing `TenturaEmptyState`. The drafts-shortcut action stays for Active. ARB keys: `postsEmptyActiveTitle/Body`, `postsEmptyMineTitle`, `postsEmptyDraftsTitle/Body`, `postsEmptyArchivedTitle/Body`. Retire `postsTabEmpty` if it becomes unused.
8. **Desktop feed** (`ConversationsScreen`): remove `_canSplit`, the `Row` list | pane, `_NoConversationPane`, `TenturaListDetailSelection` usage, `_SelectedPostPruner` and `postPaneBuilder`. `_openPost` always pushes `PostViewRoute`. `registerConversationPane(_openMessageInPane)` returns `false` (or is removed), so Activity's open-message path falls back to pushing `PostViewRoute(id, messageId)`. Verify the existing `HomeTabReselectCubit` fallback. Content column max 720 via `TenturaContentColumn`. Behaviour change (desktop only). `postsTabSelectConversation` becomes dead → remove.
9. **Multi-image summary** (server + client): add `rootImageUrls` (first ≤ 3 root images in order) and `rootImageCount` to `v2_PostSummary` (server `PostSummary` entity, the `_postSummaries` SQL in `beacon_repository.dart` next to the `cover` join; GraphQL fragment `post_summary_fields.graphql`; client `PostSummary` + `posts_repository.dart` mapping). Keep `rootImageUrl` as the first item for existing consumers. No migration if computed in the query; if `post_my_posts` needs a change, add a new migration (never edit a shipped one).
10. **Collage in the card**: render `TenturaPhotoCollage` when `rootImageCount > 1`; tapping a tile opens the post (gallery navigation stays on the Post screen).

### REUSE CONTRACT (blocking; copy into every Posts bead's acceptance)

- Evolve `PostConversationRow` into `PostFeedCard` in place (rename + move). No second post card, row or tile next to it. `_ParticipantsLine` evolves into the footer and `_ConversationImage` is deleted.
- Reuse `PostsTabView`, `ConversationsScreen`, `PostsCubit`/`PostsState`/`PostsFilter`, `postsFilterLabel`, `postRemainingLabel`, `PostLifetimeTicker`, `postConversationParticipantsLine`, `postRootExcerptForPlainPreview`, `RelativeTimestampTicker` / `cardRelativeAge`, `TenturaEmptyState`, `ScreenLoadErrorPanel`, `TenturaConfirmDialog`, `showAnchoredPopupMenu`, `TenturaAvatarStack`, `TenturaAvatar`.
- One filter chip row for Requests and Posts (`TenturaFilterChipRow`); no private copy on either screen.
- Images go through `TenturaPhoto` / `TenturaPhotoCollage` (beneath `BeaconImage` contracts), never `ClipRRect` + `Image.network`.
- Design-system tokens only (`context.tt`, `TenturaText`, Tentura components); l10n en + ru for every new string, regenerated, never hand-edited.
- The verifier rejects a diff that adds a new Widget subclass duplicating any of the above.

### Beads

Block order: after the theme block (U1–U11) and after the Requests block (RQ1 provides the chip row, RQ2 removes the banner). Run as one contiguous block.

| # | Bead | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| PST-1 | Posts root chrome: page title + summary, shared `TenturaFilterChipRow`, drafts ListTile removed (items 1–3) | medium | U4, U6, RQ1 | (a) "Posts" rendered with `TenturaText.pageTitle` style inside the scroll view (scrolls away). (b) The summary reads "2 active · each lasts up to 3 days" for 2 active posts; Drafts filter → "1 draft". (c) 4 chips; Drafts shows a neutral count = `drafts.length`, absent at 0; tapping Mine calls `setFilter(authored)`. (d) No `TenturaTitleFilterControls` and no "Drafts: n" tile in the Posts tree. (e) `TenturaFilterChipRow` lives in `design_system/components/` and the Requests screen uses it (no `_MyWorkFilterChips` left). (f) RU 375×667: no overflow; the chip row scrolls. en+ru keys. REUSE CONTRACT. |
| PST-2 | `PostConversationRow` → `PostFeedCard`: author header, 3-line body, single photo via `TenturaPhoto`, lifetime pill (warn < 24 h), footer (stack, people · replies, neutral new, muted glyph, Open), last-reply row dropped (items 4–5) | complex | U2, U7, U8, U10, PST-1 | (a) The card shows the author avatar + name; "Your post" tag for `isAuthor`; "via Joris" in the meta line for forwarded posts. (b) The body has `maxLines == 3`. (c) No forum-glyph placeholder when `rootImageUrl` is null; with an image, a `TenturaPhoto` with aspect 16:9. (d) The lifetime pill text has no "⏳"; at `expiresAt = now + 18 h` the pill uses `tt.warn`, at `+ 2 d` neutral; its semantics label is "18 hours left". (e) Footer: "2 people · 3 replies" and a `TenturaCountBadge.neutral` "1 new" for `unreadCount 1`; no badge at 0; muted glyph present when muted. (f) Open is a `TextButton` with a ≥ 48 px hit box; tapping the card or Open calls `onOpen` once. (g) No `lastMessageExcerpt` text rendered. (h) `PostConversationRow` no longer exists; tests renamed, not deleted. (i) 360 px, RU, 1.3× text: no overflow, the pill stays visible. en+ru keys. REUSE CONTRACT. |
| PST-3 | Draft + Archived variants and per-filter empty states (items 6–7) | medium | PST-2 | (a) A draft card shows "Draft", "edited …", Continue (`FilledButton.tonal`) and the overflow with Edit/Delete; Delete opens the confirm dialog; no lifetime pill. (b) An empty draft shows "Untitled draft". (c) An archived post shows the "Archived" tag, "ended 4 Dec", and a View action; a closed post shows "closed". (d) Each filter's empty state shows its own title; Archived has no CTA; Active with drafts keeps the drafts-shortcut action. (e) Unused keys (`postsDraftsCount`, and `postsTabEmpty` if unused) are removed from both ARBs. en+ru keys. REUSE CONTRACT. |
| PST-4 | Desktop: centred feed, list \| detail split removed; Post opens as a route; Activity open-message falls back to push (item 8) | complex | PST-2, owner Q1 (default: proceed) | (a) At 1440 × 900 there is no `TenturaListDetailLayout.listPaneKey` and no `_NoConversationPane`; the feed column width ≤ 720. (b) Tapping a card at 1440 pushes `PostViewRoute(id)`; Back returns with the same filter and scroll offset (±1 item). (c) Activity "open message" for a post at 1440 pushes `PostViewRoute(id, messageId)` (widget test via `HomeTabReselectCubit`). (d) `postPaneBuilder`, `_SelectedPostPruner` and `postsTabSelectConversation` are gone. (e) Mobile behaviour is unchanged (existing route tests green). REUSE CONTRACT. |
| PST-5 | Multi-image post summary + collage in the card (items 9–10) | complex (server) | PST-2, U10 | (a) A server pg test: a post with 4 root images returns `rootImageUrls` length 3 in order and `rootImageCount` 4; a post without images returns `[]` / 0; `rootImageUrl` equals the first URL. (b) A client mapping test reads both fields. (c) The card shows `TenturaPhotoCollage` with a "+1" tile for count 4, and a single `TenturaPhoto` for count 1. (d) The "+N" tile has the semantics label "1 more photo". (e) If SQL changes need a migration, it is a new version number. REUSE CONTRACT. |
| PST-6 | Posts visual pass: light/dark sweep at 390 and 1440, RU check, fixes | simple | PST-1…PST-5 | Screenshot set (Active with photo/no photo/forwarded/muted/< 24 h, Mine, Drafts, Archived, empty) at 390 + 1440, light + dark, attached to #1381; RU 375×667 at 2× text with no clipping of the body, lifetime or Open; any fix stays within the files above. |

Size check: PST-2 is the largest (~350 LOC incl. tests). PST-5 is server-heavy (SQL + entity + GraphQL), so it is an Alloy bead.

### Risks and open questions

- **Q1. Desktop: feed vs list | detail.** Today desktop shows the list in a 440 px pane with the open Post beside it. The approved B2x mockup and Astra both choose a centred feed with Open pushing the Post: Posts need reading width for text and media, and the split reserves 60 % of the screen for a placeholder. **Recommendation: feed (PST-4).** Alternative: keep the split, restyle only (drop PST-4; cards in a 440 pane get a single 4:3 photo). PST-4 is the only bead that depends on this.
- **Q2. Side column on desktop** (mockup: "Your active post" + Drafts + lifetime explainer). **Recommendation: not in this epic** [A]. It duplicates the feed and the Drafts chip and assumes one active post. Revisit if posts gain management features (shorten lifetime, insights).
- **Q3. Mine scope.** Today Mine = all your posts, including archived. Astra suggests active only. **Recommendation: keep current behaviour** (archived ones show the Archived tag); change only if the owner wants Mine ≡ live.
- **Risk: losing the last-reply preview.** Some users might scan replies from the list. Mitigation: the neutral "N new" counter, and Activity still shows reply rows (ACT-6). Revert is easy (the field stays in the entity).
- **Risk: the chip row promotion touches the Requests screen** (PST-1 edits RQ1's code). Keep it mechanical; Requests tests must stay green.
- **Risk: ⏳ remains in Field labels** via `postRemainingVisibleLabel`. That is intentional (canvas text can't host an icon); the Field style plan decides.


## Post (#1385)

[Close audit](redesign-b2-post-close.md): widget reuse and localization inventory.

Route `#/post/view/<id>` (`PostViewScreen`, `features/post_view/ui/screen/post_view_screen.dart`). The body is the shared room stack: `BeaconRoomSurface` → `BeaconRoomBody` → `BasicChatBody`. The root post is `PostRootPinCard` (`features/beacon_threads/ui/widget/post_root_pin_card.dart`; #248 already evolved the old `_PinnedPostRootRow` into it). Details are `PostInfoSheet` (`features/post_view/ui/widget/post_info_sheet.dart`) + `PostParticipantsList`.
Reference mockup: `b2x-post-mobile-light` (canvas page B2x). There is no desktop or dark mockup: desktop follows the Request two-pane pattern and the `b2x-posts-desktop-light` column metrics; dark uses theme §2 values.
Builds on theme plan `docs/plans/redesign-b2-theme-tokens-plan.md` rev 2 (units U1–U12).

### Purpose and states covered

Reading a short-lived post, seeing who it reached, and replying. States in the ticket shots:
- (1) own post with 3 replies from 2 participants and the Reply composer, light/dark × mobile/desktop;
- (2) details sheet (mobile) / dialog (desktop): author, text, «Can be forwarded», lifetime, Facts, Forward / Mute / Pin / On field, Participants, «How the post reached people», Delete post.

Also covered (not in the shots): no replies, lifetime < 24 h, archived, viewer is not the author, forwarded-to-me root, jump-to-reply highlight, collapsed root strip while scrolling, expiry while composing.

### Findings

Critique: `screens/post/critique.md`. Astra review: `screens/post/astra.md` (gpt-6-astra low, no fallback). Items marked **[A]** came from Astra.

1. **The top bar is a paragraph.** On mobile it has three lines (excerpt, «author · 2 participants», «3 d left»); on desktop a 2-line excerpt plus a meta line. This duplicates the root post below it, and the three-line form overflows in RU at 375 px.
2. **The details entry point is invisible.** The sheet opens only by tapping the bar title.
3. **Lifetime is shown three times with two icons** (hourglass in the card, clock in the sheet). On mobile it truncates the author's name.
4. **The root card uses the old design system** (1 px border, weak dark step). A ~40 px dead gap separates the body from the meta line. The likely cause is trailing-meta metrics reserving an empty date line, plus `rowGap`. **[A]: verify the cause in code before fixing.**
5. **The meta line is passive text.** It has no faces and no affordance, and uses two nouns («2 participants» in the bar, «2 people» in the card). The reply count is duplicated: it's in the meta line and also implied by the Replies list.
6. **The «Replies» header is weak** (muted 14 px, no count). [A] corrects the wording: muted is not "disabled"; the header needs stronger hierarchy, not brand colour.
7. **The day chip has a border** and reads as a button.
8. **Bubbles:**
   - one outgoing bubble reserves an empty line before its time;
   - consecutive bubbles from one author are not grouped;
   - the incoming bubble is outlined;
   - the initials avatar uses an amber swatch, which B2 drops.
9. **Message actions ⋮ float at the screen edge**, detached from their bubble, in brand blue on mobile light.
10. **The composer has four controls.** The dedicated paste-image button wastes prime space. Send is a grey glyph outside the field.
11. **Desktop:**
    - the 650 px column has nothing beside it;
    - details open as a centred modal;
    - the dialog has **no top padding** (the avatar touches the edge), no title and no close button.
12. **The sheet repeats the post** (author + full text). The fact row «Can be forwarded: any participant can bring others / in» orphans a word. «Add fact» is a large outlined button even when there are no facts.
13. **Four equal tonal circles** (Forward, Mute, Pin, On field) are the loudest thing on the sheet.
14. **Participants header:** «Participants · 2» plus «IN THE POST · 2» repeats one count when there is only one group. The role subtitle «author» is lowercase. Rows are about 44 px.
15. **Destructive actions share a block** with navigation rows.
16. **Theme fallout:** the jump-to-message highlight uses `tt.attentionHighlight`, which theme U1 maps to coral `attentionContainer`. That would mark a navigation highlight as "awaiting your decision". [A] agrees: use a temporary primary/selection treatment with reduced-motion support.
17. **[A] State gaps.**
    - No replies: needs a short prompt.
    - Archived: needs an expiry date and a read-only composer notice.
    - Expiry while composing: the draft must be kept, with an explanation.
    - Incoming replies while scrolled up: show a «New replies» affordance; don't force-scroll.
    - Permission-gated actions: gate Invite, Forward and Add fact by permission, not authorship.
18. **[A] Accessibility:**
    - message actions need a contextual label («Actions for Anna's reply»);
    - delivery ticks need an accessible status;
    - no fixed-height text containers at 2× scale;
    - the sheet contains focus, the desktop pane does not trap it;
    - don't announce the countdown every minute.

**Astra items rejected or adjusted:**
- «Don't pin a large post above replies»: kept as is. The current behaviour already collapses the root to a one-line strip after 12 px of scroll (`_postRootCollapseScrollThreshold`). We keep that and only restyle the strip.
- «Emoji can live in the keyboard»: rejected. The client is web-first on desktop, where there is no emoji keyboard, so the emoji button stays inside the field.
- «240 px rail / 760 main / 352 pane»: adjusted to the theme tokens (rail 88, extended 220; `listPaneWidth`-class supporting pane 360). Split admission follows theme §4.3 (available width, not window class).
- Shortened policy copy «Participants can forward this post.»: **accepted**.
- Dedicated photo shortcut in the composer: deferred. The attach menu already offers Photo; adding a shortcut is a behaviour change outside a restyle (open question Q2).

### Target design

**Mobile 390 (light/dark)** follows `b2x-post-mobile-light`.

1. **Top bar** (`TenturaTopBar`, regular, not a root title): Back · «Post» (`titleLarge`) · Forward ↗ (shown only when `viewerCanForwardAt`; tooltip «Forward») · overflow ⋮.
   - Overflow gains **«Post details»** as its first item.
   - Tapping the title also opens details, but only as a shortcut.
   - Muted and pinned glyphs leave the bar.
2. **Root post: unframed page subject on `bg`.** Decision taken with [A]: the list screen uses cards for many subjects; the detail screen has one subject.
   - Padding: `screenH` (16) horizontal, 12 top.
   - Line 1: avatar 40 · author name (`titleSmall` 16/22 600, may wrap to 2 lines, never truncated to fit the pill) · trailing `TenturaLifetimePill`:
     - «2 d left», neutral;
     - `warn` when < 24 h;
     - «Archived», neutral, when archived.
   - When the name and pill don't fit at 2× or in RU, the pill moves under the name ([A]).
   - Line 2 (`bodySmall` muted): «Yesterday · 18:20» (existing `cardRelativeAge` + time). For the author it is followed by a «Your post» label (`labelMedium`, `brand`).
   - Body: `bodyMedium` 16/24, no clamp.
   - Media: `TenturaPhotoCollage` through the existing media adapter. Layouts: 1 photo 16:9; 2 photos two 1:1; 3 photos large 2/3 + 2 stacked; more than 3 shows a «+N» tile. Radius 12 outer, 4 inner, 4 px gutters. Tapping opens the gallery at that index.
   - Files: existing file rows on `inset`, 16 r.
   - Forwarded-to-me: one meta line «Forwarded by Joris» with the forward icon 18. When there is a note, it goes in a `TenturaInsetBox` quote below that line.
   - **People row** (a button, ≥ 48 px high, opens details scrolled to People):
     - `TenturaAvatarStack` (up to 4 faces, 24 px, 2 px `bg` ring);
     - «2 people · Can be forwarded» or «2 people · Invite only» (`bodySmall` muted);
     - muted and pinned glyphs (18, `icon`, with semantic labels);
     - trailing `chevron_right` 18.
     - The row wraps instead of truncating, and contains **no reply count**.
3. **Divider** (full-bleed 1 px `divider`), then the **Replies header**: `TenturaSectionHeader` «Replies» + `TenturaCountBadge.neutral(n)`, with no badge when n = 0. The count = visible discussion messages (`_postReplyCount`, deleted excluded); the same definition is used on the Posts list.
4. **Collapsed root strip** (existing collapse after 12 px of scroll), restyled:
   - full-width `card` surface under the top bar with a 1 px bottom `divider`;
   - avatar 24 · one-line excerpt (`bodySmall`) · `expand_more` 20;
   - tapping expands and scrolls to the top (existing `_expandPostRootCard`).
5. **Day separator** (`RoomDateSeparator`): `inset` pill, `labelMedium` muted, no border, no button semantics.
6. **Bubbles** (shared chat restyle, see SHARED-CHAT):
   - incoming: `card` with no outline, sender name `labelMedium` 600 muted on the first bubble of a group;
   - outgoing: `brandContainer` / `onBrandContainer`;
   - padding 12, max width 85 % on mobile and 480 px on desktop;
   - time and ticks inline-trailing when they fit, otherwise on a compact trailing row, never as a reserved blank line;
   - grouping: same author, < 5 min apart, same day → 2 px gap and the name shown once;
   - photo reply: image on top inside the bubble, radius 12, text below;
   - initials avatars use the theme §2.6 swatches.
7. **Message actions**: ⋮ docked at the bubble's trailing edge (8 px gap, aligned to the meta line). Icon 18, colour `icon` (not brand), 48 px hit target.
   - Always visible on touch / coarse pointer; revealed on row hover or focus with a fine pointer, and reachable by keyboard.
   - Label: «Actions for {name}'s reply».
   - Long-press and secondary click keep working.
8. **Composer** (shared chat restyle):
   - `inset`-filled pill, min height 48, multiline up to 6 lines, then scrolls;
   - leading attach button opening a menu with Photo, File, **Paste image** (moved from the bar) and Add fact (where permitted);
   - trailing emoji button inside the field;
   - separate 48 px circular filled **Send** (`primary`), shown as unavailable when it can't send. This is the documented exception to the 40 px button rule.
   - Cmd/Ctrl+V image paste keeps working.
   - Desktop: Enter sends, Shift+Enter inserts a new line (as today — verify and document).
9. **Archived**:
   - lifetime pill «Archived» with the expiry date in details;
   - the composer is replaced by a `TenturaInsetBox` notice «This post has expired. Replies are read-only.» (existing `readOnlyHint` path, copy updated);
   - Forward, Invite and Add fact are hidden (existing gates).
10. **No replies**: under the header, a muted «No replies yet» + «Start the conversation below.» (existing `postRoomEmptyReplies`, copy extended). The composer stays focused-ready. No illustration.
11. **Expiry while composing** [A]: keep the draft text, show the read-only notice above it, offer «Copy text». This uses the existing unsent-notice path (`_ComposerUnsentNotice`).
12. **New replies while scrolled up** [A]: a «New replies» pill above the composer jumps down. Reuse the room's existing jump-to-latest affordance if one exists (verify in `BasicChatBody`); don't add a parallel one.
13. **Jump-to-reply highlight**: a temporary `selection` fill that fades out over 1.2 s (none with reduced motion), plus a 2 px `brand` outline on the root post when the root is the target. Never `attentionHighlight`.

**Details** (one content widget, two hosts):
- **Mobile**: bottom sheet (`showTenturaAdaptiveSheet`, `card`, 28 r, drag handle) with the title row «Post details» (`titleLarge`) and a visible Close button.
- **Regular width** (single column): a dialog with the same content, 24 px padding, title row and Close. This fixes the cropped top.
- **Expanded** (available width ≥ theme split admission): a **persistent supporting pane** on the right (`TenturaSupportingPaneLayout`, 360 px, `card`, 1 px `paneBorder`, independent scroll, collapsible with its entry kept in the overflow).

Content order:
1. **Context row**: avatar 32 · author · exact publish date and time. No repeated body or media ([A]).
2. **About this post** (fact rows: icon 20 `icon` + `bodySmall`, wrapping, no orphans at 390):
   - forwarding: «Participants can forward this post.» / «Only the author can invite people.»; when the author can, a trailing text button «Allow forwarding» (existing action);
   - lifetime: hourglass icon (the same glyph as the pill). Copy: «2 days left · expires Sun 7 Dec, 17:32»; «Archived · expired …» when archived;
   - mute line (existing).
3. **Quick actions**: Forward · Mute/Unmute · Pin/Unpin · On field.
   - Calm style: 56 × 56 `inset` tiles, radius 16, icon 24 `icon`, `labelMedium` label below. No tonal brand circles.
   - Four per row; two columns at ≥ 1.5× text scale ([A]).
   - «On field» gets a tooltip / semantic label «Show this post on the Field».
   - Forward is kept: a repeat in a separate context is acceptable per [A].
4. **Facts**: `TenturaSectionHeader` «Facts» + neutral count + trailing text button «Add fact» (when permitted). When empty: one muted line «No facts yet».
5. **People**: `TenturaSectionHeader` «People» + neutral count + trailing «Invite» text button with person_add (when permitted).
   - The group eyebrow («IN THE POST · 2») appears only when more than one group is shown.
   - Rows ≥ 56 px: avatar 40, name `titleSmall`, subtitle «Author» / «via {name}» (`bodySmall` muted), trailing ⋮ only where actions exist.
6. **«How the post reached people»**: list row with the `account_tree_outlined` icon and a chevron.
7. **Separated zone** (divider + `sectionGap`): Report (non-author) · Leave (addressee) · Delete post (author, `danger`). Each confirms as today.

**Desktop 1440 (expanded)**: rail · main column (max 720, `screenH` 32) containing top bar, root post, Replies and composer · 24 gap · details pane 360. The pane shows the same content as the sheet, starting with About this post. On a narrower effective width (browser zoom) it falls back to the single column with the dialog.

**Dark**:
- the root sits on `bg` `#0E1216`;
- incoming bubbles are `card` `#1F262D`; outgoing are `#004B70` / `#C9E6FF`;
- the date pill is `inset` `#27313A`;
- the pane and sheet are `card` with `paneBorder` `#303B45`;
- quick-action tiles are `inset`;
- every tonal step follows theme §2.1.

### Change list

| # | Change | Widget / file to evolve | DS used | Behaviour |
|---|---|---|---|---|
| 1 | Bar title becomes «Post». `_Title` loses the excerpt, members and lifetime lines and the muted/pinned glyphs; the title tap still opens details | `post_view_screen.dart` `_Title`, `_MembersLine` (delete once unused) | `TenturaTopBar`, `TenturaText.titleLarge` | copy: new key `postScreenTitle` («Post» / «Пост») |
| 2 | Overflow gains «Post details» first | `post_view_screen.dart` `_Overflow`, `PostAction.info` | menu theme | new key `postMenuDetails` («Post details» / «О посте») |
| 3 | Root post in the room: an unframed `page` presentation for the expanded state; the collapsed strip restyled; the framed card kept for the composer preview (`PostRootDraftPreviewCard`, `post_create_screen.dart`) and the picker header | `PostRootPinCard` (+ `_ExpandedBody`, `_CollapsedBody`): add `presentation: PostRootPresentation.{page, card}`; `BeaconRoomBody._postRootHeader` passes `page` | tokens `bg`, `card`, `divider`, `TenturaText` | neutral |
| 4 | Author line: name wraps; «Your post» label; `TenturaLifetimePill` replaces the text lifetime; the pill wraps under the name when there is no room | `_ExpandedBody`; `postLifetimeLineForDeadline` / `post_remaining_label.dart` feed the pill | `TenturaLifetimePill` (U10), `TenturaAvatar` | new key `postYourPostLabel` («Your post» / «Ваш пост») |
| 5 | Remove the dead gap: pass no trailing-meta reservation when `dateLine` is empty (verify the cause first) | `_ExpandedBody` → `RoomMessageTextBody` / `computeTrailingMetaMetrics` call | — | neutral |
| 6 | People row: avatar stack + «N people · Can be forwarded / Invite only» + glyphs + chevron, as a button opening details at People; reply count removed from the line | `_ExpandedBody` meta block; `PostRootPinCard` gains `participants` (first 4 profiles) and `onOpenPeople` | `TenturaAvatarStack` (U8) | keys: replace `postCardMetaCanShare` / `postCardMetaInviteOnly` with `postRootPeopleCanForward(n)` / `postRootPeopleInviteOnly(n)` (EN «{n} people · Can be forwarded»; RU «{n} участник… · можно пересылать»); delete the old keys once unused |
| 7 | Replies header: section title + neutral count | `BeaconRoomBody._postRepliesHeader` | `TenturaSectionHeader`, `TenturaCountBadge.neutral` (U4) | neutral |
| 8 | Divider between the root and Replies | `BeaconRoomBody` header composition | `DividerTheme` | neutral |
| 9 | Root media through the collage | `RoomPinnedStyleAttachments` → `RoomMessageInlineImageAlbum` render via `TenturaPhotoCollage` (built on the `BeaconImage` contracts) | `TenturaPhotoCollage` (U10) | neutral |
| 10 | Highlight: `attentionHighlight` → temporary `selection` fill / `brand` outline | `PostRootPinCard` `highlighted`; the room's message highlight in `RoomMessageTile` | `selection`, `brand` | neutral |
| 11 | Bubbles, day separator, message-action docking, grouping, inline meta (SHARED-CHAT) | `RoomMessageTile`, `room_message_bubble_measure.dart`, `room_message_trailing_meta_layout.dart`, `RoomDateSeparator`, `BasicChatBody` | tokens `card`, `brandContainer`, `inset`, `bubbleRadius*` | neutral (adds a semantic label key `roomMessageActionsFor(name)`) |
| 12 | Composer: inset pill, paste-image into the attach menu, emoji inside, 48 px filled send (SHARED-CHAT) | `BeaconRoomComposer` / `_BeaconRoomComposerState._pasteImageButton`, `_attachMenuButton`, send button in `ui/widget/basic_chat_body.dart` | `InputDecorationTheme`, `FilledButton`/`IconButton.filled` | placement only; the existing key `beaconRoomAttachPasteImage` is reused as a menu item |
| 13 | Archived and no-replies copy | `BeaconRoomBody` empty placeholder (Post branch), the post `readOnlyHint` source | `TenturaInsetBox` | copy: `postRoomEmptyReplies` extended (or a new `postRoomEmptyRepliesHint`); `postArchivedComposerNotice` |
| 14 | Details content restructure: no repeated body, «About this post», calm quick actions, Facts header button, People header, single-group eyebrow rule, separated danger zone, title row + Close | `PostInfoSheet._body` → extracted `PostDetailsContent` (same file); `_Fact`, `_Facts`, `_QuickAction`, `_ActionTile`; `PostParticipantsList` (`_Heading`, `_PersonRow`) | `TenturaSectionHeader`, `TenturaCountBadge.neutral`, `ListTileTheme`, `TenturaInsetBox` | copy: `postInfoForwardingOpen` → «Participants can forward this post.» (RU updated), `postInfoForwardingClosed` reviewed, `postDetailsTitle`, `postInfoAboutHeading`, `postInfoNoFacts`, `postInfoLifetimeExpires(left, date)`, `postParticipantRoleAuthor` capitalised; `postInfoActionField` tooltip `postInfoActionFieldHint` |
| 15 | Desktop dialog: padding + title + Close (regular width) | `showPostInfoSheet` host | `DialogTheme` (U7) | neutral |
| 16 | Expanded: persistent details pane | `PostViewScreen` body: wrap in `TenturaSupportingPaneLayout` when split is admitted; the pane hosts `PostDetailsContent` with an `onAction` callback into `_run` (no `Navigator.pop`) | `TenturaSupportingPaneLayout`, `paneBorder` | behaviour: details persistent on expanded; the overflow item toggles the pane |
| 17 | Lifetime icon unification (hourglass everywhere) | `_Fact(icon: Icons.schedule)` in `post_info_sheet.dart` | `TenturaLifetimePill` glyph | neutral |
| 18 | Expiry-while-composing keeps the draft + «Copy text» | `_ComposerUnsentNotice` path in `basic_chat_body.dart` (verify current behaviour; extend only if the draft is lost today) | `TenturaInsetBox` | possibly a new key `composerCopyDraft` |

### REUSE CONTRACT (blocking, in every Post bead)

- **Evolve, don't duplicate:**
  - `PostRootPinCard` (one widget, gains a `presentation` parameter);
  - `BeaconRoomBody._postRootHeader` / `_postRepliesHeader`;
  - `BasicChatBody` / `BeaconRoomComposer`;
  - `RoomMessageTile`, `RoomDateSeparator`;
  - `RoomPinnedStyleAttachments` / `RoomMessageInlineImageAlbum` (render via `TenturaPhotoCollage`, which sits beneath `BeaconImage`);
  - `PostInfoSheet` → `PostDetailsContent` extracted in place and used by both the sheet and the pane;
  - `PostParticipantsList`;
  - `TenturaSupportingPaneLayout`;
  - `TenturaTopBar`.
- **Forbidden:**
  - a second post header/card widget;
  - a Post-specific chat list, bubble, composer or date chip;
  - a second details widget for the desktop pane;
  - a new avatar-stack or lifetime widget outside the design system (use `TenturaAvatarStack`, `TenturaLifetimePill`).
- The verifier rejects any diff that adds a parallel Widget subclass for these roles.
- Design-system tokens only (`context.tt`, `TenturaText`, `Tentura*`).
- Regenerate l10n after ARB edits (en + ru); never hand-edit generated files.
- Users see «Post» / «Replies»; code names stay `beacon_*` / `room_*`.

### Beads

**SHARED-CHAT** (bubbles, day separator, message actions, composer):
- These live in `RoomMessageTile` / `BasicChatBody`, which the Request Discussion uses too.
- **Owner: the Request (#1384) epic, which dispatches before Post in theme §11 order.** If its plan has these beads, POST-3 and POST-4 below become adoption checks only (Post-specific assertions, no styling code). If it doesn't, they are filed here, in this order.

| Bead | Scope | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| **POST-1** Top bar and root post block | Changes 1, 2, 3, 4, 5, 6, 8, 10, 17 | medium | U1, U2, U3, U4, U8, U10 | Widget tests on `PostViewScreen` with a fake cubit. (a) The bar title text is «Post» and the excerpt is not in the `AppBar`. (b) The overflow's first item is «Post details»; selecting it opens details. (c) The root renders `PostRootPinCard` with `presentation: page` (no `Material` with a border shape inside the room header). (d) Exactly one lifetime widget (`TenturaLifetimePill`) on screen; it is `warn` when `expiresAt - now < 24 h` and «Archived» when archived. (e) The people row has button semantics, contains no reply-count text, and tapping it opens details with People visible. (f) Author view shows «Your post»; non-author view does not. (g) Highlighted root uses `brand`, not `attentionContainer` (colour assertion). (h) At 375 × 667 with RU locale and 2× text: no overflow exceptions, the author name isn't truncated with the pill on the same line. (i) Collapsed strip after scroll > 12 px is one line and expands on tap. REUSE CONTRACT honoured. `client-gates` + `client-affected` green. |
| **POST-2** Media collage in the root and in replies | Change 9 | medium | U10 (`TenturaPhotoCollage` exists); #1381 Posts-list bead that adopts the collage (if it lands first, this bead only wires the room) | (a) 1/2/3/5 images render 16:9 / two 1:1 / large + 2 / large + 2 with «+2». (b) «+N» tile semantics label «2 more photos» and tap opens the gallery at index 3. (c) BlurHash / error states still render (existing `BeaconImage` tests stay green). (d) No `ClipRRect` around images left in `post_root_pin_card.dart` / `room_attachment_widgets.dart` for these paths. |
| **POST-3** Replies header + bubbles adoption (SHARED-CHAT-1 if not owned by #1384) | Changes 7, 11 | medium | U1, U2, U4, U7; SHARED-CHAT-1 | (a) Replies header shows the section title + neutral badge with n = visible messages; no badge at 0. (b) Incoming bubble has no border side; outgoing fill = `brandContainer`. (c) Two consecutive messages by one author < 5 min apart: the second shows no sender name. (d) Bubble height for a one-line message equals the single-line + padding height (no reserved blank line) — structural size assertion. (e) The message-actions button sits within 8 px of the bubble's trailing edge, has label «Actions for {name}'s reply» and is present without hover on a touch platform. (f) Day separator has no border and no button semantics. |
| **POST-4** Composer adoption (SHARED-CHAT-2 if not owned by #1384) | Change 12 (+ 18 if needed) | medium | U1, U4, U7; SHARED-CHAT-2 | (a) The paste-image `IconButton` is gone from the bar; the attach menu contains «Paste image»; Cmd/Ctrl+V paste still attaches (existing paste test green). (b) Send is a filled 48 px circle (size ≥ 48) and disabled when empty. (c) Field fill = `inset`, no outline at rest. (d) Expired-while-composing keeps the draft text in the controller. |
| **POST-5** Details content restructure | Changes 13, 14, 15 | medium | U1–U4, U7; POST-1 | (a) The sheet has the title «Post details» and a Close button; it doesn't contain the full post body text. (b) Sections in order: About, quick actions, Facts, People, reach row, danger zone. (c) Empty facts shows «No facts yet» + «Add fact» text button (only when permitted). (d) The «IN THE POST» eyebrow is absent with one group and present with two. (e) Quick actions are `inset` tiles (no `IconButton.filledTonal`); they wrap to two columns at 1.5× text scale. (f) Desktop dialog content has ≥ 24 px top padding (layout assertion). (g) Non-author: no Delete; addressee: Leave present; Report present for non-author. (h) RU 375 px: the forwarding fact wraps with no overflow. (i) Archived: no Invite / Add fact / Allow forwarding. |
| **POST-6** Expanded persistent details pane + cleanup | Change 16; delete dead keys (`postHeaderAuthorMembers`, old `postCardMeta*`, `_MembersLine`), docs touch in `docs/features/` if a Post feature doc exists | complex | POST-5; theme U3 (split admission tokens) | (a) At 1440 × 900 the details content is visible without any tap, in a pane of width 360, and the Post column is ≤ 720. (b) Selecting Mute / Pin in the pane runs the action and the pane stays open (no route pop). (c) At an effective width below split admission, the pane is absent and the overflow item opens the dialog. (d) Exactly one `PostDetailsContent` class exists and both hosts use it (duplicate-widget audit listed in the bead report). (e) Removed l10n keys are absent from both ARBs. |

Dependency chain inside the epic: POST-1 → POST-2; POST-1 → POST-5 → POST-6. POST-3 and POST-4 depend only on the shared chat beads and can follow POST-1.

### Risks and open questions

- **Q1 — root unframed vs card.** Recommend **unframed** (B2 mockup + [A]). The framed card stays for the composer preview and picker header. Risk: in dark, the root and bubbles must stay distinguishable. The divider + Replies header carry the separation, checked in U12 shots.
- **Q2 — photo shortcut in the composer.** Recommend **no** in this epic (behaviour change). Revisit once posts carry photos often.
- **Q3 — persistent details pane on desktop.** Recommend **yes** (Request two-pane parity). Risk: two columns could crowd a short post. The pane is collapsible.
- **Q4 — can an archived post still be forwarded?** [A] asks for an explicit rule. Today `viewerCanForwardAt` decides, and this plan keeps it. Flag to the owner only if QA finds it confusing.
- **Risk — SHARED-CHAT ownership.** If neither the #1384 nor the #1385 epic files the bubble/composer beads, both screens keep old bubbles. The merge step must assign them to exactly one epic.
- **Risk — the `postCardMeta*` key removal** may be used elsewhere. The grep today shows only `post_root_pin_card.dart`; re-check at dispatch.
- **Risk — RU wrap** of the people row and the forwarding fact. Covered by the 375 px RU 2× assertions.


## People (#1383)

[Close audit](redesign-b2-people-close.md): widget reuse and localization inventory.

Route `#/home/network` → `FriendsScreen` (`packages/client/lib/features/friends/ui/screen/friends_screen.dart`). Reference mockups: `b2x-people-mobile-light`, `b2x-people-mobile-dark`, `b2x-people-desktop-light` (canvas page B2x). Builds on the theme plan `docs/plans/redesign-b2-theme-tokens-plan.md` rev 2; token values are not repeated here.

**Runs after** the theme epic (U1–U10) **and** after epics x7mr (#1372, add-person two-step: the People `person_add` icon, list footer and empty states open the add-person sheet; unnamed invite codes go away; the Invitations tab stays) and 1brc (#1378: no eye/contact badge on avatars; reach as short text, People list shows only «Can't see you» for `viewerOnly`). Do not redo their work; restyle what they leave.

### Purpose and states covered

The people I trust and the people I added who are not on Tentura yet; search; add a person; manage invite links. States from the ticket and code:

- **Trusted tab**: sections New (`PersonListMeta.isNew`, newest first), the rest by activity (`buildPeopleListSections`), Not on Tentura yet (`PeopleWithoutAccounts`, placeholders with invite age / Not invited, tags, Copy link); short-list invite footer; empty state.
- **Invitations tab**: Pending (person invites + Request invites grouped by Request title) and Accepted, each with an empty state.
- **Search active** (Trusted tab; inline `SearchBar` toggled from the top bar), no-match.
- **Loading / first-load error** (`TenturaFirstLoadGate`), refresh.
- **Wide window**: single centred column today; a profile opened from People already renders list-detail (`ProfileViewScreen` → `TenturaListDetailLayout` + `PeopleListPane`, selected row = `secondaryContainer`).

### Findings

Critique: `critique.md` (24 items). Astra review: `astra.md` (gpt-6-astra low, no fallback). Merged, most important first; [A] = Astra-originated or Astra-corrected.

1. **Notification banner takes ~150 px on mobile and a strip on desktop.** It belongs to the Requests plan's shared setup chip; People only hosts the chip, and the chip must not add another permanent band. [A]
2. **No screen identity on desktop** (tabs sit in the title slot, "People" never shows). Mobile has a small bar title squeezed between five targets. B2: the action row + `TenturaPageTitle` "People" with a subtitle, at every width.
3. **Too many top-bar actions** (Search, Add, QR scan, Info on wide, ⋮, account). Target: Search, Add person, ⋮ (Scan invite code, How trust works, Blocked people), account. [A] proposed moving QR into the add-person sheet; rejected because x7mr explicitly keeps QR scan out of that sheet, and ⋮ is needed anyway for Blocked people.
4. **Tabs inside tabs on Invitations** (primary tabs + a `TenturaUnderlineTabs` Pending/Accepted row), with the count shown twice and in three formats ("(3)", a filled brand circle, none). Target: one tab row with a neutral count badge; Pending/Accepted become single-select 32 px filter chips without a duplicate count. [A] The Invitations badge means "pending links", so it stays neutral, never attention.
5. **Flat rows on the page background in both themes**: no tonal step, rows "hang". Target: each section is a borderless `card` group with in-card dividers on `bg`.
6. **Weak, inconsistent section headers.** The main trusted group has no header (only a divider). Target: `TenturaSectionHeader` + neutral count for New · N, Trusted · N, Not on Tentura yet · N; zero-member sections are omitted. [A]
7. **Rows are 3–4 lines (~78 px)** and repeat themselves. Target: two lines, 72 px default, growing with text scale. Line 1 = name (16/22, 600) with the secondary label inline. Line 2 = one context line chosen by a fixed priority. [A] Keep `canonicalSecondaryLabel` (real display name / @handle when the viewer renamed the person) so aliases stay distinguishable. It moves inline after the name in muted 14/20 and truncates before the name does.
8. **Placeholder rows have no avatar column** and a louder name (`titleMedium`) than real contacts. Target: same anatomy and alignment, with a 40 px placeholder avatar.
9. **Person tags render as a saturated fill** ("Imported": a red pill with a red icon, reads as an error). Target: neutral 24 px tag (`inset` fill) with the tag's **coloured glyph** as identity, so colour is never the only cue and the Field glow mapping stays readable. [A] Verified: "Imported" is a private tag created by contact import, not system provenance, so the tag treatment applies.
10. **Pending invite rows are a bare name + red trash icon**, with no age and no visible primary action. Target: avatar, name, "Invite link created 2 d ago" (wording claims creation, not delivery [A]), and a trailing Copy link; Delete moves to ⋮ with the existing confirm dialog. Accepted rows carry no pending-link actions. [A]
11. **The same placeholder appears in two tabs** with different row designs (Trusted › Not on Tentura yet and Invitations › Pending). Target: one shared row anatomy and the same Copy link control in both. Merging the lists is an open question (Q5).
12. **Desktop wastes width and changes layout on selection.** The root is a 720 px column; opening a person switches to list-detail. Target: root = list pane 360 + detail pane showing a quiet hint "Select a person" ([A] no auto-select, no profile fetch on open). Selecting fills the pane; list scroll and selection survive.
13. **Avatar swatches** (amber, mint) look muddy in dark. Fixed globally by theme U8 (B2 swatch set); nothing People-specific. [A] corrected the framing: this is a theme mapping issue, not a contrast failure.
14. **Contact badge on every avatar**: removed by 1brc U2; the redesign must not re-add any avatar badge.
15. **States are under-specified.** Search scope, no-match, initial loading (skeleton rows in card geometry, no invented zero counts), refresh failure (keep rows + compact Retry), only-placeholders (show their section, not the empty state), Copy success/failure feedback. [A]
16. **A11y/keyboard.** Visible focus; Enter opens a person; Escape closes search/menus; focus is restored after dialogs. Copy and ⋮ must not trigger the row. Person-specific labels ("Copy invitation link for Lena"). 48 px hit areas around 24 px glyphs and 32 px chips. RU strings tested at 360 px and 2× text. [A]

Astra items rejected:
- QR scan inside the add-person sheet: x7mr scope excludes it (see 3).
- "Short lists need no guidance under them": agreed in general, but the existing short-list invite footer stays (after x7mr it opens the add-person sheet). It is the only add entry below the fold for new users.
- "Rename Delete to Revoke": kept the existing confirm dialog and label. Server semantics did not change, and the label is out of a restyle's scope.

### Target design

**Mobile 390 — Trusted** (mockup `b2x-people-mobile-light/dark`):
- Action row: Search, Add person, ⋮, account avatar. Setup chip as defined by the Requests plan.
- `TenturaPageTitle` "People" + subtitle "{trusted} trusted · {new} new". Counts come from data already loaded: the friends map size and the New section length. **No** "this week" wording, because the New rule is server `isNew`, not a week. [A]
- Primary tabs (48 px): Trusted · Invitations with a neutral count badge = pending links, no parentheses.
- Section **New · N** (card group): rows = avatar 40, name + secondary inline, "Joined via your invite · 1 d", trailing ⋮.
- Section **Trusted · N** (card group): rows ordered by activity as today.
- Section **Not on Tentura yet · N** (card group): placeholder avatar 40, name in the same style, status "Invite link created 2 d ago" / "Not invited" as line 2, tags (one line, fitting + "+N") as line 3 only if present, trailing Copy link.
- 24 px between sections; footer tonal "Add person" 40 px when the list is short (x7mr copy); bottom inset clears the nav bar.

**Mobile 390 — Invitations:** same action row, title and tabs. Row of single-select filter chips **Pending** / **Accepted** (32 px), then the quiet line "Your invites — links you created" (`invitationsSectionSubtitle`, kept per [A]), then one card group per section: People invites; Request invites with one sub-header per Request title (`labelLarge` inside the card).
- Pending row: avatar/placeholder, name, age line, trailing Copy link + ⋮ (Edit name for legacy unnamed codes; Delete).
- Accepted row (`AcceptedInviteListTile`): avatar, name, acceptance line; tap opens the profile.

**Mobile — search active:** the title block is replaced by a focused search field with Back and Clear; tabs stay visible (scope). Results keep section grouping, including Not on Tentura yet (behaviour change: placeholders become searchable by display name). Empty groups are omitted. No match: "No people match '…'" + Clear search. Escape/Back exits and restores scroll.

**Desktop 1440** (mockup `b2x-people-desktop-light`): rail + rounded panes on `frame`.
- **List pane 360 px** (`bg` pane):
  - `TenturaPageTitle` 44/48 + subtitle, with Add person and ⋮ beside the title;
  - inline search field (replaces the search icon);
  - tabs;
  - the same card groups and row anatomy as mobile (the pane is narrower than a phone, so Copy link uses the icon form).
- **Detail pane:** with no selection, a hint "Select a person" / "Their profile and actions will appear here" (`bodySmall` muted, centred, no illustration). With a selection, the profile (the Profile screen plan owns its content). The selected row = `selection` fill inside its card. On Invitations, an Accepted selection shows that person's profile; Pending keeps the hint.

**Dark:** identical layout; cards `#1F262D` on `#0E1216`, frame/pane borders per theme §2.1; tags on cards use `chipInCard` with border.

**Empty states** (`TenturaEmptyState`, restyled by the theme):
- No people: "Add someone you trust" + Add person.
- No pending links: x7mr copy + Add person.
- No accepted: "Accepted invitations will appear here".
- Initial load: 3 skeleton rows per card.
- Initial failure: inline error + Retry.
- Refresh failure: rows kept + snackbar Retry.

### Change list

1. **Root chrome** — `friends_screen.dart` `_FriendsScreenState.build`:
   - Drop the compact/wide title switch. The action row gets no title on every width.
   - The tabs move out of `TenturaTopBar.title`/`bottom` into the scroll content under a new `TenturaPageTitle` (theme U6).
   - Subtitle built from `FriendsState.friends.length` and `buildPeopleListSections(...).newPeople.length`.
   - Behaviour-neutral. New l10n `peopleRootSubtitle` (ICU plural: en "{trusted} trusted · {newCount} new", ru «{trusted} доверенных · {newCount} новых» with plural forms).
2. **Top-bar actions** — `friends_app_bar_actions.dart` `FriendsAppBarActions`:
   - Keep Search and Add person (x7mr's opener).
   - Move Scan invite code and How trust works into the ⋮ `PopupMenuButton` on every width (today Info is ⋮ only on compact).
   - Blocked people stays in ⋮.
   - Keep `TestIds.friendsPeopleSearch`, `TestIds.friendsAddPerson` and the scan key on the menu item.
   - Behaviour-neutral (same actions, new placement).
3. **Primary tab count** — `design_system/components/tentura_primary_tab_bar.dart` `TenturaPrimaryTabBar`:
   - Add optional `counts: List<int?>` rendered with `TenturaCountBadge.neutral` after the label.
   - `friends_screen.dart` stops formatting "(n)".
   - Shared DS change; other callers are unaffected (param optional).
4. **Section groups** — `features/friends/ui/widget/people_ordered_list.dart` `PeopleOrderedList`:
   - Each section renders as `TenturaSectionHeader` (title + neutral count) + one `TenturaTechCard` group with in-card `Divider`s.
   - Add a header for the main group.
   - Omit empty sections.
   - New l10n `friendsPeopleSectionTrusted` (en "Trusted", ru «Доверенные»). `friendsTitle` is the tab label and is not reused, so the two can diverge.
5. **Person row** — `features/capability/ui/widget/network_person_card.dart` `NetworkPersonCard` (used only by the People list and `PeopleListPane`):
   - Row min-height 72, vertical padding from tokens, avatar 40 (`PresenceAvatar` at the U8 list size).
   - Line 1: name `TenturaText.titleSmall` 600 + `canonicalSecondaryLabel` inline muted 14/20 in one `Text.rich`. The secondary part truncates first, via a `Flexible`/`RichText` layout — do not concatenate strings.
   - Line 2: exactly one context line, by priority:
     (a) 1brc reach text (`viewerOnly` → «Can't see you»);
     (b) New: `trustLineOverride` ("Joined via your invite · 1 d");
     (c) capability cue (closeAck > commitRole > forwardedFor, as today);
     (d) private tags (`CapabilityCueStrip` → tags that fit + "+N");
     (e) counts (`_FriendContextCountsRow`: forwarded · shared) with the interaction suffix;
     (f) trust sentence + interaction time.
   - Selected state: `selection` fill clipped to the card group shape (not `cardRadius` on a bare row).
   - Behaviour-neutral except that lower-priority lines are hidden (the profile shows them all).
6. **Placeholder rows** — `features/friends/ui/widget/people_without_accounts.dart` (`PeopleWithoutAccounts`, `_PersonRow`):
   - Same row anatomy as change 5, with a leading 40 px placeholder avatar: the phantom's emoji/photo where x7mr.6 provides it, else initials on the neutral swatch.
   - Name `titleSmall` (was `titleMedium`); status `TenturaStatusText` always as line 2; tags (one line, fitting + "+N") as line 3 only if present — max 3 lines.
   - Copy link becomes a shared trailing control (change 8). Wrapped in the section card group of change 4.
7. **Person tag chip** — `design_system/components/person_tag_chip.dart` `PersonTagChip`:
   - 24 px min height, radius `tag` 8, fill `inset` (`chipInCard` + border in dark on cards), label 12/16 600 `onSurface`.
   - Tag colour only on the glyph (or a 8 px dot when there is no glyph).
   - **Shared**: used by the Field tag row/magnet layer, forward tag picker, phantom panel and own-tag chip. The Field style plan references this change and must not restyle the chip again.
8. **Copy-link control** — evolve the `TextButton` in `_PersonRowState` into a small widget in `features/friends/ui/widget/` (`InviteCopyLinkButton`):
   - Text button "Copy link" when the row has ≥ 400 px; otherwise an icon button `content_copy` with a 48 px target.
   - Semantics label `personCopyLinkFor` (new l10n: en "Copy invitation link for {name}", ru «Скопировать ссылку-приглашение для {name}»).
   - Success snackbar/announcement as today; failure path keeps the existing error.
   - Reused by change 9's pending rows.
9. **Invitations tab** — `friends_screen.dart` `_InvitesTabBody`, `_InvitesSegmentList`, `_InviteListTile`:
   - `TenturaUnderlineTabs` segment row → a single-select filter chip row (`ChoiceChip`/`FilterChip` themed by U4, 32 px) with the same `segment` state. No count on the Pending chip.
   - Keep `Friends.InvitesSubtitle` text as a quiet line under the chips.
   - Section headers → `TenturaSectionHeader`; lists → card groups.
   - `_InviteListTile`: leading avatar/placeholder; age line for **every** pending invite. Personal invites gain the `invitePendingSubtitle`-style line from `createdAt`; wording changes to "Invite link created {age}" — new key `invitePendingCreatedAgo`, en + ru.
   - Trailing: `InviteCopyLinkButton` + ⋮ (`PopupMenuButton`: Edit name [legacy unnamed only], Delete → existing `InvitationRemoveDialog`). The visible red trash `IconButton` is removed.
   - Keep tab ids `invites-segment-pending/accepted` as chip keys.
   - Behaviour: the row tap keeps today's action. Copy link copies `inviteShareUri(invitation.id)`.
   - `AcceptedInviteListTile`: restyle to the row anatomy, no trailing actions.
10. **Search** — `FriendsListBody`:
    - On compact, while search is open the `TenturaPageTitle` block is replaced by the search field (Back + Clear), and tabs stay.
    - Placeholders are filtered by `constellationNameMatches(person.displayName, query)` and shown in their section. **Behaviour change** — today `additionalPeople` is hidden while searching.
    - No-match copy gets a Clear search button (new key `friendsPeopleSearchClear`, or reuse `constellationSearchClear` if wording fits: en "Clear search", ru «Очистить поиск»).
    - Escape closes search (`Shortcuts`/`CallbackShortcuts`).
11. **Desktop list-detail at root** — `FriendsScreen` on `WindowClass.expanded`:
    - Wrap in the existing `TenturaListDetailLayout`. The list = the Trusted/Invitations content in a 360 px pane, with title, inline search field (search always visible on expanded) and tabs. The detail = a hint widget (new `PeopleDetailHint` in `features/friends/ui/widget/`; keys `peopleDetailHintTitle` en "Select a person" / ru «Выберите человека», `peopleDetailHintBody` en "Their profile and actions will appear here" / ru «Здесь появятся профиль и действия»).
    - Selecting a row keeps today's navigation: `showProfile(id, entry: kProfileEntryPeople)`, whose screen already renders `PeopleListPane` beside the profile.
    - `PeopleListPane` gets the same pane header (title + search) instead of its own `TenturaTopBar`, so the list does not jump between root and selection. Preserve scroll with a `PageStorageKey` shared by both.
    - Rounded panes and `frame` come from theme U5 / the per-screen frame rule.
12. **States**:
    - Initial load: skeleton rows (3 per card, `inset` blocks at row geometry) inside `TenturaFirstLoadGate`'s loading slot.
    - Refresh failure with rows: keep the rows + snackbar Retry (check `FriendsCubit` `loadError` handling; only presentation changes).
    - Only-placeholders: show the Not on Tentura yet section instead of `TenturaEmptyState` (today `listEmpty` already accounts for `additionalPeople`; keep, add a test).

### REUSE CONTRACT (blocking, copy into every bead)

Evolve in place:
- `FriendsScreen`, `FriendsListBody`, `PeopleOrderedList`, `NetworkPersonCard`, `PeopleWithoutAccounts`/`_PersonRow`;
- `_InvitesTabBody`/`_InvitesSegmentList`/`_InviteListTile`, `AcceptedInviteListTile`, `FriendsAppBarActions`, `PeopleListPane`;
- `PersonTagChip`, `TenturaPrimaryTabBar`, `TenturaListDetailLayout`/`TenturaListDetailSelection`;
- `TenturaSectionHeader`, `TenturaTechCard`, `TenturaCountBadge`, `TenturaPageTitle`, `TenturaEmptyState`, `TenturaFirstLoadGate`, `PresenceAvatar`/`TenturaAvatar`.

Do not add:
- a second person row, list, tag chip, section header, tab bar or list-detail layout;
- a new People screen for desktop.

`InviteCopyLinkButton` and `PeopleDetailHint` are the only new widgets, each extracted from existing code (the `_PersonRow` copy button) or trivially new (the hint). The verifier rejects a diff that adds any other parallel widget. Design-system tokens only (`context.tt`, `TenturaText`, Tentura components); start/end directional positioning. Regenerate l10n after ARB edits (en + ru); never hand-edit generated files.

### Beads

All beads depend on theme U1–U10 (and U11 for docs), **x7mr.7** and **1brc.8**. They run as one contiguous block in this order.

| # | Bead | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| PEO-1 | Root chrome: page title + subtitle, tabs under the title, actions Search / Add / ⋮ (scan, trust info, blocked), neutral tab count | medium | U2, U4, U6, U9; x7mr.4; 1brc.8 | Widget tests (compact 375×667 RU 2× and expanded): the `TenturaPageTitle` "People"/«Люди» is present on both widths; the subtitle shows the counts from fixture data; the top bar has exactly Search, Add person, ⋮ + account; ⋮ contains Scan invite code, How trust works and Blocked people on both widths; the Invitations tab shows a `TenturaCountBadge` (neutral) and no "(" in its label; existing `friends_app_bar_actions_test.dart` updated; no overflow at 360 px RU |
| PEO-2 | Section card groups: New · N, Trusted · N, Not on Tentura yet · N; empty sections omitted | medium | PEO-1, U7 | Tests: each non-empty section renders a `TenturaSectionHeader` with its count + a `TenturaTechCard` group; a fixture with no new people renders no New header; `people_list_activity_order_test.dart` order unchanged; dark theme fixture builds |
| PEO-3 | Person row: 72 px, name + inline secondary, one context line by priority, selection fill in card | medium | PEO-2, U8 | Tests per priority level (reach text > new > capability cue > tags > counts > trust sentence): exactly one context line is rendered; the secondary label is present in the same row and truncates before the name at 320 px width; row height ≥ 72 and grows at 2× text; selected row has `selection` colour; ⋮ tap does not open the profile |
| PEO-4 | Placeholder rows aligned: placeholder avatar, `titleSmall` name, status line, shared Copy-link control | medium | PEO-2 | Tests: the placeholder row has a leading avatar of list size; the name style equals the account row's name style; `InviteCopyLinkButton` shows text at ≥ 400 px and an icon (semantics "Copy invitation link for {name}") below; copy success/failure paths from `people_without_accounts_test.dart` still pass |
| PEO-5 | `PersonTagChip` neutral 24 px with coloured glyph/dot (shared DS) | simple | U3, U7 | Tests: chip min height 24, fill = `inset` (light) / `chipInCard` (dark), label colour `onSurface`, glyph/dot uses the tag colour; Field tag row and forward tag picker tests still pass |
| PEO-6 | Invitations: filter chips replace nested tabs; card groups; pending row with age line, Copy link + ⋮ (Edit / Delete); no visible trash | medium | PEO-1, PEO-4, U4 | Tests: no `TenturaUnderlineTabs` in the Invitations body; two chips with keys `invites-segment-pending/accepted`, switching them swaps lists; each pending row has an age line, an `InviteCopyLinkButton` and a ⋮ whose Delete opens `InvitationRemoveDialog`; no `Icons.delete*` icon visible in rows; accepted rows have no trailing actions; `friends_invites_segment_list_test.dart` updated |
| PEO-7 | Search: mobile title block swaps to the search field; placeholders searchable; no-match + Clear; Escape closes | medium | PEO-2, PEO-4 | Tests: with a query matching only a placeholder, the Not on Tentura yet section shows it; no-match shows the copy + Clear search, and tapping it clears the query; Escape key closes search; `friends_people_search_test.dart` updated |
| PEO-8 | Desktop root list-detail: 360 px list pane with title/search/tabs, hint detail pane, shared pane header with `PeopleListPane`, scroll preserved | complex | PEO-1..PEO-3, U5 | Tests at 1440×900: the root shows the list pane (width 360 ± token) and `PeopleDetailHint`; no profile fetch happens on open (fake cubit sees no `ProfileViewCubit` creation); tapping a row navigates to the profile route with `entry: people`; `PeopleListPane` renders the same header widgets; the list `PageStorageKey` is the same on root and selection |
| PEO-9 | States: skeleton loading rows, refresh failure keeps rows + Retry, only-placeholders state | simple | PEO-2 | Tests: first load shows skeleton rows inside card groups and no counts; a refresh error with existing rows keeps the rows and shows a Retry snackbar; only-placeholders shows their section and no `TenturaEmptyState` |

### Risks / open questions (recommendation first)

- **Q1 Desktop root becomes list-detail with a hint pane.** Recommend **yes**, no auto-select (Astra agrees). The alternative (keep a 720 px single column) wastes width and makes the layout jump on selection.
- **Q2 Where QR scan lives.** Recommend **⋮ menu** (x7mr keeps QR out of the add-person sheet). Revisit once x7mr has shipped.
- **Q3 "Mutual contacts" line from the mockup.** It needs a new query per person. Recommend **defer**: not in this epic; the priority chain falls back to the existing counts.
- **Q4 Placeholders included in search.** Recommend **yes**: users don't know which list a name sits in.
- **Q5 Duplicate placeholder listing** (Trusted › Not on Tentura yet + Invitations › Pending). Recommend keeping both for now with one row anatomy. Later, the Pending chip could show only unnamed legacy codes and Request invites once x7mr has removed new unnamed codes.
- **Risk**: `PersonTagChip` is shared with the Field and the forward picker. PEO-5 must run their tests; the Field style plan must not restyle it again.
- **Risk**: the compact title/tabs move changes the scroll structure (tabs scroll with content vs a pinned `TabBarView`). Recommend pinning the tab row as a `SliverPersistentHeader` under the scrolling title, so tab switching keeps working with per-tab scroll positions. PEO-1 owns this and tests tab switching after scrolling.
- **Risk**: hiding lower-priority context lines removes at-a-glance info (counts for people who have tags). Accepted: the profile shows everything. Revisit after QA.


## Profile (#1386)

Builds on `docs/plans/redesign-b2-theme-tokens-plan.md` (rev 2). Tokens and components are referenced by name only. Mockups: `b2x-profile-mobile-light` (another person, mobile) and `b2x-people-desktop-light` (profile as the People detail pane). There is no mockup for the own profile or for the desktop profile without the list; both are derived below. Critique: `screens/profile/critique.md`; Astra review: `screens/profile/astra.md` (codex gpt-6-astra, low; ran normally).

### Purpose & states covered

The profile answers: **who is this, can I reach them, what are we doing together, and what do I privately know about them.** The own profile is a compact account hub.

States, from the ticket and the code:
- **Other · trusted + mutually reachable**: `PersonActionPolicy.primaryAction == sendRequest` (ticket shot 2).
- **Other · not trusted**: `primaryAction == trust`; "Request options" shows when they can see me.
- **Other · trusted but not mutually visible**: `primaryAction == none`; "Request options", or the "can't reach" reason.
- **Other · availability paused/limited**: send blocked by `availability.blocksNewRequestsOn`.
- **Other · blocked fallback**: `BlockedProfileViewBody`.
- **Other · opened from People on a wide window**: `TenturaListDetailLayout` with `PeopleListPane`.
- **Own profile**: identity, availability, Network and App menus, pending joiner review entry, name nudge (ticket shot 1).
- Out of scope: "Not on Tentura yet" placeholders. They open `PhantomContextPanel`, not this screen, and x7mr owns them.

### Findings (critique merged with Astra; [A] = Astra-originated)

1. **The first screen is spent on a centred 120 px avatar and padding.** The name appears only in the 20 px app bar. Actions start at about half the viewport on mobile, and the own profile's first menu row sits under the notification banner. The banner itself goes away in Requests RQ2.
2. **Identity, metadata and actions are disconnected.** The avatar is centred, the meta lines hang left, and the own "Open to requests" status sits ~650 px away from its "Change" on desktop. [A] A centred avatar is not wrong in itself; the problem is the disconnection. The horizontal B2 hero fixes it.
3. **Duplicate actions.** "Send a request" (filled) and "Forward" (outlined) both call `ScreenCubit.showForwardToPerson(id)` (`profile_view_body.dart:345`, `:375`). "Request options" (`:397`) opens the same screen. The person-forward screen already pins «Create a new request for …» (#605). [A] Resolution: **one request entry point**. Drop Forward from the profile; the B2 mockup's two buttons are not reproduced, because they would be two labels for one destination.
4. **Three tag systems share one heading.** "Your tags for <full name>" + "Edit" opens `EditCapabilitiesDialog` (capability labels). Under it, "+ Tag" belongs to `PersonTagsBlock` (private people tags). Then come an "Automatic" heading with four 40 px sparkle chips, and a separately bordered "Tag X?" `MutualTrustTagSuggestion` whose "Add" looks disabled with no hint. [A] Separate the data models by name: private tags vs "Can help with". Automatic facts become a subdued "Connection details" part of the relationship card.
5. **Spacing bug:** the suggestion card's top edge touches the Automatic chip row, with no gap (mobile and desktop, both themes).
6. **Trust and reach are loose rows.** They use different icon colours (the reach ⓘ is primary-tinted, the trust icon grey) and have no container. 1brc.5 already rewrites the reach copy and swaps eye → link/link_off; this plan only restyles the container.
7. **No tonal surfaces.** Bare text on `bg` sits next to hairline-outlined menu groups and an outlined suggestion card: three surface treatments. Dark mode has the same "floating text" problem the owner flagged. [A] Not everything gets a card: the hero stays on `bg`; relationship, tags, mutual trust, shared Requests and menus become cards.
8. **The relationship content sits below the settings-style menus.** On mobile, "Working on together" / "Forwarded to them" (`ProfileSharedBeaconsSliver`) render at the very bottom, as full `BeaconCardShell` cards with an extra lifecycle-pill line. [A] Relationship content outranks general "recent" content. Order it before network navigation, Working on together first. A general posts feed ("Anna's recent" in the mockup) has no data source: deferred (Q3).
9. **Mutual trust is an on-demand menu row** (`MutualFriendsButton`). B2 shows it as content: avatar stack, count and names. [A] Unknown is not zero: keep a loading/retry state inside the card; keep the label **Mutual trust**, the relationship the data actually encodes (do not rename it to "mutual contacts").
10. **Initials on amber swatches, and a blue self ring on the own 120 px hero.** U8 fixes the swatches. On one's own profile the self ring is noise; drop it at hero size only.
11. **Desktop wastes width.** The own profile has a ~700 px identity column holding three lines, with five menu rows in a 350 px side pane. The other profile from People has a 690 px column with 650 px-wide buttons. B2: a horizontal hero with inline actions, cards below, side-by-side groups only when each keeps enough text width.
12. **The detail header keeps a back arrow while the People list is visible beside it.** [A] Hide it only when back would just reselect the visible list; keep it when the pane has its own history (e.g. opened from a Request).
13. **Own profile:** no bio and no empty-bio prompt; the edit action is a 44 px pencil icon. Availability is plain status text with a far "Change". Rating and Log out hide in ⋮.
14. **A11y:** own app-bar icon buttons are constrained to `tt.buttonHeight` (44), under the 48 target. RU headings with interpolated long names wrap or ellipsize. [A] Pending/error handling for trust, availability and tag writes: prevent double submit, restore the value on failure. Accessible names on QR, ⋮ and reach-ⓘ. The last item must never sit under the bottom nav.

Astra items rejected:
- "Consolidate Rating and Log out into Settings": navigation change outside the visual pass, and Rating is a debug/demo screen (1brc keeps it). The ⋮ menu stays; restyled only.
- "Coral may subtly mark the tag suggestion": tags are not a decision awaiting the viewer in the attention sense (theme plan §2.4); the suggestion stays neutral.
- "Show a 'Trust Anna' button instead of the switch when trust is the enabling step": the switch *is* the trust action (#140, `PersonPrimaryAction.trust` renders nothing on purpose). The redesign gives the switch row title weight instead of adding a second control.
- [critique] "Actions within the first 200 px" as a hard rule: [A] correctly flagged that real names, bios and RU copy may need more room. Kept as a target, not an acceptance check.

Owner-protected choices (not reopened): expressive detail title, circular avatars, one primary action per state.

### Target design per state

**Shared hero, the `ProfileIdentityHeader`, on `bg` and not a card:**
- Mobile (390): avatar 104 (`avatarBigSize`) at the start, gap 16. Column: name in `TenturaText.detailTitle(context)` (28/34, max 3 lines, wraps). Then one `meta` line: "On Tentura since Mar 2026 · last seen 2 h ago" (presence omitted when unknown; wraps to 2 lines in RU). Then the availability line for other people when relevant (`TenturaStatusText`, tone as today). The bio (`ShowMoreText`, `body`) goes **below** the row, full width, top gap 12.
- Desktop (≥ regular): avatar 120, name 36/42, the same meta line, and the action row inside the hero column under the meta line.
- App bar (`TenturaTopBar`): back (where §12 allows), QR (`ShareCodeIconButton`), ⋮. **No title text** while the hero is visible; the name appears in `titleLarge` after scrolling past the hero (theme plan §6.1 threshold pattern).

**Other · trusted + reachable (mobile):**
1. Hero.
2. Action row: one filled **Send a request** (40 px pill, content width; full width allowed if RU needs it). Opens `showForwardToPerson`. No Forward button.
3. **Relationship card** (`TenturaTechCard`): line 1 shows the trust icon (`icon` colour), "You trust them" in `titleSmall` and the switch (check thumb) at the end. Line 2 is the 1brc.5 reach line (link/link_off + long copy, `bodySmall` `textMuted`) with a neutral ⓘ (`icon` colour, 48 px target). Below, after a `divider`, the **Connection details** sub-row: automatic facts as small read-only tags (24 px `inset`, no icon, wrap). Hidden when there are none.
4. **Working on together** card, then a **Forwarded to them** card. Each has a section header (`TenturaSectionHeader`, `sectionTitle` + neutral count) and up to 3 entries in post-RQ3 `BeaconCardShell` compact form. Line 1: the 64 px thumbnail or category tile from RQ4, plus the title (`cardTitle`, 2 lines). Line 2: one `meta` line merging lifecycle + reaction ("Active · offered help · 2 d", "Closed · declined: <reason>"). The forward note is a 2-line `TenturaInsetBox` quote. When there are more than 3 entries, "See all" opens `showInvolvedBeaconsOf(id)`. Each section is omitted when empty (no empty cards).
5. **Private tags card**: header "Your private tags" + `meta` hint "Only you see these" at the end. Line 2: the user's tags (24 px `inset`, removable ×) + "+ Add tag" (outline `addTagOutline`). The **Tag X? suggestion** follows directly below inside the same card, after a `divider` with 12 gap. Its prompt "Tag them?" + hint "Select tags to add" in `meta`, then selectable 32 px filter chips (distinct from passive tags), then "Not now" text button + "Add" tonal (disabled until a selection is made; the hint explains why).
6. **Can help with** card (capability labels, only when `isFriend`): title "Can help with" + a "Edit" text button; capability chips read-only. Shown only when the person has labels or the viewer can edit them.
7. **Mutual trust** card: line 1 "Mutual trust" + neutral `TenturaCountBadge`. Line 2: a 24 px avatar stack (max 5) + "Tom, Lena and Sofia" (`meta`, 1 line). A chevron opens the existing `MutualFriendsSheet`. Loading = inline progress; error = "Couldn't load · Retry" text button. When zero after a completed load: one muted line "No mutual trust yet", no chevron.
8. **Network** card (`TenturaMenuGroup`): Invite tree; Requests I'm involved in.

**Other · not trusted:** Hero, then **no filled button**. The relationship card comes first, with the switch row as the trust action. If `showRequestOptions`: one **tonal** "Request options" button under the relationship card. Then the rest as above, with the tags card using the `PersonTagsBlock` own-heading form when `!isFriend`.

**Other · trusted, not mutually visible:** Hero; relationship card with the reach reason. If `showRequestOptions`: a tonal "Request options". Otherwise the `profileRequestUnavailable` text inside the relationship card, as line 3. No invented action.

**Other · paused availability:** availability line in the hero (tone `warn` as today, not attention); no request button (policy already removes it); the rest unchanged.

**Other · blocked fallback:** `BlockedProfileViewBody` restyled into the hero layout (name, "You blocked this person") with its existing unblock/report actions in a card. No relationship, tags or suggestion.

**Other · desktop, with the People list beside it** (detail pane ≈ 700–760 px): horizontal hero (120 avatar, inline action row). The relationship card spans the pane. Shared Requests follow. Then private tags | mutual trust side by side **only when each column is ≥ 320 px at the current text scale**; otherwise they stack. Network comes last. Back arrow hidden per §12.

**Other · desktop, without the list:** centred area ≤ 1040 px. Full-width hero, then 2 columns (≈ 2:1, gap 24). Main: relationship → Working on together → Forwarded to them. Supporting: private tags (+ suggestion) → Can help with → mutual trust → network. Below the threshold it collapses to one column in **main-then-supporting order**, so reading and focus order stay coherent.

**Own profile (mobile):**
1. `ProfileIdentityHeader` with no self ring, then the bio. When the bio is empty: one muted line "Add a few words about yourself" next to the action, no extra card.
2. Action row: tonal **Edit profile** (`showProfileEditor`); replaces the app-bar pencil (removed). App bar: QR, ⋮ (Rating, Log out).
3. Pending joiner review entry (existing `TenturaMenuTile`, now in a card) when present; `ProfileNameNudge` stays above the hero as today.
4. **Availability card**: icon, status title ("Open to requests" / "Limited" / "Paused", tone as today: neutral/info/warn, never attention), secondary line (end date / limits), trailing "Change" text button **in the same row**.
5. **Network** card (Invite tree, Requests) and **App** card (How Tentura works, Settings): `TenturaMenuGroup` as borderless cards, 56 px rows, `icon`-coloured leading icons.

**Own profile (desktop):** centred ≤ 960 px. Full-width hero with the Edit profile button inline. Then 2 columns: availability (+ joiner review) | Network + App. No empty identity column, no hairline divider between panes.

**Dark:** identical layout; cards `card` on `bg`, insets `inset`, the switch check thumb per the U4 switch theme. The reach ⓘ and trust icon both use `icon`.

### Change list

1. **Shared hero.** Evolve `_ProfileAvatarSection` (`features/profile_view/ui/widget/profile_view_body.dart`) into a public `ProfileIdentityHeader` in `features/profile/ui/widget/profile_identity_header.dart`, used by both `ProfileViewBody` and `ProfileBody` (identity part). Its parameters: profile, `showSelfRing: false`, an optional presence line, availability line and actions. It absorbs `ProfileMemberSinceLine` + the presence line into one meta line (keep `ProfileMemberSinceLine` as the text builder, no duplicate formatter). The inline avatar code in `ProfileBody` is deleted. Uses `TenturaAvatar.big` / `SelfAwareAvatar.big` (after U8 sizes), `TenturaText.detailTitle(context)`, `bodySmall` meta. Behaviour-neutral.
2. **Title on scroll.** `buildProfileViewAppBar` / `buildProfileAppBar` show `ProfileAppBarTitle` only after the hero scrolls out. A `ScrollNotification` threshold in the screen's existing scroll view, per theme plan §6.1; no collapsing app bar. Behaviour-neutral.
3. **One request entry.** `_ProfilePrimaryAction` + `_ProfileSecondaryActions` (`profile_view_body.dart`) merge into one `_ProfileRequestAction`: filled "Send a request" when `canDirectSendRequest`, tonal "Request options" when `showRequestOptions`, the reason text when `showSubjectCantSeeViewerReason`, nothing otherwise. The Forward button is removed. **Behaviour change** (an entry removed; the destination is unchanged). Q1. No new ARB keys; `labelForward` keeps its other users.
4. **Relationship card.** Wrap `_ProfileTrustRelationLine` (`TrustToggleLine`) + `_ProfileVisibilitySection` (`ProfileFactRow`) in one `TenturaTechCard`. The trust row text takes `titleSmall`; ⓘ takes `icon` colour (fix the primary tint in `ProfileFactRow`'s trailing button). It hosts **Connection details**: move the automatic-tag rendering out of `PersonTagsBlock` behind a parameter (`PersonTagsBlock(showAutomatic: false)` on the profile + a new public `PersonAutoTagsRow` extracted from the same file, rendering 24 px read-only tags without the sparkle icon). Do not copy the loading logic: the row reuses `PeopleTagsCase.autoTagsOf`. ARB: `profileConnectionDetails` ("Connection details" / «Как вы связаны»). Visual + copy.
5. **Private tags card.** In `_ProfileCapabilitySection`, split the two models. `PersonTagsBlock` (people tags) is rendered under the header `profilePrivateTagsTitle` ("Your private tags" / «Ваши личные метки») + `profilePrivateTagsHint` ("Only you see these" / «Видите только вы»). Restyle `PersonTagsBlock`'s own tags to the `PersonTagChip` 24 px spec, with "+ Add tag" as an outlined 24 px pill. `MutualTrustTagSuggestion` moves inside the same card below a divider with a 12 px gap; it gets `profileTagSuggestionHint` ("Select tags to add" / «Выберите метки, чтобы добавить»); its chips use the 32 px filter-chip theme. This fixes the zero-gap bug. `profileYourTagsFor` is retired (dead key removed in the cleanup bead). Visual + copy.
6. **Can help with card.** Capability labels (`CapabilityTagFilterChip` read-only + "Edit" → `EditCapabilitiesDialog`) get their own card titled `profileCanHelpWith` ("Can help with" / «Может помочь с»), only when `isFriend` and (labels non-empty or editable). Visual + copy.
7. **Shared Requests.** `ProfileSharedBeaconsSliver`: section order becomes Working on together → Forwarded to them, each with a `TenturaSectionHeader` + neutral count. Entries keep `BeaconCardShell` (post-RQ3) + `BeaconCardHeaderRow` (post-RQ4 thumbnail/category tile). `_LifecyclePill` is deleted and lifecycle merges into `_ReactionRow`'s meta line (one line: lifecycle · reaction · time). `_ForwardNote` becomes a `TenturaInsetBox` quote (2-line clamp). Show 3 per section + "See all" (`profileSharedSeeAll`, "See all" / «Все») → `showInvolvedBeaconsOf(targetId)`. Raw `EdgeInsets`/`kSpacing*` and the 14 px icon size are replaced by tokens; the `scheme.tertiary` reaction colour → `tt.good` (offered help is a positive fact; this coordinates with the U1 tertiary audit). Visual; "See all" is a new entry to an existing route.
8. **Mutual trust card.** Evolve `MutualFriendsButton` into a card form (same class, same file). It loads **on first build** instead of on tap (Q2) and shows stack + count + names, loading/retry/zero states as above. The chevron opens `MutualFriendsSheet`. It leaves `ProfileViewNetworkGroup`. **Behaviour change** (eager query).
9. **Network card.** `ProfileViewNetworkGroup` keeps Invite tree + Requests I'm involved in. `TenturaMenuGroup`'s card styling comes from U7; no local overrides.
10. **Desktop composition.** Evolve `TenturaSupportingPaneLayout` (used only by the two profile screens): add a `header` sliver spanning both columns. Replace the two independently scrolling panes + `TenturaVerticalHairline` with **one** `CustomScrollView`: header, then a `SliverCrossAxisGroup` of main (flex 2) and supporting (flex 1, min 320). Admission comes from the measured available width at the current text scale (theme plan §4.3 rule). It collapses to main-then-supporting. The ≤ 1040 (other) and ≤ 960 (own) caps come from tokens (`contentMaxWidth` variants). `ProfileViewScreen` in list-detail mode hides the back arrow when the router's previous entry is the People list (`entry == kProfileEntryPeople`).
11. **Own profile.** `ProfileBody` identity part uses `ProfileIdentityHeader(showSelfRing: false)` + an Edit profile tonal button (`profileOverflowEdit` already reads "Edit profile"). The pencil `IconButton` leaves `buildProfileAppBar`. Empty bio: `profileBioEmptyPrompt` ("Add a few words about yourself" / «Расскажите немного о себе»). `OwnProfileAvailabilityControl` moves into a `TenturaTechCard` row with a leading icon (`Icons.event_available_outlined`); the "Change" stays a `TenturaTextAction` in the row. The joiner review tile moves into a card. The own app-bar icon buttons get `MinInteractive`/48 constraints instead of `tt.buttonHeight`.
12. **Write states.** The trust switch, availability change and tag add/remove keep their in-flight state: the control is disabled while pending, the prior value is restored with a snackbar on failure. Audit `ProfileViewCubit.addFriend/removeFriend` and `PersonTagsBlock._remove`: add only where missing.

### REUSE CONTRACT (blocking in every Profile bead)

Evolve in place:
- `ProfileViewBody`, `_ProfileAvatarSection` → `ProfileIdentityHeader` (the single hero for both profiles); `ProfileBody`, `ProfileMemberSinceLine`.
- `_ProfileTrustRelationLine` / `TrustToggleLine`, `_ProfileVisibilitySection` / `ProfileFactRow` (after 1brc.5).
- `_ProfileCapabilitySection`, `PersonTagsBlock` (+ an extracted `PersonAutoTagsRow` from the same file), `MutualTrustTagSuggestion`, `CapabilityTagFilterChip`, `PersonTagChip`.
- `ProfileSharedBeaconsSliver` with `BeaconCardShell` / `BeaconCardHeaderRow` (as left by RQ3/RQ4).
- `MutualFriendsButton` / `MutualFriendsSheet`, `ProfileViewNetworkGroup`, `TenturaMenuGroup` / `TenturaMenuTile`.
- `TenturaSupportingPaneLayout`, `TenturaListDetailLayout`, `buildProfileViewAppBar`, `buildProfileAppBar`, `ProfileAppBarTitle`, `OwnProfileAvailabilityControl`, `BlockedProfileViewBody`, `TenturaAvatar` / `SelfAwareAvatar`, `PersonActionPolicy` (read-only use; no new policy).

Do not add a second profile header, tag block, mutual-trust widget, Request row/card or pane layout beside these. The verifier rejects a diff that adds a Widget subclass duplicating one of them. Design-system tokens only. Regenerate l10n after ARB edits (en + ru).

### Beads

All run after the theme epic (U1–U10) and after 1brc (which edits the same profile rows). Profile beads come after Requests RQ3 + RQ4 (card shell and header row). Sizes are Alloy tiers.

| # | Bead | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| PF1 | Shared `ProfileIdentityHeader` + title-on-scroll, both profiles (items 1, 2) | medium | U2, U3, U6, U8, 1brc.3, 1brc.5 | (a) Both `ProfileViewBody` and `ProfileBody` render exactly one `ProfileIdentityHeader`; `ProfileBody` contains no direct `SelfAwareAvatar.big`. (b) At 390 wide the avatar is 104 and the name uses the `detailTitle` style; at 1440, 120. (c) One meta text containing both "On Tentura since" and the presence text (fixture with presence); without presence, no " · " suffix. (d) The bio renders below the avatar row (its y-offset > the avatar bottom). (e) The app bar has no name text at scroll 0 and shows `ProfileAppBarTitle` after scrolling 300 px. (f) Own hero: no self ring (`showSelfRing: false`). (g) RU 375×667 at textScaler 1.3 with a 40-character name: no overflow. |
| PF2 | One request entry point per policy state (item 3) | simple | PF1 | (a) Mutually visible fixture: exactly one `FilledButton` ("Send a request") and no "Forward" button. (b) Not-trusted fixture where they can see me: no `FilledButton`, one tonal "Request options". (c) Trusted-not-visible fixture where they can't see me: `profileRequestUnavailable` text, no button. (d) Paused availability: no request button. (e) Each button calls `showForwardToPerson(id)` once (mock `ScreenCubit`). |
| PF3 | Relationship card + Connection details (items 4, 12) | medium | PF1, U4, U7, 1brc.5 | (a) Trust switch and reach line are descendants of one `TenturaTechCard`. (b) The reach ⓘ icon colour equals `tt.icon` (not primary). (c) Automatic facts render as `PersonAutoTagsRow` inside that card, without sparkle icons; `PersonTagsBlock` on the profile renders no "Automatic" heading. (d) No auto facts → no Connection details row. (e) A failed `addFriend` restores the switch to off and shows an error snackbar; the switch is disabled while pending. (f) RU 375 px: the long reach copy wraps to ≤ 3 lines with no overflow. |
| PF4 | Private tags card with inline suggestion; Can help with card (items 5, 6) | medium | PF3, U4 | (a) The header text is "Your private tags" with the "Only you see these" hint; no text containing the person's name in the header. (b) Own tags render as 24 px `PersonTagChip`s; "+ Add tag" is present. (c) `MutualTrustTagSuggestion` is inside the tags card; the vertical gap between the tags row and the suggestion is ≥ 12 (fails today: 0). (d) Add is disabled with no selection and the hint text is visible; selecting a chip enables it. (e) The Can help with card shows only for `isFriend` and opens `EditCapabilitiesDialog` from "Edit". (f) `profileYourTagsFor` no longer referenced. |
| PF5 | Shared Requests + mutual trust + network cards (items 7–9) | medium | PF1, RQ3, RQ4, U10 | (a) With both lists, "Working on together" appears above "Forwarded to them". (b) Entry count per section ≤ 3; with 5 entries "See all" is present and calls `showInvolvedBeaconsOf(id)`. (c) No `BeaconCardPill` lifecycle line; the meta line contains the lifecycle and reaction text. (d) The forward note renders in a `TenturaInsetBox` with maxLines 2. (e) An empty section is absent. (f) `MutualFriendsButton` requests mutual friends on first build (repository mock called without a tap). It shows the count badge + names for 3 profiles, "No mutual trust yet" with no chevron for 0, and a Retry for an error. (g) The reaction "offered help" uses `tt.good`, not `colorScheme.tertiary`. |
| PF6 | Own profile: Edit profile action, empty bio prompt, availability card, menu cards, 48 px targets (item 11) | medium | PF1, U4, U7 | (a) `buildProfileAppBar` has no edit `IconButton`; the body has a tonal "Edit profile" that calls `showProfileEditor`. (b) Empty description → "Add a few words about yourself" visible; non-empty → absent. (c) Availability status + "Change" are in one `TenturaTechCard` row (same parent `Row`). (d) Paused uses the warn tone, never `colorScheme.tertiary`. (e) App-bar icon buttons have a hit size ≥ 48. (f) The joiner review entry renders inside a card when present. |
| PF7 | Desktop composition for both profiles (item 10) + back arrow in list-detail | medium | PF3–PF6, U5 | (a) `TenturaSupportingPaneLayout` builds one `CustomScrollView` containing a `SliverCrossAxisGroup` when the measured width allows; no `TenturaVerticalHairline`. (b) At 1440 without the list, the hero spans both columns and relationship + shared Requests are in the main column while tags/mutual/network are in the supporting one. (c) At 1440 with textScaler 1.5, or available width < threshold: one column, main before supporting. (d) Opened with `entry=people` at 1440, the detail header has no back button; opened from a Request route, it has one. (e) Own profile at 1440: content width ≤ 960, availability and menu cards side by side. |
| PF8 | Profile cleanup: dead l10n keys, docs screenshot set, duplicate-widget audit | simple | PF1–PF7 | (a) `profileYourTagsFor` and other keys orphaned by PF2–PF6 are removed from en + ru ARB and the generated l10n has no references. (b) An audit note lists every new Widget subclass in the epic and what it extends (only `ProfileIdentityHeader` and `PersonAutoTagsRow`, both evolved/extracted). (c) `client-gates` + `client-affected` green. |

Order: PF1 → PF2; PF1 → PF3 → PF4; PF1 + RQ3 + RQ4 → PF5; PF1 → PF6; PF3–PF6 → PF7 → PF8.

Closeout: [Profile widget audit, localization cleanup, and structural coverage](redesign-b2-profile-close.md).

### Risks / open owner questions

- **Q1. Drop the Forward button** (B2 mockup shows Send a request + Forward). Today both open the same person-forward picker, which already offers «Create a new request for …». *Recommendation:* one button. If the owner wants two genuinely different actions, the alternative is Send a request → `showBeaconCreateFor(id)` (new Request addressed to them) and Forward → the picker. That is a product change to the forward flow, filed separately.
- **Q2. Mutual trust loads eagerly** (one extra query per profile open) instead of on tap. *Recommendation:* eager. It is the most useful trust signal on the page, and the card handles loading/error. Keep on-demand only if dev perf shows cost.
- **Q3. "<Name>'s recent" posts** (mockup) need a new "posts by person visible to me" query; there's no data source. *Recommendation:* defer to a follow-up issue; this redesign shows only the shared Requests.
- **Q4. Capability labels on the profile** ("Can help with", viewer-assigned) vs private people tags: both are kept, in separate cards. *Recommendation:* keep both for now; whether capability labels survive next to people tags is a product question for the people-tags roadmap.
- **Q5. Own profile "Requests" row** duplicates the Requests tab's "Created by me" filter. *Recommendation:* keep it (an account shortcut, not an adjacent duplicate) and revisit after Requests RQ1 lands the filter sheet.
- Risk: 1brc.2/.3/.5 rewrite the same avatar and reach rows. PF1/PF3 must start from the post-1brc tree, so the epic gate on 1brc.8 is required.
- Risk: PF7 changes the scroll model (one scroll instead of two panes). Pull-to-refresh and the People list's own scroll must keep working: tests in PF7(a–c), plus a browser check at 1024 and 1440.
- Risk: RU long names in the hero and the "Request options" button width. RU 375×667 at 1.3 is in PF1 and PF3 acceptance.


## Field (style-only, no issue yet)

Route `#/home/constellation` (users see **Field**). Code: `packages/client/lib/features/constellation/ui/**`, legend and person panel in `packages/client/lib/features/graph/ui/widget/`, backdrop colours in `packages/client/lib/design_system/tentura_field_backdrop_colors.dart`, tag palette in `design_system/tentura_tag_colors.dart`.

**Scope: style only.** Layout positions, hit targets, gestures, camera, Arranging mode, glow/hide/recency, semantic zoom, tag lens/magnets, filters, counts and Map/List state stay exactly as they are (epics #938, #256, #255, #699 own them). This pass restyles the chrome and re-maps canvas colours onto B2 roles in light and dark. No mockup exists. The B2 reference is the other screens' mockups (`b2-requests-mobile-light/dark`, `b2x-people-desktop-light`) plus the theme plan.

### Purpose & states covered

The Field is the zoomable map of the viewer's people, Requests and Posts. States reviewed from recent QA shots, since #1387 has no Field shots and no dark shot exists:
- Map, desktop: default zoom (`r146-on-field-no-focus`), and a person with posts fanned out plus «Show fewer» (`20261103-213409-field-labels-desktop`).
- Map, mobile: 375 RU with the minimap open (`…-se-ru`), and 384 with the hold hint and FABs (`field-arrange-fab-tune-icon`, `field-fitall-small-nodes`).
- List view, desktop: a person section with pinned and unpinned Requests and «+27 more» (`1329-…`), plus search and link proposals (`1334-…`).
- Sheets over the Field: Import from contacts (`1335-…`). Code also has the filter sheet, hidden sheet, layout history, Request/Post preview, pin placeholder, composer, legend and person context panel.

### Findings

Merged from critique.md and Astra (A = Astra-originated).

1. **Semantic colour collision (blocking for theme U1).** `ColorScheme.tertiary`, today `good` green, paints:
   - in the Field: help branches, forwarded/inside/draft-recipient edges, the «they trust you» rim, the minimap viewer dot, the legend help swatch and the paint cache key in `constellation_body.dart`;
   - in 5 other features: `coordination_ui.dart`, `activity_list.dart`, `unified_forward_row.dart`, `basic_chat_body.dart`, `profile_shared_beacons_sliver.dart`.

   Once U1 remaps tertiary to coral attention, the whole help network would turn coral and claim «awaiting your decision». `ColorScheme.secondary` (today = brand) paints the selection ring, attachment/grew-from edges and the new-ring accent, but B2 does not define `secondary`. The Field needs its own semantic roles. (A) Replacing every tertiary with `good` would only move the collision: green means help, not trust, viewer identity or forwarding.
2. **Label plates dominate the canvas.** `_LabelPlate` (`constellation_viewport_overlay.dart`) draws a `surface` fill with a 1 px `outlineVariant` border and 8 r: dozens of grey boxes. The label text is `labelSmall` (11 px), below the B2 floor.
3. **Layer chips are a solid blue band.** All chips render selected-tonal, and their counts carry the same weight as the labels. The row clips mid-word at 375/384 px. (A) All-on is a real state: keep the checks and quieten the counts.
4. **Tag row reads as alarms.** It shows pink/red tag pills with a red initial disc, plus a free-floating ⋮ per tag. Red and orange tags (`TenturaTagColors`, Tailwind-600 accents) collide with the coral attention colour, and the same hues feed tag hulls and the glow. Auto-tags add a third chip style (dashed outline).
5. **Camera FABs look like primary actions.** Fit, locate, arrange and minimap are four light-blue `IconButton.filledTonal` circles. They collide with the hold hint and with labels on mobile.
6. **The minimap looks like a glitch.** It is a square with `surfaceContainerHigh` fill, no radius, hairline or elevation, and it covers about 25 % of the mobile map. The viewer dot uses tertiary.
7. **The hold hint is a raw strip.** It is a full-width grey strip in `bodySmall`, and its OK button is partly covered by the FABs. The occlusion is a layout bug, out of scope (see #1034).
8. **«Show fewer» is a heavy rectangle.** It is a big `surfaceContainerHighest` block with 10 r, larger than the node it belongs to.
9. **Top bar has a wall of equal icons.** Six equal tool icons sit beside Map/List; `+ create` gets no emphasis. Style-only answer: neutral `icon` colour for tools, primary only for Create, positions unchanged. (A) Do not move the title or regroup the tools in this pass.
10. **List view slabs.** Rows are grey `surfaceContainerHigh` slabs with three lines per fact, the person header is a bare 14 px label, «+27 more» is a tonal rectangle, and link-proposal cards are full-bleed white slabs with no radius.
11. **Hard-coded container roles.** `surfaceContainerHigh/Highest` appears in 20 Field and graph files: notice card, overflow chips, empty-filter banner, arranging toolbar, forward-tree bar, previews, legend and person panel. These drift from B2's three surface steps.
12. (A) **Zoom caveat.** A 12 px label scaled to 50 % is still 6 px on screen. Token changes cannot promise legibility «at every zoom». Validate every zoom level at which labels are visible today; a screen-space floor would be a rendering change, out of scope.
13. (A) **Dark risks.** Additive glow can glare once its source colour changes. Overlapping hulls can blend into warning-like hues. Plates must stay opaque so edges, hulls and glow never change text contrast.
14. **Name collision.** `tt.attentionHighlight` (= brand, used by the unread glow) must not be re-pointed to the new coral attention family.
15. **The notification banner eats about 70 px of the map.** It is a global issue owned by the Requests plan (setup chip); not changed here.

Astra items rejected:
- «Coral for < 24 h expiry contradicts B2»: accepted at theme level in theme plan rev 2 (`warn` for lifetimes).
- Explicit dark text values (#E3E9EF / #B5C1CC) and a separate `field.outline`: use the theme plan tokens (`text`, `textMuted`, `outline`), no Field-only greys.
- Violet «relationship» hue for mutual trust: adds a palette family outside B2, and badge epic 1brc is changing trust marks anyway. Trust stays primary; direction is already carried by the arrow glyph and width.

### Target design (style only; same positions and bounds)

| Element | Current style | B2 style (token / component) |
|---|---|---|
| Canvas background | `scheme.surface` (#F8FAFC / dark surface) | `bg` (#EFF3F8 / #0E1216). No change in code; follows `ColorScheme.surface` after U1 |
| Contour lines | lerp(surface→onSurface, 8 % / 6.5 %) | same derivation on the new `bg`; re-verify the 1.05–1.25:1 band test |
| Label plate (person / Request / Post) | `surface` + 1 px `outlineVariant`, 8 r, `labelSmall` 11 | opaque `card` fill + 1 px `photoHairline`, 8 r (`TenturaRadii.tag`), no shadow. Name `labelMedium` 12/16 600 `text`; Request title 12/16 600 + meta line 12/16 400 `textMuted`. Plate widths unchanged (120/144); line limits and truncation unchanged |
| Lifetime meta on Post plates («⏳ 23 h left») | text colour | `textMuted`; `warn` only when < 24 h (theme §2.4 rev 2: a deadline, not a decision) |
| Node avatars | old `avatarHues`, assorted rings | `TenturaAvatar` circles with B2 swatches (U8); photo hairline |
| Selection ring | `scheme.secondary`, 1.5 × focusRing | `fieldColors.selectionRing` = `primary`, same width |
| Hover ring | `onSurfaceVariant` | unchanged (`textMuted`) |
| Trust rims (mutual / you trust / they trust) | primary / primary / **tertiary** | all `fieldColors.trust` = `primary`; widths unchanged; final shape owned by 1brc |
| Presence halo | `tt.good` | unchanged (`good`, re-valued) |
| Unread glow | `attentionHighlight` (brand) or tag accent | unchanged roles; dark additive blend re-checked |
| Request status marker | warn / good / info | re-valued `warn` / `good`; info → `primary`; never coral |
| Edge: path, ring stub | `graphEdgePath` (= textMuted) 1.5 | unchanged |
| Edge: webForwarded, webInside | tertiary (green) dotted / solid 1.5 | `fieldColors.edgeForward` = `primary`; patterns unchanged |
| Edge: draftRecipient | tertiary dashed 6/4 | `fieldColors.edgeDraft` = `textFaint`; pattern unchanged (no longer collides with grewFrom by colour) |
| Edge: helpBranch | tertiary 3 px | `fieldColors.edgeHelp` = `good`, 3 px kept |
| Edge: attachment | secondary, end dots | `fieldColors.edgeAttachment` = `textMuted`, end dots kept |
| Edge: grewFrom | secondary dashed 6/4 | `fieldColors.edgeGrewFrom` = `primary`, pattern kept |
| Edge: mutualTrust | primary twin 1.25 | unchanged (`fieldColors.trust`) |
| Edge: forwardBranch | onSurfaceVariant dashed | unchanged (`textMuted`) |
| Edge: suggestedTie, temporaryPresence, phantom accent | `graphPhantomAccent` / `graphEdgePath` | unchanged roles |
| Tag hulls | tag swatch, low alpha | same, from the re-toned tag palette (bead F6, owner Q1) |
| Top bar | `titleLarge` title, icons in `onSurfaceVariant`/`primary` mix | compact bar (Field is a map, not a `TenturaPageTitle`), title `titleLarge` in Roboto Flex; tool icons `icon` colour; only Create (+) in `primary`. Positions and order unchanged |
| Map / List toggle | `SegmentedButton`, tonal selected | theme U4: 40 px full radius, selected `selection` / `onSelection`, unselected 1 px `outline`, icons 20 |
| Layer chips (visibility bar) | all tonal-selected, inline counts | `FilterChip` theme (U4): 32 px, 8 r, selected `selection` + check 18, unselected transparent + 1 px `outline`; label 14/20 600; count as a separate span, 12/16 600 tabular `textMuted`. Horizontal scroll unchanged; optional 16 px end fade |
| Own tag chips (tag row) | pink/red pill + red initial disc + detached ⋮ | `PersonTagChip` Field appearance: 24 px visual (≥ 48 px target kept), 8 r, re-toned tag container + 10 px accent dot in place of the initial disc, label 12/16 600 `onContainer`; ⋮ unchanged in position, 18 px `icon` colour |
| Auto-tag chips («✦ Mutual contact») | dashed outline pill | same 24 px / 8 r geometry, `inset` fill, `textMuted` label, solid, no border; ✦ glyph kept (it marks «automatic») |
| Leading tag-row icon | label outline, unexplained | `icon` colour, 20 px; tooltip unchanged |
| Camera controls (fit, locate, arrange, minimap toggle) | `IconButton.filledTonal` light blue, 48 px | same 48 px circles, `card` fill, `icon` glyph 20 px, `TenturaShadows.floating`; `selection` fill only for an active toggle state (e.g. minimap open, Arranging) |
| Floating elevation | none / tonal | one token `TenturaShadows.floating`: light 0 2 8 black 12 %; dark 0 2 8 black 32 % + 1 px white 8 % hairline. No hover elevation change |
| Minimap | square, `surfaceContainerHigh`, 1 px `outlineVariant` | same size and position; `card` fill, `TenturaRadii.inset` 16, hairline, `TenturaShadows.floating`; dots `textMuted`; viewport 1.5 px `primary` + 8 % `primary` fill; viewer dot `primary` (was tertiary) |
| Hold hint | full-width grey strip, `bodySmall` | same bounds; `inset` fill, `bodyMedium` 14/20 `textMuted`, dismiss = text button `primary`; 16 r where the bounds allow |
| «Show fewer» / «Show fewer posts» / overflow chips | `surfaceContainerHighest`, 10 r, primary text | same anchor and hit target; `card` fill, full radius, hairline, `TenturaShadows.floating`; label 14/20 600 `primary`, chevron 18 |
| Field notices / empty-filter banner | `surfaceContainerHighest` card | `TenturaInsetBox` (inset, 16 r), body 14/20 |
| Arranging toolbar, forward-tree overlay bar, rearrange preview bar | `surfaceContainerHigh*` / `secondaryContainer` | `card` + `TenturaShadows.floating`, full-radius bar; actions per U4 buttons; Arranging state chip `selection` |
| List view: person section header | bare 14 px label + avatar | `TenturaSectionHeader` (`sectionTitle` 20/26) + 24 px avatar |
| List view: rows | grey slab per row, 8 px gap | rows inside one `TenturaTechCard` per section (24 r) with in-card `divider`s; title `titleSmall` 16/22, meta 14/20 `textMuted`; Pin/Unpin keeps its current button and position, restyled by the U4 theme (tonal, 40 px full radius) |
| List view: «+27 more» | tonal rectangle | text button `primary` with chevron (same position) |
| Link proposals («Is X the same person as Y?») | full-bleed white slabs | `TenturaTechCard`, 24 r, gutters 16; «Link them» filled tonal, «Not her» text button. Not coral (these proposals are optional, not a pending decision) |
| Sheets (filters, hidden, layout history, previews, composer, pin placeholder, import) | mixed | theme U7: `card`, 28 r, U4 buttons, inset sections 16 r; no new drag handles where there is no drag today |
| Legend panel, person context panel | `surfaceContainerHigh*` | `card` panel, 24 r (28 r for sheet form); legend swatches read **the same** `fieldColors` roles and stroke patterns as the canvas |

Light and dark use the same roles. In dark, plates (#1F262D) on `bg` (#0E1216) give the tonal step, and the floating controls get the dark hairline.

### Change list

1. **F-colours: add Field semantic colour roles.** Behaviour-neutral.
   - Extend `TenturaFieldBackdropColors` (`design_system/tentura_field_backdrop_colors.dart`) in place and rename it `TenturaFieldColors` (keep the `context.fieldBackdropColors` getter as a deprecated forwarder only inside the same commit, or update all callers).
   - Roles: `line`, `selectionRing`, `trust`, `viewer`, `edgeForward`, `edgeHelp`, `edgeDraft`, `edgeAttachment`, `edgeGrewFrom`, `labelPlate`, `labelPlateHairline`, `minimapViewport`, `minimapDot`. Each role is derived from palette roles in `fromScheme`/`fromPalette`, never from `tertiary` or `secondary`.
   - Migrate every `scheme.tertiary` / `scheme.secondary` use in `features/constellation/ui/util/constellation_edge_style.dart`, `widget/constellation_node_ring_layer.dart`, `widget/constellation_minimap.dart`, `widget/constellation_body.dart` (paint cache key 4270–4286), `widget/constellation_viewport_overlay.dart:1048`, `widget/constellation_field_new_ring_layer.dart:225`, `features/graph/ui/widget/graph_legend_content.dart`, `graph_node_widget.dart:376`.
   - Values are chosen to look like today where the meaning is right: help stays green; forward moves from green to primary; draft goes neutral; trust and viewer go primary.
2. **F-labels: canvas plates and rings.** Behaviour-neutral, but label height changes.
   - `_LabelPlate` takes `labelPlate` + `labelPlateHairline`, radius `TenturaRadii.tag`. Its text styles come from the `TenturaText` label roles (U2).
   - `ConstellationRequestLabel` uses `TenturaText.labelMedium` + meta; lifetime meta is muted, `warn` only < 24 h.
   - Selection ring uses `selectionRing`. `ConstellationRequestStatusMarker` uses re-valued `warn`/`good`, with `primary` replacing info.
   - Presence halo and unread glow keep their roles; add an assert/test that the glow colour ≠ `ColorScheme.tertiary`.
   - Re-check magnet label clearance (`constellation_magnet_label_clearance.dart`) with the 1 px taller plates.
3. **F-chrome-top: top bar, toggle, chips, tag row.** Behaviour-neutral.
   - `ConstellationAppBarRow` / `_defaultAppBarRow` (`constellation_app_bar.dart`): tool icons use `icon` colour; Create uses `primary`.
   - `_ConstellationViewModeToggle` relies on the U4 segmented theme, with no local overrides.
   - `ConstellationVisibilityBar` (`constellation_visibility_bar.dart`): its `FilterChip`s use the U4 chip theme; counts become a separate muted tabular span; remove the local `labelLarge` override.
   - `ConstellationTagRow` (`constellation_tag_row.dart`): own tags render through an `appearance: PersonTagChipAppearance.field` parameter on `PersonTagChip` (`design_system/components/person_tag_chip.dart`), i.e. accent dot + container. `AutoTagChip` gets the solid inset style. ⋮ buttons change colour only.
4. **F-chrome-float: floating controls and canvas overlays.** Behaviour-neutral, same bounds.
   - `ConstellationCameraControls` (`constellation_camera_controls.dart`): `IconButton.filledTonal` → `IconButton` with a `card` background style + `TenturaShadows.floating`; active toggle uses `selection`.
   - `ConstellationMinimap` (`constellation_minimap.dart`): container restyle; viewport and dot colours from `fieldColors`.
   - Hold hint in `constellation_body.dart` (~4590–4622): inset style.
   - `ConstellationOverflowGroup` / `ConstellationPostOverflowChip` (`constellation_overflow_group.dart`): floating pill style. `_measureChip` must keep returning the same size for the same label: assert in a test.
   - `ConstellationArrangingToolbar`, `ConstellationForwardTreeOverlayBar`, `ConstellationRearrangePreviewBar`: card bar + floating shadow.
   - Add `TenturaShadows.floating` in `design_system/`, unless theme U7 already provides it (then reuse).
5. **F-list-sheets: List view, notices, sheets, panels.** Behaviour-neutral.
   - `ConstellationTextView` (`constellation_text_view.dart`): section header `TenturaSectionHeader`, rows grouped in `TenturaTechCard` with dividers, «+N more» as text button; Pin keeps its current widget and position.
   - Link proposals in `constellation_link_notices.dart` use `TenturaTechCard`.
   - `_NoticeCard` / `ConstellationEmptyFilterBanner` (`constellation_filter_bar.dart`) use `TenturaInsetBox`.
   - Replace `surfaceContainerHigh/Highest` in `constellation_pin_placeholder_sheet.dart`, `constellation_post_preview_sheet.dart`, `constellation_request_preview_sheet.dart`, `constellation_tag_lens_panel.dart`, `constellation_no_contacts.dart`, `constellation_selection_layers.dart` and `features/graph/ui/widget/graph_legend_panel.dart`, `graph_legend_content.dart`, `graph_person_context_panel.dart` with the B2 surface roles (`card` / `inset`).
6. **F-tags: re-tone the person-tag palette (DS-level; owner Q1).**
   - `TenturaTagColors` (`design_system/tentura_tag_colors.dart`) moves from Tailwind-600 to M3 tonal swatches with the same 8 hue slots and stored ids. Containers ≈ tone 90 / dark tone 30; accents ≈ tone 40 / dark tone 80, at lower chroma.
   - The «red» slot moves to rose/crimson (≈ hue 350) and «orange» to amber-brown, so neither reads as coral attention.
   - It affects People tags, Field hulls, glow and chips at once. No data migration: stored colour ids stay.
   - Behaviour-neutral, visible change.

No copy changes, so no new ARB keys. The l10n strings stay as they are.

### REUSE CONTRACT

Blocking for every Field bead:
- **Evolve in place:**
  - `TenturaFieldBackdropColors` → `TenturaFieldColors`: rename and extend; no second Field colour extension.
  - `constellationEdgeStyle` (`constellation_edge_style.dart`)
  - `_LabelPlate`
  - `ConstellationRequestLabel`
  - `ConstellationCameraControls`
  - `ConstellationMinimap`
  - `ConstellationOverflowGroup` / `ConstellationPostOverflowChip`
  - `ConstellationVisibilityBar`
  - `ConstellationTagRow`
  - `PersonTagChip` / `AutoTagChip`: an appearance parameter, not a new chip.
  - `ConstellationArrangingToolbar`
  - `ConstellationTextView`
  - `_NoticeCard`
  - `graph_legend_*`
  - `GraphPersonContextPanel`
  - `TenturaTagColors`
- **Use the design system:** `TenturaTechCard`, `TenturaInsetBox`, `TenturaSectionHeader`, `TenturaShadows.floating`, `TenturaRadii.*`, `TenturaText.*`, `context.tt`.
- **Forbidden:**
  - a new Field-only chip, plate, button or toolbar widget beside the existing ones;
  - raw hex or alpha in feature code;
  - `ColorScheme.tertiary` / `secondary` anywhere under `features/constellation` or `features/graph` after F-colours;
  - changes to layout positions, sizes of hit targets, gesture handlers, cubit state or camera logic.

  The verifier rejects a diff that adds any of these.

### Beads

| # | Bead | Size | Depends on | Acceptance (verifiable) |
|---|---|---|---|---|
| F1 | Field semantic colour roles; migrate tertiary/secondary out of Field and graph | medium | — (**must land before theme U1**; also see cross-feature note) | (1) `TenturaFieldColors` has the roles above in light and dark; a unit test asserts no role equals `ColorScheme.tertiary`, `tertiaryContainer` or `secondary` for both palettes. (2) Edge-style test: each `ConstellationEdgeKind` returns the role colour from the table and the unchanged width/dash/gap. (3) Legend test: each legend swatch colour equals the canvas role for the same kind. (4) Backdrop contrast band test (1.05–1.25:1) passes. (5) `grep` gate in the verifier (not a permanent test): no `scheme.tertiary` / `scheme.secondary` / `colorScheme.secondary` under `features/constellation` and `features/graph` |
| F2 | Canvas label plates, rings, status markers | medium | F1, U1, U2, U3, **1brc ship bead** (trust rims and badges) | (1) Widget test: `_LabelPlate` decoration colour = `labelPlate`, border = `labelPlateHairline`, radius = `TenturaRadii.tag`; text style font size 12, weight 600. (2) Plate widths stay 120 / 144. (3) Selection-ring colour = `selectionRing`. (4) Status marker never uses `attention` for any status. (5) Glow colour ≠ `tertiary` in both themes. (6) Existing magnet label-clearance and semantic-zoom tests pass unchanged |
| F3 | Top chrome: app bar icons, Map/List, layer chips, tag row, auto-tags | medium | U2, U4, F6 optional (works with the old palette) | (1) App bar tool icons use the `icon` colour; Create uses `primary`. (2) Visibility chips: height 32, radius 8, selected fill `selection`, count span style 12 / tabular figures / `textMuted`. (3) `PersonTagChip(appearance: field)` renders an accent dot and no initial disc; tap/drag/menu callbacks are unchanged (existing tag-row tests pass). (4) RU 375 widget test: no overflow exceptions in the tag row and chip row |
| F4 | Floating controls: camera tools, minimap, hold hint, Show fewer, arranging/forward-tree/preview bars | medium | U7 (or adds `TenturaShadows.floating`), F1 | (1) Camera buttons keep a 48 × 48 hit size (test) with `card` background and `icon` glyph colour; active toggle uses `selection`. (2) Minimap keeps the same size; radius 16; viewer dot colour = `primary`. (3) `_measureChip` returns identical sizes before and after for 3 sample labels (test). (4) Hold-hint text uses `bodyMedium`; its dismiss button still dismisses (existing test). (5) Arranging-mode tests pass unchanged |
| F5 | List view, notices, link proposals, sheets, legend/person panels on B2 surfaces | medium | U4, U7, F1 | (1) `ConstellationTextView` section uses `TenturaSectionHeader` and its rows sit inside one `TenturaTechCard` per person (structural finder test). (2) Pin/Unpin widgets keep their keys and positions (existing tests pass). (3) No `surfaceContainerHigh`/`Highest` left in the files listed in change 5 (verifier grep). (4) Link-proposal actions keep their keys and callbacks |
| F6 | Re-toned person-tag palette (DS) | simple | owner Q1, U1 | (1) `TenturaTagColors` has 8 slots with the same ids; contrast test: `onContainer`/`container` ≥ 4.5:1 and `accent`/`container` ≥ 3:1 in both themes. (2) Hue-distance test: no slot accent within ΔE2000 < 20 of `attention` in either theme. (3) People tag and Field hull tests pass |

The [Field style close audit](redesign-b2-field-close.md) records widget reuse,
localization cleanup and structural test coverage.

Field visual QA is folded into theme U12: a light/dark × 390/1440 screenshot sweep of the Map at default zoom, the zoomed-in labels zoom, Arranging mode, minimap open, List view and RU 375. Defects go back to the matching F bead.

### Cross-cutting note for the theme plan (important)

The theme plan U1 counts «2 `colorScheme.tertiary` + 1 `tertiaryContainer`» call sites, but there are many more:
- 11 non-DS files use `.tertiary`/`tertiaryContainer` (local variables named `scheme`/`theme`): `features/beacon/ui/widget/coordination_ui.dart` (enoughHelp, useful, container), `features/beacon_view/ui/widget/activity_list.dart:288`, `features/beacon_view/ui/widget/unified_forward_row.dart:351`, `ui/widget/basic_chat_body.dart:2103,2117`, `features/profile_view/ui/widget/profile_shared_beacons_sliver.dart:231`, plus the Field and graph sites above.
- `ColorScheme.secondary` is used across the Field.

U1 needs a full audit bead **before** the remap, with F1 as its Field part. Otherwise everything «good-green» turns coral the moment U1 lands.

### Risks / open owner questions

- **Q1. Re-tone the tag palette** (F6), with red → rose and orange → amber-brown? **Recommend yes.** Today's red and orange tags read as alarms next to coral attention, and they make the Field look noisy. Stored ids are unchanged; only the shades move.
- **Q2. Regroup the Field tools into one vertical floating toolbar** and fold the minimap toggle into it (layout change, outside style-only)? **Recommend later**, as a small layout follow-up after F4. It would fix the FAB/hint/label collisions (#1034 class).
- **Q3 (resolved).** Theme plan rev 2 switched lifetime < 24 h to `warn` everywhere (Astra's objection accepted at theme level), so Field plates use `warn` too.
- **Risk: 12 px labels add about 2 px of height per line.** This can shift magnet label clearance and the hit-test bounds of plates. F2 runs the existing clearance and zoom tests; any regressions are fixed in F2, not by shrinking type.
- **Risk: additive glow in dark.** The source colour is unchanged, but the background is darker (#0E1216). Check the U12 shots for glare and tune `fieldUnreadGlowAlphaDark` only if needed.
- **Risk: 1brc (badge consistency) edits node rings and markers.** F2 is gated on its ship bead to avoid interleaving.


## Open owner questions (beads follow the recommendation unless overridden)

**Requests list (#1380)**

- Q1. **Notification banner removal is global**: the banner frame wraps every home tab, so after RQ2 the prompt lives only in the Requests setup chip. Recommendation: accept, since Requests is the default tab; the Activity/Posts screens get no chip. Alternative: show the chip on every home root (more noise).
- Q2. **Authored and All leave the visible chips** for the Filter-and-sort sheet as "Created by me" / "All requests". Recommendation: accept (Astra agrees; no capability lost).
- Q3. **Needs-you count semantics change** from obligation receipts to Requests (1 Request with 3 offers gives "1"). The nav badge source (`HomeAttentionState`) may still count receipts. Recommendation: the section counts Requests; open a follow-up to align the nav badge after checking `home_attention_state.dart`.
- Q4. **Place on list cards** shows what the author entered (could be a street address) to everyone who can see the Request. This is already visible on the Request screen, so there is no new exposure. Recommendation: show it; coarsening the place is a separate privacy item (out of scope, see [[defer-data-leak-hardening]]).
- Q5. **Caught-up line always vs only after clearing**. Recommendation: keep always (behaviour-neutral) but neutral-styled; Astra's "only after an action" is a later polish.
- Q6. **Hover-layer fix touches 5 screens** via `BeaconCardShell` (Activity watchlist, Profile, child cards, beacon tile). Coordinate with the Activity screen plan; RQ3 must land before any other screen's card bead.

**Request (#1384)**

- Q1. **Inline Accept on Overview** (C5) is a behaviour change: today Accept lives only on People. Recommendation: **yes**, it is the screen's main decision and the B2 mockup the owner approved shows it. People keeps the full list.
- Q2. **Details sheet removal** (C8). Recommendation: remove it on the Request page only after R1/R6 land (dependency enforced); keep it for the inbox watchlist.
- Q3. **Latest question preview** in the Questions card (B2 mockup shows "Tom: Is there a lift?") needs a query for the latest lobby message. Recommendation: defer; ship count + unread first, and file a follow-up if the owner wants the preview.
- Q4. **Status pill** depends on theme decision D1 (pill allowed in detail headers). Recommendation: D1 = yes; if no, R1 falls back to status text + attention text.
- Q5. **Oldest-first offer order** (Astra). Recommendation: oldest first, with People listing all of them in the same order.

**Activity (#1382)**

- **Q1: Dismiss all only in the overflow?** Recommendation: **yes**. It's a bulk clear, rarely used, already has undo. The B2 mockup and Astra agree.
- **Q2: Counts on day headers** (the B2 mockup shows "Today 2")? Recommendation: **no counts on day headers**, only on For you. History counts read as unread and break request-attention §6's "count obligations, not rows".
- **Q3: For you count includes the collapsed setup row?** Recommendation: **yes, once**. Counters must match visible entries ([A] agrees). Needs the §6 note.
- **Q4: Offer help on its own row on mobile always**, instead of only on overflow? Recommendation: **only when it doesn't fit**. EN fits on one row at 390; RU and large text reflow.

**Posts list (#1381)**

- **Q1. Desktop: feed vs list | detail.** Today desktop shows the list in a 440 px pane with the open Post beside it. The approved B2x mockup and Astra both choose a centred feed with Open pushing the Post: Posts need reading width for text and media, and the split reserves 60 % of the screen for a placeholder. **Recommendation: feed (PST-4).** Alternative: keep the split, restyle only (drop PST-4; cards in a 440 pane get a single 4:3 photo). PST-4 is the only bead that depends on this.
- **Q2. Side column on desktop** (mockup: "Your active post" + Drafts + lifetime explainer). **Recommendation: not in this epic** [A]. It duplicates the feed and the Drafts chip and assumes one active post. Revisit if posts gain management features (shorten lifetime, insights).
- **Q3. Mine scope.** Today Mine = all your posts, including archived. Astra suggests active only. **Recommendation: keep current behaviour** (archived ones show the Archived tag); change only if the owner wants Mine ≡ live.

**Post (#1385)**

- **Q1 — root unframed vs card.** Recommend **unframed** (B2 mockup + [A]). The framed card stays for the composer preview and picker header. Risk: in dark, the root and bubbles must stay distinguishable. The divider + Replies header carry the separation, checked in U12 shots.
- **Q2 — photo shortcut in the composer.** Recommend **no** in this epic (behaviour change). Revisit once posts carry photos often.
- **Q3 — persistent details pane on desktop.** Recommend **yes** (Request two-pane parity). Risk: two columns could crowd a short post. The pane is collapsible.
- **Q4 — can an archived post still be forwarded?** [A] asks for an explicit rule. Today `viewerCanForwardAt` decides, and this plan keeps it. Flag to the owner only if QA finds it confusing.

**People (#1383)**

- **Q1 Desktop root becomes list-detail with a hint pane.** Recommend **yes**, no auto-select (Astra agrees). The alternative (keep a 720 px single column) wastes width and makes the layout jump on selection.
- **Q2 Where QR scan lives.** Recommend **⋮ menu** (x7mr keeps QR out of the add-person sheet). Revisit once x7mr has shipped.
- **Q3 "Mutual contacts" line from the mockup.** It needs a new query per person. Recommend **defer**: not in this epic; the priority chain falls back to the existing counts.
- **Q4 Placeholders included in search.** Recommend **yes**: users don't know which list a name sits in.
- **Q5 Duplicate placeholder listing** (Trusted › Not on Tentura yet + Invitations › Pending). Recommend keeping both for now with one row anatomy. Later, the Pending chip could show only unnamed legacy codes and Request invites once x7mr has removed new unnamed codes.

**Profile (#1386)**

- **Q1. Drop the Forward button** (B2 mockup shows Send a request + Forward). Today both open the same person-forward picker, which already offers «Create a new request for …». *Recommendation:* one button. If the owner wants two genuinely different actions, the alternative is Send a request → `showBeaconCreateFor(id)` (new Request addressed to them) and Forward → the picker. That is a product change to the forward flow, filed separately.
- **Q2. Mutual trust loads eagerly** (one extra query per profile open) instead of on tap. *Recommendation:* eager. It is the most useful trust signal on the page, and the card handles loading/error. Keep on-demand only if dev perf shows cost.
- **Q3. "<Name>'s recent" posts** (mockup) need a new "posts by person visible to me" query; there's no data source. *Recommendation:* defer to a follow-up issue; this redesign shows only the shared Requests.
- **Q4. Capability labels on the profile** ("Can help with", viewer-assigned) vs private people tags: both are kept, in separate cards. *Recommendation:* keep both for now; whether capability labels survive next to people tags is a product question for the people-tags roadmap.
- **Q5. Own profile "Requests" row** duplicates the Requests tab's "Created by me" filter. *Recommendation:* keep it (an account shortcut, not an adjacent duplicate) and revisit after Requests RQ1 lands the filter sheet.

**Field**

- **Q1. Re-tone the tag palette** (F6), with red → rose and orange → amber-brown? **Recommend yes.** Today's red and orange tags read as alarms next to coral attention, and they make the Field look noisy. Stored ids are unchanged; only the shades move.
- **Q2. Regroup the Field tools into one vertical floating toolbar** and fold the minimap toggle into it (layout change, outside style-only)? **Recommend later**, as a small layout follow-up after F4. It would fix the FAB/hint/label collisions (#1034 class).
- **Q3 (resolved).** Theme plan rev 2 switched lifetime < 24 h to `warn` everywhere (Astra's objection accepted at theme level), so Field plates use `warn` too.

**Theme plan:** D1–D6 (theme plan §12) — beads assume the recommendations (D1 status pill in detail headers: yes; D2 body 16; D3 keep Material Icons; D4 keep warn; D5 straight to main; D6 frame + rail in U5).
