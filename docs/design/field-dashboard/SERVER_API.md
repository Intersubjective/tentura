# Dashboard events and results: V2 GraphQL

Send operations to `POST /api/v2/graphql` with an access JWT in the bearer
header. The authenticated account is the viewer; no field accepts a viewer or
account ID. Read marks are shared across that account's sessions. There is no
import of on-device marks.

## Snapshot

`dashboardEvents(displayedRequestIds: [String!], continuation: String)`
accepts both arguments optionally. `displayedRequestIds` may contain at most
150 Request IDs and only filters the returned badges, not event membership.
Omit `continuation` to take a fresh snapshot; pass a returned continuation to
read the next page of the same selection.

| Field | Type | Meaning |
| --- | --- | --- |
| `events` | `[ConstellationFieldEvent!]!` | Up to 150 currently readable, still-unread members, in snapshot order. |
| `totalUnread` | `Int!` | Unread members across the whole selection, not just this page. |
| `openNew` | `Int!` | Unread `newRequest` members across the selection. |
| `unreadRequestIds` | `[String!]!` | Displayed Request IDs with an unread `newRequest` in the selection. |
| `selection` | `String!` | Opaque reference to the captured membership, unchanged across pages. |
| `continuation` | `String` | Opaque next-page reference, or null on the last page. |

Each event has `key`, `type`, `beaconId`, `title`, `occurredAt`, `authorId`,
`authorName` and nullable `authorImage` (`id`, `author_id`, `hash`, `width`,
`height`, `created_at`). `occurredAt` is the stored instant in ISO 8601 UTC
(ending in `Z`). The wire types are exactly:

- `newRequest`: time of publication. A readable open or needs-more-help
  Request is new regardless of age while the viewer may offer help and has
  not marked the event read. Their own Requests and ones they have already
  offered to help with are not joinable.
- `closure` and `enoughHelp`: time of the lifecycle transition. Only these
  types use the seven-day lookback from the account's first Dashboard login.

Selections and their continuations expire after 30 minutes. New arrivals
never enter an existing selection. Revoked or no-longer-eligible events are
omitted even when resuming a page or explicitly requesting their badges.
The original `constellationFieldEvents` query is unchanged and ignores
Dashboard read marks.

## Together results

`dashboardResults(limit: Int, continuation: String)` returns `results` and a
nullable opaque `continuation`. Omit the cursor for the first page. The default
limit is 20 (range 1–50); pass 2 for the preview. Order is `closedAt` descending,
then `beaconId` ascending. Unlike the event snapshot, this is a live list with
no age or unread filter. Every page rechecks Request access (including the
author's), effective Field hides and inbox rejections.

Only published Requests currently closed with success confirmed on the final
attempt and at least one accepted helper qualify. Each result contains
`beaconId`, the stored `title`, `closedAt` (latest transition into Closed,
including review finalization, ISO 8601 UTC ending in `Z`), `authorId`,
`authorName`, nullable `authorImage` as above, and `helpers`.

`helpers` contains `total`, `people` (first three in ascending user ID order)
and a nullable `continuation`. Only permitted, nonblank names count, so a
result can have zero visible helpers. Each person has `id`, `displayName`
and nullable `avatarImageId`.

`dashboardResultHelpers(beaconId: String!, continuation: String!)` resumes
that roster with at most 50 `people` and a nullable `continuation`. Request
and helper visibility are checked again. Both queries return null for the
last continuation. Malformed cursors give `1001`; unknown or inaccessible
results give the same `1002` without roster data.

## Read commands

| Mutation and arguments | Effect |
| --- | --- |
| `dashboardEventRead(eventKey: String!, operationId: String!)` | Read one currently eligible event. An unknown or no-longer-accessible key is a successful no-op. |
| `dashboardRequestOpen(beaconId: String!, selection: String!, operationId: String!)` | Read currently eligible events for that Request in the selection. |
| `dashboardEventsReadAll(selection: String!, operationId: String!)` | Read all currently eligible members of the selection, including unloaded pages, but not arrivals since capture. |
| `dashboardReadUndo(receipt: String!, operationId: String!)` | Undo still-eligible marks made by the operation, unless a subsequent explicit read protected them. |

Each mutation returns `receipt: String!` and `revision: Int!`. A change to
read membership advances the account's revision by one; a no-op leaves it
unchanged. Retrying with the same account and `operationId` returns the
original receipt and revision. Undo receipts are valid for 30 minutes, or
until the originating selection's expiry for selection-based commands.

The `continuation`, `selection`, `beaconId`, `eventKey`, `receipt` and
`operationId` arguments must be nonblank and at most 1024 characters.
Application errors are returned as GraphQL errors over HTTP 200, with no
successful field data:

| Code | Meaning |
| --- | --- |
| `1001` | An input exceeded a bound or a required value was blank. |
| `1002` | The selection, continuation or undo receipt is unavailable (unknown, expired or belongs to a different account). The response does not distinguish these cases or expose Request IDs or event keys. |
| `1102` | No valid access credentials. |

## Friends participation

Both queries use the session JWT only. They are independent of graph activity,
create no events or read marks, and recompute Field population, accepted
participation, hides, blocks and Request content access on every page.

* `dashboardFriends(limit: Int, continuation: String)` returns `people` and
  nullable `continuation`. The first page is capped at three people. Each row
  contains `personId`, `displayName`, nullable `avatarImageId`, one
  `representative` and `additionalCount` (other eligible Requests only).
  People sort by latest acceptance descending, then person ID ascending.
* `dashboardFriendRequests(personId: String!, limit: Int, continuation: String)`
  returns `requests` (including the representative) and nullable `continuation`.
  Unknown or inaccessible people have an empty list. Requests sort by latest
  acceptance descending, then Request ID ascending. Each Request summary,
  including `representative`, contains `beaconId`, `title`, `authorId`,
  `authorName` and nullable `authorImageId`.

Limits are 1–50, default 20 before the preview cap. Pass the opaque continuation
unchanged to the same query for the same viewer and person. Invalid input,
including a cursor outside its scope or over 1024 characters, returns 1001;
missing credentials return 1102. A cursor is a position, not a read grant.
