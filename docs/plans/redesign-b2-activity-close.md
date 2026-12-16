# Activity (#1382) — close audit

The inventory covers the seven `tentura-c0n7.1`–`tentura-c0n7.7` commits,
checked individually so interleaved fixes are not attributed to the block.

| Bead | Added Widget subclass | Extends | Reuse decision |
|---|---|---|---|
| ACT-1 (`40ee8edaa`) | None | — | Reuses the page title and overflow menu; retires `_ActivityDismissAllButton`. |
| ACT-2 (`b3ef09baa`) | None | — | Reuses `TenturaSectionHeader`, `UpdatesFeedDayHeader`, `TenturaTechCard` and `TenturaHairlineDivider` for the feed sections. |
| ACT-3 (`879aab2f6`) | None | — | Evolves the pinned variant of `RequestAttentionCard` using existing card, inset and photo components; the grouped variant still owns its personal-event marker. |
| ACT-4 (`2b45522e3`) | None | — | Reuses `ActivityInviteCard` and `InviteAcceptedReceiptCard`; Activity and Notification history share `UpdatesCollapsedInvitePromptRow`, backed by `TenturaAttentionSummaryRow` and `TenturaAvatarStack`. |
| ACT-5 (`6b6204ef6`) | None | — | `UpdatesFeedTile` keeps both presentations; the Activity row uses `TenturaListRow` and the shared dismiss and unread controls. |
| ACT-6 (`8b121376f`) | None | — | Evolves `PostAttentionRow` and replaces its private `_RootThumbnail` with `TenturaPhoto`. |
| ACT-7 (`922105944`) | None | — | Evolves `ForYouEmptyState`, `UpdatesRefreshErrorRow` and the existing new-items pill. Empty and retry content use `TenturaEmptyState` and `TenturaNotice`. |
| Close | None | — | No remaining parallel widget or caller to migrate in the Activity block. |

## Localization

`inboxDismissAll` and `activityPromptCollapsedBatch` were already removed,
with their metadata, from both `app_en.arb` and `app_ru.arb` when the callers
moved to the new copy. No references remain to either retired key. Every
retained key added or edited by the block has a caller in non-generated
client `lib/`; no additional deletion is warranted.

## Structural coverage

`activity_stream_view_test.dart` checks row layout and day-card grouping at
390×844 and 1440×900 in light and dark, plus Russian enlarged-text layout.
`activity_stream_rows_wire_test.dart` covers Activity rows via the production
receipt transport, repository and stream. These are structural checks, not
screenshots or pixel comparisons.
