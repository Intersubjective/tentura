# Redesign B2 — design-system consolidation (duplicate widgets) and reuse checks

Status: **draft rev 2** (2026-12-06; Astra review applied, §8) · Epic issue: #1387 (sub-issue to be filed) · Runs **after** the theme epic ([`redesign-b2-theme-tokens-plan.md`](redesign-b2-theme-tokens-plan.md), U1–U12) and **before** the screen epics ([`redesign-b2-screens-plan.md`](redesign-b2-screens-plan.md), Requests first).

## 0. Summary

Large parts of the Flutter client were written by AI agents. The same UI role is often built several times as separate widgets. The redesign restyles design-system (DS) components once; every private copy of a component stays on the old look and drifts. This plan does three things:

1. **Removes today's duplicates.** An audit of all 904 Widget subclasses in `packages/client/lib` found 64 clusters of widgets that do the same job across three auditors (about 50 after merging what two auditors both found). 13 are already handled by screen beads; the rest become **52 beads** in one epic. The epic adds about 12 DS components and 10 shared feature widgets (most evolved from an existing private widget) and removes about 70 classes and about 100 inline copies.
2. **Stops new duplicates.** Three new custom lints (a rule against a second copy of a DS component, one against hand-built overlays, one against raw network images and avatars). A per-rule lint ratchet. A report-only new-widget listing for the Alloy verifier and judge.
3. **Points executors at reuse.** A new AGENTS.md invariant "Reuse before you create" and a "Components by role" table in `docs/tentura-design-system.md`. These were tested on our two executors before adoption (Appendix A).

Item 3 is a docs-only change that lands together with this plan. Items 1–2 are the epic.

## 1. Audit

**Method:**
- An inventory script listed every Widget subclass with its file, size and role (the last CamelCase word of its name).
- Three read-only auditors worked from the inventory:
  - **lists:** rows, cards, headers, badges, notices, empty states, dismiss controls;
  - **overlays:** sheets, dialogs, menus, snackbars, images, avatars, search fields, buttons;
  - **clones:** a normalised clone scan, duplicate helpers, giant files, same-named private widgets, dead widgets.
- They grouped widgets into clusters only after reading each member's code, not by name. They counted call sites and checked each cluster against the screen plans so screen beads keep what they already own.

**What the slop looks like:**
- Literal copy-paste is small. The strict clone scan finds 47 cross-file groups and about 1,050 redundant lines out of 256k.
- The real duplication is the **same anatomy rebuilt 3–17 times** with small differences.

**Main findings:**

| Role | What exists today | Target |
|---|---|---|
| Person row (avatar · name · secondary · trailing) | 17 widgets in 11 features. 5 name styles, 4 avatar sizes, 3 insets. ListTile in some places, hand-built `Row`s in others. `_PersonRow` is defined in 4 files. | `TenturaListRow` (DS, slots) |
| Inline notice / banner | 19 widgets on 6 different surfaces, 4 icon gaps, retry as a `TextButton` or a `TenturaTextAction` | `TenturaNotice` (DS) |
| Confirm dialog | 7 classes plus 12 inline `AlertDialog`s next to `TenturaConfirmDialog` (21 uses). Button order differs, and destructive buttons keep the default text colour. `ContextRemoveDialog` hard-codes `'Yes'`/`'Cancel'`. | `TenturaConfirmDialog` (+`destructive`, optional title/content, keys) |
| Single-field text prompt | 5 dialogs; `RenameContactDialog` and `InvitationAddresseeDialog` are near-identical | `TenturaTextPromptDialog` |
| Sheet header / body / footer | About 20 hand-built "title + ×" rows (4 title styles, 3 close icons, 4 ways to close). Keyboard padding hand-written in 17 sheets. 10 hand-built Cancel/primary footers in 3 layouts. `TenturaSheetActions` has 5 uses. | `TenturaSheetHeader`, `TenturaSheetBody`, `TenturaSheetActions` |
| Face pile | `TenturaAvatarStack`, `OverlappingPeopleAvatars`, `CompactForwarderAvatars`, `_ReactorAvatarStrip`, `_PreviewFacePile`, plus 12 hand-built `'+$n'` labels | `TenturaAvatarStack` (+`overflowCount`, semantics, face slot) |
| Search field | 10 implementations on two bases (TextField + decoration, Material `SearchBar`), 3 clear icons | `TenturaSearchField` |
| Row "×" and unread dot | `_DismissControl` ×2 and `_ActivityDismissControl` are identical. There is 1 inline copy, and 1 variant whose label is read twice by screen readers. The unread dot is hand-built 5 times. | `TenturaDismissButton`, `TenturaUnreadDot` |
| Section / day header | 6 hand-built headers; the Activity and Updates day header is copied verbatim | `TenturaSectionHeader` (+`trailing`, `inset`) |
| Empty state | 2 copy-paste twins of `TenturaEmptyState` and 4 ad-hoc bodies | `TenturaEmptyState` (+icon action, secondary action, icon tone) |
| Avatar rings | `_SelfHalo` plus 3 graph rings, 4 near-identical painters | `TenturaAvatarRing` |
| Chat system line | A centered icon + text row hand-built 9 times in `room_message_tile.dart` / `beacon_hierarchy_notice.dart`, beside 4 private notice widgets | `RoomSystemLine` |
| Participant → Profile | About 10 copies. The inline ones drop the avatar image, so the baton card, People tab and HUD show initials instead of photos (**a bug**). | one mapper |
| Dead widgets | `ThreadDetailColumnChrome`, `BeaconCardPillReadOnly`, `RemovableCapabilityChips`, `ConstellationRequestLabel` (class only), `ActivityWatchingDigestRow`, `BeaconCardCategoryMeta`. The unused relation chip becomes `TenturaToneChip`. | delete |

Already consistent (no work): snackbars (0 raw `SnackBar(` outside the two helpers), progress indicators (0 raw spinners), top bars (`use_tentura_top_bar` at 0).

**Covered by screen beads (no consolidation bead; the screen bead's REUSE CONTRACT gains the note in §5):**
- **Requests:** Request meta rows (RQ4).
- **Request:** composer reply/quoted banners (SC2); room message-actions sheet (SC1); HUD command buttons (R5/R8, which also delete `_HudActionButton`).
- **Activity and Post:** screen thumbnails (ACT-6, PST-2, RQ4, SC2); inline image albums (POST-2, which also replaces `_FactCardImageZone`).
- **People:** friends empty states and invites (PEO-6/PEO-9); friends search (PEO-7, on `TenturaSearchField`); popup-menu items with icons (PEO-1, PF6).
- **Field:** Field floating bars (F4).
- **Badges:** Material `Badge(` (theme U4/U5, F2).

## 2. Decisions

- **D1 Compose, don't flag.** A merge that would need more than 4 new boolean flags becomes "share the primitive" instead: each member keeps its class but is built from the DS primitive (slots for leading/title/subtitle/supporting/trailing, data parameters over flags). This applies to person rows, notices and sheet bodies. A feature widget that composes the primitive and adds behaviour (not a second anatomy) is a legitimate adapter, not a duplicate.
- **D2 Evolve the closest existing widget.**
  - New DS components are promoted from the best existing member wherever possible:
    - `_CenteredSystemNotice` → `RoomSystemLine`
    - `_SelfHalo` → `TenturaAvatarRing`
    - Relation chip → `TenturaToneChip`
    - `_DismissControl` → `TenturaDismissButton`
  - Only `TenturaListRow`, `TenturaNotice`, `TenturaSheetHeader`, `TenturaSheetBody`, `TenturaSearchField`, `TenturaTextPromptDialog`, `TenturaUnreadDot` and `TenturaMenuItemLabel` are new files.
- **D3 Behaviour-neutral by default.** Snapping to the nearest token is allowed. The intended visible or behavioural changes are:
  - avatar photos where initials showed (DSC-6);
  - the confirm button becomes the last, emphasised action in every confirm dialog (DSC-25/27);
  - every undo gets the tap-once guard and the 10 s default (DSC-36);
  - the closure helper bookmark gains toggle semantics (DSC-12, an a11y fix);
  - the destructive button text uses `onError` (DSC-37).
- **D4 Field rule respected.** Field beads may not change positions, hit targets or gestures, so Field members keep their geometry: the text-view `_PersonRow`, the person search, the canvas `CircleAvatar` node art and `SearchAnchor`. Only the two Field sheet frames are consolidated (DSC-35).
- **D5 Deferred (not duplicates of UI roles).** These go to their natural owners, not this epic:
  - **`room_message_tile.dart` splits:**
    - static parsers → `room_message_kinds.dart`;
    - `RoomSystemMessageRow` extraction from the 1,626-line `build()`;
    - `_MessageLifecycleFooter` to its own file.

    Offered to SC1 as optional prep.
  - **`constellation_body.dart` split:** edge painter and map markers (about 1,250 lines), plus `ConstellationFieldTopChrome`. Offered to F3.
  - **Non-UI duplicates:** help-offer record mapping ×3, constellation rearrange layout ×2, two cubits, the create-flow draft sync.
  - **Hand-rolled debounce timers.**
  - **Excerpt truncation on code units** (`substring` can split emoji: file a bug).

## 3. Checks that keep duplicates from coming back

All checks run in `client-gates` (custom lints through `scripts/check-custom-lints.sh`), so every Alloy landing gate and CI run them.

- **G0 Per-rule ratchet (DSC-1).**
  - Today `scripts/custom-lint-baseline.txt` holds one total per package (`packages/client 21`), so fixing one rule's debt makes room for another rule's new violations. The baseline becomes `packages/client <rule> <count>` lines; a rule with no line has baseline 0.
  - A rule over its baseline fails and prints all current locations of that rule (file:line); a count baseline cannot tell which ones are new.
  - A rule below its baseline also fails, with "lower the baseline for `<rule>` to N", so every landing locks the improvement in.
- **G1 `no_parallel_design_system_widget` (DSC-2).**
  - Flags a class declared in `features/**` or `ui/**` that extends a Widget type and whose name ends with a role suffix the DS owns. The suffix → canonical table lives in the rule, for example:
    - `SectionHeader` → `TenturaSectionHeader`
    - `CountBadge` / `Badge` → `TenturaCountBadge`
    - `EmptyState` → `TenturaEmptyState`
    - `ConfirmDialog` → `TenturaConfirmDialog`
    - `AvatarStack` / `FacePile` → `TenturaAvatarStack`
    - `TopBar` / `AppBar` → `TenturaTopBar`
    - `SheetActions`, `MenuGroup` / `MenuTile`, `MetaText`, `StatusText`, `HairlineDivider` → their DS components
    - the theme-epic components: `PageTitle`, `InsetBox`, `StatusPill`, `LifetimePill`, `PhotoCollage`, `SetupChip`, `FilterChipRow`
  - Every consolidation bead that promotes a component adds its suffixes (`ListRow`, `DismissButton` / `DismissControl`, `UnreadDot`, `SheetHeader`, `SheetBody`, `SearchField`, `TextPromptDialog`, `AvatarRing`, `ToneChip`, `SystemLine`). The broad `Banner` / `Notice` suffixes are not in the rule (too many legitimate feature notices); G4 reports them instead.
  - Exempt: canonical declarations that live outside `design_system/` (listed by class name, e.g. `RoomSystemLine`, `BeaconInvolvedPeopleFacePile`, `OverlappingPeopleAvatars`), and named feature adapters that compose the canonical widget and add behaviour (allow-listed by class name with a reason, e.g. `ClosedRequestBanner`). No file-wide exemptions.
  - Message: "`<Class>` looks like a second `<Canonical>`: extend `<Canonical>` (a parameter, a slot or a named constructor) instead."
  - Plugin diagnostics ignore `// ignore:`, so exceptions go into the rule's allow-list, one line with a reason each.
  - Lands with today's count as baseline (about 38 private role-named widgets); the epic lowers it.
- **Wiring for G1–G3 (each lint bead).** Register the rule in `packages/tentura_lints/lib/main.dart`, enable it in the client analysis options, add it to `CUSTOM_RULES` in `scripts/check-custom-lints.sh`, and prove it end to end with a fixture through `check-custom-lints.sh`. Detection uses resolved elements (Widget subtype through supertypes; the called function's library is Flutter's), with tests for prefixed imports, indirect Widget subclasses, named constructors and unrelated same-named APIs.
- **G2 `no_raw_overlay_in_features` (DSC-3).**
  - Flags in `features/**` and `ui/**` outside `design_system/**` and an allow-list:
    - `showModalBottomSheet`, `showBottomSheet`, `showMenu`;
    - `AlertDialog(` / `SimpleDialog(` instances;
    - `PopupMenuButton(child: …)`.
  - Message names `showTenturaAdaptiveSheet` + `TenturaSheetHeader` / `TenturaSheetActions`, `TenturaConfirmDialog.show`, `TenturaTextPromptDialog`, `showAnchoredPopupMenu` / `showPointerPopupMenu`.
  - Baseline is today's count (about 8 + 7 + 31 + 2); the epic takes it to the allow-list only: the emoji picker and about 8 justified dialogs.
- **G3 `no_raw_image_or_avatar_in_features` (DSC-4).**
  - Flags `Image.network`, `NetworkImage(`, `FadeInImage.*Network` and `CircleAvatar(` in `features/**` / `ui/**`.
  - Exceptions: `ui/widget/beacon_image*.dart`, the full-screen viewer, the avatar components, `design_system/**`, and an allow-list for the Field canvas node art.
  - Message: use `BeaconImage` / `TenturaPhoto` / `TenturaAvatar` / `PrivatePersonAvatar`.
- **G4 New-widget report (DSC-1, report-only).**
  - `scripts/new_widgets_report.py [<base-ref>]` lists every Widget subclass the diff adds or removes (file:line, name, first doc-comment line). For each one it also lists the existing classes with the same role suffix in `design_system/`, `ui/` and the same feature.
  - The default report does not fail on additions. For a bead that forbids new Widget subclasses, run `python3 scripts/new_widgets_report.py --forbid-additions <task-start-sha>`. Capture the checkout's starting commit before editing and use that same SHA through verification; comparing a lane to `main` counts earlier beads, and comparing to a moving `HEAD` can miss the current bead after commit.
  - AGENTS.md's reuse invariant gets one line pointing at it when it lands.
- **G5 Judge reuse review (in force since 2026-12-06, owner).**
  - The Alloy project memory `0-judge-reuse-review` is a ~200-character pointer, scoped to diffs that touch client UI, to the section "Judge: reuse review" in `docs/tentura-design-system.md`. A memory is rendered into every role prompt of every bead, under a 4800-character cap with human entries first, so the 1.1K-character first version pushed four other project memories out of the block on every bead; the pointer fits with nothing displaced. That section tells the judge to check every added Widget class and every hand-built DS-role block against the role table and same-suffix classes, and to answer retry, naming the widget to use or extend, when one fits. The same applies to code duplicated from the repo or repeated inside the diff. Retry needs named existing code; taste is not grounds.
  - Human memories are rendered first in every role prompt, so the judge of every bead sees it. When G4 exists, the memory gains one line: read the report.
  - Trial in Appendix A.2.

Considered and not adopted as lints: hand-made `Row([Icon, SizedBox, Text])` (≥51 sites; info-level noise, and the theme's `TenturaIconText` discussion belongs to U10), `DateFormat` in features (folded into DSC-5 as a verifier gate), raw `surfaceContainer*` fills (U7/U12 own the surface migration).

## 4. Executor guidance (lands with this plan, not a bead)

- **AGENTS.md invariant.** "Reuse before you create: search first, then build", in the variant-D wording from Appendix A:
  1. name the role;
  2. look it up in the role table, then grep `class \w*<Role> extends` in the client, including the current feature;
  3. use or extend what exists.

  A new class is allowed only when nothing fits, built from DS primitives, with a doc comment naming what was checked; a thin feature adapter that composes a DS component and adds behaviour is fine. The why: the redesign restyles DS components once.
- **`docs/tentura-design-system.md`.** The thin "Components (use these)" list becomes **"Components by role"**, a table of 30 roles → component → notes. Its rule: any change that adds, renames or retires a component updates the table in the same change.
- **Pointers.** The Cursor design-system rule (`.cursor/rules/tentura-design-system.mdc`, step 0) and both copies of the `material-3-flutter` skill.

The theme epic (U11) and DSC-47 keep the table current.

## 5. Edits to screen beads (applied to the bead text when this epic is filed)

| Screen bead | Edit |
|---|---|
| All screen beads | REUSE CONTRACT gains: "Components promoted by the consolidation epic (`TenturaListRow`, `TenturaNotice`, `TenturaSheetHeader` / `TenturaSheetBody`, `TenturaSearchField`, `TenturaTextPromptDialog`, `TenturaDismissButton`, `TenturaUnreadDot`, `TenturaToneChip`, `TenturaAvatarRing`, `RoomSystemLine`) are the canonical widgets for their roles; see the role table in `docs/tentura-design-system.md`." |
| PEO-3 | Rows are built on `TenturaListRow` (DSC-11 already moved `NetworkPersonCard` onto it); restyle through the primitive's slots, not a private row. |
| PEO-4 | PEO-4 moves the placeholder rows (`people_without_accounts.dart` `_PersonRow`) onto `TenturaListRow` itself; the consolidation epic does not touch that file. |
| PEO-6, PEO-9 | `_AcceptedEmptyState` / `PendingInvitesEmptyState` were removed by DSC-14; use `TenturaEmptyState`. PEO-6's Delete assertion becomes "Delete opens a `TenturaConfirmDialog` (destructive) and confirming removes the invite", because DSC-27 removes `InvitationRemoveDialog`. |
| PEO-7 | The search field is `TenturaSearchField` (DSC-43). |
| ACT-1, ACT-2, ACT-4, ACT-5 | Dismiss-all undo already goes through `showUndoSnackBar` (DSC-36). The day header is shared (DSC-13). The invite card is one widget (DSC-20). The row × and unread dot are `TenturaDismissButton` / `TenturaUnreadDot` (DSC-9). |
| SC1 | `RoomSystemLine` (DSC-45) and the shared file chips (DSC-46) exist. The reactor strip is `TenturaAvatarStack` (DSC-38). The message-actions sheet uses `TenturaSheetHeader` + `TenturaMenuTile(destructive:)`. The `room_message_tile.dart` splits in D5 are optional prep. |
| SC2 | Attachment thumbnails are one widget (DSC-41). |
| POST-2 | Also replace `_FactCardImageZone` (pinned fact card) with `TenturaPhotoCollage`. |
| R5, R8 | Delete `_HudActionButton` (a forwarder). |
| R9 | Participants map to profiles through the single mapper (DSC-6). |
| PF5 | Also delete `BeaconCardPill` (its last caller is `_LifecyclePill`). The availability line is `OtherProfileAvailabilityLine` (DSC-8). |
| F2 | `ConstellationRequestLabel` was dead and was removed by DSC-8; drop it from F2 and the Field REUSE CONTRACT. |
| F4, F5 | F4/F5 move the Field notices and banners (`ConstellationEmptyFilterBanner`, the hold-hint banner, `_NoticeCard`, `ConstellationNoContactsBanner`) onto `TenturaNotice` themselves; the consolidation epic does not touch them. The preview and hidden-items sheets already use the frames from DSC-35. The `constellation_body.dart` split in D5 is optional prep for F3. |

## 6. Beads

**Common rules for every bead:**
- **Gating:** client-only, after the whole theme epic (gate `U12`).
- **Behaviour:** neutral unless the bead says otherwise (D3).
- **Tests:**
  - structural widget or unit tests only: finders, sizes, semantics, callbacks;
  - no goldens, and no tests that read source files;
  - existing tests stay green, and are updated rather than deleted when a class is renamed.
- **Reuse:** REUSE CONTRACT (blocking):
  - evolve the named classes;
  - add no Widget subclass other than the bead's canonical one;
  - list every new or removed Widget subclass in the final note.
- **Grep gates:** one-off checks the verifier runs, never permanent tests.
- **Check command:** `scripts/run_tests.sh client-gates && scripts/run_tests.sh client-affected`. The lint beads also run `dart test` in `packages/tentura_lints`.
- **Lint baselines:** each bead that removes violations lowers the affected rule's baseline (after DSC-1 the ratchet fails until it does).
- **Browser evidence:** where a bead's acceptance names keyboard, focus, touch, semantics or scroll behaviour, that behaviour is proven by a web integration_test scenario (`scripts/run_client_integration_web_local.sh`), new or existing (AGENTS.md evidence rule); structural widget tests cover layout and wiring.
- **Size budget:** about 400 changed lines including tests; a bead that grows past it splits into a primitive-plus-pilot bead and caller batches.

Order: block G first (it gates every other bead), then H, R, O, M and C in any order inside their dependency edges. Beads that edit the same file are chained explicitly (§7 item 7), so the order is safe even when Alloy runs beads in parallel. DSC-47 closes the epic, and the Requests epic waits on it.

### Block G — gates

| # | Bead | Size | Deps | Acceptance |
|---|---|---|---|---|
| DSC-1 | Per-rule lint ratchet + `new_widgets_report.py` | medium | U12 | (a) The baseline file holds per-rule lines (`packages/client <rule> <count>`); a rule with no line has baseline 0. (b) A rule over its baseline fails and prints **all** current locations of that rule (file:line), because a count baseline cannot tell which ones are new. (c) A rule **below** its baseline also fails, with the lower-the-baseline hint, so every landing locks improvements in. (d) `new_widgets_report.py <base>` lists added **and removed** Widget subclasses; on a fixture diff that adds `_FooSectionHeader` it reports `TenturaSectionHeader` as a same-role match and exits 0. (e) `scripts/test_check_custom_lints_plugin_initialization.sh` (or a sibling self-test) covers (b)–(c) through the real analyzer-output path. (f) AGENTS.md Verify gains one line naming the report. |
| DSC-2 | Lint `no_parallel_design_system_widget` | medium | DSC-1 | Lint package tests: (a) `class _MySectionHeader extends StatelessWidget` in a `features/` path reports a message naming `TenturaSectionHeader`; (b) the same class under `design_system/`, an exempt canonical declaration (`RoomSystemLine`, `BeaconInvolvedPeopleFacePile`, `OverlappingPeopleAvatars`, …) or an allow-listed adapter (e.g. `ClosedRequestBanner`, `RequestAccessReasonBanner`, each with a reason) does not; (c) a non-widget class with the suffix does not; (d) the suffix table covers every DS role in §3 G1 and has no `Banner`/`Notice` entries. Wiring (blocking): the rule is registered in `packages/tentura_lints/lib/main.dart`, enabled in the client analysis options, added to `CUSTOM_RULES` in `scripts/check-custom-lints.sh`, and an end-to-end fixture proves `check-custom-lints.sh` reports it. Detection uses resolved elements (Widget subtype via the element's supertypes; the called function's library is Flutter's), not names alone; tests cover prefixed imports, indirect Widget subclasses, named constructors and an unrelated API with the same name. Baseline line added with today's client count. |
| DSC-3 | Lint `no_raw_overlay_in_features` | medium | DSC-1 | Lint tests for each flagged API (positive in `features/`, negative in `design_system/` and allow-listed files); `PopupMenuButton(child:)` flagged, `PopupMenuButton(icon:)` not. Wiring (blocking): the rule is registered in `packages/tentura_lints/lib/main.dart`, enabled in the client analysis options, added to `CUSTOM_RULES` in `scripts/check-custom-lints.sh`, and an end-to-end fixture proves `check-custom-lints.sh` reports it. Detection uses resolved elements (Widget subtype via the element's supertypes; the called function's library is Flutter's), not names alone; tests cover prefixed imports, indirect Widget subclasses, named constructors and an unrelated API with the same name. Baseline line added with today's client count. |
| DSC-4 | Lint `no_raw_image_or_avatar_in_features` | simple | DSC-1 | Lint tests: `Image.network`, `NetworkImage(` and `CircleAvatar(` in `features/` are flagged; `ui/widget/beacon_image.dart` and the allow-listed Field canvas declarations (graph node art: deleted-person, locked-request, draft and plain nodes in `graph_node_widget.dart`, constellation canvas layers) are not. Wiring (blocking): the rule is registered in `packages/tentura_lints/lib/main.dart`, enabled in the client analysis options, added to `CUSTOM_RULES` in `scripts/check-custom-lints.sh`, and an end-to-end fixture proves `check-custom-lints.sh` reports it. Detection uses resolved elements (Widget subtype via the element's supertypes; the called function's library is Flutter's), not names alone; tests cover prefixed imports, indirect Widget subclasses, named constructors and an unrelated API with the same name. Baseline line added with today's client count. |

### Block H — helpers and dead code

| # | Bead | Size | Deps | Acceptance |
|---|---|---|---|---|
| DSC-5a | Date formatting helpers | medium | G | **Scope:** `formatShortDate` / `formatShortDateTime` (and any other shape the call sites need) in `ui/util`, replacing the 13 named-constructor `DateFormat.MMMd()` / `yMMMd()` / `yMMM()` / `EEEE…` / `Hm()` / `MMMEd()` uses in features (the bead lists them in its note); one `isSameLocalDay` (or `DateUtils.isSameDay`) replacing the 6 private same-day helpers; review `_formatDate` in `updates_receipt_display_copy.dart` (keep it, with a comment, if the RU genitive month differs). **Acceptance:** unit tests give identical en and ru strings for each migrated site's fixture, across midnight, a year change and a future date. Gates: no `DateFormat.` / `DateFormat(` under `features/**`; no private same-day helper outside `ui/util`. |
| DSC-5b | Relative-time helpers | medium | DSC-5a | **Scope:** one `relativeOrDate(...)` with the caller's date shape as a parameter, replacing `cardRelativeAge`, `invite_accepted_subtitle`, `_offerWhen` (help_offer_tile) and the credentials ladder; one bucket function shared by `relative_time.dart` and `profile_presence_line.dart`. Elapsed-time vs calendar-day semantics stay as each caller has them today (a parameter, not a silent unification). Day-count **policies** such as `isFreshInvitePromptReceipt` are not formatting and stay untouched. **Acceptance:** unit tests for 59 s / 59 min / 23 h / 6 d 23 h / 7 d / 8 d, across midnight and for a future timestamp, give today's en and ru strings for every caller. Gate: the four private ladders are gone. |
| DSC-6 | One participant → Profile mapper | medium | G | **Scope:** `profileForBeaconParticipant` (`ui/widget/coordination_participant_lookup.dart`) is the only mapper. `profileFromBeaconParticipant` (log rows) and `_profileForParticipant` (poll card) are deleted. The inline `Profile(id:, displayName: …userTitle)` copies go: `room_baton_card`, `beacon_people_tab_body`, `beacon_hud_pinned_block`, `plan_assignable_people`, `beacon_people_lens` ×2. `_participantDisplayName` → `participantDisplayLabel`. **Behaviour change:** those avatars show photos. **Acceptance:** for a participant with an image id, the People tab row, baton card and HUD strip each render `TenturaAvatar` with an image provider, and the log row keeps `handle`. Gate: `displayName: .*userTitle` appears only in the mapper. |
| DSC-7 | `Profile.shownNameOr`, one "vouched by" label, offer-help and close-Request flows once | simple | G | **Scope:** `shownNameOr(fallback)` replaces 7 `shownName.trim().isEmpty ? …` copies; `forwardReachVouchedLabel` replaces `_forwardReachViaLabel`; the offer-help dialog flow and the close-Request retry flow each live in one function used by `beacon_view_app_bar_overflow`, `beacon_view_forward_overflow` and `beacon_view_status_bottom_sheet`. **Acceptance:** unit tests for 1, 2 and 3+ vouchers; the forward-nudge path calls `offerHelp` with the dialog result. Gates: `shownName.trim().isEmpty`, `_forwardReachViaLabel` and a second `HelpOfferMessageDialog.show(` in those files are gone. |
| DSC-8 | Dead widgets + `OtherProfileAvailabilityLine` | simple | G | **Scope:** delete `ThreadDetailColumnChrome`, `BeaconCardPillReadOnly`, `RemovableCapabilityChips` (with its tests), the `ConstellationRequestLabel` class (keep the file's other symbols), `ActivityWatchingDigestRow` (with its test) and `BeaconCardCategoryMeta`. Promote the two identical `_OtherProfileAvailabilityLine`s (graph person panel, profile view body) to `ui/widget/other_profile_availability_line.dart`. **Acceptance:** with a status it renders `TenturaStatusText`, without one nothing; the removed tests are listed in the note. Gate: none of the class names remains in lib or test. |

### Block R — rows, lists, headers, notices

| # | Bead | Size | Deps | Acceptance |
|---|---|---|---|---|
| DSC-9 | `TenturaDismissButton` + `TenturaUnreadDot` | medium | G | **Scope:** promote `_DismissControl` to DS `TenturaDismissButton` and replace `_DismissControl` (attention_mini_card, tombstone_row), `_ActivityDismissControl` (updates_feed_tile), the inline × in post_attention_row and the activity offer shell's ×. New DS `TenturaUnreadDot(ringColor?)` replaces the 5 hand-built dots. Adds the G1 suffixes. **Acceptance:** the hit box is ≥ 48×48; exactly one semantics node (button + label) with the tooltip excluded from semantics; the offer-shell label is announced once; the keys `AttentionMiniCard.dismissKey` / `dismissButtonKey`, `TombstoneRow.dismissKey` and `TestIds.inboxDismiss` still resolve; dot size = `unreadDotSize` in `tt.info`. Gate: no `_DismissControl` / `_ActivityDismissControl` under features. |
| DSC-10 | `TenturaListRow` + plain person rows | complex | G | **Scope:** new DS `TenturaListRow`: slots `leading` / `title` / `subtitle` / `supporting` / `trailing`, plus `onTap`, `selected`, `semanticsLabel` and an `inset` enum. Rebuild on it, keeping their names: `_PersonRow` (post_participants_list), `_ReaderRow` (room_readers_sheet), `_InviteRow` (beacon_author_invites_section), `PeopleTagPersonRow`, `BlockedUserTile` and `_InheritedBlockRow`. **Acceptance:** slots render in order (offsets); the gap is `avatarTextGap`; the min height token is respected; `selected` adds the fill + semantics; there is no InkWell without `onTap`; the keys `people-tag-person-$id` and `BeaconAuthorInviteRow.$id` and the menu gestures are kept; the double-gutter indent on inherited blocks is kept; RU 360 px at 1.3×: no overflow. Gate: no `ListTile(` in `features/block/` and `people_tag_person_row.dart`. |
| DSC-11 | `NetworkPersonCard` and the observer helper tile on `TenturaListRow` | medium | DSC-10, DSC-6 | **Scope:** both shells → `TenturaListRow(selected:)`; the capability chips go in `supporting`. **Acceptance:** the People order, search and card tests stay green; the selected row has fill + selected semantics; ⋮ does not open the profile; a row tap calls `showProfile(entry: people)`; the observer chips render. Gate: no `Material(` / `InkWell(` in `network_person_card.dart`. |
| DSC-12 | Closure person rows | simple | G | **Scope:** `ClosurePersonRow` + `ClosureBookmarkToggle` (features/closure) replace `_PersonRow` (closure_helper_screen) and `_MarkRow` (closure_result_card); `ClosureMemberRow` uses the toggle. **Behaviour change (a11y):** the helper-screen bookmark gets `Semantics(button, toggled, label)`. **Acceptance:** the toggle semantics are present; the support toggle appears only with `onSupport`; closure tests green. Gate: no `_PersonRow` / `_MarkRow` in features/closure. |
| DSC-13 | `TenturaSectionHeader` `trailing` / `inset`; header copies; shared Updates day header | medium | G | **Scope:** delete both `_SectionHeader`s (notification settings, profile shared sliver), `PlanDayHeader` and `LineageForwardSectionHeader`. New `UpdatesFeedDayHeader` used by `_ActivityStreamCell` (kept, per the ACT contract) and `UpdatesFeedPane`. **Acceptance:** `trailing` sits at the end (RTL-aware); the inset follows the gutter; header semantics are present; the plan tests find the DS type; the lineage dialog and Clear still work; Activity and Updates render the same header widget for the same day. Gates: the classes are gone; `updatesDayHeaderLabel(` is called from one widget. |
| DSC-14 | `TenturaEmptyState` slots | medium | G | **Scope:** add `actionIcon`, `secondaryActionLabel` / `onSecondaryAction` and `iconTone`. Delete `_AcceptedEmptyState` and `PendingInvitesEmptyState`. Migrate `BeaconUnavailableBody`, the lineage-suggestions empty state, the `beacon_paged_list` error state and `_PlanEmpty`. Do not touch `MyWorkEmptyBody`, `ForYouEmptyState` or `CaughtUpPanel` (screen beads own them). **Acceptance:** the secondary action is a `TenturaTextAction`; the danger tone colours the glyph; the invite CTAs call the same callbacks (tests updated); the unavailable body shows Retry + Go back, and the author line only when known; the paged-list error retries. Gate: no `iconSize * 3` / `size: 48,` in those files. |
| DSC-15 | `TenturaNotice` + card notices | medium | G | **Scope:** new DS `TenturaNotice` = the content anatomy only (icon?, title?, message, action label/callback?, child below; tone `neutral` / `info` / `warn` / `danger` / `good`), with named constructors that pick the wrapper: `.card` (inside `TenturaTechCard`), `.inset` (inside `TenturaInsetBox`), `.bar` (full width, edge to edge), plain default. Migrate `ClosedRequestBanner`, `RequestAccessReasonBanner` and `DeclinedOfferNotice` (kept as thin feature adapters, allow-listed in G1) and delete `_UnreachableBanner` and `_AvailabilityPausedBanner` (forward screen). **Caller matrix rule:** tone = the colour role the widget uses today, snapped to the nearest tone; wrapper = `.card` where it sits in a TechCard today, `.inset` where it fills with `surfaceContainer*`, `.bar` where it is full width, plain otherwise; the bead's note lists the resulting matrix (widget → tone → wrapper → title/action/child → live region). **Acceptance:** each migrated widget renders `TenturaNotice` with the matrix's wrapper ancestor and tone; the closed banner is hidden on an open Request; `bodyTextKey` has maxLines 5; the unreachable notice contains `MutualFriendsButton`; RU 375 px at 1.3×: no overflow. Gate: the two private classes are gone; no `surfaceContainerHighest` in `person_forward_screen.dart`. |
| DSC-16 | Error / info notices and status bars on `TenturaNotice` | medium | DSC-15 | **Scope and matrix:** `UpdatesRefreshErrorRow` (warn, plain, Retry) · `_GroupErrorRow` (danger, plain, Retry) · `_ComposerUnsentNotice` (warn, inset, icon switch kept) · the recipients-tab blocked banner (danger, inset) · `_WithdrawalNotice` (info, plain, key `block_withdraw_notice`) · the post-bud `_Notice` (neutral, plain) · `_RealtimeOfflineBanner` (warn, bar, live region) · `_RealtimeBackOnlineBanner` (good, bar, live region) · `UpdatesRefreshErrorBanner` (danger, bar). **Acceptance:** each renders `TenturaNotice` with the listed tone and wrapper; retry callbacks unchanged; the key and the icon switch kept; the realtime banners keep `liveRegion: true`. Gate: those private classes are gone. |
| DSC-17 | Navigation rows on `TenturaMenuTile` | medium | G | **Scope:** add `semanticsLabel` and `subtitleTone` to `TenturaMenuTile`. The create-form Details card (`CreateDetailsRow` + the hand-made card in info_tab) → `TenturaMenuGroup`; `_OrientNavRow` → `TenturaMenuTile` (`_ActionTile` stays with POST-5). **Acceptance:** the create keys are on `TenturaMenuTile`; filled vs empty use different tones; trailing value + chevron; the sheets open; the orientation rows have one semantics node per row, the button role, a chevron and the min height. Gate: no `CreateDetailsRow` / `_OrientNavRow`. |
| DSC-18 | `CapabilityGroupSection` | medium | G | **Scope:** extract it from `capability_chip_set.dart`; `routing_mute_screen.dart` uses it. **Acceptance:** a muted group starts expanded; the count shows selected/total; the toggle calls `onToggle`; the auto slot and the selection limit are kept; collapsed groups build no chips. Gate: no `_GroupSection` in features/capability. |
| DSC-19 | `TenturaToneChip` | simple | G | **Scope:** rename the unused design-system relation chip to `TenturaToneChip` (tone, icon, outlined). Use it for capability hints and the lineage badge in `forward_recipient_row.dart`. **Acceptance:** tone fill, the outlined border and ellipsis work; the picker texts and semantics are unchanged (the existing forward-row tests green). Gate: the three old names are gone. |
| DSC-20 | One invite decision card | simple | G | **Scope:** `ActivityInviteCard` gains `framed`, `busy` and an optional title; `BeaconMyInviteBanner._Banner` is deleted. **Acceptance:** the Request-page accept/decline keys are kept; busy disables both; decline opens the dialog; on the Request page there is no TechCard ancestor; the Activity tests stay green. |
| DSC-21 | Forward-to-person rows on `BeaconCardShell` | medium | DSC-15 | **Scope:** `_PersonForwardRowTile` (person_forward_screen) → `BeaconCardShell` + `BeaconIdentityTile`. **Acceptance:** a tap selects (radio checked, selected semantics); an already-sent row pushes the forward route; edit/cancel appear only when cancellable; Retry; `FocusFlashHighlight` is kept; muted when ineligible. Gate: no `article_outlined` / `Material(color: tt.surface` in that file. |
| DSC-22 | `BeaconParentLinkRow` | simple | G | **Scope:** shared row for `BeaconLineageParentLink` and `BeaconHierarchyParentLink` (3 copies). **Acceptance:** the tappable variant is ≥ 44 px and opens the parent; the unlinked variant has no InkWell. Gate: `rowGap * 0.75` is gone from both files. |

### Block O — menus, dialogs, sheets, snackbars

| # | Bead | Size | Deps | Acceptance |
|---|---|---|---|---|
| DSC-23 | `showPointerPopupMenu`; raw `showMenu` and custom-child `PopupMenuButton` | medium | G, DSC-9 | **Scope:** add `showPointerPopupMenu` next to `showAnchoredPopupMenu`; migrate the verbatim anchored copy in `beacon_create_screen`, the anchored copy in `updates_feed_tile` and the pointer copies in `person_menu`, `constellation_create_entry`, `constellation_tag_magnet_control`, `constellation_body` and `constellation_field_item_actions`; `phantom_create_sheet` and `beacon_plan_surface` stop using `PopupMenuButton(child:)`. **Acceptance:** right-click and long-press still open the menus (gesture tests); the menu opens at the pointer / anchor rect. Gate: `showMenu<` only in the helper file. |
| DSC-24 | `TenturaMenuItemLabel`; the Updates row menu built once | medium | DSC-23 | **Scope:** DS `TenturaMenuItemLabel` (icon + label, destructive tone) replaces the identical `_beaconOverflowMenuRow` and `_MenuRow` (post view); `UpdatesFeedTile` builds its menu items in one builder used by ⋮ and by long-press / right-click (today it is built twice). **Acceptance:** the destructive style is applied; the Request overflow TestIds are kept; the long-press menu has the same items as ⋮; a plain tap opens nothing. Gate: no `_MenuRow` / `_beaconOverflowMenuRow`. |
| DSC-25 | Extend `TenturaConfirmDialog`; room and baton inline confirms | medium | G, DSC-6 | **Scope:** add `destructive`, optional `title` / `content`, `confirmKey` and `semanticLabel`; migrate `beacon_room_body` (2), `fact_actions_sheet` (an exact copy of one of them) and `room_baton_card` (2), keeping the custom "keep" labels. **Visible change:** confirm is the last, emphasised button. **Acceptance:** a destructive confirm has the `error` background and `onError` text; with no title or content those widgets are absent; confirm sits after cancel; key and semantic label are findable. Gate: no `AlertDialog(` in those 3 files. |
| DSC-26 | Remaining inline confirms + the lineage info dialog | simple | DSC-25, DSC-24, DSC-12, DSC-7 | **Scope:** `post_view_screen` (4), `closure_helper_screen`, `beacon_view_status_bottom_sheet` (2); the inline info dialog in `lineage_forward_section` → `TenturaInfoHintButton`. **Acceptance:** confirm triggers the action exactly once; cancel triggers nothing. Gate: no `AlertDialog(` in those files. |
| DSC-27 | Retire the legacy confirm classes | medium | DSC-25 | **Scope:** delete `BeaconCloseConfirmDialog`, `BeaconPublishDialog`, `ContextRemoveDialog`, `InvitationRemoveDialog`, `MyProfileDeleteDialog` and `FriendRemoveDialog`; `BeaconDeleteDialog` keeps only its "blocked" branch. Side effects (friend removal + error snackbar, profile deletion) move to the callers. **Acceptance:** the close-confirm key still works; a failed friend removal still shows the error snackbar; RU shows translated labels (the hard-coded `'Yes'` / `'Cancel'` are gone). Gate: the six names and `Text('Yes')` are gone. |
| DSC-28 | `TenturaTextPromptDialog` + Rename contact | medium | G | **Scope:** new DS dialog, generic over the result `T`: title, intro lines, field label, helper, initial value, code-unit max length, max lines, validator, confirm label, optional secondary action (label + callback returning a result), and `onSubmit: Future<T?> Function(String)` — the dialog owns the busy state, stays open with the error text when `onSubmit` throws or returns null, and pops with the result on success. Keyboard: single-line fields submit on Enter; multi-line fields insert a newline on Enter and submit on Ctrl/Cmd+Enter. Pilot: `RenameContactDialog` becomes a call to it (async rename, stays open on failure, `bool?` result, Reset as the secondary action). **Acceptance (structural):** the counter counts code units; the validator error wraps in RU at 320 px (`errorMaxLines: 3`); Reset appears only when a contact name exists; busy disables both buttons; a failing `onSubmit` keeps the dialog open with the error, and a retry succeeds. **Browser evidence:** a web integration scenario proves Enter submits the single-line rename. |
| DSC-29a | Addressee and context prompts | simple | DSC-28 | **Scope:** `InvitationAddresseeDialog` (`String?` result) and `ContextAddDialog` become calls to `TenturaTextPromptDialog`. **Acceptance:** each saves through the same callback and returns the same result type; the limits are kept. Gate: the two classes are gone or reduced to a `show` function. |
| DSC-29b | Phantom rename and inbox note prompts | simple | DSC-29a | **Scope:** the inline phantom rename (`phantom_context_panel`) and `_InboxNoteDialog` (multi-line; its 3 entry functions kept). **Acceptance:** the inbox note accepts a newline on Enter (structural: `maxLines > 1` and `TextInputAction.newline`); both save through the same callbacks. Gate: `_InboxNoteDialog` is gone. |
| DSC-30a | `TenturaSheetHeader` + `TenturaSheetBody`; sheet anatomy in the DS doc; one pilot | medium | G | **Scope:** `TenturaSheetHeader` (title, optional subtitle, leading, `onClose`; the default close is `maybePop` so the dismiss guard applies) and `TenturaSheetBody` as new DS components. Ownership: `showTenturaAdaptiveSheet` keeps the safe area and the max-height constraint; `TenturaSheetBody` owns only the keyboard inset, content padding and header/footer placement. It accepts either a box child (it scrolls it) or a sliver child (the caller's `CustomScrollView` scrolls, no nested scrolling), and a footer mode: `pinned` (decision footers, default) or `scrolling`. Add a "Sheet anatomy" section and the role-table rows to `docs/tentura-design-system.md`. Pilot: `fact_history_sheet` (sliver child). **Acceptance (structural):** the title has header semantics; the close target is ≥ 48 px; a 300 px keyboard inset moves the pinned footer above it; a sliver child scrolls without a nested `Scrollable`; no second `SafeArea` inside the adaptive sheet. **Browser evidence:** a web integration scenario proves Escape on a dirty sheet asks before discarding (dismiss guard via the default close). |
| DSC-30b | Sheet pilots: picker, pinned facts, activity | simple | DSC-30a | **Scope:** `fact_picker_sheet`, `beacon_pinned_facts_sheet`, `beacon_activity_sheet` on `TenturaSheetHeader` + `TenturaSheetBody`. **Acceptance:** each renders one header with its title and keys kept; no `viewInsetsOf` and no hand-built close row left in those files. |
| DSC-31a | Text-input sheets on header + body + `TenturaSheetActions` (batch 1) | medium | DSC-30b | **Scope:** `room_baton_plan_step`, the poll sheet, the three help-offer sheets. **Acceptance:** with a 300 px keyboard inset the primary action stays visible (structural); dirty-discard prompts kept (#444, #737; existing tests green). Gate: no `viewInsetsOf` in those files. |
| DSC-31b | Text-input sheets (batch 2) | medium | DSC-31a, DSC-25 | **Scope:** `plan_step_edit`, `beacon_current_line`, `fact_actions`, the forward picker uncovered-recipients sheet. **Acceptance:** as DSC-31a. Gate: no `viewInsetsOf` in those files. |
| DSC-32a | Remaining hand-built sheet headers (batch 1) | medium | DSC-30b, DSC-17, DSC-26, DSC-23 | **Scope:** `info_tab` (3), the status bottom sheet, the invite setup sheet, phantom create, contact import. **Acceptance:** each renders one `TenturaSheetHeader` with its existing title; keys kept. Gate: no hand-built title + close row in those files. |
| DSC-32b | Remaining hand-built sheet headers (batch 2) | medium | DSC-32a | **Scope:** the forward candidate sheet, the 3 constellation sheets (pin placeholder, post preview, request preview; positions and hit targets unchanged, D4), the shared phantom panel, brought facts. **Acceptance:** as DSC-32a. Gate: the sheet scan reports 0 hand-built title + close rows outside `design_system/`. |
| DSC-33 | Decision footers on `TenturaSheetActions`; HUD confirm sheet body once | medium | DSC-30b, DSC-32a, DSC-31b | **Scope:** the 10 hand-built footers (`block_user_sheet`, `suggested_tie_sheet`, `forward_recipient_picker` ×2, `constellation_layout_history_sheet`, `help_offer_role_label_dialog`, `beacon_hud_author_confirm_sheets` ×2, `info_tab`, `beacon_fact_composer_sheet`). `TenturaSheetActions` gains `primaryIdentifier` for the HUD one-node accessibility. `showBeaconHudMarkEnoughHelpConfirmSheet` reuses `_showAuthorConfirmSheet` with a `footnote`. **Acceptance:** Cancel and primary are on one row with the primary wider; Cancel is disabled while busy; the `block_confirm_button` key and the "Forward to N" label are kept; the HUD primary is one semantics node (existing HUD web integration test green). |
| DSC-34 | Stock bottom sheets → adaptive sheet | simple | G | **Scope:** `room_baton_choose_sheet`, `room_baton_create_sheet`, `request_attention_card`, `rating_scatter_view`, `constellation_tag_lens_panel` → `showTenturaAdaptiveSheet(useRootNavigator: true)`. The emoji picker stays (allow-listed); the two in `beacon_room_body` belong to SC1. **Acceptance:** a dialog at 1440 px and a bottom sheet at 390 px; Escape closes; baton create asks before discarding typed text. |
| DSC-35 | Field sheet frames | medium | DSC-32b | **Scope:** `ConstellationPreviewSheetFrame` (post and request preview sheets share a pinned-footer frame) and `FieldHiddenItemsSheetFrame` + `HiddenItemRow` (the Field and phantom hidden-items sheets share about 100 lines). Positions and hit targets unchanged (D4). **Acceptance:** at or above the pin threshold the footer is visible without scrolling, below it the footer scrolls; both hidden sheets show the loading spinner, the error state (`TenturaEmptyState`), their own empty copy and rows with a Show button; the Field sheet shows a loading row while paging; existing keys kept. Gates: the pin constant is used in one widget; `media.size.height * 0.85` appears once. |
| DSC-36 | One snackbar host resolver; every undo through `showUndoSnackBar` | medium | DSC-30a | **Scope:** `resolveSnackBarMessenger` replaces the 4 + 2 `ScaffoldMessenger.maybeOf(context) ?? snackbarKey.currentState` copies. The inbox dismiss-all undo, the `ui_effect_dispatcher` undo branch and `_HistoryUndoBanner` (fact history) use `showUndoSnackBar`, inside sheets through the sheet's own snackbar host. **Behaviour change:** every undo is tap-once, clears other snackbars and lasts 10 s. **Acceptance:** a double tap on Undo undoes once; the in-sheet undo shows above the sheet barrier. Gate: no `_HistoryUndoBanner`. |
| DSC-37 | `TenturaButtonStyles.destructive` | simple | DSC-25, DSC-27, DSC-33 | **Scope:** one destructive style (`error` background, `onError` text) replaces about 13 hand-written error-coloured button styles outside the R10 / RQ5 files. **Acceptance:** each migrated destructive button renders `onError` text on `error`. Gate: no `backgroundColor: .*error` in button styles under features outside the allow-list. |

### Block M — avatars, media, search

| # | Bead | Size | Deps | Acceptance |
|---|---|---|---|---|
| DSC-38 | One face pile | medium | G | **Scope:** `TenturaAvatarStack` becomes the one layout: directional positioning (start → end, RTL-aware), a foreground rule (the self face, when present, paints above the others; otherwise the first face is on top, as `OverlappingPeopleAvatars` does today), an overlay slot painted above the whole pile (presence dots), `overflowCount` (when set it is the number shown in the "+N" tile, e.g. a server total beyond the passed profiles; when null it is `profiles.length - max`), `semanticsLabel` and a `faceBuilder` slot. `OverlappingPeopleAvatars` becomes a thin adapter that keeps the presence lookup. `CompactForwarderAvatars` and `_ReactorAvatarStrip` are deleted; the default semantics label is localized (today it falls back to English). Adds the G1 suffixes. **Acceptance:** 5 faces with `max: 3` show 3 faces + "+2"; `overflowCount: 7` with 3 profiles shows "+7"; presence dots paint above every face (#533); the self face is on top; in RTL the first face sits at the right; the "N online" label is kept; reactors render at 16 px; RU semantics label. Gate: the two classes and hand-built `'+$` labels in those files are gone. |
| DSC-39 | Preview face pile, ringed avatar, phantom avatar | simple | DSC-38, DSC-23, DSC-32a | **Scope:** `_PreviewFacePile` → `BeaconInvolvedPeopleFacePile` (which accepts an author profile); `_AvatarRinged` → `TenturaAvatar(isSelf:)`; new `PrivatePersonAvatar.phantom(...)` replaces exactly these phantom fallbacks: `phantom_context_panel:254`, `phantom_create_sheet:327`, `constellation_person_search:329,448`, and the two phantom cases in `graph_node_widget.dart` (`:257`, `:266`). The other `graph_node_widget` `CircleAvatar`s (deleted person, locked Request, draft and plain node art) stay (D4). **Acceptance:** the author star and self halo still render; a phantom with an emoji shows the emoji, without one the initials. Gate: no `CircleAvatar(` at the listed sites. |
| DSC-40 | `TenturaAvatarRing` | medium | DSC-39 | **Scope:** promote `_SelfHalo` (+ painter) to DS `TenturaAvatarRing` (stroke, inset, shape); delete `_FocusRing`, `_OriginRing`, `_HelpOffererRing` and their painters in `graph_node_widget.dart`; the help-offerer colour comes from the U1b Field role, not `tertiary`. **Acceptance:** the self avatar, origin node, help-offerer node and focused node each find one `TenturaAvatarRing` with the expected role and inset (focus: inset 4, rounded-square on square nodes). Gate: no `class _*Ring* extends` in `graph_node_widget.dart`. |
| DSC-41 | One removable attachment thumbnail; fact thumbnails on `TenturaPhoto` | medium | DSC-31b, DSC-30b | **Scope:** `PendingAttachmentPreview` gains an image slot and replaces `_ExistingThumb`, `_PendingThumb` and `_RemovableThumb` (fact_attachment_preview_strip). The fact sheet thumbnails (`fact_actions_sheet`, `fact_picker_sheet`, the preview strip) render through `TenturaPhoto`. **Acceptance:** one remove-button size with a hit box ≥ 36 px; blur placeholder, fade-in and error tile kept (existing `BeaconImage` tests green). Gate: no `ClipRRect(` around images in those files. |
| DSC-42 | One full-screen gallery | medium | DSC-38 | **Scope:** `TenturaGalleryImage` gains an optional alt text that the viewer exposes as the page's semantics label; the viewer clamps its initial index (empty list → nothing opens; out of range → nearest valid page); min zoom 1 (uncropped `contain`, as the shared viewer has today) and the shared viewer's close control. The room album opens `TenturaFullscreenImageViewer`; `RoomAttachmentFullscreenGallery` is deleted; the `use_tentura_top_bar` allow-list drops to 4 files. **Acceptance (structural):** each room image page has its alt text as semantics label; an out-of-range start index opens the last page; an empty list opens nothing; the page counter shows in the top bar. **Browser evidence:** a web integration scenario proves arrow keys page and Escape closes on a room image. Gate: the class is gone. |
| DSC-43 | `TenturaSearchField` | medium | DSC-30b, DSC-31a, DSC-32a, DSC-41 | **Scope:** new DS search field (the §5 theme search look: full radius, 48 px) replacing `CapabilitySearchField`, `UpdatesFeedSearchField` and the inline fields in `fact_picker_sheet`, `contact_import_sheet` and `help_offer_message_dialog`. Keeps the #741 web typing-focus semantics node, a clear button that stays mounted but disabled when empty, and the hint as the semantics label (#425). **Acceptance (structural):** each host filters as before; clear empties the query; one clear icon and tooltip everywhere. **Browser evidence:** a web integration scenario proves typing reaches the field and focus stays after Clear (#741). Gate: the two classes are gone. |
| DSC-44 | `SearchBar` sites → `TenturaSearchField` | simple | DSC-43, DSC-33 | **Scope:** the forward picker header and `_LocationSearchBar` (inside its existing shell). The Field searches (`constellation_text_view`, `constellation_person_field_items_section`, the `SearchAnchor`) stay (D4), and the friends search is left to PEO-7. **Acceptance:** each host filters and clears as before; the measured height of the location shell is unchanged. Gate: no `SearchBar(` outside the allow-list. |

### Block C — chat preparation (before SC1)

| # | Bead | Size | Deps | Acceptance |
|---|---|---|---|---|
| DSC-45 | `RoomSystemLine` | medium | DSC-42 | **Scope:** promote `_CenteredSystemNotice` to a public `RoomSystemLine` (own file under `features/beacon_threads/ui/widget/`, an exempt canonical declaration in G1). The 5 inline system rows in `RoomMessageTile` and the 4 in `BeaconHierarchyNotice` use it; `_CenteredLinkNotice`, `_CenteredTimelineBar` and `_FactSystemLine` build on it. Adds the G1 suffix. **Acceptance:** the joined / left / removed / status rows each render one `RoomSystemLine` with the right icon and exactly one semantics node with the line text (#415, #702; existing web integration tests for room semantics green); "left with a note" allows 4 lines. Gates: `height: 1.15` and `size: 14` are gone from both files; `class _CenteredSystemNotice` is gone. |
| DSC-46 | Shared `RoomFileAttachmentChips` | simple | DSC-45 | **Scope:** the file chips pasted into `room_message_tile.dart` and `RoomPinnedStyleAttachments` share one widget. **Acceptance:** 2 files show 2 chips; a long name truncates while the size stays visible. Gate: `Icons.insert_drive_file_outlined` appears once under `beacon_threads/ui`. |

### Close

| # | Bead | Size | Deps | Acceptance |
|---|---|---|---|---|
| DSC-47 | Consolidation close | simple | every other DSC bead | (a) The "Components by role" table lists every component this epic added, renamed or retired. (b) The G1 suffix table includes every promoted role, and its exempt list every canonical declaration outside `design_system/`. (c) Every rule's baseline equals the post-epic count (the ratchet passes). (d) The note carries `new_widgets_report.py` output for the epic's range: added and removed Widget subclasses with what each extends or replaces. `client-gates` + `client-affected` green. |

Size: 52 beads (17 simple, 34 medium, 1 complex), each budgeted at about 400 changed lines including tests.

## 7. Risks and owner questions (beads follow the recommendation unless overridden)

**Owner decisions (2026-12-06):** Q1: the whole epic runs before Requests. Q2–Q5: as recommended. The beads already follow these.

1. **Epic length delays the screen epics.** 52 beads run before Requests. *Recommendation:* run the whole epic; every later screen bead restyles one widget instead of N copies, and the lints stop new copies during the screen work. *Alternative:* run G, H, R, O and M before Requests and move C (chat prep) to just before the Request epic.
2. **Avatar photos where initials showed (DSC-6)** — a visible change on the People tab, the baton card and the HUD. *Recommendation:* yes (it is a bug).
3. **Confirm dialogs change button order (DSC-25/27)** — the confirm button moves to the end and becomes filled. *Recommendation:* yes (DS standard, M3 order).
4. **Undo behaviour unified (DSC-36)** — 10 s, tap-once, clears other snackbars. *Recommendation:* yes.
5. **Hidden-items sheet Show button (DSC-35)** — tonal vs text differs between the two sheets today. *Recommendation:* tonal.
6. **Lint false positives (G1).** The name rule is heuristic: a legitimately different `…Header` gets flagged. Mitigation: the allow-list with reasons, and the message names the canonical widget so the agent checks it first.
7. **File contention.** Beads that touch the same file are chained: `updates_feed_tile` DSC-9 → 23 → 24; `room_message_tile` DSC-38 → 42 → 45 → 46; `beacon_people_tab_body` / `room_baton_card` DSC-6 → 11, 25; `fact_actions_sheet` DSC-25 → 31b → 41; `fact_picker_sheet` DSC-30b → 41 → 43; `graph_node_widget` DSC-39 → 40; `post_view_screen` DSC-24 → 26; `info_tab` DSC-17 → 32a → 33; `forward_recipient_picker` DSC-31b → 33 → 44; constellation preview sheets DSC-32b → 35; `phantom_create_sheet` DSC-23 → 32a → 39; `help_offer_message_dialog` / `contact_import_sheet` DSC-31a / 32a → 43; `person_forward_screen` DSC-15 → 21; `beacon_view_status_bottom_sheet` DSC-7 → 26 → 32a; `closure_helper_screen` DSC-12 → 26.

## Appendix A. Executor guidance experiment (2026-12-06)

**Question:** does a line in the agent docs make our executors reuse existing widgets instead of writing parallel ones, and what does it cost?
- Executors: codex `gpt-6.2-sol` at medium effort (the Alloy default writer) and Cursor `composer-2.5` (simple client beads).

**Setup:**
- Every run used its own sparse clone of `main` at 54c32cfa9, with no MCP servers. Prompts were bead-like, and runs did not run tests.
- **T1 (simple), Blocked people screen:**
  - task: an empty state, a header with a count, confirmation before Unblock, and inherited rows that look like direct rows;
  - reusable: `TenturaEmptyState`, `TenturaSectionHeader`, `TenturaConfirmDialog`, and the feature's `BlockedUserTile`.
- **T2 (medium), Rating quick-view sheet:**
  - task: an info button opens a sheet with an avatar header, two labelled value lines and two actions;
  - reusable: `showTenturaAdaptiveSheet`, `TenturaSheetActions`; the DS has no "label: value" row.
- **Conditions:**
  - **A:** current docs.
  - **B:** a one-paragraph reuse invariant.
  - **C:** a procedural version (name the role → search DS / ui → grep features → extend; summary lines `Reuse:` / `New:`).
  - **D:** the final wording plus the "Components by role" table.
- **Runs:** 24 in total. A and D had 2 runs per task × model; B and C had 1.

**T1 results — slop = a parallel widget or a hand-built copy of a DS component:**

| Condition | composer: second row widget beside `BlockedUserTile` | sol: hand-built header instead of `TenturaSectionHeader` | sol: raw `TextButton` instead of `TenturaTextAction` for inline row actions |
|---|---|---|---|
| A (2 runs) | 2/2 | 2/2 | 2/2 |
| B (1 run) | 0/1 | 0/1 | 1/1 |
| C (1 run) | 0/1 | 0/1 | 0/1 |
| D (2 runs) | 0/2 | 0/2 | 0/2 (one run also merged `_InheritedBlockRow` into `BlockedUserTile`) |

**T2 results — new widget classes per run:**

| Condition | sol | composer |
|---|---|---|
| A | 1, 2 | 3, 2 |
| B | 0 | 1 |
| C | 0 | 3 |
| D | 0, 0 | 2, 3 |

**What the T2 numbers mean:**
- Composer adds private helpers under every condition. Part of that is extraction for reuse: the heatmap cell and the reciprocity helper were pulled out of the row so the sheet could share them.
- The rest fills a real DS gap: there is no info-row component (R5 / PF3 own the "label: value" row anatomy).
- Composer did not write the doc comment that D asks for on new classes, and only 1 of 4 C runs printed the `Reuse:` / `New:` lines.

**Cost:**
- **sol:** no measurable change (8–15 reads, about 2 min per run).
- **composer:**
  - T1 is unchanged.
  - T2 rose from about 33–41 to 45–48 reads; cached input tokens went from 0.7–1.0 M to 1.1–1.3 M, and time rose by 10–15 %.

**Decision:**
- Adopt D (§4).
- Self-reporting (summary lines, doc comments) is not reliable; the G1 lint and the G4 report carry the enforcement.

**Limits:**
- n = 1–2 per cell, on two tasks in one codebase. This is a signal, not a measurement.
- The runs were outside the Alloy loop: no tests writer, no judge.


### A.2 Judge trial (2026-12-06)

- Judge: `grok-4.7-high` (the recipes' judge), read-only in the run's clone with the new docs, with Alloy's judge instructions, the brief, the diff and "all checks green". Conditions: no memory vs the `0-judge-reuse-review` memory. Six diffs from the runs above, 12 verdicts.
- **T1-sol-A** (hand-built header + raw `TextButton`): base `done` → rule `retry`, naming `TenturaSectionHeader(label:, count:)` and `TenturaTextAction` and the file.
- **T1-comp-A** (new `BlockedUserListRow`): `done` in both. The new class is a shared layout that `BlockedUserTile` and the inherited row now both use, which the rule allows; the experiment above counted it as a second row, so the judge is the more lenient reader here.
- **Clean runs** (T1-comp-D1, T1-sol-D1, T2-comp-D1) and **T2-sol-A**: `done` in both; with the rule the reason lists the widgets checked and why none fits (no label-value row, `TenturaInfoHintButton` opens only a text dialog). No false retry.
- Pointer version (the memory points to the DS-doc section, rerun on T1-sol-A, T1-sol-D1, T1-comp-D1): same verdicts — retry with the same instructions, done, done.
- Decision: keep the memory as the pointer. It catches hand-built copies of existing DS components; it does not replace G1 for parallel classes with role names.

## 8. Review log

- **rev 1 → rev 2 (Astra, gpt-6-astra, medium effort; 15 findings, all applied):**
  1. G1 exempts canonical declarations outside the DS and named adapters, and drops the `Banner` / `Notice` suffixes (G4 reports them).
  2. Lint beads require the full wiring (`main.dart`, analysis options, `CUSTOM_RULES`, an end-to-end fixture) and resolved-element detection.
  3. PEO-6's Delete assertion moves to `TenturaConfirmDialog`; PEO-4 owns the placeholder rows.
  4. Field exclusions are enumerated (DSC-39 sites, DSC-44 leaves the Field searches).
  5. DSC-5 split into formatting (named `DateFormat` constructors, exact sites) and relative time (elapsed vs calendar days kept; day-count policies untouched).
  6. DSC-38 specifies directional layout, foreground face, overlay slot and `overflowCount` semantics.
  7. DSC-28 defines async submission, failure retention, result types and the single- vs multi-line keyboard rule.
  8. DSC-42 adds alt text, index clamping and the zoom decision.
  9. Sheet layout ownership is assigned (adaptive sheet: safe area and max height; body: keyboard inset, padding, footer mode, sliver children).
  10. A browser-evidence rule is added for keyboard, focus, touch, semantics and scroll claims.
  11. Oversized beads were split (5, 28/29, 30, 31, 32).
  12. Same-file beads are chained (§7 item 7).
  13. Notices get a caller matrix rule and per-caller tones; Field notices stay with F4/F5.
  14. The ratchet fails both over and under its baseline and prints all locations; G4 reports removals.
  15. The role table marks retiring components, adds `PrivatePersonAvatar`, and allows composition adapters.

