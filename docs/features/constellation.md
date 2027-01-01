# Constellation — product spec (as shipped)

User-facing behavior of **Constellation**: an ego-centred map (and accessible text alternative) of the **discoverable field of active requests** among mutually visible peers, with a personal arrangement of pinned people and requests. Internal wire name: `constellationField`. For architecture and algorithm contracts, see [`../plans/constellation-edge-semantics.md`](../plans/constellation-edge-semantics.md). For product direction, see [`../Tentura_current_status_quo.md`](../Tentura_current_status_quo.md).

## What Constellation is

Constellation answers: *"What is happening among my trusted connections, and how can I help?"* without requiring someone to forward a request to me first.

It is **not** a feed, ranking surface, or recommendation engine. It is an interactive map of current opportunities, loaded when opened and refreshed lazily while visible.

| Surface | Meaning | Push/pull |
|---------|---------|-----------|
| **Inbox** | Requests explicitly forwarded to me, plus attention receipts (Receipts tab) | Push — someone chose me |
| **Constellation** | Requests I can discover in my relational field | Pull — I am looking |
| **My Work** | Requests I authored or offered help on | Pull on my responsibility |

A request can appear in Constellation **and** already be held (authored, offered on, forwarded, or joined as a participant). Field membership and held state are independent (D16).

Alongside the automatic field, each account can pin a person or a request at a chosen map position. Pins are private presentation choices: they do not change discoverability, permissions, discussion admission, or anyone else's Constellation.

### People tags and Field membership (phase 1)

Client **7.54.0** enables private people tags and Field membership V2. Mutually
visible people (**V**), shared-Request bond peers (**B**) and temporary Request
forwarding peers (**T**) can appear without a Request satellite of their own.
This supersedes **D9**: people no longer need to author an active discoverable
Request or lie on a path to an author to remain on the Field. Existing contact
and pin rules still apply. Blocks exclude automatic people in either direction;
a person you pinned and then blocked stays marked **Blocked**. Someone who
blocked you stays hidden.

When categories overlap, presence follows `visible > bond > temporary >
contactOnly > pinnedOnly`. Bond presence shows shared Request context; temporary
presence ends when its qualifying Request/forward relationship ends. This does
not expose the temporary author's other Requests.

Own tags, glyphs and memberships are private to their owner and sync across that
account's sessions. **People tags** manages own and automatic tags; person panels
and profiles show them, and **Add to tag…** edits own-tag membership. The Field's
tag row filters a lens, node glyphs identify own tags, and tag chips help select
eligible forwarding or compose recipients. Automatic tags describe existing
relationships; hiding one from filters preserves it in person panels.

The server peer cap is **400**. Phase 1 used a client render cap of **120**;
client **7.56.0** raises it to **400** with semantic zoom (phase 3), retaining
reserved pins and contacts and prioritising own-tagged people, direct contacts,
bond/temporary peers, then trust depth and id. Performance measurements are
deferred by the
[owner's release decision](../plans/people-tags-implementation-journal.md).

### Online status

A soft green halo on the map means a person is online. The same **Online**
status appears in their Text view row and under their name in the open person
panel. It disappears when they go offline; the Field shows neither an offline
label nor a last-seen time.

The Field sends one watch for its mapped contacts, mutual-trust peers and bond
peers, including indirect bond peers. The server decides whose status it may
return. The watch excludes the viewer, temporary and account-less people, and
people not on the map. The client replaces the watch only when that set changes
and drops it while the Field is hidden.

### Semantic zoom (phase 3)

Client **7.56.0** enables one shared zoom level across the map and overlay:
**close** at scale ≥ 0.85, **district** at 0.45 ≤ scale < 0.85, and **overview**
below 0.45. Close shows full detail; district uses initials, tag rings and a
label budget; overview uses person dots without individual labels or Request
chips, with cluster counts and bundled edges. The former 0.3 bare cutoff is
removed. Zooming in and out settles to the same level at the same scale.

Community placement, the minimap, selection and cluster dragging, and private
tag magnets are available with this release. These are presentation and
arrangement controls; they do not grant visibility or permissions.

## Approved Post + composer amendment (A3–A7)

These are contracts from the [Post + Constellation plan](../plans/post-and-constellation-composer-plan.md), not a statement of release completion. A **Post** is addressed, never discoverable; only Posts readable through existing authorization may appear in the personal field.

- **Membership webs (A3):** only the selected Post or Request draws object-to-person edges for **forwarded to** and **inside**, in two distinct colours. Endpoints must already be placed on ego's map; everyone else collapses into **+N**, without identities or new nodes. D6 mutual visibility remains unchanged; Request forwarded-to webs require involvement-read permission. The forward chain stays on the forward-graph screen.
- **Composer view (A4):** creation switches the map to all addressable people returned by the forwarding eligibility API, including people absent from the normal field; existing Posts and Requests are hidden. The ordinary field and saved pins are retained and restored when composition ends. The «person +» button toggles manual recipient selection: a person tap adds or removes them only in this mode. Selected recipients have draft-to-person webs. Legend, filters, map/text switch and the creation menu are hidden while composing. Opening the full Post/Request create screen retains the map session; closing it restores the draft, manual selection and webs, including recipient changes made in the full screen. Successful publication or cancelling composition ends the session. A canvas secondary tap, long press or toolbar button opens creation at the chosen point. All Post creation entries obey `kPostsEnabled`.
- **Recipient selection:** a Post or Request starts with no recipients. Selection is explicit: add or remove people individually on the map or in the list, or pick tags. Each tag contributes a frozen snapshot of its eligible members at pick time. Removing a tag keeps manual picks and contributions from other tags. Removing a person (including via their chip) excludes them across tag picks and eligibility refreshes until you deliberately re-add them. Only currently eligible people are selected; newly eligible members do not join an already picked tag.
- **Session draft (A6):** drag the draft itself to move it. Moving a person or the draft, zooming and resizing never change recipients. Person moves are temporary: cancelling or publishing restores their previous positions without saving pins. Publication does not place the new item at the draft point. Drag the published Post or Request afterwards to place it manually.
- **Post preview and refresh:** tapping a Post shows its excerpt, author, open and pin controls. The field reloads after returning from Post/Request creation or viewing, and on realtime beacon, forwarding, participant, room-message and room-seen changes or reconnect catch-up. Bursts are coalesced.
- **Post presence (A5):** `expires_at` ends the active window, at most 72 hours from publication; the Post fades over the final 24 hours and then leaves the active field. Chat activity does not extend its lifetime. History remains; pinned Posts retain their anchor. Recency controls presence only, never ranking, sort order, people geometry, or Request prominence.
- **No membership bond (A7):** being in a Post does not create `person_bond`, forwarding eligibility, or shared-context visibility.

## Home navigation

Bottom navigation (default tab: **My Work**):

| Tab | Role |
|-----|------|
| **My Work** | Requests I authored and/or offered help on |
| **Inbox** | Forwarded to me — Needs me (shown as "Waiting on you" / «Нужен ваш ответ»), Watching (shown as "Following"), Receipts |
| **Constellation** | Discoverable field map / text view |
| **Friends** | Network / forward targets |
| **Profile** | Account, statements, settings |

Constellation occupies the slot formerly used by **Updates** (D17). Updates history lives under Inbox → **Receipts**. The Constellation nav item carries **no badge or unread count** (§9.2).

**My Work** empty state includes a prominent **Find ways to help** entry to Constellation (UX7).

## Discoverability (author control)

Active, published requests are **discoverable by default** to everyone mutually visible with the author. The author may opt out per request via **Let people find this request** on create/edit (**Info** tab → Details card). Authors change discoverability on published requests through **edit mode** today — there is no inline toggle on the published request view screen yet (see Limitations).

Discoverability widens the shared content read wall (`beacon_can_read_content`, m0162). Discovery grants the same content reads and operation eligibility as a forward recipient, but **does not** grant involvement visibility or discussion admission.

Migrations: **m0160** (`is_discoverable`), **m0161** (symmetric visibility), **m0162** (read wall), **m0163** (trust edges), **m0163a** (visibility cache).

## Map surface

### Layout

- **Ego** sits at the centre; **people** occupy concentric rings outward by path depth.
- Each person's **active discoverable requests** hang off them as satellite nodes.
- **Pinned people and requests** retain the viewer's chosen positions across sessions and devices. Pinning a person does not pin or move that person's requests; each request has its own pin.
- **Residual ring:** mutually visible peers with no drawable path within the hop cap still appear on an outer ring with their requests — tappable, but without a drawn explanation path (D3).
- **Forward chains are never drawn for discovery** (D5). The Field does not show relay provenance while you browse discoverable requests; a forwarded request still belongs in Inbox for push semantics. The membership-web exception below only draws **to/from** people already placed for that Post or Request — not a full relay tree. **Exception (#774):** participants in a Request’s forward chain can open **«Show on Field»** from Updates, closure copy, or the Request preview; the client then draws that Request’s **full forward tree** on demand (help-path edges emphasized, rest of the map dimmed like the trust-chain highlight). Nothing is discoverable from that tree and it is not shown unless explicitly requested.

### Edge vocabulary (legend)

| Legend label | Meaning |
|--------------|---------|
| **Direct connection** | Tier-1 explicit-trust path segment (`vote_user`, amount > 0) |
| **Indirect connection** | Tier-2 derived-trust fallback segment (dashed; unlabelled evidence — D1a) |
| **Request link** | Attachment from author to their request satellite |
| **Wider network reach** | Residual-ring stub — peer is visible, path not drawn (dashed) |

Tier-2 edges are visually distinct and carry **no label** about what evidence produced them.

### Interaction

- Tap a **request** → preview sheet (need, timing, coverage, connection copy, held-state actions).
- Tap a **person** → person panel with their discoverable requests (expand/collapse per person).
- **Filter bar** above the map: location presence, timing, include-unspecified toggle.
- **Overflow groups** per author when label budget hides satellites (`+N more`); an expanded author's group becomes a **"Show fewer"** control so expansion is reversible from the map itself.
- **Snapshot bar:** load timestamp, Map/Text switch, refresh control.
- **Camera recovery:** "Show whole field" fits every currently placed node into view (never above scale 1.0); "Center view" recentres on the viewer at scale 1.0. Neither moves pins, filters, selection, or expansion state. Opening the Field, changing filters, expanding/collapsing an author, and switching Map/Text never move the camera on their own.
- **Pin controls:** dropping an unpinned person or request pins it immediately at the drop coordinate. Moving an already pinned target saves its final position on drop; unpin removes only that account's placement and re-layouts that node into the automatic layer.
- **Continuous interaction:** dragging, panning, selecting, and opening previews remain available while placement writes and field refreshes run. An active drag keeps its grabbed geometry until release; arriving data is reconciled without taking over the gesture.
- **Arrange:** opens the arrangement menu, including before anything is pinned; see Arrangement below.
- **Placement recovery:** a dropped placement appears immediately and is sent in the background. A failed write leaves the node where it was dropped with a **not saved** marker and **Retry** / **Discard my move** actions. Transport retries reuse the operation identity; refresh does not erase local intent. Discarding a write with an unknown outcome reconciles that outcome before restoring the prior placement, without overwriting a newer placement from another session.
- **Slow acknowledgement:** after 15 seconds without acknowledgement, a non-blocking notice explains that the displayed change is still unconfirmed and retries continue. The map remains interactive. Acknowledgement confirms the write without waiting for a fresh field read.
- Actions revalidate current permissions and request state before offer/forward submission (UX8); stale snapshot shows recovery copy and refresh.

### Adding and inviting people

Choose **+ Person** from the Field’s creation menu or select the **Add person** icon in People. Enter a name, optionally add an avatar, tags or a note, then select **Add to map**. When you start from People, the Field positions the new person automatically. For bulk entry, choose **Import from contacts…** below the save button.

Once saved, the same sheet lets you edit the invitation text and send or copy a link. The link works for someone with an existing Tentura account too. Choose **Not now** to keep the person on your map and invite them later from their card.

When nobody else on the Field has joined Tentura, the banner offers **Add person**. If you have already added people to your map, **Invite those who aren’t here yet** opens the **Not on Tentura yet** section in People, where you can invite them individually.

### Arrangement

The phase-2 arrangement controls ship in client **7.52.0** (`kFieldArrangeV2Enabled = true`).
**Arrange** replaces the separate Rearrange and Reset buttons.

- **Undo / Redo** reverse arrangement actions during the current Field session, with up to 50 history entries. A new action clears Redo. Desktop shortcuts are **Ctrl/Cmd+Z** and **Ctrl/Cmd+Shift+Z**.
- **Tidy up** resolves overlaps among unpinned people while preserving their rings and angular order. Its offsets persist locally on the device across data refreshes; they do not become pins. Move trails show the changes, and the result offers Undo.
- **Rearrange** re-lays out free nodes while preserving pins. **Rearrange everyone, including pinned** first previews the moves; Cancel writes nothing, while Apply saves history and updates the pinned positions as one undoable action. Free people remain unpinned.
- **Save as favourite / Restore favourite / Layout history** keep an account-owned favourite and the latest 20 history snapshots across devices. History offers a preview before **Restore this**. Bulk changes save the current layout first, after pending placement writes finish; manual drags save history at most once every ten minutes. Restoring clears local layout hints and Tidy offsets so the saved placement is reproduced.
- **Reset positions** immediately clears pins without a confirmation dialog and saves the previous layout atomically. **Undo** restores it (#251).
- While dragging, the nearest ring is highlighted with a trust-step caption. Camera recovery remains independent of arrangement.

When people tags are enabled as well, **Open tag view** provides a separate automatic layout for own or automatic tags. Other people can be hidden, shown as dots (the default), or shown as usual. Tag view offers search and forwarding, hides Arrange, and never pins on drag. Leaving restores the main Field's positions and camera. Reduced motion makes entry and exit instant.

### Pinned placement and request state

Pins belong to the viewing account and describe a stable personal map. They may overlap; the most recently stored placement is drawn and tapped on top. This overlap allowance is for pins only — automatic placement keeps every unpinned node's readable footprint (body, label, badges) clear of avoidable overlap with other placed nodes, including its own author. A pin is not a saved request: **Favorites** and Constellation pins are independent actions.

Pinned Requests retain their saved placement. Readable wrapping-up, closed, cancelled and author-owned unpublished Requests keep their content and state mark. An inaccessible, deleted or non-author unpublished Request stays as a content-free placeholder with a lock/state mark, an explanation and **Unpin** only; it cannot open the Request or its Chat and is not listed as content in Text view. A Request by someone you blocked is a **Blocked** placeholder; someone who blocked you and their Requests stay hidden. Access restored on a later read restores the full record at the same pin. A pinned person who loses friendship or MeritRank visibility stays with name and avatar but no path, stub or extra Requests; your own block marks them **Blocked**, while their block hides them. Deleted targets retain a placeholder until you unpin.

Request state is visible in both Map and Text views. The legend pairs each state with text and a non-colour marker: Open, Needs more help, Enough help, Wrapping up, and Closed. The pin glyph identifies placement only; it does not imply participation or priority.

### Filters (UX4)

- **Location** — filters on requests that **establish presence** via location fields (lat/long or address label). A request **without** location data is *unspecified*, never treated as "remote."
- **Happening** — event (start set), deadline (end only), undated, or within-N-days variants where schedule data exists.
- **Active in the last** — client-side filter on last activity (Any, 7, 30, or 90 days). Pinned requests stay visible when filtered out.
- **Include requests without a date** — whether undated requests pass a "within N days" timing filter. Location has its own *Unspecified* chip.
- **Show closed** — includes readable wrapping-up and closed requests; it does not include cancelled requests.
- **Only Requests I participated in** — includes requests the viewer authored, currently or historically participated in, or has a valid pending help offer for. A forward by itself does not count; a declined offer without participation does not count.

Filters preserve person pins and stored request pins. A request filter can hide a pinned request without deleting its placement; the controls report how many pinned requests are currently hidden and offer a clear-filter action. Map and Text views expose the same eligible request ids for each filter state.

There is **no effort filter** — effort is not a reliable authorized field in v1.

### Density (UX5)

Label budget scales with viewport area and a dimensionless text-scale ratio (not a font size), and is applied consistently to every composition — the first load and every later recompose (filter change, expand/collapse, tab reselect) use the same budget. When the budget is exceeded, requests group under per-author overflow controls. Field-level notices explain peer cap, request cap, and client render cap when truncation applies.

Labels, overflow chips, and the pin/status badges render as a screen-space overlay layer above the camera-transformed graph, so they stay at their configured size (and text stays legible) regardless of camera zoom. Pin and status badges sit at the node's top corners and never cover its label.

### Positional stability (narrowed A3)

Within the **same sector** (same parent branch), person positions are stable across filter changes. Stability is **vacuous at depth 1** (direct peers). Peers in the **residual ring** outside a sector's subtree may shift when filters change. Requests that change **holder status** (e.g. newly held) may move between author satellites and ego's centre.

## Text view (UX6)

Accessible alternative using the **same snapshot, filters, pins, and request set** as the map — not a ranked list or infinite scroll. Plain-list mode (when peer cap truncates paths) suppresses per-request connection copy in text view only; the map still shows path notices with a link to switch views. Text rows expose pin state and lifecycle state in their accessible labels.

Keyboard and screen-reader users can complete the same filter, selection, preview, and view-mode tasks as on the map.

## Freshness (D15, UX8)

- Field loads on open. Discovery and trust-change hints mark it for a lazy refresh on a five-minute cadence while visible; bursts are coalesced. Relevant request, forwarding, participation and discussion hints can refresh sooner. Hidden screens do not fetch in response to hints. Reconnect catch-up reconciles the account’s state.
- Private anchor changes refresh the viewer's anchor projection so their own open Constellation sessions converge. Acknowledged local writes suppress already-covered echoes; pending local placement survives refresh. Anchor notifications carry no newly authorized request or person data.
- Snapshot timestamp is shown; user may refresh manually.
- Before offer/forward, client preflights involvement and server validates `expectedOfferKind` inside the mutation transaction.
- Coverage changes after snapshot (e.g. enoughHelp) prompt backup choice — never silent conversion.

## Social meaning (UX3)

- **Connection** (path or residual visibility) ≠ **referral** (someone forwarded to you) ≠ **participation** (you offered, were admitted, or forwarded).
- Preview copy states when a connection is **not a referral**.
- Unauthorized involvement never appears in discovery payloads or previews; discussion content never leaks as discovery context.

## UX acceptance fixtures (UX9 — overseer)

The following fixture shapes are **constructible** on a local dev stack (Postgres + MeritRank + server + client) using the patterns in `packages/server/test/data/repository/constellation_field_repository_pg_test.dart` and QA API routes. This documents readiness for the overseer's task-based study — **no study results are recorded here.**

| Fixture element | How to construct |
|-----------------|------------------|
| **Explicit connection** | Reciprocal `vote_user` trust between ego and peer; tier-1 path draws on map |
| **Inferred connection** | Mutual visibility via MeritRank only (one-way explicit trust + MR reverse); tier-2 dashed segment or residual ring |
| **Genuine referral** | Separate `beacon_forward_edge` to ego — item appears in **Inbox**, not drawn as Constellation path |
| **Pending helper** | Ego has `beacon_help_offer` status pending on a discoverable request |
| **Acknowledged helper** | Author responded `useful` / `needCoordination`; held state `participant` or `offered` |
| **Unknown effort/timing** | Published request with null schedule fields and no effort metadata |
| **enoughHelp request** | `beacon.status = 8`; de-emphasised label; backup offer kind on new offers |
| **Dense field** | Many reciprocal-trust peers each with discoverable requests (pg test uses capped fixtures; local QA can scale via scripted user/beacon creation) |
| **Compact / large layouts** | Resize browser viewport below/above 600px width; text scale via OS/browser settings |
| **Text view** | Map/Text switch in snapshot chrome — same data, filter parity |

**Study task (overseer only):** *"Find something you could help with, explain your connection to its author, and describe what happens if you offer."* Plus stale-request recovery and keyboard/screen-reader operation. Record completion time, taps, mistaken endorsement assumptions, and offer-vs-admission understanding — do **not** treat clicks or browsing duration alone as success.

## Limitations (v1)

Shipped behavior deliberately excludes or narrows the following. Do not "fix" these without a new architecture decision.

1. **No effort filter** — effort is not an authorized, reliable field for filtering.
2. **No third-party participation statements** — previews show the viewer's own held state only; other helpers' involvement is not disclosed in discovery payloads.
3. **Actions outlive discoverability (R7)** — help offers, forwards, invites, and forks taken while a request was discoverable remain valid after the author opts out.
4. **Already-served media is not revocable (R8)** — tightening discoverability does not invalidate URLs already served under prior read access.
5. **Positional stability narrowed (§0.4 / A3)** — four explicit narrowings: sector containment only; vacuous at depth 1; residual ring peers outside a sector may shift; requests changing holder status may move between ego centre and author satellites.
6. **Symmetric-visibility residual gap (§0.1 / N1)** — field membership is a **subset** of wall-readable, never a superset. A peer whose MeritRank walk reaches ego but who is not enumerable from ego's candidate list without an unbounded scan may have readable requests that do not appear in the field. Display gap only — not an authorization leak.
7. **Stage-2 reachability cost (`ALG-STAGE2`)** — a holder whose only route needs a tier-2 (`T`) node at a ring other than its explicit-trust depth-1 falls to the **residual ring** although a path exists, because one person is never drawn at two rings.
8. **No remote filter** — location fields establish **presence** only; absence of location means *unspecified*, never "remote."
9. **Discoverability toggle on view screen** — authors reach the control via create/edit (`BeaconCreateRoute(editId:)`); published request view does not mount `BeaconDiscoverabilityControl` yet. Reusable widget exists for a future mount.

**Follow-ups (deferred, not narrowed contracts):** general edge-detour routing (labels moved to an opaque screen-space layer instead, so edges never show through label text — automatic placement still prefers candidates whose attachment line does not cross another body, but full rerouting around obstacles is out of scope for this pass).

## Related docs

- Architecture: [`../plans/constellation-edge-semantics.md`](../plans/constellation-edge-semantics.md)
- Implementation evidence: [`../plans/constellation-implementation-journal.md`](../plans/constellation-implementation-journal.md)
- Visibility matrix: [`../beacon-visibility-matrix.md`](../beacon-visibility-matrix.md)

- Interactive architecture (#235): [`../plans/issue-235-constellation-interactive-architecture.md`](../plans/issue-235-constellation-interactive-architecture.md)
- Interactive acceptance evidence and remaining device checks: [`../plans/issue-235-constellation-interactive-journal.md`](../plans/issue-235-constellation-interactive-journal.md)

## Personal Field exclusions

`fieldHide(targetKind, targetId, duration)` hides a readable Request (0), Post
(1) or person (2) for the caller only. A Request cannot be hidden by its author
or a current room participant (role 1 or room access 3). A pending offer or a
past admission alone does not prevent hiding. `personFieldItems` reports this
permission as `canHide`, even for items outside the Field snapshot. Readable
Posts, including the viewer's own, and people have no hide term.

For Requests, `DAY` lasts 24 hours, `WEEK` lasts 168 hours, and `FOREVER`
(the default) has no expiry. `fieldHiddenItems` reports `hiddenAt` and the
nullable `expiresAt`; the latter is distinct from a Post's content expiry.
At or after `expiresAt` by server time, reads ignore the hide without deleting
it. Repeating an effective hide preserves both timestamps even if a different
term is supplied. `fieldUnhide` always removes the caller's own hide, even
after expiry, admission or loss of read access. Both writes are idempotent.

An effective hide wins over a pin and applies to ordinary and pinned Field
reads, including targeted Request refreshes. It does not change read permission,
write a For-you inbox row, or notify the author.

A hide stops being effective when a newer event is addressed to that viewer on
the item: a new uncancelled forward to them, the author's acceptance or decline of their
help offer, or admission to the discussion or Post room. Ordinary chat and
updates to the offer do not restore an item. This is computed from the existing
event timestamps on read; event mutations do not write hide rows. Hiding an
item again after it returned starts a new hide.

`fieldHiddenItems(cursor)` returns the caller's still-effective, readable hides,
newest first, with target kind/id, title (Post root text), author id and hide
time. The optional ISO timestamp cursor restricts results to hides older than
that time; results are not truncated, so equal-time hides are returned together.
Requests rejected in For you (`inbox_item.status = 2`) are also absent from the
Field, including its pinned projection. Field hiding never changes that stance.
