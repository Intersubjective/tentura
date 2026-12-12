# Field before the redesign · Chrome walkthrough

**The hardest part of Field is keeping track of what a tap will change.** A chip can remove objects, dim them or switch to another layout. A tap on a person opens a mixture of profile settings, notes and content. Finishing an arrangement can reveal more arrangement tools. The first design decision should be which task the user is doing at each step.

This is an expert walkthrough of the current application. Priorities are hypotheses to test with people. No user study or task-time measurements were conducted.

## Scope and evidence

Local 7.87.3 at `f6f04d99a`, Russian Chrome, Playwright and Chrome DevTools Protocol, Flutter debug. The Field and graph sources matched `ec18c2198`. Main windows were 1440×900 with a mouse and 375×667 with touch emulation, DPR 1 and page scale 1. The browser was refreshed after viewport configuration. Additional QA accounts supplied an empty network, an existing help offer, a forwarded Request and a Post. The walkthrough screenshots show the original UI. The separate `concept/` directory illustrates the proposal. [Desktop](d-start.png) · [Phone](m-mobileFit.png).

The [B2 theme](https://github.com/Intersubjective/tentura/issues/1392), [shared components](https://github.com/Intersubjective/tentura/issues/1399) and [Field restyle](https://github.com/Intersubjective/tentura/issues/1393) cover visual treatment. The decisions below concern navigation, information priority and what persists across transitions. Reuse the search and return behaviour planned for [People](https://github.com/Intersubjective/tentura/issues/1383).

## Four journeys to use as design tests

### 1. Find a person and see what they need

On the phone, three rows precede the map. The map begins at y=160 and the bottom navigation at y=587. The remaining 427 px also contain camera controls, group labels and sometimes the first-use hint. The hint covers the bottom Request. [Dismissing it](m-fitAfter.png) reveals the Request but leaves the start of two names outside the screen. A second Request is represented by “ещё 1”. The number could mean another person or another Request until it is expanded.

[Tap a person](m-mPerson.png) → [expand](m-mPersonFull.png) → scroll through trust, tags, and a private note → [find materials and Profile](m-peerLast.png) → [open Profile](m-profile.png). The identity and close control scroll away. Pin stays available throughout. The profile repeats much of the panel.

**Try first** — keep the name, relationship and profile link in a stable header. Show this person’s current Requests and Posts directly below. If there are none, say so and offer the most useful next action. Give access to contact management through the existing profile. Keep pin and other map-specific actions in the selected object’s menu. Use a count with a noun for a collapsed group.

### 2. Open a Request, understand the connection, return to where you were

[First stop](m-start.png) → [expanded](m-expand.png). The first stop spends room on an unspecified date while Open is below the visible panel. For another person’s Request, [Edit help offer](o-ret.png) leads to [another Edit help offer](o-edited.png). The two controls promise the same action.

[Expand the group](m-more.png) → select a Request → expand and [scroll to the avatars](m-fullScroll.png) → [People](m-throughReady.png) → [forwarding graph](m-forwardGraph.png). Returning twice left the [expanded preview over a tiny graph](m-stable.png). After dismissal the [map still showed dots](m-phoneBack.png). A recipient’s [Show on the Field](h-req.png) instead returned to the [ordinary map](h-tree2.png) twice.

**Try first** — offer Open at the first stop. Show who needs what and the most useful available detail. Omit absent values. Put the reason this object is visible in words next to the relevant connection. Distinguish opening the full forwarding graph from highlighting a path here. On return restore selection, camera, sheet position and scroll. If the object is gone, explain and return to the nearest surviving context.

### 3. Narrow the field and change perspective

[List search with tag grouping](m-listQuery.png) → [Map](m-switchMap.png) → [List](m-switchBack.png) lost the query and grouping. The desktop map search also returned a Request despite its person-specific label. [People tags](d-tags.png) showed four mutual contacts, but the [automatic tag](d-lens.png) and [focused view](d-tagView.png) both counted zero. The [filter sheet](m-mFilter.png) separately controls participation, place, date and activity.

**Try first** — give both views the same search entry and explicit result types. Keep the list’s query, grouping and scroll when switching. Use one filter entry with an active count and a visible reset. Separate “show only” from “highlight on the map”. Let people inspect matches before entering a temporary tag layout. Keep tag creation and editing out of the default filter row. Distinguish no contacts, no matches and all layers hidden.

### 4. Organise people or send something to them

[Phone arrangement](m-mobileArrange.png) → [fit](m-arrFit.png) → [select two](m-arrTaps.png) → [Done](m-settled.png). More layout tools appear **after** Done. On desktop [box selection](d-boxReal.png) leads to a [sector editor](d-sectorAngle.png) with draggable handles, angle and rotation controls. It is powerful but assumes the user knows which mode exposes it.

The [Request](d-newReq.png) and [Post](d-newPost.png) creation flows use a spatial radius to preselect people. Dragging its handle changed five recipients to zero. A contact tag then selected four. A radius change can therefore affect who receives a later send. No message was sent.

**Try first** — keep touch panning in browse mode, as intended by [#938](https://github.com/Intersubjective/tentura/issues/938). Use a single selection toolbar with named actions and a clear exit. Make sector geometry an advanced option inside arrangement. Separate changes to personal layout from choosing recipients. Let users start from an explicit list of names, opt into radius selection, review the final recipients and return without losing a draft.

#### Move two people together with a personal tag

On both [desktop](d-magnetReady.png) and [phone](m-magRemoved.png), dragging the tag straight onto the map [did nothing](m-magPlain.png). Holding first and then dragging [worked](d-magDragged.png). Dragging the new label [left it in place](d-magMove.png). Holding it opened [Remove](d-magHold.png). On the phone, even a successful drop [hid that menu beyond the right edge](m-magWait.png) until [Fit all](m-magFit.png). In local storage on the server, the saved magnet matched the personal tag. Both unpinned people moved towards it.

Keep tap for filtering. Allow dragging from the strip and moving an existing magnet. Preserve sideways scrolling in the strip. Keep an explicit menu action for people who cannot drag. When presenting the action, explain what moves, including why pinned people stay put. Automatic tags have no magnet action.

## Proposed information hierarchy to test

| State | Phone | Desktop |
| --- | --- | --- |
| Browse | One row with icons for search, view, filters and arrangement. Keep a single recovery control when the map is off-centre. Reuse the app’s creation entry where it is already present. | Keep direct access to search, Map/List and filters. Keep box selection and shortcuts. Reveal extra camera tools when needed. |
| Inspect | A short first stop with identity, relevant action and an obvious route to details. Preserve a visible strip of map when expanded. | Reserve a side panel. Keep its header stable and keep the selected node outside the panel. |
| Narrow | Open one sheet. Indicate the active scope on return and offer Clear. | Use the same filter meanings in an anchored panel. Allow quick repeated changes. |
| Arrange | Replace browse controls with selection and editing actions. Provide Undo and one exit. | Keep precise drag and keyboard actions, including a way to cancel a preview. |
| Create | Make the object type and recipients explicit. Put spatial selection behind a deliberate choice. | Keep optional map selection alongside a persistent recipient list. |

Retain the accessible List, the selected connection highlight, reversible actions and the separation between browsing and moving nodes. Remove the permanent drag lesson, duplicated profile editing, empty metadata and persistent empty filter rows from the main journey before considering new controls.

## Try the proposed structure

[Interaction proposal for PC, Mac, phones and tablets (Russian)](gestures.html) · This proposal covers three contexts including recipient selection. The standalone study below covers browsing and group arrangement only.

[Side-by-side phone walkthrough in Russian](compare.html) · Open this comparison from a checkout so the relative screenshots resolve.

Download [field.html](field.html) and open it locally in Chrome. It is a standalone Russian interaction study with six contacts, six Requests, two addressed Posts and no server calls. Refresh after changing the emulated viewport. The application still uses its existing layout.

| Browse | Inspect | Arrange |
| --- | --- | --- |
| [![Map](concept/375home.png)](concept/375home.png) | [![Person](concept/375lena.png)](concept/375lena.png) | [![Magnet](concept/375placed.png)](concept/375placed.png) |

[Desktop with the selected person beside the map](concept/1440lena.png)

The phone header is 57 px tall including its divider. Search temporarily replaces the header. Tap empty map space to hide the input and keep the query, or tap a result to inspect it directly. The view button shows the destination. The bottom navigation is a static 76 px placeholder including the divider. Desktop retains the full search field and the two labelled view choices.

| Chrome viewport | Map height | Map height with preview | Details |
| --- | --- | --- | --- |
| [320×568](concept/320home.png) | 435 px | [322 px](concept/320lena.png) | [Long Request, scrolled](concept/320scroll.png) |
| [375×667](concept/375home.png) | 534 px | [421 px](concept/375lena.png) | [Profile](concept/375pop.png) |

All eight previews fit without internal scrolling at both phone sizes. Tap a person to select them, then tap their avatar in the preview to open their profile. The avatar is also a keyboard button labelled «Открыть профиль». Try opening «Отвезти книги» and scrolling the modal. Close stays visible and returns to the preview. Verify large text, real browser toolbars and the software keyboard separately.

**Camera check.** Select any object in browse mode. On a phone it glides to the centre of the visible map above the [preview](concept/375follow.png), even when it was already visible. Desktop only pans enough to reveal an object hidden by the [side panel](concept/1024follow.png) or a map edge. The scale and relative positions stay fixed. Dismiss the preview and verify that the camera stays where you left it. Reduced motion skips the animation. Group selection keeps the map still.

1. Find Лена and open «Все запросы» → «Отвезти книги». Can you see what she needs, why it is visible and how to go back to her? On the phone the selection moves above the sheet. Desktop reserves space beside the map.
2. Filter to friends, search for “лен” and switch between List and Map. Does the result stay predictable? Clear from the filter dialog.
3. Open [filters](concept/375tagfilter.png) and choose «Друзья». Multiple tags match anyone in at least one group. The list shows matches while the [map](concept/375focused.png) keeps other people visible in the background. Use «Выбрать всех» or go straight from filters to «Выбрать на карте».
4. Add Оля and Марк with a [rectangle](concept/375marquee.png). Tap Саша twice to add and remove him. Check that the original three friends remain selected. «Рамка» switches between selecting and panning. Drag a selected avatar to move the group. «Теги» edits membership independently of layout.
5. Open «Порядок» and preview a row, [circle](concept/375circle.png), [sector](concept/320arc.png) or [grid](concept/1440grid.png). Adjust size and rotation, drag the group and try cancelling. Apply and undo. On phones the editing actions temporarily replace the bottom navigation.
6. Open a [tag menu](concept/375newmenu.png) from the polygon or label. Choose «Изменить список людей» and check the [avatars and checkboxes](concept/375members.png). Try cancelling a change and then saving it. Drag a tag label or an existing magnet [near the edge](concept/375edge.png) and hold there to move past the initial viewport. Releasing it stops the pan and reveals the handle.
7. Enter [box selection](concept/320armed.png) from the header. Check that the navigation stays visible until someone is selected. Tap empty space after a box, including inside the coloured area away from its label. The selection and group actions disappear together. Deselecting the last person or drawing an empty first rectangle also restores browsing. The next tap on a person opens their preview.

On desktop, [drag a rectangle](concept/1440marquee.png) from empty space. Hold Alt to subtract. Use Shift, Ctrl or Cmd with a click to toggle people. Pan with Space and drag or the middle mouse button. Right-click a destination to move the group. Ctrl/Cmd+Z undoes a change and Shift+Ctrl/Cmd+Z redoes it.

The study supports one magnet at a time. In tight spaces collision avoidance can distort a formation. Reload resets the demo. Test production layout, app navigation, persistence, live updates, Post editing, sending and pinch gestures in the running Flutter client.

### Try different relationships

Tap a person on the map or in List. The phone preview prioritises shared work. Desktop shows the groups in the side panel. Opening a Request from a group preserves a way back to that group and scroll offset.

| Person | Scenario | Expected result |
| --- | --- | --- |
| [Лена](concept/375allWork.png) | Two authored Requests and three as an admitted helper. You help on one of the three. | «Собрать шкаф» opens directly. All five appear exactly once, grouped as one shared, two authored and two other Requests she helps with. |
| [Оля](concept/320person3.png) | Two shared Requests with different roles and a third as a helper. | [Shared only](concept/375together.png) names the author and distinguishes helping the author from helping together. |
| [Саша](concept/320person2.png) | You help with the person's sole Request. | Show the title directly. No redundant list button. |
| [Иван](concept/320person4.png) | Two authored Requests, no shared work. | Open both from one count. No empty shared group. |

The demo counts authors and admitted helpers as participants. It skips pending offers and forwards. It highlights relevant visible satellites without drawing new participation edges. Select List for all examples, including [optional thumbnails](concept/320mediaList.png). [Лена’s Post](concept/320post0.png) has a cover and [Оля’s Post](concept/375post1.png) has none. Both are explicitly addressed to the viewer. Posts are separate from Request totals. All illustrations are embedded in the HTML.

**Implementation boundary.** [The existing person query](../../../packages/server/lib/data/repository/field_search_reader.dart#L44-L60) filters by author and readable IDs. The prototype assumes a separately authorised projection of visible participation. It must not infer a person's activities from their trust connection, expose hidden counts or widen the [Field payload](../../features/constellation.md#limitations-v1). [The visibility matrix](../../beacon-visibility-matrix.md) and [m0280](../../../packages/server/lib/data/database/migration/m0280.dart) distinguish access to involvement from discussion admission. The demo has no production permissions code.

## QA register

| Link | Finding |
| --- | --- |
| [#1549](https://github.com/Intersubjective/tentura/issues/1549) | automatic tag shows zero people despite matching people on the map |
| [#1550](https://github.com/Intersubjective/tentura/issues/1550) | «Show on the Field» drops the forward tree when invoked from an open Request preview |
| [#1551](https://github.com/Intersubjective/tentura/issues/1551) | Field web: backdrop eviction throws “Cannot dispose an image that has already been disposed” |
| [#1552](https://github.com/Intersubjective/tentura/issues/1552) | returning from the forwarding graph leaves the phone map at dot scale |
| [#1553](https://github.com/Intersubjective/tentura/issues/1553) | Map → List round trip loses the search text and group-by-tags selection |
| [#1554](https://github.com/Intersubjective/tentura/issues/1554) | Field on phones: the person preview prioritises Pin over the person’s content and profile |
| [#1555](https://github.com/Intersubjective/tentura/issues/1555) | Field on phones: Request preview has no visible Open action at the first stop |
| [#1556](https://github.com/Intersubjective/tentura/issues/1556) | «Edit help offer» opens the Request overview and requires a second Edit action |
| [#1557](https://github.com/Intersubjective/tentura/issues/1557) | Fit all still cuts off the start of names at the left edge on phones |
| [#1558](https://github.com/Intersubjective/tentura/issues/1558) | Arranging hint overlaps the collapse control for an expanded Request group |
| [#1559](https://github.com/Intersubjective/tentura/issues/1559) | Field on phones: leaving Arranging exposes extra arrangement actions for the same selection |
| [#1560](https://github.com/Intersubjective/tentura/issues/1560) | direct drag does nothing and a placed magnet cannot be moved by its label |
| [#1561](https://github.com/Intersubjective/tentura/issues/1561) | a successful drop can leave the magnet menu outside the phone screen |

The screenshots document the baseline. This branch fixes #1551, #1553, #1560 and #1561. Retested in Chrome with a full refresh. Dragging directly and relocating the same magnet worked with both mouse and touch. The saved position survived reload.

[Documentation discrepancy #1563](https://github.com/Intersubjective/tentura/issues/1563) tracks the trusted discovery rule. The documentation in this branch reflects m0280.

Keyboard focus also moved to [Skip to content behind the creation menu](d-keyTab.png) after ArrowDown and Tab. Tracked by [#1521](https://github.com/Intersubjective/tentura/issues/1521).

## Coverage and limits

- Exercised pan, wheel, pinch, fit, centre, legend, minimap visibility, group expansion, node selection, the five visibility toggles, combined filters and reset. Checked empty, grouped and ungrouped lists, missing and matching search results, tag visibility modes, and return navigation.
- Exercised the person panel, materials tabs, personal-tag dialog, profile, recipient picker, existing offer, Request and Post previews, participation and forwarding navigation. Checked [hide](d-hide.png) and [undo](d-restored.png), pin and unpin. Checked creation from the toolbar and a long press, radius changes, recipient chips and both blank draft editors.
- Exercised mouse box selection, touch selection, bulk tag picker, sector handles, clockwise and counterclockwise rotation, angle slider, cancel, layout history and rearrange preview. Did not overwrite favourites, reset saved positions or commit a bulk rearrangement.
- No invitations, publishing, changes to trust, contact imports, edits to others’ records or outgoing offers. Physical keyboards on phones, screen readers, offline recovery, live changes, dense graphs and actual user comprehension remain unverified. Touch emulation does not model an OS keyboard. Do not treat these observations as exhaustive coverage.

For the next round, ask participants to find a person’s latest Request, explain why they can see it, return from a forwarding path, and arrange two people without sending anything. Record first action, wrong turns, unexpected state changes, help needed and completion. Compare the same accounts and graph density on both surfaces.
