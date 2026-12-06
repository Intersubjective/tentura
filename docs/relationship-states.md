# Relationship states (user-facing)

Tentura uses a **directed trust relation** between people:

- **You trust them**: you have set trust toward this person (one-way).
- **They trust you**: they have set trust toward you (one-way).
- **Mutual trust**: you trust each other (two one-way links).
- **No trust relation**: neither direction is set.

## What the action does

On a profile, **“Trust this user”** means:

- **Confirmation**: not required (it applies immediately).
- **Direction**: one-way (you → them).
- **Notification**: not sent by this action.

## How to read the reciprocity label

Profile screens and person cards show a small trust label:

- **Mutual**: you trust each other.
- **One-way out**: you trust them.
- **One-way in**: they trust you.
- **None**: no trust relation.

## What changes after trusting someone

Trust can affect:

- **Network surfaces**: the person appears in your “friends/network” views (one-way relationship on your side).
- **Mutual trust**: a person only counts as “mutual trust” when both directions exist.
- **Forwarding suggestions**: Tentura uses your trust graph when suggesting who might help on a forwarded request. Mutual trust is a stronger routing signal than one-way trust.

Trust contributes to visibility. To read a Request, you need an access path such as a forward, an active help offer, discussion admission, or discovery. See the [content-read matrix](beacon-visibility-matrix.md#content-read-predicate).

## After a relationship-forming invite accept

A People invite that creates a connection (new signup or existing-account friendship) puts the person on **People** as **name → canonical public line → trust**. A private nickname never hides their public name/`@handle` on People or the other-person profile. The invite-accepted Updates card uses the local nickname as title when set, the same canonical second line, and a body that says whether they created an account or already had one. Beacon-only invite accepts do not emit that Updates card. See [`plans/issue-97-invite-identity-plan.md`](plans/issue-97-invite-identity-plan.md).

## Icons & graph legend

### Who can see each other

Trust visibility is symmetric and uses the global trust context. Both directions must hold.

```text
(viewer trusts subject OR viewer → subject MR > 0)
AND (subject trusts viewer OR subject → viewer MR > 0)
```

The **co-participant bond** also lets two members of the same open-family or `reviewOpen` Request see each other. It lasts until the Request leaves that window or either person's membership ends. Post membership does not create a bond. Blocks override all reach paths.

Reach lets people forward or send a Request to each other and see each other on the Field. Discoverable Requests can be read through trust visibility only, never through the bond.

### Where reach is shown

Short reach text appears in forward picker and People rows. Long reach text appears on the profile and graph/Field person panel with a `link` or `link_off` icon. Forward picker text shares a line with other routing information, and People rows show the outgoing-only case among people you trust.

The eye, mutual-trust mark, and rating arcs appear only on the rating screen. No reach or trust glyph appears on avatars in chat, the Request People tab, help offers, facepiles, My Work, Updates, graph nodes, or off-rating legends.

The Field keeps its trust disc on map nodes. A `contactOnly` node uses the “you trust them” style, since the outgoing trust link is known. The person panel explains reach using the loaded profile.

### Graph edge colors (mode-dependent)

**Trust graph** (undirected lines): gold touches you; blue other positive links; red negative. Lines show neighborhood hops, not vote direction.

**Forwards graph** (arrows sender → recipient): gold includes you; blue other forwards. Tertiary ring = active help offerer.

**Invite genealogy** (arrows inviter → invitee): gold your branch; green their branch; blue shared trunk. Count badge = unloaded invitees.

Open the in-graph **Legend** control on any graph screen for the full list.

## Blocking (separate from trust)

A person may be **hidden by a block**: from the blocker's perspective, a blocked person disappears from feeds, the trust graph, search, invite genealogy, and mutual-friends views. This is independent of and layered on top of the trust-relation states above. See [`features/user-block.md`](features/user-block.md) for full detail.
