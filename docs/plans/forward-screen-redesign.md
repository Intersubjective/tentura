# Forward screen redesign

Status: owner approved the mockup and the decisions below on 2026-12-25. Not started.
Mockup (private to the owner): <https://claude.ai/artifact/CoLqecRzNWz88mGmrawr6W>. The text below is the contract; the mockup only illustrates it.
Paths are relative to `packages/client/lib/`, line numbers are main `bbac60a60`.

## Why

Measured on main at 375x667 with 94 candidates: about 1300 px of scrolling before the first «Your connections» row, 270 px pinned at the top and 100 px at the bottom, rows 120-150 px tall, 105 px left for the name. Search results open below the fold. On a desktop the hover card fills half the window and does not close.

## Decisions (owner)

1. **Invite is the first list row, always**: no filter, a tag filter, search results, nobody found, no connections. After it scrolls away an invite icon appears in the top bar.
2. **A tag filters.** It no longer selects people. Several tags mean "any of". Selection is a separate action.
3. **Phone: a «Tags» button with a dropdown checklist. Wide: the chip cloud stays.**
4. **People already in the forward chain are marked in the list**, and one row under Invite opens only them.
5. **No capabilities on this screen**: no capability line, no «why are you forwarding» picker, no help-tag notice.
6. **No statement text in rows.** The matching statement is shown in the person card opened by tapping the avatar.
7. **One search field.** While it is empty, «Can help» is ranked by the text of the Request (title, then description). The field itself stays visually empty with its hint. Typed text replaces that query; clearing it brings the Request text back. There is no second, editable Request-query field.

## Target layout

Phone, top to bottom:

- top bar: close, title, Request title; invite icon only after the invite row is scrolled away
- pinned: search field and the «Tags» button on one row
- list: invite row, «Already in the chain · N», «Can help», «New» (people with mutual trust from the last week, with «Select all»; exists since #894, kept by the owner 2026-12-25), «Your connections», «Through your connections», collapsed «Wider network»
- footer with Clear and Forward (N), shown only when someone is selected

Wide: the same list with the tag cloud above it, and the send form as a side panel instead of a sheet.

**Row** (56 dp minimum, one caption line at most): avatar, name, caption, checkbox. Tapping the avatar opens the person card, tapping the rest selects. A control that is not shown takes no width. The caption is the first that applies:

1. chain status (table below)
2. not taking requests until a date
3. no account
4. through whom

«You trust them» is not repeated on rows.

**Chain status**

| Involvement | Avatar badge | Caption | Can be selected |
|---|---|---|---|
| `forwarded`, by others | arrow | In the chain · from {name} | yes, as today |
| `forwardedByMe` | arrow | In the chain · from you, read / not read / forwarded on | no |
| `helpOffered` | heart, green | Already offered help, RU «Уже предложил(а) помощь» | no |
| `watching` | arrow | existing watching label | yes, as today |
| `withdrawn`, `offerDeclinedByAuthor`, `declined` | dash, muted | existing labels | no |
| `author` | none | existing label | no |

`canForwardToOn` stays the only rule for eligibility. The table changes nothing in it.

**Filter bar** while a tag filter is on: tag names, count, «Select all (N)», close. N counts people who can be selected and are not in the chain; when chain members are left out it reads «Select new (N)». Closing the filter keeps the selection. The chain view uses the same bar with «Show path».

Tags show their colour as on the Field (`PersonTagChipAppearance.field`, palette `TenturaTagColors`) in the dropdown, the cloud, the filter bar and the person card.

**Search** matches names as today. Until Statements lands it matches names and descriptions only. Results are grouped «By name» and «Can help», without duplicates.

**Person card**: name, connection, matching statement with its author (after Statements), chain status, the viewer's tags, Profile, Select. A block with no data is absent.

**Send form**: recipients with a note each, shared note, «Accept when they offer help», who will see the forward, Forward (N).

## Reuse map

| Need | Extend | Do not |
|---|---|---|
| Person card | `showForwardCandidateContextSheet` | add a second card or sheet |
| Row | `ForwardRecipientRow`, `ForwardRecipientPickerEntry` | add a row widget |
| Tag dropdown | `TenturaMenuAnchor` with a checklist in `features/people_tags/ui/widget/` | build it inside `forward/`; Field R4 r12 (`tentura-cur95.12`) must reuse it |
| Tag cloud | `ForwardTagPicker` | |
| Faces in the chain row | `TenturaAvatarStack` | |
| Search | `TenturaSearchField` | |
| Send form | `_UncoveredRecipientsSheet`, moved to its own file | keep both it and a new form |
| Path | `ForwardsGraphScreen` | draw a new graph |
| Chain source | `ForwardCase.fetchForwardGraph` | add a query |
| Phantom send | `PhantomActions.forwardRequest` | add a mutation |

## Other hosts of the picker

`ForwardRecipientPicker` also serves the new Request step (`recipients_tab.dart`), the Post composer (`post_create_screen.dart`) and «Whom to invite» (`post_bud_invite_step.dart`).

| | Request route | New Request step | Post | Post bud invite |
|---|---|---|---|---|
| Invite row | yes | yes | yes | no |
| Search always visible, tag filter | yes | yes | yes | search only |
| Chain row and badges | yes | no chain yet | yes | no |
| «Can help» | yes | yes, from the draft text | no | no |
| Send form | sheet or panel | host's own send button | existing note rules | host's own |
| Phantoms in the list | yes | no, the Request is not live | no | no |

`ForwardTagPicker` is also used by the graph composer (`constellation_composer_sheet.dart`), where a tag still selects people. Keep that mode until Field R4 removes the composer.

Opening Forward from a tag (`initialTagIds`) turns that tag's filter on and selects its members, as today.

## Units

One landing each, in this order. Each keeps the app shippable.

**F1. Remove the desktop hover card.** Can ship before everything else. Delete `forward_recipient_picker_hover_card.dart` and its use. Its content is already reachable by opening the details sheet. Causes, for the record: the overlay child has no size, so it fills the window, and `_hoverDepth` grows on every pointer move but falls once.
*Accept:* with a mouse at 1440x900, resting on a name shows no overlay, and the list scrolls and the row selects.

**F2. Row and person card.** The row described above, no reserved slots, avatar opens the card. Remove capability matches from the row and the card, and the reasons button.
*Accept:* RU at 375x667, text scale 1: rows with a one-line caption are 56 dp, the longest fixture name is not covered by a control. Avatar tap opens the card and does not select. At text scale 2 rows grow and nothing is clipped.

**F3. Search and tags.** Search always visible on every host. Tag filter in `ForwardState`, separate from selection. Dropdown on compact width, cloud on wide. Filter bar.
*Accept:* two tags show the union; closing the filter keeps the selection; «Select all» never selects someone in the chain or unavailable; Back closes the menu before leaving the screen.

**F4. List order, invite row, chain row.** Replace `ForwardInviteBar`, `ForwardScopeLinks` and the pinned tabs. Remove `ForwardBandStrip` from the screen (its server code is retired by the Statements X beads). Until Statements lands «Can help» holds lineage suggestions only and is absent when there are none. Badges and the chain view use the involvement the client already loads.
*Accept:* the invite row is first in all five states listed in decision 1; with nobody found it reads «Invite: {query}»; no connections hides search and tags; the chain row count equals the rows it opens.

**F5. Who forwarded, and the path.** Load the forward graph after the list, without blocking it. `beaconForwardGraph` gives everyone who sent or received the Request the whole tree. Other viewers get only the chains to helpers, and blocked people are hidden, so the caption falls back to «In the chain» with no name. Read state comes from `myForwardedRecipients`. «Show path» opens `ForwardsGraphScreen`.
*Accept:* a graph error or a hidden sender leaves a plain «In the chain» and a working list; a live forward updates the row.

**F6. Send form.** Sheet on compact, side panel on wide. Moves here: personal and shared notes, the pre-approval checkbox, the visibility note. Removes: `helpTagVisibilityNotice` on this screen, the reasons sheet, the composer note toggle. The mutation stops sending reasons from this screen.
*Accept:* closing the form sends nothing and keeps notes and selection; the wire payload holds exactly the listed recipients with their notes; the checkbox appears only when `canPreapprove`.

**F7. People without an account in the list.** The viewer's own phantoms join «Your connections» and the tag filter, with a dashed avatar. Replaces «Choose from my entries». Send forwards to accounts first, then calls `PhantomActions.forwardRequest` once per phantom and lists the links to hand over. The server mutation `beaconForwardToPhantom` already takes `preapprove`; the client port does not pass it yet, so add the argument there. Who already has a pending forward is readable through `ForwardRepository.fetchTrailDetails` (`PlaceholderForward`), and such a person shows as «In the chain · from you» and cannot be selected again.
*Accept:* two accounts and two phantoms in one send give one forward and two links; if one phantom fails, the others keep their links and only the failed one stays selected for retry.
No server change is expected in F1-F7. A unit that turns out to need one stops and reports it.

**Then Statements U11 and U12** (`tentura-g1sp1.44`, `.48`, server side `.28`) fill «Can help», the search matches and the card's statement on this layout. Their beads carry an amendment.

## Order against other work

- F1-F7 land before U11. If U11 starts first, it must build on this layout, not on the band and tabs.
- The tag checklist from F3 lands before Field R4 r12, or r12 creates it in the same shared place.
- `tentura-zqoic.18` (Forward on small screens) is covered by F2 and F6 for the route, except 667x375 in «Whom to invite». Re-check it after F6.

## Checks for every unit

Follow AGENTS.md. Each behaviour needs a test that fails without the change, and at least one test per unit runs transport response, mapper, repository, cubit, widget. Phone checks use 375x667 RU. Existing tests that assert the removed bars, tabs and reasons move to the new behaviour in the same unit. Browser checks run together before release at 375x667 and 1440x900, with dozens of people, ten tags and phantoms.

## Not in this plan

Ranking itself, statement storage and visibility (Statements), changes to who may forward to whom, `PersonForwardScreen`.
